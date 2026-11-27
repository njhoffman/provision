#!/usr/bin/env bash
# Check out the dotfiles bare repo (dotbare layout: git dir ~/.cfg, work tree
# $HOME). Conflicting files are backed up first. rc files owned by
# ~/.shell/rc are marked skip-worktree so the dotfiles copy
# never replaces the symlinks. An existing clone is fast-forwarded to origin
# when that is safe (see _dot_update). Afterwards bat's theme cache is
# rebuilt, and the repo gets the remote-tracking refs a bare clone lacks, so
# pushes leave the reflog entries scripts/push-report reads. Its
# core.hooksPath is share/dotbare-hooks, so a pull reloads the systemd user
# units it changed (scripts/dotbare-units-reload); this step's own
# fast-forward runs that script too.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Dotfiles (bare repo in ~/.cfg)'

DOTFILES_URL=${DOTFILES_URL:-git@github.com:njhoffman/dotfiles.git}
DOTFILES_DIR=${DOTFILES_DIR:-$HOME/.cfg}

# From $HOME, so relative pathspecs (.zshrc) never depend on the cwd.
_dot() { git -C "$HOME" --git-dir="$DOTFILES_DIR" --work-tree="$HOME" "$@"; }

step_run() {
  if [[ -d $DOTFILES_DIR ]]; then
    ui_present "$DOTFILES_DIR" "already cloned"
    _dot_protect_rc
    local rc=0
    _dot_hooks || rc=1
    if _dot_track_remote; then _dot_update || rc=1; else rc=1; fi
    _dot_apply || rc=1
    return "$rc"
  fi
  if ((DRY_RUN)); then
    ui_planned "clone $DOTFILES_URL" "bare clone into ${DOTFILES_DIR/#$HOME/\~}"
    return 0
  fi
  if ! git ls-remote "$DOTFILES_URL" HEAD >>"$DEPLOY_LOG" 2>&1; then
    ui_failed "dotfiles access" "cannot read $DOTFILES_URL (GitHub ssh key on this host?)"
    return 1
  fi
  ui_run "clone dotfiles" git clone --bare "$DOTFILES_URL" "$DOTFILES_DIR" || return 1
  _dot config status.showUntrackedFiles no

  # Back up anything in $HOME the checkout would overwrite, except the rc
  # links this repo owns (those stay; see _dot_protect_rc).
  local f conflicts=0 owned
  owned=" $(printf '.%s ' "${RC_TEMPLATES[@]}")"
  while IFS= read -r f; do
    [[ $owned == *" $f "* ]] && continue
    if [[ -e $HOME/$f || -L $HOME/$f ]]; then
      # The fresh bare clone has an empty index, so compare blob to file directly.
      if [[ -L $HOME/$f || -d $HOME/$f ]] || ! cmp -s <(_dot show "HEAD:$f") "$HOME/$f"; then
        backup_path "$HOME/$f" && conflicts=$((conflicts + 1))
      fi
    fi
  done < <(_dot ls-tree -r --name-only HEAD)
  ((conflicts)) && ui_changed "backed up $conflicts file(s)" "${BACKUP_DIR/#$HOME/\~}"

  _checkout() {
    local -a keep=() links=()
    local n
    for n in "${RC_TEMPLATES[@]}"; do
      _dot cat-file -e "HEAD:.$n" 2>/dev/null && keep+=(":(top,exclude).$n") links+=(".$n")
    done
    _dot checkout HEAD -- ':(top)' "${keep[@]}" || return 1
    # The fresh index lacks the rc files left out above; add them from HEAD
    # (index only, the links stay) so they can be marked skip-worktree.
    ((${#links[@]} == 0)) || _dot reset -q HEAD -- "${links[@]}"
  }
  ui_run "checkout into \$HOME" _checkout || return 1
  _dot_protect_rc
  ui_note "Dotfiles are checked out; manage them with dotbare (DOTBARE_DIR=~/.cfg)"
  local rc=0
  _dot_hooks || rc=1
  _dot_track_remote || rc=1
  _dot_apply || rc=1
  return "$rc"
}

# Fast-forward an existing clone to origin, only when nothing can be lost: the
# branch is origin's default branch, no tracked file has local changes (the
# skip-worktree rc links don't count) and no local commit is unpushed.
# Anything else is reported with what to run, never switched or discarded.
# Untracked files in $HOME that the update would add are backed up first
# (not submodule paths: git leaves an existing directory there alone).
_dot_update() {
  local branch default up behind ahead dirty f backed=0 owned note=
  branch=$(_dot symbolic-ref -q --short HEAD) || {
    ui_skipped "dotfiles update" "detached HEAD"
    return 0
  }
  if ((DRY_RUN)); then
    ui_planned "dotfiles update" "fetch origin, fast-forward $branch when clean"
    return 0
  fi
  default=$(_dot ls-remote --symref origin HEAD 2>>"$DEPLOY_LOG" | sed -n 's|^ref: refs/heads/\(.*\)\tHEAD$|\1|p')
  if [[ -z $default ]] || ! _dot fetch -q origin 2>>"$DEPLOY_LOG"; then
    ui_skipped "dotfiles update" "cannot reach origin (GitHub ssh key on this host?)"
    return 0
  fi
  if [[ $branch != "$default" ]]; then
    ui_skipped "dotfiles update" "on $branch, origin's default is $default: dotbare switch -C $default origin/$default"
    return 0
  fi
  up=refs/remotes/origin/$branch
  behind=$(_dot rev-list --count "HEAD..$up")
  ahead=$(_dot rev-list --count "$up..HEAD")
  if ((behind == 0)); then
    ((ahead)) && note="; $ahead unpushed"
    ui_present "dotfiles update" "$branch up to date with origin$note"
    return 0
  fi
  if ((ahead)); then
    ui_skipped "dotfiles update" "$branch has diverged ($ahead ahead, $behind behind): dotbare pull --rebase"
    return 0
  fi
  dirty=$(_dot status --porcelain -uno --ignore-submodules=all | wc -l)
  if ((dirty)); then
    ui_skipped "dotfiles update" "$behind behind, $dirty changed file(s): dotbare stash, then deploy again"
    return 0
  fi
  owned=" $(printf '.%s ' "${RC_TEMPLATES[@]}")"
  while IFS= read -r f; do
    [[ $owned == *" $f "* ]] && continue
    if [[ -e $HOME/$f || -L $HOME/$f ]]; then
      backup_path "$HOME/$f" && backed=$((backed + 1))
    fi
  done < <(comm -13 <(_dot ls-tree -r --name-only HEAD | sort) <(_dot ls-tree -r "$up" | awk -F'\t' '$1 !~ / commit / { print $2 }' | sort))
  ((backed)) && ui_changed "backed up $backed file(s)" "${BACKUP_DIR/#$HOME/\~}"
  local old
  old=$(_dot rev-parse HEAD)
  ui_run "fast-forward $branch ($behind commit(s))" _dot_ff "$branch" "$up" || return 1
  # update-ref + checkout run no hook, so reload changed user units here.
  [[ -n $(_dot diff --no-renames --name-only "$old" HEAD -- ':(top).config/systemd/user') ]] || return 0
  ui_run "user units changed (daemon-reload)" \
    env DOTBARE_DIR="$DOTFILES_DIR" "$SHELL_ROOT/scripts/dotbare-units-reload" "$old" HEAD
}

# Point the repo's hooks at share/dotbare-hooks (post-merge, post-rewrite:
# reload the systemd user units a pull changed). A different hooksPath set by
# hand is reported, not replaced.
_dot_hooks() {
  local want="$SHELL_ROOT/share/dotbare-hooks" have
  have=$(_dot config --get core.hooksPath)
  if [[ $have == "$want" ]]; then
    ui_present "dotbare hooks" "core.hooksPath ${want/#$HOME/\~}"
    return 0
  fi
  if [[ -n $have ]]; then
    ui_skipped "dotbare hooks" "core.hooksPath is $have: git --git-dir=$DOTFILES_DIR config core.hooksPath $want"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "dotbare hooks" "core.hooksPath ${want/#$HOME/\~}"
    return 0
  fi
  ui_run "dotbare hooks (core.hooksPath)" _dot config core.hooksPath "$want"
}

# Fast-forward BRANCH (checked out, clean) to REV like `merge --ff-only`, but
# leave the rc links alone: they are skip-worktree, which makes merge refuse
# whenever origin changed one of them. Moves the ref, resets the index,
# writes what changed, removes what REV deletes, then re-marks the rc links.
_dot_ff() {
  local branch=$1 rev=$2 old f n owned
  local -a keep=()
  old=$(_dot rev-parse HEAD) || return 1
  owned=" $(printf '.%s ' "${RC_TEMPLATES[@]}")"
  for n in "${RC_TEMPLATES[@]}"; do keep+=(":(top,exclude).$n"); done
  _dot update-ref -m "deploy: fast-forward to $rev" "refs/heads/$branch" "$rev" "$old" || return 1
  _dot reset -q || return 1
  _dot checkout -- ':(top)' "${keep[@]}" || return 1
  while IFS= read -r f; do
    [[ $owned == *" $f "* ]] && continue
    rm -f "$HOME/$f"
  done < <(_dot diff --no-renames --name-only --diff-filter=D "$old" "$rev")
  for n in "${RC_TEMPLATES[@]}"; do
    _dot ls-files --error-unmatch ".$n" >/dev/null 2>&1 && _dot update-index --skip-worktree ".$n"
  done
  return 0
}

# Install pieces of the checked-out dotfiles that need a system-side copy or
# a rebuilt cache. Each part is skipped when its source isn't in the dotfiles.
_dot_apply() {
  local rc=0
  _dot_bat_cache || rc=1
  return "$rc"
}

# A bare clone has no fetch refspec, so there is no origin/main and a push
# writes no "update by push" reflog entry. Add the usual refspec, then fetch
# once so origin/<branch> exists before the next push (without it, that push
# would look like a new branch).
_dot_track_remote() {
  local branch
  branch=$(_dot symbolic-ref -q --short HEAD) || return 0
  _dot config --get remote.origin.url >/dev/null || return 0
  if [[ -n $(_dot config --get-all remote.origin.fetch) ]] &&
    _dot rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then
    ui_present "remote-tracking refs" "origin/$branch"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "remote-tracking refs" "set remote.origin.fetch, fetch origin"
    return 0
  fi
  _track() {
    [[ -n $(_dot config --get-all remote.origin.fetch) ]] ||
      _dot config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
    _dot fetch -q origin
  }
  ui_run "remote-tracking refs (fetch origin)" _track
}

# bat reads custom themes only from its binary cache.
_dot_bat_cache() {
  local themes="$HOME/.config/bat/themes" cache
  [[ -d $themes ]] && has bat || return 0
  cache="$(bat --cache-dir)/themes.bin"
  if [[ -f $cache && -z $(find "$themes" -newer "$cache" -print -quit) ]]; then
    ui_present "bat cache" "themes current"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "bat cache" "rebuild for ${themes/#$HOME/\~}"
    return 0
  fi
  ui_run "bat cache --build" bat cache --build
}

# Keep `dotbare status` from flagging the rc links as modified.
_dot_protect_rc() {
  local n marked=()
  for n in "${RC_TEMPLATES[@]}"; do
    if _dot ls-files --error-unmatch ".$n" >/dev/null 2>&1; then
      _dot update-index --skip-worktree ".$n" 2>>"$DEPLOY_LOG" && marked+=(".$n")
    fi
  done
  if ((${#marked[@]})); then
    ui_info "skip-worktree" "${marked[*]} (owned by ~/.shell)"
  fi
}

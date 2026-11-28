#!/usr/bin/env bash
# Clone the repos listed in post/repos.list into ghq's layout
# (~/ghq/<host>/<owner>/<repo>) and link each as ~/git/<repo>, through
# repo_checkout (lib/core.sh): an existing clone is fast-forwarded only when
# that loses nothing, and a clean clone already at ~/git/<repo> moves into ghq.
#
# A line marked `install` also runs the repo's own `just install` (build, links
# into ~/.local/bin, user units), when the clone is new or has moved since the
# last install (the commit is recorded in $REPOS_INSTALL_STATE/<host_owner_repo>),
# or when the repo's optional `just install-check` fails.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Project repos (repos.list)'

REPOS_LIST=${REPOS_LIST:-$DEPLOY_ROOT/post/repos.list}
REPOS_INSTALL_STATE=${REPOS_INSTALL_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/deploy/installs}

# _repo_recipes DIR: the just recipes the repo defines, space-separated.
_repo_recipes() { (cd "$1" && just --summary 2>/dev/null); }

# repo_install REPO: `just install` in the ghq clone when it is due (see above).
repo_install() {
  local repo=$1 dir name stamp head recipes reason=''
  dir=$(ghq_dir "$repo")
  name=${repo##*/}
  stamp=$REPOS_INSTALL_STATE/${repo//\//_}
  if [[ ! -d $dir/.git ]]; then
    ((DRY_RUN)) && ui_planned "$name install" "just install after the clone"
    return 0
  fi
  if ! has just; then
    ui_failed "$name install" "needs just (the tools step installs it)"
    return 1
  fi
  recipes=" $(_repo_recipes "$dir") "
  if [[ $recipes != *" install "* ]]; then
    ui_failed "$name install" "marked install, but its justfile has no install recipe"
    return 1
  fi
  head=$(git -C "$dir" rev-parse HEAD)
  if [[ ! -s $stamp ]]; then
    reason="first install"
  elif [[ $(<"$stamp") != "$head" ]]; then
    reason="changed since $(cut -c1-7 "$stamp")"
  elif [[ $recipes == *" install-check "* ]] && ! (cd "$dir" && just install-check) >>"$DEPLOY_LOG" 2>&1; then
    reason="install-check failed"
  fi
  if [[ -z $reason ]]; then
    ui_present "$name install" "at ${head:0:7}"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "$name install" "just install ($reason)"
    return 0
  fi
  # shellcheck disable=SC2016 # $1 expands in the inner bash
  if ui_wait "$name install" bash -c 'cd "$1" && just install' _ "$dir"; then
    mkdir -p "${stamp%/*}" && printf '%s\n' "$head" >"$stamp"
    ui_changed "$name install" "$reason, ${head:0:7} ($UI_TOOK)"
  else
    ui_failed "$name install" "just install failed ($reason) after $UI_TOOK; see $DEPLOY_LOG"
    ui_log_tail 8
    return 1
  fi
}

step_run() {
  local repo rest_line ref url word install rc=0 n=0
  local -a rest
  while read -r repo rest_line; do
    [[ -z $repo || $repo == \#* ]] && continue
    n=$((n + 1))
    ref='' install=0
    read -ra rest <<<"${rest_line%%#*}"
    for word in "${rest[@]}"; do
      case $word in
        install) install=1 ;;
        *) ref=$word ;;
      esac
    done
    [[ $repo == */*/* ]] || repo="github.com/$repo"
    # REPOS_URL_BASE: tests clone from local repositories instead of GitHub.
    if [[ -n ${REPOS_URL_BASE:-} ]]; then
      url=$REPOS_URL_BASE$repo
    else
      url="git@${repo%%/*}:${repo#*/}.git"
    fi
    if ! repo_checkout "$repo" "$url" "$ref"; then
      rc=1
      continue
    fi
    ((install)) && { repo_install "$repo" || rc=1; }
  done <"$REPOS_LIST"
  ((n)) || ui_skipped "repos" "repos.list is empty"
  return "$rc"
}

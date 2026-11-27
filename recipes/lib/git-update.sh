#!/usr/bin/env bash
# Shared by recipes that build a git checkout (nvim, tmux): fetch, compare the
# installed commit with the ref to build, list what changed, ask before building.
# Sourced by the recipe file; definitions only.
# shellcheck disable=SC2034 # UPD_* are read by the recipe that sources this

# upd_clone OWNER/REPO: cd to the clone (DIR in $UPD_SRC when set, else the ghq
# tree, cloned with src when missing) and fetch. Not src for an existing clone:
# ghq get -u pulls, which fails on the detached HEAD a build leaves.
upd_clone() {
  local repo=$1 root
  root=$(git config --global ghq.root 2>/dev/null || echo "$HOME/ghq")
  if [[ -n ${UPD_SRC:-} ]]; then
    cd "$UPD_SRC" || return
  elif [[ -d $root/github.com/$repo/.git ]]; then
    cd "$root/github.com/$repo" || return
  else
    src "$repo"
  fi
  # Moving tags (nvim's nightly) are re-pointed: --force.
  git fetch --tags --force --prune origin >&2
}

# upd_resolve REF: the commit REF names, preferring tags, then origin's
# branches, then anything git understands (HEAD: the clone's checkout).
upd_resolve() {
  local ref=$1 c
  # HEAD is the clone's checkout, not origin/HEAD.
  [[ $ref == HEAD ]] && { git rev-parse -q --verify HEAD; return; }
  for c in "refs/tags/$ref" "refs/remotes/origin/$ref" "$ref"; do
    git rev-parse -q --verify "$c^{commit}" 2>/dev/null && return 0
  done
  return 1
}

# upd_release: the newest release tag, by version (v13 over v12.5; release
# candidates and other suffixed tags left out). Returns 1 when there is none.
upd_release() {
  local tag
  tag=$(git tag --list | grep -E '^v?[0-9]+(\.[0-9]+)*$' | sort -V | tail -n1)
  [[ -n $tag ]] && printf '%s\n' "$tag"
}

# upd_span SECONDS: "3 weeks 6 days", "5 days", "4 hours", "under an hour".
upd_span() {
  local s=${1#-} w d h out=()
  w=$((s / 604800)) d=$((s % 604800 / 86400)) h=$((s % 86400 / 3600))
  ((w)) && out+=("$w week$( ((w == 1)) || echo s)")
  ((d)) && out+=("$d day$( ((d == 1)) || echo s)")
  ((w || d)) || { ((h)) && out+=("$h hour$( ((h == 1)) || echo s)"); }
  ((${#out[@]})) || out=('under an hour')
  printf '%s\n' "${out[*]}"
}

# upd_compare NAME OLD NEW REF: the commits OLD lacks, a one-line summary.
# Returns 1 when OLD is already NEW (nothing to build).
upd_compare() {
  local name=$1 old=$2 new=$3 ref=$4 behind ahead t_old t_new span
  if [[ $old == "$new" ]]; then
    printf '%s is already at %s (%s); nothing to build\n' "$name" "$ref" "$(git log -1 --format='%h %cs' "$new")"
    return 1
  fi
  behind=$(git rev-list --count "$old..$new")
  ahead=$(git rev-list --count "$new..$old")
  if ((behind)); then
    printf '\nCommits since the installed %s:\n' "$name"
    git --no-pager log --no-decorate --format='  %h %cs %s' "$old..$new"
  fi
  t_old=$(git log -1 --format=%ct "$old") t_new=$(git log -1 --format=%ct "$new")
  span=$(upd_span $((t_new - t_old)))
  printf '\ninstalled %s (%s), %s %s (%s)\n' \
    "$(git log -1 --format=%h "$old")" "$(git log -1 --format=%cs "$old")" \
    "$ref" "$(git log -1 --format=%h "$new")" "$(git log -1 --format=%cs "$new")"
  if ((ahead && !behind)); then
    printf '%d commits ahead of %s, %s newer: this is a downgrade\n' "$ahead" "$ref" "$span"
  elif ((ahead)); then
    printf '%d commits behind and %d ahead of %s (diverged), %s apart\n' "$behind" "$ahead" "$ref" "$span"
  else
    printf '%d commits behind %s, %s\n' "$behind" "$ref" "$span"
  fi
}

# upd_ask QUESTION: y/N on the terminal (RECIPE_TTY in tests); RECIPE_YES=1
# answers yes; no terminal answers no.
upd_ask() {
  local reply
  ((${RECIPE_YES:-0})) && return 0
  printf '%s [y/N] ' "$1"
  read -r reply <"${RECIPE_TTY:-/dev/tty}" 2>/dev/null || { reply=; echo; }
  [[ $reply == [yY]* ]]
}

# upd_prepare NAME OWNER/REPO REF INSTALLED: clone and fetch, then set
# UPD_REF (REF, or for @release the newest release tag), UPD_NEW (the commit to build), UPD_OLD (INSTALLED resolved, when known),
# UPD_FIRST (INSTALLED is "none": nothing installed) and UPD_SKIP (up to date
# or declined). Returns 1, before anything is built, when a build is due and
# the clone has changes to tracked files. UPD_DEST names the install prefix in
# the question (default ~/.local). Call it plainly (not in a condition) so set -e applies.
upd_prepare() {
  local -
  set +x # the comparison reads better without the trace
  local name=$1 repo=$2 ref=$3 installed=$4
  local dest=${UPD_DEST:-$HOME/.local}
  UPD_FIRST=0 UPD_SKIP=0 UPD_OLD='' UPD_NEW='' UPD_REF=''
  [[ $installed == none ]] && UPD_FIRST=1
  upd_clone "$repo"
  if [[ $ref == @release ]]; then
    ref=$(upd_release) || { echo "$name: no release tag in $PWD" >&2; return 1; }
  fi
  UPD_REF=$ref
  UPD_NEW=$(upd_resolve "$ref") || { echo "$name: no ref $ref in $PWD" >&2; return 1; }
  if ((!UPD_FIRST)); then
    if [[ -n $installed ]] && UPD_OLD=$(upd_resolve "$installed"); then
      upd_compare "$name" "$UPD_OLD" "$UPD_NEW" "$ref" || { UPD_SKIP=1; return 0; }
    else
      UPD_OLD=''
      printf 'the installed %s commit is unknown or not in the clone, so no comparison\n' "$name"
    fi
  fi
  # A build checks out another commit, which changes to tracked files block
  # (say autoupdate output an old build left); stop before installing anything.
  if [[ -n $(git status --porcelain --untracked-files=no --ignore-submodules=all) ]]; then
    printf '%s: %s has changes to tracked files; stash or discard them, then run again:\n' "$name" "$PWD" >&2
    git status --short --untracked-files=no --ignore-submodules=all >&2
    return 1
  fi
  ((UPD_FIRST)) && return 0
  upd_ask "Build $name $ref and install it into ${dest/#$HOME/\~}?" || { echo "$name: update cancelled"; UPD_SKIP=1; }
}

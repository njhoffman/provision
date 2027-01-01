#!/usr/bin/env bash
# git from the git-core PPA where the distro's is older than 2.54, the first with
# hooks in the configuration (hook.NAME.event). ~/.gitconfig uses one to follow
# the CI runs of every push (claude-tasks in the shell repo); an older git
# ignores it. Ubuntu only: the PPA has no builds for Debian. A release whose own
# git is new enough is left alone.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
STEP_TITLE='git with config hooks'
STEP_TIERS='full'
STEP_SUDO=1

GIT_WANTED=2.54
GIT_PPA=https://ppa.launchpadcontent.net/git-core/ppa/ubuntu
# the PPA's signing key, by the fingerprint Launchpad gives for it
GIT_PPA_KEY='https://keyserver.ubuntu.com/pks/lookup?op=get&search=0xF911AB184317630C59970973E363C90F8F1B6217'
GIT_OS_RELEASE=${GIT_OS_RELEASE:-/etc/os-release}

_git_version() { git --version 2>/dev/null | awk '{print $3}'; }
_git_new_enough() { printf '%s\n' "$GIT_WANTED" "$(_git_version)" | sort -VC; }

step_run() {
  if _git_new_enough; then
    ui_present "git" "$(_git_version)"
    return 0
  fi
  local id codename line
  read -r id codename < <(
    # shellcheck disable=SC1090
    . "$GIT_OS_RELEASE" 2>/dev/null && printf '%s %s\n' "${ID:-}" "${VERSION_CODENAME:-}"
  )
  if [[ $id != ubuntu || -z $codename ]]; then
    ui_skipped "git" "$(_git_version) stays: the git-core PPA is for Ubuntu only"
    return 0
  fi
  line="deb [signed-by={keyring}] $GIT_PPA $codename main"

  if apt_repo_present git-core "$line"; then
    ui_present "git-core PPA" "$(apt_repo_file git-core)"
  elif ((DRY_RUN)); then
    ui_planned "git-core PPA" "add key and source"
  elif ! curl -fsSL -o /dev/null "$GIT_PPA/dists/$codename/Release"; then
    # a source without the release would fail every later apt-get update
    ui_skipped "git" "$(_git_version) stays: the git-core PPA has nothing for $codename, or is out of reach"
    return 0
  else
    ui_run "add git-core PPA" apt_repo_add git-core "$GIT_PPA_KEY" "$line" || return 1
  fi

  if ((DRY_RUN)); then
    ui_planned "git" "$(_git_version) -> $GIT_WANTED or newer"
    return 0
  fi
  ui_run "upgrade git" apt_install git || return 1
  hash -r
  if ! _git_new_enough; then
    ui_failed "git" "still $(_git_version) ($(type -P git))"
    return 1
  fi
}

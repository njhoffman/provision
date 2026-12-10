#!/usr/bin/env bash
# Desktop apps from manifest/toolsets/snap.list and flatpak.list that this host
# lacks (bin/tools-snapshot writes the lists). Installed system-wide; updates
# are snapd's and flatpak's own. Graphical hosts only, not under WSL.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_SUDO=1
STEP_TITLE='Desktop apps (snap, flatpak lists)'
STEP_TIERS='full'

TOOLSETS_DIR=${TOOLSETS_DIR:-$DEPLOY_ROOT/manifest/toolsets}

_apps_rows() { [[ -f $1 ]] && grep -vE '^[[:space:]]*(#|$)' "$1"; }

# _apps_install LABEL CMD...: run one install as root, or plan it.
_apps_install() {
  local label=$1
  shift
  if ((DRY_RUN)); then
    ui_planned "$label" "$*"
    return 0
  fi
  ui_run "$label" as_root "$@"
}

_apps_summary() { # KIND PRESENT TOTAL FAILED
  if (($4)); then
    ui_failed "$1" "$4 of $3 failed ($2 already here)"
  else
    ui_present "$1" "$2 of $3 already here"
  fi
}

_apps_snap() {
  local list=$TOOLSETS_DIR/snap.list name flags have total=0 present=0 failed=0
  local -a opts
  [[ -f $list ]] || return 0
  has snap || { ui_skipped "snap" "snapd not installed"; return 0; }
  have=" $(snap list 2>/dev/null | awk 'NR > 1 { print $1 }' | tr '\n' ' ') "
  # fd 3: an install must not read the list from stdin.
  while IFS=$'\t' read -r -u 3 name flags; do
    total=$((total + 1))
    if [[ $have == *" $name "* ]]; then
      present=$((present + 1))
      continue
    fi
    opts=()
    [[ -n $flags && $flags != - ]] && read -ra opts <<<"$flags"
    _apps_install "snap $name" snap install "${opts[@]}" "$name" || failed=$((failed + 1))
  done 3< <(_apps_rows "$list")
  _apps_summary snap "$present" "$total" "$failed"
  ((failed == 0))
}

# The .flatpakrepo of each remote flatpak.list names.
_apps_remote_url() {
  case $1 in
    flathub) echo https://dl.flathub.org/repo/flathub.flatpakrepo ;;
    appcenter) echo https://flatpak.elementary.io/repo.flatpakrepo ;;
    *) return 1 ;;
  esac
}

_apps_flatpak() {
  local list=$TOOLSETS_DIR/flatpak.list app remote url have total=0 present=0 failed=0
  local -A remote_ok=()
  [[ -f $list ]] || return 0
  if ! has flatpak; then
    ui_skipped "flatpak" "flatpak not found (the packages step installs it)"
    return 0
  fi
  have=" $(flatpak list --app --columns=application 2>/dev/null | tr '\n' ' ') "
  while IFS=$'\t' read -r -u 3 app remote; do
    total=$((total + 1))
    if [[ $have == *" $app "* ]]; then
      present=$((present + 1))
      continue
    fi
    if [[ -z ${remote_ok[$remote]:-} ]]; then
      if ! url=$(_apps_remote_url "$remote"); then
        ui_failed "flatpak $app" "no URL known for the remote $remote"
        failed=$((failed + 1))
        continue
      fi
      _apps_install "flatpak remote $remote" flatpak remote-add --system --if-not-exists "$remote" "$url" ||
        { failed=$((failed + 1)); continue; }
      remote_ok[$remote]=1
    fi
    _apps_install "flatpak $app" flatpak install --system --noninteractive -y "$remote" "$app" || failed=$((failed + 1))
  done 3< <(_apps_rows "$list")
  _apps_summary flatpak "$present" "$total" "$failed"
  ((failed == 0))
}

step_run() {
  local rc=0
  if is_wsl || ((!GUI)); then
    ui_skipped "apps" "no graphical session"
    return 0
  fi
  _apps_snap || rc=1
  _apps_flatpak || rc=1
  return "$rc"
}

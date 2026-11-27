#!/usr/bin/env bash
# Verify this host can be deployed to before anything is changed.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Preflight'
STEP_CRITICAL=1

# Reach GitHub's API, twice before giving up: a slow resolver (a weak Wi-Fi
# link) often answers the second lookup, which the first left in its cache.
# Each failure goes to the log; the last one's message is left in
# PREFLIGHT_NET_ERR for the summary line. Fresh images lack curl until the
# packages step, so without it a TCP connect stands in.
__preflight_github() {
  local try err
  PREFLIGHT_NET_ERR=
  for try in 1 2; do
    if has curl; then
      err=$(curl -fsS -o /dev/null --connect-timeout 10 --max-time 20 https://api.github.com 2>&1) && return 0
    else
      err=$(timeout 10 bash -c 'exec 3<>/dev/tcp/api.github.com/443' 2>&1) && return 0
    fi
    err=${err:-no answer from api.github.com:443 within 10s}
    printf 'preflight: network try %s: %s\n' "$try" "$err" >>"$DEPLOY_LOG"
  done
  PREFLIGHT_NET_ERR=$err
  return 1
}

# Name the version-manager shim directories deploy left out of its PATH
# (deploy_strip_shims, lib/core.sh): a warning, since the old manager may
# still be in use in your shells.
__preflight_shims() {
  [[ -n ${DEPLOY_SHIMS_DROPPED:-} ]] || return 0
  ui_warn "shims" "left out of PATH (they hide missing tools): $DEPLOY_SHIMS_DROPPED"
}

# Pending apt upgrades and a pending reboot, from the local package index
# (no network: as fresh as the last apt update), so a host left behind (minerva:
# a 2024 kernel and driver, 1000+ upgrades) shows at the start of a run.
# Information only; deploy never upgrades.
__preflight_upgrades() {
  has apt-get || return 0
  local n reboot=''
  n=$(apt-get -s -o Debug::NoLocking=1 dist-upgrade 2>/dev/null | grep -c '^Inst ')
  [[ -e ${PREFLIGHT_REBOOT_FILE:-/var/run/reboot-required} ]] && reboot=', reboot required'
  if ((n > 0)) || [[ -n $reboot ]]; then
    ui_info "upgrades" "${n:-0} pending$reboot (sudo apt update && sudo apt full-upgrade)"
  else
    ui_present "upgrades" "none pending"
  fi
}

step_run() {
  local rc=0

  # The config hardcodes $HOME/.shell throughout.
  if [[ $SHELL_ROOT == "$(readlink -f "$HOME/.shell")" ]]; then
    ui_present "location" "$SHELL_ROOT"
  else
    ui_failed "location" "the shell configuration must live at ~/.shell (SHELL_ROOT is $SHELL_ROOT)"
    return 1
  fi

  local id=${ID:-} like=${ID_LIKE:-}
  if [[ " $id $like " == *" debian "* || $id == debian || $id == ubuntu ]]; then
    ui_present "os" "${PRETTY_NAME:-$id}"
  else
    ui_failed "os" "unsupported: ${PRETTY_NAME:-unknown} (Debian/Ubuntu only)"
    return 1
  fi

  if ((BASH_VERSINFO[0] >= 5)); then
    ui_present "bash" "$BASH_VERSION"
  else
    ui_failed "bash" "need bash 5+, have $BASH_VERSION"
    rc=1
  fi

  if ((EUID == 0)); then
    ui_present "privileges" "running as root"
  elif ((DRY_RUN)); then
    ui_skipped "sudo" "not needed for a dry run"
  elif ((!${NEED_SUDO:-1})); then
    ui_skipped "sudo" "no selected step needs root"
  elif ! has sudo; then
    ui_failed "sudo" "not installed; install it as root first"
    return 1
  else
    # Prompt once in the foreground, then keep the timestamp fresh so
    # background tasks (behind the spinner) can use sudo -n.
    if sudo -n true 2>/dev/null || { printf '\n'; sudo -v -p "  sudo password for %u: "; }; then
      (while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done) &
      SUDO_KEEPALIVE_PID=$!
      ui_present "sudo" "credentials cached (for ${SUDO_STEPS[*]:-the selected steps})"
    else
      ui_failed "sudo" "authentication failed"
      return 1
    fi
  fi

  __preflight_shims

  if __preflight_github; then
    ui_present "network" "github.com reachable"
  else
    ui_failed "network" "cannot reach api.github.com (${PREFLIGHT_NET_ERR#curl: })"
    rc=1
  fi

  __preflight_upgrades

  is_wsl && ui_info "wsl" "${WSL_DISTRO_NAME:-detected}"
  if ((GUI)); then
    ui_info "gui" "graphical session detected"
  else
    ui_info "gui" "headless"
  fi

  local free_mb
  free_mb=$(df -Pm "$HOME" | awk 'NR == 2 {print $4}')
  if ((free_mb < 1024)); then
    ui_warn "disk" "only ${free_mb} MB free in \$HOME"
  else
    ui_present "disk" "${free_mb} MB free"
  fi

  return "$rc"
}

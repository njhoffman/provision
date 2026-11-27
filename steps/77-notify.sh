#!/usr/bin/env bash
# Notification daemon selection: link systemd/notify-daemon.service into
# ~/.config/systemd/user/ and enable it, so `notify-daemon ensure` makes the
# daemon chosen by SHELL_NOTIFY_DAEMON (notifyd by default) own notifications at
# every login, then run it once now. Desktop hosts only; skipped without a
# systemd user manager or any notification daemon (recipe install
# deadd-notification-center | dunst | wired | runst).

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Notification daemon'
STEP_TIERS='full'

step_run() {
  local unit=notify-daemon.service
  local src=$DEPLOY_ROOT/systemd/$unit
  local dest=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$unit
  if is_wsl || ((!GUI)); then
    ui_skipped "$unit" "no graphical session"
    return 0
  fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "$unit" "no systemd user manager"
    return 0
  fi
  local daemon
  daemon=$("$SHELL_ROOT/scripts/notify-daemon" status 2>/dev/null | awk '$1 == "effective" { print $2 }')
  if [[ -z $daemon || $daemon == none ]]; then
    ui_skipped "$unit" "no notification daemon installed (recipe install deadd-notification-center)"
    return 0
  fi

  local rc=0
  if [[ -L $dest && $(readlink "$dest") == "$src" ]]; then
    ui_present "~/.config/systemd/user/$unit" "linked"
  elif ((DRY_RUN)); then
    ui_planned "~/.config/systemd/user/$unit" "link to systemd/"
  else
    mkdir -p "${dest%/*}"
    [[ -e $dest || -L $dest ]] && backup_path "$dest"
    ln -s "$src" "$dest" && systemctl --user daemon-reload &&
      ui_changed "~/.config/systemd/user/$unit" "linked to systemd/" || rc=1
  fi
  if systemctl --user is-enabled -q "$unit" 2>/dev/null; then
    ui_present "$unit" "enabled"
  else
    ui_run "enable $unit" systemctl --user enable "$unit" || rc=1
  fi
  ui_run "notify-daemon ensure" "$SHELL_ROOT/scripts/notify-daemon" ensure || rc=1
  return "$rc"
}

#!/usr/bin/env bash
# KDE Connect from login on, without its app: link systemd/kdeconnect.service,
# kdeconnect-resume.service and kdeconnect-watchdog.{service,timer} into
# ~/.config/systemd/user/, then enable and start the ones that start with the X
# session (WantedBy=xsession.target; the watchdog service runs from its timer),
# restarting one only when its link, unit file or code changed (user_unit_refresh).
# Desktop hosts only.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='KDE Connect daemon'
STEP_TIERS='full'

step_run() {
  if is_wsl || ((!GUI)); then
    ui_skipped "kdeconnect.service" "no graphical session"
    return 0
  fi
  if ! command -v kdeconnect-cli >/dev/null 2>&1 && ((!DRY_RUN)); then
    ui_skipped "kdeconnect.service" "kdeconnect not installed"
    return 0
  fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "kdeconnect.service" "no systemd user manager"
    return 0
  fi

  local rc=0 linked unit src dest dir=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user
  for unit in kdeconnect.service kdeconnect-resume.service kdeconnect-watchdog.service kdeconnect-watchdog.timer; do
    src=$DEPLOY_ROOT/systemd/$unit
    dest=$dir/$unit
    linked=0
    if [[ -L $dest && $(readlink "$dest") == "$src" ]]; then
      ui_present "~/.config/systemd/user/$unit" "linked"
    elif ((DRY_RUN)); then
      ui_planned "~/.config/systemd/user/$unit" "link to systemd/"
    else
      mkdir -p "$dir"
      [[ -e $dest || -L $dest ]] && backup_path "$dest"
      ln -s "$src" "$dest" && systemctl --user daemon-reload &&
        ui_changed "~/.config/systemd/user/$unit" "linked to systemd/" && linked=1 || rc=1
    fi
    [[ $unit == kdeconnect-watchdog.service ]] && continue
    if systemctl --user is-enabled -q "$unit" 2>/dev/null; then
      ui_present "$unit" "enabled"
    else
      ui_run "enable $unit" systemctl --user enable "$unit" || rc=1
    fi
    user_unit_refresh "$unit" "$linked" || rc=1
  done
  return "$rc"
}

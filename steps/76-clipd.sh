#!/usr/bin/env bash
# Clipboard routing: link systemd/clipd.service into ~/.config/systemd/user/
# and enable it (WantedBy=xsession.target), create ~/.config/clipd/config.toml from
# share/clipd/config.example.toml when it is missing, and (re)start the daemon.
# X sessions only; `clipd yank` and the history need neither.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Clipboard routing and history (clipd)'
STEP_TIERS='full'

step_run() {
  local unit=clipd.service
  local src=$DEPLOY_ROOT/systemd/$unit
  local dest=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$unit
  local rc=0 config=${XDG_CONFIG_HOME:-$HOME/.config}/clipd/config.toml
  if [[ -e $config ]]; then
    ui_present "~/.config/clipd/config.toml" "exists"
  elif ((DRY_RUN)); then
    ui_planned "~/.config/clipd/config.toml" "from share/clipd/config.example.toml"
  else
    ui_run "create ~/.config/clipd/config.toml" "$SHELL_ROOT/scripts/clipd" config || rc=1
  fi
  if is_wsl || ((!GUI)); then
    ui_skipped "$unit" "no graphical session"
    return "$rc"
  fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "$unit" "no systemd user manager"
    return "$rc"
  fi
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
  if systemctl --user is-active -q xsession.target 2>/dev/null; then
    ui_run "restart $unit" systemctl --user restart "$unit" || rc=1
  fi
  return "$rc"
}

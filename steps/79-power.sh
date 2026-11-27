#!/usr/bin/env bash
# Power-source policy: link systemd/powerd.service into
# ~/.config/systemd/user/ and enable it (WantedBy=xsession.target), create
# ~/.config/powerd/config.toml from share/powerd/config.example.toml when it is
# missing, and (re)start the daemon. Desktop hosts with a battery only: without
# one powerd would only apply the AC profile (never blank), so the X defaults
# stay.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Power-source policy (powerd)'
STEP_TIERS='full'

# power_has_battery: the machine has a battery of its own; a peripheral's
# (scope Device: a wireless mouse or keyboard) does not count.
power_has_battery() {
  local d
  for d in "${POWERD_SUPPLY_DIR:-/sys/class/power_supply}"/*; do
    [[ $(cat "$d/type" 2>/dev/null) == Battery && $(cat "$d/scope" 2>/dev/null) != Device ]] && return 0
  done
  return 1
}

step_run() {
  local unit=powerd.service
  local src=$DEPLOY_ROOT/systemd/$unit
  local dest=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$unit
  if is_wsl || ((!GUI)); then
    ui_skipped "$unit" "no graphical session"
    return 0
  fi
  if ! power_has_battery; then
    ui_skipped "$unit" "no battery"
    return 0
  fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "$unit" "no systemd user manager"
    return 0
  fi

  local rc=0 config=${XDG_CONFIG_HOME:-$HOME/.config}/powerd/config.toml
  if [[ -e $config ]]; then
    ui_present "~/.config/powerd/config.toml" "exists"
  elif ((DRY_RUN)); then
    ui_planned "~/.config/powerd/config.toml" "from share/powerd/config.example.toml"
  else
    ui_run "create ~/.config/powerd/config.toml" "$SHELL_ROOT/scripts/powerd" config || rc=1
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

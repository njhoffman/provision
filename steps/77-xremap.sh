#!/usr/bin/env bash
# Keyboard remapping (xremap): install udev/70-xremap.rules (uaccess on
# keyboards and uinput, so xremap runs as the user without the input group),
# reload udev so the ACLs apply now, link systemd/xremap.service into
# ~/.config/systemd/user/, enable it (WantedBy=xsession.target) and restart it.
# The binary comes from the packages step (`xremap` gh row). Graphical X11
# hosts only. An AutoKey user unit left from before xremap is stopped,
# disabled and deleted: its grabs swallow keys xremap and Alacritty now handle.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Keyboard remapping (xremap)'
STEP_TIERS='full'
STEP_SUDO=1

XREMAP_RULES=/etc/udev/rules.d/70-xremap.rules

xremap_install_rules() {
  as_root install -m 0644 -o root -g root "$DEPLOY_ROOT/udev/70-xremap.rules" "$XREMAP_RULES" &&
    as_root udevadm control --reload-rules &&
    as_root udevadm trigger --subsystem-match=input --subsystem-match=misc --action=change
}

# Stop, disable and delete ~/.config/systemd/user/autokey.service when an older
# host still has it.
xremap_retire_autokey() {
  local unit=autokey.service
  local file=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$unit
  [[ -e $file || -L $file ]] || return 0
  if ((DRY_RUN)); then
    ui_planned "~/.config/systemd/user/$unit" "stop, disable and delete (replaced by xremap)"
    return 0
  fi
  systemctl --user disable --now "$unit" >/dev/null 2>&1
  rm -f "$file" && systemctl --user daemon-reload &&
    ui_changed "~/.config/systemd/user/$unit" "stopped, disabled and deleted (replaced by xremap)"
}

step_run() {
  local unit=xremap.service
  local src=$DEPLOY_ROOT/systemd/$unit
  local dest=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$unit
  if is_wsl || ((!GUI)); then
    ui_skipped "$unit" "no graphical session"
    return 0
  fi
  if ! command -v xremap >/dev/null 2>&1 && ((!DRY_RUN)); then
    ui_skipped "$unit" "xremap not installed (packages step)"
    return 0
  fi

  local rc=0
  if cmp -s "$DEPLOY_ROOT/udev/70-xremap.rules" "$XREMAP_RULES"; then
    ui_present "$XREMAP_RULES" "installed"
  elif ((DRY_RUN)); then
    ui_planned "$XREMAP_RULES" "from udev/, then udevadm trigger"
  else
    ui_run "install $XREMAP_RULES" xremap_install_rules || rc=1
  fi

  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "$unit" "no systemd user manager"
    return "$rc"
  fi
  xremap_retire_autokey || rc=1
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
  elif ((DRY_RUN)); then
    ui_planned "$unit" "enable"
  else
    ui_run "enable $unit" systemctl --user enable "$unit" || rc=1
  fi
  if ((!DRY_RUN)) && systemctl --user is-active -q xsession.target 2>/dev/null; then
    ui_run "restart $unit" systemctl --user restart "$unit" || rc=1
  fi
  return "$rc"
}

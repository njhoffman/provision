#!/usr/bin/env bash
# Make zsh the login shell.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_SUDO=1
STEP_TITLE='Login shell'

step_run() {
  local zsh_path current
  zsh_path=$(command -v zsh) || {
    ((DRY_RUN)) && { ui_planned "login shell" "would chsh to zsh"; return 0; }
    ui_failed "login shell" "zsh not installed"
    return 1
  }
  current=$(getent passwd "$USER" | cut -d: -f7)
  if [[ $current == "$zsh_path" || $(readlink -f "$current") == "$(readlink -f "$zsh_path")" ]]; then
    ui_present "login shell" "$current"
    return 0
  fi
  if ! grep -qxF "$zsh_path" /etc/shells; then
    _add_shell() { printf '%s\n' "$zsh_path" | as_root tee -a /etc/shells; }
    ui_run "register $zsh_path in /etc/shells" _add_shell || return 1
  fi
  ui_run "chsh $current -> $zsh_path" as_root chsh -s "$zsh_path" "$USER" || return 1
  ((DRY_RUN)) || ui_note "Log out and back in (or run: exec zsh -l) to start using zsh"
}

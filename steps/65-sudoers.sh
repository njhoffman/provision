#!/usr/bin/env bash
# Keep editor/terminal/config vars across sudo. sudo-rs (Ubuntu's default
# sudo) has neither -E nor --preserve-env, so the `sudo` alias can't carry
# them; an env_keep drop-in works under sudo-rs and sudo.ws alike. HOME and
# the XDG cache/data dirs stay reset so root never leaves root-owned files
# in the user's home.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_SUDO=1
STEP_TITLE='sudo env_keep'

SUDOERS_ENV_FILE=/etc/sudoers.d/shell-env
SUDOERS_ENV_KEEP='EDITOR VISUAL PAGER TERM COLORTERM XDG_CONFIG_HOME'

sudoers_env_content() {
  printf '# Installed by ~/.shell/deploy (steps/65-sudoers.sh)\n'
  printf 'Defaults env_keep += "%s"\n' "$SUDOERS_ENV_KEEP"
}

step_run() {
  if [[ ! -d /etc/sudoers.d ]]; then
    ui_skipped "$SUDOERS_ENV_FILE" "sudo not installed"
    return 0
  fi
  local want
  want=$(sudoers_env_content)
  if [[ $(as_root cat "$SUDOERS_ENV_FILE" 2>/dev/null) == "$want" ]]; then
    ui_present "$SUDOERS_ENV_FILE" "$SUDOERS_ENV_KEEP"
    return 0
  fi
  local tmp rc
  tmp=$(mktemp)
  printf '%s\n' "$want" >"$tmp"
  # visudo -c first: a broken drop-in locks every user out of sudo.
  _install_sudoers() {
    visudo -cqf "$tmp" && as_root install -m 0440 -o root -g root "$tmp" "$SUDOERS_ENV_FILE"
  }
  ui_run "install $SUDOERS_ENV_FILE" _install_sudoers
  rc=$?
  rm -f "$tmp"
  return "$rc"
}

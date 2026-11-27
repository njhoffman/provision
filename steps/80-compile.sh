#!/usr/bin/env bash
# zcompile the tree so the first real shell reads bytecode.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Compile'

step_run() {
  if ! has zsh && ((!DRY_RUN)); then
    ui_skipped "zcompile" "zsh not installed"
    return 0
  fi
  ui_run "zcompile ~/.shell" zsh "$SHELL_ROOT/scripts/compile" --force
}

#!/usr/bin/env bash
# Fetch configured completions and generate native output before zsh initializes.

# shellcheck disable=SC2034 # STEP_* is read by ./deploy
STEP_TITLE='Zsh completions'

step_run() {
  ui_run "configured completion sources" "$SHELL_ROOT/scripts/zsh-complete" fetch
  ui_run "native completions" "$SHELL_ROOT/scripts/zsh-complete" generate
  ui_run "active completion links" "$SHELL_ROOT/scripts/zsh-complete" sync --apply --prune
}

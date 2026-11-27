#!/usr/bin/env bash
# Link the rc stubs in ~/.shell/rc/ into $HOME, remove the old ~/bin ->
# scripts/ link, record the tier in the host-local env file, and enable the repo's .githooks/. Replaced files go to
# ~/.shell-backup/<timestamp>/.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Shell rc files'
STEP_CRITICAL=1

step_run() {
  link_rc_templates record
  unlink_bin_compat record
  set_repo_hooks record
  write_tier_file
  if [[ -d $BACKUP_DIR ]]; then
    ui_note "Replaced rc files were backed up to ${BACKUP_DIR/#$HOME/\~}"
  fi
  return 0
}

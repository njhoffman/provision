#!/usr/bin/env bash
# Completion timers: link systemd/zsh-complete-{refresh,warm}.{service,timer} into
# ~/.config/systemd/user/ and enable the timers: the weekly refresh of the completions, and the
# half-hourly one of the kept lists (`zsh-complete warm --idle`).

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Completion refresh timers'
STEP_TIERS='full'

step_run() {
  local timers=(zsh-complete-refresh.timer zsh-complete-warm.timer) timer
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "${timers[*]}" "no systemd user manager"
    return 0
  fi

  local rc=0 unit src dest dir=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user
  for unit in "${timers[@]/%timer/service}" "${timers[@]}"; do
    src=$DEPLOY_ROOT/systemd/$unit
    dest=$dir/$unit
    if [[ -L $dest && $(readlink "$dest") == "$src" ]]; then
      ui_present "~/.config/systemd/user/$unit" "linked"
    elif ((DRY_RUN)); then
      ui_planned "~/.config/systemd/user/$unit" "link to systemd/"
    else
      mkdir -p "$dir"
      [[ -e $dest || -L $dest ]] && backup_path "$dest"
      ln -s "$src" "$dest" && systemctl --user daemon-reload &&
        ui_changed "~/.config/systemd/user/$unit" "linked to systemd/" || rc=1
    fi
  done
  for timer in "${timers[@]}"; do
    if systemctl --user is-enabled -q "$timer" 2>/dev/null; then
      ui_present "$timer" "enabled"
    else
      ui_run "enable $timer" systemctl --user enable --now "$timer" || rc=1
    fi
  done
  return "$rc"
}

#!/usr/bin/env bash
# Audio keeps the CPU under load: link systemd/background.slice (heavy jobs,
# CPUWeight=50: test-progress, bg.run), audio.slice (CPUWeight=1000) and
# audio-priority.service (moves each playback stream's process into audio.slice) into
# ~/.config/systemd/user/, enable the service and start it with the X session
# (restarted only when its link, unit file or code changed: user_unit_refresh),
# and give the audio daemons that are installed (AUDIO_SERVICES) a Slice=audio.slice
# drop-in, effective at their next start (a playing daemon is not restarted).
# Desktop hosts only.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Audio priority'
STEP_TIERS='full'

AUDIO_SERVICES=(mpd.service soloist.service spotifyd.service)

# __audio_unit_exists UNIT: a user unit file for UNIT in any user unit directory.
__audio_unit_exists() {
  local d
  for d in "${AUDIO_UNIT_DIRS[@]}"; do
    [[ -e $d/$1 ]] && return 0
  done
  return 1
}

# __audio_link SRC DEST LABEL: DEST a symlink to SRC; prints what it did.
__audio_link() {
  local src=$1 dest=$2 label=$3
  if [[ -L $dest && $(readlink "$dest") == "$src" ]]; then
    ui_present "$label" "linked"
  elif ((DRY_RUN)); then
    ui_planned "$label" "link to systemd/"
  else
    mkdir -p "$(dirname "$dest")"
    [[ -e $dest || -L $dest ]] && backup_path "$dest"
    ln -s "$src" "$dest" && systemctl --user daemon-reload &&
      ui_changed "$label" "linked to systemd/"
  fi
}

step_run() {
  if is_wsl || ((!GUI)); then
    ui_skipped "audio-priority.service" "no graphical session"
    return 0
  fi
  if ! command -v pactl >/dev/null 2>&1 && ((!DRY_RUN)); then
    ui_skipped "audio-priority.service" "pactl not installed"
    return 0
  fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "audio-priority.service" "no systemd user manager"
    return 0
  fi

  local rc=0 linked=0 unit dir=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user
  local -a AUDIO_UNIT_DIRS system_dirs
  read -ra system_dirs <<<"${AUDIO_SYSTEM_UNIT_DIRS:-/etc/systemd/user /usr/lib/systemd/user /usr/local/lib/systemd/user}"
  AUDIO_UNIT_DIRS=("$dir" "${system_dirs[@]}")
  # audio-priority.service linked this run: restart it below
  [[ -L $dir/audio-priority.service && $(readlink "$dir/audio-priority.service") == "$DEPLOY_ROOT/systemd/audio-priority.service" ]] ||
    ((DRY_RUN)) || linked=1
  for unit in background.slice audio.slice audio-priority.service; do
    __audio_link "$DEPLOY_ROOT/systemd/$unit" "$dir/$unit" "~/.config/systemd/user/$unit" || rc=1
  done

  for unit in "${AUDIO_SERVICES[@]}"; do
    __audio_unit_exists "$unit" || continue
    __audio_link "$DEPLOY_ROOT/systemd/audio-slice.conf" "$dir/$unit.d/audio-slice.conf" \
      "~/.config/systemd/user/$unit.d/audio-slice.conf" || rc=1
  done

  if systemctl --user is-enabled -q audio-priority.service 2>/dev/null; then
    ui_present "audio-priority.service" "enabled"
  else
    ui_run "enable audio-priority.service" systemctl --user enable audio-priority.service || rc=1
  fi
  user_unit_refresh audio-priority.service "$linked" || rc=1
  return "$rc"
}

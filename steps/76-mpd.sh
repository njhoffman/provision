#!/usr/bin/env bash
# mpd as the user's own service (packages.tsv installs the apt package): the
# package's system mpd.service and mpd.socket are masked so they cannot hold
# port 6600; ~/.local/bin/mpd, which the dotfiles' user unit runs, links to the
# package's binary unless something is there already (a source build: one
# linked against the libraries of its day stops starting when an upgrade
# removes them, as charon's did on 2026-11-27); the directories mpd.conf writes to exist; the user unit is enabled
# and running. Every run checks each part and changes only what is missing.
# Not under WSL.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='mpd user service'
STEP_TIERS='full'
STEP_SUDO=1

MPD_SYSTEM_BIN=${MPD_SYSTEM_BIN:-/usr/bin/mpd}

# _mpd_dirs CONF: the directories mpd.conf names (playlist_directory, and the
# parent of each *_file), ~ expanded; ~/.mpd/playlists without a config.
_mpd_dirs() {
  if [[ ! -f $1 ]]; then
    printf '%s\n' "$HOME/.mpd/playlists"
    return 0
  fi
  awk -v home="$HOME" '
    $1 ~ /^(playlist_directory|[a-z_]+_file)$/ {
      p = $0
      sub(/^[^"]*"/, "", p); sub(/".*$/, "", p)
      sub(/^~/, home, p)
      if ($1 != "playlist_directory") sub(/\/[^\/]*$/, "", p)
      if (p ~ /^\//) print p
    }' "$1" | sort -u
}

step_run() {
  if is_wsl; then
    ui_skipped "mpd" "not under WSL"
    return 0
  fi
  if [[ ! -x $MPD_SYSTEM_BIN ]] && ! command -v mpd >/dev/null 2>&1 && ((!DRY_RUN)); then
    ui_skipped "mpd" "mpd not installed"
    return 0
  fi

  local rc=0 unit state link=$HOME/.local/bin/mpd d
  local conf=${XDG_CONFIG_HOME:-$HOME/.config}/mpd/mpd.conf
  for unit in mpd.service mpd.socket; do
    state=$(systemctl is-enabled "$unit" 2>/dev/null) || true
    if [[ $state == masked ]]; then
      ui_present "system $unit" "masked"
    elif [[ -z $state || $state == not-found ]]; then
      ui_present "system $unit" "not installed"
    elif ((DRY_RUN)); then
      ui_planned "system $unit" "stop and mask"
    else
      as_root systemctl disable --now "$unit" >/dev/null 2>&1 || true
      ui_run "mask system $unit" as_root systemctl mask "$unit" || rc=1
    fi
  done

  if [[ -e $link || -L $link ]]; then
    ui_present "~/.local/bin/mpd" "$(readlink "$link" || echo 'its own build')"
  elif [[ ! -x $MPD_SYSTEM_BIN ]]; then
    ui_skipped "~/.local/bin/mpd" "no $MPD_SYSTEM_BIN to link"
  elif ((DRY_RUN)); then
    ui_planned "~/.local/bin/mpd" "link to $MPD_SYSTEM_BIN"
  else
    mkdir -p "${link%/*}"
    ln -s "$MPD_SYSTEM_BIN" "$link" && ui_changed "~/.local/bin/mpd" "linked to $MPD_SYSTEM_BIN" || rc=1
  fi

  while IFS= read -r d; do
    if [[ -d $d ]]; then
      ui_present "${d/#$HOME/\~}" "exists"
    elif ((DRY_RUN)); then
      ui_planned "${d/#$HOME/\~}" "create"
    else
      mkdir -p "$d" && ui_changed "${d/#$HOME/\~}" "created" || rc=1
    fi
  done < <(_mpd_dirs "$conf")

  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "user mpd.service" "no systemd user manager"
    return "$rc"
  fi
  if systemctl --user is-enabled -q mpd.service 2>/dev/null; then
    ui_present "user mpd.service" "enabled"
  else
    ui_run "enable user mpd.service" systemctl --user enable mpd.service || rc=1
  fi
  if systemctl --user is-active -q mpd.service 2>/dev/null; then
    ui_present "user mpd.service" "running"
  else
    # restart also clears a failed start (a unit whose binary was missing)
    ui_run "start user mpd.service" systemctl --user restart mpd.service || rc=1
  fi
  return "$rc"
}

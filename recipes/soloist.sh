#!/usr/bin/env bash
# soloist: Spotify Soloist, Spotify's own headless Spotify Connect receiver.
# https://developer.spotify.com/documentation/soloist
#
# Spotify publishes one build per platform at a fixed URL and each build stops
# working 90 days after its build date (it exits with code 10), so the recipe
# compares the download's Last-Modified date with the installed binary's build
# date (`soloist --version`: "soloist 1.3.10.71 build ... (20261113) ...") and
# downloads only when a newer build is out; otherwise it prints the days left.
# soloist-update.timer (~/.config/systemd/user) runs it weekly.
#
# The binary goes to ~/.local/bin/soloist (SOLOIST_BIN). Spotify asks that the
# archive not be redistributed, so each host downloads its own. The user unit
# soloist.service (~/.config/systemd/user) reads the API key from
# ~/.local/share/soloist/api-key.env (SOLOIST_API_KEY=..., mode 600, outside
# the dotfiles): create it from developer.spotify.com/dashboard/soloist. Pair
# once from a phone's Spotify app (the Linux desktop app's pairing never
# completes: spotify/soloist#35). A running daemon keeps the old binary: after
# an update the recipe restarts it unless it is playing.

SOLOIST_BIN=${SOLOIST_BIN:-$HOME/.local/bin/soloist}
SOLOIST_URL=${SOLOIST_URL:-https://soloist-builds.spotifycdn.com/soloist_release_x86_64.tar.gz}
SOLOIST_LIFETIME_DAYS=90
SOLOIST_PROC=${SOLOIST_PROC:-/proc}

# soloist_build_date: the installed build's date as YYYYMMDD, "none" when
# there is no binary, "unknown" when its version names no date.
soloist_build_date() {
  local v
  [[ -x $SOLOIST_BIN ]] || { echo none; return 0; }
  v=$("$SOLOIST_BIN" --version 2>/dev/null) || v=''
  if [[ $v =~ \(([0-9]{8})\) ]]; then
    echo "${BASH_REMATCH[1]}"
  else
    echo unknown
  fi
}

# soloist_remote_date: the published build's date (its Last-Modified) as
# YYYYMMDD; fails when the header cannot be read.
soloist_remote_date() {
  local lm
  lm=$(curl -fsSIL "$SOLOIST_URL" | tr -d '\r' | awk -F': ' 'tolower($1) == "last-modified" { v = $2 } END { print v }')
  [[ -n $lm ]] || return 1
  date -u -d "$lm" +%Y%m%d
}

# soloist_days_left YYYYMMDD: days until a build of that date expires.
soloist_days_left() {
  local built now
  built=$(date -u -d "$1" +%s) || return 1
  now=$(date -u +%s)
  echo $(((built + SOLOIST_LIFETIME_DAYS * 86400 - now) / 86400))
}

install() {
  local have remote tmp
  have=$(soloist_build_date)
  if ! remote=$(soloist_remote_date); then
    echo "soloist: cannot read the build date of $SOLOIST_URL" >&2
    return 1
  fi
  if [[ $have =~ ^[0-9]{8}$ ]] && ((remote <= have)); then
    printf 'soloist: build %s is the newest; %s days left\n' "$have" "$(soloist_days_left "$have")"
    return 0
  fi
  tmp=$(mktemp -d) || return 1
  if ! curl -fsSL -o "$tmp/soloist.tar.gz" "$SOLOIST_URL" ||
    ! tar -xzf "$tmp/soloist.tar.gz" -C "$tmp" soloist; then
    rm -rf "$tmp"
    echo "soloist: download or unpack failed" >&2
    return 1
  fi
  mkdir -p "${SOLOIST_BIN%/*}"
  # Beside it, then renamed: overwriting a running binary fails.
  command install -m 755 "$tmp/soloist" "$SOLOIST_BIN.new" && mv -f "$SOLOIST_BIN.new" "$SOLOIST_BIN"
  rm -rf "$tmp"
  printf 'soloist: %s -> %s\n' "$have" "$(soloist_build_date)"
  soloist_restart_if_idle
}

# soloist_restart_if_idle: when the running daemon is a replaced binary (its
# /proc exe link reads "(deleted)"), restart soloist.service unless it is
# playing; while it plays, say so and leave it (the weekly timer tries again).
soloist_restart_if_idle() {
  local pid exe status
  pid=$(systemctl --user show soloist -p MainPID --value 2>/dev/null) || return 0
  [[ -n $pid && $pid != 0 ]] || return 0
  exe=$(readlink "$SOLOIST_PROC/$pid/exe" 2>/dev/null) || return 0
  [[ $exe == *' (deleted)' ]] || return 0
  status=$("$SOLOIST_BIN" ctl now --json 2>/dev/null | jq -r '.status // empty' 2>/dev/null) || status=''
  if [[ $status == playing ]]; then
    echo 'soloist: the running daemon is the old build and is playing; systemctl --user restart soloist'
  else
    systemctl --user restart soloist && echo 'soloist: restarted on the new build'
  fi
}

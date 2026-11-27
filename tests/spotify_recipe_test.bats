#!/usr/bin/env bats
# recipes/spotify.sh: the ffmpeg 4.4 libraries the client needs for
# local files, and the update variant (upgrade, permissions, ffmpeg links,
# spicetify). sudo, dpkg-query, ldconfig and spicetify are stubs; the client is
# a file holding the library names the real binary has.

load helpers

setup() {
  export SHELL_ROOT="${SHELL_ROOT:-$HOME/.shell}"
  export NO_COLOR=1
  TMP=$(mktemp -d)
  mkdir -p "$TMP/bin" "$TMP/spotify/Apps" "$TMP/prefix/lib"
  export SPOTIFY_DIR="$TMP/spotify" SPOTIFY_FFMPEG_PREFIX="$TMP/prefix" CALLS="$TMP/calls"
  export PATH="$TMP/bin:$PATH"
  # the system has ffmpeg 7 (libavcodec.so.61)
  _stub ldconfig 'echo "	libavcodec.so.61 (libc6,x86-64) => /usr/lib/x86_64-linux-gnu/libavcodec.so.61"'
  _stub sudo 'echo "sudo $*" >>"$CALLS"'
  _client 54 56 57 58
  touch "$TMP/prefix/lib/"{libavcodec.so.58,libavformat.so.58,libavutil.so.56,libswresample.so.3}
  echo 4.4.5 >"$TMP/prefix/.version"
}

teardown() {
  rm -rf "$TMP"
}

_stub() {
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$TMP/bin/$1"
  chmod +x "$TMP/bin/$1"
}

# a client binary that names these avcodec versions, NUL separated like strings in an ELF
_client() {
  local v
  for v in "$@"; do printf 'libavcodec.so.%s\0libavformat.so.%s\0' "$v" "$v"; done >"$SPOTIFY_DIR/spotify"
}

# run a recipe function with the build replaced by a recorder
_recipe() {
  run bash -c 'set -euo pipefail; source "$PROVISION_ROOT/recipes/spotify.sh"
    spotify_ffmpeg_build() { echo build >>"$CALLS"; echo 4.4.5 >"$SPOTIFY_FFMPEG_PREFIX/.version"; }
    '"$1"
}

@test "spotify recipe: ffmpeg pinned with its checksum, variants listed by recipe" {
  f="$PROVISION_ROOT/recipes/spotify.sh"
  grep -qE '^SPOTIFY_FFMPEG=[0-9]+\.[0-9]+\.[0-9]+$' "$f"
  grep -qE '^SPOTIFY_FFMPEG_SHA256=[0-9a-f]{64}$' "$f"
  grep -qF 'sha256sum -c -' "$f"
  run "$PROVISION_ROOT/bin/recipe" install -n -f --variant update spotify
  [ "$status" -eq 0 ]
  [[ $output == *spotify_spicetify* ]]
  run "$PROVISION_ROOT/bin/recipe" install -n -f --variant ffmpeg spotify
  [ "$status" -eq 0 ]
}

@test "spotify recipe: a client wanting ffmpeg 4.x gets the built libraries linked, without a rebuild" {
  _recipe spotify_ffmpeg
  [ "$status" -eq 0 ]
  [[ $output == *"linked libavcodec.so.58"* ]]
  [ "$(readlink "$SPOTIFY_DIR/libavformat.so.58")" = "$TMP/prefix/lib/libavformat.so.58" ]
  [ "$(readlink "$SPOTIFY_DIR/libswresample.so.3")" = "$TMP/prefix/lib/libswresample.so.3" ]
  [ ! -e "$CALLS" ]
}

@test "spotify recipe: libraries of another ffmpeg version are built again" {
  echo 4.4.4 >"$TMP/prefix/.version"
  _recipe spotify_ffmpeg
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = build ]
  [ -L "$SPOTIFY_DIR/libavcodec.so.58" ]
}

@test "spotify recipe: nothing linked when the client loads the system's ffmpeg" {
  _client 58 59 60 61
  _recipe spotify_ffmpeg
  [ "$status" -eq 0 ]
  [[ $output == *"loads the system's ffmpeg"* ]]
  [ ! -e "$SPOTIFY_DIR/libavcodec.so.58" ]
}

@test "spotify recipe: a warning, not a failure, when the client no longer takes ffmpeg 4.x" {
  _client 59 60
  _recipe spotify_ffmpeg
  [ "$status" -eq 0 ]
  [[ $output == *"wants libavcodec.so.{59,60}, not .58"* ]]
  [ ! -e "$SPOTIFY_DIR/libavcodec.so.58" ]
}

@test "spotify recipe: update upgrades, opens the directory to spicetify, links, and re-applies spicetify" {
  _stub dpkg-query 'n=$(cat "$CALLS.dpkg" 2>/dev/null || echo 0); echo $((n + 1)) >"$CALLS.dpkg"; [ "$n" -eq 0 ] && echo 1.2.63 || echo 1.2.70'
  # a backup of the old client is refused, so it is restored and taken again
  _stub spicetify 'echo "spicetify $*" >>"$CALLS"; [ "$1" != backup ]'
  _recipe install_update
  [ "$status" -eq 0 ]
  [[ $output == *"spotify-client 1.2.63 -> 1.2.70"* ]]
  [ -L "$SPOTIFY_DIR/libavcodec.so.58" ]
  expected="sudo apt-get update
sudo apt-get install -y --only-upgrade spotify-client
sudo chmod a+wr $SPOTIFY_DIR
sudo chmod -R a+wr $SPOTIFY_DIR/Apps
spicetify backup apply
spicetify restore backup apply"
  [ "$(cat "$CALLS")" = "$expected" ]
}

@test "spotify recipe: update without spicetify leaves the client unpatched and says so" {
  _stub dpkg-query 'echo 1.2.63'
  export TMP
  _recipe 'HOME="$TMP" PATH="$TMP/bin:/usr/bin:/bin" install_update'
  [ "$status" -eq 0 ]
  [[ $output == *"spicetify not installed"* ]]
  [[ $output == *"already the newest"* ]]
}

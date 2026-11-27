#!/usr/bin/env bash
# spotify: desktop client from Spotify's apt repo (spicetify patches this one).
# https://www.spotify.com/download/linux/
#
# Spotify rotates the repo signing key; if apt reports NO_PUBKEY, take the
# current pubkey_<id>.gpg name from the download page above.
#
# Local files: the client plays them through ffmpeg libraries it loads at run
# time, and only the versions it was built for (1.2.63: libavcodec.so.54 to .58,
# ffmpeg 4.x and older). On a newer system ffmpeg it lists local files but
# cannot play them, so spotify_ffmpeg builds a minimal ffmpeg 4.4 (audio
# decoders only, no external libraries) into SPOTIFY_FFMPEG_PREFIX and links its
# libraries into the client's directory, where it looks first (RUNPATH $ORIGIN).
#
#   recipe install spotify                         client, then the ffmpeg libraries
#   recipe install -f spotify --variant ffmpeg     the ffmpeg libraries alone
#   recipe install -f spotify --variant update     upgrade the client and put back what an
#                                                  upgrade undoes (or: spotify.update)
SPOTIFY_KEY=${SPOTIFY_KEY:-pubkey_5384CE82BA52C83A.gpg}  # valid 2025-11-21 to 2027-02-14
SPOTIFY_DIR=${SPOTIFY_DIR:-/usr/share/spotify}
SPOTIFY_FFMPEG=4.4.5
SPOTIFY_FFMPEG_SHA256=f9514e0d3515aee5a271283df71636e1d1ff7274b15853bcd84e144be416ab07
SPOTIFY_FFMPEG_PREFIX=${SPOTIFY_FFMPEG_PREFIX:-$HOME/.local/lib/spotify-ffmpeg}
SPOTIFY_FFMPEG_LIBS=(libavcodec.so.58 libavformat.so.58 libavutil.so.56 libswresample.so.3)

install() {
  curl -sS "https://download.spotify.com/debian/$SPOTIFY_KEY" |
    sudo gpg --dearmor --yes -o /etc/apt/trusted.gpg.d/spotify.gpg
  echo "deb https://repository.spotify.com stable non-free" | sudo tee /etc/apt/sources.list.d/spotify.list
  sudo apt-get update
  sudo apt-get install -y spotify-client
  spotify_ffmpeg
}

install_snap() {
  sudo snap install spotify
}

install_ffmpeg() {
  spotify_ffmpeg
}

# After an upgrade dpkg has reset the directory's permissions (spicetify needs
# to write there) and spicetify's patches are gone; the ffmpeg links, files
# dpkg does not own, survive, but the new client may want other versions.
install_update() {
  local before after
  before=$(dpkg-query -W -f='${Version}' spotify-client)
  sudo apt-get update
  sudo apt-get install -y --only-upgrade spotify-client
  after=$(dpkg-query -W -f='${Version}' spotify-client)
  spotify_permissions
  spotify_ffmpeg
  spotify_spicetify
  if [[ $before == "$after" ]]; then
    echo "spotify-client $after: already the newest, patches applied again"
  else
    echo "spotify-client $before -> $after"
  fi
}

# the directory and its Apps writable for spicetify (its install docs)
spotify_permissions() {
  sudo chmod a+wr "$SPOTIFY_DIR"
  sudo chmod -R a+wr "$SPOTIFY_DIR/Apps"
}

# spicetify's patches on the new client: a fresh backup of it, then apply; a
# backup of the old version is refused, so it is restored and taken again.
# SPOTIFY_SPICETIFY_UPGRADE=1 also updates the spicetify CLI first.
spotify_spicetify() {
  local bin
  bin=$(command -v spicetify || echo "$HOME/.spicetify/spicetify")
  if [[ ! -x $bin ]]; then
    echo "spicetify not installed (recipe install spicetify), the client stays unpatched"
    return 0
  fi
  [[ ${SPOTIFY_SPICETIFY_UPGRADE:-0} == 1 ]] && "$bin" upgrade
  "$bin" backup apply || "$bin" restore backup apply
}

# avcodec major versions the client loads, from the library names in its binary
spotify_avcodec_versions() {
  { grep -aoE 'libavcodec\.so\.[0-9]+' "$SPOTIFY_DIR/spotify" || true; } | sed 's/.*\.so\.//' | sort -un
}

# avcodec major versions the system has
system_avcodec_versions() {
  { ldconfig -p | grep -oE 'libavcodec\.so\.[0-9]+ ' || true; } | sed 's/.*\.so\.//; s/ //' | sort -un
}

# the ffmpeg 4.4 libraries in the client's directory, built first when missing;
# nothing when the client loads the system's ffmpeg, a warning when it no longer
# takes ffmpeg 4.x
spotify_ffmpeg() {
  local wanted system
  wanted=$(spotify_avcodec_versions)
  system=$(system_avcodec_versions)
  if [[ -n $system ]] && grep -qxF -f <(printf '%s\n' "$system") <<<"$wanted"; then
    echo "the client loads the system's ffmpeg (libavcodec.so.$(head -1 <<<"$system")), nothing to link"
    return 0
  fi
  if ! grep -qx 58 <<<"$wanted"; then
    echo "warning: the client wants libavcodec.so.{$(paste -sd, <<<"$wanted")}, not .58:" \
      "local files will not play; update SPOTIFY_FFMPEG in this recipe" >&2
    return 0
  fi
  if [[ $(cat "$SPOTIFY_FFMPEG_PREFIX/.version" 2>/dev/null) != "$SPOTIFY_FFMPEG" ]]; then
    spotify_ffmpeg_build
  fi
  spotify_ffmpeg_link
}

spotify_ffmpeg_link() {
  local lib
  for lib in "${SPOTIFY_FFMPEG_LIBS[@]}"; do
    ln -sfn "$SPOTIFY_FFMPEG_PREFIX/lib/$lib" "$SPOTIFY_DIR/$lib"
  done
  echo "linked ${SPOTIFY_FFMPEG_LIBS[*]} into $SPOTIFY_DIR"
}

# Builds in RECIPE_TMP. Each library needs RUNPATH $ORIGIN to find the others
# next to it: configure runs --extra-ldflags through eval and make expands $$
# twice on the way to the link, so it goes into the generated config.mak as
# \$$$$ORIGIN instead, and the result is checked.
spotify_ffmpeg_build() {
  local src="ffmpeg-$SPOTIFY_FFMPEG" asm=()
  command -v nasm >/dev/null || asm=(--disable-x86asm)
  fetch "https://ffmpeg.org/releases/$src.tar.xz" >/dev/null
  echo "$SPOTIFY_FFMPEG_SHA256  $src.tar.xz" | sha256sum -c -
  tar -xf "$src.tar.xz"
  cd "$src" || return 1
  ./configure --prefix="$SPOTIFY_FFMPEG_PREFIX" --enable-shared --disable-static \
    --disable-programs --disable-doc --disable-avdevice --disable-swscale --disable-postproc \
    --disable-avfilter --disable-network --disable-autodetect --disable-everything "${asm[@]}" \
    --enable-decoder=mp3,mp3float,aac,alac,flac,vorbis --enable-demuxer=mp3,mov,flac,ogg,aac \
    --enable-parser=mpegaudio,aac,flac,vorbis --enable-protocol=file --enable-swresample >/dev/null
  # shellcheck disable=SC2016 # a literal $ORIGIN for the linker
  sed -i 's/^LDFLAGS=/LDFLAGS= -Wl,-rpath,\\$$$$ORIGIN/' ffbuild/config.mak
  make -j"$(nproc)" >/dev/null
  rm -rf "$SPOTIFY_FFMPEG_PREFIX"
  make install >/dev/null
  # shellcheck disable=SC2016
  readelf -d "$SPOTIFY_FFMPEG_PREFIX/lib/libavformat.so.58" | grep -qF 'Library runpath: [$ORIGIN]' || {
    echo "libavformat.so.58 lacks RUNPATH \$ORIGIN, the libraries would not find each other" >&2
    return 1
  }
  echo "$SPOTIFY_FFMPEG" >"$SPOTIFY_FFMPEG_PREFIX/.version"
}

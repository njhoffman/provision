#!/usr/bin/env bash
# pt: PassMark PerformanceTest for Linux. Past scores per host live in
# ~/.shell/notes/hardware.md.
# https://www.passmark.com/products/pt_linux/
#
# The binary links libncurses.so.5, which Ubuntu 25.10 and Debian trixie no
# longer ship. Debian bookworm's libncurses5/libtinfo5 (the real ABI 5 builds,
# not symlinks to ncurses 6, whose WINDOW layout differs) go into a private
# /usr/local/lib/pt next to the binary; /usr/local/bin/pt is a wrapper that
# points LD_LIBRARY_PATH there. pt runs `sudo dmidecode -t 17` itself for
# memory details, so expect a sudo prompt.
# shellcheck disable=SC2032,SC2033 # sudo runs /usr/bin/install, not the recipe function

install() {
  local dir=/usr/local/lib/pt bin=/usr/local/bin/pt f
  sudo apt-get install -y unzip
  RECIPE_TMP=${RECIPE_TMP:-$(mktemp -d)}
  cd "$RECIPE_TMP" || return
  # snapshot.debian.org serves files by SHA-1, so these URLs never move.
  curl -fL -o libncurses5.deb https://snapshot.debian.org/file/a1f2f79e2120547d89878541c199f1452c47b3b6
  curl -fL -o libtinfo5.deb https://snapshot.debian.org/file/24ca0597b4367dc12560a1f0a5c6de9b15a14691
  sha256sum -c - <<'SUMS'
02f4f7f52c4ce2fc4021793a931bfd85f7870554b8e4d56576d73a4ed0bdb390  libncurses5.deb
dd347f794e651039e7b4c391f86c674fed7f415b3dca6b0937beb0d470f09c1a  libtinfo5.deb
SUMS
  dpkg-deb -x libncurses5.deb x && dpkg-deb -x libtinfo5.deb x
  sudo install -d "$dir"
  sudo cp -a x/lib/x86_64-linux-gnu/libncurses.so.5* x/lib/x86_64-linux-gnu/libtinfo.so.5* "$dir/"

  if f=$(fetch https://www.passmark.com/downloads/pt_linux_x64.zip); then
    unzip -o "$f"
    sudo install PerformanceTest/pt_linux_x64 "$dir/pt_linux_x64"
  elif [[ $(head -c4 "$bin" 2>/dev/null) == $'\x7fELF' ]]; then
    echo "download failed; reusing the binary already at $bin" >&2
    sudo mv "$bin" "$dir/pt_linux_x64"
  elif [[ ! -x $dir/pt_linux_x64 ]]; then
    echo "download failed: get pt_linux_x64.zip in a browser, then: unzip it and sudo install PerformanceTest/pt_linux_x64 $dir/" >&2
    return 1
  fi

  # shellcheck disable=SC2016 # $LD_LIBRARY_PATH and $@ belong to the wrapper
  printf '#!/bin/sh\nLD_LIBRARY_PATH=%s${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} exec %s/pt_linux_x64 "$@"\n' "$dir" "$dir" |
    sudo tee "$bin" >/dev/null
  sudo chmod 755 "$bin"

  if LD_LIBRARY_PATH=$dir ldd "$dir/pt_linux_x64" | grep 'not found'; then
    echo "pt is missing the libraries above" >&2
    return 1
  fi
}

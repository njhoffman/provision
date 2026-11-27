#!/usr/bin/env bash
# dunst: lightweight notification daemon, newest release built from source
# into /usr/local (binary, dunstctl, dunstify, systemd user unit, D-Bus
# service file). Select it with `notify-daemon use dunst`. SYSTEMD=1 because
# the Makefile otherwise decides from pkg-config's systemd.pc (systemd-dev),
# and without it installs no unit. Everything lands under /usr/local, apart
# from the apt package's files, so `apt-get remove dunst` afterwards is safe.
# https://github.com/dunst-project/dunst

install() {
  sudo apt-get install -y build-essential pkg-config git jq libdbus-1-dev libx11-dev libxinerama-dev \
    libxrandr-dev libxss-dev libxext-dev libglib2.0-dev libpango1.0-dev libgdk-pixbuf-2.0-dev \
    libnotify-dev libwayland-dev wayland-protocols
  local tag
  tag=$(curl -fsSL https://api.github.com/repos/dunst-project/dunst/releases/latest | jq -r .tag_name)
  RECIPE_TMP=${RECIPE_TMP:-$(mktemp -d)}
  git clone --depth 1 --branch "$tag" https://github.com/dunst-project/dunst "$RECIPE_TMP/dunst"
  cd "$RECIPE_TMP/dunst" || return
  make SYSTEMD=1
  sudo make install SYSTEMD=1
  systemctl --user daemon-reload
}

install_apt() {
  sudo apt-get install -y dunst
}

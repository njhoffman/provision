#!/usr/bin/env bash
# mpv: player, plus purarue's socket helpers and watch-history daemon.
# https://mpv.io, https://github.com/purarue/mpv-sockets,
# https://github.com/purarue/mpv-history-daemon (prune old data: https://github.com/purarue/bleanser)

install() {
  sudo apt-get install -y mpv
}

configure() {
  src purarue/mpv-sockets
  make
  uv tool install mpv-history-daemon
}

install_source() {
  sudo apt-get install -y meson ninja-build
  src mpv-player/mpv
  meson setup build
  meson compile -C build
  sudo meson install -C build
}

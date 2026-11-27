#!/usr/bin/env bash
# mpd: Music Player Daemon as a systemd user service, configured by
# ~/.config/mpd/mpd.conf. It runs as the user so its PulseAudio output reaches
# the user's own pulse server; the distro's system service and socket are
# masked so they cannot compete for port 6600. Clients: mpc, ncmpcpp (deploy
# installs both). Deploy does the same by default (the mpd apt row and step
# 76-mpd), linking ~/.local/bin/mpd, which the dotfiles' user unit runs.
# https://mpd.readthedocs.io/en/latest/user.html
#
# Source build (newer than the distro): src MusicPlayerDaemon/MPD, then
#   meson setup output/release --buildtype=debugoptimized -Db_ndebug=true -Dsysconfdir=/etc
#   ninja -C output/release && sudo ninja -C output/release install
# with the decoder/output -dev packages from the MPD user manual.

install() {
  sudo apt-get install -y mpd
}

configure() {
  sudo systemctl disable --now mpd.service mpd.socket 2>/dev/null || true
  sudo systemctl mask mpd.service mpd.socket
  mkdir -p ~/.mpd/playlists && touch ~/.mpd/tag_cache
  # Fifo sink for visualizers (vis, glava, ncmpcpp) is configured in mpd.conf:
  #   audio_output { type "fifo" name "visualizer" path "/tmp/mpd.fifo" format "44100:16:2" }
  systemctl --user enable --now mpd.service
}

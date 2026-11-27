#!/usr/bin/env bash
# mopidy: music server with the mpd, spotify and beets extensions.
# https://docs.mopidy.com/stable/installation/debian/
#
# Spotify needs a client id/secret from https://mopidy.com/ext/spotify/#authentication
# (written to the [spotify] section of ~/.config/mopidy/mopidy.conf).
# mopidy-beets talks to `beet web` (recipe install beet).
# Running as a system service instead: sudo systemctl enable mopidy, with
# /etc/mopidy/mopidy.conf linked to ~/.config/mopidy/mopidy.conf.

install() {
  sudo mkdir -p /etc/apt/keyrings
  sudo wget -q -O /etc/apt/keyrings/mopidy-archive-keyring.gpg https://apt.mopidy.com/mopidy.gpg
  sudo wget -q -O /etc/apt/sources.list.d/mopidy.list https://apt.mopidy.com/bookworm.list
  sudo apt-get update
  sudo apt-get install -y mopidy mopidy-mpd gstreamer1.0-plugins-base-apps
  uv tool install mopidy --with Mopidy-MPD --with Mopidy-Spotify --with Mopidy-Beets
}

configure() {
  xdg-open https://mopidy.com/ext/spotify/#authentication >/dev/null 2>&1 || true
  mopidy config >/dev/null
  mopidy deps | head -n 20
}

#!/usr/bin/env bash
# beet: beets music library manager with the plugins in ~/.config/beets.
# https://beets.readthedocs.io
#
# replaygain backend: ffmpeg; lastgenre/lastimport: pylast; mpdstats: python-mpd2;
# web (beet web, used by mopidy-beets): flask. (The popularity plugin, abba23/beets-popularity, is gone.)

install() {
  sudo apt-get install -y ffmpeg
  uv tool install beets --with pylast --with python-mpd2 --with flask --with requests
}

configure() {
  mkdir -p ~/.beets
  touch ~/.beets/musiclibrary.db
}

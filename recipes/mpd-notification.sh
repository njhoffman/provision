#!/usr/bin/env bash
# mpd-notification: desktop notification (with cover art) on mpd track change.
# https://github.com/eworm-de/mpd-notification

install() {
  sudo apt-get install -y libiniparser-dev libmpdclient-dev libnotify-dev libavformat-dev libmagic-dev
  src eworm-de/mpd-notification
  make
  sudo make install
}

configure() {
  systemctl --user enable --now mpd-notification
}

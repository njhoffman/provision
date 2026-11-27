#!/usr/bin/env bash
# steam: with the i386 architecture it needs. Rocksmith 2014 setup (Proton,
# JACK, WineASIO, RS_ASIO): ~/.shell/notes/rocksmith.md.

install() {
  sudo dpkg --add-architecture i386
  sudo add-apt-repository -y multiverse 2>/dev/null || true
  sudo apt-get update
  sudo apt-get install -y steam-installer || sudo apt-get install -y steam
}

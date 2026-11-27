#!/usr/bin/env bash
# spotifyd: Spotify Connect daemon, run as a systemd user service.
# https://github.com/Spotifyd/spotifyd  (config: ~/.config/spotifyd/spotifyd.conf)

install() {
  sudo apt-get install -y libasound2-dev libssl-dev pkg-config libdbus-1-dev
  cargo install --locked spotifyd
}

configure() {
  mkdir -p ~/.config/systemd/user
  src Spotifyd/spotifyd
  sed "s|/usr/bin/spotifyd|$HOME/.cargo/bin/spotifyd|" contrib/spotifyd.service >~/.config/systemd/user/spotifyd.service
  systemctl --user daemon-reload
  systemctl --user enable --now spotifyd.service
}

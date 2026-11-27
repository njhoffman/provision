#!/usr/bin/env bash
# runst: minimal notification daemon written in Rust, newest crates.io release.
# It has no systemd unit: `notify-daemon use runst` starts it directly.
# Config: ~/.config/runst/runst.toml (defaults:
# https://github.com/orhun/runst/blob/main/config/runst.toml).
# https://github.com/orhun/runst

install() {
  sudo apt-get install -y pkg-config libglib2.0-dev libpango1.0-dev libcairo2-dev
  cargo install --locked runst
}

#!/usr/bin/env bash
# nnn: file manager, plus the upstream plugin set in ~/.config/nnn/plugins.
# https://github.com/jarun/nnn

install() {
  sudo apt-get install -y nnn
}

install_source() {
  sudo apt-get install -y pkg-config libncursesw5-dev libreadline-dev
  src jarun/nnn
  sudo make strip install
}

configure() {
  curl -Ls https://raw.githubusercontent.com/jarun/nnn/master/plugins/getplugs | sh
}

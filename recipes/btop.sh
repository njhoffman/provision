#!/usr/bin/env bash
# btop: resource monitor, built from source so C-b / C-f page through lists.
# https://github.com/aristocratos/btop

install() {
  sudo apt-get install -y coreutils sed git build-essential
  src aristocratos/btop
  # Local patch: in src/btop_input.cpp add to the key map
  #   {"\x02", "page_up"}, {"\x06", "page_down"},
  make
  sudo make install
  sudo make setuid
}

install_apt() {
  sudo apt-get install -y btop
}

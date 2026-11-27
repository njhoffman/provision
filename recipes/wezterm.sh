#!/usr/bin/env bash
# wezterm: from the official apt repo, plus the wezterm terminfo (undercurl:
# printf "\x1b[58:2::255:0:0m\x1b[4:3mcurly\x1b[0m\n").
# https://wezterm.org/install/linux.html

install() {
  apt_repo wezterm-fury https://apt.fury.io/wez/gpg.key "deb [signed-by={keyring}] https://apt.fury.io/wez/ * *"
  sudo apt-get install -y wezterm
}

install_appimage() {
  mkdir -p ~/.local/bin
  curl -fL -o ~/.local/bin/wezterm https://github.com/wez/wezterm/releases/download/nightly/WezTerm-nightly-Ubuntu20.04.AppImage
  chmod +x ~/.local/bin/wezterm
}

configure() {
  local t
  t=$(mktemp)
  curl -fsSL -o "$t" https://raw.githubusercontent.com/wez/wezterm/main/termwiz/data/wezterm.terminfo
  tic -x -o ~/.terminfo "$t"
  rm -f "$t"
}

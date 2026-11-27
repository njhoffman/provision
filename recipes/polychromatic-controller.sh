#!/usr/bin/env bash
# polychromatic-controller: GUI for Razer devices over openrazer. This host's
# device is USB 1532:02b9 (lsusb). CLI alternative: uv tool install razer-cli.
# https://github.com/openrazer/openrazer, https://github.com/polychromatic/polychromatic

install() {
  sudo add-apt-repository -y ppa:openrazer/stable
  sudo add-apt-repository -y ppa:polychromatic/stable
  sudo apt-get update
  sudo apt-get install -y openrazer-meta polychromatic
}

configure() {
  sudo gpasswd -a "$USER" plugdev
  echo "log out and back in for plugdev, then: systemctl --user enable --now openrazer-daemon"
}

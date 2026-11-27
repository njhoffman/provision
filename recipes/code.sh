#!/usr/bin/env bash
# code: Visual Studio Code from Microsoft's apt repo.
# https://code.visualstudio.com/docs/setup/linux

install() {
  sudo apt-get install -y wget gpg apt-transport-https
  apt_repo vscode https://packages.microsoft.com/keys/microsoft.asc \
    "deb [arch=amd64,arm64,armhf signed-by={keyring}] https://packages.microsoft.com/repos/code stable main"
  sudo apt-get install -y code
}

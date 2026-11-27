#!/usr/bin/env bash
# postman: desktop app in ~/.local/opt/Postman with a desktop entry, plus the CLI.
# https://www.postman.com/downloads/

install() {
  cd "$(mktemp -d)" || return 1
  curl -fL -o postman.tar.gz https://dl.pstmn.io/download/latest/linux_64
  mkdir -p ~/.local/opt
  rm -rf ~/.local/opt/Postman
  tar -xzf postman.tar.gz -C ~/.local/opt
  desktop_entry postman <<EOF
[Desktop Entry]
Name=Postman
Exec=$HOME/.local/opt/Postman/app/Postman %U
Icon=$HOME/.local/opt/Postman/app/resources/app/assets/icon.png
Terminal=false
Type=Application
Categories=Development;
EOF
}

install_cli() {
  curl -o- https://dl-cli.pstmn.io/install/linux64.sh | sh
}

#!/usr/bin/env bash
# gpg-tui: manage GnuPG keys in a TUI.
# https://github.com/orhun/gpg-tui
#
# Docker: docker run --rm -it -v ~/.gnupg:/app/.gnupg --user 1000:1000 orhunp/gpg-tui --homedir /app/.gnupg

install() {
  sudo apt-get install -y libgpgme-dev libgpg-error-dev libxcb-shape0-dev libxcb-xfixes0-dev
  cargo install --locked gpg-tui
}

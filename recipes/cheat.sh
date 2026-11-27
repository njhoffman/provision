#!/usr/bin/env bash
# cheat: personal cheatsheets, plus the community set.
# https://github.com/cheat/cheat
#
# Related: cht.sh (curl cht.sh/<lang>/<query>, /1 /2 for alternate answers,
# :learn pages; scripts/cht wraps it), tldr (tealdeer), navi, devhints.io,
# https://github.com/gnebbia/kb, https://github.com/srsudar/eg

install() {
  go install github.com/cheat/cheat/cmd/cheat@latest
}

configure() {
  local dest=~/.config/cheat/cheatsheets/community
  [[ -d $dest ]] || git clone https://github.com/cheat/cheatsheets "$dest"
}

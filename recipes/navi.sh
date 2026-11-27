#!/usr/bin/env bash
# navi: interactive cheatsheets, plus the community repos used before.
# https://github.com/denisidoro/navi

install() {
  cargo install --locked navi
}

configure() {
  local repo
  for repo in denisidoro/cheats denisidoro/navi-tldr-pages denisidoro/dotfiles \
    mrVanDalo/navi-cheats chazeon/my-navi-cheats caojianhua/MyCheat Kidman1670/cheats \
    isene/cheats m42martin/navi-cheats infosecstreams/cheat.sheets; do
    navi repo add "$repo" || true
  done
  # Keep them fresh (crontab -e):
  #   0 11 * * * bash -c 'for d in "$(navi info cheats-path)"/*/; do git -C "$d" pull -q; done'
}

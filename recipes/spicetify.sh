#!/usr/bin/env bash
# spicetify: theme and extend the Spotify desktop client, plus the marketplace.
# Needs the apt Spotify (recipe install spotify), not the snap.
# https://spicetify.app/docs/getting-started
# Themes: https://github.com/spicetify/spicetify-themes (current_theme Dreary,
# color_scheme deeper).

# Its installer appends `export PATH=...` to the rc file $SHELL names, and
# ~/.zshrc is a link to ~/.shell/rc/zshrc, so it edited the repo.
# env/paths.sh already adds ~/.spicetify; with SHELL=/bin/sh the installer
# only prints how to add it.
install() {
  curl -fsSL https://raw.githubusercontent.com/spicetify/cli/main/install.sh | SHELL=/bin/sh sh
}

configure() {
  sudo chmod a+wr /usr/share/spotify
  sudo chmod -R a+wr /usr/share/spotify/Apps
  spicetify backup apply
  curl -fsSL https://raw.githubusercontent.com/spicetify/marketplace/main/resources/install.sh | sh
  spicetify config custom_apps marketplace
  spicetify apply
}

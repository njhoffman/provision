#!/usr/bin/env bash
# firefox: Mozilla's release tarball in /opt (self-updating, no snap), with
# Mozilla's desktop file. Developer Edition: product=firefox-devedition-latest-ssl.
# https://support.mozilla.org/kb/install-firefox-linux
# Policies/autoconfig: https://support.mozilla.org/kb/customizing-firefox-using-autoconfig

FIREFOX_PRODUCT=${FIREFOX_PRODUCT:-firefox-latest-ssl}

install() {
  cd "$(mktemp -d)" || return 1
  curl -fL -o firefox.tar.xz "https://download.mozilla.org/?product=$FIREFOX_PRODUCT&os=linux64&lang=en-US"
  sudo rm -rf /opt/firefox
  sudo tar -xf firefox.tar.xz -C /opt
  sudo ln -sf /opt/firefox/firefox /usr/local/bin/firefox
  sudo curl -fsSLo /usr/local/share/applications/firefox.desktop \
    https://raw.githubusercontent.com/mozilla/sumo-kb/main/install-firefox-linux/firefox.desktop
}

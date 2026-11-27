#!/usr/bin/env bash
# filebot: media renamer from the FileBot apt repo, activated with a license
# file (~/.filebot.psm; keep it out of git).
# https://www.filebot.net/download.html

install() {
  apt_repo filebot https://raw.githubusercontent.com/filebot/plugins/master/gpg/maintainer.pub \
    "deb [arch=all signed-by={keyring}] https://get.filebot.net/deb/ universal main"
  sudo apt-get install -y --install-recommends default-jre openjfx zenity mediainfo libchromaprint-tools p7zip-full filebot
}

configure() {
  if [[ -r ~/.filebot.psm ]]; then filebot --license ~/.filebot.psm; else echo "put the license at ~/.filebot.psm, then: filebot --license ~/.filebot.psm"; fi
  filebot -script fn:sysinfo
}

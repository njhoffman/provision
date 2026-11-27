#!/usr/bin/env bash
# speedtest: Ookla speedtest CLI.
# https://www.speedtest.net/apps/cli
#
# The packagecloud script writes a list for the current codename; when Ookla
# has no build for it yet, edit /etc/apt/sources.list.d/ookla_speedtest-cli.list
# to an older codename (jammy worked when lunar was missing).

install() {
  curl -s https://packagecloud.io/install/repositories/ookla/speedtest-cli/script.deb.sh | sudo bash
  sudo apt-get install -y speedtest
}

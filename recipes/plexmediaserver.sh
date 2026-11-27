#!/usr/bin/env bash
# plexmediaserver: Plex Media Server from Plex's apt repo; web UI on :32400/web.
# https://support.plex.tv/articles/235974187-enable-repository-updating-for-supported-linux-server-distributions/

install() {
  apt_repo plexmediaserver https://downloads.plex.tv/plex-keys/PlexSign.key \
    "deb [signed-by={keyring}] https://repo.plex.tv/deb public main"
  sudo apt-get install -y plexmediaserver
  systemctl status --no-pager plexmediaserver
}

#!/usr/bin/env bash
# ytfzf: search YouTube with fzf, play with mpv (needs yt-dlp: recipe install yt-dlp).
# https://github.com/pystardust/ytfzf

install() {
  sudo apt-get install -y mpv jq curl
  src pystardust/ytfzf
  sudo make install doc
}

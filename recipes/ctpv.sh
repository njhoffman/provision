#!/usr/bin/env bash
# ctpv: file previewer for lf/ranger. Each file type needs one backend:
#   any: exiftool cat        archive: atool         audio/video: ffmpegthumbnailer ffmpeg
#   diff: delta colordiff     font: fontimage        gpg: gpg
#   html: elinks lynx w3m     image: ueberzug chafa  json: jq
#   markdown: mdcat           office: libreoffice    pdf: pdftoppm
#   svg: convert              text: bat highlight    torrent: transmission-show
# https://github.com/NikitaIvanovV/ctpv

install() {
  sudo apt-get install -y libcrypt-dev libmagic-dev libx11-dev libxext-dev libxres-dev chafa ffmpegthumbnailer
  src NikitaIvanovV/ctpv
  make
  sudo make install
}

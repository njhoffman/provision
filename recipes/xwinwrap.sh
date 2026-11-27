#!/usr/bin/env bash
# xwinwrap: put an image, gif or video on the desktop root window.
# https://github.com/r00tdaemon/xwinwrap (formerly aliases/programs/xwinwrap/install.sh)
#
# Usage:
#   xwinwrap -g 400x400 -ni -s -nf -b -un -argb -sh circle -- gifview -w WID mygif.gif -a
#   xwinwrap -fs -fdt -ni -b -nf -un -o 1.0 -debug -- mpv -wid WID --loop --no-audio ~/Videos/video.mp4
#   (-o sets the opacity; gifview -w WID ~/mygif.gif -a works the same way)
# Without mouse controls, driving mpv over a socket (needs socat):
#   xwinwrap -fs -fdt -ni -b -nf -un -o 1.0 -- mpv -wid WID --loop --no-audio \
#     ~/Pictures/1.mp4 --input-ipc-server=/tmp/mpvsocket
#   echo '{"command": ["cycle", "pause"]}' | socat - /tmp/mpvsocket
# Plain mpv on the root window: get its id (xwininfo -root) and pass it as --wid:
#   mpv --no-osc --no-osd-bar --quiet --screen=0 --wid=0x1400013 --loop yourfile.*

install() {
  sudo apt-get install -y xorg-dev build-essential libx11-dev x11proto-xext-dev \
    libxrender-dev libxext-dev mpv gifsicle
  src r00tdaemon/xwinwrap
  make
  sudo make install
  make clean
}

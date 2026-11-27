#!/usr/bin/env bash
# redshift: color temperature by time of day, autostarted with a fixed
# location so it needs no geoclue.
# http://jonls.dk/redshift/
#
# Other ways to start it: redshift-gtk tray "Autostart", or the user units
# redshift.service / redshift-gtk.service (pick one; they Restart=always and
# need Xorg up first, so without a display manager prefer autostart).

REDSHIFT_ARGS=${REDSHIFT_ARGS:--l 32.1:-97.2 -t 6500:3200 -g 0.8 -m randr}

install() {
  sudo apt-get install -y redshift-gtk
}

configure() {
  mkdir -p ~/.config/autostart
  sed "s|^Exec=.*|Exec=redshift $REDSHIFT_ARGS|" /usr/share/applications/redshift.desktop >~/.config/autostart/redshift.desktop
}

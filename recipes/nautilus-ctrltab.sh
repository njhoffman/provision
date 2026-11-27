#!/usr/bin/env bash
# nautilus-ctrltab: Ctrl+Tab / Ctrl+Shift+Tab (and Ctrl+PageUp/PageDown) switch
# Nautilus tabs, via a nautilus-python extension. Restart with nautilus -q.

install() {
  sudo apt-get install -y python3-nautilus
  local dir=~/.local/share/nautilus-python/extensions
  mkdir -p "$dir"
  cat >"$dir/CtrlTab.py" <<'PY'
import gi

gi.require_version("Nautilus", "4.0")
from gi.repository import GObject, Gtk, Nautilus


class CtrlTab(GObject.GObject, Nautilus.LocationWidgetProvider):
    def get_widget(self, uri, window):
        app = Gtk.Application.get_default()
        app.set_accels_for_action("win.tab-previous", ["<shift><control>Tab", "<control>Page_Up"])
        app.set_accels_for_action("win.tab-next", ["<control>Tab", "<control>Page_Down"])
        return None
PY
}

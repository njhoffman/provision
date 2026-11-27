#!/usr/bin/env bash
# ranger: file manager with devicons2 and a fasd hook.
# https://github.com/ranger/ranger

install() {
  uv tool install ranger-fm
}

configure() {
  local plugins=~/.config/ranger/plugins
  mkdir -p "$plugins"
  [[ -d $plugins/devicons2 ]] || git clone https://github.com/cdump/ranger-devicons2 "$plugins/devicons2"
  # Feed every opened file to fasd so `f`/`a` see ranger activity.
  [[ -e $plugins/plugin_fasd_log.py ]] || cat >"$plugins/plugin_fasd_log.py" <<'PY'
import ranger.api
from shlex import quote

old_hook_init = ranger.api.hook_init


def hook_init(fm):
    def fasd_add():
        fm.execute_console("shell fasd --add " + quote(fm.thisfile.path))

    fm.signal_bind("execute.before", fasd_add)
    return old_hook_init(fm)


ranger.api.hook_init = hook_init
PY
}

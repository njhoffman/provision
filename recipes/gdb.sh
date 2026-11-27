#!/usr/bin/env bash
# gdb: with GEF (GDB Enhanced Features) and gef-extras.
# https://github.com/hugsy/gef  (commands: https://hugsy.github.io/gef/commands/aliases/)
#
#   gdb -q ./bin; gef> gef help
#   remote: gdbserver 0.0.0.0:1234 ./bin   local: gef> gef-remote -t HOST:1234 -p PID
#   config: gdb -ex 'gef save' -ex quit  ->  ~/.gef.rc; set readline_compat = True if gdb segfaults
#   disable: comment out `source .../gef.py` in ~/.gdbinit
#   container pid on host: docker top <id> -o pid | awk '!/PID/' | xargs -I{} pstree -psa {}
# Alternatives: https://github.com/cyrus-and/gdb-dashboard, https://github.com/snare/voltron,
# https://github.com/wcampbell0x2a/heretek, exploitable: https://github.com/jfoote/exploitable
# zsh scripts: zshdb (recipe install zshdb; zshdb -L ~/.zshrc, or source dbg-trace.sh + _Dbg_debugger).

install() {
  sudo apt-get install -y gdb gdbserver
  bash -c "$(curl -fsSL https://gef.blah.cat/sh)"
}

configure() {
  bash -c "$(curl -fsSL https://github.com/hugsy/gef/raw/main/scripts/gef-extras.sh)"
}

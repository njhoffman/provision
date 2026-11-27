#!/usr/bin/env bash
# forkrun: parallelizes loops from bash, much faster than xargs -P and GNU
# parallel. https://github.com/jkool702/forkrun
#
# One file to source, not a command: it goes on PATH, where bash's `source`
# finds it by name. Since 3.x the file embeds a compiled C loadable builtin
# (base64, built by upstream's GitHub Actions) that sourcing enables in the
# shell; read upstream's notes before trusting a new release.
#
#   source frun.bash
#   cat file_list | frun -k sed 's/old/new/'    # ordered output
#   frun my_bash_func < inputs.txt              # bash functions too

install() {
  local f
  f=$(fetch https://raw.githubusercontent.com/jkool702/forkrun/main/frun.bash)
  command install -D -m 755 "$f" "$HOME/.local/bin/frun.bash"
}

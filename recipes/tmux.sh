#!/usr/bin/env bash
# tmux: built from source into ~/.local (deploy installs the apt build; with
# `--with recipes` it runs this, see post/recipes.list), plus
# tpm and its plugins. https://github.com/tmux/tmux
#
# Update: `recipe install tmux -f` (or the tmux.update alias). TMUX_REF picks
# the ref to build (default master; a tag such as 3.5a, a branch or a commit).
# Before building it lists the commits between the installed tmux and that
# ref, says how far behind it is, and asks to continue (RECIPE_YES=1, set by
# `recipe install -y`, skips the question). Already at the ref: nothing is
# built. tmux -V names no commit, so each build records its commit in
# ~/.local/share/tmux/build-commit; without that record the clone's HEAD (the
# last checkout) stands in. tpm (configure) is installed only on a first
# install. UPD_SRC overrides the clone (default: the ghq tree).
#
# The running server keeps its old binary until it is restarted
# (`tmux kill-server` ends every session); new clients still attach to it.
#
# If a build links against the wrong libevent/ncurses: check LIBRARY_PATH vs
# LD_LIBRARY_PATH, rebuild with env -i HOME=$HOME PATH=$PATH make, and compare
# gcc -v (-L paths) with ldd "$(command -v tmux)".

# shellcheck source=lib/git-update.sh
# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

TMUX_STAMP=${TMUX_STAMP:-$HOME/.local/share/tmux/build-commit}

# tmux_installed: the recorded build commit, else HEAD of the clone (resolved
# by upd_prepare after the fetch), "none" when there is no tmux, empty (unknown, so it is rebuilt)
# when it fails to run, as after a release upgrade took a library away.
tmux_installed() {
  command -v tmux >/dev/null 2>&1 || { echo none; return 0; }
  command tmux -V >/dev/null 2>&1 || return 0
  if [[ -s $TMUX_STAMP ]]; then
    head -n1 "$TMUX_STAMP"
  else
    echo HEAD
  fi
}

install() {
  local before installed
  before=$(command tmux -V 2>/dev/null) || before='none'
  installed=$(tmux_installed)
  [[ $installed == HEAD ]] && echo "tmux: no record of the installed commit ($TMUX_STAMP); comparing with the clone's HEAD"
  upd_prepare tmux tmux/tmux "${TMUX_REF:-master}" "$installed"
  ((!UPD_SKIP)) || return 0
  sudo apt-get install -y build-essential autoconf automake pkg-config bison \
    libevent-dev libncurses-dev libutf8proc-dev libsystemd-dev
  git checkout --detach "$UPD_NEW"
  if [[ -f Makefile ]]; then make distclean; fi
  sh autogen.sh
  ./configure --prefix="$HOME/.local" --enable-utf8proc --enable-systemd --enable-sixel
  make
  make install
  mkdir -p "${TMUX_STAMP%/*}"
  git rev-parse HEAD >"$TMUX_STAMP"
  printf 'tmux: %s -> %s (%s)\n' "$before" "$(command tmux -V)" "$(git log -1 --format='%h %cs')"
  if [[ -n ${TMUX:-} || -n $(command tmux list-sessions 2>/dev/null) ]]; then
    echo 'tmux: the running server is still the old binary; restart it to use the new one (tmux kill-server ends every session)'
  fi
}

configure() {
  ((${UPD_FIRST:-1} && !${UPD_SKIP:-0})) || return 0
  [[ -d ~/.config/tmux/plugins/tpm ]] || git clone https://github.com/tmux-plugins/tpm ~/.config/tmux/plugins/tpm
  TMUX_PLUGIN_MANAGER_PATH=~/.config/tmux/plugins/ ~/.config/tmux/plugins/tpm/bin/install_plugins
}

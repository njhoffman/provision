#!/usr/bin/env bash
# glimmer: animated, CSS-themed decorations for the focused i3 window, from
# the njhoffman fork (github.com/njhoffman/glimmer; crates.io's `glimmer` is
# the unmaintained upstream).
#
# GLIMMER_REF picks the ref (default @release: the newest release tag, which
# CI has passed; or main, a tag or a commit). Like picom, it lists the commits
# behind and asks first (RECIPE_YES=1, set by `recipe install -y`, skips the
# question); already at the ref, nothing is built. `deploy --with recipes`
# runs it on graphical hosts (post/recipes.list).
#
# The clone is ghq's, ~/ghq/github.com/njhoffman/glimmer. Its `just install`
# installs the build dependencies it lacks (the GTK 3 development files, through
# sudo), runs cargo install --locked into ~/.cargo/bin, writes the shell
# completions and links the man page and glimmer-themes into ~/.local. The
# installed version is read from `glimmer --version` ("glimmer 0.13.0" is tag
# v0.13.0).
#
# A running glimmer keeps the old binary until it restarts: glimmer --replace
# (0.12.0 and up; an older one takes no lock, so pkill -x glimmer first).

# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

GLIMMER_BIN=${GLIMMER_BIN:-${CARGO_HOME:-$HOME/.cargo}/bin/glimmer}

# glimmer_installed: the tag of the installed glimmer's version ("v0.13.0"),
# HEAD when its version can't be read, "none" when it isn't installed.
glimmer_installed() {
  local v
  [[ -x $GLIMMER_BIN ]] || { echo none; return 0; }
  v=$("$GLIMMER_BIN" --version 2>/dev/null) || v=''
  if [[ $v =~ ^glimmer\ ([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
    echo "v${BASH_REMATCH[1]}"
  else
    echo HEAD
  fi
}

install() {
  local before
  before=$("$GLIMMER_BIN" --version 2>/dev/null) || before=none
  UPD_DEST=${GLIMMER_BIN%/bin/*} upd_prepare glimmer njhoffman/glimmer "${GLIMMER_REF:-@release}" "$(glimmer_installed)"
  ((!UPD_SKIP)) || return 0
  git checkout --detach "$UPD_NEW"
  just install
  printf 'glimmer: %s -> %s\n' "$before" "$("$GLIMMER_BIN" --version)"
  if pgrep -x glimmer >/dev/null 2>&1; then
    echo 'glimmer: the running glimmer is still the old binary; glimmer --replace (older than 0.12.0: pkill -x glimmer, then start it)'
  fi
}

configure() {
  echo 'glimmer: start it from the i3 config: exec_always --no-startup-id glimmer --replace --log ~/.cache/glimmer.log'
  echo 'glimmer: theme at ~/.config/glimmer/theme.css (see the themes/ in the clone); man glimmer'
}

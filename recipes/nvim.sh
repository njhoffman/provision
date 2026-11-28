#!/usr/bin/env bash
# nvim: Neovim built from source into ~/.local (`deploy --with recipes` runs
# this, see post/recipes.list; plain deploy installs the release
# tarball; use this for nightly, a tag or a debug build), plus the language
# providers the config expects. Go tools: recipe install --tag go-dev.
# https://github.com/neovim/neovim/blob/master/BUILD.md
#
# Update: `recipe install nvim -f` (or the nvim.update alias). NVIM_REF picks
# the ref to build (default nightly; a tag such as v0.11.4, stable, a branch or
# a commit). Before building it lists the commits between the installed nvim
# and that ref, says how far behind it is, and asks to continue (RECIPE_YES=1,
# set by `recipe install -y`, skips the question). Already at the ref: nothing
# is built. The providers (configure) are installed only on a first install.
# UPD_SRC overrides the clone (default: the ghq tree). See lib/git-update.sh.

# shellcheck source=lib/git-update.sh
# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

# nvim_installed: the installed nvim's commit (dev builds, +g<hash>) or tag
# (releases); "none" when there is no nvim, empty when the version says neither.
nvim_installed() {
  local line
  command -v nvim >/dev/null 2>&1 || { echo none; return 0; }
  line=$(command nvim --version 2>/dev/null | head -n1) || return 0
  case $line in
    *+g*) line=${line##*+g}; printf '%s\n' "${line%% *}" ;;
    'NVIM v'*) line=${line#NVIM }; printf '%s\n' "${line%% *}" ;;
  esac
}

install() {
  local before
  before=$(command nvim --version 2>/dev/null | head -n1) || before='none'
  upd_prepare nvim neovim/neovim "${NVIM_REF:-nightly}" "$(nvim_installed)"
  ((!UPD_SKIP)) || return 0
  sudo apt-get install -y ninja-build gettext cmake curl build-essential unzip
  git checkout --detach "$UPD_NEW"
  rm -rf ~/.local/share/nvim/runtime
  make distclean
  make CMAKE_BUILD_TYPE=RelWithDebInfo CMAKE_INSTALL_PREFIX="$HOME/.local" install
  printf 'nvim: %s -> %s\n' "${before:-none}" "$(command nvim --version | head -n1)"
}

configure() {
  ((${UPD_FIRST:-1} && !${UPD_SKIP:-0})) || return 0
  mkdir -p ~/.local/share/nvim/sessions/restart
  uv tool install neovim-remote
  uv tool install howdoi
  uv tool install pynvim   # provides pynvim-python, which Neovim finds for its python3 provider
  gem install --user-install neovim
  pnpm add -g neovim
  luarocks --local install lunamark
}

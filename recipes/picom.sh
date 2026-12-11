#!/usr/bin/env bash
# picom: the X11 compositor, built from source into /usr/local.
# https://github.com/yshui/picom
#
# PICOM_REF picks the ref (default @release: the newest release tag, v13 and
# up, never a release candidate; or `next`, upstream's development branch, a
# tag or a commit). Like the tmux recipe, it lists the commits behind and asks
# first (RECIPE_YES=1, set by `recipe install -y`, skips the question);
# already at the ref, nothing is built. `deploy --with recipes` runs it on
# graphical hosts (post/recipes.list).
#
# The prefix is /usr/local (PICOM_PREFIX), the path picom.service in
# ~/.config/systemd/user starts, so the install needs sudo. The installed
# commit is read from the binary itself: a git build's `picom --version`
# names it ("v12 (... revision dce4d9b)", older builds "vgit-1926b").
#
# The running compositor keeps the old binary until it restarts
# (systemctl --user restart picom). An apt picom in /usr/bin can stay:
# /usr/local/bin comes first on PATH and the unit names its path.

# shellcheck source=lib/git-update.sh
# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

PICOM_PREFIX=${PICOM_PREFIX:-/usr/local}

# picom_installed: the commit the prefix's picom was built from, HEAD (the
# clone's checkout) when its version names none, "none" when there is no
# picom under the prefix (an apt /usr/bin/picom does not count), empty (unknown, so it is rebuilt)
# when it fails to run, as after a release upgrade took a library away.
picom_installed() {
  local v
  [[ -x $PICOM_PREFIX/bin/picom ]] || { echo none; return 0; }
  v=$("$PICOM_PREFIX/bin/picom" --version 2>/dev/null) || return 0
  if [[ $v =~ revision\ ([0-9a-f]{5,}) || $v =~ ^vgit-([0-9a-f]{5,}) ]]; then
    echo "${BASH_REMATCH[1]}"
  else
    echo HEAD
  fi
}

install() {
  local before
  before=$("$PICOM_PREFIX/bin/picom" --version 2>/dev/null) || before=none
  UPD_DEST=$PICOM_PREFIX upd_prepare picom yshui/picom "${PICOM_REF:-@release}" "$(picom_installed)"
  ((!UPD_SKIP)) || return 0
  sudo apt-get install -y build-essential meson ninja-build pkg-config \
    libx11-dev libx11-xcb-dev libxext-dev libxcb1-dev libxcb-composite0-dev \
    libxcb-damage0-dev libxcb-glx0-dev libxcb-present-dev libxcb-randr0-dev \
    libxcb-render0-dev libxcb-render-util0-dev libxcb-shape0-dev libxcb-sync-dev \
    libxcb-xfixes0-dev libxcb-image0-dev libxcb-util-dev libpixman-1-dev \
    libconfig-dev libdbus-1-dev libgl-dev libegl-dev libepoxy-dev libev-dev \
    libpcre2-dev uthash-dev
  git checkout --detach "$UPD_NEW"
  rm -rf build
  meson setup build --buildtype=release --prefix="$PICOM_PREFIX"
  ninja -C build
  sudo meson install -C build --no-rebuild --quiet
  printf 'picom: %s -> %s\n' "$before" "$("$PICOM_PREFIX/bin/picom" --version)"
  if systemctl --user is-active --quiet picom 2>/dev/null; then
    echo 'picom: the running compositor is still the old binary; systemctl --user restart picom'
  fi
}

#!/usr/bin/env bash
# i3: the tiling window manager, built from source into /usr/local.
# https://github.com/i3/i3
#
# I3_REF picks the ref (default next: upstream's development branch, ahead of
# the releases on https://i3wm.org/downloads/; @release for the newest release
# tag, a tag or a commit). Releases are tagged on upstream's `stable` branch,
# so a release build compares with `next` as diverged. Like the tmux recipe, it lists
# the commits behind and asks first (RECIPE_YES=1, set by `recipe install -y`,
# skips the question); already at the ref, nothing is built. `deploy --with
# recipes` runs it on graphical hosts (post/recipes.list).
#
# The prefix is /usr/local (I3_PREFIX), ahead of an apt i3 in /usr/bin on
# PATH; the apt package's /usr/share/xsessions/i3.desktop runs `i3` from PATH,
# so keep it installed for the login screen. The install needs sudo. The
# installed commit comes from the binary: a git build's `i3 --version` is git
# describe output ("4.24-20-g683c4f77"; "4.25.1" at a tag), which git resolves.
# No docs or man pages are built (the apt package's stay).
#
# The running i3 keeps the old binary until `i3-msg restart`, which keeps the
# windows and layout.

# shellcheck source=lib/git-update.sh
# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

I3_PREFIX=${I3_PREFIX:-/usr/local}

# i3_installed: the prefix's i3 version (git describe output, resolved by
# upd_prepare), HEAD (the clone's checkout) when it prints none, "none" when
# there is no i3 under the prefix (an apt /usr/bin/i3 does not count), empty (unknown, so it is rebuilt)
# when it fails to run, as after a release upgrade took a library away.
i3_installed() {
  local v
  [[ -x $I3_PREFIX/bin/i3 ]] || { echo none; return 0; }
  v=$("$I3_PREFIX/bin/i3" --version 2>/dev/null) || return 0
  if [[ $v =~ ^i3\ version\ ([0-9][^ ]*) ]]; then
    echo "${BASH_REMATCH[1]}"
  else
    echo HEAD
  fi
}

install() {
  local before
  before=$("$I3_PREFIX/bin/i3" --version 2>/dev/null | awk '{ print $3 }') || before=''
  UPD_DEST=$I3_PREFIX upd_prepare i3 i3/i3 "${I3_REF:-next}" "$(i3_installed)"
  ((!UPD_SKIP)) || return 0
  sudo apt-get install -y build-essential meson ninja-build pkg-config perl \
    libx11-dev libxcb1-dev libxcb-util-dev libxcb-keysyms1-dev libxcb-xinerama0-dev \
    libxcb-randr0-dev libxcb-icccm4-dev libxcb-cursor-dev libxcb-xrm-dev libxcb-xkb-dev \
    libxcb-shape0-dev libxkbcommon-dev libxkbcommon-x11-dev libev-dev libyajl-dev \
    libpcre2-dev libstartup-notification0-dev libcairo2-dev libpango1.0-dev
  git checkout --detach "$UPD_NEW"
  rm -rf build
  meson setup build --buildtype=release --prefix="$I3_PREFIX" -Ddocs=false -Dmans=false
  ninja -C build
  sudo meson install -C build --no-rebuild --quiet
  printf 'i3: %s -> %s\n' "${before:-none}" "$("$I3_PREFIX/bin/i3" --version | awk '{ print $3 }')"
  if i3-msg -t get_version >/dev/null 2>&1; then
    echo 'i3: the running i3 is still the old binary; i3-msg restart (windows and layout stay)'
  fi
}

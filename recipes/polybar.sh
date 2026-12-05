#!/usr/bin/env bash
# polybar: built from the njhoffman/polybar fork (upstream master plus the
# fork's commits, merged rather than rebased) into ~/.local.
# https://github.com/njhoffman/polybar (upstream: https://github.com/polybar/polybar)
#
# Update: `recipe install polybar -f` (or the polybar.update alias). POLYBAR_REF
# picks the ref (default master, the fork's; a fork tag such as v3.7.2-nh.1, a
# branch or a commit). Like the tmux recipe, it lists the commits behind and
# asks first (RECIPE_YES=1, set by `recipe install -y`, skips the question);
# already at the ref, nothing is built. It also says how far the fork's master
# is behind upstream's, which is when to merge upstream into the fork.
#
# The checkout is POLYBAR_SRC, else the ghq clone of polybar/polybar when its
# origin is the fork (how it was first cloned), else the ghq clone of
# njhoffman/polybar. That clone is also where the fork is developed, so the
# build checks out the ref and then puts the clone back on the branch (or
# commit) it was on, failed builds too; the build directory is
# ~/.cache/polybar/build (POLYBAR_BUILD), so a development build in build/ is
# left alone. The prefix is ~/.local (POLYBAR_PREFIX):
# ~/.local/bin is ahead of /usr/bin on the i3 session's PATH, so launch.sh
# picks it up. The installed commit is read from `polybar --version`, which is
# `git describe` of the build: a fork tag, or a tag plus -g<commit>.
#
# cmake --install also puts the man pages (polybar.1, polybar.5,
# polybar-msg.1) under ~/.local/share/man and, from v3.7.2-nh.47 on, the zsh,
# bash and fish completions the binaries generate (`polybar --completion
# SHELL`) under ~/.local/share/{zsh/site-functions,bash-completion/completions,
# fish/vendor_completions.d}.
#
# Running bars keep the old binary until ~/.config/polybar/launch.sh restarts them.

# shellcheck source=lib/git-update.sh
# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

PB_PREFIX=${POLYBAR_PREFIX:-$HOME/.local}
PB_FORK=njhoffman/polybar
PB_UPSTREAM=${POLYBAR_UPSTREAM:-https://github.com/polybar/polybar}
PB_BUILD=${POLYBAR_BUILD:-${XDG_CACHE_HOME:-$HOME/.cache}/polybar/build}

pb_warn() { printf 'polybar: %s\n' "$*" >&2; }

# pb_src: the checkout to build in (see the header); empty means the ghq
# clone of the fork, which upd_clone makes when it is missing.
pb_src() {
  local root old
  if [[ -n ${POLYBAR_SRC:-} ]]; then
    printf '%s\n' "$POLYBAR_SRC"
    return 0
  fi
  root=$(git config --global ghq.root 2>/dev/null || echo "$HOME/ghq")
  old=$root/github.com/polybar/polybar
  if [[ -d $old/.git && $(git -C "$old" remote get-url origin 2>/dev/null) == *"$PB_FORK"* ]]; then
    printf '%s\n' "$old"
  fi
}

# pb_installed: the commit (or tag) the prefix's polybar was built from, HEAD
# (the clone's checkout) when its version names neither, "none" when there is
# no polybar under the prefix (one in /usr/bin does not count). A polybar that
# does not run (a library gone after a release upgrade) prints nothing: unknown,
# so it is rebuilt after the question rather than taken as current.
pb_installed() {
  local v
  [[ -x $PB_PREFIX/bin/polybar ]] || { echo none; return 0; }
  v=$("$PB_PREFIX/bin/polybar" --version 2>/dev/null) || return 0
  v=${v%%$'\n'*}
  v=${v#polybar }
  v=${v%-dev}
  if [[ $v =~ -g([0-9a-f]{7,})$ ]]; then
    echo "${BASH_REMATCH[1]}"
  elif [[ -n $v ]]; then
    echo "$v"
  else
    echo HEAD
  fi
}

# pb_upstream_gap: how far the fork's master is behind upstream's. Information
# only: a missing remote is added, a failed fetch says so and goes on.
pb_upstream_gap() {
  local behind
  git remote get-url upstream >/dev/null 2>&1 || git remote add upstream "$PB_UPSTREAM"
  if ! git fetch --quiet upstream '+refs/heads/master:refs/remotes/upstream/master' 2>/dev/null; then
    pb_warn "could not fetch upstream; fork/upstream comparison skipped"
    return 0
  fi
  behind=$(git rev-list --count refs/remotes/origin/master..refs/remotes/upstream/master 2>/dev/null) || return 0
  if ((behind)); then
    printf 'the fork master is %d commit(s) behind upstream master; merge upstream into it to pick them up:\n' "$behind"
    git --no-pager log --no-decorate --format='  %h %cs %s' refs/remotes/origin/master..refs/remotes/upstream/master | head -n 10
  else
    echo 'the fork master has everything on upstream master'
  fi
}

# pb_build_deps: asks for sudo only when a package is missing.
pb_build_deps() {
  local p missing=()
  for p in build-essential cmake cmake-data pkg-config python3-packaging python3-sphinx \
    libuv1-dev libcairo2-dev libfreetype-dev libxcb1-dev libxcb-util0-dev libxcb-randr0-dev \
    libxcb-composite0-dev python3-xcbgen xcb-proto libxcb-image0-dev libxcb-ewmh-dev \
    libxcb-icccm4-dev libxcb-xkb-dev libxcb-xrm-dev libxcb-cursor-dev libasound2-dev \
    libpulse-dev libjsoncpp-dev libmpdclient-dev libcurl4-openssl-dev libnl-genl-3-dev; do
    # one line per architecture: a multiarch package (amd64 and i386) prints two
    dpkg-query -W -f='${db:Status-Status}\n' "$p" 2>/dev/null | grep -qx installed || missing+=("$p")
  done
  ((${#missing[@]} == 0)) || sudo apt-get install -y "${missing[@]}"
}

# pb_restore: back to the branch or commit the clone was on before the build
# (PB_ORIG, in PB_CLONE), with its submodules. Runs on exit, so a failed build
# restores it too.
pb_restore() {
  [[ -n ${PB_ORIG:-} && -n ${PB_CLONE:-} ]] || return 0
  if ! { git -C "$PB_CLONE" checkout -q "$PB_ORIG" && git -C "$PB_CLONE" submodule update --init --recursive -q; }; then
    pb_warn "could not put $PB_CLONE back on $PB_ORIG; check it out by hand"
  fi
  PB_ORIG=''
}

install() {
  local before src now
  before=$("$PB_PREFIX/bin/polybar" --version 2>/dev/null | head -n1) || before=none
  src=$(pb_src)
  UPD_SRC=$src UPD_DEST=$PB_PREFIX upd_prepare polybar "$PB_FORK" "${POLYBAR_REF:-master}" "$(pb_installed)"
  pb_upstream_gap
  ((!UPD_SKIP)) || return 0
  pb_build_deps
  PB_CLONE=$PWD
  PB_ORIG=$(git symbolic-ref -q --short HEAD) || PB_ORIG=$(git rev-parse HEAD)
  trap pb_restore EXIT
  git checkout -q --detach "$UPD_NEW"
  git submodule update --init --recursive
  cmake -S . -B "$PB_BUILD" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PB_PREFIX" \
    -DBUILD_DOC_HTML=OFF
  cmake --build "$PB_BUILD" -j "$(nproc)"
  cmake --install "$PB_BUILD"
  pb_restore
  trap - EXIT
  printf 'polybar: %s -> %s\n' "$before" "$("$PB_PREFIX/bin/polybar" --version | head -n1)"
  now=$(command -v polybar 2>/dev/null) || now=''
  if [[ $now != "$PB_PREFIX/bin/polybar" ]]; then
    pb_warn "${now:-nothing} comes first on PATH, not $PB_PREFIX/bin/polybar; put $PB_PREFIX/bin ahead of it"
  fi
  if pgrep -u "$UID" -x polybar >/dev/null 2>&1; then
    echo 'polybar: running bars are still the old binary; ~/.config/polybar/launch.sh restarts them'
  fi
}

install_apt() {
  sudo apt-get install -y polybar
}

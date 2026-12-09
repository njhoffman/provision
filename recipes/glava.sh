#!/usr/bin/env bash
# glava: the OpenGL audio visualizer, built from the njhoffman/glava fork into ~/.local.
# https://github.com/njhoffman/glava (fork of https://github.com/jarcode-foss/glava)
#
# Ubuntu no longer packages glava (its last build was for 22.10) and upstream's
# last commit is from 2021. The fork builds with current GCC and carries the
# fixes since (crashes with several requests, FIFO input, vsync on Mesa), a man
# page and shell completions. GLAVA_REF picks the ref: default @release, the
# newest release tag; master for unreleased work. Like the tmux recipe, it lists
# the commits behind first and records the build commit in
# ~/.local/share/glava/build-commit.
#
# The clone is ghq's ~/ghq/github.com/njhoffman/glava, never another checkout:
# a build detaches HEAD and replaces build/. A development checkout installs
# itself with `just release` (binary and library linked to its build/); this
# recipe replaces such links with an ordinary install and says so.
#
# Everything lands under ~/.local, no sudo beyond the build dependencies:
# bin/glava, lib/<triplet>/glava/libglava.so (private since glava 1.19.0, found
# through the binary's rpath; older releases put it in lib/<triplet>, and the
# recipe removes that copy once the new one is in), the shaders in ~/.local/etc/xdg/glava
# (built in as glava's shader path), resources in ~/.local/share/glava, the man
# page and the zsh/bash/fish completions under ~/.local/share. Copy a shader to
# ~/.config/glava to change it (glava --copy-config does that). The OBS plugin
# is left out (it would install under /usr/lib).
#
# A ~/.config/glava from `glava --copy-config` holds copies of the .glsl files
# and links to the module directories (bars, util, ...) in the shader path it
# was copied from; after the apt package is gone those point at a missing
# /etc/xdg/glava. Every run repoints such links at the same module under this
# build's shader path (glava_relink_config), leaving the copied files alone.

# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

GLAVA_REPO=${GLAVA_REPO:-njhoffman/glava}
GLAVA_PREFIX=${GLAVA_PREFIX:-$HOME/.local}
GLAVA_STAMP=${GLAVA_STAMP:-$HOME/.local/share/glava/build-commit}
GLAVA_USER_CONFIG=${GLAVA_USER_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/glava}

# glava_relink_config: in the user's glava config, repoint each link into
# another glava shader path (.../glava/NAME, not this build's) at NAME under
# this build's shader path, when it has one; prints each link it changes.
glava_relink_config() {
  local shaders=$GLAVA_PREFIX/etc/xdg/glava link target name
  [[ -d $GLAVA_USER_CONFIG && -d $shaders ]] || return 0
  for link in "$GLAVA_USER_CONFIG"/*; do
    [[ -L $link ]] || continue
    target=$(readlink "$link")
    [[ $target == */glava/* && $target != "$shaders"/* ]] || continue
    name=${target##*/glava/}
    [[ -d $shaders/$name ]] || continue
    ln -sfn "$shaders/$name" "$link"
    printf 'glava: %s now links to %s (was %s)\n' "${link/#$HOME/\~}" "${shaders/#$HOME/\~}/$name" "$target"
  done
}

# glava_installed: the recorded build commit, else HEAD of the clone, "none"
# when glava under the prefix is missing (a system /usr/bin/glava does not count).
glava_installed() {
  [[ -x $GLAVA_PREFIX/bin/glava ]] || { echo none; return 0; }
  if [[ -s $GLAVA_STAMP ]]; then
    head -n1 "$GLAVA_STAMP"
  else
    echo HEAD
  fi
}

# glava_unlink_dev LIBDIR: remove bin/glava and libglava.so under the prefix
# when they are links (a checkout's `just release`), so meson installs files
# rather than writing through them into that checkout's build/.
glava_unlink_dev() {
  local f
  for f in "$GLAVA_PREFIX/bin/glava" "$1/libglava.so" "$1/glava/libglava.so"; do
    [[ -L $f ]] || continue
    printf 'glava: replacing %s (a link to %s) with this build\n' "${f/#$HOME/\~}" "$(readlink "$f")"
    rm -f "$f"
  done
}

# glava_obs_off SRC: the meson option that leaves out the OBS plugin, for the glava checkout SRC
# (1.12.0 renamed disable_obs to the obs feature; older release tags still need the old name)
glava_obs_off() {
  if grep -q "option('obs'" "$1/meson_options.txt" 2>/dev/null; then
    echo -Dobs=disabled
  else
    echo -Ddisable_obs=true
  fi
}

install() {
  local libdir
  upd_prepare glava "$GLAVA_REPO" "${GLAVA_REF:-@release}" "$(glava_installed)"
  if ((UPD_SKIP)); then
    glava_relink_config
    return 0
  fi
  sudo apt-get install -y build-essential meson ninja-build pkg-config \
    libpulse-dev libx11-dev libxext-dev libxrandr-dev libxrender-dev
  git checkout --detach "$UPD_NEW"
  libdir=$GLAVA_PREFIX/lib/$(gcc -dumpmachine)
  rm -rf build
  LDFLAGS="-Wl,-rpath,$libdir" \
    meson setup build --prefix="$GLAVA_PREFIX" --buildtype=release \
    -Dshader_install_dir="$GLAVA_PREFIX/etc/xdg" \
    -Dresource_install_dir="$GLAVA_PREFIX/share/glava" \
    "$(glava_obs_off .)"
  ninja -C build
  glava_unlink_dev "$libdir"
  meson install -C build --skip-subprojects
  # glava 1.19.0 moved the library to LIBDIR/glava; the old copy would come first in the -rpath above
  if [[ -e $libdir/glava/libglava.so && -e $libdir/libglava.so ]]; then
    printf 'glava: removing %s (the library is in %s/glava since glava 1.19.0)\n' "${libdir/#$HOME/\~}/libglava.so" "${libdir/#$HOME/\~}"
    rm -f "$libdir/libglava.so"
  fi
  # and stopped installing its header
  if [[ -e $libdir/glava/libglava.so && -e $GLAVA_PREFIX/include/glava.h ]]; then
    rm -f "$GLAVA_PREFIX/include/glava.h"
  fi
  mkdir -p "${GLAVA_STAMP%/*}"
  git rev-parse HEAD >"$GLAVA_STAMP"
  printf 'glava: %s (%s, %s) in %s\n' "$GLAVA_PREFIX/bin/glava" "$UPD_REF" "$(git log -1 --format='%h %cs')" "$GLAVA_PREFIX"
  glava_relink_config
  if [[ -x /usr/bin/glava ]]; then
    echo 'glava: /usr/bin/glava (an old package) is still installed; ~/.local/bin comes first on PATH'
  fi
}

configure() {
  echo "glava: man glava, glava --help; glava --list=modules shows the modules"
}

#!/usr/bin/env bash
# glava: the OpenGL audio visualizer, built from source into ~/.local.
# https://github.com/jarcode-foss/glava
#
# Ubuntu no longer packages glava (its last build was for 22.10), and upstream's
# last commit is from 2021: GLAVA_REF picks the ref (default master; v1.6.3 and
# earlier have no meson build). Like the tmux recipe, it lists the commits
# behind first and records the build commit in ~/.local/share/glava/build-commit.
#
# Everything lands under ~/.local, no sudo beyond the build dependencies:
# bin/glava, lib/<triplet>/libglava.so (found through the binary's rpath, so an
# old system libglava never shadows it), the shaders in ~/.local/etc/xdg/glava
# (built in as glava's shader path) and resources in ~/.local/share/glava. Copy
# a shader to ~/.config/glava to change it (glava --copy-config does that).
#
# Upstream predates GCC 10 and C++ headers that no longer include each other:
# C gets -fcommon, C++ gets cstdio, cerrno, cstdint and stdexcept forced in.
# The OBS plugin is left out (it would install under /usr/lib).
#
# A ~/.config/glava from `glava --copy-config` holds copies of the .glsl files
# and links to the module directories (bars, util, ...) in the shader path it
# was copied from; after the apt package is gone those point at a missing
# /etc/xdg/glava. Every run repoints such links at the same module under this
# build's shader path (glava_relink_config), leaving the copied files alone.

# shellcheck source=lib/git-update.sh
# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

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

install() {
  local libdir
  upd_prepare glava jarcode-foss/glava "${GLAVA_REF:-master}" "$(glava_installed)"
  if ((UPD_SKIP)); then
    glava_relink_config
    return 0
  fi
  sudo apt-get install -y build-essential meson ninja-build pkg-config \
    libpulse-dev libx11-dev libxext-dev libxrender-dev
  git checkout --detach "$UPD_NEW"
  libdir=$GLAVA_PREFIX/lib/$(gcc -dumpmachine)
  rm -rf build
  CFLAGS="-fcommon" \
    CXXFLAGS="-include cstdio -include cerrno -include cstdint -include stdexcept" \
    LDFLAGS="-Wl,-rpath,$libdir" \
    meson setup build --prefix="$GLAVA_PREFIX" \
    -Dshader_install_dir="$GLAVA_PREFIX/etc/xdg" \
    -Dresource_install_dir="$GLAVA_PREFIX/share/glava" \
    -Ddisable_obs=true
  ninja -C build
  ninja -C build install
  mkdir -p "${GLAVA_STAMP%/*}"
  git rev-parse HEAD >"$GLAVA_STAMP"
  printf 'glava: %s (%s) in %s\n' "$GLAVA_PREFIX/bin/glava" "$(git log -1 --format='%h %cs')" "$GLAVA_PREFIX"
  glava_relink_config
  if [[ -x /usr/bin/glava ]]; then
    echo 'glava: /usr/bin/glava (an old package) is still installed; ~/.local/bin comes first on PATH'
  fi
}

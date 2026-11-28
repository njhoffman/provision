#!/usr/bin/env bash
# projectMSDL: projectM (Milkdrop) music visualizer, SDL frontend, with every
# preset pack on disk. projectMSDL reads presets from local directories and
# downloads nothing while it runs. https://github.com/projectM-visualizer
#
#   recipe install projectMSDL                    first install, newest release
#   recipe install projectMSDL -f                 update: binary (when there is a
#                                                 newer release) and all packs
#   recipe install projectMSDL -f --variant source
#                                                 build master against the newest
#                                                 libprojectM release, statically
#
# Releases are rare, so the source variant is the way to get newer fixes. Taking
# the plain install afterwards goes back to the release. PROJECTMSDL_REF and
# PROJECTM_REF pick another branch or tag to build.
#
# Binary: ~/.local/bin/projectMSDL (libprojectM is linked in). A release needs only
# libSDL2; a source build also the distro's Poco and Freetype, so rebuild it after
# a release upgrade that changes Poco's soname.
# Packs:  ~/.projectM/presets/<pack> and ~/.projectM/textures/milkdrop-texture-pack,
#         shallow clones, updated with git pull. A pack with local changes that
#         conflict is reported and left alone.
# Older layout: ~/.projectM/presets as a clone of cream-of-the-crop moves to
# presets/cream-of-the-crop, and loose textures identical to the pack's go.
#
# Only cream-of-the-crop is in rotation: the others hold duplicates and weaker
# presets. To add a pack, in ~/.config/projectM/projectMSDL.properties:
#   projectM.presetPath.1 = /home/you/.projectM/presets/projectm-classic
# or point projectM.presetPath at ~/.projectM/presets for all of them (searched
# recursively). A presetPath set to anywhere else is never changed here. Also:
#   projectM.enableSplash = false      projectM.displayDuration = 30
#   projectM.shuffleEnabled = true     projectM.transitionDuration = 3
#   projectM.hardCutsEnabled = false   window.displayPresetNameInTitle = true

PM_HOME=${PROJECTM_HOME:-$HOME/.projectM}
PM_BIN=${PROJECTM_BIN:-$HOME/.local/bin/projectMSDL}
PM_GITHUB=${PROJECTM_GITHUB:-https://github.com/projectM-visualizer}
PM_API=${PROJECTM_API:-https://api.github.com/repos/projectM-visualizer}
PM_CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}/projectM/projectMSDL.properties
PM_STAMP=$PM_HOME/.installed
PM_PACKS=(cream-of-the-crop projectm-classic milkdrop-original en-d)

pm_warn() { printf 'projectMSDL: %s\n' "$*" >&2; }

# pm_stamp: what the last install recorded: "release TAG" or "source COMMIT REF".
pm_stamp() {
  [[ -x $PM_BIN && -s $PM_STAMP ]] || return 0
  head -n1 "$PM_STAMP"
}

# pm_place SRC STAMP: put the binary in place. Beside it and renamed, since
# overwriting a running binary fails.
pm_place() {
  mkdir -p "${PM_BIN%/*}" "$PM_HOME"
  command install -m 755 "$1" "$PM_BIN.new"
  mv -f "$PM_BIN.new" "$PM_BIN"
  printf '%s\n' "$2" >"$PM_STAMP"
}

install() {
  local release tag url digest f bin
  # The list, not /releases/latest: upstream only publishes prereleases so far.
  release=$(curl -fsSL "$PM_API/frontend-sdl-cpp/releases" | jq -c \
    '[.[] | select(.draft | not) | select(any(.assets[]; .name | endswith("-Linux.tar.gz")))][0] // empty')
  [[ -n $release ]] || { pm_warn "no Linux release asset found"; return 1; }
  tag=$(jq -r .tag_name <<<"$release")
  if [[ $(pm_stamp) == "release $tag" ]]; then
    echo "projectMSDL is already at release $tag"
    return 0
  fi
  url=$(jq -r '.assets[] | select(.name | endswith("-Linux.tar.gz")) | .browser_download_url' <<<"$release")
  digest=$(jq -r '.assets[] | select(.name | endswith("-Linux.tar.gz")) | .digest // empty' <<<"$release")
  f=$(fetch "$url")
  if [[ -n $digest ]]; then
    printf '%s  %s\n' "${digest#sha256:}" "$f" | sha256sum -c -
  else
    pm_warn "the release publishes no checksum for $f; not verified"
  fi
  # The tarball also carries cream-of-the-crop and the textures; the packs come
  # from their own repositories (configure), so only the binary is taken.
  mkdir -p x
  tar -xzf "$f" -C x --wildcards '*/projectMSDL'
  bin=$(find x -type f -name projectMSDL | head -n 1)
  [[ -n $bin ]] || { pm_warn "no projectMSDL binary in $f"; return 1; }
  pm_place "$bin" "release $tag"
}

# pm_build_deps: the packages a build needs; asks for sudo only when one is missing.
pm_build_deps() {
  local p missing=()
  for p in build-essential cmake ninja-build git libgl1-mesa-dev libsdl2-dev libpoco-dev libfreetype-dev; do
    # one line per architecture: a multiarch package (amd64 and i386) prints two
    dpkg-query -W -f='${db:Status-Status}\n' "$p" 2>/dev/null | grep -qx installed || missing+=("$p")
  done
  ((${#missing[@]} == 0)) || sudo apt-get install -y "${missing[@]}"
}

# Fresh shallow clones in the recipe's scratch directory: a checkout that has
# been built in place (CMakeCache.txt in the source tree) would break these.
install_source() {
  local lib_ref=${PROJECTM_REF:-} app_ref=${PROJECTMSDL_REF:-master} commit
  [[ -n $lib_ref ]] || lib_ref=$(curl -fsSL "$PM_API/projectm/releases/latest" | jq -r .tag_name)
  [[ -n $lib_ref && $lib_ref != null ]] || { pm_warn "no libprojectM release found"; return 1; }
  commit=$(git ls-remote "$PM_GITHUB/frontend-sdl-cpp" "$app_ref" | head -n 1 | cut -f1)
  if [[ -n $commit && $(pm_stamp) == "source $commit $lib_ref" ]]; then
    echo "projectMSDL is already built from $app_ref (${commit:0:7}) with libprojectM $lib_ref"
    return 0
  fi
  pm_build_deps
  local prefix=$PWD/prefix
  git clone --depth 1 --branch "$lib_ref" --recurse-submodules --shallow-submodules "$PM_GITHUB/projectm" libprojectm
  cmake -G Ninja -S libprojectm -B build-lib -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_BUILD_TYPE=Release "-DCMAKE_INSTALL_PREFIX=$prefix"
  cmake --build build-lib --parallel
  cmake --install build-lib
  git clone --depth 1 --branch "$app_ref" --recurse-submodules --shallow-submodules "$PM_GITHUB/frontend-sdl-cpp" app
  # master's Poco::ScopedLock without template arguments needs C++17, which its
  # CMakeLists only selects for newer Poco versions than the distro's.
  sed -i 's/^set(CMAKE_CXX_STANDARD 14)$/set(CMAKE_CXX_STANDARD 17)/' app/CMakeLists.txt
  cmake -G Ninja -S app -B build-app -DCMAKE_BUILD_TYPE=Release "-DCMAKE_PREFIX_PATH=$prefix"
  cmake --build build-app --parallel
  pm_place build-app/src/projectMSDL "source $(git -C app rev-parse HEAD) $lib_ref"
}

# pm_migrate_presets: presets/ as one clone of cream-of-the-crop becomes
# presets/cream-of-the-crop. Its origin goes to https, so updates need no ssh key.
pm_migrate_presets() {
  local root=$PM_HOME/presets origin
  [[ -e $root/.git ]] || return 0
  origin=$(git -C "$root" remote get-url origin 2>/dev/null) || origin=''
  case $origin in
    *presets-cream-of-the-crop | *presets-cream-of-the-crop.git) ;;
    *)
      pm_warn "$root is a clone of '$origin', not cream-of-the-crop; left as it is"
      return 1
      ;;
  esac
  mv "$root" "$root.moving"
  mkdir "$root"
  mv "$root.moving" "$root/cream-of-the-crop"
  git -C "$root/cream-of-the-crop" remote set-url origin "$PM_GITHUB/presets-cream-of-the-crop"
  echo "moved $root to $root/cream-of-the-crop"
}

# pm_pack REPO DEST: clone, or update the clone. Reports a failure and returns 1.
pm_pack() {
  local repo=$1 dest=$2
  if [[ -e $dest/.git ]]; then
    git -C "$dest" pull --ff-only --quiet || { pm_warn "could not update $dest"; return 1; }
  elif [[ -e $dest ]]; then
    pm_warn "$dest exists and is not a clone; left as it is"
    return 1
  else
    mkdir -p "${dest%/*}"
    git clone --depth 1 --quiet "$PM_GITHUB/$repo" "$dest" || { pm_warn "could not clone $repo"; return 1; }
  fi
}

# pm_tidy_textures: loose textures from before the pack had its own directory,
# removed only when byte-identical to the pack's copy.
pm_tidy_textures() {
  local dir=$PM_HOME/textures pack=$PM_HOME/textures/milkdrop-texture-pack/textures f
  for f in "$dir"/*; do
    [[ -f $f && ! -L $f ]] || continue
    if cmp -s "$f" "$pack/${f##*/}"; then rm -f "$f"; fi
  done
}

# pm_sync: every pack, whatever fails along the way; 1 when something did.
pm_sync() {
  local rc=0 pack
  pm_migrate_presets || rc=1
  for pack in "${PM_PACKS[@]}"; do
    pm_pack "presets-$pack" "$PM_HOME/presets/$pack" || rc=1
  done
  if pm_pack presets-milkdrop-texture-pack "$PM_HOME/textures/milkdrop-texture-pack"; then
    pm_tidy_textures
  else
    rc=1
  fi
  return "$rc"
}

# pm_prop KEY OLD NEW: set KEY to NEW when it is missing or set to OLD (empty:
# never); any other value is the user's own and stays. The application rewrites
# this file as "key: value", the template has "key = value".
pm_prop() {
  local key=$1 old=${2%/} new=$3 value
  if ! grep -qE "^${key//./\\.}[[:space:]]*[:=]" "$PM_CONFIG" 2>/dev/null; then
    printf '%s: %s\n' "$key" "$new" >>"$PM_CONFIG"
    return 0
  fi
  value=$(sed -nE "s|^${key//./\\.}[[:space:]]*[:=][[:space:]]*(.*[^[:space:]])[[:space:]]*\$|\\1|p" "$PM_CONFIG" | head -n 1)
  value=${value%/}
  [[ -n $old && $value == "$old" ]] || return 0
  KEY=$key NEW=$new awk -v OFS='' '
    index($0, ENVIRON["KEY"]) == 1 && substr($0, length(ENVIRON["KEY"]) + 1) ~ /^[[:space:]]*[:=]/ {
      print ENVIRON["KEY"], ": ", ENVIRON["NEW"]; next
    }
    { print }' "$PM_CONFIG" >"$PM_CONFIG.new"
  mv -f "$PM_CONFIG.new" "$PM_CONFIG"
  echo "$key now $new"
}

configure() {
  local rc=0 pack
  pm_sync || rc=1
  mkdir -p "${PM_CONFIG%/*}"
  pm_prop projectM.presetPath "$PM_HOME/presets" "$PM_HOME/presets/cream-of-the-crop"
  pm_prop projectM.texturePath '' "$PM_HOME/textures/"
  desktop_entry projectMSDL <<ENTRY
[Desktop Entry]
Name=projectM Visualizer
Comment=Music visualizer for the audio playing on this computer
Exec=$PM_BIN
Icon=audio-x-generic
Type=Application
Terminal=false
Categories=AudioVideo;Audio;
ENTRY
  echo "binary: $(pm_stamp)"
  for pack in "${PM_PACKS[@]}"; do
    printf '%s: %s presets\n' "$pack" "$(find "$PM_HOME/presets/$pack" -type f -name '*.milk' 2>/dev/null | wc -l)"
  done
  return "$rc"
}

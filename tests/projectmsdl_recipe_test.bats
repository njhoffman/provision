#!/usr/bin/env bats
# recipes/projectMSDL.sh: binary from a release or a build, preset packs
# as clones under ~/.projectM, the user's properties file. Network and build
# tools are stubs; the packs are real git repositories behind file:// URLs.

load helpers

export SHELL_ROOT="${SHELL_ROOT:-$HOME/.shell}"

setup() {
  export TMP=$(mktemp -d)
  export HOME=$TMP/home XDG_CONFIG_HOME=$TMP/home/.config
  export PROJECTM_GITHUB=file://$TMP/up PROJECTM_API=https://api.test CALLS=$TMP/calls
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  export GIT_CONFIG_GLOBAL=/dev/null
  mkdir -p "$HOME" "$TMP/up" "$TMP/work" "$TMP/stub"
  PM=$HOME/.projectM CFG=$XDG_CONFIG_HOME/projectM/projectMSDL.properties
  for p in cream-of-the-crop projectm-classic milkdrop-original en-d; do _upstream "presets-$p" "$p.milk"; done
  _upstream presets-milkdrop-texture-pack textures/a.jpg
  PATH=$TMP/stub:$PATH
}

teardown() { rm -rf "$TMP"; }

# _upstream REPO FILE: a repository with FILE (its content: FILE's name) on master
_upstream() {
  git init -q -b master "$TMP/up/$1"
  mkdir -p "$(dirname "$TMP/up/$1/$2")"
  echo "$2" >"$TMP/up/$1/$2"
  git -C "$TMP/up/$1" add -A
  git -C "$TMP/up/$1" commit -qm first
}

# _recipe CODE: CODE after sourcing the recipe, in the scratch directory, with
# the runner's strict mode and its helpers.
_recipe() {
  run bash -c 'set -euo pipefail
    fetch() { curl -fL --remote-name "$1" >&2; basename "$1"; }
    desktop_entry() { mkdir -p ~/.local/share/applications; cat >~/.local/share/applications/"$1".desktop; }
    source "$PROVISION_ROOT/recipes/projectMSDL.sh"
    cd "$TMP/work"
    '"$1"
}

# _release TAG [DIGEST]: curl stub serving a release list and tarball
_release() {
  local tag=$1 digest=${2:-}
  mkdir -p "$TMP/rel/projectMSDL-2.0.0-Linux/presets"
  printf 'binary %s\n' "$tag" >"$TMP/rel/projectMSDL-2.0.0-Linux/projectMSDL"
  echo stray >"$TMP/rel/projectMSDL-2.0.0-Linux/presets/stray.milk"
  tar -czf "$TMP/asset.tgz" -C "$TMP/rel" projectMSDL-2.0.0-Linux
  [[ -n $digest ]] || digest=sha256:$(sha256sum "$TMP/asset.tgz" | cut -d' ' -f1)
  cat >"$TMP/releases.json" <<JSON
[{"tag_name":"no-linux","draft":false,"assets":[{"name":"p-win64.zip","browser_download_url":"https://dl.test/p-win64.zip"}]},
 {"tag_name":"draft","draft":true,"assets":[{"name":"p-draft-Linux.tar.gz","browser_download_url":"https://dl.test/d-Linux.tar.gz"}]},
 {"tag_name":"$tag","draft":false,"prerelease":true,"assets":[
   {"name":"p-Linux.deb","browser_download_url":"https://dl.test/p-Linux.deb"},
   {"name":"p-Linux.tar.gz","browser_download_url":"https://dl.test/p-Linux.tar.gz","digest":"$digest"}]}]
JSON
  cat >"$TMP/stub/curl" <<STUB
#!/usr/bin/env bash
echo "curl \$*" >>"$CALLS"
case "\$*" in
  *api.test/frontend-sdl-cpp/releases*) cat "$TMP/releases.json" ;;
  *api.test/projectm/releases/latest*) echo '{"tag_name":"v9.9.9"}' ;;
  *dl.test/p-Linux.tar.gz*) cp "$TMP/asset.tgz" p-Linux.tar.gz ;;
  *) exit 22 ;;
esac
STUB
  chmod +x "$TMP/stub/curl"
}

@test "catalog: projectMSDL is a recipe and both installs dry-run" {
  run "$PROVISION_ROOT/bin/recipe" show projectMSDL
  [ "$status" -eq 0 ]
  [[ $output == *"method recipe"* ]]
  run "$PROVISION_ROOT/bin/recipe" install -n -f projectMSDL
  [ "$status" -eq 0 ]
  run "$PROVISION_ROOT/bin/recipe" install -n -f --variant source projectMSDL
  [ "$status" -eq 0 ]
  [[ $output == *install_source* ]]
}

@test "release: takes the newest Linux tarball, verifies it, installs only the binary" {
  _release 2.0.0-pre1
  _recipe install
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.local/bin/projectMSDL")" = "binary 2.0.0-pre1" ]
  [ -x "$HOME/.local/bin/projectMSDL" ]
  [ "$(cat "$PM/.installed")" = "release 2.0.0-pre1" ]
  [ ! -e "$PM/presets/stray.milk" ]
  ! grep -qE 'd-Linux|Linux.deb|win64' "$CALLS"
}

@test "release: a checksum mismatch stops before the binary changes" {
  _release 2.0.0-pre1 sha256:0000000000000000000000000000000000000000000000000000000000000000
  mkdir -p "$HOME/.local/bin"; echo old >"$HOME/.local/bin/projectMSDL"
  _recipe install
  [ "$status" -ne 0 ]
  [ "$(cat "$HOME/.local/bin/projectMSDL")" = old ]
  [ ! -e "$PM/.installed" ]
}

@test "release: already at the tag downloads nothing; a newer tag replaces the binary" {
  _release 1.0
  _recipe install
  [ "$status" -eq 0 ]
  : >"$CALLS"
  _recipe install
  [ "$status" -eq 0 ]
  [[ $output == *"already at release 1.0"* ]]
  ! grep -q dl.test "$CALLS"
  rm -rf "$TMP/rel"; _release 2.0
  rm -rf "$TMP"/work/*
  _recipe install
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.local/bin/projectMSDL")" = "binary 2.0" ]
}

@test "release: a stamp without its binary installs again" {
  _release 1.0
  mkdir -p "$PM"; echo "release 1.0" >"$PM/.installed"
  _recipe install
  [ "$status" -eq 0 ]
  [ -x "$HOME/.local/bin/projectMSDL" ]
}

# build tools recorded; cmake --build of the frontend makes the binary
_build_stubs() {
  _release unused
  _upstream projectm CMakeLists.txt
  git -C "$TMP/up/projectm" tag v9.9.9
  _upstream frontend-sdl-cpp src.txt
  echo 'set(CMAKE_CXX_STANDARD 14)' >"$TMP/up/frontend-sdl-cpp/CMakeLists.txt"
  git -C "$TMP/up/frontend-sdl-cpp" add -A; git -C "$TMP/up/frontend-sdl-cpp" commit -qm cmake
  cat >"$TMP/stub/cmake" <<STUB
#!/usr/bin/env bash
echo "cmake \$*" >>"$CALLS"
[[ "\$*" == "--build build-app"* ]] && { grep -q 'STANDARD 17' app/CMakeLists.txt && { mkdir -p build-app/src; echo built >build-app/src/projectMSDL; }; }
exit 0
STUB
  cat >"$TMP/stub/dpkg-query" <<STUB
#!/usr/bin/env bash
[[ \$* == *libsdl2-dev* ]] && { echo not-installed; exit 0; }
echo installed
STUB
  cat >"$TMP/stub/sudo" <<STUB
#!/usr/bin/env bash
echo "sudo \$*" >>"$CALLS"
STUB
  chmod +x "$TMP"/stub/*
}

@test "source: static libprojectM first, the frontend finds it, missing packages only" {
  _build_stubs
  _recipe install_source
  [ "$status" -eq 0 ]
  grep -qx 'sudo apt-get install -y libsdl2-dev' "$CALLS"
  grep -q 'cmake .*-S libprojectm .*-DBUILD_SHARED_LIBS=OFF' "$CALLS"
  grep -q "cmake .*-S app .*-DCMAKE_PREFIX_PATH=$TMP/work/prefix" "$CALLS"
  [ "$(grep -n 'cmake --install build-lib' "$CALLS" | cut -d: -f1)" -lt "$(grep -n 'S app' "$CALLS" | cut -d: -f1)" ]
  [ "$(cat "$HOME/.local/bin/projectMSDL")" = built ]
  commit=$(git -C "$TMP/up/frontend-sdl-cpp" rev-parse HEAD)
  [ "$(cat "$PM/.installed")" = "source $commit v9.9.9" ]
}

@test "source: unchanged refs build nothing; a new frontend commit builds again" {
  _build_stubs
  _recipe install_source
  [ "$status" -eq 0 ]
  : >"$CALLS"; rm -rf "$TMP"/work/*
  _recipe install_source
  [ "$status" -eq 0 ]
  [[ $output == *"already built"* ]]
  ! grep -q cmake "$CALLS"
  echo more >"$TMP/up/frontend-sdl-cpp/more"
  git -C "$TMP/up/frontend-sdl-cpp" add -A; git -C "$TMP/up/frontend-sdl-cpp" commit -qm more
  _recipe install_source
  [ "$status" -eq 0 ]
  grep -q 'cmake --build build-app' "$CALLS"
}

@test "packs: a fresh host gets every pack, the properties and a desktop entry" {
  _recipe configure
  [ "$status" -eq 0 ]
  for p in cream-of-the-crop projectm-classic milkdrop-original en-d; do
    [ -f "$PM/presets/$p/$p.milk" ]
    [ "$(git -C "$PM/presets/$p" rev-parse --is-shallow-repository)" = true ]
  done
  [ -f "$PM/textures/milkdrop-texture-pack/textures/a.jpg" ]
  grep -qx "projectM.presetPath: $PM/presets/cream-of-the-crop" "$CFG"
  grep -qx "projectM.texturePath: $PM/textures/" "$CFG"
  grep -qx "Exec=$HOME/.local/bin/projectMSDL" "$HOME/.local/share/applications/projectMSDL.desktop"
}

@test "packs: the old single clone moves into place, keeps its history, updates over the new origin" {
  mkdir -p "$PM"
  git clone -q "$TMP/up/presets-cream-of-the-crop" "$PM/presets"
  git -C "$PM/presets" remote set-url origin git@host.invalid:x/presets-cream-of-the-crop
  mkdir -p "${CFG%/*}"
  printf 'audio.device: Speakers\nprojectM.presetPath: %s/presets\nprojectM.shuffleEnabled: true\n' "$PM" >"$CFG"
  echo two >"$TMP/up/presets-cream-of-the-crop/two.milk"
  git -C "$TMP/up/presets-cream-of-the-crop" add -A; git -C "$TMP/up/presets-cream-of-the-crop" commit -qm two
  _recipe configure
  [ "$status" -eq 0 ]
  [ ! -e "$PM/presets/.git" ]
  [ ! -e "$PM/presets.moving" ]
  [ -f "$PM/presets/cream-of-the-crop/two.milk" ]
  [ "$(git -C "$PM/presets/cream-of-the-crop" rev-list --count HEAD)" -eq 2 ]
  [ "$(git -C "$PM/presets/cream-of-the-crop" remote get-url origin)" = "$PROJECTM_GITHUB/presets-cream-of-the-crop" ]
  grep -qx "projectM.presetPath: $PM/presets/cream-of-the-crop" "$CFG"
  grep -qx 'audio.device: Speakers' "$CFG"
  grep -qx 'projectM.shuffleEnabled: true' "$CFG"
}

@test "packs: a second run pulls new presets and leaves the properties alone" {
  _recipe configure
  [ "$status" -eq 0 ]
  cp "$CFG" "$TMP/before"
  echo new >"$TMP/up/presets-en-d/new.milk"
  git -C "$TMP/up/presets-en-d" add -A; git -C "$TMP/up/presets-en-d" commit -qm new
  _recipe configure
  [ "$status" -eq 0 ]
  [ -f "$PM/presets/en-d/new.milk" ]
  cmp "$CFG" "$TMP/before"
}

@test "packs: a clone of something else under presets/ is left alone and reported" {
  mkdir -p "$PM"
  _upstream mine mine.milk
  git clone -q "$TMP/up/mine" "$PM/presets"
  _recipe configure
  [ "$status" -ne 0 ]
  [[ $output == *"not cream-of-the-crop"* ]]
  [ -f "$PM/presets/mine.milk" ]
  [ -f "$PM/presets/en-d/en-d.milk" ]
}

@test "packs: one failing pack is reported, the others still arrive" {
  rm -rf "$TMP/up/presets-en-d"
  _recipe configure
  [ "$status" -ne 0 ]
  [[ $output == *"could not clone presets-en-d"* ]]
  [ -f "$PM/presets/projectm-classic/projectm-classic.milk" ]
  [ -f "$PM/textures/milkdrop-texture-pack/textures/a.jpg" ]
  grep -q 'projectM.presetPath' "$CFG"
}

@test "packs: a directory that is no clone stays as it is" {
  mkdir -p "$PM/presets/en-d"; echo mine >"$PM/presets/en-d/mine.milk"
  _recipe configure
  [ "$status" -ne 0 ]
  [[ $output == *"is not a clone"* ]]
  [ -f "$PM/presets/en-d/mine.milk" ]
}

@test "textures: loose copies go only when identical to the pack's" {
  mkdir -p "$PM/textures"
  echo textures/a.jpg >"$PM/textures/a.jpg"
  echo mine >"$PM/textures/own.jpg"
  mkdir -p "$PM/textures/sub"; echo keep >"$PM/textures/sub/a.jpg"
  _recipe configure
  [ "$status" -eq 0 ]
  [ ! -e "$PM/textures/a.jpg" ]
  [ -f "$PM/textures/own.jpg" ]
  [ -f "$PM/textures/sub/a.jpg" ]
}

@test "textures: a same-named file with other content stays" {
  mkdir -p "$PM/textures"
  echo different >"$PM/textures/a.jpg"
  _recipe configure
  [ "$status" -eq 0 ]
  [ "$(cat "$PM/textures/a.jpg")" = different ]
}

@test "properties: a presetPath of the user's own stays; the old root is replaced in either syntax" {
  mkdir -p "${CFG%/*}"
  printf 'projectM.presetPath = /my/presets\nprojectM.texturePath: /my/textures\n' >"$CFG"
  _recipe configure
  [ "$status" -eq 0 ]
  grep -qx 'projectM.presetPath = /my/presets' "$CFG"
  grep -qx 'projectM.texturePath: /my/textures' "$CFG"
  printf 'projectM.presetPath = %s/presets/\nprojectM.presetPath.1 = /extra\n' "$PM" >"$CFG"
  _recipe configure
  [ "$status" -eq 0 ]
  grep -qx "projectM.presetPath: $PM/presets/cream-of-the-crop" "$CFG"
  grep -qx 'projectM.presetPath.1 = /extra' "$CFG"
}

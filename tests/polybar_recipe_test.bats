#!/usr/bin/env bats
# recipes/polybar.sh: the njhoffman/polybar fork's master built into a prefix.
# Upstream, the fork and its clone are real git repositories; cmake, sudo,
# dpkg-query and pgrep are stubs.

load helpers

setup() {
  ORIG_PATH=$PATH
  export TMP=$(mktemp -d)
  export HOME=$TMP/home CALLS=$TMP/calls CLONE=$TMP/clone
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  export GIT_CONFIG_GLOBAL=/dev/null
  export POLYBAR_SRC=$CLONE POLYBAR_PREFIX=$TMP/prefix POLYBAR_UPSTREAM=$TMP/up
  export POLYBAR_BUILD=$TMP/cache/build
  BIN=$TMP/prefix/bin/polybar
  mkdir -p "$HOME" "$TMP/prefix/bin" "$TMP/stub"
  : >"$CALLS"
  # upstream: two commits; the fork is upstream's first plus a tagged commit of its own
  git init -q -b master "$TMP/up"
  echo base >"$TMP/up/base.txt"
  _commit "$TMP/up" "upstream 1" 2026-10-01
  git init -q --bare -b master "$TMP/fork.git"
  git clone -q "$TMP/up" "$CLONE"
  git -C "$CLONE" remote set-url origin "$TMP/fork.git"
  echo todo >"$CLONE/TODO.md"
  _commit "$CLONE" "fork 1" 2026-10-05
  git -C "$CLONE" tag -a v1.0-nh.1 -m v1.0-nh.1
  FORK1=$(git -C "$CLONE" rev-parse HEAD)
  git -C "$CLONE" push -q --follow-tags origin master
  git -C "$CLONE" branch -q -u origin/master
  echo 2 >"$TMP/up/two.txt"
  _commit "$TMP/up" "upstream 2" 2026-10-10
  # cmake --install writes a polybar that reports `git describe` of the checkout
  cat >"$TMP/stub/cmake" <<STUB
#!/usr/bin/env bash
echo "cmake \$*" >>"$CALLS"
[[ \$1 == --build && -n \${CMAKE_FAIL:-} ]] && exit 2
if [[ \$1 == --install ]]; then
  printf '#!/bin/sh\necho "polybar %s"\n' "\$(git describe --tags --dirty=-dev)" >"$BIN"
  chmod +x "$BIN"
fi
exit 0
STUB
  printf '#!/usr/bin/env bash\necho "sudo $*" >>"%s"\n' "$CALLS" >"$TMP/stub/sudo"
  printf '#!/usr/bin/env bash\necho installed\n' >"$TMP/stub/dpkg-query"
  printf '#!/usr/bin/env bash\nexit 1\n' >"$TMP/stub/pgrep"
  chmod +x "$TMP"/stub/*
  PATH=$TMP/prefix/bin:$TMP/stub:$PATH
}

teardown() {
  PATH=$ORIG_PATH
  rm -rf "$TMP"
}

# _commit DIR MESSAGE DATE
_commit() {
  git -C "$1" add -A
  GIT_AUTHOR_DATE="$3T12:00:00" GIT_COMMITTER_DATE="$3T12:00:00" git -C "$1" commit -qm "$2"
}

# _installed VERSION: a polybar under the prefix reporting VERSION
_installed() {
  printf '#!/bin/sh\necho "polybar %s"\n' "$1" >"$BIN"
  chmod +x "$BIN"
}

# _fork_commit MESSAGE DATE: a new commit on the fork's master, pushed
_fork_commit() {
  echo "$1" >>"$CLONE/TODO.md"
  _commit "$CLONE" "$1" "$2"
  git -C "$CLONE" push -q origin master
}

# _recipe ANSWER: install as the runner does, answering the build question
_recipe() {
  ANSWER=$1 run bash -c 'set -euo pipefail
    source "$PROVISION_ROOT/recipes/polybar.sh"
    upd_ask() {
      ((${RECIPE_YES:-0})) && return 0
      echo "ASKED: $1"
      [[ $ANSWER == y ]]
    }
    cd "$TMP"
    install'
}

@test "catalog: polybar is a recipe, the install dry-runs, the alias exists" {
  run "$PROVISION_ROOT/bin/recipe" install -n -f polybar
  [ "$status" -eq 0 ]
  [[ $output == *pb_installed* ]]
  grep -q 'alias polybar.update=' "$SHELL_ROOT/aliases/user.sh"
}

@test "first install: builds master into the prefix without asking, out of tree" {
  _recipe n
  [ "$status" -eq 0 ]
  [[ $output != *ASKED* ]]
  grep -q "cmake -S . -B $POLYBAR_BUILD -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$POLYBAR_PREFIX" "$CALLS"
  grep -q "cmake --install $POLYBAR_BUILD" "$CALLS"
  [[ $output == *"polybar: none -> polybar v1.0-nh.1"* ]]
}

@test "the clone goes back to its branch after the build" {
  _recipe y
  [ "$status" -eq 0 ]
  [ "$(git -C "$CLONE" symbolic-ref --short HEAD)" = master ]
}

@test "update: an older build lists the new fork commits, asks, builds" {
  _installed "v1.0-nh.1"
  _fork_commit "fork 2" 2026-10-20
  _recipe y
  [ "$status" -eq 0 ]
  [[ $output == *"fork 2"* ]]
  [[ $output == *"1 commits behind master"* ]]
  [[ $output == *"ASKED: Build polybar master"* ]]
  [[ $output == *"-> polybar v1.0-nh.1-1-g"* ]]
}

@test "update: a describe version with -g<commit> and -dev is read as that commit" {
  _installed "v1.0-nh.1-0-g$(git -C "$CLONE" rev-parse --short=8 HEAD)-dev"
  _recipe y
  [ "$status" -eq 0 ]
  [[ $output == *"nothing to build"* ]]
  [[ $output != *ASKED* ]]
}

@test "update: already at the ref builds nothing and does not ask" {
  _installed "v1.0-nh.1"
  _recipe y
  [ "$status" -eq 0 ]
  [[ $output == *"polybar is already at master"* ]]
  [[ $output != *ASKED* ]]
  ! grep -q '^cmake' "$CALLS"
}

@test "update: a polybar that no longer runs is unknown and rebuilt, not taken as current" {
  printf '#!/bin/sh\necho "error while loading shared libraries" >&2\nexit 127\n' >"$BIN"
  chmod +x "$BIN"
  _recipe y
  [ "$status" -eq 0 ]
  [[ $output == *"installed polybar commit is unknown"* ]]
  [[ $output == *"ASKED: Build polybar master"* ]]
  grep -q "cmake --install $POLYBAR_BUILD" "$CALLS"
}

@test "update: declining builds nothing" {
  _installed "v1.0-nh.1"
  _fork_commit "fork 2" 2026-10-20
  _recipe n
  [ "$status" -eq 0 ]
  [[ $output == *"update cancelled"* ]]
  ! grep -q '^cmake' "$CALLS"
}

@test "POLYBAR_REF builds a fork tag" {
  _fork_commit "fork 2" 2026-10-20
  POLYBAR_REF=v1.0-nh.1 _recipe y
  [ "$status" -eq 0 ]
  [[ $output == *"-> polybar v1.0-nh.1"* ]]
  [[ $output != *"-> polybar v1.0-nh.1-"* ]]
}

@test "a failed build fails the recipe and still puts the clone back" {
  CMAKE_FAIL=1 _recipe y
  [ "$status" -ne 0 ]
  [ "$(git -C "$CLONE" symbolic-ref --short HEAD)" = master ]
  [ ! -e "$BIN" ]
}

@test "changes to tracked files in the clone stop it before building" {
  _installed "v1.0-nh.1"
  _fork_commit "fork 2" 2026-10-20
  echo dirty >>"$CLONE/base.txt"
  _recipe y
  [ "$status" -ne 0 ]
  [[ $output == *"has changes to tracked files"* ]]
  ! grep -q '^cmake' "$CALLS"
}

@test "reports how far the fork master is behind upstream, adding the remote" {
  _recipe y
  [ "$status" -eq 0 ]
  [[ $output == *"the fork master is 1 commit(s) behind upstream master"* ]]
  [[ $output == *"upstream 2"* ]]
  [ "$(git -C "$CLONE" remote get-url upstream)" = "$TMP/up" ]
}

@test "the fork having all of upstream says so" {
  git -C "$CLONE" pull -q --no-rebase --no-edit "$TMP/up" master
  git -C "$CLONE" push -q origin master
  _recipe y
  [ "$status" -eq 0 ]
  [[ $output == *"the fork master has everything on upstream master"* ]]
}

@test "pb_src: the polybar/polybar clone when its origin is the fork, else none" {
  unset POLYBAR_SRC
  mkdir -p "$HOME/ghq/github.com/polybar"
  git clone -q "$TMP/up" "$HOME/ghq/github.com/polybar/polybar"
  run bash -c 'source "$PROVISION_ROOT/recipes/polybar.sh"; pb_src'
  [ -z "$output" ]
  git -C "$HOME/ghq/github.com/polybar/polybar" remote set-url origin git@github.com:njhoffman/polybar.git
  run bash -c 'source "$PROVISION_ROOT/recipes/polybar.sh"; pb_src'
  [ "$output" = "$HOME/ghq/github.com/polybar/polybar" ]
}

# _multiarch_dpkg: dpkg-query as it answers for a package installed for amd64
# and i386, printing the format once per architecture
_multiarch_dpkg() {
  cat >"$TMP/stub/dpkg-query" <<'STUB'
#!/usr/bin/env bash
fmt=${2#-f=}
fmt=${fmt//'${db:Status-Status}'/installed}
printf "$fmt$fmt"
STUB
}

@test "build deps: a package installed for two architectures is not missing" {
  _multiarch_dpkg
  run bash -c 'source "$PROVISION_ROOT/recipes/polybar.sh"; pb_build_deps'
  [ "$status" -eq 0 ]
  ! grep -q '^sudo apt-get' "$CALLS"
}

@test "apt_missing: a package installed for two architectures is not listed" {
  _multiarch_dpkg
  run bash -c 'source "$PROVISION_ROOT/lib/core.sh"; apt_missing libxcb1-dev'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "recipe: a multiarch apt package counts as installed" {
  _multiarch_dpkg
  run bash -c 'source <(sed -n "/^is_installed()/,/^}/p" "$PROVISION_ROOT/bin/recipe"); is_installed no-such-cmd apt libxcb1-dev'
  [ "$status" -eq 0 ]
}

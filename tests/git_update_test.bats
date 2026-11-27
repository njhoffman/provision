#!/usr/bin/env bats
# recipes/lib/git-update.sh (the nvim and tmux recipes' clone, compare
# and ask). The upstream is a real git repository; UPD_SRC is its clone.

load helpers

setup() {
  export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  T=$BATS_TEST_TMPDIR
  git init -q -b master "$T/up"
  printf 'one\n' >"$T/up/configure.ac"
  git -C "$T/up" add -A && git -C "$T/up" commit -q -m one
  git clone -q "$T/up" "$T/src"
  printf 'two\n' >"$T/up/configure.ac"
  git -C "$T/up" commit -q -am two
  OLD=$(git -C "$T/src" rev-parse HEAD)
}

_prepare() {
  UPD_SRC="$T/src" RECIPE_YES=1 bash -c "set -e; . '$PROVISION_ROOT/recipes/lib/git-update.sh'
    upd_prepare demo o/demo master $OLD; echo \"new=\$UPD_NEW skip=\$UPD_SKIP\""
}

@test "git-update: a clean clone resolves the new commit" {
  run _prepare
  [ "$status" -eq 0 ]
  [[ "$output" == *"new=$(git -C "$T/up" rev-parse HEAD) skip=0"* ]]
}

@test "git-update: changes to tracked files stop it before anything is built" {
  printf 'edited\n' >"$T/src/configure.ac"
  run _prepare
  [ "$status" -eq 1 ]
  [[ "$output" == *"demo: $T/src has changes to tracked files"* ]]
  [[ "$output" == *"M configure.ac"* ]]
  [[ "$output" != *"new="* ]]
  [ "$(cat "$T/src/configure.ac")" = "edited" ]
}

@test "git-update: changes do not matter when nothing is due to be built" {
  printf 'edited\n' >"$T/src/configure.ac"
  UPD_SRC="$T/src" RECIPE_YES=1 run bash -c "set -e; . '$PROVISION_ROOT/recipes/lib/git-update.sh'
    upd_prepare demo o/demo master \$(git -C '$T/up' rev-parse HEAD); echo \"skip=\$UPD_SKIP\""
  [ "$status" -eq 0 ]
  [[ "$output" == *"skip=1"* ]]
}

@test "git-update: untracked build output does not count" {
  printf 'x\n' >"$T/src/Makefile"
  run _prepare
  [ "$status" -eq 0 ]
}

@test "git-update: @release builds the newest release tag, never a release candidate" {
  local c1 c2
  c1=$(git -C "$T/up" rev-parse HEAD~1) c2=$(git -C "$T/up" rev-parse HEAD)
  git -C "$T/up" tag v9 "$c1"
  git -C "$T/up" tag v12.5 "$c1"
  git -C "$T/up" tag v13 "$c2"
  git -C "$T/up" tag v14-rc1 "$c2"
  git -C "$T/up" tag nightly "$c2"
  UPD_SRC="$T/src" RECIPE_YES=1 run bash -c "set -e; . '$PROVISION_ROOT/recipes/lib/git-update.sh'
    upd_prepare demo o/demo @release $OLD; echo \"ref=\$UPD_REF new=\$UPD_NEW\""
  [ "$status" -eq 0 ]
  [[ "$output" == *"ref=v13 new=$c2"* ]]
  [[ "$output" == *"1 commits behind v13"* ]]
}

@test "git-update: @release without a release tag stops; UPD_DEST names the prefix in the question" {
  UPD_SRC="$T/src" run bash -c "set -e; . '$PROVISION_ROOT/recipes/lib/git-update.sh'
    upd_prepare demo o/demo @release $OLD"
  [ "$status" -eq 1 ]
  [[ "$output" == *"demo: no release tag in $T/src"* ]]
  printf 'n\n' >"$T/answer"
  UPD_SRC="$T/src" RECIPE_TTY="$T/answer" UPD_DEST=/usr/local run bash -c "set -e; . '$PROVISION_ROOT/recipes/lib/git-update.sh'
    upd_prepare demo o/demo master $OLD; echo \"skip=\$UPD_SKIP\""
  [ "$status" -eq 0 ]
  [[ "$output" == *"Build demo master and install it into /usr/local? [y/N]"* ]]
  [[ "$output" == *"skip=1"* ]]
}

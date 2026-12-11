#!/usr/bin/env bats
# recipes/alacritty.sh: a fork branch rebased on upstream, built with cargo.
# Upstream and the fork are real git repositories; cargo, sudo and tic are stubs.

load helpers

export SHELL_ROOT="${SHELL_ROOT:-$HOME/.shell}"

setup() {
  ORIG_PATH=$PATH
  export TMP=$(mktemp -d)
  export HOME=$TMP/home CALLS=$TMP/calls PROJECT=$TMP/fork
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  export GIT_CONFIG_GLOBAL=/dev/null
  export ALACRITTY_SRC=$PROJECT ALACRITTY_ROOT=$TMP/root ALACRITTY_BRANCH=mine
  export ALACRITTY_UPSTREAM=$TMP/up ALACRITTY_FORK=$TMP/origin.git
  STAMP=$HOME/.local/share/alacritty/build-base BIN=$TMP/root/bin/alacritty
  mkdir -p "$HOME" "$TMP/root/bin" "$TMP/stub"
  : >"$CALLS"
  # upstream: three dated commits; the fork branch starts on the first
  git init -q -b master "$TMP/up"
  mkdir -p "$TMP/up/alacritty" "$TMP/up/extra/man" "$TMP/up/extra/logo" "$TMP/up/extra/linux"
  echo base >"$TMP/up/shared.txt"
  echo info >"$TMP/up/extra/alacritty.info"
  echo man >"$TMP/up/extra/man/alacritty.1.scd"
  echo man >"$TMP/up/extra/man/alacritty-bindings.5.scd"
  _commit "$TMP/up" "change 1" 2026-10-01
  UP1=$(git -C "$TMP/up" rev-parse HEAD)
  git init -q --bare -b master "$TMP/origin.git"
  git clone -q "$TMP/up" "$PROJECT"
  git -C "$PROJECT" remote rename origin upstream
  git -C "$PROJECT" remote add origin "$TMP/origin.git"
  git -C "$PROJECT" checkout -q -b mine
  echo feature >"$PROJECT/feature.txt"
  _commit "$PROJECT" "my feature" 2026-10-02
  git -C "$PROJECT" push -q origin mine
  echo 1 >"$TMP/up/one.txt"; _commit "$TMP/up" "change 2" 2026-10-10
  echo 2 >"$TMP/up/two.txt"; _commit "$TMP/up" "change 3" 2026-10-26
  UP3=$(git -C "$TMP/up" rev-parse HEAD)
  cat >"$TMP/stub/cargo" <<STUB
#!/usr/bin/env bash
echo "cargo \$*" >>"$CALLS"
[[ -n \${CARGO_FAIL:-} ]] && exit 101
printf '#!/bin/sh\necho "alacritty 0.18.0-dev (%s)"\n' "\$(git rev-parse --short=8 HEAD)" >"$BIN"
chmod +x "$BIN"
STUB
  for c in sudo tic; do
    printf '#!/usr/bin/env bash\necho "%s $*" >>"%s"\n' "$c" "$CALLS" >"$TMP/stub/$c"
  done
  printf '#!/usr/bin/env bash\ncat\n' >"$TMP/stub/scdoc"
  printf '#!/usr/bin/env bash\necho installed\n' >"$TMP/stub/dpkg-query"
  chmod +x "$TMP"/stub/*
  # no alacritty but the sandbox's: the host's own would count as installed. A
  # directory holding one is replaced by links to everything else in it, since
  # it may be /usr/bin (apt's alacritty) with rm, chmod and git beside it.
  local dir clean='' n=0
  while read -r -d: dir; do
    if [[ -x $dir/alacritty ]]; then
      n=$((n + 1))
      mkdir -p "$TMP/path$n"
      # one ln for the whole directory, not one per file: /usr/bin holds thousands
      ln -s "$dir"/* "$TMP/path$n/" && rm "$TMP/path$n/alacritty"
      clean+=$TMP/path$n:
    else
      clean+=$dir:
    fi
  done <<<"$PATH:"
  PATH=$TMP/root/bin:$TMP/stub:${clean%:}
}

# setup's PATH runs through links in $TMP: go back to the original first, or
# bats' own rm afterwards runs a link that is gone.
teardown() {
  PATH=$ORIG_PATH
  hash -r
  rm -rf "$TMP"
}

# _commit DIR MESSAGE DATE
_commit() {
  git -C "$1" add -A
  GIT_AUTHOR_DATE="$3T12:00:00" GIT_COMMITTER_DATE="$3T12:00:00" git -C "$1" commit -qm "$2"
}

# an installed build on the first upstream commit, recorded
_installed() {
  printf '#!/bin/sh\necho "alacritty 0.18.0-dev (%s)"\n' "${1:-00000000}" >"$BIN"
  chmod +x "$BIN"
  mkdir -p "${STAMP%/*}"
  echo "$UP1 $(git -C "$PROJECT" rev-parse mine)" >"$STAMP"
}

# _recipe BUILD_ANSWER PUSH_ANSWER [CODE]: install and configure, as the runner does
_recipe() {
  ANSWER_BUILD=$1 ANSWER_PUSH=$2 run bash -c 'set -euo pipefail
    source "$PROVISION_ROOT/recipes/alacritty.sh"
    upd_ask() {
      ((${RECIPE_YES:-0})) && return 0
      echo "ASKED: $1"
      case $1 in
        *Force-push*) [[ $ANSWER_PUSH == y ]] ;;
        *) [[ $ANSWER_BUILD == y ]] ;;
      esac
    }
    cd "$TMP"
    '"${3:-install; configure}"
}

@test "catalog: alacritty is a recipe, both installs dry-run, the alias exists" {
  run "$PROVISION_ROOT/bin/recipe" install -n -f alacritty
  [ "$status" -eq 0 ]
  [[ $output == *ala_prepare* ]]
  run "$PROVISION_ROOT/bin/recipe" install -n -f --variant apt alacritty
  [ "$status" -eq 0 ]
  grep -q 'alias alacritty.update=' "$SHELL_ROOT/aliases/user.sh"
}

@test "update: reports what is new and how long, rebases, builds, records" {
  _installed
  touch -d '10 days ago' "$BIN"
  _recipe y n
  [ "$status" -eq 0 ]
  [[ $output == *"change 2"* && $output == *"change 3"* ]]
  [[ $output == *"2 commits behind master, 3 weeks 4 days"* ]]
  [[ $output == *"last updated 1 week 3 days ago"* ]]
  [[ $output == *"my feature"* ]]
  grep -q "cargo install --locked --force --path alacritty --root $TMP/root" "$CALLS"
  [ "$(git -C "$PROJECT" rev-parse mine~1)" = "$UP3" ]
  [ "$(git -C "$PROJECT" log -1 --format=%s mine)" = "my feature" ]
  [ "$(cat "$STAMP")" = "$UP3 $(git -C "$PROJECT" rev-parse mine)" ]
  [[ $output == *"-> alacritty 0.18.0-dev"* ]]
}

@test "update: an alacritty that does not run is rebuilt, current or not" {
  _installed
  _recipe y n
  [ "$status" -eq 0 ]
  printf '#!/bin/sh\nexit 127\n' >"$BIN"
  : >"$CALLS"
  _recipe y n
  [ "$status" -eq 0 ]
  [[ $output == *"does not run; rebuilding"* ]]
  grep -q 'cargo install' "$CALLS"
}

@test "update: already current builds nothing and does not ask" {
  _installed
  _recipe y y
  [ "$status" -eq 0 ]
  _recipe n n
  [ "$status" -eq 0 ]
  [[ $output == *"nothing to build"* ]]
  [[ $output != *ASKED* ]]
  [ "$(grep -c 'cargo install' "$CALLS")" -eq 1 ]
}

@test "update: a new commit of yours builds even with nothing new upstream" {
  _installed
  _recipe y n
  echo more >"$PROJECT/more.txt"; _commit "$PROJECT" "another" 2026-10-27
  : >"$CALLS"
  _recipe y n
  [ "$status" -eq 0 ]
  [[ $output == *"has changed since the build"* ]]
  grep -q 'cargo install' "$CALLS"
}

@test "update: declining changes nothing" {
  _installed
  before=$(git -C "$PROJECT" rev-parse mine)
  _recipe n n
  [ "$status" -eq 0 ]
  [[ $output == *"update cancelled"* ]]
  [ "$(git -C "$PROJECT" rev-parse mine)" = "$before" ]
  ! grep -q cargo "$CALLS"
  ! grep -q tic "$CALLS"
}

@test "update: a conflict names the file, aborts, and leaves branch, binary and record" {
  _installed
  echo mine >"$PROJECT/shared.txt"; _commit "$PROJECT" "my edit" 2026-10-03
  echo theirs >"$TMP/up/shared.txt"; _commit "$TMP/up" "their edit" 2026-10-27
  before=$(git -C "$PROJECT" rev-parse mine)
  stamp=$(cat "$STAMP")
  _recipe y n
  [ "$status" -ne 0 ]
  [[ $output == *shared.txt* ]]
  [[ $output == *"nothing changed"* ]]
  [ "$(git -C "$PROJECT" rev-parse mine)" = "$before" ]
  [ "$(git -C "$PROJECT" symbolic-ref --short HEAD)" = mine ]
  [ -z "$(git -C "$PROJECT" status --porcelain --untracked-files=no)" ]
  [ "$(cat "$STAMP")" = "$stamp" ]
  ! grep -q cargo "$CALLS"
}

@test "update: a failed build puts the branch back and keeps the record" {
  _installed
  before=$(git -C "$PROJECT" rev-parse mine)
  stamp=$(cat "$STAMP")
  CARGO_FAIL=1 _recipe y y
  [ "$status" -ne 0 ]
  [[ $output == *"the build failed"* ]]
  [ "$(git -C "$PROJECT" rev-parse mine)" = "$before" ]
  [ "$(cat "$STAMP")" = "$stamp" ]
  [[ $output != *Force-push* ]]
}

@test "checkout: changes to tracked files stop it; untracked files do not" {
  _installed
  echo untracked >"$PROJECT/CLAUDE.md"
  echo dirty >>"$PROJECT/shared.txt"
  _recipe y n
  [ "$status" -ne 0 ]
  [[ $output == *"uncommitted changes"* ]]
  ! grep -q cargo "$CALLS"
  git -C "$PROJECT" checkout -q -- shared.txt
  _recipe y n
  [ "$status" -eq 0 ]
  [ -f "$PROJECT/CLAUDE.md" ]
}

@test "checkout: a rebase in progress stops it" {
  _installed
  mkdir "$PROJECT/.git/rebase-merge"
  _recipe y n
  [ "$status" -ne 0 ]
  [[ $output == *"rebase is in progress"* ]]
}

@test "checkout: a missing one is cloned from the fork, with its upstream remote" {
  git -C "$PROJECT" push -q origin mine
  export ALACRITTY_SRC=$TMP/fresh
  _recipe y n
  [ "$status" -eq 0 ]
  [ "$(git -C "$TMP/fresh" remote get-url upstream)" = "$TMP/up" ]
  [ "$(git -C "$TMP/fresh" log -1 --format=%s mine)" = "my feature" ]
}

@test "no record: the base comes from the commit in --version" {
  _installed "$(git -C "$PROJECT" rev-parse --short=8 mine)"
  rm "$STAMP"
  _recipe y n
  [ "$status" -eq 0 ]
  [[ $output == *"2 commits behind master"* ]]
}

@test "no record and an unknown commit: says so, still asks" {
  _installed deadbeef
  rm "$STAMP"
  _recipe y n
  [ "$status" -eq 0 ]
  [[ $output == *"no comparison"* ]]
  [[ $output == *ASKED* ]]
}

@test "first install: builds without asking, adds the icon and desktop entry through sudo" {
  _recipe n n
  [ "$status" -eq 0 ]
  [[ $output != *"ASKED: Rebase"* ]]
  grep -q 'cargo install' "$CALLS"
  grep -q 'sudo desktop-file-install' "$CALLS"
}

@test "extras: an update refreshes terminfo and man pages, without sudo" {
  _installed
  _recipe y n
  [ "$status" -eq 0 ]
  grep -q 'tic -xe alacritty,alacritty-direct extra/alacritty.info' "$CALLS"
  [ -f "$HOME/.local/share/man/man1/alacritty.1.gz" ]
  [ -f "$HOME/.local/share/man/man5/alacritty-bindings.5.gz" ]
  ! grep -q sudo "$CALLS"
}

@test "deps: sudo only for what is missing, and real package names" {
  _installed
  printf '#!/usr/bin/env bash\n[[ $* == *libxkbcommon-dev* ]] && { echo not-installed; exit 0; }\necho installed\n' >"$TMP/stub/dpkg-query"
  _recipe y n
  [ "$status" -eq 0 ]
  grep -qx 'sudo apt-get install -y libxkbcommon-dev' "$CALLS"
  # a virtual package is never "installed", so it would ask for sudo on every update
  ! grep -q 'libfreetype6-dev' "$PROVISION_ROOT/recipes/alacritty.sh"
}

@test "push: yes force-pushes the rebased branch" {
  _installed
  _recipe y y
  [ "$status" -eq 0 ]
  [ "$(git -C "$TMP/origin.git" rev-parse mine)" = "$(git -C "$PROJECT" rev-parse mine)" ]
  [ "$(git -C "$TMP/origin.git" rev-parse mine~1)" = "$UP3" ]
}

@test "push: no leaves the fork and prints the command" {
  _installed
  before=$(git -C "$TMP/origin.git" rev-parse mine)
  _recipe y n
  [ "$status" -eq 0 ]
  [[ $output == *"git push --force-with-lease=mine:$before origin mine"* ]]
  [ "$(git -C "$TMP/origin.git" rev-parse mine)" = "$before" ]
}

@test "push: -y builds without asking and never pushes" {
  _installed
  before=$(git -C "$TMP/origin.git" rev-parse mine)
  RECIPE_YES=1 _recipe n n
  [ "$status" -eq 0 ]
  grep -q 'cargo install' "$CALLS"
  [[ $output == *"not pushing under -y"* ]]
  [ "$(git -C "$TMP/origin.git" rev-parse mine)" = "$before" ]
}

@test "push: a fork that moved after the fetch is not overwritten; the install still succeeds" {
  _installed
  cat >"$TMP/stub/cargo.real" <"$TMP/stub/cargo"
  # the build is when another host pushes
  cat >"$TMP/stub/cargo" <<STUB
#!/usr/bin/env bash
git clone -q "$TMP/origin.git" "$TMP/other" 2>/dev/null
git -C "$TMP/other" checkout -q mine
echo other >"$TMP/other/other.txt"
git -C "$TMP/other" add -A; git -C "$TMP/other" commit -qm "from another host"
git -C "$TMP/other" push -q origin mine
exec "$TMP/stub/cargo.real" "\$@"
STUB
  chmod +x "$TMP"/stub/*
  _recipe y y
  [ "$status" -eq 0 ]
  [[ $output == *"push failed"* ]]
  [ "$(git -C "$TMP/origin.git" log -1 --format=%s mine)" = "from another host" ]
}

@test "fork: commits only on the fork are pointed out before the rebase" {
  _installed
  git clone -q "$TMP/origin.git" "$TMP/other"
  git -C "$TMP/other" checkout -q mine
  echo other >"$TMP/other/other.txt"
  git -C "$TMP/other" add -A; git -C "$TMP/other" commit -qm "from another host"
  git -C "$TMP/other" push -q origin mine
  _recipe y n
  [ "$status" -eq 0 ]
  [[ $output == *"a push from here would replace them"* ]]
  [[ $output == *"from another host"* ]]
}

@test "fork: a branch merely rebased since the last push raises no warning" {
  _installed
  _recipe y n
  [ "$status" -eq 0 ]
  [[ $output != *"would replace them"* ]]
  echo 3 >"$TMP/up/three.txt"; _commit "$TMP/up" "change 4" 2026-10-28
  _recipe y n
  [ "$status" -eq 0 ]
  [[ $output != *"would replace them"* ]]
}

@test "variant apt: installs the package, no build and no extras" {
  _recipe n n 'install_apt; configure'
  [ "$status" -eq 0 ]
  grep -q 'sudo apt-get install -y alacritty' "$CALLS"
  ! grep -q tic "$CALLS"
}

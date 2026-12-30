#!/usr/bin/env bats
# recipes/stash.patches: the files a patch adds that can be tested without a
# Stash checkout, taken out of the patch into a scratch repository.

load helpers

PATCHES="$BATS_TEST_DIRNAME/../recipes/stash.patches"

# extract PATCH FILE DIR: the new FILE that PATCH adds, written to DIR.
extract() {
  git init -q "$3/repo"
  git -C "$3/repo" apply --include="$2" "$1"
  cp "$3/repo/$2" "$3/"
}

@test "Random sort: the seed is kept per list type and survives a refusing browser" {
  node --experimental-strip-types --version >/dev/null 2>&1 || skip "node without type stripping"
  T=$BATS_TEST_TMPDIR
  extract "$PATCHES/0010-random-sort-keeps-its-order.patch" ui/v2.5/src/models/list-filter/random-seed.ts "$T"
  cp "$PATCHES/test/random-seed.test.mts" "$T/"
  run node --experimental-strip-types --no-warnings "$T/random-seed.test.mts"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$output" = "seed tests: ok" ]
}

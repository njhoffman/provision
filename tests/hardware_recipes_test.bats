#!/usr/bin/env bats
# The recipes that install hardware-bench (github.com/njhoffman/hardware-bench,
# tested in its own repo) and the Phoronix Test Suite it runs.

load helpers

SHELL_ROOT="${SHELL_ROOT:-$HOME/.shell}"

@test "phoronix-test-suite recipe: pinned version, checksum, wrapper not symlink" {
  f="$PROVISION_ROOT/recipes/phoronix-test-suite.sh"
  grep -q '^  local ver=[0-9.]* ' "$f"
  grep -qE '^  echo "[0-9a-f]{64}  pts.tar.gz" \| sha256sum -c -$' "$f"
  grep -q "exec %s/phoronix-test-suite" "$f"
  ! grep -q 'ln -s' "$f"
  grep -q 'libelf-dev' "$f"
  run "$PROVISION_ROOT/bin/recipe" show phoronix-test-suite
  [ "$status" -eq 0 ]
  [[ $output == *"method recipe"* ]]
}

@test "hardware-bench recipe: clones the repo and links the entry; results stay in ~/.shell/notes" {
  f="$PROVISION_ROOT/recipes/hardware-bench.sh"
  grep -q 'git clone https://github.com/njhoffman/hardware-bench' "$f"
  grep -q 'ln -sfn "$repo/bin/hardware-bench"' "$f"
  run "$PROVISION_ROOT/bin/recipe" show hardware-bench
  [ "$status" -eq 0 ]
  [[ $output == *"method recipe"* ]]
  grep -qF 'export HB_RESULTS="${SHELL_ROOT:-$HOME/.shell}/notes/hardware"' "$SHELL_ROOT/env/exports.sh"
  grep -qF 'export HB_NOTES="${SHELL_ROOT:-$HOME/.shell}/notes/hardware.md"' "$SHELL_ROOT/env/exports.sh"
}

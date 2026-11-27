#!/usr/bin/env bash
# Shared bats test helpers.
#
# PROVISION_ROOT: this checkout (the tests run against themselves, so a
# worktree tests its own files). SHELL_ROOT: the shell configuration the
# deploy steps work with, ~/.shell unless set.
PROVISION_ROOT=${PROVISION_ROOT:-$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)}
SHELL_ROOT=${SHELL_ROOT:-$HOME/.shell}
export PROVISION_ROOT SHELL_ROOT

# Load bats-support/bats-assert if present (optional).
_helpers="$(dirname "$BATS_TEST_FILENAME")/bats-helpers"
[ -r "$_helpers/bats-support/load.bash" ] && . "$_helpers/bats-support/load.bash"
[ -r "$_helpers/bats-assert/load.bash" ] && . "$_helpers/bats-assert/load.bash"
unset _helpers

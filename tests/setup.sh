#!/bin/sh
# One-shot installer for bats helper libraries. Run once. Idempotent.
set -eu

_here=$(dirname "$(readlink -f "$0")")
_helpers="$_here/bats-helpers"

mkdir -p "$_helpers"

# bats-support and bats-assert — lightweight, used by assert_* helpers.
if [ ! -d "$_helpers/bats-support" ]; then
  git clone --depth=1 https://github.com/bats-core/bats-support "$_helpers/bats-support"
fi
if [ ! -d "$_helpers/bats-assert" ]; then
  git clone --depth=1 https://github.com/bats-core/bats-assert "$_helpers/bats-assert"
fi

echo "bats helpers installed at $_helpers"
command -v bats >/dev/null || {
  echo "warning: bats(1) not on PATH. install bats-core via your package manager." >&2
}

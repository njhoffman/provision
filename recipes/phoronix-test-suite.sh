#!/usr/bin/env bash
# phoronix-test-suite: the Phoronix Test Suite, used by hardware-bench
# (github.com/njhoffman/hardware-bench).
# https://github.com/phoronix-test-suite/phoronix-test-suite
#
# Pinned: hardware-bench's module (lib/hb_percentiles.php in its repo)
# uses the suite's internal classes, so bump the version and checksum together
# after checking the module still works. Not in Ubuntu 25.10's apt. The
# launcher finds its files from `dirname $0`, so ~/.local/bin gets a wrapper,
# not a symlink. hardware-bench keeps the suite's state in its own directory
# with uploads turned off; run the suite directly and it uses
# ~/.phoronix-test-suite/ with its own defaults.

install() {
  local ver=10.8.4 dir=~/.local/share/phoronix-test-suite
  sudo apt-get install -y php-cli php-xml php-zip php-gd php-sqlite3 \
    libelf-dev # for the kernel build, whose own list of packages lacks it
  RECIPE_TMP=${RECIPE_TMP:-$(mktemp -d)}
  cd "$RECIPE_TMP" || return
  curl -fL -o pts.tar.gz "https://github.com/phoronix-test-suite/phoronix-test-suite/releases/download/v$ver/phoronix-test-suite-$ver.tar.gz"
  echo "1f2092d536c0a3193efc53e4a50f3cee65c0ef1a78d31e5404f1c663fff7b7f4  pts.tar.gz" | sha256sum -c -
  rm -rf "$dir.new" && mkdir -p "$dir.new"
  tar -xzf pts.tar.gz -C "$dir.new" --strip-components=1
  rm -rf "$dir" && mv "$dir.new" "$dir"
  mkdir -p ~/.local/bin
  # shellcheck disable=SC2016 # $@ belongs to the wrapper
  printf '#!/bin/sh\nexec %s/phoronix-test-suite "$@"\n' "$dir" >~/.local/bin/phoronix-test-suite
  chmod 755 ~/.local/bin/phoronix-test-suite
}

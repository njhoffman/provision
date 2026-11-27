#!/usr/bin/env bash
# hardware-bench: benchmarks this machine through the Phoronix Test Suite and
# ranks each score among OpenBenchmarking.org results.
# https://github.com/njhoffman/hardware-bench
#
# Cloned into ghq's layout (~/ghq/github.com/njhoffman/hardware-bench, as deploy
# --with repos does), linked as ~/git/hardware-bench, and its command as
# ~/.local/bin/hardware-bench. An existing ~/git/hardware-bench is used as it is.
# Runs need the suite (`recipe install phoronix-test-suite`), --full also pt
# (`recipe install pt`). env/exports.sh points HB_RESULTS / HB_NOTES at
# ~/.shell/notes/hardware/ and ~/.shell/notes/hardware.md.

install() {
  local repo=~/git/hardware-bench dest=${XDG_BIN_HOME:-$HOME/.local/bin}/hardware-bench root dir
  if [[ ! -e $repo ]]; then
    root=$(git config --global ghq.root 2>/dev/null || echo "$HOME/ghq")
    dir=${root/#\~/$HOME}/github.com/njhoffman/hardware-bench
    [[ -d $dir/.git ]] || git clone https://github.com/njhoffman/hardware-bench "$dir"
    mkdir -p "${repo%/*}" && ln -s "$dir" "$repo"
  fi
  git -C "$repo" pull --ff-only || true
  if [[ -e $dest && ! -L $dest ]]; then
    echo "hardware-bench: $dest exists and is not a link; left alone" >&2
    return 1
  fi
  mkdir -p "${dest%/*}" && ln -sfn "$repo/bin/hardware-bench" "$dest"
}

configure() {
  echo "run: hardware-bench -n (plan), hardware-bench (quick set), hardware-bench --full"
}

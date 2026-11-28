# provision tasks. Tests read the shell configuration at $SHELL_ROOT (default ~/.shell).

default:
    @just --list

# Run the bats suite (or the given files), in parallel when GNU parallel is present
test *files:
    #!/usr/bin/env bash
    set -euo pipefail
    files=({{ if files == "" { "tests/*.bats" } else { files } }})
    jobs=()
    command -v parallel >/dev/null && jobs=(--jobs "$(nproc)")
    exec bats "${jobs[@]}" "${files[@]}"

# Docker integration test: deploy twice into fresh containers
test-docker *args:
    docker/run-docker {{ args }}

# Install bats-support and bats-assert into tests/bats-helpers
test-setup:
    tests/setup.sh

# Show what deploy would change on this host
plan *args:
    ./deploy --dry-run {{ args }}

# Deploy this host
deploy *args:
    ./deploy {{ args }}

# shellcheck every script (settings in .shellcheckrc)
lint:
    shellcheck -x deploy lib/*.sh steps/*.sh post/*.sh recipes/*.sh recipes/lib/*.sh bin/recipe bin/scan-deps bin/tools-snapshot docker/run-docker tests/setup.sh

# provision tasks. Tests read the shell configuration at $SHELL_ROOT (default ~/.shell).

default:
    @just --list

# Run the bats suite (or the given files) through test-progress, in parallel when GNU parallel is present
test *files:
    #!/usr/bin/env bash
    set -euo pipefail
    files=({{ if files == "" { "tests/*.bats" } else { files } }})
    jobs=()
    command -v parallel >/dev/null && jobs=(--jobs "$(nproc)")
    # Progress, per-run records and TEST_PROGRESS_MODE (pane|events) through the shell
    # config's test-progress; plain bats where it is missing (CI, a bare host).
    tp=${SHELL_ROOT:-$HOME/.shell}/scripts/test-progress
    [[ -x $tp ]] || exec bats "${jobs[@]}" "${files[@]}"
    exec "$tp" run -- bats "${jobs[@]}" "${files[@]}"

# Docker integration test: deploy twice into fresh containers
test-docker *args:
    docker/run-docker {{ args }}

# Install bats-support and bats-assert into tests/bats-helpers
test-setup:
    tests/setup.sh

# Write this host's Claude Code settings (all but the hooks) to the shell config's claude/settings.base.json
claude-save:
    #!/usr/bin/env bash
    set -euo pipefail
    . steps/75-claude.sh
    root=${SHELL_ROOT:-$HOME/.shell}
    claude_save_base "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" "$root/claude/settings.base.json"
    git -C "$root" diff --stat -- claude/settings.base.json

# Show what deploy would change on this host
plan *args:
    ./deploy --dry-run {{ args }}

# Deploy this host
deploy *args:
    ./deploy {{ args }}

# shellcheck every script (settings in .shellcheckrc)
lint:
    shellcheck -x deploy lib/*.sh steps/*.sh post/*.sh recipes/*.sh recipes/lib/*.sh bin/recipe bin/scan-deps bin/tools-snapshot docker/run-docker tests/setup.sh

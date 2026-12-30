# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

`provision` provisions a Debian/Ubuntu host (native or WSL) with the shell
configuration in `~/.shell` (`njhoffman/shell`), or pushes both trees to
another host and deploys there. It was extracted from `~/.shell/deploy/`; the
two repos are separate but tightly coupled:

- `DEPLOY_ROOT` is this checkout (resolved from `deploy`'s own path; normally
  `~/git/provision` -> `~/ghq/github.com/njhoffman/provision`).
- `SHELL_ROOT` is the shell configuration (default `~/.shell`; preflight
  refuses any other location because the config hardcodes it).
- The rc templates are the shell repo's (`$SHELL_ROOT/rc/`), and host-private
  data (`migrate.list`, the NAS share, `greeter/HOST.conf`) lives in `$SHELL_ROOT/provision/`,
  never in this repo.

## Commands

- `./deploy --dry-run` — show the plan without changing anything. `./deploy --list`
  lists steps and post-steps; `--only`, `--skip`, `--with`, `--tier` select them.
- `just test [FILES]` — the bats suite through `~/.shell/scripts/test-progress run`
  (`bats --jobs $(nproc)` when GNU parallel is present; plain bats where
  test-progress is missing). One file runs directly: `bats tests/deploy_test.bats`.
  `tests/setup.sh` installs bats-support and bats-assert into
  `tests/bats-helpers/` (optional). **Claude: run the full suite with the
  Monitor tool on `TEST_PROGRESS_MODE=pane just test`** (`events` outside tmux)
  and read the `output.log` its done line names
  (`~/.local/state/test-progress/provision/<run id>/`) for failures.
- `tests/windows_test.bats` needs `pwsh` (skipped without it).
- `just lint` — shellcheck over every script (`.shellcheckrc` disables the
  indirect-call false positives); keep it clean.
- CI (`.github/workflows/ci.yml`) runs lint and the suite on ubuntu-24.04
  with the shell repo checked out via the `SHELL_REPO_TOKEN` secret; new test
  dependencies go in its apt line.
- `docker/run-docker [--tier full] [IMAGE ...]` — integration test: deploys
  twice into fresh debian:12 / debian:13 / ubuntu:24.04 containers (first run
  must succeed, second must find everything in place). Slow; set
  `GITHUB_TOKEN` to avoid GitHub API rate limits.
- `bin/recipe pick | install NAME` — optional programs from `recipes/catalog.tsv`.

## Architecture

- `deploy` — entry point: option parsing, tier detection, logging
  (`~/.cache/shell/deploy/`), backups (`~/.shell-backup/<stamp>/`), `--host`
  push over ssh with tar.
- `lib/core.sh` — manifest parsing, apt, GitHub releases, backups, rc linking.
  `lib/ui.sh` — output and the run summary.
- `steps/NN-name.sh` — run in numeric order. Each sets `STEP_TITLE` (optionally
  `STEP_TIERS`, `STEP_CRITICAL`) and defines `step_run`, reporting only through
  the `ui_*` helpers (`ui_present`, `ui_planned`, `ui_failed`, `ui_skipped`, ...).
  Every step must check before it changes anything and honour `DRY_RUN`:
  re-running deploy is how a host is updated.
- `post/name.sh` — opt-in post-steps (`--with`), same contract; `*.list` files
  beside them are their inputs.
- `manifest/packages.tsv` — `cmd tier method source extra [hosts]`; every
  command the shell config probes for must be here or in `manifest/ignore.txt`
  (checked by `tests/deploy_test.bats` via `bin/scan-deps`).
- `recipes/` — `catalog.tsv` plus `<name>.sh` (`install`, `install_<variant>`,
  `configure`), run by `bin/recipe`; `recipes/lib/` holds shared helpers.
- `systemd/`, `udev/`, `modprobe/`, `apparmor/`, `networkmanager/`, `wifi/`,
  `sddm/` — files installed by steps. `windows/setup-wsl.ps1` — WSL bootstrap.

## Conventions

- Bash 5, `set -uo pipefail` in `deploy`; steps are sourced, not executed.
- Tests resolve `PROVISION_ROOT` from the test file, so a worktree tests its
  own files; keep it that way (no hardcoded `~/git/provision` in tests).
- Versioning, CHANGELOG.md and TODO.md follow the global rules (git project:
  `VERSION` file plus annotated `vX.Y.Z` tags).

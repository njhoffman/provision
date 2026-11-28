# provision task list

Projects first, then small leftovers. Suggestions are proposals to discuss,
not decisions. Finished items are ticked; once a whole section is finished it
moves to `## Completed` at the end. Every item carries a priority, `(p1)`
high, `(p2)` normal or `(p3)` low, and a category: `[bug]`, `[feature]`,
`[refactor]`, `[docs]`, `[test]`, `[chore]` or `[perf]`.

Reviewed: 2026-11-27

## 1. Extraction from ~/.shell/deploy

The repo was split out of `~/.shell/deploy/`; the old tree still exists there
and has diverged (both sides changed files).

- [x] **First commit, version and tag.** (p1) [chore]
  Fresh start (decided: one initial commit, no history import from the shell
  repo). `VERSION` 0.1.0, commit, annotated tag `v0.1.0`; do not push.
- [x] **Add a .gitignore.** (p1) [chore]
  `tests/bats-helpers/` (cloned by `tests/setup.sh`) and `*.zwc` would be
  committed otherwise; `docker/run-docker` already excludes both from its
  build context.
- [x] **Merge the shell provision-split branch.** (p1) [chore]
  The shell side (commit ed2f193 on `provision-split`, worktree
  `~/.shell-provision-split`) moves rc/, notes/ and provision/ into the shell
  repo and turns deploy/ into forwarders. After the polybar session commits
  0.143.0 on shell main: rebase the branch, move `deploy/recipes/polybar.sh`,
  its catalog row and `tests/polybar_recipe_test.bats` here (test gets
  `load helpers`, `$PROVISION_ROOT/bin/recipe`, `$PROVISION_ROOT/recipes/`),
  delete them from shell, bump shell to 0.144.0, fast-forward main, tag,
  remove the worktree and branch. Never `git stash` in ~/.shell.
- [ ] **Drop the deploy/templates compat link in shell.** (p3) [chore]
  One release after the merge, once every host has relinked its rc files to
  `~/.shell/rc/` on a deploy.
- [x] **Stale "~/.shell/deploy" strings in installed files.** (p3) [chore]
  `steps/65-sudoers.sh:16` and `steps/67-earlyoom.sh:26` write
  `# Installed by ~/.shell/deploy (...)` headers into /etc. Change to
  `provision`; check whether the steps compare file contents (a header change
  would then rewrite every host's file once, which is fine but worth knowing).
- [x] **bin/scan-deps still excludes $root/deploy.** (p3) [refactor]
  `bin/scan-deps:21` skips `$root/deploy/*` of the shell tree; harmless once
  the old tree is gone, then drop the exclusion.

## 2. Testing

- [x] **Add a test entry point.** (p2) [test]
  README documents `~/.shell/tests/run`; this repo has no runner, justfile or
  Makefile. Add a `justfile` (`test`, `test-docker`, `lint`) or `tests/run`
  so `test-progress` and humans have one command.
- [x] **Add shellcheck.** (p2) [test]
  ~8k lines of bash across steps, post, recipes and lib with no lint step.
  Add `shellcheck -x deploy lib/*.sh steps/*.sh post/*.sh recipes/*.sh bin/*`
  to the justfile and fix or annotate the findings.
- [x] **migrate.list tests check the shell repo's data.** (p3) [test]
  Three `migrate.list:` tests in `tests/deploy_test.bats` (~1061-1160) read
  `$SHELL_ROOT/provision/migrate.list`, which this repo does not own. Move
  them to the shell repo's `tests/provision_contract_test.bats`, keeping only
  the post/migrate.sh behaviour tests here.
- [x] **Slow suite.** (p2) [perf]
  Serial run: recipe_test ~950 s, deploy_test ~230 s, alacritty ~90 s,
  windows ~60 s. `just test` uses `bats --jobs $(nproc)` when GNU parallel is
  present; profile recipe_test for the slow cases.
- [x] **Verify step couples both repos' suites.** (p3) [test]
  `steps/90-verify.sh:92` runs `$SHELL_ROOT/tests/*.bats` and
  `$DEPLOY_ROOT/tests/*.bats` in one bats call; a failure in either fails
  deploy's verify. Fine by design, but the summary should say which repo the
  failing test came from.
- [x] **CI.** (p3) [test]
  No GitHub Actions. A workflow running bats + shellcheck on push (docker
  run-docker is probably too slow/flaky for every push) would catch
  regressions before a host deploy does.

## Completed

### Documentation (completed 2026-11-27)

- [x] **README paths are pre-extraction.** (p1) [docs]
  README.md still says `git clone .../shell.git ~/.shell` then
  `~/.shell/deploy/deploy`, links `notes/`, `templates/`, `post/migrate.list`
  and `tests/run` (none exist here), and the Layout block shows `deploy/`,
  `templates/`, `notes/`, `test/`. Rewrite setup as "clone shell and
  provision, run `~/git/provision/deploy`", and point rc/migrate references
  at `$SHELL_ROOT/rc/` and `$SHELL_ROOT/provision/migrate.list`.
- [x] **Move the charon -> theseus checklist out of README.** (p2) [docs]
  "Current move: charon to theseus" is a host-specific task list; it belongs
  in TODO.md (or notes in the shell repo) rather than in the user-facing
  README. It also cross-references "TODO.md, 9." and "10." sections of the
  shell repo's TODO.md.
- [x] **Decide where notes/ lives.** (p2) [docs]
  Decided: `~/.shell/notes/` (private host knowledge). Recipes (`adb.sh`, `android-studio.sh`, `pt.sh`, `steam.sh`,
  `hardware-bench.sh`) and `catalog.tsv` reference `notes/`, which is only in
  `~/.shell/deploy/notes/`. Bring it here (host setup knowledge fits this
  repo) or fix the references.

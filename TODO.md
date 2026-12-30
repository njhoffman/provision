# provision task list

Projects first, then small leftovers. Suggestions are proposals to discuss,
not decisions. Finished items are ticked; once a whole section is finished it
moves to `## Completed` at the end. Every item carries a priority, `(p1)`
high, `(p2)` normal or `(p3)` low, and a category: `[bug]`, `[feature]`,
`[refactor]`, `[docs]`, `[test]`, `[chore]` or `[perf]`.

Reviewed: 2026-11-28

## 2. minerva handoff (2026-11-27)

State when handed off from charon: provision 0.3.2 and shell 0.146.0 on
charon's main. minerva runs Ubuntu 26.04.1, sudo needs
a password (run sudo steps from a terminal, not from Claude), and
`/usr/local/bin/polybar` (the broken 2023 build) is already gone.

- [x] **Settle minerva's uncommitted work before pulling.** (p1) [chore] (done 2026-11-27 21:52) Done 2026-11-27:
  provision 0.3.5 (renumbered from a local 0.3.2), shell 0.145.4, nvim 0.38.6, systemd 0.6.3.
  A minerva session left, uncommitted: `~/.shell/zsh/completions/sources.tsv`
  drops the three vectorcode rows; provision's `manifest/packages.tsv` adds
  `mpDris2` (mpdris2) and `fwupdmgr` (fwupd), and `manifest/toolsets/uv.list`
  drops chromadb and vectorcode. `~/.shell` also has one local commit,
  020ad6f (TODO: log and config scan after the 26.04 upgrade). Commit each in
  its repo (provision: patch bump, CHANGELOG entry; run `just lint` and the
  suite), then `git pull --rebase` both: minerva was at shell 0.145.1 and
  provision 0.3.0 (both have moved on since: shell 0.146.0, provision 0.3.2).
  Never `git stash` in ~/.shell.
- [x] **Relink minerva's systemd user units.** (p1) [bug] (done 2026-11-28 04:40) Done 2026-11-28: no unit links
  through `~/.shell/deploy/`, none broken; a dry run finds every unit linked and enabled.
  minerva's user units (clipd, xremap, notify-daemon, kdeconnect, powerd,
  audio-priority, zsh-complete-refresh, both slices, the mpd/soloist/spotifyd
  audio drop-ins) link into `~/.shell/deploy/systemd/`, gone since shell
  0.144.0; shell 0.146.2's `deploy/systemd` compat link resolves them again
  after the pull. Then relink properly: `deploy --only
  audio,clipd,kdeconnect,notify,zsh-complete-refresh,power` (restarts those
  units), and xremap's step (sudo) from a terminal. Do not use `systemctl
  reenable` on these: its disable half deletes the unit links themselves
  (they are symlinks), as happened on charon. Check with
  `find ~/.config/systemd/user -type l -lname '*/.shell/deploy/*'` (empty).
- [x] **Relink minerva's rc files to ~/.shell/rc.** (p2) [chore] (done 2026-11-27 22:46)
  `~/.zshrc` still points at `~/.shell/deploy/templates/zshrc`. After the
  pull: `~/git/provision/deploy --only rc --dry-run`, then without
  `--dry-run` (no sudo needed). It backs up and relinks the seven rc files
  and removes the old `~/bin -> scripts/` link (scripts/ is on PATH). Open a
  new shell to check. charon is done (2026-11-27); then the compat link item
  above can go.
- [x] **Build the polybar fork on minerva.** (p2) [feature] (done 2026-11-28 04:40) Done 2026-11-28:
  `~/.local/bin/polybar` is v3.7.2-nh.27 (built 03:38).
  `recipe install polybar` (or `polybar.update`): builds njhoffman/polybar
  master into `~/.local`. Its apt build dependencies need sudo, so run it
  from a terminal. Owned by the polybar session on charon until it confirms
  the build there; check its TODO notes first.
- [x] **Add the SHELL_REPO_TOKEN secret for CI.** (p2) [chore] (done 2026-12-04 10:31) Done
  2026-12-04: the secret is set and the shell checkout works. The first real
  test run then failed 4 tests (XDG_CONFIG_HOME leaking past the sandbox,
  scan-deps through a symlinked root), fixed in 0.8.1.

## 3. Sunshine (0.4.0)

`steps/77-sunshine.sh` adds LizardByte's apt repo, installs sunshine and
enables its user unit on full-tier graphical hosts.

- [ ] **Check the first real Sunshine install.** (p2) [test] (added 2026-11-28)
  minerva, 2026-11-28: `getcap /usr/bin/sunshine` shows `cap_sys_admin,cap_sys_nice=p`;
  the package's udev rule is `/usr/lib/udev/rules.d/60-sunshine.rules` (not /etc) with
  modules from `/usr/lib/modules-load.d/60-sunshine.conf`; the user unit
  (`app-dev.lizardbyte.app.Sunshine.service`, alias `sunshine.service`) is enabled,
  WantedBy=graphical-session.target, and running under i3, listening on 47984/47989/47990.
  Left: set the web UI's login on https://localhost:47990 (the first visitor sets it,
  and it listens on all interfaces) and pair a Moonlight client.
- [x] **One apt_repo for steps and recipes.** (p3) [refactor] (done 2026-11-28 04:55) Done 2026-11-28 (0.4.2):
  the recipe prelude sources core.sh, with an `as_root` that lets sudo prompt.
  `bin/recipe`'s prelude has its own `apt_repo` (plain sudo, may prompt) next
  to `apt_repo_add` in `lib/core.sh` (sudo -n via as_root). Recipes could
  source core.sh's version with an `as_root` that allows a prompt.
- [x] **alacritty recipe tests take about a minute each.** (p3) [perf] (done 2026-11-28 04:55) Done 2026-11-28 (0.4.1):
  setup linked `/usr/bin` file by file (one `ln` each); one `ln` per directory now, 49 s -> 1 s.
  `tests/alacritty_recipe_test.bats`: tests 1-16 took 55-60 s apiece on
  minerva (2026-11-28, serial: no GNU parallel there yet), so a full `just test`
  without parallel runs for hours. Find what each test waits on (a network
  fetch or a timeout in the stubs) and stub it out.

## Tests and manifest

- [x] **ignore.txt still lists fzx.** (p2) [test] (added 2026-12-30) (done 2026-12-30 02:41) `tests/deploy_test.bats`
  test 25 fails: `manifest/ignore.txt` lists `fzx` (added in 0.21.3), but the shell
  config no longer probes for it, so the stale-entry check fails the suite. Remove the line,
  or restore the probe if the alt-i picker still needs it.

## Completed

### Deploy re-runs (completed 2026-11-28)

- [x] **Unit steps restart their services on every deploy.** (p3) [bug] (done 2026-11-28 07:05) Done 2026-11-28 (0.4.4):
  `user_unit_refresh` restarts only for a new link, a changed unit file or newer code.
  `steps/76-clipd.sh:47`, `steps/76-kdeconnect.sh:48` and `steps/77-audio.sh:74`
  restart their units whenever `xsession.target` is active, even when nothing
  changed, so every re-run plans six restarts (against "check before changing").
  Possibly on purpose: the daemons run code from `~/.shell`, and a deploy after a
  pull should pick it up. Proposal: restart only when a link changed or the
  unit's script is newer than its `ActiveEnterTimestamp`.

### Extraction from ~/.shell/deploy (completed 2026-11-28)

- [x] **First commit, version and tag.** (p1) [chore] (done 2026-11-27 17:35)
  Fresh start (decided: one initial commit, no history import from the shell
  repo). `VERSION` 0.1.0, commit, annotated tag `v0.1.0`; do not push.
- [x] **Add a .gitignore.** (p1) [chore] (done 2026-11-27 17:35)
  `tests/bats-helpers/` (cloned by `tests/setup.sh`) and `*.zwc` would be
  committed otherwise; `docker/run-docker` already excludes both from its
  build context.
- [x] **Merge the shell provision-split branch.** (p1) [chore] (done 2026-11-27 18:31)
  The shell side (commit ed2f193 on `provision-split`, worktree
  `~/.shell-provision-split`) moves rc/, notes/ and provision/ into the shell
  repo and turns deploy/ into forwarders. After the polybar session commits
  0.143.0 on shell main: rebase the branch, move `deploy/recipes/polybar.sh`,
  its catalog row and `tests/polybar_recipe_test.bats` here (test gets
  `load helpers`, `$PROVISION_ROOT/bin/recipe`, `$PROVISION_ROOT/recipes/`),
  delete them from shell, bump shell to 0.144.0, fast-forward main, tag,
  remove the worktree and branch. Never `git stash` in ~/.shell.
- [x] **Drop the deploy/templates compat link in shell.** (p3) [chore] (done 2026-11-27 23:41)
  One release after the merge, once every host has relinked its rc files to
  `~/.shell/rc/` on a deploy. Unblocked 2026-11-27: charon and minerva both
  link `~/.shell/rc/` now (theseus will on its first deploy). Done in shell
  0.147.0. Left: `deploy/systemd` (shell 0.146.2), once no host's units link
  through `~/.shell/deploy/systemd/` (see the next item).
  theseus links `rc/` directly on its first deploy.
- [x] **Drop the deploy/systemd compat link in shell.** (p3) [chore] (done 2026-11-28 04:55) Done 2026-11-28
  (shell 0.152.0): minerva and charon clear; theseus never linked through it.
  shell 0.146.2 links `deploy/systemd -> ../../git/provision/systemd` so user
  units linked before the split keep resolving. charon's units link provision
  directly (2026-11-27). Check minerva with `find ~/.config/systemd/user -type l
  -lname '*/.shell/deploy/*'` (empty there on 2026-11-27); when every host is
  clear, remove it and its contract test in the shell repo.
- [x] **Stale "~/.shell/deploy" strings in installed files.** (p3) [chore] (done 2026-11-27 19:42)
  `steps/65-sudoers.sh:16` and `steps/67-earlyoom.sh:26` write
  `# Installed by ~/.shell/deploy (...)` headers into /etc. Change to
  `provision`; check whether the steps compare file contents (a header change
  would then rewrite every host's file once, which is fine but worth knowing).
- [x] **bin/scan-deps still excludes $root/deploy.** (p3) [refactor] (done 2026-11-27 19:58)
  `bin/scan-deps:21` skips `$root/deploy/*` of the shell tree; harmless once
  the old tree is gone, then drop the exclusion.

### Testing (completed 2026-11-27)

- [x] **Add a test entry point.** (p2) [test] (done 2026-11-27 17:35)
  README documents `~/.shell/tests/run`; this repo has no runner, justfile or
  Makefile. Add a `justfile` (`test`, `test-docker`, `lint`) or `tests/run`
  so `test-progress` and humans have one command.
- [x] **Add shellcheck.** (p2) [test] (done 2026-11-27 19:42)
  ~8k lines of bash across steps, post, recipes and lib with no lint step.
  Add `shellcheck -x deploy lib/*.sh steps/*.sh post/*.sh recipes/*.sh bin/*`
  to the justfile and fix or annotate the findings.
- [x] **migrate.list tests check the shell repo's data.** (p3) [test] (done 2026-11-27 19:58)
  Three `migrate.list:` tests in `tests/deploy_test.bats` (~1061-1160) read
  `$SHELL_ROOT/provision/migrate.list`, which this repo does not own. Move
  them to the shell repo's `tests/provision_contract_test.bats`, keeping only
  the post/migrate.sh behaviour tests here.
- [x] **Slow suite.** (p2) [perf] (done 2026-11-27 19:58)
  Serial run: recipe_test ~950 s, deploy_test ~230 s, alacritty ~90 s,
  windows ~60 s. `just test` uses `bats --jobs $(nproc)` when GNU parallel is
  present; profile recipe_test for the slow cases.
- [x] **Verify step couples both repos' suites.** (p3) [test] (done 2026-11-27 19:58)
  `steps/90-verify.sh:92` runs `$SHELL_ROOT/tests/*.bats` and
  `$DEPLOY_ROOT/tests/*.bats` in one bats call; a failure in either fails
  deploy's verify. Fine by design, but the summary should say which repo the
  failing test came from.
- [x] **CI.** (p3) [test] (done 2026-11-27 20:23)
  No GitHub Actions. A workflow running bats + shellcheck on push (docker
  run-docker is probably too slow/flaky for every push) would catch
  regressions before a host deploy does.

### Documentation (completed 2026-11-27)

- [x] **README paths are pre-extraction.** (p1) [docs] (done 2026-11-27 17:35)
  README.md still says `git clone .../shell.git ~/.shell` then
  `~/.shell/deploy/deploy`, links `notes/`, `templates/`, `post/migrate.list`
  and `tests/run` (none exist here), and the Layout block shows `deploy/`,
  `templates/`, `notes/`, `test/`. Rewrite setup as "clone shell and
  provision, run `~/git/provision/deploy`", and point rc/migrate references
  at `$SHELL_ROOT/rc/` and `$SHELL_ROOT/provision/migrate.list`.
- [x] **Move the charon -> theseus checklist out of README.** (p2) [docs] (done 2026-11-27 17:35)
  "Current move: charon to theseus" is a host-specific task list; it belongs
  in TODO.md (or notes in the shell repo) rather than in the user-facing
  README. It also cross-references "TODO.md, 9." and "10." sections of the
  shell repo's TODO.md.
- [x] **Decide where notes/ lives.** (p2) [docs] (done 2026-11-27 17:35)
  Decided: `~/.shell/notes/` (private host knowledge). Recipes (`adb.sh`, `android-studio.sh`, `pt.sh`, `steam.sh`,
  `hardware-bench.sh`) and `catalog.tsv` reference `notes/`, which is only in
  `~/.shell/deploy/notes/`. Bring it here (host setup knowledge fits this
  repo) or fix the references.

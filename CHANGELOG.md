# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.28.0] - 2027-01-01

### Added
- Step `git` (full tier, Ubuntu): git from the git-core PPA where the release's own is older than 2.54, the first that runs hooks
  from the git configuration. The dotfiles use one to follow the CI runs of every push.

## [0.27.0] - 2026-12-31

### Changed
- `bats` comes from bats-core's newest release, in `~/.local/opt/bats`, not from apt, which is a release behind. A host that
  has bats keeps it until `deploy --upgrade` (or `deploy --only tools --upgrade`).

## [0.26.2] - 2026-12-31

### Added
- `luajit` in the full tier: prettypath runs under it when it is installed, about twice as fast on long lists.

## [0.26.1] - 2026-12-31

### Changed
- `deploy --with repos` clones `njhoffman/ai-ask`, the new name of `claude-ask`.

## [0.26.0] - 2026-12-30

### Added
- The `zsh-complete-refresh` step also links and enables `zsh-complete-warm.timer`: every half hour on AC power it makes
  outdated kept completion lists again (`zsh-complete warm --idle`, `~/.shell` 0.271.0).

## [0.25.0] - 2026-12-30

### Added
- The `display` step installs `~/.shell/provision/greeter/HOST.conf`, when this host has one, as
  `/etc/displayd/greeter.conf`: the login screen's primary monitor (`primary = DP-0`, displayd 0.8.0). Hosts without
  one are unchanged.

## [0.24.0] - 2026-12-30

### Added
- Stash patch 0011: a Marker preview start (%) setting. A marker preview that the max duration cuts short starts
  that far into the room its marker leaves (0 at the marker's start, 100 ending at its end), and the marker's
  screenshot is taken there too. `~/.stash/scripts/marker-previews` regenerates the previews made with other
  settings.

## [0.23.0] - 2026-12-30

### Added
- Deploy step `tailscale` (full tier, not WSL): Tailscale from its own apt repo, with `tailscaled` enabled. A source
  written by Tailscale's `install.sh` is rewritten, not doubled. Logging in and routes stay manual.

### Removed
- `tailscale` from `manifest/toolsets/go.list`: that build is the client alone, and in `~/go/bin` it hides the
  packaged one. The step names a leftover copy, and `bin/tools-snapshot` no longer lists it.

## [0.22.1] - 2026-12-30

### Fixed

- `manifest/ignore.txt` no longer lists `fzx`: the shell's alt-i picker stopped probing for it (fzx's own repo
  installs it), so the stale-entry test failed.

## [0.22.0] - 2026-12-30

### Added
- Stash patch 0010: a list sorted by Random keeps its order (per list type, in the browser) until Reshuffle is pressed,
  instead of a new order each time the list opens; front page rows still change each visit.
- `tests/stash_patches_test.bats`: tests the files the Stash patches add (the random seed store, under Node).

## [0.21.5] - 2026-12-30

### Fixed
- Stash patch 0009: Batch Update Performers no longer panics on a performer merged on the stash-box
  (stashapp/stash#7407, closed upstream as not planned), which stopped the rest of the batch; the
  studio batch had the same nil dereference. With Go tests for both.

## [0.21.4] - 2026-12-30

### Fixed
- The local Stash patches 0003 to 0008 apply to develop again (5720c0cf5). Upstream's configurable
  codecs for generated videos (#7367) moved the code under 0003 to 0007, so `recipe install stash`
  stopped with "does not apply". 0003 now passes the Preview generation preset into upstream's
  per-codec marker preview preset (an empty one keeps upstream's default); the others only moved.

## [0.21.3] - 2026-12-12

### Fixed
- `manifest/ignore.txt` declares `fzx`, which the shell's alt-i TODO picker (shell 0.240.0) probes
  for: it comes from `deploy --with repos` (`post/repos.list`), not the manifest. The shell's
  probe-contract test failed on it.

## [0.21.2] - 2026-12-12

### Added
- `recipe install rspec` (tag `ruby-dev`): RSpec as a user gem, which the shell's test-progress
  tests run its rspec formatter against (skipped without it).

## [0.21.1] - 2026-12-12

### Added
- `deploy --with repos` clones njhoffman/zsh-autosuggestions, the fork the shell config's zinit
  now loads, into ghq for work on it.

## [0.21.0] - 2026-12-11

### Added
- The claude step also merges the shell config's `claude/settings.base.json` into `~/.claude/settings.json` (its values win key by key; permission rules added on the host stay), links `claude/keybindings.json`, and adds the plugin marketplaces those settings declare and installs the plugins they enable, so every host has the same Claude Code setup.
- `just claude-save` writes this host's Claude Code settings, all but the hooks, back to `claude/settings.base.json`.

## [0.20.0] - 2026-12-11

### Changed
- The earlyoom step masks systemd-oomd, so that only one program kills processes when memory runs out.

## [0.19.0] - 2026-12-11

### Added
- The zinit step puts powerlevel10k at the commit the shell config pins (needs shell 0.218.0).

## [0.18.0] - 2026-12-11

### Added

- `recipe broken` lists installed programs that cannot start because a library is gone, as after a release upgrade;
  deploy's verify step warns about them.

### Fixed

- The tmux, i3, picom and alacritty recipes rebuild a program that no longer runs, instead of calling it up to date.

## [0.17.0] - 2026-12-11

### Added

- WSL: the clipd daemon is set up there too, started with `default.target`.

## [0.16.0] - 2026-12-11

### Changed

- `recipe install docker` installs Ubuntu's `docker.io`, buildx and Compose v2, replacing Docker CE when it is there:
  Docker's own repo is per release, so a release upgrade turned it off and the updates stopped.

## [0.15.4] - 2026-12-11

### Fixed

- The tests no longer stop the user's gpg-agent: the migrate tests ran the real `gpgconf --kill`, and a few in a row
  left gpg-agent's systemd units failed.

## [0.15.3] - 2026-12-11

### Fixed

- The `phoronix-test-suite` recipe installs libelf-dev: without it hardware-bench's kernel build fails.

## [0.15.2] - 2026-12-10

### Added

- Package breeze-gtk-theme: without it `desktop-theme` cannot offer `breeze-dark`.

## [0.15.1] - 2026-12-10

### Added

- The `apps` step installs the `icon-theme-breeze` snap, the breeze-dark icons for snap apps; without it
  snapd-desktop-integration keeps reporting that some required themes are missing.

## [0.15.0] - 2026-12-10

### Added

- Toolsets: Lua rocks and gems (`luarocks.list`, `gem.list`, installed per user), and a step `apps` for desktop apps
  (`snap.list`, `flatpak.list`; graphical hosts, needs sudo).
- `tools-snapshot --merge` adds this host's programs to the lists instead of replacing them, and it writes the four
  new lists. A list whose package manager is missing is left as it is.
- Toolset rows, the union of charon's and minerva's programs: cargo-audit, clang-tidy, cortex-cheatsheets, i3-me,
  keytrace and songfetch.
- Packages: flatpak, the Lua 5.1 headers (Lua rocks build against them), ruby-gtksourceview4 and ruby-extlib.

### Changed

- `toolsets` is a regular step of the full tier, no longer a post-step: every workstation deploy installs the full
  lists (`--skip toolsets,apps` leaves them out). `--with toolsets` still works.
- ripgrep, fd and bat come from their GitHub releases instead of apt, whose versions are behind. A host that has
  apt's keeps it until it is removed.
- fzf and ghq are installed with Go, so `gup` updates them; on minimal hosts, which have no Go, fzf still comes from its
  GitHub release.

### Fixed

- `tools-snapshot` keeps the source of a crate installed from a git URL: cargo no longer prints it with `git+`.

## [0.14.0] - 2026-12-10

### Changed

- The GTK theme is set as `Current`, the link in `~/.themes` that `~/.shell`'s `desktop-theme` (0.199.0) moves, so a
  deploy keeps the theme you switched to. The `theme` step picks Tokyonight-Dark-Storm only where none is chosen.

## [0.13.0] - 2026-12-09

### Added

- Deploy step `theme`: one look for every toolkit. It builds the Tokyonight-Dark-Storm GTK theme into `~/.themes` from a
  pinned commit (upstream is archived) and sets the GTK 2, Qt 5 and 6, Kvantum, KDE and cursor settings listed in
  `manifest/theme.tsv`, leaving the rest of those files alone (full tier, graphical hosts).
- The `gsettings` step sets the GTK theme, icons, cursor, font and the dark preference.
- Packages: qt5ct, qt6ct, Kvantum, the Breeze icons, Noto fonts, sassc and the GTK 2 murrine engine.

## [0.12.4] - 2026-12-09

### Fixed

- SDDM starts X with an open-file limit of 65536 (`ServerArguments=-nolisten tcp -lf 65536`). X inherited a limit of
  1024; at that limit no program could open a window and X logged millions of `accept() failed` lines. Takes effect at
  the next X start after `deploy --only display`.

## [0.12.3] - 2026-12-08

### Changed
- `windows/setup-wsl.ps1` installs `Ubuntu-26.04` by default (the latest LTS;
  `-Distro` still picks another), and its Windows Terminal font note names the
  installed distro's profile instead of a fixed `Ubuntu-24.04`.

## [0.12.2] - 2026-12-08

### Fixed

- glava recipe: installs libXrandr's headers (`libxrandr-dev`), which glava needs to build from 1.33.0 (monitor
  selection).

## [0.12.1] - 2026-12-05

### Fixed

- glava recipe: glava 1.19.0 installs its library privately in `lib/<triplet>/glava`; the recipe removes the copy
  an older release left in `lib/<triplet>`, which the build's rpath would otherwise load first, and the
  `include/glava.h` it no longer installs; a checkout's `just release` link is replaced at either path.

## [0.12.0] - 2026-12-05

### Added

- `claude` step: links `systemd/claude-shells.{service,timer}` and enables the timer, which
  runs `~/.shell/scripts/claude-shells check` every 10 minutes: Claude Code shells whose
  session is gone, or that have done nothing for hours, are stopped. Skipped without a user
  manager.

## [0.11.1] - 2026-12-04

### Fixed

- glava recipe: builds glava 1.12.0 and later, which renamed the meson option `disable_obs` to `obs`; the recipe
  reads the option name from the checkout it builds, so older release tags still build.

## [0.11.0] - 2026-12-04

### Added

- `deploy --with recipes` builds the njhoffman/polybar fork on graphical hosts (`polybar gui` in
  `post/recipes.list`), like the other forks: a host already at the fork's master only fetches.
  From fork release v3.7.2-nh.47 on, the build also installs the zsh, bash and fish completions
  the binaries generate, next to the man pages.

## [0.10.0] - 2026-12-04

### Changed

- `recipe install glava` builds the njhoffman/glava fork instead of upstream jarcode-foss/glava,
  at its newest release tag by default (`GLAVA_REF=master` for unreleased work). The fork builds
  with current GCC, so the `-fcommon` and forced C++ include workarounds are gone, and it installs
  the man page and zsh/bash/fish completions under `~/.local/share` too. The clone is
  `~/ghq/github.com/njhoffman/glava`: the recipe never builds in another checkout, since a build
  detaches HEAD and replaces `build/`.
- A `~/.local/bin/glava` or `libglava.so` that is a link (a checkout's `just release`) is replaced
  with the installed build, and the recipe says which links it replaced.

## [0.9.0] - 2026-12-04

### Added

- Recipe `glimmer`: the njhoffman/glimmer fork at its newest release tag (`GLIMMER_REF` for
  another ref), cloned into `~/ghq/github.com/njhoffman/glimmer` and built with the fork's own
  `just install` (GTK 3 headers through sudo when missing, the binary into `~/.cargo/bin`,
  completions, man page and `glimmer-themes`). Like picom, it lists the commits behind and builds
  only when the host isn't at the tag. `deploy --with recipes` runs it on graphical hosts.

### Removed

- glimmer from the cargo toolset list: it installed crates.io's `glimmer`, the unmaintained
  upstream (0.0.6). `tools-snapshot` leaves it out from now on, like the other recipe-built crates.

## [0.8.1] - 2026-12-04

### Fixed

- `bin/scan-deps` finds the config's probes when the shell root is a symlink (as in CI, where
  `~/.shell` links to the checkout). Before, it found nothing, so the manifest drift tests checked
  nothing there.
- The test suite no longer writes to the real `~/.config` on a host that sets `XDG_CONFIG_HOME`
  (GitHub runners do): `tests/deploy_test.bats` clears the XDG base directories, so its helpers
  use only the sandboxed `HOME`.

## [0.8.0] - 2026-12-04

### Added

- `socat` in the minimal tier: `ccstatusline-client` draws Claude Code's status line through
  ccstatusline's render server with it, and without it draws the slower way, starting Node each time.

## [0.7.0] - 2026-12-03

### Added

- Step `ssh`: ssh client defaults from the shell configuration's `share/ssh/config` (connection
  sharing through `~/.ssh/sockets`, keepalives) through an `Include` at the end of `~/.ssh/config`,
  inside `Host *`, so a host's own entries above it override them. A missing file is created with
  only that block; an existing one is copied to the deploy backup before the block is appended.

### Fixed

- The claude step's merge test expected no Stop hook of ours; shell 0.182.0 added one
  (`claude-tmux-activity`), and the test now counts the repo's entries.

## [0.6.0] - 2026-12-03

### Added

- The verify step checks that every `#!/usr/bin/env NAME` tool in `~/.local/bin` finds NAME from a
  shell that is neither login nor interactive (`ssh host cmd`, cron, units), with only the PATH sshd
  gives plus what `~/.zshenv` adds, and names the interpreters and tools that would fail. On minerva
  `ssh minerva ccstatusline` failed with "env: 'node': No such file or directory": node lives in
  pnpm's bin, which only login shells added (shell 0.174.2's `~/.zshenv` adds it).

## [0.5.0] - 2026-12-02

### Added

- `ruff` (the Python linter) in the full tier, installed with `uv tool install`: the first `uv` row in the
  manifest. Polybar's `./check.sh` skipped its lint on hosts without it.

### Changed

- The mpd step's notes say why the `~/.local/bin/mpd` link to the package's binary is the default: a source
  build stops starting when an upgrade removes the libraries it was linked against (charon's, 2026-11-27).

## [0.4.4] - 2026-11-28

### Fixed

- Re-running deploy no longer restarts clipd, KDE Connect (its daemon, resume service and
  watchdog timer) and audio-priority every time. In an X session each unit is started when it
  is not running, and restarted only when its link was made this run, its unit file changed,
  or its code is newer than its start: the program it runs, or every file of the
  `scripts/tools/NAME/` package that program links into (bytecode such as `__pycache__` does
  not count). The reason shows beside the restart, and an unchanged unit shows as "running,
  up to date". The shared helper is `user_unit_refresh` in `lib/core.sh`.

## [0.4.3] - 2026-11-28

### Fixed

- A package installed for more than one architecture (amd64 and i386, as on charon) counts
  as installed: `dpkg-query` prints its status once per architecture with no separator, so
  `installedinstalled` failed the check and recipes ran `sudo apt-get install` for packages
  already there (polybar's `libxcb1-dev`). Fixed in `apt_missing`, `bin/recipe`'s
  `is_installed` and the polybar, alacritty and projectMSDL recipes' dependency checks.

## [0.4.2] - 2026-11-28

### Changed

- Recipes' `apt_repo` is deploy's `apt_repo_add` from `lib/core.sh` (bin/recipe's prelude
  sources it), so steps and recipes add apt repositories the same way: the key fetched and
  dearmored first, keyring and source installed with `install -D`. In recipes sudo may still
  prompt; recipes also get `apt_repo_present` and the other core.sh helpers.

## [0.4.1] - 2026-11-28

### Fixed

- `tests/alacritty_recipe_test.bats` runs in seconds instead of about a minute per test. Its
  setup hid the host's alacritty by linking every other file in `/usr/bin` one `ln` at a
  time (thousands of processes per test); it now links each directory with a single `ln`.

## [0.4.0] - 2026-11-28

### Added

- Sunshine step (full tier, graphical hosts, not under WSL): adds LizardByte's apt repo on Cloudsmith (the key and
  source their setup script writes, without running it as root; a source that script left behind is rewritten),
  installs `libcap2-bin` and `sunshine` so the package can set its capture capabilities, then enables the
  `app-dev.lizardbyte.app.Sunshine.service` user unit and starts it when a graphical session is up.
- `apt_repo_present` and `apt_repo_add` in `lib/core.sh` for signed-by third-party apt sources in steps.

## [0.3.6] - 2026-11-28

### Added

- `xbanish` (full tier, not under WSL): i3 starts it at login, and `just test` in the i3 config failed on a host
  without it.
- `parallel` (full tier): GNU parallel, which `just test` here uses for `bats --jobs`; without it the suite runs one
  test at a time.

## [0.3.5] - 2026-11-27

### Added

- `mpdris2` (`mpDris2`, the MPD D-Bus bridge the user unit runs) and `fwupd` (`fwupdmgr`,
  which the firmware-updater snap talks to) as full-tier apt rows outside WSL.

### Removed

- `vectorcode` and `chromadb` from the uv toolset: VectorCode is no longer used.

### Fixed

- The manifest tests compare in C collation, so a mixed-case command (`mpDris2`) no longer
  fails `comm` with "input is not in sorted order".

## [0.3.4] - 2026-11-27

### Fixed

- `tools/recipe/__pycache__/check.cpython-314.pyc` was committed by the initial
  import; any host that ran the recipe checker got a modified tracked file
  that blocked `git pull`. It is untracked now and `__pycache__/` and `*.pyc`
  are ignored.

## [0.3.3] - 2026-11-27

### Changed

- `background.slice` (test suites through test-progress, `bg.run`) gets
  CPUWeight and IOWeight 50 instead of 20: at loads of 25-40 with several
  suites running, 20 starved timing-sensitive tests. Audio (`audio.slice`,
  1000) still comes first. Hosts where the slice is linked pick it up with
  `systemctl --user daemon-reload`.

## [0.3.2] - 2026-11-27

### Changed

- `just test` runs bats through the shell config's `test-progress run`
  (progress, a record of each run under `~/.local/state/test-progress/`,
  `TEST_PROGRESS_MODE=pane|events`), and plain bats where test-progress is
  missing, as in CI.

## [0.3.1] - 2026-11-27

### Fixed

- `just lint` passes with Ubuntu 24.04's shellcheck 0.9.0 (CI's) as well as
  0.11: `.shellcheckrc` also disables SC2317, 0.9's code for the indirectly
  called helpers, and the one intended `A && B && C || { ... }` is annotated.

## [0.3.0] - 2026-11-27

### Added

- GitHub Actions CI (`.github/workflows/ci.yml`): `just lint` and the bats
  suite on every push to main and every pull request. The suite checks out
  the private shell repo at `~/.shell` with the `SHELL_REPO_TOKEN` secret (a
  fine-grained token with read access to njhoffman/shell).

### Fixed

- `deploy --dry-run` created `~/.local/bin` on a host without `fd` or `bat`
  (the Debian rename links); a dry run now changes nothing there.

## [0.2.2] - 2026-11-27

### Changed

- The verify step runs the shell configuration's and provision's bats suites
  separately, as `bats suite (shell)` and `bats suite (provision)`, so a
  failure says which repo it came from; each has its own count, failures and
  TAP block in the deploy log. A repo without tests is reported skipped.
- The `migrate.list` checks moved to the shell repo (shell 0.145.1), which
  owns that list.

### Removed

- `bin/scan-deps` no longer excludes the shell repo's `deploy/` (only the
  forwarder and the rc compat link remain there; the scan is unchanged).

## [0.2.1] - 2026-11-27

### Added

- `just lint` runs shellcheck over every script, with `.shellcheckrc` for the
  indirect-call patterns steps and recipes use; the tree is clean.

### Changed

- `/etc/sudoers.d/shell-env` and `/etc/default/earlyoom` say they were
  installed by provision. The next deploy rewrites each file once (and
  restarts earlyoom once) for the new header.

### Fixed

- A shellcheck directive inside the `--host` push pipeline in `deploy` (and
  one in the toolsets post-step) kept shellcheck from parsing those
  functions at all; they are checked again.

## [0.2.0] - 2026-11-27

### Added

- `recipe install polybar` builds the njhoffman/polybar fork (master, or
  `POLYBAR_REF`: a fork tag, branch or commit) into `~/.local`, replacing the
  apt row in the catalog. It lists the commits since the installed build and
  asks first, reports how far the fork's master is behind upstream, builds out
  of tree in `~/.cache/polybar/build`, and puts the clone back on its branch
  afterwards. Moved here from the shell repo (shell 0.143.0).

## [0.1.0] - 2026-11-27

### Added

- Host provisioning split out of the shell repository (`~/.shell/deploy`) into
  its own repository: `deploy` with its steps, post-steps, manifest, recipes,
  systemd units, Windows/WSL setup and the bats and Docker tests. The shell
  configuration stays in `~/.shell`; its rc templates and host-private data
  (`migrate.list`) are read from there.
- `justfile`: `test` (parallel bats), `test-docker`, `test-setup`, `plan`
  and `deploy`.
- CLAUDE.md, TODO.md and this changelog.

### Changed

- Tests read `migrate.list` from the shell repo and `run-docker` from
  `docker/`.
- The stash tests use a placeholder share (`//nas.example/share`) instead of
  a real NAS address; the real share is read from the shell repo's private
  `provision/stash.conf`.

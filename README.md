# provision

Provisions a Debian/Ubuntu host (native or WSL) with my shell configuration
(`~/.shell`, a private repo: [njhoffman/shell](https://github.com/njhoffman/shell)). It installs packages and release tools, links the rc files, bootstraps
zinit, makes zsh the login shell, wires up Claude Code, then checks the result.
Every step checks before it changes anything, so re-running is safe and is how
you update a host.

`deploy` runs the steps; `recipe` installs optional programs from
[recipes/](recipes/). Both work on `~/.shell` (`SHELL_ROOT`), which a run
clones when it is missing. What is private to my hosts (the paths a migration
copies, the NAS share, host notes) stays in `~/.shell`: `provision/` and
`notes/` there. Without them those steps are skipped.

`~/.shell/deploy/deploy` and `~/.shell/scripts/recipe` forward here, cloning
this repo into `~/ghq/github.com/njhoffman/provision` (linked as
`~/git/provision`) when it is missing, so a host still bootstraps from the
shell repo alone.

- [Set up a new host](#set-up-a-new-host)
- [Options and tiers](#options-and-tiers)
- [Steps](#steps)
- [Moving from an old machine](#moving-from-an-old-machine)
- [Changing what gets deployed](#changing-what-gets-deployed)
- [Testing](#testing)
- [Layout](#layout)

## Set up a new host

### Native Debian/Ubuntu

1. Install the OS, update, reboot. Install media, the terminal profile and
   other first-boot details are in `~/.shell/notes/new-host.md`.
2. Give the host its own GitHub key:

   ```sh
   ssh-keygen -t ed25519 -C <email>   # add ~/.ssh/id_ed25519.pub on GitHub
   ssh -T git@github.com
   ```

3. Clone and deploy:

   ```sh
   git clone git@github.com:njhoffman/shell.git ~/.shell
   ~/.shell/deploy/deploy --dry-run                    # see the plan first (clones provision)
   ~/.shell/deploy/deploy --with dotfiles,repos        # same as ~/git/provision/deploy
   ```

   `dotfiles` checks out the bare dotfiles repo into `~/.cfg` (work tree
   `$HOME`, conflicting files backed up first). `repos` clones
   [post/repos.list](post/repos.list) into the ghq layout and links each
   into `~/git`.
4. Open a new terminal (zsh is now the login shell; log out and in once for
   the change to apply everywhere).
5. Optional programs: `recipe pick`, or `recipe install NAME`. Deploy runs only
   the recipes in [post/recipes.list](post/recipes.list) (tmux, nvim and, on
   graphical hosts, the alacritty fork, from source), and only with
   `--with recipes`.

### From a configured machine (push)

```sh
~/.shell/deploy/deploy --host user@box --with dotfiles,repos
```

Copies `~/.shell` and this repo (to `~/git/provision`) over ssh with tar
(rsync isn't needed on the target), keeps each previous copy beside it as
`.prev`, then runs deploy there with a tty so sudo can prompt. It refuses when
either remote copy has uncommitted changes, unless you pass `--force`. Other options pass through.

### WSL

From Windows, in PowerShell (5.1 is fine):

```powershell
powershell -ExecutionPolicy Bypass -File .\setup-wsl.ps1 -WslHostname <name> -DryRun
powershell -ExecutionPolicy Bypass -File .\setup-wsl.ps1 -WslHostname <name>
```

[windows/setup-wsl.ps1](windows/setup-wsl.ps1) enables WSL2 (rebooting and
resuming if needed), sets the networking mode, installs or adopts the distro,
and writes `/etc/wsl.conf`: systemd on, default user, hostname, and
`appendWindowsPath = false`. It runs sshd on port 2222 (key-only, firewall
rule, a keepalive task while you're logged in to Windows), creates the WSL
side's own GitHub key, installs the Nerd Fonts on Windows, then hands off to
deploy (`-Handoff clone` deploys inside WSL, `push` prints a `deploy --host`
command). It is safe on an existing distro: it only fills in what is missing.
`-WslHostname` defaults to `<computername>-wsl` and picks the host profile.

Under WSL, `env/paths.sh` adds back only the Windows system dirs
(`clip.exe`, `explorer.exe`, `powershell.exe`). `clip` and the `xsel.*`
aliases use the Windows clipboard through `win32yank.exe`, and the
`nowsl`-tagged packages are skipped.

## Options and tiers

`deploy --help` has the full list. The ones you'll actually use:

| Option | Effect |
|---|---|
| `--dry-run` | Report what would change; change nothing |
| `--tier minimal\|full` | `full` = workstation extras; default `full` when a GUI is detected (WSLg counts), else `minimal` |
| `--with a,b` / `--post` | Run these post-steps / every post-step |
| `--from SOURCE` | Source for the `migrate` post-step |
| `--only a,b` / `--skip a,b` | Run only / skip steps by name (preflight always runs). `--only none` runs no regular steps, only the `--with` ones |
| `--upgrade` | Reinstall GitHub-release tools even when present |
| `-y` / `-v` | No confirmation prompt / stream command output |
| `--list` | Steps and post-steps |

The tier is saved as `SHELL_TIER` in `~/.config/shell/local.sh` (host-local,
not in git); minimal hosts must start cleanly without full-tier tools.

Each run logs to `~/.cache/shell/deploy/deploy-<stamp>.log` (`latest.log`
points at the newest). Files it replaces go to `~/.shell-backup/<stamp>/`.

## Steps

Run in order; preflight, packages and rc stop the run when they fail.

| Step | Does |
|---|---|
| `preflight` | Checks before changing anything: repo at `~/.shell`, Debian/Ubuntu, bash 5+, sudo, network, disk space; reports GUI/WSL |
| `packages` | apt rows of [manifest/packages.tsv](manifest/packages.tsv), plus the en_US.UTF-8 locale |
| `git` | git from the git-core PPA where Ubuntu's is older than 2.54, the first with hooks in `~/.gitconfig` (full tier, Ubuntu; sudo) |
| `tools` | The manifest's non-apt rows: GitHub releases (fzf, nvim, lsd and others newer than apt), the Go and Rust toolchains, `go`, `cargo`, `pnpm` and `uv` programs, `ghq` clones, `url` scripts, and function rows into `~/.local/bin` / `~/.local/opt` |
| `rc` | Links `~/.profile`, `~/.bashrc`, `~/.zshrc` and the rest to `~/.shell/rc/`, `~/bin` to `scripts/`, writes the tier file, enables `.githooks/` |
| `ssh` | Adds `Include ~/.shell/share/ssh/config` (inside `Host *`) at the end of `~/.ssh/config`, so host entries above it override the shared defaults (ControlMaster, keepalives); creates the file when missing, backs it up before appending, and makes `~/.ssh/sockets` (mode 700) |
| `completions` | Fetches configured completions and generates native ones (`zsh/completions/`) |
| `zinit` | Bootstraps zinit and clones every plugin now instead of in your first shell |
| `login-shell` | `chsh` to zsh |
| `sudoers` | env_keep drop-in so editor/terminal vars survive sudo (works with sudo-rs) |
| `tailscale` | Adds Tailscale's apt repo, installs it and enables `tailscaled`; `sudo tailscale up` and any routes stay manual (full tier, not WSL, where it belongs on Windows; sudo) |
| `fonts` | Nerd Fonts from [manifest/fonts.txt](manifest/fonts.txt) (full tier, GUI hosts; on WSL the fonts belong to Windows) |
| `claude` | Links `claude/commands/` into `~/.claude/commands/` and merges the hooks into `~/.claude/settings.json`, leaving other settings alone |
| `clipd` | Creates `~/.config/clipd/config.toml` from `share/clipd/config.example.toml`; on X hosts links, enables and starts the `clipd` user unit (full tier) |
| `kdeconnect` | Links, enables and starts the `kdeconnect` and `kdeconnect-resume` user units, so paired devices connect from login on without the app (full tier, GUI hosts) |
| `zsh-complete-refresh` | Links the units of the weekly completion refresh and of the kept completion lists (every 30 min, when idle) and enables their timers (full tier) |
| `notify` | Links and enables the `notify-daemon` user unit, which makes the daemon chosen by `SHELL_NOTIFY_DAEMON` (notifyd by default) own notifications at each login, and runs `notify-daemon ensure` once (full tier, desktop hosts with a systemd user manager and an installed daemon) |
| `gsettings` | Desktop settings from [manifest/gsettings.tsv](manifest/gsettings.tsv), the GTK, icon and cursor themes among them (full tier, GUI hosts) |
| `theme` | Toolkit themes: builds the Tokyonight-Dark-Storm GTK theme into `~/.themes` (pinned commit), sets the GTK 2, Qt, KDE and cursor keys in [manifest/theme.tsv](manifest/theme.tsv), leaving the rest of those files alone, and picks that theme with `desktop-theme` where none is chosen yet; GTK 3 and 4 come from the dotfiles (full tier, GUI hosts) |
| `display` | Login screen and display layouts: SDDM as display manager with the theme, background and avatar from `sddm/`, `/etc/sddm.conf.d/zz-shell.conf` as its only config (others moved to `/var/backups/sddm-pre-shell/`), `displayd-greeter` as its DisplayCommand (panel off at the login screen when the lid is closed and an external monitor is connected; the monitor named in `~/.shell/provision/greeter/HOST.conf` (`primary = DP-0`), installed as `/etc/displayd/greeter.conf`, on and primary; never blocks login), acpid enabled, `~/.config/displayd/config.toml` seeded (full tier, desktop hosts) |
| `compile` | zcompiles the tree |
| `toolsets` | Installs what this host lacks from [manifest/toolsets/](manifest/toolsets/): `cargo.list` (through cargo-binstall, compiling only as its fallback), `go.list`, `uv.list`, `pnpm.list`, `luarocks.list` and `gem.list` (both per user). The lists are the union of the configured hosts' programs: `bin/tools-snapshot --merge` on a host adds its own. Present programs are counted, not updated; a failure is reported and the rest go on (full tier) |
| `apps` | Installs the desktop apps in `snap.list` and `flatpak.list` there that this host lacks, system-wide (full tier, GUI hosts, not WSL; sudo) |
| `verify` | Fresh bash and zsh start without errors, every manifest command resolves, the shell and provision bats suites pass, each reported on its own line |

Post-steps, opt-in with `--with`:

| Post-step | Does |
|---|---|
| `dotfiles` | Bare clone of the dotfiles repo into `~/.cfg`, checked out over `$HOME`; rc files stay owned by `~/.shell/rc/`; adds the `remote.origin.fetch` refspec a bare clone lacks and fetches once, so pushes leave the reflog entries `scripts/push-report` reads; an existing clone is fast-forwarded to origin when it is on origin's default branch, clean and not ahead (otherwise it says why not and what to run); sets the repo's `core.hooksPath` to `share/dotbare-hooks`, so a pull (and this step's fast-forward) reloads the systemd user units it changed (`scripts/dotbare-units-reload`) |
| `repos` | Clones [post/repos.list](post/repos.list) (`owner/repo [branch]`: the main projects, other own tools, a few third-party ones) into `~/ghq/<host>/<owner>/<repo>` and links each as `~/git/<repo>`. A line marked `install` also runs the repo's `just install` after the first clone, whenever the clone has moved since the last install (commit recorded in `~/.local/state/deploy/installs/`), or when its optional `just install-check` fails. An existing clone is fast-forwarded when it is on origin's default branch (or the given one), clean and not ahead; a clean clone of the same repo already at `~/git/<repo>` is moved into ghq and linked; other links or directories there are reported and left alone. The display step and the hardware-bench recipe clone the same way |
| `nvim` | The Neovim config (`njhoffman/nvim`) at `~/.config/nvim`: a clone there is fast-forwarded when clean, anything else (an old copy) is moved into the backup first; then `Lazy! restore` and `Lazy! clean` set the plugins to `lazy-lock.json`, again whenever the lock file changes. Runs before `repos` (nvcat's install checks Neovim's plugins) |
| `recipes` | `recipe install -y -f` for each name in [post/recipes.list](post/recipes.list) (tmux, nvim; alacritty, picom, i3, glimmer and polybar, marked `gui`, on graphical hosts only): the source-built recipes fetch and build only when the host is behind their ref; reported present when the command's file is unchanged |
| `migrate` | Copies `~/.shell/provision/migrate.list` paths from an old machine (next section) |

## Moving from an old machine

The old machine can stay in use the whole time: everything below can be
repeated and nothing changes the old machine. Details:
`~/.shell/notes/migrate.md`.

1. **Clear local-only work** on the old machine:
   `repo-triage -o ~/.local/state/shell/repo-triage.md`. It writes a checklist
   of repos with uncommitted changes, unpushed commits, branches without an
   upstream, stashes or no remote, split into your own repos, patched
   third-party repos (forks) and dirty third-party repos (usually build
   output). Run it again right before the switch.
2. **Deploy the new machine from git**, as above. Repos you're still working
   on belong in `post/repos.list`; push from whichever machine you used last.
3. **Copy what git doesn't hold**, from the new machine (the old one needs
   sshd and rsync):

   ```sh
   ~/.shell/deploy/deploy --only none --with migrate --from user@oldbox --dry-run
   ~/.shell/deploy/deploy --only none --with migrate --from user@oldbox
   ```

   `~/.shell/provision/migrate.list` rows are `path<TAB>mode<TAB>flags`, paths relative to
   `$HOME`:
   - `once`: copied only while missing here, so a re-run never overwrites
     what the new machine has started using (keys, databases, app profiles).
   - `sync`: copied every run, newer files win, nothing is deleted (media).
   - flags `private` (chmod go-rwx after copying) and `native` (skipped
     under WSL).

   `--from /path/to/old-home` reads a backup copy instead of ssh. SSH private
   keys are never copied; every host gets its own.
4. **Switch**: re-run triage and migrate once more, then retire the old
   machine.

For dual boot (native Linux + WSL on one laptop): treat them as two hosts,
each with its own `$HOME`, ssh key and host profile. Don't share one home
through `wsl --mount`. Turn off Windows Fast Startup, and keep the clocks in
step (`timedatectl set-local-rtc 1` on Linux, or `RealTimeIsUniversal` on
Windows).

## Changing what gets deployed

| To | Edit |
|---|---|
| Add a package or tool | Row in [manifest/packages.tsv](manifest/packages.tsv): `cmd tier method source extra [hosts]`. Methods `apt`, `gh` (release binary), `gh-opt` (release tree), `gh-deb`, `fn` (function in `steps/30-tools.sh`). Optional `hosts`: `wsl` or `nowsl` |
| Stop deploying something the config still probes for | Line in [manifest/ignore.txt](manifest/ignore.txt) |
| Add an optional program | Row in [recipes/catalog.tsv](recipes/catalog.tsv); multi-step installs get `recipes/<name>.sh` (`install`, `install_<variant>`, `configure`) |
| Add a step / post-step | `steps/NN-name.sh` / `post/name.sh` with `STEP_TITLE` (optionally `STEP_TIERS`, `STEP_CRITICAL`) and `step_run`, reporting through the `ui_*` helpers in [lib/ui.sh](lib/ui.sh) |
| Change an rc file | [templates/](templates/) (the home-directory files are links to them) |
| Clone another repo | [post/repos.list](post/repos.list) |
| Copy another non-git path | `~/.shell/provision/migrate.list` |
| Per-host shell settings | `zsh/profiles/hosts/<hostname>.{zshrc,profile,bashrc}` |
| Host knowledge that isn't an install | `~/.shell/notes/` (private) |

Every command the shell config probes for (`has foo`, `command -v foo`, ...)
must be in `packages.tsv` or `ignore.txt`; `tests/deploy_test.bats` checks it
with [bin/scan-deps](bin/scan-deps).

## Testing

```sh
just test                                           # this repo's bats suite (tests/run)
bats tests/deploy_test.bats                         # deploy helpers, manifest, migrate
bats tests/windows_test.bats                        # setup-wsl.ps1 via pwsh
docker/run-docker                                   # debian:12 debian:13 ubuntu:24.04, minimal
docker/run-docker --tier full ubuntu:24.04
```

The tests read the shell configuration from `SHELL_ROOT` (default `~/.shell`).
`run-docker` deploys twice into each fresh container: the first run must
finish without failures, the second must find everything in place. Set
`GITHUB_TOKEN` to get past GitHub's anonymous API limit.

## Layout

```
deploy            entry point
lib/              ui.sh (output, summary), core.sh (manifest, apt, releases, backups)
steps/            NN-name.sh, run in order
post/             opt-in post-steps plus repos.list and recipes.list
manifest/         packages.tsv, ignore.txt, fonts.txt, gsettings.tsv, theme.tsv, toolsets/
recipes/          optional programs (catalog.tsv + <name>.sh), run by bin/recipe
bin/              recipe, tools-snapshot, scan-deps
tools/recipe/     recipe check (Python)
systemd/ udev/ sddm/ apparmor/ modprobe/ networkmanager/ wifi/
                  files the steps install
windows/          setup-wsl.ps1
docker/           Docker integration test
tests/            bats suite
```

In `~/.shell`: `rc/` (the rc stubs the `rc` step links into `$HOME`),
`provision/` (migrate.list, stash.conf), `notes/` (host setup knowledge).

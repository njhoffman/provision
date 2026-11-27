# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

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

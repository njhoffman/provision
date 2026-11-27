# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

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

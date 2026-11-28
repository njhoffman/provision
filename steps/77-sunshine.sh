#!/usr/bin/env bash
# Sunshine, the game-stream host for Moonlight, from LizardByte's apt repo on
# Cloudsmith: the key and source that their setup script
# (dl.cloudsmith.io/public/lizardbyte/stable/cfg/setup/bash.deb.sh) writes,
# without running it as root. The source file keeps the script's name
# (lizardbyte-stable.list), so a host that ran the script gets its source
# rewritten rather than a second one with a conflicting Signed-By.
# The package's postinst loads uhid, installs its udev rules and sets
# cap_sys_admin on the binary for KMS capture, with setcap from libcap2-bin
# (not a dependency, so it goes in first). Then the user unit is enabled
# (WantedBy=graphical-session.target, which xsession.target binds) and started
# when a graphical session is up. Graphical hosts only, not under WSL.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
STEP_TITLE='Sunshine'
STEP_TIERS='full'
STEP_SUDO=1

SUNSHINE_REPO=lizardbyte-stable
SUNSHINE_KEY_URL=https://dl.cloudsmith.io/public/lizardbyte/stable/gpg.04C871E8D308324E.key
SUNSHINE_UNIT=app-dev.lizardbyte.app.Sunshine.service
SUNSHINE_OS_RELEASE=${SUNSHINE_OS_RELEASE:-/etc/os-release}

# The deb line for this distro and release, or nothing (status 1) where
# LizardByte publishes no repo.
sunshine_repo_line() {
  local id codename
  read -r id codename < <(
    # shellcheck disable=SC1090
    . "$SUNSHINE_OS_RELEASE" 2>/dev/null && printf '%s %s\n' "${ID:-}" "${VERSION_CODENAME:-}"
  )
  [[ $id == debian || $id == ubuntu ]] && [[ -n $codename ]] || return 1
  printf 'deb [signed-by={keyring}] https://dl.cloudsmith.io/public/lizardbyte/stable/deb/%s %s main' "$id" "$codename"
}

step_run() {
  if is_wsl || ((!GUI)); then
    ui_skipped "sunshine" "no graphical session"
    return 0
  fi
  local line pkg rc=0
  if ! line=$(sunshine_repo_line); then
    ui_skipped "sunshine" "no LizardByte repo for this distro"
    return 0
  fi

  if apt_repo_present "$SUNSHINE_REPO" "$line"; then
    ui_present "LizardByte apt repo" "$(apt_repo_file "$SUNSHINE_REPO")"
  elif ((DRY_RUN)); then
    ui_planned "LizardByte apt repo" "add key and source"
  else
    ui_run "add LizardByte apt repo" apt_repo_add "$SUNSHINE_REPO" "$SUNSHINE_KEY_URL" "$line" || return 1
  fi

  for pkg in libcap2-bin sunshine; do
    if [[ -z $(apt_missing "$pkg") ]]; then
      ui_present "$pkg" "installed"
    elif ((DRY_RUN)); then
      ui_planned "$pkg" "apt install"
    elif ! apt_available "$pkg"; then
      ui_failed "$pkg" "no install candidate"
      return 1
    else
      ui_run "install $pkg" apt_install "$pkg" || return 1
    fi
  done

  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "sunshine.service" "no systemd user manager"
    return 0
  fi
  if systemctl --user is-enabled -q "$SUNSHINE_UNIT" 2>/dev/null; then
    ui_present "sunshine.service" "enabled"
  else
    ui_run "enable sunshine.service" systemctl --user enable "$SUNSHINE_UNIT" || rc=1
  fi
  if systemctl --user is-active -q "$SUNSHINE_UNIT" 2>/dev/null; then
    ui_present "sunshine.service" "running"
  elif ! systemctl --user is-active -q graphical-session.target 2>/dev/null; then
    ui_skipped "start sunshine.service" "no graphical session up; starts with the next one"
  else
    ui_run "start sunshine.service" systemctl --user start "$SUNSHINE_UNIT" || rc=1
  fi
  return "$rc"
}

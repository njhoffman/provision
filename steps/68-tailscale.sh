#!/usr/bin/env bash
# Tailscale from its own apt repo (pkgs.tailscale.com), with the tailscaled
# system service enabled and running. The source file keeps the name their
# install.sh uses (tailscale.list), so a host that ran the script gets its
# source rewritten rather than a second one with a conflicting Signed-By.
# Logging in opens a browser and which routes a host advertises or accepts is
# the host's own choice, so both stay manual (`tailscale up`, `tailscale set`);
# tailscaled remembers them. Not under WSL: Tailscale runs on Windows there.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Tailscale'
STEP_TIERS='full'
STEP_SUDO=1

TAILSCALE_OS_RELEASE=${TAILSCALE_OS_RELEASE:-/etc/os-release}

step_run() {
  if is_wsl; then
    ui_skipped "tailscale" "not under WSL: install it on Windows"
    return 0
  fi
  local id codename url line
  read -r id codename < <(
    # shellcheck disable=SC1090
    . "$TAILSCALE_OS_RELEASE" 2>/dev/null && printf '%s %s\n' "${ID:-}" "${VERSION_CODENAME:-}"
  )
  if [[ $id != debian && $id != ubuntu ]] || [[ -z $codename ]]; then
    ui_skipped "tailscale" "no Tailscale repo for this distro"
    return 0
  fi
  url=https://pkgs.tailscale.com/stable/$id
  line="deb [signed-by={keyring}] $url $codename main"

  if apt_repo_present tailscale "$line"; then
    ui_present "Tailscale apt repo" "$(apt_repo_file tailscale)"
  elif ((DRY_RUN)); then
    ui_planned "Tailscale apt repo" "add key and source"
  else
    ui_run "add Tailscale apt repo" apt_repo_add tailscale "$url/$codename.asc" "$line" || return 1
  fi

  if [[ -z $(apt_missing tailscale) ]]; then
    ui_present "tailscale" "installed"
  elif ((DRY_RUN)); then
    ui_planned "tailscale" "apt install"
  elif ! apt_available tailscale; then
    ui_failed "tailscale" "no install candidate"
    return 1
  else
    ui_run "install tailscale" apt_install tailscale || return 1
  fi

  # The go.list build this package replaced: only the client, and its version
  # drifts from the daemon's when ~/go/bin comes first on PATH.
  if [[ -e $HOME/go/bin/tailscale ]]; then
    ui_warn "~/go/bin/tailscale" "can hide the packaged client; remove it"
  fi

  if [[ ! -d ${SYSTEMD_RUN_DIR:-/run/systemd/system} ]]; then
    ui_skipped "tailscaled.service" "systemd is not running"
  elif systemctl is-enabled -q tailscaled.service 2>/dev/null &&
    systemctl is-active -q tailscaled.service 2>/dev/null; then
    ui_present "tailscaled.service" "enabled, running"
  elif ((DRY_RUN)); then
    ui_planned "tailscaled.service" "enable and start"
  else
    ui_run "enable tailscaled.service" as_root systemctl enable --now tailscaled.service || return 1
  fi

  # `tailscale status` exits non-zero while logged out.
  if ((!DRY_RUN)) && [[ -d ${SYSTEMD_RUN_DIR:-/run/systemd/system} ]] && ! tailscale status >/dev/null 2>&1; then
    ui_note "Tailscale is not connected: run sudo tailscale up"
  fi
  return 0
}

#!/usr/bin/env bash
# File manager thumbnails: GNOME's thumbnail factory runs every thumbnailer
# inside bubblewrap, which needs an unprivileged user namespace. Ubuntu 24.04
# restricts those (kernel.apparmor_restrict_unprivileged_userns=1) to programs
# with an AppArmor profile that allows them, and bwrap has none, so it fails at
# "setting up uid map" and Nautilus makes no thumbnails at all (minerva,
# 2026-11-17). This step installs apparmor/bwrap as
# /etc/apparmor.d/bwrap (unconfined plus userns, like Ubuntu's own loupe and
# chrome profiles), loads it, checks that bwrap starts, and clears the
# thumbnail failure cache so files that failed are tried again. Skipped where
# the restriction is off or absent, without bwrap, and on hosts without a
# graphical session or under WSL.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Thumbnails (bwrap AppArmor profile)'
STEP_TIERS='full'
STEP_SUDO=1

BWRAP_PROFILE=${BWRAP_PROFILE:-/etc/apparmor.d/bwrap}
BWRAP_BIN=${BWRAP_BIN:-/usr/bin/bwrap}
USERNS_RESTRICT=${USERNS_RESTRICT:-/proc/sys/kernel/apparmor_restrict_unprivileged_userns}
THUMBNAIL_FAIL_DIR=${THUMBNAIL_FAIL_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/thumbnails/fail}

thumbnails_restricted() {
  [[ $(cat "$USERNS_RESTRICT" 2>/dev/null) == 1 ]]
}

thumbnails_bwrap_works() {
  "$BWRAP_BIN" --ro-bind / / true >/dev/null 2>&1
}

thumbnails_install_profile() {
  as_root install -m 0644 -o root -g root "$DEPLOY_ROOT/apparmor/bwrap" "$BWRAP_PROFILE" &&
    as_root apparmor_parser -r "$BWRAP_PROFILE"
}

step_run() {
  if is_wsl || ((!GUI)); then
    ui_skipped "thumbnails" "no graphical session"
    return 0
  fi
  if [[ ! -x $BWRAP_BIN ]]; then
    ui_skipped "thumbnails" "bwrap not installed"
    return 0
  fi
  if ! thumbnails_restricted; then
    ui_skipped "$BWRAP_PROFILE" "user namespaces are not restricted here"
    return 0
  fi

  if cmp -s "$DEPLOY_ROOT/apparmor/bwrap" "$BWRAP_PROFILE" && thumbnails_bwrap_works; then
    ui_present "$BWRAP_PROFILE" "installed, bwrap starts"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "$BWRAP_PROFILE" "from apparmor/, load it, clear ~/.cache/thumbnails/fail"
    return 0
  fi
  if ! command -v apparmor_parser >/dev/null 2>&1; then
    ui_skipped "$BWRAP_PROFILE" "apparmor_parser not installed"
    return 0
  fi

  ui_run "install and load $BWRAP_PROFILE" thumbnails_install_profile || return 1
  if ! thumbnails_bwrap_works; then
    ui_failed "$BWRAP_BIN" "still cannot create its namespace after loading the profile"
    return 1
  fi
  if [[ -d $THUMBNAIL_FAIL_DIR ]]; then
    rm -rf "$THUMBNAIL_FAIL_DIR" &&
      ui_changed "~/.cache/thumbnails/fail" "cleared, so failed files are thumbnailed again"
  fi
  return 0
}

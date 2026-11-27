#!/usr/bin/env bash
# The Stash share (SMB on the NAS) at /mnt/nfs, mounted on first access after
# login: an /etc/fstab line with x-systemd.automount, so boot never waits for
# the NAS and nothing needs running by hand. Away from home an access fails
# after 10s. The password goes into a root-only credentials file, asked for
# once on a terminal (or STASH_PASSWORD); nothing secret is kept in the repo.
# The share's address comes from $SHELL_ROOT/provision/stash.conf (STASH_SHARE,
# optionally STASH_SHARE_USER and STASH_MOUNT); without it the step is skipped.
# Then the Stash app, when the dotfiles carry ~/.stash/scripts/install
# (stash_app). Opt-in: deploy --only none --with stash.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_SUDO=1
STEP_TITLE='Stash share: automount at /mnt/nfs (opt-in)'

STASH_CONF=${STASH_CONF:-$SHELL_ROOT/provision/stash.conf}
# shellcheck source=/dev/null
[[ -z ${STASH_SHARE:-} && -r $STASH_CONF ]] && . "$STASH_CONF"
STASH_SHARE=${STASH_SHARE:-}
STASH_MOUNT=${STASH_MOUNT:-/mnt/nfs}
STASH_SHARE_USER=${STASH_SHARE_USER:-$USER}
STASH_CREDS=${STASH_CREDS:-/etc/samba/credentials/stash}
STASH_FSTAB=${STASH_FSTAB:-/etc/fstab}

# The fstab line: owned by the login user, SMB 3.1.1, never blocks boot.
stash_fstab_line() {
  local opts
  opts="credentials=$STASH_CREDS,uid=$(id -u),gid=$(id -g),vers=3.1.1"
  opts+=",_netdev,nofail,x-systemd.automount,x-systemd.mount-timeout=10"
  printf '%s %s cifs %s 0 0\n' "$STASH_SHARE" "$STASH_MOUNT" "$opts"
}

# Root-only credentials file; the password never reaches a command line.
stash_credentials() {
  if as_root test -s "$STASH_CREDS"; then
    ui_present "$STASH_CREDS" "present"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "$STASH_CREDS" "ask for the password of $STASH_SHARE_USER on $STASH_SHARE (mode 600, root)"
    return 0
  fi
  local pw=${STASH_PASSWORD:-}
  if [[ -z $pw ]]; then
    if ! { : </dev/tty; } 2>/dev/null; then
      ui_failed "$STASH_CREDS" "no terminal for the password prompt (or set STASH_PASSWORD)"
      return 1
    fi
    read -rs -p "Password for $STASH_SHARE_USER on $STASH_SHARE: " pw </dev/tty
    printf '\n' >/dev/tty
    [[ -n $pw ]] || { ui_failed "$STASH_CREDS" "empty password"; return 1; }
  fi
  # umask inside the root shell: the file is never readable by others, not even briefly.
  # shellcheck disable=SC2016 # $1 belongs to the root shell
  if printf 'username=%s\npassword=%s\n' "$STASH_SHARE_USER" "$pw" |
    as_root sh -c 'umask 077 && mkdir -p "${1%/*}" && cat >"$1"' sh "$STASH_CREDS"; then
    ui_changed "$STASH_CREDS" "written (mode 600, root)"
  else
    ui_failed "$STASH_CREDS" "could not write"
    return 1
  fi
}

# Append the line unless one for the mount point is there; a different one is left alone.
stash_fstab() {
  local want have
  want=$(stash_fstab_line)
  have=$(awk -v m="$STASH_MOUNT" '$1 !~ /^#/ && $2 == m' "$STASH_FSTAB" 2>/dev/null)
  if [[ $have == "$want" ]]; then
    ui_present "$STASH_FSTAB" "$STASH_MOUNT entry present"
    return 0
  fi
  if [[ -n $have ]]; then
    ui_failed "$STASH_FSTAB" "has a different $STASH_MOUNT entry; left alone (want: $want)"
    return 1
  fi
  if ((DRY_RUN)); then
    ui_planned "$STASH_FSTAB" "append: $want"
    return 0
  fi
  if printf '# Stash share, automounted on first access (~/.shell post/stash.sh)\n%s\n' "$want" |
    as_root tee -a "$STASH_FSTAB" >/dev/null; then
    ui_changed "$STASH_FSTAB" "$STASH_MOUNT automount"
  else
    ui_failed "$STASH_FSTAB" "could not append"
    return 1
  fi
}

# Mount point, then the automount unit (systemd generates it from fstab).
stash_activate() {
  local unit
  unit=$(systemd-escape -p --suffix=automount "$STASH_MOUNT")
  if ((DRY_RUN)); then
    ui_planned "$unit" "mkdir $STASH_MOUNT, daemon-reload, start"
    return 0
  fi
  as_root mkdir -p "$STASH_MOUNT" || { ui_failed "$STASH_MOUNT" "could not create"; return 1; }
  as_root systemctl daemon-reload || { ui_failed "$unit" "daemon-reload failed"; return 1; }
  if systemctl is-active -q "$unit" 2>/dev/null; then
    ui_present "$unit" "active"
  elif findmnt -n -t cifs "$STASH_MOUNT" >/dev/null 2>&1; then
    # systemd will not start an automount over a mount made by hand.
    ui_skipped "$unit" "$STASH_MOUNT is mounted by hand now; the automount takes over after the next boot"
  else
    ui_run "start $unit" as_root systemctl start "$unit"
  fi
}

step_run() {
  # --post runs every post-step; this one only on an explicit --with stash.
  if [[ ,${WITH:-}, != *,stash,* ]]; then
    ui_skipped "stash" "opt-in: --with stash"
    return 0
  fi
  if [[ -z $STASH_SHARE ]]; then
    ui_skipped "stash" "no share configured: set STASH_SHARE in $STASH_CONF"
    return 0
  fi
  if [[ ! -x /usr/sbin/mount.cifs && ! -x /sbin/mount.cifs ]]; then
    ui_failed "mount.cifs" "cifs-utils not installed (packages step)"
    return 1
  fi
  stash_credentials || return 1
  stash_fstab || return 1
  stash_activate
  stash_app
}

# The Stash app itself, when the dotfiles carry ~/.stash/scripts/install: the
# binary from `recipe install stash` (built only when behind its ref), then
# that script (venv, unit links, lingering, the USB library mount). It enables
# the units only on the host that already serves Stash; ~/.stash/scripts/
# move-server moves the server.
stash_app() {
  local script=${STASH_APP_INSTALL:-$HOME/.stash/scripts/install}
  local recipe=${RECIPE_CMD:-$DEPLOY_ROOT/bin/recipe}
  if [[ ! -x $script ]]; then
    ui_skipped "Stash app" "no ${script/#$HOME/\~} (the dotfiles carry it)"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "Stash app" "recipe install -y -f stash, then ${script/#$HOME/\~}"
    return 0
  fi
  ui_run "stash binary (recipe)" "$recipe" install -y -f stash || return 1
  ui_run "Stash app (${script/#$HOME/\~})" "$script"
}

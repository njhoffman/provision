#!/usr/bin/env bash
# Login screen (SDDM) and display layouts (displayd, its own repo:
# github.com/njhoffman/displayd, cloned into ghq and linked as ~/git/displayd and
# ~/.local/bin/displayd). From sddm/: the Gently-Blur-SDDM-6 theme
# (with its background) into /usr/share/sddm/themes/, face.icon as the user's
# avatar; from the displayd repo, sddm/displayd-greeter as
# /usr/local/libexec/displayd-greeter (SDDM's DisplayCommand: laptop panel
# off when the lid is closed and an external monitor is connected); and
# zz-shell.conf as the only SDDM config: /etc/sddm.conf and other drop-ins
# are moved to /var/backups/sddm-pre-shell/. Makes SDDM the display manager,
# enables acpid (lid events for `displayd daemon`, which i3 starts) and seeds
# ~/.config/displayd/config.toml, and preselects i3 when SDDM has no last
# session recorded. Desktop hosts only.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_SUDO=1
STEP_TITLE='Login screen and display layouts'
STEP_TIERS='full'

SDDM_SRC=$DEPLOY_ROOT/sddm
SDDM_THEME=Gently-Blur-SDDM-6
SDDM_THEME_DIR=/usr/share/sddm/themes/$SDDM_THEME
SDDM_DROPIN=/etc/sddm.conf.d/zz-shell.conf
SDDM_THEMES=${SDDM_THEMES:-/usr/share/sddm/themes}
# SDDM's Qt 6 greeter (0.21+, Ubuntu 25.04+). Without it only the Qt 5 greeter
# runs, and it cannot load the theme (Ubuntu 24.04: "library import requires a
# version").
SDDM_GREETER_QT6=${SDDM_GREETER_QT6:-/usr/bin/sddm-greeter-qt6}
# SDDM preselects the last session it recorded here (0.20 has no default
# session setting); a host that has none yet is given i3, which the desktop
# config assumes. Root-only, owned by sddm.
SDDM_STATE=${SDDM_STATE:-/var/lib/sddm/state.conf}
SDDM_I3_SESSION=${SDDM_I3_SESSION:-/usr/share/xsessions/i3.desktop}
SDDM_BACKUP=/var/backups/sddm-pre-shell
DISPLAYD_GREETER=/usr/local/libexec/displayd-greeter
# The login screen's monitor, per host: $SHELL_ROOT/provision/greeter/HOST.conf
# (`primary = DP-0`) as the file displayd-greeter reads.
DISPLAYD_GREETER_CONF=${DISPLAYD_GREETER_CONF:-/etc/displayd/greeter.conf}
DISPLAYD_REPO=${DISPLAYD_REPO:-$HOME/git/displayd}
DISPLAYD_URL=https://github.com/njhoffman/displayd
DISPLAYD_BIN=${XDG_BIN_HOME:-$HOME/.local/bin}/displayd

# The displayd checkout, like deploy --with repos: cloned into ghq's layout (or
# fast-forwarded when clean) and linked as ~/git/displayd (repo_checkout,
# lib/core.sh). 1 when there is no displayd checkout after.
display_fetch() {
  repo_checkout github.com/njhoffman/displayd "$DISPLAYD_URL" || return 1
  ((DRY_RUN)) && return 0
  [[ -x $DISPLAYD_REPO/bin/displayd ]] && return 0
  ui_failed "$DISPLAYD_REPO" "no bin/displayd in the checkout"
  return 1
}

# ~/.local/bin/displayd -> the checkout (what i3 runs); never replaces a real file.
display_link() {
  local src=$DISPLAYD_REPO/bin/displayd
  if [[ $(readlink "$DISPLAYD_BIN" 2>/dev/null) == "$src" ]]; then
    ui_present "$DISPLAYD_BIN" "linked"
  elif [[ -e $DISPLAYD_BIN && ! -L $DISPLAYD_BIN ]]; then
    ui_failed "$DISPLAYD_BIN" "exists and is not a link; left alone"
    return 1
  else
    ((DRY_RUN)) || mkdir -p "${DISPLAYD_BIN%/*}"
    ui_run "link $DISPLAYD_BIN -> $src" ln -sfn "$src" "$DISPLAYD_BIN"
  fi
}

# display_install SRC DEST MODE: install one file as root unless identical.
display_install() {
  local src=$1 dest=$2 mode=$3
  if cmp -s "$src" "$dest"; then
    ui_present "$dest" "installed"
    return 0
  fi
  ui_run "install $dest" as_root install -D -m "$mode" -o root -g root "$src" "$dest"
}

# The theme counts as installed when every file matches (extra files there are fine).
display_install_theme() {
  local src=$SDDM_SRC/themes/$SDDM_THEME changed
  # captured, not piped: under pipefail diff's own exit status would decide
  changed=$(diff -rq "$src" "$SDDM_THEME_DIR" 2>&1 | grep -v "^Only in $SDDM_THEME_DIR")
  if [[ -d $SDDM_THEME_DIR && -z $changed ]]; then
    ui_present "$SDDM_THEME_DIR" "installed"
    return 0
  fi
  # shellcheck disable=SC2317 # called through ui_run
  _display_theme() {
    as_root mkdir -p "$SDDM_THEME_DIR" &&
      as_root cp -r --no-preserve=ownership "$src/." "$SDDM_THEME_DIR/" &&
      as_root chown -R root:root "$SDDM_THEME_DIR" &&
      as_root chmod -R u=rwX,go=rX "$SDDM_THEME_DIR"
  }
  ui_run "install $SDDM_THEME_DIR" _display_theme
}

# Move /etc/sddm.conf and every drop-in but ours to $SDDM_BACKUP: SDDM reads
# /etc/sddm.conf after all drop-ins, so any key there would override ours.
display_sddm_aside() {
  local f others=()
  for f in /etc/sddm.conf /etc/sddm.conf.d/*; do
    [[ -e $f && $f != "$SDDM_DROPIN" ]] && others+=("$f")
  done
  if ((!${#others[@]})); then
    ui_present "/etc/sddm.conf.d/" "only zz-shell.conf"
    return 0
  fi
  # shellcheck disable=SC2317 # called through ui_run
  _display_aside() {
    local dest
    dest=$SDDM_BACKUP/$(date +%Y%m%d-%H%M%S)
    as_root mkdir -p "$dest" && as_root mv "${others[@]}" "$dest/"
  }
  ui_run "move ${others[*]} to $SDDM_BACKUP/" _display_aside
}

# The theme this host's greeter can load: ours with the Qt 6 greeter, else
# breeze when it is installed, else '' (SDDM's built-in default).
display_sddm_theme() {
  if [[ -x $SDDM_GREETER_QT6 ]]; then
    printf '%s' "$SDDM_THEME"
  elif [[ -d $SDDM_THEMES/breeze ]]; then
    printf breeze
  fi
}

# display_sddm_dropin OUT: zz-shell.conf with Current= set to that theme.
display_sddm_dropin() {
  local theme
  theme=$(display_sddm_theme)
  sed "s/^Current=.*/Current=$theme/" "$SDDM_SRC/zz-shell.conf" >"$1"
}

# i3 as the preselected session when SDDM has not recorded one; a session
# chosen on the login screen is never replaced. Keeps a recorded user.
display_sddm_session() {
  if [[ ! -f $SDDM_I3_SESSION ]]; then
    ui_skipped "SDDM session" "no $SDDM_I3_SESSION (i3 not installed)"
    return 0
  fi
  if as_root grep -qs '^Session=.' "$SDDM_STATE"; then
    ui_present "$SDDM_STATE" "a last session is recorded"
    return 0
  fi
  local user
  user=$(as_root sed -n 's/^User=//p' "$SDDM_STATE" 2>/dev/null)
  # shellcheck disable=SC2317 # called through ui_run
  _display_session() {
    local tmp rc
    tmp=$(mktemp) || return 1
    printf '[Last]\nSession=%s\nUser=%s\n' "$SDDM_I3_SESSION" "${user:-$USER}" >"$tmp"
    as_root install -D -m 0600 -o sddm -g sddm "$tmp" "$SDDM_STATE"
    rc=$?
    rm -f "$tmp"
    return "$rc"
  }
  ui_run "$SDDM_STATE: preselect i3" _display_session
}

# This host's greeter.conf; a host without one keeps what it has.
display_greeter_conf() {
  local host src
  host=$(uname -n)
  src=$SHELL_ROOT/provision/greeter/${host%%.*}.conf
  [[ -f $src ]] || return 0
  display_install "$src" "$DISPLAYD_GREETER_CONF" 0644
}

display_configure_sddm() {
  if [[ ! -x /usr/bin/sddm ]]; then
    ui_skipped "SDDM" "sddm not installed (packages step)"
    return 0
  fi
  local rc=0
  display_install "$DISPLAYD_REPO/sddm/displayd-greeter" "$DISPLAYD_GREETER" 0755 || rc=1
  display_greeter_conf || rc=1
  display_install_theme || rc=1
  display_install "$SDDM_SRC/face.icon" "/usr/share/sddm/faces/$USER.face.icon" 0644 || rc=1
  # Point SDDM at the greeter script only once it is in place.
  if ((!DRY_RUN)) && [[ ! -x $DISPLAYD_GREETER ]]; then
    ui_failed "$SDDM_DROPIN" "$DISPLAYD_GREETER missing; SDDM config left alone"
    return 1
  fi
  local dropin theme
  dropin=$(mktemp) || return 1
  # shellcheck disable=SC2064 # expand now: the path is local
  trap "rm -f '$dropin'" RETURN
  display_sddm_dropin "$dropin"
  theme=$(display_sddm_theme)
  [[ $theme == "$SDDM_THEME" ]] ||
    ui_info "SDDM theme" "${theme:-built-in default}: no Qt 6 greeter for $SDDM_THEME (SDDM < 0.21)"
  display_install "$dropin" "$SDDM_DROPIN" 0644 || rc=1
  display_sddm_aside || rc=1
  display_sddm_session || rc=1
  return "$rc"
}

# SDDM as the display manager (Debian: /etc/X11/default-display-manager plus
# the display-manager.service link). Takes effect at the next boot.
display_select_dm() {
  [[ -x /usr/bin/sddm ]] || return 0
  local current link
  current=$(cat /etc/X11/default-display-manager 2>/dev/null)
  link=$(readlink /etc/systemd/system/display-manager.service 2>/dev/null)
  if [[ $current == /usr/bin/sddm && $link == */sddm.service ]]; then
    ui_present "display manager" "sddm"
    return 0
  fi
  # shellcheck disable=SC2317 # called through ui_run
  _display_dm() {
    printf '/usr/bin/sddm\n' | as_root tee /etc/X11/default-display-manager >/dev/null &&
      as_root systemctl enable --force sddm.service
  }
  ui_run "display manager: sddm (was ${current:-none}; from next boot)" _display_dm
}

display_enable_acpid() {
  if ! systemctl cat acpid.service >/dev/null 2>&1; then
    ui_skipped "acpid.service" "acpid not installed (packages step); displayd polls the lid meanwhile"
    return 0
  fi
  if systemctl is-enabled -q acpid.service 2>/dev/null && systemctl is-active -q acpid.service 2>/dev/null; then
    ui_present "acpid.service" "enabled, running"
    return 0
  fi
  ui_run "enable acpid.service" as_root systemctl enable --now acpid.service
}

display_seed_config() {
  local dest=${XDG_CONFIG_HOME:-$HOME/.config}/displayd/config.toml
  if [[ -e $dest ]]; then
    ui_present "~/.config/displayd/config.toml" "present"
  elif ((DRY_RUN)); then
    ui_planned "~/.config/displayd/config.toml" "copy the displayd repo's share/config.example.toml"
  else
    mkdir -p "${dest%/*}" && cp "$DISPLAYD_REPO/share/config.example.toml" "$dest" &&
      ui_changed "~/.config/displayd/config.toml" "from the displayd repo's share/config.example.toml"
  fi
}

step_run() {
  if is_wsl || ((!GUI)); then
    ui_skipped "SDDM, displayd" "no graphical session"
    return 0
  fi
  local rc=0
  if ! display_fetch; then
    ui_skipped "SDDM, displayd" "no displayd checkout"
    return 1
  fi
  display_link || rc=1
  display_configure_sddm || rc=1
  display_select_dm || rc=1
  display_enable_acpid || rc=1
  display_seed_config || rc=1
  return "$rc"
}

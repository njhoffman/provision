#!/usr/bin/env bash
# The Neovim config (njhoffman/nvim) at ~/.config/nvim and its plugins. A clone
# there is fast-forwarded when that loses nothing (repo_sync_dir, lib/core.sh);
# anything else there (an old copy from before the config had its own repo) is
# moved into the deploy backup first. Then lazy.nvim restores the plugins to the
# versions in lazy-lock.json and removes the ones the config no longer lists,
# whenever the lock file differs from the last restore (its sha256 is kept in
# $NVIM_RESTORE_STAMP). Runs before `repos`, whose nvcat install needs them.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Neovim config and plugins (~/.config/nvim)'

NVIM_CONFIG_URL=${NVIM_CONFIG_URL:-git@github.com:njhoffman/nvim.git}
NVIM_CONFIG_DIR=${NVIM_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/nvim}
NVIM_RESTORE_STAMP=${NVIM_RESTORE_STAMP:-${XDG_STATE_HOME:-$HOME/.local/state}/deploy/nvim-lazy-lock}

# The config clone: adopt nothing that is not this repository.
_nvim_config() {
  local dir=$NVIM_CONFIG_DIR label=${NVIM_CONFIG_DIR/#$HOME/\~} origin
  if [[ -e $dir && ! -d $dir/.git ]] || { [[ -d $dir/.git ]] &&
    origin=$(git -C "$dir" remote get-url origin 2>/dev/null) &&
    [[ $(repo_url_key "$origin") != "$(repo_url_key "$NVIM_CONFIG_URL")" ]]; }; then
    if ((DRY_RUN)); then
      ui_planned "$label" "not a clone of $(repo_url_key "$NVIM_CONFIG_URL"): back up, then clone"
      return 0
    fi
    backup_path "$dir" || {
      ui_failed "$label" "could not move it into ${BACKUP_DIR/#$HOME/\~}"
      return 1
    }
    ui_changed "$label" "old copy moved to ${BACKUP_DIR/#$HOME/\~}"
  fi
  repo_sync_dir "$dir" "$label" "$NVIM_CONFIG_URL"
}

# Plugins at the lock file's versions, unlisted ones removed, when the lock changed.
_nvim_plugins() {
  local lock=$NVIM_CONFIG_DIR/lazy-lock.json sum
  if [[ ! -f $lock ]]; then
    ((DRY_RUN)) && ui_planned "nvim plugins" "Lazy! restore and clean after the clone" && return 0
    ui_skipped "nvim plugins" "no lazy-lock.json in ${NVIM_CONFIG_DIR/#$HOME/\~}"
    return 0
  fi
  if ! has nvim; then
    ui_failed "nvim plugins" "nvim not found (the tools step installs it)"
    return 1
  fi
  sum=$(sha256sum "$lock" | cut -d' ' -f1)
  if [[ -s $NVIM_RESTORE_STAMP && $(<"$NVIM_RESTORE_STAMP") == "$sum" ]]; then
    ui_present "nvim plugins" "lazy-lock.json restored"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "nvim plugins" "Lazy! restore, Lazy! clean"
    return 0
  fi
  # A plugin build or prompt that never ends must not hold deploy forever.
  ui_run "nvim plugins (Lazy! restore, clean)" timeout "${NVIM_RESTORE_TIMEOUT:-1800}" \
    nvim --headless "+Lazy! restore" "+Lazy! clean" +qa || return 1
  mkdir -p "${NVIM_RESTORE_STAMP%/*}" && printf '%s\n' "$sum" >"$NVIM_RESTORE_STAMP"
}

step_run() {
  _nvim_config || return 1
  _nvim_plugins
}

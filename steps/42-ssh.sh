#!/usr/bin/env bash
# ssh client defaults: the shell repo's share/ssh/config (connection sharing,
# keepalives) reaches ssh through an Include at the end of ~/.ssh/config,
# inside a `Host *` block:
#
#   # provision: ssh defaults from the shell configuration; keep this block last
#   Host *
#     Include ~/.shell/share/ssh/config
#
# Last, because ssh keeps the first value it finds for an option: host entries
# above the block override the defaults. The file stays the host's own (its
# entries are never touched); without one it is created with only the block.
# Before appending to an existing file a copy goes to the deploy backup. Also
# makes ~/.ssh and ~/.ssh/sockets (the ControlPath directory), mode 700.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='ssh client defaults'

SSH_DIR=${SSH_DIR:-$HOME/.ssh}

# The Include line, with $HOME written as ~ as ssh accepts it.
ssh_include_line() {
  local shared=$SHELL_ROOT/share/ssh/config
  [[ $shared == "$HOME"/* ]] && shared="~/${shared#"$HOME"/}"
  printf '  Include %s\n' "$shared"
}

# ssh_has_include FILE: FILE already includes the shared config (any spelling
# of its path: ~/, $HOME or the absolute one).
ssh_has_include() {
  local shared=$SHELL_ROOT/share/ssh/config kw path _
  [[ -r $1 ]] || return 1
  while read -r kw path _; do
    [[ ${kw,,} == include ]] || continue
    [[ $path == "~/"* ]] && path=$HOME/${path#"~/"}
    [[ $path == "$shared" ]] && return 0
  done <"$1"
  return 1
}

ssh_block() {
  printf '# provision: ssh defaults from the shell configuration; keep this block last\n'
  printf 'Host *\n'
  ssh_include_line
}

ssh_dirs() {
  local d
  for d in "$SSH_DIR" "$SSH_DIR/sockets"; do
    if [[ -d $d && $(stat -c %a "$d") == 700 ]]; then
      continue
    fi
    if ((DRY_RUN)); then
      ui_planned "${d/#"$HOME"/~}" "create, mode 700"
      continue
    fi
    if mkdir -p "$d" && chmod 700 "$d"; then
      ui_changed "${d/#"$HOME"/~}" "mode 700"
    else
      ui_failed "${d/#"$HOME"/~}" "could not create"
      return 1
    fi
  done
}

step_run() {
  local conf=$SSH_DIR/config label="~/.ssh/config"
  if [[ ! -r $SHELL_ROOT/share/ssh/config ]]; then
    ui_skipped "$label" "no share/ssh/config in $SHELL_ROOT"
    return 0
  fi
  ssh_dirs || return 1

  if ssh_has_include "$conf"; then
    ui_present "$label" "includes share/ssh/config"
    return 0
  fi
  if ((DRY_RUN)); then
    if [[ -e $conf ]]; then
      ui_planned "$label" "append the share/ssh/config Include (a copy to the backup first)"
    else
      ui_planned "$label" "create with the share/ssh/config Include"
    fi
    return 0
  fi

  if [[ -e $conf ]]; then
    if ! { mkdir -p "$BACKUP_DIR/.ssh" && cp -p "$conf" "$BACKUP_DIR/.ssh/config"; }; then
      ui_failed "$label" "could not back it up; left as it is"
      return 1
    fi
    local sep=$'\n'
    # a file without a final newline gets one first
    [[ -s $conf && -n $(tail -c1 "$conf") ]] && sep=$'\n\n'
    { printf '%s' "$sep"; ssh_block; } >>"$conf"
    ui_changed "$label" "share/ssh/config Include appended (was backed up)"
  else
    (umask 077 && ssh_block >"$conf")
    ui_changed "$label" "created with the share/ssh/config Include"
  fi
  chmod 600 "$conf"
}

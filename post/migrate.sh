#!/usr/bin/env bash
# Copy the paths in $SHELL_ROOT/provision/migrate.list (host-private, so kept
# with the shell configuration, not here) from an old host (or a local copy
# of its $HOME) into this $HOME. Safe to re-run while both hosts are in use:
# `once` paths are only copied while missing here, `sync` paths only add or
# update files, and the source is never changed.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Migrate files from another host (migrate.list)'

step_run() {
  local list=${MIGRATE_LIST:-$SHELL_ROOT/provision/migrate.list} src=${MIGRATE_FROM:-}
  if [[ -z $src ]]; then
    # --post runs every post-step; only an explicit --with migrate needs --from.
    if [[ ,${WITH:-}, == *,migrate,* ]]; then
      ui_failed "migrate" "no source: pass --from [user@]host or --from /path/to/old-home"
      return 1
    fi
    ui_skipped "migrate" "no --from given"
    return 0
  fi
  if [[ ! -r $list ]]; then
    ui_failed "migrate" "no list of paths: $list (host-private, kept with the shell configuration)"
    return 1
  fi
  if ! has rsync; then
    ui_failed "rsync" "not installed here"
    return 1
  fi

  # A source with a slash that exists here is a directory; anything else is
  # an ssh destination.
  local remote=1 prefix
  if [[ $src == */* && -d $src ]]; then
    remote=0
    prefix=${src%/}/
  elif [[ $src == /* || $src == .* ]]; then
    ui_failed "$src" "no such directory"
    return 1
  else
    prefix=$src:
    if ! ssh -o BatchMode=yes -o ConnectTimeout=10 "$src" 'command -v rsync >/dev/null' >>"$DEPLOY_LOG" 2>&1; then
      ui_failed "ssh $src" "non-interactive ssh failed, or rsync is missing there"
      ui_log_tail 4
      return 1
    fi
    ui_present "ssh $src" "reachable, rsync present"
  fi

  local -a paths=() modes=() flags=()
  local path mode flag
  while IFS=$'\t' read -r path mode flag _; do
    [[ -z $path || $path == \#* ]] && continue
    if [[ $path == /* || $path == \~* || /$path/ == */../* ]]; then
      ui_failed "$path" "migrate.list paths must be relative to \$HOME"
      continue
    fi
    if [[ $mode != once && $mode != sync ]]; then
      ui_failed "$path" "mode must be once or sync, not '${mode}'"
      continue
    fi
    paths+=("${path%/}") modes+=("$mode") flags+=("${flag:--}")
  done <"$list"
  if ((!${#paths[@]})); then
    ui_skipped "migrate" "migrate.list is empty"
    return 0
  fi

  # Which listed paths exist on the source, and are they directories?
  # One round trip for a remote source. Output: "d path" or "f path".
  local -A kind=()
  local k p
  while read -r k p; do
    [[ -n $p ]] && kind[$p]=$k
  done < <(_migrate_probe "$remote" "$src" "${paths[@]}")

  local i rc=0 dest
  for i in "${!paths[@]}"; do
    path=${paths[i]} mode=${modes[i]} flag=${flags[i]}
    dest=$HOME/$path
    if [[ ,$flag, == *,native,* ]] && is_wsl; then
      ui_skipped "$path" "native-only path, this is WSL"
      continue
    fi
    if [[ -z ${kind[$path]:-} ]]; then
      ui_skipped "$path" "not on the source"
      continue
    fi
    if [[ $mode == once && ( -e $dest || -L $dest ) ]]; then
      ui_present "$path" "already here (once: never overwritten)"
      continue
    fi
    if ((DRY_RUN)); then
      ui_planned "$path" "$mode copy from $src"
      continue
    fi
    mkdir -p "$(dirname "$dest")"
    local -a args=(-a --protect-args)
    [[ $mode == sync ]] && args+=(--update)
    if [[ ${kind[$path]} == d ]]; then
      ui_run "$path ($mode)" rsync "${args[@]}" "$prefix$path/" "$dest/" || { rc=1; continue; }
    else
      ui_run "$path ($mode)" rsync "${args[@]}" "$prefix$path" "$dest" || { rc=1; continue; }
    fi
    [[ ,$flag, == *,private,* ]] && chmod -R go-rwx "$dest"
    # A running agent keeps serving the keyring it started with.
    [[ $path == .gnupg ]] && has gpgconf && gpgconf --kill gpg-agent >>"$DEPLOY_LOG" 2>&1
  done
  _migrate_claude_prefs "$remote" "$src" || rc=1
  _migrate_claude_settings "$remote" "$src" || rc=1
  return "$rc"
}

# Claude Code's preferences and user MCP servers from the source's ~/.claude.json,
# merged into this host's: each key in MIGRATE_CLAUDE_KEYS this host lacks, and
# each MCP server whose name it lacks. Nothing set here is overwritten, and the
# rest of the file (account, caches, per-directory projects) is never copied.
# The login (~/.claude/.credentials.json) is not either: log in on each host,
# since two hosts sharing one refresh token can sign each other out.
MIGRATE_CLAUDE_KEYS=${MIGRATE_CLAUDE_KEYS:-theme editorMode preferredNotifChannel autoUpdates hasCompletedOnboarding lastOnboardingVersion showSpinnerTree shiftEnterKeyBindingInstalled}

_migrate_claude_prefs() {
  local remote=$1 src=$2 tmp dest=$HOME/.claude.json out
  tmp=$(umask 077 && mktemp) || return 1
  if ((remote)); then
    ssh -o BatchMode=yes "$src" 'cat ~/.claude.json 2>/dev/null' >"$tmp" 2>>"$DEPLOY_LOG"
  else
    cat "${src%/}/.claude.json" >"$tmp" 2>/dev/null
  fi
  if [[ ! -s $tmp ]]; then
    rm -f "$tmp"
    ui_skipped ".claude.json" "not on the source"
    return 0
  fi
  if ! out=$(python3 - "$tmp" "$dest" "$DRY_RUN" "$MIGRATE_CLAUDE_KEYS" 2>>"$DEPLOY_LOG" <<'PY'
import json, os, sys
src_path, dest_path, dry, keys = sys.argv[1], sys.argv[2], sys.argv[3] == "1", sys.argv[4].split()
src = json.load(open(src_path))
dest = json.load(open(dest_path)) if os.path.exists(dest_path) else {}
added = [k for k in keys if k in src and k not in dest]
for k in added:
    dest[k] = src[k]
servers = dest.setdefault("mcpServers", {}) if src.get("mcpServers") else dest.get("mcpServers", {})
new = sorted(n for n in src.get("mcpServers", {}) if n not in servers)
for n in new:
    servers[n] = src["mcpServers"][n]
if (added or new) and not dry:
    tmp = dest_path + ".migrate"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(dest, f, indent=2)
    os.replace(tmp, dest_path)
print(f"{len(added)} setting(s), {len(new)} MCP server(s)" + (f": {', '.join(new)}" if new else ""))
PY
  ); then
    rm -f "$tmp"
    ui_failed ".claude.json" "could not merge (see $DEPLOY_LOG)"
    return 1
  fi
  rm -f "$tmp"
  case $out in
    "0 setting(s), 0 MCP server(s)") ui_present ".claude.json" "preferences and MCP servers already here" ;;
    *) if ((DRY_RUN)); then ui_planned ".claude.json" "would add $out"; else ui_changed ".claude.json" "added $out"; fi ;;
  esac
}

# Claude Code's settings from the source's ~/.claude/settings.json (editor mode,
# permissions, plugins, effort, TUI, ...), merged into this host's: each top-level
# key it lacks. Nothing set here is overwritten. MIGRATE_CLAUDE_SETTINGS_SKIP keys
# are never copied: hooks (the claude step writes them from this checkout) and
# autoMode (Claude Code describes the repo a session started in there).
MIGRATE_CLAUDE_SETTINGS_SKIP=${MIGRATE_CLAUDE_SETTINGS_SKIP:-hooks autoMode}

_migrate_claude_settings() {
  local remote=$1 src=$2 tmp dest=$HOME/.claude/settings.json out
  tmp=$(umask 077 && mktemp) || return 1
  if ((remote)); then
    ssh -o BatchMode=yes "$src" 'cat ~/.claude/settings.json 2>/dev/null' >"$tmp" 2>>"$DEPLOY_LOG"
  else
    cat "${src%/}/.claude/settings.json" >"$tmp" 2>/dev/null
  fi
  if [[ ! -s $tmp ]]; then
    rm -f "$tmp"
    ui_skipped ".claude/settings.json" "not on the source"
    return 0
  fi
  if ! out=$(python3 - "$tmp" "$dest" "$DRY_RUN" "$MIGRATE_CLAUDE_SETTINGS_SKIP" 2>>"$DEPLOY_LOG" <<'PY'
import json, os, sys
src_path, dest_path, dry, skip = sys.argv[1], sys.argv[2], sys.argv[3] == "1", set(sys.argv[4].split())
src = json.load(open(src_path))
dest = json.load(open(dest_path)) if os.path.exists(dest_path) else {}
added = [k for k in src if k not in skip and k not in dest]
for k in added:
    dest[k] = src[k]
if added and not dry:
    os.makedirs(os.path.dirname(dest_path), exist_ok=True)
    tmp = dest_path + ".migrate"
    with open(tmp, "w") as f:
        json.dump(dest, f, indent=2)
        f.write("\n")
    os.replace(tmp, dest_path)
print(", ".join(added))
PY
  ); then
    rm -f "$tmp"
    ui_failed ".claude/settings.json" "could not merge (see $DEPLOY_LOG)"
    return 1
  fi
  rm -f "$tmp"
  if [[ -z $out ]]; then
    ui_present ".claude/settings.json" "settings already here"
  elif ((DRY_RUN)); then
    ui_planned ".claude/settings.json" "would add $out"
  else
    ui_changed ".claude/settings.json" "added $out"
  fi
}

# _migrate_probe <remote 0|1> <src> <path>... -> "d path" / "f path" per
# path that exists on the source (relative to its home or directory).
_migrate_probe() {
  local remote=$1 src=$2
  shift 2
  # shellcheck disable=SC2016 # expanded by the probing sh, not here
  local script='for p in "$@"; do if [ -d "$p" ]; then echo "d $p"; elif [ -e "$p" ]; then echo "f $p"; fi; done'
  if ((remote)); then
    # ssh joins its arguments into one remote command line, so quote each.
    # shellcheck disable=SC2029
    ssh -o BatchMode=yes "$src" "cd && sh -c $(printf '%q' "$script") sh $(printf '%q ' "$@")" 2>>"$DEPLOY_LOG"
  else
    (cd "$src" && sh -c "$script" sh "$@")
  fi
}

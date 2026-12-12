#!/usr/bin/env bash
# Claude Code integration from claude/: link claude/CLAUDE.global.md to
# ~/.claude/CLAUDE.md (user instructions), claude/commands/*.md into
# ~/.claude/commands/ and claude/keybindings.json to ~/.claude/keybindings.json,
# merge claude/settings.base.json (every other setting) and
# claude/settings.hooks.json into ~/.claude/settings.json, add the plugin
# marketplaces and install the plugins those settings enable, and link and
# enable claude-shells.timer (stale and orphaned Claude shells, every 10
# minutes). The base merge sets each key the base file holds (objects key by
# key); the permission lists keep the rules added here, after the base's.
# `just claude-save` writes this host's settings back to the base file. The merge drops earlier entries for these hooks
# (by their claude/hooks/ path, or the old scripts/ or ~/.config/claude/hooks/
# one) and appends the fragment's, so
# it is idempotent and leaves every other hook and setting alone. Skipped
# when Claude Code has never run here (no ~/.claude).

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Claude Code integration'

CLAUDE_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude}

# claude_merge_hooks SETTINGS FRAGMENT: print SETTINGS with FRAGMENT's hooks
# merged in (SETTINGS may be missing or empty). Our entries are dropped from
# every event first, so a hook moved to another event or removed from the
# fragment leaves nothing behind; events left empty are removed.
claude_merge_hooks() {
  local settings=$1 fragment=$2 current='{}'
  [[ -s $settings ]] && current=$(<"$settings")
  jq --slurpfile f "$fragment" '
    def ours: any(.hooks[]?; (.command // "") | test("/\\.shell/(claude/hooks|scripts)/claude-|/\\.config/claude/hooks/"));
    .hooks = ((.hooks // {}) | map_values(map(select(ours | not))) | with_entries(select(.value | length > 0)))
    | reduce ($f[0].hooks | to_entries[]) as $e (.; .hooks[$e.key] = ((.hooks[$e.key] // []) + $e.value))
  ' <<<"$current"
}

# claude_merge_base SETTINGS BASE: print SETTINGS with BASE merged in. Objects
# merge key by key and BASE's values win, except the permissions lists: rules
# this host added (an "always allow" answer) stay, after BASE's.
claude_merge_base() {
  local settings=$1 base=$2 current='{}'
  [[ -s $settings ]] && current=$(<"$settings")
  jq --slurpfile b "$base" '
    def merge($a; $b):
      if ($a | type) == "object" and ($b | type) == "object"
      then reduce ($b | keys_unsorted[]) as $k ($a; .[$k] = merge($a[$k]; $b[$k]))
      else $b end;
    . as $cur
    | merge($cur; $b[0] | del(.hooks))
    | reduce ((.permissions // {}) | to_entries[] | select(.value | type == "array") | .key) as $k (.;
        .permissions[$k] = (($b[0].permissions[$k] // []) as $base
          | $base + (($cur.permissions[$k] // []) - $base)))
  ' <<<"$current"
}

# claude_save_base SETTINGS BASE: write SETTINGS without its hooks to BASE
# (the other direction, after a /config or /plugin change on this host).
claude_save_base() {
  local settings=$1 base=$2
  jq 'del(.hooks)' "$settings" >"$base.tmp" && mv "$base.tmp" "$base"
}

# The user-level instructions. Not named CLAUDE.md in the repo, where Claude
# Code would also load it as project instructions for claude/.
claude_link_instructions() {
  local src=$SHELL_ROOT/claude/CLAUDE.global.md dest=$CLAUDE_DIR/CLAUDE.md
  if [[ -L $dest && $(readlink "$dest") == "$src" ]]; then
    ui_present "~/.claude/CLAUDE.md" "linked"
  elif ((DRY_RUN)); then
    ui_planned "~/.claude/CLAUDE.md" "link to claude/CLAUDE.global.md"
  else
    [[ -e $dest || -L $dest ]] && backup_path "$dest"
    ln -s "$src" "$dest"
    ui_changed "~/.claude/CLAUDE.md" "linked to claude/CLAUDE.global.md"
  fi
}

claude_link_commands() {
  local src dest
  mkdir -p "$CLAUDE_DIR/commands"
  for src in "$SHELL_ROOT"/claude/commands/*.md; do
    dest=$CLAUDE_DIR/commands/${src##*/}
    if [[ -L $dest && $(readlink "$dest") == "$src" ]]; then
      ui_present "~/.claude/commands/${src##*/}" "linked"
    elif ((DRY_RUN)); then
      ui_planned "~/.claude/commands/${src##*/}" "link to claude/commands/"
    else
      [[ -e $dest || -L $dest ]] && backup_path "$dest"
      ln -s "$src" "$dest"
      ui_changed "~/.claude/commands/${src##*/}" "linked to claude/commands/"
    fi
  done
}

# The settings: claude/settings.base.json (when the shell config has one),
# then the hooks.
claude_install_hooks() {
  local settings=$CLAUDE_DIR/settings.json base=$SHELL_ROOT/claude/settings.base.json
  local merged what=hooks staged
  staged=$(mktemp) || return 1
  if [[ -s $base ]]; then
    what="settings and hooks"
    claude_merge_base "$settings" "$base" >"$staged" || {
      rm -f "$staged"
      ui_failed "~/.claude/settings.json" "could not merge claude/settings.base.json (invalid JSON?)"
      return 1
    }
  else
    [[ -s $settings ]] && cp "$settings" "$staged"
  fi
  merged=$(claude_merge_hooks "$staged" "$SHELL_ROOT/claude/settings.hooks.json") || {
    rm -f "$staged"
    ui_failed "~/.claude/settings.json" "could not merge hooks (invalid JSON?)"
    return 1
  }
  rm -f "$staged"
  if [[ -s $settings ]] && [[ $(jq -S . "$settings") == "$(jq -S . <<<"$merged")" ]]; then
    ui_present "~/.claude/settings.json" "$what up to date"
  elif ((DRY_RUN)); then
    ui_planned "~/.claude/settings.json" "merge $what"
  else
    [[ -e $settings ]] && cp -p "$settings" "$settings.deploy-backup"
    printf '%s\n' "$merged" >"$settings"
    ui_changed "~/.claude/settings.json" "$what merged (previous copy: settings.json.deploy-backup)"
  fi
}

# claude/keybindings.json, when the shell config has one.
claude_link_keybindings() {
  local src=$SHELL_ROOT/claude/keybindings.json dest=$CLAUDE_DIR/keybindings.json
  [[ -e $src ]] || return 0
  if [[ -L $dest && $(readlink "$dest") == "$src" ]]; then
    ui_present "~/.claude/keybindings.json" "linked"
  elif ((DRY_RUN)); then
    ui_planned "~/.claude/keybindings.json" "link to claude/keybindings.json"
  else
    [[ -e $dest || -L $dest ]] && backup_path "$dest"
    ln -s "$src" "$dest"
    ui_changed "~/.claude/keybindings.json" "linked to claude/keybindings.json"
  fi
}

# The plugins the settings enable from the marketplaces they declare
# (extraKnownMarketplaces): each marketplace added, each plugin installed, when
# missing. Plugins of other marketplaces (claude-plugins-official, builtin)
# are Claude Code's own to fetch.
claude_install_plugins() {
  local settings=$CLAUDE_DIR/settings.json dir=$CLAUDE_DIR/plugins rc=0
  local known=$dir/known_marketplaces.json installed=$dir/installed_plugins.json
  [[ -s $settings ]] || return 0
  if ! command -v claude >/dev/null; then
    ui_skipped "Claude Code plugins" "claude is not on PATH"
    return 0
  fi
  local name source id
  while IFS=$'\t' read -r name source; do
    if [[ -s $known ]] && jq -e --arg n "$name" 'has($n)' "$known" >/dev/null; then
      ui_present "marketplace $name" "added"
    elif [[ $source == /* && ! -d $source ]]; then
      ui_skipped "marketplace $name" "${source/#$HOME/\~} is not here"
    else
      ui_run "add marketplace $name" claude plugin marketplace add "$source" || rc=1
    fi
  done < <(jq -r '.extraKnownMarketplaces // {} | to_entries[]
      | [.key, (.value.source | .repo // .path // .url // empty)] | @tsv' "$settings")
  while read -r id; do
    if [[ -s $installed ]] && jq -e --arg i "$id" '.plugins | has($i)' "$installed" >/dev/null; then
      ui_present "plugin $id" "installed"
    elif ! ((DRY_RUN)) && ! { [[ -s $known ]] && jq -e --arg n "${id##*@}" 'has($n)' "$known" >/dev/null; }; then
      ui_skipped "plugin $id" "marketplace ${id##*@} not added"
    else
      ui_run "install plugin $id" claude plugin install "$id" || rc=1
    fi
  done < <(jq -r '(.extraKnownMarketplaces // {} | keys) as $m
      | .enabledPlugins // {} | to_entries[] | select(.value == true) | .key
      | select((split("@") | last) as $k | $m | index($k))' "$settings")
  return "$rc"
}

# systemd/claude-shells.{service,timer} into ~/.config/systemd/user/, the timer
# enabled; skipped without a user manager.
claude_install_timer() {
  local timer=claude-shells.timer
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    ui_skipped "$timer" "no systemd user manager"
    return 0
  fi
  local rc=0 unit src dest dir=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user
  for unit in claude-shells.service "$timer"; do
    src=$DEPLOY_ROOT/systemd/$unit
    dest=$dir/$unit
    if [[ -L $dest && $(readlink "$dest") == "$src" ]]; then
      ui_present "~/.config/systemd/user/$unit" "linked"
    elif ((DRY_RUN)); then
      ui_planned "~/.config/systemd/user/$unit" "link to systemd/"
    else
      mkdir -p "$dir"
      [[ -e $dest || -L $dest ]] && backup_path "$dest"
      ln -s "$src" "$dest" && systemctl --user daemon-reload &&
        ui_changed "~/.config/systemd/user/$unit" "linked to systemd/" || rc=1
    fi
  done
  if systemctl --user is-enabled -q "$timer" 2>/dev/null; then
    ui_present "$timer" "enabled"
  elif ((DRY_RUN)); then
    ui_planned "$timer" "enable"
  else
    ui_run "enable $timer" systemctl --user enable --now "$timer" || rc=1
  fi
  return "$rc"
}

step_run() {
  if [[ ! -d $CLAUDE_DIR ]]; then
    ui_skipped "Claude Code" "no ~/.claude yet: run claude once, then deploy --only claude"
    return 0
  fi
  claude_link_instructions
  claude_link_commands
  claude_link_keybindings
  claude_install_hooks
  claude_install_plugins
  claude_install_timer
}

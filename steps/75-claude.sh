#!/usr/bin/env bash
# Claude Code integration from claude/: link claude/CLAUDE.global.md to
# ~/.claude/CLAUDE.md (user instructions), claude/commands/*.md into
# ~/.claude/commands/, merge claude/settings.hooks.json into
# ~/.claude/settings.json, and link and enable claude-shells.timer (stale and
# orphaned Claude shells, every 10 minutes). The merge drops earlier entries for these hooks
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

claude_install_hooks() {
  local settings=$CLAUDE_DIR/settings.json merged
  merged=$(claude_merge_hooks "$settings" "$SHELL_ROOT/claude/settings.hooks.json") || {
    ui_failed "~/.claude/settings.json" "could not merge hooks (invalid JSON?)"
    return 1
  }
  if [[ -s $settings ]] && [[ $(jq -S . "$settings") == "$(jq -S . <<<"$merged")" ]]; then
    ui_present "~/.claude/settings.json" "hooks up to date"
  elif ((DRY_RUN)); then
    ui_planned "~/.claude/settings.json" "merge claude/settings.hooks.json"
  else
    [[ -e $settings ]] && cp -p "$settings" "$settings.deploy-backup"
    printf '%s\n' "$merged" >"$settings"
    ui_changed "~/.claude/settings.json" "hooks merged (previous copy: settings.json.deploy-backup)"
  fi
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
  claude_install_hooks
  claude_install_timer
}

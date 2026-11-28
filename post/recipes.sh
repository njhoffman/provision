#!/usr/bin/env bash
# Install or update the recipes listed in post/recipes.list with
# `recipe install -y -f NAME`, so programs built from source (tmux, nvim) keep
# up with what their configs need. The recipes decide whether to build: one
# already at its ref only fetches. A recipe whose command resolves to the same
# file with the same mtime afterwards is reported present, otherwise changed.
# A line's optional second word `gui` limits it to graphical hosts (GUI=1, the
# detection deploy uses everywhere; DEPLOY_GUI=0/1 overrides it). Recipes run
# `sudo apt-get` for build dependencies, hence STEP_SUDO.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_SUDO=1
STEP_TITLE='Recipes (recipes.list)'

RECIPES_LIST=${RECIPES_LIST:-$DEPLOY_ROOT/post/recipes.list}
RECIPE_CMD=${RECIPE_CMD:-$DEPLOY_ROOT/bin/recipe}

# The installed command's resolved path and mtime ("none" without one).
_recipe_stamp() {
  local p
  # shellcheck disable=SC2015 # the block runs when any of the three fails, as meant
  p=$(command -v "$1" 2>/dev/null) && p=$(readlink -f "$p") && [[ -e $p ]] || {
    echo none
    return 0
  }
  printf '%s %s\n' "$p" "$(stat -c %Y "$p")"
}

step_run() {
  local name when before after rc=0 n=0
  while read -r name when _; do
    [[ -z $name || $name == \#* ]] && continue
    n=$((n + 1))
    case $when in
      '' | \#*) ;;
      gui)
        if ((!${GUI:-0})); then
          ui_skipped "recipe $name" "graphical hosts only"
          continue
        fi
        ;;
      *)
        ui_failed "recipe $name" "unknown condition '$when' in recipes.list (expected gui)"
        rc=1
        continue
        ;;
    esac
    if ((DRY_RUN)); then
      ui_planned "recipe $name" "recipe install -y -f $name (builds only when behind)"
      continue
    fi
    before=$(_recipe_stamp "$name")
    if ! ui_wait "recipe $name" "$RECIPE_CMD" install -y -f "$name"; then
      ui_failed "recipe $name" "exit after $UI_TOOK; see $DEPLOY_LOG"
      ui_log_tail 8
      rc=1
      continue
    fi
    hash -r
    after=$(_recipe_stamp "$name")
    if [[ $after == none ]]; then
      ui_failed "recipe $name" "finished, but no $name command on PATH"
      rc=1
    elif [[ $after == "$before" ]]; then
      ui_present "recipe $name" "up to date (${after%% *})"
    else
      ui_changed "recipe $name" "${after%% *} ($UI_TOOK)"
    fi
  done <"$RECIPES_LIST"
  ((n)) || ui_skipped "recipes" "recipes.list is empty"
  return "$rc"
}

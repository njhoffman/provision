#!/usr/bin/env bash
# Desktop settings from manifest/gsettings.tsv (schema, key, value, why),
# set through gsettings, so they reach dconf and running programs such as
# IBus's panel. A row whose schema is not installed is skipped; a value already
# set is left alone. Graphical hosts with a session bus only: without one
# gsettings falls back to its memory backend and nothing would be saved.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
STEP_TITLE='Desktop settings (gsettings)'
STEP_TIERS='full'

GSETTINGS_MANIFEST=${GSETTINGS_MANIFEST:-$DEPLOY_ROOT/manifest/gsettings.tsv}

step_run() {
  if is_wsl || ((!GUI)); then
    ui_skipped "gsettings" "no graphical session"
    return 0
  fi
  if ! command -v gsettings >/dev/null 2>&1; then
    ui_skipped "gsettings" "gsettings not installed"
    return 0
  fi
  if [[ -z ${DBUS_SESSION_BUS_ADDRESS:-} && ! -S ${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus ]]; then
    ui_skipped "gsettings" "no session bus"
    return 0
  fi

  local rc=0 schema key value _ current
  while IFS=$'\t' read -r schema key value _; do
    [[ -z $schema || $schema == \#* ]] && continue
    if ! gsettings list-keys "$schema" >/dev/null 2>&1; then
      ui_skipped "$schema $key" "schema not installed"
      continue
    fi
    current=$(gsettings get "$schema" "$key" 2>/dev/null)
    if [[ $current == "$value" ]]; then
      ui_present "$schema $key" "$value"
    elif ((DRY_RUN)); then
      ui_planned "$schema $key" "$current -> $value"
    else
      ui_run "set $schema $key $value" gsettings set "$schema" "$key" "$value" || rc=1
    fi
  done <"$GSETTINGS_MANIFEST"
  return "$rc"
}

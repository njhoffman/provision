#!/usr/bin/env bash
# Terminal UI for deploy: banner, phase headers, per-task status lines, a
# spinner for long-running commands, and the end-of-run summary.
#
# Command output never goes to the terminal (unless --verbose); it is appended
# to $DEPLOY_LOG so the screen stays a readable list of status lines.

if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
  UI_TTY=1
  C_RESET=$'\e[0m' C_BOLD=$'\e[1m' C_DIM=$'\e[2m'
  C_RED=$'\e[31m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m'
  C_BLUE=$'\e[34m' C_MAGENTA=$'\e[35m' C_CYAN=$'\e[36m'
else
  UI_TTY=0
  C_RESET='' C_BOLD='' C_DIM='' C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_MAGENTA='' C_CYAN=''
fi

UI_COLS=$(tput cols 2>/dev/null || echo 80)
((UI_COLS > 100)) && UI_COLS=100
UI_LABEL_W=34
UI_SPIN_FRAMES=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)

# Summary buckets. Each entry is "phase|label|detail".
SUM_CHANGED=() SUM_PRESENT=() SUM_SKIPPED=() SUM_FAILED=() SUM_PLANNED=()
SUM_NOTES=()
UI_PHASE=''

_ui_now() {
  if [[ -n ${EPOCHREALTIME:-} ]]; then
    printf '%s' "${EPOCHREALTIME/,/.}"
  else
    date +%s
  fi
}

# Human duration from two _ui_now stamps: 0.4s, 12s, 3m05s
_ui_elapsed() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    d = b - a
    if (d < 10) printf "%.1fs", d
    else if (d < 60) printf "%ds", d
    else printf "%dm%02ds", d / 60, d % 60
  }'
}

_ui_rule() {
  local title=$1 color=${2:-$C_BLUE} n
  n=$((UI_COLS - ${#title} - 5))
  ((n < 3)) && n=3
  printf '\n%s━━ %s%s%s ' "$color" "$C_BOLD" "$title" "$C_RESET$color"
  printf '━%.0s' $(seq 1 "$n")
  printf '%s\n' "$C_RESET"
}

ui_banner() {
  local title=$1 subtitle=${2:-}
  printf '\n%s%s%s\n' "$C_BOLD$C_MAGENTA" "$title" "$C_RESET"
  [[ -n $subtitle ]] && printf '%s%s%s\n' "$C_DIM" "$subtitle" "$C_RESET"
  return 0
}

# ui_phase <index> <total> <title>
ui_phase() {
  UI_PHASE=$3
  _ui_rule "[$1/$2] $3"
  printf '\n=== [%s/%s] %s ===\n' "$1" "$2" "$3" >>"$DEPLOY_LOG"
}

ui_section() { _ui_rule "$1" "${2:-$C_BLUE}"; }

# ui_mark <kind> <label> [detail]   kind: changed|present|skipped|failed|planned|info|warn
ui_mark() {
  local kind=$1 label=$2 detail=${3:-} sym color
  case $kind in
    changed) sym='✓' color=$C_GREEN ;;
    present) sym='✓' color=$C_DIM ;;
    skipped) sym='○' color=$C_YELLOW ;;
    failed) sym='✗' color=$C_RED ;;
    planned) sym='→' color=$C_CYAN ;;
    warn) sym='!' color=$C_YELLOW ;;
    *) sym='·' color=$C_BLUE ;;
  esac
  printf '  %s%s%s %-*s %s%s%s\n' "$color" "$sym" "$C_RESET" "$UI_LABEL_W" "$label" "$C_DIM" "$detail" "$C_RESET"
  printf '[%s] %s %s\n' "$kind" "$label" "$detail" >>"$DEPLOY_LOG"
}

# Record an outcome in the summary and print its status line.
ui_changed() { SUM_CHANGED+=("$UI_PHASE|$1|${2:-}"); ui_mark changed "$1" "${2:-}"; }
ui_present() { SUM_PRESENT+=("$UI_PHASE|$1|${2:-}"); ui_mark present "$1" "${2:-already in place}"; }
ui_skipped() { SUM_SKIPPED+=("$UI_PHASE|$1|${2:-}"); ui_mark skipped "$1" "${2:-}"; }
ui_failed() { SUM_FAILED+=("$UI_PHASE|$1|${2:-}"); ui_mark failed "$1" "${2:-}"; }
ui_planned() { SUM_PLANNED+=("$UI_PHASE|$1|${2:-}"); ui_mark planned "$1" "${2:-}"; }
ui_info() { ui_mark info "$1" "${2:-}"; }
ui_warn() { ui_mark warn "$1" "${2:-}"; }
ui_note() { SUM_NOTES+=("$1"); }

# ui_wait <label> <cmd...>
# Run a command with its output appended to the log and a spinner on screen.
# Records nothing; sets UI_TOOK to the elapsed time. Returns the exit status.
ui_wait() {
  local label=$1 rc start pid i=0
  shift
  printf '\n--- %s\n$ %s\n' "$label" "$*" >>"$DEPLOY_LOG"
  start=$(_ui_now)
  if ((VERBOSE)); then
    printf '  %s%s%s %s\n' "$C_CYAN" '▸' "$C_RESET" "$label"
    "$@" </dev/null 2>&1 | tee -a "$DEPLOY_LOG" | sed "s/^/    $C_DIM/; s/\$/$C_RESET/"
    rc=${PIPESTATUS[0]}
  elif ((UI_TTY)); then
    "$@" </dev/null >>"$DEPLOY_LOG" 2>&1 &
    pid=$!
    printf '\e[?25l'
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r  %s%s%s %s %s%s%s' "$C_CYAN" "${UI_SPIN_FRAMES[i++ % ${#UI_SPIN_FRAMES[@]}]}" "$C_RESET" \
        "$label" "$C_DIM" "$(_ui_elapsed "$start" "$(_ui_now)")" "$C_RESET"
      sleep 0.1
    done
    wait "$pid"
    rc=$?
    printf '\r\e[K\e[?25h'
  else
    "$@" </dev/null >>"$DEPLOY_LOG" 2>&1
    rc=$?
  fi
  UI_TOOK=$(_ui_elapsed "$start" "$(_ui_now)")
  return "$rc"
}

# ui_run <label> <cmd...>
# Run a mutating command via ui_wait and record it as changed or failed. In
# dry-run mode the command is not executed and the task is recorded as planned.
ui_run() {
  local label=$1 rc
  if ((DRY_RUN)); then
    shift
    ui_planned "$label" "would run: $*"
    return 0
  fi
  ui_wait "$@"
  rc=$?
  if ((rc == 0)); then
    ui_changed "$label" "$UI_TOOK"
  else
    ui_failed "$label" "exit $rc after $UI_TOOK"
    ui_log_tail 8
  fi
  return "$rc"
}

# Show the last N log lines, indented and dimmed, under a failed task.
ui_log_tail() {
  tail -n "${1:-8}" "$DEPLOY_LOG" | sed "s/^/      $C_DIM│ /; s/\$/$C_RESET/"
}

_ui_sum_list() {
  local title=$1 color=$2 sym=$3
  shift 3
  (($# == 0)) && return 0
  printf '\n  %s%s%s\n' "$C_BOLD" "$title" "$C_RESET"
  local e phase label detail
  for e in "$@"; do
    IFS='|' read -r phase label detail <<<"$e"
    printf '    %s%s%s %-*s %s%s%s\n' "$color" "$sym" "$C_RESET" "$UI_LABEL_W" "$label" "$C_DIM" "${phase:+$phase}${detail:+ · $detail}" "$C_RESET"
  done
}

# ui_summary <start-stamp>
ui_summary() {
  local start=$1 status_color=$C_GREEN status_word='complete'
  ((${#SUM_FAILED[@]})) && status_color=$C_RED status_word='finished with failures'
  ((DRY_RUN)) && status_word='dry run complete'
  _ui_rule "Summary" "$status_color"
  printf '\n  %s%s%s in %s\n' "$C_BOLD$status_color" "Deploy $status_word" "$C_RESET" "$(_ui_elapsed "$start" "$(_ui_now)")"
  printf '  %schanged %s%d%s   %spresent %s%d%s   %sskipped %s%d%s   %sfailed %s%d%s' \
    "$C_DIM" "$C_RESET$C_GREEN" "${#SUM_CHANGED[@]}" "$C_RESET" \
    "$C_DIM" "$C_RESET" "${#SUM_PRESENT[@]}" "$C_RESET" \
    "$C_DIM" "$C_RESET$C_YELLOW" "${#SUM_SKIPPED[@]}" "$C_RESET" \
    "$C_DIM" "$C_RESET$C_RED" "${#SUM_FAILED[@]}" "$C_RESET"
  ((DRY_RUN)) && printf '   %splanned %s%d%s' "$C_DIM" "$C_RESET$C_CYAN" "${#SUM_PLANNED[@]}" "$C_RESET"
  printf '\n'

  _ui_sum_list 'Changed' "$C_GREEN" '✓' "${SUM_CHANGED[@]}"
  _ui_sum_list 'Planned' "$C_CYAN" '→' "${SUM_PLANNED[@]}"
  _ui_sum_list 'Skipped' "$C_YELLOW" '○' "${SUM_SKIPPED[@]}"
  _ui_sum_list 'Failed' "$C_RED" '✗' "${SUM_FAILED[@]}"

  if ((${#SUM_NOTES[@]})); then
    printf '\n  %sNext steps%s\n' "$C_BOLD" "$C_RESET"
    local n
    for n in "${SUM_NOTES[@]}"; do
      printf '    %s•%s %s\n' "$C_BLUE" "$C_RESET" "$n"
    done
  fi
  printf '\n  %slog: %s%s\n\n' "$C_DIM" "$DEPLOY_LOG" "$C_RESET"
}

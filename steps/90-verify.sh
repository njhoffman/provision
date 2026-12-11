#!/usr/bin/env bash
# Prove the deploy worked: shells start without errors, manifest commands
# resolve, and the bats suite passes.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Verify'

step_run() {
  if ((DRY_RUN)); then
    ui_skipped "verify" "nothing deployed in a dry run"
    return 0
  fi
  local rc=0
  _verify_commands || rc=1
  _verify_linked
  _verify_shell zsh || rc=1
  _verify_shell bash || rc=1
  _verify_noninteractive || rc=1
  _verify_startup_time
  _verify_bats || rc=1
  return "$rc"
}

_verify_commands() {
  local cmd tier method source extra c missing=()
  while IFS=$'\t' read -r cmd _; do
    [[ $cmd == - ]] && continue
    IFS=',' read -ra cs <<<"$cmd"
    for c in "${cs[@]}"; do has "$c" || missing+=("$c"); done
  done < <(manifest_rows)
  if ((${#missing[@]})); then
    ui_failed "commands" "missing: ${missing[*]}"
    return 1
  fi
  # shellcheck disable=SC2153 # TIER is set by deploy
  ui_present "commands" "every $TIER-tier command resolves"
}

# Programs a release upgrade broke by taking a library away. A warning, not a failure:
# mending one takes a rebuild, or sudo to remove an old copy.
_verify_linked() {
  local broken
  if broken=$("$DEPLOY_ROOT/bin/recipe" broken); then
    ui_present "libraries" "every program finds its own"
    return 0
  fi
  ui_warn "libraries" "$(grep -c . <<<"$broken") program(s) cannot start; rebuild or remove"
  sed "s/^/      $C_DIM│ /; s/\$/$C_RESET/" <<<"$broken"
}

# A fresh login+interactive shell must start without errors. It runs under
# script(1) so it has a real pty (without one, zsh can't enable job control
# and p10k's gitstatus refuses to start, which would be false alarms). The pty
# merges stdout and stderr, so output is scanned for error signatures.
VERIFY_ERR_RE='command not found|no such file or directory|parse error|bad (pattern|substitution|option)|can.t change option|permission denied|\[?ERROR\]?|not found:|unknown (option|file attribute)'

_verify_shell() {
  local sh=$1 out
  out=$(mktemp)
  # shellcheck disable=SC2064
  trap "rm -f '$out'" RETURN
  env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" TERM=xterm-256color PATH=/usr/local/bin:/usr/bin:/bin \
    script -qec "$sh -l -i -c exit" /dev/null </dev/null 2>&1 |
    LC_ALL=C sed -E $'s/\e\\[[0-9;?]*[ -/]*[@-~]//g; s/\e\\][^\a]*\a//g; s/\r//g' >"$out"
  {
    printf -- '--- %s startup output\n' "$sh"
    cat "$out"
  } >>"$DEPLOY_LOG"
  if grep -qiE "$VERIFY_ERR_RE" "$out"; then
    ui_failed "$sh startup" "$(grep -ciE "$VERIFY_ERR_RE" "$out") error line(s)"
    grep -iE "$VERIFY_ERR_RE" "$out" | head -n 6 | sed "s/^/      $C_DIM│ /; s/\$/$C_RESET/"
    return 1
  fi
  ui_present "$sh startup" "no errors"
}

# Tools in ~/.local/bin also run from shells that are neither login nor
# interactive: `ssh host cmd`, cron, units, hooks. Such a zsh has only the PATH
# sshd gives it plus what ~/.zshenv adds, so every `#!/usr/bin/env NAME` tool
# there must find NAME from that PATH. (minerva, 2026-12-03: ccstatusline's
# node lives in pnpm's bin, which only profile.sh added, so `ssh minerva
# ccstatusline` failed with "env: 'node': No such file or directory".)
_verify_noninteractive() {
  local dir=$HOME/.local/bin f line name label='non-interactive PATH'
  if [[ ! -d $dir ]] || ! has zsh; then
    ui_skipped "$label" "no $dir or no zsh"
    return 0
  fi
  local -A users=()
  for f in "$dir"/*; do
    [[ -f $f && -x $f ]] || continue
    line=
    IFS= read -r -n 160 line <"$f" 2>/dev/null || [[ -n $line ]] || continue
    [[ $line =~ ^\#\![[:space:]]*/usr/bin/env[[:space:]]+(-S[[:space:]]+)?([^[:space:]-][^[:space:]]*) ]] || continue
    name=${BASH_REMATCH[2]}
    users[$name]+="${users[$name]:+, }${f##*/}"
  done
  if ((${#users[@]} == 0)); then
    ui_skipped "$label" "no #!/usr/bin/env tools in $dir"
    return 0
  fi
  local found
  # shellcheck disable=SC2016 # expanded by the zsh below
  found=$(env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" PATH=/usr/local/bin:/usr/bin:/bin \
    zsh -c 'for n; do command -v -- "$n" >/dev/null 2>&1 && print -r -- "$n"; done' _ "${!users[@]}" </dev/null 2>>"${DEPLOY_LOG:-/dev/null}")
  local -A ok=()
  while IFS= read -r name; do [[ -n $name ]] && ok[$name]=1; done <<<"$found"
  local missing=()
  for name in "${!users[@]}"; do
    [[ -n ${ok[$name]:-} ]] || missing+=("$name (${users[$name]})")
  done
  if ((${#missing[@]})); then
    ui_failed "$label" "\`ssh host cmd\` cannot find: ${missing[*]}"
    return 1
  fi
  ui_present "$label" "${#users[@]} interpreter(s) of ~/.local/bin tools resolve without a login shell"
}

_verify_startup_time() {
  local t0 t1 total=0
  ui_info "timing zsh startup" "3 runs"
  for _ in 1 2 3; do
    t0=$(_ui_now)
    # Under a pty like a real terminal; the startup banner goes to $TTY, so
    # the pty output is discarded rather than reaching the deploy screen.
    script -qec 'zsh -i -c exit' /dev/null </dev/null >/dev/null 2>&1
    t1=$(_ui_now)
    total=$(awk -v a="$total" -v s="$t0" -v e="$t1" 'BEGIN {print a + (e - s)}')
  done
  ui_info "zsh -ic exit" "$(awk -v t="$total" 'BEGIN {printf "%d ms avg of 3", t / 3 * 1000}')"
}

# Each repo's suite runs on its own and gets its own line, so a failure says
# whose test it was: the shell configuration's, then provision's.
_verify_bats() {
  if ! has bats; then
    ui_skipped "bats suite" "bats not installed"
    return 0
  fi
  local rc=0
  _verify_bats_suite shell "$SHELL_ROOT/tests" || rc=1
  _verify_bats_suite provision "$DEPLOY_ROOT/tests" || rc=1
  return "$rc"
}

# _verify_bats_suite NAME DIR: run DIR/*.bats as "bats suite (NAME)".
_verify_bats_suite() {
  local dir=$2 label="bats suite ($1)" out total failed
  local files=("$dir"/*.bats)
  if [[ ! -e ${files[0]} ]]; then
    ui_skipped "$label" "no tests in $dir"
    return 0
  fi
  out=$(mktemp)
  # shellcheck disable=SC2064
  trap "rm -f '$out'" RETURN
  # No controlling terminal (setsid): this runs as a background job behind the spinner,
  # so a test touching the terminal would be stopped by the kernel, and the suite would
  # wait forever. Tests that want a terminal make their own with script. The limit turns
  # any other hang into a failure here instead of a deploy that never ends. env -u: deploy's
  # own settings are not the tests' (WITH and MIGRATE_FROM fail the migrate tests).
  _bats_tap() {
    env -u DEPLOY_ROOT -u DEPLOY_LOG -u BACKUP_DIR -u TIER -u DRY_RUN -u UPGRADE -u VERBOSE -u MIGRATE_FROM -u WITH \
      setsid -w timeout "${DEPLOY_BATS_TIMEOUT:-1800}" bats --tap "${files[@]}" >"$out" 2>&1 </dev/null ||
      [[ $? != 124 ]] || printf 'not ok 0 bats suite timed out\n' >>"$out"
    cat "$out"
  }
  ui_wait "$label" _bats_tap
  out=$(<"$out")
  total=$(grep -cE '^(not )?ok ' <<<"$out")
  failed=$(grep -cE '^not ok ' <<<"$out")
  # The whole TAP goes into the deploy log; failures with their diagnostics also go
  # to the terminal, the only output a run-docker container leaves behind.
  [[ -n ${DEPLOY_LOG:-} ]] && printf '\n==> %s (TAP)\n%s\n' "$label" "$out" >>"$DEPLOY_LOG"
  if ((failed)); then
    ui_failed "$label" "$failed of $total failed${DEPLOY_LOG:+; full TAP in $DEPLOY_LOG}"
    _bats_failures <<<"$out" | sed "s/^/      $C_DIM│ /; s/\$/$C_RESET/"
    return 1
  fi
  ui_present "$label" "$total tests passed"
}

# The first VERIFY_BATS_FAILURES (8) failed tests from TAP on stdin, each with up to
# VERIFY_BATS_LINES (6) of its `# ` diagnostic lines.
_bats_failures() {
  awk -v max="${VERIFY_BATS_FAILURES:-8}" -v lines="${VERIFY_BATS_LINES:-6}" '
    /^not ok / { n++; shown = 0; on = n <= max; if (on) print; next }
    /^(ok |1\.\.)/ { on = 0; next }
    on && /^# / && shown < lines { print "  " $0; shown++ }
    END { if (n > max) printf "... and %d more\n", n - max }'
}

#!/usr/bin/env bash
# First zsh start: bootstrap zinit and clone every plugin now rather than in
# the user's first interactive shell. Turbo (wait"...") loads only fire from
# the ZLE idle loop, so `zsh -ic exit` alone would skip them;
# `@zinit-scheduler burst` runs the whole queue synchronously.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Zsh plugins (zinit)'

step_run() {
  local before after log_mark
  before=$(_zinit_count)
  if ((DRY_RUN)); then
    ui_planned "zinit plugins" "would bootstrap and clone ($before present)"
    return 0
  fi
  # script(1) supplies a pty: zshrc.zsh and several plugins expect a tty.
  # The timeout turns anything in shell startup that waits for input (a
  # prompt nobody can see behind the spinner) into a reported failure.
  _zinit_burst() {
    TERM=xterm-256color timeout "${DEPLOY_ZINIT_TIMEOUT:-900}" script -qec \
      "zsh -i -c '@zinit-scheduler burst; exit 0'" /dev/null
  }
  log_mark=$(wc -l <"$DEPLOY_LOG")
  if ! ui_run "bootstrap + clone plugins" _zinit_burst; then
    tail -n 3 "$DEPLOY_LOG" | grep -qE '\[Y/n\]|password|\?[[:space:]]*$' &&
      ui_warn "zinit" "shell startup is waiting for input; see log"
    return 1
  fi
  after=$(_zinit_count)
  ui_info "zinit" "$after plugins/snippets ($((after - before)) new)"
  if tail -n +"$((log_mark + 1))" "$DEPLOY_LOG" | grep -qiE 'clone failed|fatal:|could not resolve|404'; then
    ui_warn "zinit" "some downloads reported errors; see log"
  fi
  _zinit_completion_link
  return 0
}

# zinit links its own completion (completions/_zinit) only while it creates
# plugins/_local---zinit, so once the link is gone (`zinit cclear` drops it when it
# dangles) nothing brings it back, and `zinit <Tab>` fails with "function definition
# file not found". Re-create it, replacing a dangling one.
_zinit_completion_link() {
  local src="$HOME/.zinit/plugins/_local---zinit/_zinit" dest="$HOME/.zinit/completions/_zinit"
  [[ -e $src && -d ${dest%/*} ]] || return 0
  [[ -e $dest ]] && return 0
  if ((DRY_RUN)); then
    ui_planned "zinit completion" "would link $dest"
    return 0
  fi
  rm -f "$dest"
  if ln -s "$src" "$dest"; then
    ui_changed "zinit completion" "linked ~/.zinit/completions/_zinit"
  else
    ui_failed "zinit completion" "could not link $dest"
  fi
}

_zinit_count() {
  local n=0 d
  for d in "$HOME/.zinit/plugins"/* "$HOME/.zinit/snippets"/*; do
    [[ -e $d ]] && n=$((n + 1))
  done
  printf '%d' "$n"
}

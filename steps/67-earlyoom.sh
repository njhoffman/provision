#!/usr/bin/env bash
# earlyoom: kill the biggest process before memory runs out. With a large
# swapfile the kernel's OOM killer acts only after swap fills, long after the
# desktop stops responding (minerva froze that way, 2026-11-15: a runaway
# ffmpeg); systemd-oomd watches only user@.service, not ssh sessions or
# system services. earlyoom acts when available memory AND free swap are
# both below their minimums, so `-s 100` makes it act on memory alone:
# SIGTERM at 5 % available, SIGKILL at 2.5 %. It prefers encoders and
# browsers and avoids the session itself (X, i3, sshd, audio). packages.tsv
# installs the apt package; this step installs it too when it is missing (a
# host that never ran the packages step, `deploy --only earlyoom`: minerva ran
# without it for a week), then writes its arguments and starts it.
# Not under WSL (the Windows host manages its memory).

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
STEP_TITLE='earlyoom'
STEP_TIERS='full'
STEP_SUDO=1

EARLYOOM_DEFAULTS=${EARLYOOM_DEFAULTS:-/etc/default/earlyoom}
EARLYOOM_CMD=${EARLYOOM_CMD:-earlyoom} # tests point it at a name not on PATH
EARLYOOM_PREFER='(^|/)(ffmpeg|chrome|chromium|electron|node)$'
EARLYOOM_AVOID='(^|/)(init|systemd|Xorg|i3|picom|sshd|pipewire|pipewire-pulse|wireplumber)$'

earlyoom_content() {
  printf '# Installed by provision (steps/67-earlyoom.sh)\n'
  printf "EARLYOOM_ARGS=\"-m 5 -s 100 -r 0 --prefer '%s' --avoid '%s'\"\n" "$EARLYOOM_PREFER" "$EARLYOOM_AVOID"
}

step_run() {
  if is_wsl; then
    ui_skipped "earlyoom" "not under WSL"
    return 0
  fi
  if ! command -v "$EARLYOOM_CMD" >/dev/null 2>&1; then
    if ((DRY_RUN)); then
      ui_planned "earlyoom" "apt install"
    elif ! ui_run "install earlyoom" apt_install earlyoom; then
      ui_failed "earlyoom" "apt install failed"
      return 1
    fi
  fi
  local want rc=0 tmp
  want=$(earlyoom_content)
  if [[ $(cat "$EARLYOOM_DEFAULTS" 2>/dev/null) == "$want" ]]; then
    ui_present "$EARLYOOM_DEFAULTS" "-m 5 -s 100"
  elif ((DRY_RUN)); then
    ui_planned "$EARLYOOM_DEFAULTS" "-m 5 -s 100 (memory alone)"
  else
    tmp=$(mktemp)
    printf '%s\n' "$want" >"$tmp"
    ui_run "write $EARLYOOM_DEFAULTS" as_root install -m 0644 -o root -g root "$tmp" "$EARLYOOM_DEFAULTS" || rc=1
    rm -f "$tmp"
    ((rc)) || ui_run "restart earlyoom" as_root systemctl restart earlyoom.service || rc=1
  fi
  if systemctl is-enabled -q earlyoom.service 2>/dev/null && systemctl is-active -q earlyoom.service 2>/dev/null; then
    ui_present "earlyoom.service" "enabled, running"
  elif ((DRY_RUN)); then
    ui_planned "earlyoom.service" "enable and start"
  else
    ui_run "enable earlyoom.service" as_root systemctl enable --now earlyoom.service || rc=1
  fi
  ((rc)) || _earlyoom_mask_oomd || rc=1
  return "$rc"
}

# One OOM killer: systemd-oomd kills a whole cgroup, here a terminal with every program
# in it or a tmux server, and spares nothing; earlyoom kills one process and avoids the
# session. Masked only once earlyoom runs.
_earlyoom_mask_oomd() {
  systemctl is-enabled -q systemd-oomd.service 2>/dev/null ||
    systemctl is-active -q systemd-oomd.service 2>/dev/null || return 0
  if ((DRY_RUN)); then
    ui_planned "systemd-oomd" "mask (earlyoom does its job)"
    return 0
  fi
  ui_run "mask systemd-oomd" as_root systemctl mask --now systemd-oomd.service systemd-oomd.socket
}

#!/usr/bin/env bash
# apt packages from manifest/packages.tsv, plus the en_US.UTF-8 locale that
# env/exports.sh sets LANG to.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_SUDO=1
STEP_TITLE='System packages'
STEP_CRITICAL=1

step_run() {
  local rc=0 cmd source extra
  local -a wanted=() missing=() unavailable=() installable=()
  local -A alias_of=()

  local primary elsewhere=0
  while IFS=$'\t' read -r cmd _ _ source extra; do
    primary=$(manifest_primary_cmd "$cmd")
    # A command already on PATH from another source (cargo, a source
    # build, ~/.local/bin) counts as satisfied; don't shadow it with apt.
    if [[ -n $primary ]] && type -P "$primary" >/dev/null; then
      [[ -z $(apt_missing "$source") ]] || elsewhere=$((elsewhere + 1))
      continue
    fi
    wanted+=("$source")
    [[ $extra != - ]] && alias_of[$source]="$primary:$extra"
  done < <(manifest_rows apt)

  mapfile -t missing < <(apt_missing "${wanted[@]}")
  local total
  total=$(manifest_rows apt | wc -l)
  local present=$((total - ${#missing[@]}))
  ((present)) && ui_present "$present of $total packages" \
    "already installed$( ((elsewhere)) && printf ' (%d via non-apt installs)' "$elsewhere")"

  if ((${#missing[@]})); then
    if ((DRY_RUN)); then
      ui_planned "apt install (${#missing[@]})" "${missing[*]}"
    else
      ui_run "apt-get update" as_root apt-get update || return 1
      local pkg
      for pkg in "${missing[@]}"; do
        if apt_available "$pkg"; then installable+=("$pkg"); else unavailable+=("$pkg"); fi
      done
      for pkg in "${unavailable[@]}"; do
        ui_skipped "$pkg" "no candidate in ${VERSION_CODENAME:-this release}'s repos"
      done
      if ((${#installable[@]})); then
        # One transaction is much faster; if it fails, retry per package so
        # the summary names the culprit instead of failing everything.
        if ! ui_run "apt install (${#installable[@]})" apt_install "${installable[@]}"; then
          rc=1
          for pkg in "${installable[@]}"; do
            [[ -z $(apt_missing "$pkg") ]] && continue
            ui_run "apt install $pkg" apt_install "$pkg" || rc=1
          done
        fi
        ui_info "installed" "${installable[*]}"
      fi
    fi
  fi

  # Debian renames some binaries (fd -> fdfind, bat -> batcat).
  local src want have
  for src in "${!alias_of[@]}"; do
    want=${alias_of[$src]%%:*}
    have=${alias_of[$src]#*:}
    if has "$want"; then
      ui_present "$want" "$(command -v "$want")"
    elif has "$have" || ((DRY_RUN)); then
      ((DRY_RUN)) || mkdir -p "$HOME/.local/bin"
      ui_run "link $want -> $have" ln -sfn "$(command -v "$have" || printf '/usr/bin/%s' "$have")" "$HOME/.local/bin/$want"
    else
      ui_skipped "$want" "$have not installed"
    fi
  done

  step_locale || rc=1
  return "$rc"
}

step_locale() {
  if locale -a 2>/dev/null | grep -qiE '^en_US\.utf-?8$'; then
    ui_present "locale en_US.UTF-8"
    return 0
  fi
  _gen_locale() {
    if [[ -f /etc/locale.gen ]]; then
      as_root sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
      grep -q '^en_US.UTF-8 UTF-8' /etc/locale.gen || printf 'en_US.UTF-8 UTF-8\n' | as_root tee -a /etc/locale.gen
      as_root locale-gen
    else
      as_root locale-gen en_US.UTF-8
    fi
  }
  ui_run "locale en_US.UTF-8" _gen_locale
}

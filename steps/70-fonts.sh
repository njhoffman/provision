#!/usr/bin/env bash
# Nerd Fonts for the prompt glyphs. Only useful where a terminal emulator
# runs: over ssh, glyphs are drawn by the client's fonts, so headless hosts
# skip this step. Families are listed in manifest/fonts.txt.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Nerd fonts'
STEP_TIERS='full'

step_run() {
  if is_wsl; then
    ui_skipped "nerd fonts" "WSL: Windows Terminal draws glyphs; windows/setup-wsl.ps1 installs them"
    return 0
  fi
  if ((!GUI)); then
    ui_skipped "nerd fonts" "no graphical session; install fonts on the client instead"
    return 0
  fi
  local rc=0 changed=0 asset family installed
  local font_root="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/NerdFonts"
  installed=$(fc-list : family 2>/dev/null)
  while IFS=$'\t' read -r asset family; do
    [[ -z $asset || $asset == \#* ]] && continue
    if grep -qixF "$family" <<<"${installed//,/$'\n'}"; then
      ui_present "$family" "installed"
      continue
    fi
    ui_run "$family" _install_font "$asset" "$font_root/$asset" && changed=1 || rc=1
  done <"$DEPLOY_ROOT/manifest/fonts.txt"
  if ((changed && !DRY_RUN)); then
    ui_run "fc-cache" fc-cache -f "$font_root" || rc=1
    ui_note "Select a Nerd Font in your terminal emulator (e.g. FiraCode Nerd Font Mono)"
  fi
  return "$rc"
}

_install_font() {
  local family=$1 dest=$2 tmp
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" RETURN
  curl -fsSL -o "$tmp/$family.tar.xz" \
    "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/$family.tar.xz" || return 1
  mkdir -p "$dest"
  tar -xJf "$tmp/$family.tar.xz" -C "$dest"
}

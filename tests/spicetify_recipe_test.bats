#!/usr/bin/env bats
# recipes/spicetify.sh: its upstream installer must not edit rc files
# (~/.zshrc links into the repo). curl is a stub serving a fake installer that
# appends to the rc file $SHELL names, as the real one does.

load helpers

setup() {
  export SHELL_ROOT="${SHELL_ROOT:-$HOME/.shell}"
  TMP=$(mktemp -d)
  mkdir -p "$TMP/bin" "$TMP/home"
  export HOME="$TMP/home" PATH="$TMP/bin:$PATH" SHELL=/usr/bin/zsh
  touch "$HOME/.zshrc" "$HOME/.bashrc"
  cat >"$TMP/bin/curl" <<'SH'
#!/bin/sh
cat <<'INSTALLER'
case $SHELL in
  *zsh) echo 'export PATH=$PATH:~/.spicetify' >>"$HOME/.zshrc" ;;
  *bash) echo 'export PATH=$PATH:~/.spicetify' >>"$HOME/.bashrc" ;;
  *) echo "add ~/.spicetify to PATH yourself" ;;
esac
INSTALLER
SH
  chmod +x "$TMP/bin/curl"
}

teardown() {
  rm -rf "$TMP"
}

@test "spicetify recipe: install leaves the rc files alone" {
  run bash -c 'set -euo pipefail; source "$PROVISION_ROOT/recipes/spicetify.sh"; install'
  [ "$status" -eq 0 ]
  [[ $output == *"add ~/.spicetify to PATH yourself"* ]]
  [ ! -s "$HOME/.zshrc" ]
  [ ! -s "$HOME/.bashrc" ]
}

@test "spicetify recipe: env/paths.sh puts ~/.spicetify on PATH instead" {
  grep -qF 'add_path "$HOME/.spicetify"' "$SHELL_ROOT/env/paths.sh"
}

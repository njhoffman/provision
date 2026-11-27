#!/usr/bin/env bash
# google-chrome: from Google's apt repo.
# https://www.google.com/linuxrepositories/
#
# Dev profile: dark mode via chrome://flags/#enable-force-dark and DevTools ->
# Preferences -> Theme. Extensions used: vimium-c, React Developer Tools, Redux
# DevTools, RemoteDev, NIM (Node V8 inspector manager), GitHub Node.js require
# navigator, GraphQL Network Inspector, JSON Formatter, CSSViewer, LiveReload++,
# CodeCopy (unpacked build of zenorocha/codecopy, node 15 era).
# DevTools snippets for colors: https://github.com/bgrins/devtools-snippets

install() {
  apt_repo google-chrome https://dl.google.com/linux/linux_signing_key.pub \
    "deb [arch=amd64 signed-by={keyring}] https://dl.google.com/linux/chrome/deb/ stable main"
  sudo apt-get install -y google-chrome-stable
}

# Export DevTools snippets from a profile as <name>.js files into DIR.
backup_snippets() {
  local prefs=${1:-$HOME/.config/google-chrome/Default/Preferences} dir=${2:-/tmp/chrome-snippets}
  mkdir -p "$dir"
  jq -r '.devtools.preferences.scriptSnippets | fromjson | .[] | [.name, (.content | @base64)] | @tsv' "$prefs" |
    while IFS=$'\t' read -r name content; do printf '%s' "$content" | base64 -d >"$dir/$name.js"; done
  echo "snippets in $dir"
}

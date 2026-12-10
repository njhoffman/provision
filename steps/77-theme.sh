#!/usr/bin/env bash
# Toolkit themes: build the Tokyonight-Dark-Storm GTK theme into ~/.themes from
# a pinned commit (upstream is archived), set the keys of manifest/theme.tsv in
# the GTK 2, Qt, KDE and cursor settings, and, where no theme has been chosen
# yet, choose tokyonight-storm with ~/.shell's desktop-theme (the link
# ~/.themes/Current, Kvantum's theme and KDE's colors); a choice already made is
# kept. GTK 3 and 4 settings come from the dotfiles, gsettings from the
# gsettings step, and the icons, Qt styles and sassc from the packages step. An
# installed theme is left alone: delete ~/.themes/Tokyonight-Dark-Storm to build
# it again. Graphical hosts only.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
STEP_TITLE='Toolkit themes (GTK, Qt, icons, cursor)'
STEP_TIERS='full'

THEME_NAME=Tokyonight-Dark-Storm
THEME_URL=${THEME_URL:-https://github.com/Fausto-Korpsvart/Tokyonight-GTK-Theme}
THEME_REV=${THEME_REV:-6c340e058e84c1975a038a8e5d1e384477225dc0}
THEME_DEFAULT=tokyonight-storm
THEME_SWITCH=${THEME_SWITCH:-${SHELL_ROOT:-$HOME/.shell}/scripts/desktop-theme}
THEME_MANIFEST=${THEME_MANIFEST:-$DEPLOY_ROOT/manifest/theme.tsv}

theme_installed() {
  local dir=$HOME/.themes/$THEME_NAME
  [[ -s $dir/gtk-2.0/gtkrc && -s $dir/gtk-3.0/gtk.css && -s $dir/gtk-4.0/gtk.css ]]
}

# Fetch THEME_REV and run its installer, which names the theme
# Tokyonight-<color>-<tweak>.
theme_build() (
  tmp=$(mktemp -d) || exit 1
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$HOME/.themes" &&
    git init -q "$tmp/src" &&
    git -C "$tmp/src" fetch -q --depth 1 "$THEME_URL" "$THEME_REV" &&
    git -C "$tmp/src" checkout -q FETCH_HEAD &&
    bash "$tmp/src/themes/install.sh" -d "$HOME/.themes" -c dark --tweaks storm &&
    theme_installed
)

# theme_ini_get FILE SECTION KEY: print its value (fails when not set).
# SECTION - is the part before the first [section].
theme_ini_get() {
  [[ -f $1 ]] || return 1
  S=$2 K=$3 awk '
    BEGIN { s = "-" }
    /^\[.*\]$/ { s = substr($0, 2, length($0) - 2); next }
    s == ENVIRON["S"] && (p = index($0, "=")) {
      k = substr($0, 1, p - 1); gsub(/^[ \t]+|[ \t]+$/, "", k)
      if (k == ENVIRON["K"]) { v = substr($0, p + 1); sub(/^[ \t]+/, "", v); print v; found = 1; exit }
    }
    END { exit !found }' "$1"
}

# theme_ini_set FILE SECTION KEY VALUE: replace the key, or add it to its
# section, or add the section. Written through a symlink, not over it.
theme_ini_set() {
  local file=$1 out
  mkdir -p "${file%/*}" && touch "$file" || return 1
  out=$(S=$2 K=$3 V=$4 awk '
    function put() { if (!set) { print ENVIRON["K"] "=" ENVIRON["V"]; set = 1 } }
    # blank lines wait, so a key added to a section goes before the gap after it
    function flush() { while (blank > 0) { print ""; blank-- } }
    BEGIN { s = "-" }
    /^[ \t]*$/ { blank++; next }
    /^\[.*\]$/ {
      if (s == ENVIRON["S"]) put()
      flush(); s = substr($0, 2, length($0) - 2); print; next
    }
    { flush() }
    s == ENVIRON["S"] && (p = index($0, "=")) {
      k = substr($0, 1, p - 1); gsub(/^[ \t]+|[ \t]+$/, "", k)
      if (k == ENVIRON["K"]) { put(); next }
    }
    { print }
    END {
      if (s == ENVIRON["S"]) put()
      if (!set) { if (NR) print ""; print "[" ENVIRON["S"] "]"; put() }
    }' "$file") || return 1
  printf '%s\n' "$out" >"$file"
}

# theme_backup FILE: copy it to the run's backup directory, once.
theme_backup() {
  local dest=$BACKUP_DIR/${1#"$HOME"/}
  [[ -f $1 && ! -e $dest ]] || return 0
  mkdir -p "${dest%/*}" && cp -pL "$1" "$dest"
}

# Choose the default theme, unless one is chosen and still installed.
theme_choose() {
  local link=$HOME/.themes/Current
  if [[ -L $link && -e $link ]]; then
    ui_present "~/.themes/Current" "$(basename "$(readlink "$link")")"
  elif [[ ! -x $THEME_SWITCH ]]; then
    ui_skipped "~/.themes/Current" "desktop-theme not found (update ~/.shell)"
  elif ((DRY_RUN)); then
    ui_planned "~/.themes/Current" "desktop-theme $THEME_DEFAULT"
  elif ! theme_installed; then
    ui_skipped "~/.themes/Current" "$THEME_NAME not installed"
  else
    ui_run "desktop-theme $THEME_DEFAULT" "$THEME_SWITCH" "$THEME_DEFAULT"
  fi
}

step_run() {
  if is_wsl || ((!GUI)); then
    ui_skipped "themes" "no graphical session"
    return 0
  fi

  local rc=0 file section key value current
  if theme_installed; then
    ui_present "~/.themes/$THEME_NAME" "installed"
  elif ((DRY_RUN)); then
    ui_planned "~/.themes/$THEME_NAME" "build from ${THEME_URL##*/} ${THEME_REV:0:8}"
  elif ! command -v sassc >/dev/null 2>&1; then
    # its installer would run sudo apt-get itself
    ui_skipped "~/.themes/$THEME_NAME" "sassc not installed (packages step)"
  else
    ui_run "build ~/.themes/$THEME_NAME" theme_build || rc=1
  fi

  while IFS=$'\t' read -r file section key value; do
    [[ -z $file || $file == \#* ]] && continue
    current=$(theme_ini_get "$HOME/$file" "$section" "$key")
    if [[ $current == "$value" ]]; then
      ui_present "~/$file $key" "$value"
    elif ((DRY_RUN)); then
      ui_planned "~/$file $key" "${current:-unset} -> $value"
    elif theme_backup "$HOME/$file" && theme_ini_set "$HOME/$file" "$section" "$key" "$value"; then
      ui_changed "~/$file $key" "$value"
    else
      ui_failed "~/$file $key" "not written"
      rc=1
    fi
  done <"$THEME_MANIFEST"

  theme_choose || rc=1
  return "$rc"
}

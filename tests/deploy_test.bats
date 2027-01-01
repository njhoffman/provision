#!/usr/bin/env bats
# deploy: manifest integrity (drift against the config), CLI surface, and
# the file-mutating helpers run against a throwaway $HOME.

load helpers

setup() {
  export SHELL_ROOT="${SHELL_ROOT:-$HOME/.shell}"
  export DEPLOY_ROOT="$PROVISION_ROOT"
  TMP_HOME=$(mktemp -d)
  # The helpers sandbox HOME; an inherited XDG dir (GitHub runners set
  # XDG_CONFIG_HOME) would send the code under test to the real one.
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
}

teardown() {
  rm -rf "$TMP_HOME"
}

# Commands listed in the manifest cmd column or ignore.txt.
_declared() {
  {
    grep -vE '^[[:space:]]*(#|$)' "$DEPLOY_ROOT/manifest/packages.tsv" | awk '{print $1}' | tr ',' '\n'
    grep -vE '^[[:space:]]*(#|$)' "$DEPLOY_ROOT/manifest/ignore.txt" | awk '{print $1}'
  } | grep -vx -- '-' | sort -u
}

# Source the deploy libraries into a bash -c with a sandboxed HOME.
_lib() {
  HOME="$TMP_HOME" DEPLOY_LOG="$TMP_HOME/deploy.log" BACKUP_DIR="$TMP_HOME/.shell-backup/test" \
    DRY_RUN="${DRY_RUN:-0}" TIER="${TIER:-full}" DEPLOY_ROOT="$DEPLOY_ROOT" NO_COLOR=1 \
    bash -c ". '$DEPLOY_ROOT/lib/ui.sh' && . '$DEPLOY_ROOT/lib/core.sh' && $1"
}

# --- manifest ------------------------------------------------------------

@test "manifest: every command the config probes for is in packages.tsv or ignore.txt" {
  export LC_ALL=C # one collation for comm (mixed-case commands: mpDris2)
  run comm -23 <("$DEPLOY_ROOT/bin/scan-deps" "$SHELL_ROOT") <(_declared)
  [ "$status" -eq 0 ]
  if [ -n "$output" ]; then
    echo "undeclared (add to manifest/packages.tsv or manifest/ignore.txt):"
    echo "$output"
    return 1
  fi
}

@test "manifest: ignore.txt lists only commands the config still probes for" {
  export LC_ALL=C # one collation for comm (mixed-case commands: mpDris2)
  run comm -13 <("$DEPLOY_ROOT/bin/scan-deps" "$SHELL_ROOT") \
    <(grep -vE '^[[:space:]]*(#|$)' "$DEPLOY_ROOT/manifest/ignore.txt" | awk '{print $1}' | sort -u)
  [ "$status" -eq 0 ]
  if [ -n "$output" ]; then
    echo "stale ignore.txt entries (no longer probed):"
    echo "$output"
    return 1
  fi
}

@test "scan-deps: a symlinked shell root is scanned like the directory itself" {
  ln -s "$SHELL_ROOT" "$TMP_HOME/shell-link"
  run "$DEPLOY_ROOT/bin/scan-deps" "$TMP_HOME/shell-link"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ "$output" = "$("$DEPLOY_ROOT/bin/scan-deps" "$SHELL_ROOT")" ]
}

@test "sandbox: no XDG base directory reaches the helpers" {
  run _lib 'echo "${XDG_CONFIG_HOME-}${XDG_DATA_HOME-}${XDG_STATE_HOME-}${XDG_CACHE_HOME-}"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "manifest: no command is both installed and ignored" {
  export LC_ALL=C # one collation for comm (mixed-case commands: mpDris2)
  run comm -12 \
    <(grep -vE '^[[:space:]]*(#|$)' "$DEPLOY_ROOT/manifest/packages.tsv" | awk '{print $1}' | tr ',' '\n' | sort -u) \
    <(grep -vE '^[[:space:]]*(#|$)' "$DEPLOY_ROOT/manifest/ignore.txt" | awk '{print $1}' | sort -u)
  [ -z "$output" ]
}

@test "manifest: rows have 5 fields (6 with hosts) with a valid tier and method" {
  run awk -F'\t+' '
    /^[[:space:]]*(#|$)/ { next }
    NF != 5 && NF != 6 { print NR ": expected 5 or 6 fields, got " NF; next }
    NF == 6 && $6 != "wsl" && $6 != "nowsl" { print NR ": bad hosts " $6 }
    $2 != "minimal" && $2 != "full" { print NR ": bad tier " $2 }
    $3 !~ /^(apt|gh|gh-opt|gh-deb|fn|go|cargo|pnpm|uv|ghq|url)$/ { print NR ": bad method " $3 }
    $3 ~ /^gh/ && ($4 !~ /^[^\/]+\/[^\/]+$/ || $5 == "-") { print NR ": gh row needs owner/repo and asset regex" }
  ' "$DEPLOY_ROOT/manifest/packages.tsv"
  [ -z "$output" ]
}

@test "manifest: fn rows name a function defined in steps/30-tools.sh" {
  local fn
  for fn in $(awk -F'\t+' '$3 == "fn" {print $4}' "$DEPLOY_ROOT/manifest/packages.tsv"); do
    grep -qE "^$fn\(\)" "$DEPLOY_ROOT/steps/30-tools.sh"
  done
}

@test "manifest_rows: minimal tier excludes full rows" {
  TIER=minimal run _lib 'manifest_rows | cut -f2 | sort -u'
  [ "$status" -eq 0 ]
  [ "$output" = "minimal" ]
}

@test "manifest_rows: method filter" {
  TIER=full run _lib "manifest_rows 'gh*' | cut -f3 | sort -u | tr '\n' ' '"
  [ "$output" = "gh gh-deb gh-opt ghq " ]
}

@test "manifest_rows: hosts column keeps wsl rows to WSL and nowsl rows off it" {
  DEPLOY_WSL=0 run _lib 'manifest_rows | cut -f1'
  [[ " ${lines[*]} " == *" xdotool "* ]]
  [[ " ${lines[*]} " != *" win32yank.exe "* ]]
  DEPLOY_WSL=1 run _lib 'manifest_rows | cut -f1'
  [[ " ${lines[*]} " != *" xdotool "* ]]
  [[ " ${lines[*]} " == *" win32yank.exe "* ]]
  # The hosts column never leaks into the 5-field output.
  DEPLOY_WSL=1 run _lib "manifest_rows | awk -F'\t' 'NF != 5' "
  [ -z "$output" ]
}

# --- release asset resolution --------------------------------------------

@test "deploy_arch_re: matches all spellings of this arch" {
  run _lib 'deploy_arch_re'
  case $(uname -m) in
    x86_64) [ "$output" = "(x86_64|amd64|x64)" ] ;;
    aarch64) [ "$output" = "(aarch64|arm64)" ] ;;
  esac
}

@test "gh_asset_url: picks the asset matching the expanded pattern" {
  [ "$(uname -m)" = x86_64 ] || skip "fixture is x86_64"
  run _lib '
    curl() {
      printf "%s\n" \
        "\"browser_download_url\": \"https://x/fzf-0.70.0-linux_arm64.tar.gz\"" \
        "\"browser_download_url\": \"https://x/fzf-0.70.0-linux_amd64.tar.gz\"" \
        "\"browser_download_url\": \"https://x/fzf-0.70.0-linux_amd64.tar.gz.sha256\""
    }
    gh_asset_url junegunn/fzf "fzf-[0-9.]+-linux_{arch}\.tar\.gz"'
  [ "$status" -eq 0 ]
  [ "$output" = "https://x/fzf-0.70.0-linux_amd64.tar.gz" ]
}

# --- rc templates -----------------------------------------------------------

@test "link_rc_templates: backs up existing files and symlinks every template" {
  printf 'old zshrc\n' >"$TMP_HOME/.zshrc"
  run _lib 'link_rc_templates'
  [ "$status" -eq 0 ]
  local n
  for n in profile bash_profile bashrc bashenv zshenv zprofile zshrc; do
    [ "$(readlink "$TMP_HOME/.$n")" = "$SHELL_ROOT/rc/$n" ]
  done
  [ "$(cat "$TMP_HOME/.shell-backup/test/.zshrc")" = "old zshrc" ]
}

@test "link_rc_templates: second run changes nothing" {
  _lib 'link_rc_templates' >/dev/null
  run _lib 'link_rc_templates record'
  [ "$status" -eq 0 ]
  [[ ! "$output" =~ "backed up" ]]
  [ "$(grep -c '^\[present\]' "$TMP_HOME/deploy.log")" -eq 7 ]
}

@test "link_rc_templates: dry run touches nothing" {
  printf 'keep\n' >"$TMP_HOME/.bashrc"
  DRY_RUN=1 run _lib 'link_rc_templates'
  [ "$status" -eq 0 ]
  [ ! -L "$TMP_HOME/.bashrc" ]
  [ "$(cat "$TMP_HOME/.bashrc")" = "keep" ]
  [ ! -e "$TMP_HOME/.zshrc" ]
}

@test "templates/bashrc: returns before init.sh in non-interactive bash" {
  run env -u SHELL_ROOT bash -c ". '$SHELL_ROOT/rc/bashrc'; printf '%s' \"\${SHELL_ROOT:-unset}\""
  [ "$output" = "unset" ]
}

@test "templates: every template parses in its shell" {
  local t
  for t in profile bash_profile bashrc bashenv; do bash -n "$SHELL_ROOT/rc/$t"; done
  for t in zshenv zprofile zshrc; do zsh -n "$SHELL_ROOT/rc/$t"; done
}

# --- old ~/bin compatibility link ---------------------------------------------

@test "unlink_bin_compat: removes a ~/bin link to scripts/; dry run keeps it" {
  ln -s "$SHELL_ROOT/scripts" "$TMP_HOME/bin"
  DRY_RUN=1 run _lib 'unlink_bin_compat record'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "remove the old link" ]]
  [ -L "$TMP_HOME/bin" ]
  run _lib 'unlink_bin_compat record'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "removed the old link" ]]
  [ ! -e "$TMP_HOME/bin" ] && [ ! -L "$TMP_HOME/bin" ]
  run _lib 'unlink_bin_compat record'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "unlink_bin_compat: leaves a real ~/bin and a link elsewhere alone" {
  mkdir -p "$TMP_HOME/bin"
  printf 'old\n' >"$TMP_HOME/bin/tool"
  run _lib 'unlink_bin_compat record'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/bin/tool")" = "old" ]
  rm -r "$TMP_HOME/bin"
  mkdir -p "$TMP_HOME/elsewhere"
  ln -s "$TMP_HOME/elsewhere" "$TMP_HOME/bin"
  run _lib 'unlink_bin_compat record'
  [ "$status" -eq 0 ]
  [ "$(readlink "$TMP_HOME/bin")" = "$TMP_HOME/elsewhere" ]
}

# --- release installs and fn rows ---------------------------------------------

@test "gh_install: a bare-binary asset is installed under the command name" {
  [ "$(uname -m)" = x86_64 ] || skip "fixture is x86_64"
  run _lib '
    curl() {
      local out="" a
      for a; do [ "$prev" = -o ] && out=$a; prev=$a; done
      if [ -n "$out" ]; then printf "#!/bin/sh\necho posh\n" >"$out"; return 0; fi
      printf "%s\n" "\"browser_download_url\": \"https://x/posh-linux-amd64\""
    }
    gh_install oh-my-posh gh JanDeDobbeleer/oh-my-posh "posh-linux-{arch}"'
  [ "$status" -eq 0 ]
  [ -x "$TMP_HOME/.local/bin/oh-my-posh" ]
  [ "$("$TMP_HOME/.local/bin/oh-my-posh")" = "posh" ]
}

@test "build_c_tools: compiles scripts/<name>/<name>.c into ~/.local/bin" {
  command -v cc >/dev/null || skip "no C compiler"
  local root="$TMP_HOME/root"
  mkdir -p "$root/scripts/hello"
  printf '#include <stdio.h>\nint main(void){puts("hi");return 0;}\n' >"$root/scripts/hello/hello.c"
  run _lib ". '$DEPLOY_ROOT/steps/30-tools.sh' && SHELL_ROOT='$root' && DEPLOY_C_TOOLS=(hello) && build_c_tools"
  [ "$status" -eq 0 ]
  [ "$("$TMP_HOME/.local/bin/hello")" = "hi" ]
}

@test "build_c_tools: rebuilds a tool whose source is newer than the binary, else leaves it" {
  command -v cc >/dev/null || skip "no C compiler"
  local root="$TMP_HOME/root"
  mkdir -p "$root/scripts/hello" "$TMP_HOME/.local/bin"
  printf '#include <stdio.h>\nint main(void){puts("new");return 0;}\n' >"$root/scripts/hello/hello.c"
  printf '#!/bin/sh\necho old\n' >"$TMP_HOME/.local/bin/hello"
  chmod +x "$TMP_HOME/.local/bin/hello"
  local go=". '$DEPLOY_ROOT/steps/30-tools.sh' && SHELL_ROOT='$root' && PATH='$TMP_HOME/.local/bin':\$PATH && DEPLOY_C_TOOLS=(hello) && build_c_tools"
  touch -d '2 days ago' "$TMP_HOME/.local/bin/hello"
  run _lib "$go"
  [ "$status" -eq 0 ]
  [ "$("$TMP_HOME/.local/bin/hello")" = "new" ]
  printf '#!/bin/sh\necho kept\n' >"$TMP_HOME/.local/bin/hello"
  touch -d '2 days ago' "$root/scripts/hello/hello.c"
  run _lib "$go"
  [ "$status" -eq 0 ]
  [ "$("$TMP_HOME/.local/bin/hello")" = "kept" ]
}

# --- tier file ----------------------------------------------------------------

@test "write_tier_file: creates file and replaces only the SHELL_TIER line" {
  mkdir -p "$TMP_HOME/.config/shell"
  printf 'export FOO=1\nexport SHELL_TIER=full\n' >"$TMP_HOME/.config/shell/local.sh"
  TIER=minimal run _lib 'write_tier_file'
  [ "$status" -eq 0 ]
  run cat "$TMP_HOME/.config/shell/local.sh"
  [ "${lines[0]}" = "export FOO=1" ]
  [ "${lines[1]}" = "export SHELL_TIER=minimal" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "env/exports.sh: sources host-local SHELL_TIER" {
  mkdir -p "$TMP_HOME/.config/shell"
  printf 'export SHELL_TIER=minimal\n' >"$TMP_HOME/.config/shell/local.sh"
  run env -i HOME="$TMP_HOME" PATH=/usr/bin:/bin bash -c ". '$SHELL_ROOT/env/exports.sh' && printf '%s' \"\$SHELL_TIER\""
  [ "$output" = "minimal" ]
}

# --- post/dotfiles: bat cache -------------------------------------

# Like _lib, plus post/dotfiles.sh, with as_root running unprivileged.
_dotlib() {
  _lib ". '$DEPLOY_ROOT/post/dotfiles.sh' && as_root() { \"\$@\"; } && $1"
}

@test "dotfiles bat cache: rebuilds only when a theme is newer than the cache" {
  mkdir -p "$TMP_HOME/.config/bat/themes" "$TMP_HOME/batcache"
  printf 'theme\n' >"$TMP_HOME/.config/bat/themes/a.tmTheme"
  local stub="bat() { if [ \"\$1\" = --cache-dir ]; then echo '$TMP_HOME/batcache'; else echo built >>'$TMP_HOME/built'; touch '$TMP_HOME/batcache/themes.bin'; fi; }"
  run _dotlib "$stub; _dot_bat_cache"
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/built")" = "built" ]
  run _dotlib "$stub; _dot_bat_cache"
  [[ "$output" =~ "themes current" ]]
  [ "$(wc -l <"$TMP_HOME/built")" -eq 1 ]
}

@test "dotfiles remote-tracking refs: a bare clone gets the fetch refspec and origin/<branch>, once" {
  export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  git init -q --bare -b main "$TMP_HOME/up.git"
  git clone -q "$TMP_HOME/up.git" "$TMP_HOME/w" 2>/dev/null
  git -C "$TMP_HOME/w" commit -q --allow-empty -m one
  git -C "$TMP_HOME/w" push -q origin HEAD:main 2>/dev/null
  git clone -q --bare "$TMP_HOME/up.git" "$TMP_HOME/.cfg"
  [ -z "$(git --git-dir="$TMP_HOME/.cfg" config --get-all remote.origin.fetch)" ]
  DRY_RUN=1 run _dotlib '_dot_track_remote'
  [ "$status" -eq 0 ]
  [ -z "$(git --git-dir="$TMP_HOME/.cfg" config --get-all remote.origin.fetch)" ]
  run _dotlib '_dot_track_remote'
  [ "$status" -eq 0 ]
  [ "$(git --git-dir="$TMP_HOME/.cfg" config --get-all remote.origin.fetch)" = '+refs/heads/*:refs/remotes/origin/*' ]
  git --git-dir="$TMP_HOME/.cfg" rev-parse -q --verify refs/remotes/origin/main
  run _dotlib '_dot_track_remote'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "origin/main" ]]
  [ "$(git --git-dir="$TMP_HOME/.cfg" config --get-all remote.origin.fetch | wc -l)" -eq 1 ]
}

# --- post/dotfiles: clone and update ------------------------------------------

# An upstream dotfiles repo (default branch main: a.txt, c.txt, .zshrc) with
# a work clone in $TMP_HOME/w for pushing, and ~/.zshrc as the deploy link.
_dotup() {
  export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  git init -q --bare -b main "$TMP_HOME/up.git"
  git clone -q "$TMP_HOME/up.git" "$TMP_HOME/w" 2>/dev/null
  printf 'a1\n' >"$TMP_HOME/w/a.txt"
  printf 'c1\n' >"$TMP_HOME/w/c.txt"
  printf 'old rc\n' >"$TMP_HOME/w/.zshrc"
  git -C "$TMP_HOME/w" add -A && git -C "$TMP_HOME/w" commit -q -m one
  git -C "$TMP_HOME/w" push -q origin HEAD:main 2>/dev/null
  printf 'template\n' >"$TMP_HOME/zshrc.template"
  ln -s "$TMP_HOME/zshrc.template" "$TMP_HOME/.zshrc"
}

# post/dotfiles.sh's step_run against that upstream, from a directory outside
# $HOME (pathspecs must not depend on the current directory).
_dotstep() {
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  (cd "$BATS_TEST_TMPDIR/elsewhere" && DOTFILES_URL="$TMP_HOME/up.git" _dotlib 'step_run')
}

_dotgit() { git -C "$TMP_HOME" --git-dir="$TMP_HOME/.cfg" --work-tree="$TMP_HOME" "$@"; }

# Upstream's second commit: a.txt changed, b.txt added, c.txt deleted, .zshrc changed.
_dotup_two() {
  printf 'a2\n' >"$TMP_HOME/w/a.txt"
  printf 'b2\n' >"$TMP_HOME/w/b.txt"
  printf 'new rc\n' >"$TMP_HOME/w/.zshrc"
  git -C "$TMP_HOME/w" rm -q c.txt
  git -C "$TMP_HOME/w" add -A && git -C "$TMP_HOME/w" commit -q -m two
  git -C "$TMP_HOME/w" push -q origin HEAD:main 2>/dev/null
}

@test "dotfiles clone: checks out every file from outside \$HOME, keeps the rc link" {
  _dotup
  run _dotstep
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/a.txt")" = "a1" ]
  [ -L "$TMP_HOME/.zshrc" ]
  [[ "$(_dotgit ls-files -v .zshrc)" == S* ]]
}

@test "dotfiles update: fast-forwards, backs up colliding files, removes deleted ones, keeps the rc link" {
  _dotup
  _dotstep >/dev/null
  _dotup_two
  printf 'mine\n' >"$TMP_HOME/b.txt"
  run _dotstep
  [ "$status" -eq 0 ]
  [[ "$output" =~ "fast-forward main" ]]
  [ "$(_dotgit rev-parse HEAD)" = "$(git -C "$TMP_HOME/w" rev-parse HEAD)" ]
  [ "$(cat "$TMP_HOME/a.txt")" = "a2" ]
  [ "$(cat "$TMP_HOME/b.txt")" = "b2" ]
  [ "$(cat "$TMP_HOME/.shell-backup/test/b.txt")" = "mine" ]
  [ ! -e "$TMP_HOME/c.txt" ]
  [ -L "$TMP_HOME/.zshrc" ]
  [ "$(cat "$TMP_HOME/.zshrc")" = "template" ]
  [[ "$(_dotgit ls-files -v .zshrc)" == S* ]]
  [ -z "$(_dotgit status --porcelain -uno)" ]
  run _dotstep
  [[ "$output" =~ "main up to date with origin" ]]
}

@test "dotfiles update: local changes are kept and the update skipped" {
  _dotup
  _dotstep >/dev/null
  _dotup_two
  printf 'local edit\n' >"$TMP_HOME/a.txt"
  local before; before=$(_dotgit rev-parse HEAD)
  run _dotstep
  [ "$status" -eq 0 ]
  [[ "$output" =~ "1 changed file(s)" ]]
  [ "$(_dotgit rev-parse HEAD)" = "$before" ]
  [ "$(cat "$TMP_HOME/a.txt")" = "local edit" ]
}

@test "dotfiles update: another branch or unpushed commits are reported, not changed" {
  _dotup
  _dotstep >/dev/null
  _dotup_two
  _dotgit switch -q -c master 2>/dev/null
  run _dotstep
  [ "$status" -eq 0 ]
  [[ "$output" =~ "on master, origin's default is main" ]]
  _dotgit switch -q main 2>/dev/null
  printf 'x\n' >"$TMP_HOME/x.txt"
  _dotgit add x.txt && _dotgit commit -q -m local
  local before; before=$(_dotgit rev-parse HEAD)
  run _dotstep
  [[ "$output" =~ "diverged (1 ahead, 1 behind)" ]]
  [ "$(_dotgit rev-parse HEAD)" = "$before" ]
}

@test "dotfiles update: dry run changes nothing" {
  _dotup
  _dotstep >/dev/null
  _dotup_two
  local before; before=$(_dotgit rev-parse HEAD)
  DRY_RUN=1 run _dotstep
  [ "$status" -eq 0 ]
  [ "$(_dotgit rev-parse HEAD)" = "$before" ]
  [ "$(cat "$TMP_HOME/a.txt")" = "a1" ]
}

@test "dotfiles hooks: sets core.hooksPath to share/dotbare-hooks once; dry run and a hand-set path are left alone" {
  _dotup
  git clone -q --bare "$TMP_HOME/up.git" "$TMP_HOME/.cfg"
  DRY_RUN=1 run _dotlib '_dot_hooks'
  [ "$status" -eq 0 ]
  [ -z "$(_dotgit config --get core.hooksPath)" ]
  run _dotlib '_dot_hooks'
  [ "$status" -eq 0 ]
  [ "$(_dotgit config --get core.hooksPath)" = "$SHELL_ROOT/share/dotbare-hooks" ]
  run _dotlib '_dot_hooks'
  [[ "$output" =~ "core.hooksPath" ]]
  _dotgit config core.hooksPath /elsewhere
  run _dotlib '_dot_hooks'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "core.hooksPath is /elsewhere" ]]
  [ "$(_dotgit config --get core.hooksPath)" = /elsewhere ]
}

@test "dotfiles update: a fast-forward that changes a user unit runs daemon-reload; one that doesn't, no systemctl" {
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\necho "$*" >>"%s/systemctl.log"\n[ "$2" = is-failed ] && { echo active; exit 1; }\nexit 0\n' "$TMP_HOME" >"$TMP_HOME/bin/systemctl"
  chmod +x "$TMP_HOME/bin/systemctl"
  export PATH="$TMP_HOME/bin:$PATH"
  _dotup
  _dotstep >/dev/null
  _dotup_two
  run _dotstep
  [ "$status" -eq 0 ]
  [ ! -e "$TMP_HOME/systemctl.log" ]
  mkdir -p "$TMP_HOME/w/.config/systemd/user"
  printf '[Service]\nExecStart=/bin/true\n' >"$TMP_HOME/w/.config/systemd/user/x.service"
  git -C "$TMP_HOME/w" add -A && git -C "$TMP_HOME/w" commit -q -m three
  git -C "$TMP_HOME/w" push -q origin HEAD:main 2>/dev/null
  run _dotstep
  [ "$status" -eq 0 ]
  [[ "$output" =~ "user units changed (daemon-reload)" ]]
  grep -qx -- '--user daemon-reload' "$TMP_HOME/systemctl.log"
}

# --- post/recipes ---------------------------------------------------------------

# post/recipes.sh with a stub recipe command (calls logged to $TMP_HOME/calls)
# that "builds" by writing $TMP_HOME/bin/NAME, except for names in $TMP_HOME/current
# (already at the ref: nothing written) and $TMP_HOME/broken (exit 1).
_recipes() {
  mkdir -p "$TMP_HOME/bin"
  cat >"$TMP_HOME/recipe" <<SH
#!/bin/sh
echo "\$*" >>'$TMP_HOME/calls'
n=\$4
grep -qx "\$n" '$TMP_HOME/broken' 2>/dev/null && exit 1
grep -qx "\$n" '$TMP_HOME/current' 2>/dev/null && exit 0
printf '#!/bin/sh\n' >'$TMP_HOME/bin/'"\$n"; chmod +x '$TMP_HOME/bin/'"\$n"; touch -d '+1 min' '$TMP_HOME/bin/'"\$n"
SH
  chmod +x "$TMP_HOME/recipe"
  PATH="$TMP_HOME/bin:$PATH" RECIPES_LIST="$TMP_HOME/recipes.list" RECIPE_CMD="$TMP_HOME/recipe" \
    _lib ". '$DEPLOY_ROOT/post/recipes.sh' && $1"
}

@test "recipes: each listed recipe runs as install -y -f; built is changed, current is present" {
  printf '# comment\n\nalpha\nbeta\n' >"$TMP_HOME/recipes.list"
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\n' >"$TMP_HOME/bin/beta" && chmod +x "$TMP_HOME/bin/beta"
  echo beta >"$TMP_HOME/current"
  run _recipes 'step_run'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/calls")" = "$(printf 'install -y -f alpha\ninstall -y -f beta')" ]
  [[ "$output" =~ recipe\ alpha.*$TMP_HOME/bin/alpha ]]
  [[ "$output" =~ "recipe beta"\ +up\ to\ date ]]
}

@test "recipes: a failing recipe fails the step, the rest still run; none installed is a failure" {
  printf 'alpha\nbeta\ngamma\n' >"$TMP_HOME/recipes.list"
  echo alpha >"$TMP_HOME/broken"
  echo gamma >"$TMP_HOME/current"
  run _recipes 'step_run'
  [ "$status" -eq 1 ]
  [ "$(wc -l <"$TMP_HOME/calls")" -eq 3 ]
  [ -x "$TMP_HOME/bin/beta" ]
  [[ "$output" =~ "no gamma command on PATH" ]]
}

@test "recipes: a gui line runs only on graphical hosts; an unknown condition fails" {
  printf 'alpha gui\nbeta\n' >"$TMP_HOME/recipes.list"
  GUI=0 run _recipes 'step_run'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/calls")" = "install -y -f beta" ]
  [[ "$output" =~ "recipe alpha"\ +graphical\ hosts\ only ]]
  rm "$TMP_HOME/calls"
  GUI=1 run _recipes 'step_run'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/calls")" = "$(printf 'install -y -f alpha\ninstall -y -f beta')" ]
  printf 'alpha headless\n' >"$TMP_HOME/recipes.list"
  run _recipes 'step_run'
  [ "$status" -eq 1 ]
  [[ "$output" =~ "unknown condition 'headless'" ]]
}

@test "recipes: dry run runs nothing; an empty list is skipped" {
  printf 'alpha\n' >"$TMP_HOME/recipes.list"
  DRY_RUN=1 run _recipes 'step_run'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "recipe install -y -f alpha" ]]
  [ ! -e "$TMP_HOME/calls" ]
  printf '# nothing\n' >"$TMP_HOME/recipes.list"
  run _recipes 'step_run'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "recipes.list is empty" ]]
}

# --- post/repos and repo_checkout (ghq clones linked into ~/git) -------------

# _remote NAME: a bare repo at $TMP_HOME/remotes/github.com/o/NAME (default
# branch main, one commit) plus a work clone at $TMP_HOME/work/NAME for pushing.
_remote() {
  export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  local r="$TMP_HOME/remotes/github.com/o/$1" w="$TMP_HOME/work/$1"
  git init -q --bare -b main "$r"
  git clone -q "$r" "$w" 2>/dev/null
  printf '%s\n' "$1" >"$w/README"
  git -C "$w" add -A && git -C "$w" commit -q -m one && git -C "$w" push -q origin HEAD:main 2>/dev/null
}

# _push NAME: a second commit upstream.
_push() {
  local w="$TMP_HOME/work/$1"
  printf 'two\n' >>"$w/README"
  git -C "$w" commit -q -am two && git -C "$w" push -q origin HEAD:main 2>/dev/null
}

# post/repos.sh over a repos.list of the given lines, cloning from $TMP_HOME/remotes.
_repos() {
  printf '%s\n' "$@" >"$TMP_HOME/repos.list"
  REPOS_LIST="$TMP_HOME/repos.list" REPOS_URL_BASE="$TMP_HOME/remotes/" \
    _lib ". '$DEPLOY_ROOT/post/repos.sh' && step_run"
}

@test "repos: clones into ghq's layout and links ~/git/<repo>; a second run finds both" {
  _remote alpha
  run _repos 'o/alpha' '# comment'
  [ "$status" -eq 0 ]
  [ -d "$TMP_HOME/ghq/github.com/o/alpha/.git" ]
  [ "$(readlink "$TMP_HOME/git/alpha")" = "$TMP_HOME/ghq/github.com/o/alpha" ]
  run _repos 'o/alpha'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "main up to date" ]]
  [[ "$output" =~ "~/git/alpha".*"-> ~/ghq/github.com/o/alpha" ]]
}

@test "repos: fast-forwards a clean clone; local changes, another branch, unpushed commits are left" {
  _remote alpha
  _repos 'o/alpha' >/dev/null
  local c="$TMP_HOME/ghq/github.com/o/alpha"
  _push alpha
  run _repos 'o/alpha'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "o/alpha (1 new)" ]]
  [ "$(git -C "$c" rev-parse HEAD)" = "$(git -C "$TMP_HOME/work/alpha" rev-parse HEAD)" ]
  _push alpha
  printf 'mine\n' >"$c/README"
  run _repos 'o/alpha'
  [[ "$output" =~ "1 behind, local changes; not updated" ]]
  [ "$(cat "$c/README")" = "mine" ]
  git -C "$c" checkout -q -- README
  git -C "$c" switch -q -c feature
  run _repos 'o/alpha'
  [[ "$output" =~ "on feature, not main; not updated" ]]
  git -C "$c" switch -q main
  git -C "$c" commit -q --allow-empty -m local
  run _repos 'o/alpha'
  [[ "$output" =~ "diverged (1 ahead, 1 behind)" ]]
}

@test "repos: a clean clone at ~/git/<repo> moves into ghq; with local changes or another remote it stays" {
  _remote alpha
  _remote beta
  _remote gamma
  mkdir -p "$TMP_HOME/git"
  git clone -q "$TMP_HOME/remotes/github.com/o/alpha" "$TMP_HOME/git/alpha"
  git clone -q "$TMP_HOME/remotes/github.com/o/beta" "$TMP_HOME/git/beta"
  printf 'wip\n' >"$TMP_HOME/git/beta/README"
  git clone -q "$TMP_HOME/remotes/github.com/o/alpha" "$TMP_HOME/git/gamma"
  run _repos 'o/alpha' 'o/beta' 'o/gamma'
  [ "$status" -eq 0 ]
  [ "$(readlink "$TMP_HOME/git/alpha")" = "$TMP_HOME/ghq/github.com/o/alpha" ]
  [ -d "$TMP_HOME/ghq/github.com/o/alpha/.git" ]
  [[ "$output" =~ "moved to ~/ghq/github.com/o/alpha" ]]
  [ ! -L "$TMP_HOME/git/beta" ]
  [ "$(cat "$TMP_HOME/git/beta/README")" = "wip" ]
  [[ "$output" =~ "not moved into ghq: it has local changes" ]]
  [ ! -L "$TMP_HOME/git/gamma" ]
  [ -d "$TMP_HOME/ghq/github.com/o/gamma/.git" ]
  [[ "$output" =~ "~/git/gamma".*"a directory, not a link" ]]
}

@test "repos: a ~/git link to somewhere else is left alone" {
  _remote alpha
  mkdir -p "$TMP_HOME/git" "$TMP_HOME/elsewhere"
  ln -s "$TMP_HOME/elsewhere" "$TMP_HOME/git/alpha"
  run _repos 'o/alpha'
  [ "$status" -eq 0 ]
  [ "$(readlink "$TMP_HOME/git/alpha")" = "$TMP_HOME/elsewhere" ]
  [[ "$output" =~ "links to ~/elsewhere" ]]
}

@test "repos: dry run clones, moves and links nothing" {
  _remote alpha
  _remote beta
  mkdir -p "$TMP_HOME/git"
  git clone -q "$TMP_HOME/remotes/github.com/o/beta" "$TMP_HOME/git/beta"
  DRY_RUN=1 run _repos 'o/alpha' 'o/beta'
  [ "$status" -eq 0 ]
  [ ! -e "$TMP_HOME/ghq" ]
  [ ! -e "$TMP_HOME/git/alpha" ]
  [ ! -L "$TMP_HOME/git/beta" ]
  [[ "$output" =~ "move to ~/ghq/github.com/o/beta" ]]
}

# _remote_just NAME RECIPE...: like _remote, with a justfile defining RECIPEs.
_remote_just() {
  local n=$1 w
  shift
  _remote "$n"
  w="$TMP_HOME/work/$n"
  printf '%s:\n\ttrue\n' "$@" >"$w/justfile"
  git -C "$w" add justfile && git -C "$w" commit -q -m just && git -C "$w" push -q origin HEAD:main 2>/dev/null
}

# A stub just: --summary lists the justfile's recipes, others are logged to
# $TMP_HOME/just-calls; install exits $TMP_HOME/install-rc, install-check
# $TMP_HOME/check-rc (default 0).
_stub_just() {
  mkdir -p "$TMP_HOME/bin"
  cat >"$TMP_HOME/bin/just" <<SH
#!/bin/sh
if [ "\$1" = --summary ]; then grep -oE '^[a-z-]+:' justfile | tr -d : | tr '\n' ' '; exit 0; fi
echo "\$1 \${PWD##*/}" >>'$TMP_HOME/just-calls'
case \$1 in
  install) exit \$(cat '$TMP_HOME/install-rc' 2>/dev/null || echo 0) ;;
  install-check) exit \$(cat '$TMP_HOME/check-rc' 2>/dev/null || echo 0) ;;
esac
SH
  chmod +x "$TMP_HOME/bin/just"
}

_repos_i() { PATH="$TMP_HOME/bin:$PATH" REPOS_INSTALL_STATE="$TMP_HOME/installs" _repos "$@"; }

@test "repos install: runs just install on the first clone, not again until the clone moves" {
  _remote_just alpha install
  _stub_just
  run _repos_i 'o/alpha install'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/just-calls")" = "install alpha" ]
  [[ "$output" =~ "alpha install".*"first install" ]]
  [ "$(cat "$TMP_HOME/installs/github.com_o_alpha")" = "$(git -C "$TMP_HOME/work/alpha" rev-parse HEAD)" ]
  run _repos_i 'o/alpha install'
  [[ "$output" =~ "alpha install".*"at " ]]
  [ "$(wc -l <"$TMP_HOME/just-calls")" -eq 1 ]
  _push alpha
  run _repos_i 'o/alpha install'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "changed since" ]]
  [ "$(wc -l <"$TMP_HOME/just-calls")" -eq 2 ]
}

@test "repos install: a failing install-check reinstalls; a failed install fails the step and records nothing" {
  _remote_just alpha install install-check
  _stub_just
  _repos_i 'o/alpha install' >/dev/null
  echo 1 >"$TMP_HOME/check-rc"
  run _repos_i 'o/alpha install'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "install-check failed" ]]
  [ "$(grep -c '^install alpha' "$TMP_HOME/just-calls")" -eq 2 ]
  _push alpha
  echo 2 >"$TMP_HOME/install-rc"
  run _repos_i 'o/alpha install'
  [ "$status" -eq 1 ]
  [[ "$output" =~ "just install failed" ]]
  [ "$(cat "$TMP_HOME/installs/github.com_o_alpha")" != "$(git -C "$TMP_HOME/work/alpha" rev-parse HEAD)" ]
}

@test "repos install: no install recipe fails that line; unmarked lines and a branch word are not installs" {
  _remote_just alpha build
  _remote_just beta install
  _stub_just
  run _repos_i 'o/alpha install' 'o/beta main'
  [ "$status" -eq 1 ]
  [[ "$output" =~ "has no install recipe" ]]
  [ ! -e "$TMP_HOME/just-calls" ]
  [ "$(git -C "$TMP_HOME/ghq/github.com/o/beta" symbolic-ref --short HEAD)" = main ]
  DRY_RUN=1 run _repos_i 'o/beta main install'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "just install (first install)" ]]
  [ ! -e "$TMP_HOME/just-calls" ]
}

# post/nvim.sh against $TMP_HOME/remotes/github.com/o/nvim (with a lazy-lock.json),
# a stub nvim logging its arguments to $TMP_HOME/nvim-calls.
_nvim_step() {
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\necho "$*" >>"%s/nvim-calls"\n' "$TMP_HOME" >"$TMP_HOME/bin/nvim"
  chmod +x "$TMP_HOME/bin/nvim"
  PATH="$TMP_HOME/bin:$PATH" NVIM_CONFIG_URL="$TMP_HOME/remotes/github.com/o/nvim" \
    NVIM_RESTORE_STAMP="$TMP_HOME/stamp" _lib ". '$DEPLOY_ROOT/post/nvim.sh' && step_run"
}

_nvim_remote() {
  _remote nvim
  printf '{"lazy.nvim": "1"}\n' >"$TMP_HOME/work/nvim/lazy-lock.json"
  git -C "$TMP_HOME/work/nvim" add -A && git -C "$TMP_HOME/work/nvim" commit -q -m lock &&
    git -C "$TMP_HOME/work/nvim" push -q origin HEAD:main 2>/dev/null
}

@test "nvim: an old copy is backed up, the config cloned, plugins restored and cleaned once" {
  _nvim_remote
  mkdir -p "$TMP_HOME/.config/nvim" && echo old >"$TMP_HOME/.config/nvim/init.vim"
  run _nvim_step
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/.shell-backup/test/.config/nvim/init.vim")" = old ]
  [ -f "$TMP_HOME/.config/nvim/lazy-lock.json" ]
  [ "$(cat "$TMP_HOME/nvim-calls")" = "--headless +Lazy! restore +Lazy! clean +qa" ]
  run _nvim_step
  [ "$status" -eq 0 ]
  [[ "$output" =~ "lazy-lock.json restored" ]]
  [ "$(wc -l <"$TMP_HOME/nvim-calls")" -eq 1 ]
}

@test "nvim: a lock file that moved restores again; a clone of another repo is backed up" {
  _nvim_remote
  _nvim_step >/dev/null
  printf '{"lazy.nvim": "2"}\n' >"$TMP_HOME/work/nvim/lazy-lock.json"
  git -C "$TMP_HOME/work/nvim" commit -q -am lock2 && git -C "$TMP_HOME/work/nvim" push -q origin HEAD:main 2>/dev/null
  run _nvim_step
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$TMP_HOME/nvim-calls")" -eq 2 ]
  git -C "$TMP_HOME/.config/nvim" remote set-url origin https://example.com/other/nvim
  run _nvim_step
  [ "$status" -eq 0 ]
  [ -d "$TMP_HOME/.shell-backup/test/.config/nvim/.git" ]
  [ "$(git -C "$TMP_HOME/.config/nvim" remote get-url origin)" = "$TMP_HOME/remotes/github.com/o/nvim" ]
}

@test "nvim: dry run moves, clones and runs nothing" {
  _nvim_remote
  mkdir -p "$TMP_HOME/.config/nvim" && echo old >"$TMP_HOME/.config/nvim/init.vim"
  DRY_RUN=1 run _nvim_step
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/.config/nvim/init.vim")" = old ]
  [ ! -e "$TMP_HOME/nvim-calls" ]
  [[ "$output" =~ "back up, then clone" ]]
}

@test "repo_url_key: ssh, scp-style and https URLs name the same repo" {
  run _lib 'for u in git@github.com:o/r.git git@github.com:o/r ssh://git@github.com/o/r https://github.com/o/r.git https://github.com/o/r/; do repo_url_key "$u"; done'
  [ "$status" -eq 0 ]
  [ "$(sort -u <<<"$output")" = "github.com/o/r" ]
}

# --- steps/81-toolsets --------------------------------------------------------------

# 81-toolsets.sh over lists in $TMP_HOME/ts with stub cargo, go, uv, pnpm (and
# cargo-binstall when BINSTALL=1). Each stub logs its install calls to
# $TMP_HOME/calls and reports as installed what $TMP_HOME/have-<tool> lists;
# an install of a name in $TMP_HOME/broken fails.
_toolsets() {
  local b=$TMP_HOME/tsbin
  mkdir -p "$b" "$TMP_HOME/ts"
  cat >"$b/cargo" <<SH
#!/bin/sh
case "\$1 \$2" in
  "install --list") while read -r c; do echo "\$c v1.0.0:"; echo "    \$c"; done <'$TMP_HOME/have-cargo' 2>/dev/null; exit 0 ;;
esac
echo "cargo \$*" >>'$TMP_HOME/calls'; for a; do last=\$a; done
grep -qx "\$last" '$TMP_HOME/broken' 2>/dev/null && exit 1; exit 0
SH
  cat >"$b/go" <<SH
#!/bin/sh
[ "\$1" = env ] && { echo '$TMP_HOME/gopath'; exit 0; }
echo "go \$*" >>'$TMP_HOME/calls'; exit 0
SH
  cat >"$b/uv" <<SH
#!/bin/sh
[ "\$1 \$2" = "tool list" ] && { while read -r t; do echo "\$t v1"; echo "- \$t"; done <'$TMP_HOME/have-uv' 2>/dev/null; exit 0; }
echo "uv \$*" >>'$TMP_HOME/calls'; for a; do last=\$a; done
case " \$* " in *" --force "*) exit 0 ;; esac
clash=\$(awk -F'\t' -v t="\$last" '\$1 == t { print \$2 }' '$TMP_HOME/clash' 2>/dev/null)
[ -n "\$clash" ] && { echo "error: Executables already exist: \$clash (use \\\`--force\\\` to overwrite)"; exit 2; }
exit 0
SH
  cat >"$b/pipx" <<SH
#!/bin/sh
[ "\${PIPX_BROKEN:-0}" = 1 ] && exit 127
[ "\$1" = --version ] && { echo 1.4.3; exit 0; }
echo "pipx \$*" >>'$TMP_HOME/calls'; exit 0
SH
  cat >"$b/pnpm" <<SH
#!/bin/sh
[ "\$1" = ls ] && { printf '[{"dependencies":{'; sep=; while read -r p; do printf '%s"%s":{}' "\$sep" "\$p"; sep=,; done <'$TMP_HOME/have-pnpm' 2>/dev/null; printf '}}]'; exit 0; }
echo "pnpm \$*" >>'$TMP_HOME/calls'; exit 0
SH
  [ "${BINSTALL:-0}" = 1 ] && printf '#!/bin/sh\n' >"$b/cargo-binstall"
  chmod +x "$b"/*
  PATH="$b:/usr/bin:/bin" TOOLSETS_DIR="$TMP_HOME/ts" _lib ". '$DEPLOY_ROOT/steps/81-toolsets.sh' && step_run"
}

_ts_lists() {
  printf '# header\nalpha\talpha\t-\nbeta\tbeta,bx\thttps://example.com/beta\n' >"$TMP_HOME/ts/cargo.list"
  printf 'gtool\texample.com/g/cmd/gtool\n' >"$TMP_HOME/ts/go.list"
  printf 'ut\t-\nbeets\tpylast,flask\n' >"$TMP_HOME/ts/uv.list"
  printf '@scope/pk\nplain\n' >"$TMP_HOME/ts/pnpm.list"
}

@test "toolsets: installs what is missing, with the right command per kind; present ones are counted" {
  mkdir -p "$TMP_HOME/ts"
  _ts_lists
  echo alpha >"$TMP_HOME/have-cargo"
  echo ut >"$TMP_HOME/have-uv"
  echo plain >"$TMP_HOME/have-pnpm"
  run _toolsets
  [ "$status" -eq 0 ]
  grep -qx "cargo install --locked --git https://example.com/beta beta" "$TMP_HOME/calls"
  grep -qx "go install example.com/g/cmd/gtool@latest" "$TMP_HOME/calls"
  grep -qx "uv tool install --with pylast --with flask beets" "$TMP_HOME/calls"
  grep -qx "pnpm add -g @scope/pk" "$TMP_HOME/calls"
  [ "$(wc -l <"$TMP_HOME/calls")" -eq 4 ]
  [[ "$output" =~ "cargo".*"1 of 2 already here" ]]
  [[ "$output" =~ "pnpm".*"1 of 2 already here" ]]
}

@test "toolsets: cargo-binstall is used when installed; a failure is reported and the rest still run" {
  mkdir -p "$TMP_HOME/ts"
  _ts_lists
  echo alpha >"$TMP_HOME/broken"
  BINSTALL=1 run _toolsets
  [ "$status" -eq 1 ]
  grep -qx "cargo binstall --no-confirm --locked alpha" "$TMP_HOME/calls"
  # A git row compiles with cargo: binstall's fallback drops --git.
  grep -qx "cargo install --locked --git https://example.com/beta beta" "$TMP_HOME/calls"
  grep -q "^pnpm add -g plain" "$TMP_HOME/calls"
  [[ "$output" =~ "cargo".*"1 of 2 failed" ]]
}

@test "toolsets: dry run installs nothing; no lists is skipped" {
  run _toolsets
  [ "$status" -eq 0 ]
  [[ "$output" =~ "bin/tools-snapshot writes them" ]]
  _ts_lists
  DRY_RUN=1 run _toolsets
  [ "$status" -eq 0 ]
  [ ! -e "$TMP_HOME/calls" ]
  [[ "$output" =~ "go install example.com/g/cmd/gtool@latest" ]]
}

@test "toolsets: uv takes over executables a pipx venv or pip --user stub left, with --force" {
  mkdir -p "$TMP_HOME/ts" "$TMP_HOME/ubin" "$TMP_HOME/pipx/venvs/ut/bin"
  printf 'ut\t-\n' >"$TMP_HOME/ts/uv.list"
  ln -s "$TMP_HOME/pipx/venvs/ut/bin/ut" "$TMP_HOME/ubin/ut"
  printf '#!/usr/bin/python3\nimport re\nimport sys\nfrom ut.cli import main\nif __name__ == "__main__":\n    sys.exit(main())\n' >"$TMP_HOME/ubin/ut2"
  printf 'ut\tut, ut2\n' >"$TMP_HOME/clash"
  UV_TOOL_BIN_DIR="$TMP_HOME/ubin" run _toolsets
  [ "$status" -eq 0 ]
  grep -qx "pipx uninstall ut" "$TMP_HOME/calls"
  grep -qx "uv tool install --force ut" "$TMP_HOME/calls"
  [[ "$output" =~ "replaced the pipx/pip copy" ]]
}

@test "toolsets: uv keeps a clashing executable it cannot tell came from pipx or pip" {
  mkdir -p "$TMP_HOME/ts" "$TMP_HOME/ubin"
  printf 'ut\t-\n' >"$TMP_HOME/ts/uv.list"
  printf '#!/bin/sh\necho mine\n' >"$TMP_HOME/ubin/ut"
  printf 'ut\tut\n' >"$TMP_HOME/clash"
  UV_TOOL_BIN_DIR="$TMP_HOME/ubin" run _toolsets
  [ "$status" -eq 1 ]
  ! grep -q -- "--force" "$TMP_HOME/calls"
  ! grep -q "^pipx" "$TMP_HOME/calls"
  [[ "$output" =~ "uv".*"1 of 1 failed" ]]
}

@test "toolsets: luarocks and gems that are missing are installed for the user" {
  mkdir -p "$TMP_HOME/ts" "$TMP_HOME/tsbin"
  printf '# h\nbusted\nluv\n' >"$TMP_HOME/ts/luarocks.list"
  printf 'colorls\nlolcat\n' >"$TMP_HOME/ts/gem.list"
  printf '#!/bin/sh\ncase "$*" in *list*) printf "luv\\t1\\tinstalled\\t/x\\n"; exit;; esac\necho "luarocks $*" >>"%s/calls"; cat >/dev/null\n' "$TMP_HOME" >"$TMP_HOME/tsbin/luarocks"
  printf '#!/bin/sh\n[ "$1" = list ] && { echo lolcat; exit; }\necho "gem $*" >>"%s/calls"\n' "$TMP_HOME" >"$TMP_HOME/tsbin/gem"
  run _toolsets
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/calls")" = "$(printf 'luarocks --lua-version 5.1 install --local busted\ngem install --user-install --no-document colorls')" ]
}

@test "toolsets: a regular step of the full tier, without sudo" {
  grep -qx "STEP_TIERS='full'" "$DEPLOY_ROOT/steps/81-toolsets.sh"
  ! _lib '. "$DEPLOY_ROOT/steps/81-toolsets.sh"; [ "${STEP_SUDO:-0}" = 1 ]'
}

@test "tools: fzf comes from Go and is not fetched a second time on --upgrade; without Go, the release" {
  mkdir -p "$TMP_HOME/bin"
  local run_it="UPGRADE=1; DRY_RUN=0; have=; has() { [ \"\$1\" = fzf ] && { [ -n \"\$have\" ]; return; }; [ \"\$1\" = go ] && [ -n \"\$withgo\" ]; }
    ui_run() { shift; \"\$@\"; }; ui_skipped() { :; }; _install_go() { have=1; echo \"go \$1\"; }; gh_install() { have=1; echo \"gh \$3\"; }
    manifest_rows() { grep '^fzf' '$DEPLOY_ROOT/manifest/packages.tsv' | tr -s '\\t'; }; step_run"
  run _tools "withgo=1; $run_it"
  [ "$output" = "go github.com/junegunn/fzf" ]
  run _tools "withgo=; $run_it"
  [ "$output" = "gh junegunn/fzf" ]
}

# --- steps/82-apps --------------------------------------------------------------

# 82-apps.sh over lists in $TMP_HOME/ts with stub snap and flatpak, as_root
# unprivileged; installs are logged to $TMP_HOME/calls.
_apps() {
  local b=$TMP_HOME/appbin
  mkdir -p "$b" "$TMP_HOME/ts"
  printf '#!/bin/sh\n[ "$1" = list ] && { printf "Name Version\\nfirefox 1\\n"; exit; }\necho "snap $*" >>"%s/calls"; cat >/dev/null\n' "$TMP_HOME" >"$b/snap"
  printf '#!/bin/sh\n[ "$1" = list ] && { echo org.here.App; exit; }\necho "flatpak $*" >>"%s/calls"\n' "$TMP_HOME" >"$b/flatpak"
  chmod +x "$b"/*
  printf '# h\nfirefox\t-\npowershell\t--classic\nvidcutter\t-\n' >"$TMP_HOME/ts/snap.list"
  printf 'org.here.App\tflathub\norg.new.App\tflathub\norg.two.App\tflathub\norg.odd.App\tnowhere\n' >"$TMP_HOME/ts/flatpak.list"
  PATH="$b:/usr/bin:/bin" TOOLSETS_DIR="$TMP_HOME/ts" _lib "GUI=${APPS_GUI:-1}; is_wsl() { return 1; }; as_root() { \"\$@\"; }; . '$DEPLOY_ROOT/steps/82-apps.sh' && step_run"
}

@test "apps step: installs the missing snaps and flatpaks, adding a remote once; an unknown remote fails" {
  run _apps
  [ "$status" -eq 1 ]
  [ "$(cat "$TMP_HOME/calls")" = "$(printf '%s\n' \
    'snap install --classic powershell' 'snap install vidcutter' \
    'flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo' \
    'flatpak install --system --noninteractive -y flathub org.new.App' \
    'flatpak install --system --noninteractive -y flathub org.two.App')" ]
  [[ "$output" =~ "no URL known for the remote nowhere" ]]
}

@test "apps step: dry run installs nothing; skipped without a graphical session" {
  DRY_RUN=1 run _apps
  [ ! -e "$TMP_HOME/calls" ]
  [[ "$output" =~ "snap install vidcutter" ]]
  APPS_GUI=0 run _apps
  [ "$status" -eq 0 ]
  [[ "$output" =~ "no graphical session" ]]
  [ ! -e "$TMP_HOME/calls" ]
}

@test "apps step: every remote flatpak.list names has a URL" {
  local r
  for r in $(grep -v '^#' "$PROVISION_ROOT/manifest/toolsets/flatpak.list" | cut -f2 | sort -u); do
    run _lib ". '$DEPLOY_ROOT/steps/82-apps.sh' && _apps_remote_url $r"
    [ "$status" -eq 0 ]
  done
}

# --- stash post-step (fstab automount) ------------------------------------------

# post/stash.sh with as_root unprivileged, systemctl/findmnt stubbed (calls
# logged to $TMP_HOME/calls), and fstab, credentials and mount point in the sandbox.
_stash() {
  STASH_SHARE=//nas.example/share STASH_FSTAB="$TMP_HOME/fstab" STASH_CREDS="$TMP_HOME/creds/stash" STASH_MOUNT="$TMP_HOME/mnt" \
    STASH_SHARE_USER=me _lib ". '$DEPLOY_ROOT/post/stash.sh' && as_root() { \"\$@\"; } &&
      systemctl() { echo \"systemctl \$*\" >>'$TMP_HOME/calls'; [ \"\$1\" != is-active ]; } &&
      findmnt() { return 1; } && $1"
}

# stash_app with a stub install script and recipe command, both logging to $TMP_HOME/calls.
_stash_app() {
  mkdir -p "$TMP_HOME/s"
  printf '#!/bin/sh\necho "recipe $*" >>"%s/calls"; exit ${RECIPE_RC:-0}\n' "$TMP_HOME" >"$TMP_HOME/s/recipe"
  printf '#!/bin/sh\necho install >>"%s/calls"\n' "$TMP_HOME" >"$TMP_HOME/s/install"
  chmod +x "$TMP_HOME/s/recipe" "$TMP_HOME/s/install"
  RECIPE_CMD="$TMP_HOME/s/recipe" STASH_APP_INSTALL="${APP:-$TMP_HOME/s/install}" _stash "$1"
}

@test "stash app: builds the binary, then runs ~/.stash/scripts/install; a failed build stops there" {
  run _stash_app 'stash_app'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/calls")" = "$(printf 'recipe install -y -f stash\ninstall')" ]
  rm "$TMP_HOME/calls"
  RECIPE_RC=1 run _stash_app 'stash_app'
  [ "$status" -eq 1 ]
  [ "$(cat "$TMP_HOME/calls")" = "recipe install -y -f stash" ]
}

@test "stash app: dry run runs nothing; without the dotfiles' script it is skipped" {
  DRY_RUN=1 run _stash_app 'stash_app'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "recipe install -y -f stash, then" ]]
  [ ! -e "$TMP_HOME/calls" ]
  APP="$TMP_HOME/nope" run _stash_app 'stash_app'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "the dotfiles carry it" ]]
  [ ! -e "$TMP_HOME/calls" ]
}

@test "stash: skipped unless asked for with --with stash" {
  WITH=dotfiles run _stash 'step_run'
  [ "$status" -eq 0 ]
  [[ "$output" =~ "opt-in" ]]
  [ ! -e "$TMP_HOME/fstab" ]
}

@test "stash: credentials written once, root-only mode, password not echoed" {
  STASH_PASSWORD=pw1 run _stash 'stash_credentials'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/creds/stash")" = $'username=me\npassword=pw1' ]
  [ "$(stat -c %a "$TMP_HOME/creds/stash")" = 600 ]
  [[ "$output" != *pw1* ]]
  STASH_PASSWORD=pw2 run _stash 'stash_credentials'
  [[ "$output" =~ "present" ]]
  grep -q '^password=pw1$' "$TMP_HOME/creds/stash"
}

@test "stash: fstab gets one automount line; a different entry is left alone" {
  printf 'UUID=x / ext4 defaults 0 1\n' >"$TMP_HOME/fstab"
  DRY_RUN=1 run _stash 'stash_fstab'
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$TMP_HOME/fstab")" -eq 1 ]
  run _stash 'stash_fstab'
  [ "$status" -eq 0 ]
  run grep -c "^//nas.example/share $TMP_HOME/mnt cifs credentials=$TMP_HOME/creds/stash,uid=$(id -u),gid=$(id -g),vers=3.1.1,_netdev,nofail,x-systemd.automount,x-systemd.mount-timeout=10 0 0$" "$TMP_HOME/fstab"
  [ "$output" = 1 ]
  run _stash 'stash_fstab'
  [[ "$output" =~ "present" ]]
  [ "$(grep -c cifs "$TMP_HOME/fstab")" -eq 1 ]
  printf '//nas/other %s cifs guest 0 0\n' "$TMP_HOME/mnt" >"$TMP_HOME/fstab"
  run _stash 'stash_fstab'
  [ "$status" -eq 1 ]
  [[ "$output" =~ "left alone" ]]
}

@test "stash: mount point made, units reloaded, automount started" {
  run _stash 'stash_activate'
  [ "$status" -eq 0 ]
  [ -d "$TMP_HOME/mnt" ]
  grep -q '^systemctl daemon-reload$' "$TMP_HOME/calls"
  grep -q "^systemctl start $(systemd-escape -p --suffix=automount "$TMP_HOME/mnt")$" "$TMP_HOME/calls"
}

# --- migrate post-step -------------------------------------------------------

# Old home at $TMP_HOME/old, list at $TMP_HOME/list; the sandboxed HOME is
# $TMP_HOME itself.
_migrate() {
  MIGRATE_FROM="${MIGRATE_FROM-$TMP_HOME/old}" MIGRATE_LIST="$TMP_HOME/list" WITH="${WITH:-migrate}" \
    DEPLOY_WSL="${DEPLOY_WSL:-0}" _lib ". '$DEPLOY_ROOT/post/migrate.sh' && step_run; rc=\$?
      printf 'changed=%s present=%s skipped=%s failed=%s planned=%s\n' \
        \${#SUM_CHANGED[@]} \${#SUM_PRESENT[@]} \${#SUM_SKIPPED[@]} \${#SUM_FAILED[@]} \${#SUM_PLANNED[@]}
      exit \$rc"
}

# gpgconf is a stub: gpg-agent's socket does not depend on a sandboxed HOME, so
# the real one would stop the user's agent, and a few times in a row leave its
# systemd unit failed (start limit).
_migrate_fixture() {
  mkdir -p "$TMP_HOME/stubs"
  printf '#!/bin/sh\necho "$*" >>"%s/gpgconf.log"\n' "$TMP_HOME" >"$TMP_HOME/stubs/gpgconf"
  chmod +x "$TMP_HOME/stubs/gpgconf"
  export PATH="$TMP_HOME/stubs:$PATH"
  mkdir -p "$TMP_HOME/old/.gnupg" "$TMP_HOME/old/Music/a" "$TMP_HOME/old/.config/gh"
  echo key >"$TMP_HOME/old/.gnupg/k"
  echo song >"$TMP_HOME/old/Music/a/s.mp3"
  echo tok >"$TMP_HOME/old/.config/gh/hosts.yml"
  echo secret >"$TMP_HOME/old/.secrets"
  cat >"$TMP_HOME/list" <<'EOL'
# comment
.gnupg		once	private
.config/gh	once	private
.secrets	once	private
Music		sync	native
Absent		sync
EOL
}

@test "migrate .claude.json: missing settings and MCP servers are added, nothing here is overwritten" {
  _migrate_fixture
  printf '{"editorMode":"vim","hasCompletedOnboarding":true,"userID":"old","projects":{"/old":{}},"mcpServers":{"a":{"command":"x","env":{"TOKEN":"s3cret"}},"b":{"command":"y"}}}\n' >"$TMP_HOME/old/.claude.json"
  printf '{"userID":"new","editorMode":"normal","mcpServers":{"b":{"command":"mine"}}}\n' >"$TMP_HOME/.claude.json"
  run _migrate
  [ "$status" -eq 0 ]
  [[ "$output" =~ "added 1 setting(s), 1 MCP server(s): a" ]]
  [[ "$output" != *s3cret* ]]
  run python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["userID"], d["editorMode"], d["hasCompletedOnboarding"], d["mcpServers"]["b"]["command"], d["mcpServers"]["a"]["env"]["TOKEN"], "projects" in d)' "$TMP_HOME/.claude.json"
  [ "$output" = "new normal True mine s3cret False" ]
  [ "$(stat -c %a "$TMP_HOME/.claude.json")" = 600 ]
  run _migrate
  [[ "$output" =~ "preferences and MCP servers already here" ]]
}

@test "migrate .claude.json: created when missing here; a dry run writes nothing; no source file is skipped" {
  _migrate_fixture
  printf '{"editorMode":"vim","mcpServers":{"a":{"command":"x"}}}\n' >"$TMP_HOME/old/.claude.json"
  DRY_RUN=1 run _migrate
  [[ "$output" =~ "would add 1 setting(s), 1 MCP server(s): a" ]]
  [ ! -e "$TMP_HOME/.claude.json" ]
  run _migrate
  [ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["editorMode"])' "$TMP_HOME/.claude.json")" = vim ]
  rm "$TMP_HOME/old/.claude.json"
  run _migrate
  [[ "$output" =~ ".claude.json".*"not on the source" ]]
}

@test "migrate .claude/settings.json: missing keys are added; hooks, autoMode and keys set here are kept" {
  _migrate_fixture
  mkdir -p "$TMP_HOME/old/.claude" "$TMP_HOME/.claude"
  printf '{"editorMode":"vim","tui":"fullscreen","permissions":{"allow":["Bash(ls:*)"]},"hooks":{"Stop":[1]},"autoMode":{"environment":["old repo"]},"theme":"light"}\n' >"$TMP_HOME/old/.claude/settings.json"
  printf '{"hooks":{"Stop":[2]},"theme":"dark"}\n' >"$TMP_HOME/.claude/settings.json"
  run _migrate
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [[ "$output" =~ "added editorMode, tui, permissions" ]]
  run python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["editorMode"], d["tui"], d["permissions"]["allow"][0], d["hooks"]["Stop"][0], d["theme"], "autoMode" in d)' "$TMP_HOME/.claude/settings.json"
  [ "$output" = "vim fullscreen Bash(ls:*) 2 dark False" ]
  run _migrate
  [[ "$output" =~ "settings already here" ]]
}

@test "migrate .claude/settings.json: created when missing here; a dry run writes nothing; no source file is skipped" {
  _migrate_fixture
  mkdir -p "$TMP_HOME/old/.claude"
  printf '{"editorMode":"vim"}\n' >"$TMP_HOME/old/.claude/settings.json"
  DRY_RUN=1 run _migrate
  [[ "$output" =~ "would add editorMode" ]]
  [ ! -e "$TMP_HOME/.claude/settings.json" ]
  run _migrate
  [ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["editorMode"])' "$TMP_HOME/.claude/settings.json")" = vim ]
  rm "$TMP_HOME/old/.claude/settings.json"
  run _migrate
  [[ "$output" =~ ".claude/settings.json".*"not on the source" ]]
}

@test "migrate: copies files and dirs, applies private, skips what the source lacks" {
  _migrate_fixture
  run _migrate
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/.gnupg/k")" = key ]
  [ "$(cat "$TMP_HOME/.config/gh/hosts.yml")" = tok ]
  [ "$(cat "$TMP_HOME/.secrets")" = secret ]
  [ "$(cat "$TMP_HOME/Music/a/s.mp3")" = song ]
  [ "$(stat -c %a "$TMP_HOME/.gnupg")" = 700 ]
  [ "$(stat -c %a "$TMP_HOME/.secrets")" = 600 ]
  [ "$(cat "$TMP_HOME/gpgconf.log")" = "--kill gpg-agent" ]
  [[ "${lines[-1]}" == "changed=4 present=0 skipped=3 failed=0 planned=0" ]]
}

@test "migrate: re-run never overwrites once paths; sync adds and updates without deleting" {
  _migrate_fixture
  run _migrate
  echo mine >"$TMP_HOME/.gnupg/k"
  echo local >"$TMP_HOME/Music/local.mp3"
  echo new >"$TMP_HOME/old/Music/new.mp3"
  echo key2 >"$TMP_HOME/old/.gnupg/k"
  run _migrate
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/.gnupg/k")" = mine ]
  [ -f "$TMP_HOME/Music/new.mp3" ]
  [ -f "$TMP_HOME/Music/local.mp3" ]
  [[ "${lines[-1]}" == "changed=1 present=3 skipped=3 failed=0 planned=0" ]]
  # The source is untouched.
  [ ! -e "$TMP_HOME/old/Music/local.mp3" ]
}

@test "migrate: remote source probes and copies over ssh, quoting paths with spaces" {
  _migrate_fixture
  mkdir -p "$TMP_HOME/old/My Docs" "$TMP_HOME/bin"
  echo hi >"$TMP_HOME/old/My Docs/n.txt"
  printf 'My Docs\tsync\n' >>"$TMP_HOME/list"
  # Stand-in for ssh: drop options and the host, then run the remote command
  # line in the "remote" home ($TMP_HOME/old), as sshd would via a shell.
  cat >"$TMP_HOME/bin/ssh" <<EOS
#!/usr/bin/env bash
while [[ \$1 == -* ]]; do case \$1 in -o | -l | -p) shift ;; esac; shift; done
shift
cd '$TMP_HOME/old' && HOME='$TMP_HOME/old' exec sh -c "\$*"
EOS
  chmod +x "$TMP_HOME/bin/ssh"
  PATH="$TMP_HOME/bin:$PATH" MIGRATE_FROM=olduser@oldbox run _migrate
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/My Docs/n.txt")" = hi ]
  [ "$(cat "$TMP_HOME/.gnupg/k")" = key ]
  [[ "${lines[-1]}" == "changed=5 present=1 skipped=3 failed=0 planned=0" ]]
}

@test "migrate: native paths are skipped under WSL" {
  _migrate_fixture
  DEPLOY_WSL=1 run _migrate
  [ "$status" -eq 0 ]
  [ ! -e "$TMP_HOME/Music" ]
  [ -f "$TMP_HOME/.gnupg/k" ]
}

@test "migrate: dry run copies nothing" {
  _migrate_fixture
  DRY_RUN=1 run _migrate
  [ "$status" -eq 0 ]
  [ ! -e "$TMP_HOME/.gnupg" ]
  [ ! -e "$TMP_HOME/gpgconf.log" ]
  [[ "${lines[-1]}" == "changed=0 present=0 skipped=3 failed=0 planned=4" ]]
}

@test "migrate: needs --from when asked for by name, skips quietly under --post" {
  _migrate_fixture
  MIGRATE_FROM='' run _migrate
  [ "$status" -eq 1 ]
  [[ "$output" =~ "--from" ]]
  MIGRATE_FROM='' WITH=dotfiles run _migrate
  [ "$status" -eq 0 ]
}

@test "migrate: rejects absolute, home-relative and parent paths in the list" {
  mkdir -p "$TMP_HOME/old"
  printf '/etc\tonce\n~/x\tonce\na/../../b\tsync\n.x\tsometimes\n' >"$TMP_HOME/list"
  run _migrate
  [[ "${lines[-1]}" == "changed=0 present=0 skipped=1 failed=4 planned=0" ]]
}

# --- ui -----------------------------------------------------------------------

@test "ui_run: records success, failure, and dry-run plans in the summary" {
  run _lib 'ui_run ok true; ui_run bad false; DRY_RUN=1; ui_run later touch x
    printf "%s %s %s\n" "${#SUM_CHANGED[@]}" "${#SUM_FAILED[@]}" "${#SUM_PLANNED[@]}"'
  [ "${lines[-1]}" = "1 1 1" ]
  [ ! -e x ]
}

# --- CLI ----------------------------------------------------------------------

@test "deploy --help exits 0" {
  run "$DEPLOY_ROOT/deploy" --help
  [ "$status" -eq 0 ]
  [[ "$output" =~ "Usage: deploy" ]]
}

_gsettings_fixture() {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/gs"
  # values in $TMP_HOME/gs/SCHEMA.KEY; a schema exists when $TMP_HOME/gs/SCHEMA.schema does
  cat >"$TMP_HOME/bin/gsettings" <<EOS
#!/bin/sh
d="$TMP_HOME/gs"
echo "\$*" >>"\$d/log"
case \$1 in
  list-keys) [ -e "\$d/\$2.schema" ] ;;
  get) cat "\$d/\$2.\$3" 2>/dev/null || echo "['<Super>period']" ;;
  set) printf '%s\\n' "\$4" >"\$d/\$2.\$3" ;;
esac
EOS
  chmod +x "$TMP_HOME/bin/gsettings"
  touch "$TMP_HOME/gs/org.example.a.schema"
  printf '# comment\norg.example.a\thotkey\t@as []\twhy\norg.example.missing\tkey\ttrue\twhy\n' >"$TMP_HOME/gs.tsv"
  GS_GO="GUI=1; SHELL_WSL=0; DEPLOY_WSL=0; export DBUS_SESSION_BUS_ADDRESS=unix:path=/x GSETTINGS_MANIFEST='$TMP_HOME/gs.tsv' PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/77-gsettings.sh' && step_run"
}

@test "gsettings step: skipped without a graphical session or a session bus" {
  _gsettings_fixture
  run _lib "GUI=0; SHELL_WSL=0; DEPLOY_WSL=0; . '$DEPLOY_ROOT/steps/77-gsettings.sh' && step_run"
  [[ "$output" =~ "no graphical session" ]]
  run _lib "GUI=1; SHELL_WSL=0; DEPLOY_WSL=0; unset DBUS_SESSION_BUS_ADDRESS; export XDG_RUNTIME_DIR='$TMP_HOME/run' PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/77-gsettings.sh' && step_run"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "no session bus" ]]
  [ ! -e "$TMP_HOME/gs/log" ]
}

@test "gsettings step: sets a differing value, skips a missing schema; second run changes nothing" {
  _gsettings_fixture
  run _lib "$GS_GO"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ "$(cat "$TMP_HOME/gs/org.example.a.hotkey")" = "@as []" ]
  [[ "$output" =~ "org.example.missing key".*"schema not installed" ]]
  ! grep -q 'set org.example.missing' "$TMP_HOME/gs/log"
  run _lib "$GS_GO"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^set ' "$TMP_HOME/gs/log")" -eq 1 ]
}

@test "gsettings step: a dry run plans the change and sets nothing" {
  _gsettings_fixture
  run _lib "DRY_RUN=1; $GS_GO"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "org.example.a hotkey" ]]
  ! grep -q '^set ' "$TMP_HOME/gs/log"
}

@test "gsettings manifest: the IBus emoji picker keeps off i3's \$mod+; and \$mod+." {
  grep -qP '^org\.freedesktop\.ibus\.panel\.emoji\thotkey\t@as \[\]\t' "$DEPLOY_ROOT/manifest/gsettings.tsv"
  run awk -F'\t' '!/^#/ && NF && NF < 4' "$DEPLOY_ROOT/manifest/gsettings.tsv"
  [ -z "$output" ]
}

# A stub for desktop-theme, and for git: `fetch` logs, `checkout` lays down an
# installer that writes the theme into its -d directory.
_theme_fixture() {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/.config/qt6ct"
  cat >"$TMP_HOME/bin/git" <<EOS
#!/bin/sh
echo "\$*" >>"$TMP_HOME/git.log"
[ "\$3" = checkout ] || exit 0
mkdir -p "\$2/themes"
cat >"\$2/themes/install.sh" <<'EOI'
echo "\$*" >"$TMP_HOME/install.log"
[ -e "$TMP_HOME/break" ] && exit 1
for v in 2.0/gtkrc 3.0/gtk.css 4.0/gtk.css; do
  f=\$2/Tokyonight-Dark-Storm/gtk-\$v
  mkdir -p "\${f%/*}" && echo x >"\$f"
done
EOI
EOS
  printf '#!/bin/sh\n' >"$TMP_HOME/bin/sassc"
  printf '#!/bin/sh\necho "$1" >>"%s/switch.log"\nln -s "%s/.themes/Tokyonight-Dark-Storm" "%s/.themes/Current"\n' \
    "$TMP_HOME" "$TMP_HOME" "$TMP_HOME" >"$TMP_HOME/bin/desktop-theme"
  chmod +x "$TMP_HOME/bin/"*
  printf '[Appearance]\nstyle=fusion\ncustom_palette=true\n\n[SettingsWindow]\ngeometry=@ByteArray(\\x1\\xd9 & = keep)\n' \
    >"$TMP_HOME/.config/qt6ct/qt6ct.conf"
  TH_PRE="GUI=1; SHELL_WSL=0; DEPLOY_WSL=0; export THEME_SWITCH='$TMP_HOME/bin/desktop-theme' PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/77-theme.sh'"
  TH_GO="$TH_PRE && step_run"
}

@test "theme step: skipped without a graphical session" {
  run _lib "GUI=0; SHELL_WSL=0; DEPLOY_WSL=0; . '$DEPLOY_ROOT/steps/77-theme.sh' && step_run"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "no graphical session" ]]
  [ ! -e "$TMP_HOME/.gtkrc-2.0" ]
}

@test "theme step: builds the pinned theme and sets only its keys; second run changes nothing" {
  _theme_fixture
  run _lib "$TH_GO"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -qE 'fetch -q --depth 1 https://\S+ [0-9a-f]{40}$' "$TMP_HOME/git.log"
  [ "$(cat "$TMP_HOME/install.log")" = "-d $TMP_HOME/.themes -c dark --tweaks storm" ]
  local qt="$TMP_HOME/.config/qt6ct/qt6ct.conf"
  grep -qx 'style=kvantum' "$qt"
  grep -qx 'icon_theme=breeze-dark' "$qt"
  [ "$(grep -c '^style=' "$qt")" -eq 1 ]
  [ "$(grep -c '^\[Appearance\]' "$qt")" -eq 1 ]
  grep -qxF 'geometry=@ByteArray(\x1\xd9 & = keep)' "$qt"
  # icon_theme was added inside [Appearance], not after the next section
  [ "$(grep -n '^icon_theme=' "$qt" | cut -d: -f1)" -lt "$(grep -n '^\[SettingsWindow\]' "$qt" | cut -d: -f1)" ]
  [ "$(head -n 1 "$TMP_HOME/.gtkrc-2.0")" = 'gtk-theme-name="Current"' ]
  grep -qx 'style=fusion' "$TMP_HOME/.shell-backup/test/.config/qt6ct/qt6ct.conf"
  local before; before=$(cat "$qt" "$TMP_HOME/.gtkrc-2.0" "$TMP_HOME/.config/kdeglobals" | md5sum)
  rm "$TMP_HOME/git.log"
  run _lib "$TH_GO; echo \"changed=\${#SUM_CHANGED[@]}\""
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "changed=0" ] || { printf '%s\n' "$output"; false; }
  [ ! -e "$TMP_HOME/git.log" ]
  [ "$(cat "$TMP_HOME/switch.log")" = tokyonight-storm ]
  [ "$(cat "$qt" "$TMP_HOME/.gtkrc-2.0" "$TMP_HOME/.config/kdeglobals" | md5sum)" = "$before" ]
}

@test "theme step: a dry run plans and writes nothing" {
  _theme_fixture
  DRY_RUN=1 run _lib "$TH_GO"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "build from Tokyonight-GTK-Theme" ]]
  grep -qx 'style=fusion' "$TMP_HOME/.config/qt6ct/qt6ct.conf"
  [ ! -e "$TMP_HOME/.gtkrc-2.0" ]
  [ ! -e "$TMP_HOME/.themes" ]
  [ ! -e "$TMP_HOME/git.log" ]
  [ ! -e "$TMP_HOME/switch.log" ]
}

@test "theme step: a failed build fails the step, and the settings are still written" {
  _theme_fixture
  touch "$TMP_HOME/break"
  run _lib "$TH_GO"
  [ "$status" -eq 1 ]
  grep -qx 'style=kvantum' "$TMP_HOME/.config/qt6ct/qt6ct.conf"
}

@test "theme step: without sassc the installer, which would call sudo, never runs" {
  _theme_fixture
  run _lib "$TH_PRE; command() { [[ \$* == '-v sassc' ]] && return 1; builtin command \"\$@\"; }; step_run"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "sassc not installed" ]]
  [ ! -e "$TMP_HOME/install.log" ]
}

@test "theme step: a theme chosen with desktop-theme is kept; a dangling one is not" {
  _theme_fixture
  mkdir -p "$TMP_HOME/.themes/Juno-ocean"
  ln -s "$TMP_HOME/.themes/Juno-ocean" "$TMP_HOME/.themes/Current"
  run _lib "$TH_GO"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "Current".*"Juno-ocean" ]]
  [ ! -e "$TMP_HOME/switch.log" ]
  rmdir "$TMP_HOME/.themes/Juno-ocean"
  printf '#!/bin/sh\necho "$1" >>"%s/switch.log"\n' "$TMP_HOME" >"$TMP_HOME/bin/desktop-theme"
  run _lib "$TH_GO"
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/switch.log")" = tokyonight-storm ]
}

@test "theme step: a settings file that is a link stays one" {
  _theme_fixture
  mv "$TMP_HOME/.config/qt6ct/qt6ct.conf" "$TMP_HOME/real.conf"
  ln -s "$TMP_HOME/real.conf" "$TMP_HOME/.config/qt6ct/qt6ct.conf"
  run _lib "$TH_GO"
  [ "$status" -eq 0 ]
  [ -L "$TMP_HOME/.config/qt6ct/qt6ct.conf" ]
  grep -qx 'style=kvantum' "$TMP_HOME/real.conf"
}

@test "theme manifest: four columns, and the GTK theme is always the Current link" {
  run awk -F'\t' '!/^#/ && NF && NF != 4' "$DEPLOY_ROOT/manifest/theme.tsv"
  [ -z "$output" ]
  grep -qP '\tgtk-theme-name\t"Current"$' "$DEPLOY_ROOT/manifest/theme.tsv"
  [ "$(grep -cP "\ttheme\t'Current'\t|\tgtk-theme\t'Current'\t" "$DEPLOY_ROOT/manifest/gsettings.tsv")" -eq 2 ]
}

# The clipd step with a stub systemctl (its calls in systemctl.log; unit states as files)
_clipd_step() { # WSL GUI
  mkdir -p "$TMP_HOME/bin"
  cat >"$TMP_HOME/bin/systemctl" <<S
#!/bin/sh
echo "\$*" >>"$TMP_HOME/systemctl.log"
for u; do :; done
case "\$*" in
  *is-active*) [ -e "$TMP_HOME/active-\$u" ] ;;
  *is-enabled*) [ -e "$TMP_HOME/enabled-\$u" ] ;;
  *" enable "*) touch "$TMP_HOME/enabled-\$u" ;;
  *" start "*) touch "$TMP_HOME/active-\$u" ;;
  *add-wants*) mkdir -p "$TMP_HOME/.config/systemd/user/\$3.wants" && ln -s x "$TMP_HOME/.config/systemd/user/\$3.wants/\$u" ;;
esac
S
  chmod +x "$TMP_HOME/bin/systemctl"
  mkdir -p "$TMP_HOME/.config/clipd" && touch "$TMP_HOME/.config/clipd/config.toml"
  run _lib "GUI=$2; SHELL_WSL=$1; DEPLOY_WSL=$1; export XDG_CONFIG_HOME='$TMP_HOME/.config' PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/76-clipd.sh' && step_run"
}

@test "clipd step: skipped without a graphical session" {
  _clipd_step 0 0
  [ "$status" -eq 0 ]
  [[ "$output" =~ "no graphical session" ]]
  [ ! -e "$TMP_HOME/.config/systemd/user/clipd.service" ]
}

@test "clipd step: under WSL the daemon starts with default.target, and now" {
  _clipd_step 1 0
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -qx -- '--user add-wants default.target clipd.service' "$TMP_HOME/systemctl.log"
  grep -qx -- '--user start clipd.service' "$TMP_HOME/systemctl.log"
  : >"$TMP_HOME/systemctl.log"
  _clipd_step 1 0
  [ "$status" -eq 0 ]
  ! grep -qE 'add-wants|--user start' "$TMP_HOME/systemctl.log"
}

@test "clipd step: in an X session nothing is added to default.target" {
  _clipd_step 0 1
  [ "$status" -eq 0 ]
  [ -L "$TMP_HOME/.config/systemd/user/clipd.service" ]
  ! grep -q add-wants "$TMP_HOME/systemctl.log"
}

@test "kdeconnect step: skipped without a graphical session" {
  run _lib "GUI=0; SHELL_WSL=0; DEPLOY_WSL=0; . '$DEPLOY_ROOT/steps/76-kdeconnect.sh' && step_run"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "no graphical session" ]]
  [ ! -e "$TMP_HOME/.config/systemd/user/kdeconnect.service" ]
}

@test "kdeconnect step: links all four units, enables all but the timer's service, restarts the new links; second run changes nothing" {
  mkdir -p "$TMP_HOME/bin"
  # is-enabled / enable per unit (the last argument)
  printf '#!/bin/sh\necho "$*" >>"%s/systemctl.log"\nfor u; do :; done\ncase "$*" in *is-enabled*) [ -e "%s/enabled-$u" ];; *" enable "*) touch "%s/enabled-$u";; esac\n' \
    "$TMP_HOME" "$TMP_HOME" "$TMP_HOME" >"$TMP_HOME/bin/systemctl"
  printf '#!/bin/sh\n' >"$TMP_HOME/bin/kdeconnect-cli"
  chmod +x "$TMP_HOME/bin/"*
  local go="GUI=1; SHELL_WSL=0; DEPLOY_WSL=0; export XDG_CONFIG_HOME='$TMP_HOME/.config' PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/76-kdeconnect.sh' && step_run"
  run _lib "$go"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  for u in kdeconnect.service kdeconnect-resume.service kdeconnect-watchdog.service kdeconnect-watchdog.timer; do
    [ "$(readlink "$TMP_HOME/.config/systemd/user/$u")" = "$DEPLOY_ROOT/systemd/$u" ]
  done
  grep -q 'enable kdeconnect.service' "$TMP_HOME/systemctl.log"
  grep -q 'enable kdeconnect-watchdog.timer' "$TMP_HOME/systemctl.log"
  ! grep -q 'enable kdeconnect-watchdog.service' "$TMP_HOME/systemctl.log"
  # the stub's units are all active: the ones just linked are restarted
  grep -qx -- '--user restart kdeconnect.service' "$TMP_HOME/systemctl.log"
  : >"$TMP_HOME/systemctl.log"
  run _lib "$go"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "linked" ]]
  [[ "$output" =~ "running, up to date" ]]
  ! grep -qE 'restart|daemon-reload' "$TMP_HOME/systemctl.log"
}

@test "kdeconnect step: units start with the X session and take over from an app-started daemon" {
  for u in kdeconnect.service kdeconnect-resume.service kdeconnect-watchdog.timer; do
    grep -q '^WantedBy=xsession.target$' "$DEPLOY_ROOT/systemd/$u"
  done
  grep -q '^ExecStartPre=-/usr/bin/pkill -x kdeconnectd$' "$DEPLOY_ROOT/systemd/kdeconnect.service"
}

@test "audio step: skipped without a graphical session" {
  run _lib "GUI=0; SHELL_WSL=0; DEPLOY_WSL=0; . '$DEPLOY_ROOT/steps/77-audio.sh' && step_run"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "no graphical session" ]]
  [ ! -e "$TMP_HOME/.config/systemd/user/audio.slice" ]
}

@test "audio step: links the slices and the service, a drop-in only for installed audio daemons; second run changes nothing" {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/sys"
  printf '#!/bin/sh\necho "$*" >>"%s/systemctl.log"\nfor u; do :; done\ncase "$*" in *is-enabled*) [ -e "%s/enabled-$u" ];; *" enable "*) touch "%s/enabled-$u";; *is-active*) false;; esac\n' \
    "$TMP_HOME" "$TMP_HOME" "$TMP_HOME" >"$TMP_HOME/bin/systemctl"
  printf '#!/bin/sh\n' >"$TMP_HOME/bin/pactl"
  chmod +x "$TMP_HOME/bin/"*
  : >"$TMP_HOME/sys/mpd.service"
  local d="$TMP_HOME/.config/systemd/user"
  local go="GUI=1; SHELL_WSL=0; DEPLOY_WSL=0; export AUDIO_SYSTEM_UNIT_DIRS='$TMP_HOME/sys' XDG_CONFIG_HOME='$TMP_HOME/.config' PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/77-audio.sh' && step_run"
  run _lib "$go"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  for u in background.slice audio.slice audio-priority.service; do
    [ "$(readlink "$d/$u")" = "$DEPLOY_ROOT/systemd/$u" ]
  done
  [ "$(readlink "$d/mpd.service.d/audio-slice.conf")" = "$DEPLOY_ROOT/systemd/audio-slice.conf" ]
  [ ! -e "$d/soloist.service.d" ]
  [ ! -e "$d/spotifyd.service.d" ]
  grep -q 'enable audio-priority.service' "$TMP_HOME/systemctl.log"
  ! grep -q 'restart' "$TMP_HOME/systemctl.log"
  run _lib "$go"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "linked" ]]
  [ "$(grep -c 'daemon-reload' "$TMP_HOME/systemctl.log")" -eq 4 ]
  [ "$(grep -c ' enable ' "$TMP_HOME/systemctl.log")" -eq 1 ]
}

# user_unit_refresh with a stub systemctl: $U/xsession and $U/active-UNIT mark what
# is active, $U/show-UNIT is what `systemctl show` prints; calls are logged. The
# unit started at 1000000000 (2001); files are dated around it with touch -d.
_unit_fixture() {
  U="$TMP_HOME/u"
  mkdir -p "$U" "$TMP_HOME/bin" "$TMP_HOME/pkg/__pycache__"
  cat >"$TMP_HOME/bin/systemctl" <<S
#!/bin/sh
echo "\$*" >>"$U/log"
for u; do :; done
case "\$*" in
  *"is-active -q xsession.target") [ -e "$U/xsession" ] ;;
  *"is-active -q "*) [ -e "$U/active-\$u" ] ;;
  *" show "*) cat "$U/show-\$3" 2>/dev/null ;;
esac
S
  chmod +x "$TMP_HOME/bin/systemctl"
  : >"$U/log"
  touch "$U/xsession" "$U/active-demo.service"
  # demo.service runs bin/demo, a link into the package pkg/ (tool-style)
  printf '[Service]\n' >"$TMP_HOME/demo.service"
  printf '#!/bin/sh\n' >"$TMP_HOME/pkg/demo"
  : >"$TMP_HOME/pkg/lib.py"
  ln -s "$TMP_HOME/pkg/demo" "$TMP_HOME/bin/demo"
  # plain.service runs a script that is no link
  printf '#!/bin/sh\n' >"$TMP_HOME/plain"
  touch -d @999999000 "$TMP_HOME/demo.service" "$TMP_HOME/pkg/demo" "$TMP_HOME/pkg/lib.py" "$TMP_HOME/plain"
  _show demo.service "$TMP_HOME/bin/demo"
}

# _show UNIT EXEC [NEED_RELOAD]: what systemctl show prints for UNIT
_show() {
  printf 'ActiveEnterTimestamp=@1000000000\nNeedDaemonReload=%s\nFragmentPath=%s\nExecStart={ path=%s ; argv[]=%s daemon ; ignore_errors=no }\n' \
    "${3:-no}" "$TMP_HOME/demo.service" "$2" "$2" >"$U/show-$1"
}

_refresh() {
  run _lib "export PATH='$TMP_HOME/bin':\$PATH; user_unit_refresh $*"
}

@test "user_unit_refresh: a running, unchanged unit is left alone; outside an X session nothing runs" {
  _unit_fixture
  # bytecode the daemon wrote after it started does not count
  : >"$TMP_HOME/pkg/__pycache__/lib.cpython-314.pyc"
  _refresh demo.service
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [[ "$output" == *"demo.service"*"running, up to date"* ]]
  ! grep -qE 'restart|start demo|daemon-reload' "$U/log"
  rm "$U/xsession"
  : >"$U/log"
  _refresh demo.service 1
  [ "$status" -eq 0 ]
  ! grep -qE 'show|restart|start' "$U/log"
}

@test "user_unit_refresh: a unit that is not running is started" {
  _unit_fixture
  rm "$U/active-demo.service"
  _refresh demo.service
  [ "$status" -eq 0 ]
  grep -qx -- '--user start demo.service' "$U/log"
  ! grep -q 'restart' "$U/log"
}

@test "user_unit_refresh: restarts when the link changed, the code changed or the unit file did" {
  _unit_fixture
  _refresh demo.service 1
  [[ "$output" == *"restart demo.service (link changed)"* ]]
  grep -qx -- '--user restart demo.service' "$U/log"
  # any file of the package the ExecStart link points into
  : >"$U/log"
  touch -d @1000000500 "$TMP_HOME/pkg/lib.py"
  _refresh demo.service
  [[ "$output" == *"(code changed)"* ]]
  grep -qx -- '--user restart demo.service' "$U/log"
  # a plain script: the script itself
  : >"$U/log"
  _show plain.service "$TMP_HOME/plain"
  touch "$U/active-plain.service"
  _refresh plain.service
  [[ "$output" == *"running, up to date"* ]]
  touch -d @1000000500 "$TMP_HOME/plain"
  _refresh plain.service
  [[ "$output" == *"restart plain.service (code changed)"* ]]
  # the unit file: newer than the start, or systemd says it needs a reload (reloaded first)
  : >"$U/log"
  _show demo.service "$TMP_HOME/bin/demo" yes
  touch -d @999999000 "$TMP_HOME/pkg/lib.py"
  _refresh demo.service
  [[ "$output" == *"(unit file changed)"* ]]
  [ "$(grep -E 'daemon-reload|restart' "$U/log" | tr '\n' ' ')" = "--user daemon-reload --user restart demo.service " ]
  : >"$U/log"
  _show demo.service "$TMP_HOME/bin/demo"
  touch -d @1000000500 "$TMP_HOME/demo.service"
  _refresh demo.service
  [[ "$output" == *"(unit file changed)"* ]]
}

@test "user_unit_refresh: a dry run plans the restart and runs nothing; no start time counts as up to date" {
  _unit_fixture
  touch -d @1000000500 "$TMP_HOME/pkg/lib.py"
  run _lib "DRY_RUN=1; export PATH='$TMP_HOME/bin':\$PATH; user_unit_refresh demo.service"
  [ "$status" -eq 0 ]
  [[ "$output" == *"restart demo.service (code changed)"*"would run"* ]]
  ! grep -qE -- '--user (restart|daemon-reload)' "$U/log"
  sed -i 's/^ActiveEnterTimestamp=.*/ActiveEnterTimestamp=/' "$U/show-demo.service"
  _refresh demo.service
  [[ "$output" == *"running, up to date"* ]]
}

@test "audio step: a user's own copy of a daemon's unit gets the drop-in too" {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/.config/systemd/user"
  printf '#!/bin/sh\n' >"$TMP_HOME/bin/systemctl"
  printf '#!/bin/sh\n' >"$TMP_HOME/bin/pactl"
  chmod +x "$TMP_HOME/bin/"*
  : >"$TMP_HOME/.config/systemd/user/soloist.service"
  run _lib "GUI=1; SHELL_WSL=0; DEPLOY_WSL=0; export AUDIO_SYSTEM_UNIT_DIRS='$TMP_HOME/none' XDG_CONFIG_HOME='$TMP_HOME/.config' PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/77-audio.sh' && step_run"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ -L "$TMP_HOME/.config/systemd/user/soloist.service.d/audio-slice.conf" ]
  [ ! -e "$TMP_HOME/.config/systemd/user/mpd.service.d" ]
}

# mpd step with stubs: systemctl (system units enabled until masked, the user
# unit enabled/running once asked), sudo that runs its command, a package
# binary at $TMP_HOME/usr/mpd and an mpd.conf naming ~/.mpd paths.
_mpd_step() {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/usr" "$TMP_HOME/.config/mpd" "$TMP_HOME/st"
  cat >"$TMP_HOME/bin/systemctl" <<SH
#!/bin/sh
echo "\$*" >>"$TMP_HOME/systemctl.log"
s="$TMP_HOME/st"
case "\$*" in
  "--user show-environment") ;;
  "--user is-enabled -q mpd.service") [ -e "\$s/uenabled" ] ;;
  "--user enable mpd.service") touch "\$s/uenabled" ;;
  "--user is-active -q mpd.service") [ -e "\$s/uactive" ] ;;
  "--user restart mpd.service") touch "\$s/uactive" ;;
  "is-enabled "*) if [ -e "\$s/masked-\$2" ]; then echo masked; else echo enabled; fi ;;
  "mask "*) touch "\$s/masked-\$2" ;;
esac
SH
  printf '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$TMP_HOME/bin/sudo"
  printf '#!/bin/sh\n' >"$TMP_HOME/usr/mpd"
  chmod +x "$TMP_HOME/bin/"* "$TMP_HOME/usr/mpd"
  printf 'music_directory    "~/Music"\nplaylist_directory "~/.mpd/playlists"\ndb_file            "%s/.mpd/tag_cache"\nlog_file           "~/.mpd/log/mpd.log"\n' \
    "$TMP_HOME" >"$TMP_HOME/.config/mpd/mpd.conf"
  _lib "DEPLOY_WSL=0; MPD_SYSTEM_BIN='$TMP_HOME/usr/mpd'; export XDG_CONFIG_HOME='$TMP_HOME/.config' PATH='$TMP_HOME/bin':\$PATH
    . '$DEPLOY_ROOT/steps/76-mpd.sh' && step_run"
}

@test "mpd step: masks the system units, links the package binary, makes mpd.conf's directories, starts the user unit" {
  run _mpd_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -qx 'mask mpd.service' "$TMP_HOME/systemctl.log"
  grep -qx 'mask mpd.socket' "$TMP_HOME/systemctl.log"
  [ "$(readlink "$TMP_HOME/.local/bin/mpd")" = "$TMP_HOME/usr/mpd" ]
  [ -d "$TMP_HOME/.mpd/playlists" ] && [ -d "$TMP_HOME/.mpd/log" ]
  [ ! -e "$TMP_HOME/Music" ]
  grep -qx -- '--user enable mpd.service' "$TMP_HOME/systemctl.log"
  grep -qx -- '--user restart mpd.service' "$TMP_HOME/systemctl.log"
  : >"$TMP_HOME/systemctl.log"
  run _mpd_step
  [ "$status" -eq 0 ]
  ! grep -qE '^(mask|disable|--user enable|--user restart)' "$TMP_HOME/systemctl.log"
  [[ "$output" == *"masked"* && "$output" == *"running"* ]]
}

@test "mpd step: an mpd already in ~/.local/bin (a source build) is left alone; skipped under WSL" {
  mkdir -p "$TMP_HOME/.local/bin"
  printf '#!/bin/sh\necho own\n' >"$TMP_HOME/.local/bin/mpd" && chmod +x "$TMP_HOME/.local/bin/mpd"
  run _mpd_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ ! -L "$TMP_HOME/.local/bin/mpd" ]
  [[ "$output" == *"its own build"* ]]
  run _lib "DEPLOY_WSL=1; . '$DEPLOY_ROOT/steps/76-mpd.sh' && step_run"
  [ "$status" -eq 0 ]
  [[ "$output" == *"not under WSL"* ]]
}

@test "manifest: mpd and playerctl are default (full tier) apt installs outside WSL" {
  run awk -F'\t+' '$1 == "mpd" || $1 == "playerctl" { print $1, $2, $3, $4, $6 }' "$DEPLOY_ROOT/manifest/packages.tsv"
  [ "$output" = "$(printf 'mpd full apt mpd nowsl\nplayerctl full apt playerctl nowsl')" ]
}

@test "zsh-complete-refresh step: links the units and enables only the timers" {
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\necho "$*" >>"%s/systemctl.log"\ncase "$*" in *is-enabled*) exit 1;; esac\n' "$TMP_HOME" >"$TMP_HOME/bin/systemctl"
  chmod +x "$TMP_HOME/bin/systemctl"
  run _lib "export XDG_CONFIG_HOME='$TMP_HOME/.config' PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/46-zsh-complete-refresh.sh' && step_run"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  for u in refresh.service refresh.timer warm.service warm.timer; do
    [ "$(readlink "$TMP_HOME/.config/systemd/user/zsh-complete-$u")" = "$DEPLOY_ROOT/systemd/zsh-complete-$u" ]
    [ -f "$DEPLOY_ROOT/systemd/zsh-complete-$u" ]
  done
  grep -q 'enable --now zsh-complete-refresh.timer' "$TMP_HOME/systemctl.log"
  grep -q 'enable --now zsh-complete-warm.timer' "$TMP_HOME/systemctl.log"
  ! grep -q 'enable --now .*\.service' "$TMP_HOME/systemctl.log"
  grep -q '^Persistent=true$' "$DEPLOY_ROOT/systemd/zsh-complete-refresh.timer"
}

# --- language managers, ghq clones, url scripts --------------------------------

_tools() { # run one 30-tools.sh function or step_run with stubs on PATH
  _lib "UPGRADE=0; export PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/30-tools.sh'; $1"
}

_stub() { # NAME: a stub that records its arguments
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\necho "%s $*" >>"%s/calls"\n' "$1" "$TMP_HOME" >"$TMP_HOME/bin/$1"
  chmod +x "$TMP_HOME/bin/$1"
}

@test "tools: go, cargo, pnpm and uv install commands" {
  for t in go cargo pnpm uv; do _stub "$t"; done
  run _tools '_install_go example.com/a; _install_cargo b; _install_pnpm c; _install_uv d'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/calls")" = $'go install example.com/a@latest\ncargo install --locked b\npnpm add -g c\nuv tool install --upgrade d' ]
}

@test "tools: a ghq row clones and links each path by its base name" {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/g/github.com/o/r/src"
  printf '#!/bin/sh\necho "ghq $*" >>"%s/calls"\n[ "$1" = root ] && echo "%s/g"\nexit 0\n' "$TMP_HOME" "$TMP_HOME" >"$TMP_HOME/bin/ghq"
  chmod +x "$TMP_HOME/bin/ghq"
  printf '#!/bin/sh\n' >"$TMP_HOME/g/github.com/o/r/src/one.sh"
  printf '#!/bin/sh\n' >"$TMP_HOME/g/github.com/o/r/two"
  chmod +x "$TMP_HOME/g/github.com/o/r/src/one.sh" "$TMP_HOME/g/github.com/o/r/two"
  run _tools '_install_ghq o/r src/one.sh,two'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -q 'ghq get -u o/r' "$TMP_HOME/calls"
  [ "$(readlink "$TMP_HOME/.local/bin/one.sh")" = "$TMP_HOME/g/github.com/o/r/src/one.sh" ]
  [ "$(readlink "$TMP_HOME/.local/bin/two")" = "$TMP_HOME/g/github.com/o/r/two" ]
  run _tools '_install_ghq o/r missing'
  [ "$status" -ne 0 ]
  [[ $output == *"no executable missing"* ]]
}

@test "tools: a failed or empty url download keeps the installed script" {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/.local/bin"
  echo old >"$TMP_HOME/.local/bin/tool"
  printf '#!/bin/sh\nexit 22\n' >"$TMP_HOME/bin/curl"
  chmod +x "$TMP_HOME/bin/curl"
  run _tools '_install_url tool https://example.com/x'
  [ "$status" -ne 0 ]
  [ "$(cat "$TMP_HOME/.local/bin/tool")" = old ]
  [ "$(ls "$TMP_HOME/.local/bin" | wc -l)" -eq 1 ]
  printf '#!/bin/sh\nwhile [ $# -gt 1 ]; do shift; done\necho new >"$1"\n' >"$TMP_HOME/bin/curl"
  run _tools '_install_url tool https://example.com/x'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/.local/bin/tool")" = new ]
  [ -x "$TMP_HOME/.local/bin/tool" ]
}

_go_fixture() { # a real tarball and go.dev's JSON for it; CHECKSUM=wrong breaks the sum
  local d="$TMP_HOME/fix"
  mkdir -p "$d/go/bin" "$TMP_HOME/bin"
  printf '#!/bin/sh\necho "go version new"\n' >"$d/go/bin/go"
  chmod +x "$d/go/bin/go"
  tar -czf "$d/go1.99.linux-amd64.tar.gz" -C "$d" go
  rm -rf "$d/go"
  local sum; sum=$(sha256sum "$d/go1.99.linux-amd64.tar.gz" | cut -d' ' -f1)
  [ "${CHECKSUM:-}" = wrong ] && sum=0000
  cat >"$d/dl.json" <<JSON
[{"version":"go2.0rc1","stable":false,"files":[]},
 {"version":"go1.99","stable":true,"files":[
  {"filename":"go1.99.src.tar.gz","os":"","arch":"","kind":"source","sha256":"x"},
  {"filename":"go1.99.linux-386.tar.gz","os":"linux","arch":"386","kind":"archive","sha256":"x"},
  {"filename":"go1.99.linux-amd64.tar.gz","os":"linux","arch":"amd64","kind":"archive","sha256":"$sum"},
  {"filename":"go1.99.linux-arm64.tar.gz","os":"linux","arch":"arm64","kind":"archive","sha256":"$sum"}]}]
JSON
  cat >"$TMP_HOME/bin/curl" <<STUB
#!/bin/sh
for a in "\$@"; do case \$a in *mode=json) cat "$d/dl.json"; exit 0;; esac; done
while [ \$# -gt 1 ]; do [ "\$1" = -o ] && out=\$2; shift; done
cp "$d/go1.99.linux-amd64.tar.gz" "\$out"
STUB
  printf '#!/bin/sh\necho x86_64\n' >"$TMP_HOME/bin/uname"
  chmod +x "$TMP_HOME/bin/curl" "$TMP_HOME/bin/uname"
}

@test "tools: Go comes from go.dev's newest stable release, checksum verified" {
  _go_fixture
  run _tools '_fetch_go'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ "$("$TMP_HOME/.local/opt/go/bin/go")" = "go version new" ]
}

@test "tools: a bad Go checksum keeps the installed toolchain" {
  CHECKSUM=wrong _go_fixture
  mkdir -p "$TMP_HOME/.local/opt/go/bin"
  printf 'old\n' >"$TMP_HOME/.local/opt/go/bin/go"
  run _tools '_fetch_go'
  [ "$status" -ne 0 ]
  [[ $output == *"checksum mismatch"* ]]
  [ "$(cat "$TMP_HOME/.local/opt/go/bin/go")" = old ]
}

@test "tools: a Go from elsewhere is left alone" {
  _stub go
  run _tools 'install_go_toolchain go'
  [ "$status" -eq 0 ]
  [ ! -e "$TMP_HOME/.local/opt/go" ]
}

@test "tools: rustup installs without touching rc files, and updates when present" {
  mkdir -p "$TMP_HOME/bin"
  cat >"$TMP_HOME/bin/curl" <<'STUB'
#!/bin/sh
while [ $# -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done
printf 'echo "init $*" >>"$HOME/calls"\n' >"$out"
STUB
  chmod +x "$TMP_HOME/bin/curl"
  run _tools '_fetch_rustup'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -q 'init -y --no-modify-path --profile minimal --default-toolchain stable' "$TMP_HOME/calls"
  _stub rustup
  run _tools 'install_rustup rustup'
  [ "$status" -eq 0 ]
  grep -q 'rustup update' "$TMP_HOME/calls"
}

@test "tools: Claude Code installs from claude.ai's installer, and updates when present" {
  mkdir -p "$TMP_HOME/bin"
  cat >"$TMP_HOME/bin/curl" <<'STUB'
#!/bin/sh
echo "curl $*" >>"$HOME/calls"
while [ $# -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done
printf 'echo "installer $*" >>"$HOME/calls"\n' >"$out"
STUB
  chmod +x "$TMP_HOME/bin/curl"
  run _tools '_fetch_claude'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -q 'https://claude.ai/install.sh' "$TMP_HOME/calls"
  grep -q '^installer' "$TMP_HOME/calls"
  _stub claude
  run _tools 'install_claude claude'
  [ "$status" -eq 0 ]
  grep -q '^claude update$' "$TMP_HOME/calls"
}

@test "tools: bats comes from bats-core's newest release; a failed download keeps the installed one" {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/dl/bats-core-9.9.0"
  cat >"$TMP_HOME/dl/bats-core-9.9.0/install.sh" <<'SH'
mkdir -p "$1/bin" && printf '#!/bin/sh\necho Bats 9.9.0\n' >"$1/bin/bats" && chmod +x "$1/bin/bats"
SH
  tar -czf "$TMP_HOME/dl/bats.tar.gz" -C "$TMP_HOME/dl" bats-core-9.9.0
  cat >"$TMP_HOME/bin/curl" <<'STUB'
#!/bin/sh
case "$*" in
  *releases/latest*) printf %s "https://github.com/bats-core/bats-core/releases/${TAG:-tag/v9.9.0}"; exit ;;
  *archive/refs/tags/v9.9.0.tar.gz*) ;;
  *) exit 22 ;;
esac
while [ $# -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done
cp "$HOME/dl/bats.tar.gz" "$out"
STUB
  chmod +x "$TMP_HOME/bin/curl"
  run _tools '_fetch_bats'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ "$("$TMP_HOME/.local/bin/bats")" = "Bats 9.9.0" ]
  TAG=latest run _tools '_fetch_bats'
  [ "$status" -ne 0 ]
  [[ $output == *"no bats release found"* ]]
  TAG=tag/v8.0.0 run _tools '_fetch_bats'
  [ "$status" -ne 0 ]
  [ "$("$TMP_HOME/.local/bin/bats")" = "Bats 9.9.0" ]
}

@test "manifest: toolchains come before the rows that need them" {
  run awk -F'\t+' '!/^#/ && NF > 2 {
    n = split($1, c, ","); for (i = 1; i <= n; i++) if (!(c[i] in at)) at[c[i]] = NR
    if ($3 ~ /^(go|cargo|pnpm|ghq)$/) { need[NR] = $3; name[NR] = $1 }
  } END {
    for (r in need) if (!(need[r] in at) || at[need[r]] + 0 >= r + 0) print name[r] " needs " need[r]
  }' "$DEPLOY_ROOT/manifest/packages.tsv"
  [ -z "$output" ] || { printf '%s\n' "$output"; false; }
}

@test "deploy: toolchain directories are on its own PATH" {
  grep -q '"$HOME/.local/opt/go/bin" "$HOME/go/bin" "$HOME/.cargo/bin"' "$DEPLOY_ROOT/deploy"
  grep -q 'add_path "$HOME/.local/opt/go/bin"' "$SHELL_ROOT/env/paths.sh"
}

@test "manifest: ghq rows give a path for each command, with matching base names" {
  run awk -F'\t+' '$3 == "ghq" {
    n = split($1, c, ","); m = split($5, p, ",")
    if (n != m) print NR ": " n " commands, " m " paths"
    for (i = 1; i <= n; i++) { b = p[i]; sub(/.*\//, "", b); if (b != c[i]) print NR ": " c[i] " != " b }
  }' "$DEPLOY_ROOT/manifest/packages.tsv"
  [ -z "$output" ]
}

@test "verify: the bats suite runs with no terminal and a time limit" {
  grep -q 'setsid -w timeout "${DEPLOY_BATS_TIMEOUT:-1800}" bats --tap' "$DEPLOY_ROOT/steps/90-verify.sh"
  # every variable deploy exports for its steps is withheld from the tests
  exported=$(sed -n 's/^export \(DEPLOY_LOG.*\)$/\1/p' "$DEPLOY_ROOT/deploy")
  [ -n "$exported" ]
  for v in $exported; do grep -q -- "-u $v " "$DEPLOY_ROOT/steps/90-verify.sh" || { echo "not withheld: $v"; false; }; done
}

@test "deploy --list names every step and post-step" {
  run "$DEPLOY_ROOT/deploy" --list
  [ "$status" -eq 0 ]
  local f n
  for f in "$DEPLOY_ROOT"/steps/[0-9][0-9]-*.sh "$DEPLOY_ROOT"/post/*.sh; do
    n=${f##*/}; n=${n%.sh}; n=${n#[0-9][0-9]-}
    [[ "$output" =~ $n ]]
  done
}

@test "sudo: every step that runs as root declares STEP_SUDO=1, and --list marks exactly those" {
  run "$DEPLOY_ROOT/deploy" --list
  [ "$status" -eq 0 ]
  local f n uses declared marked
  for f in "$DEPLOY_ROOT"/steps/[0-9][0-9]-*.sh "$DEPLOY_ROOT"/post/*.sh; do
    n=${f##*/}; n=${n%.sh}; n=${n#[0-9][0-9]-}
    [[ $n == preflight ]] && continue
    uses=0 declared=0 marked=0
    grep -vE '^\s*#' "$f" | grep -qE '\bas_root\b|\bapt_install\b|(^|[^-])\bsudo +[a-z-]' && uses=1
    # tools installs gh-deb rows through gh_install's apt_install (lib/core.sh).
    [[ $n == tools ]] && grep -qP '^[^#]\S*\t+\S+\tgh-deb\t' "$DEPLOY_ROOT/manifest/packages.tsv" && uses=1
    # recipes runs deploy/recipes, which call `sudo apt-get` for build dependencies.
    [[ $n == recipes ]] && grep -rqE '(^|[^-])\bsudo +[a-z-]' "$DEPLOY_ROOT/recipes" && uses=1
    grep -q '^STEP_SUDO=1' "$f" && declared=1
    grep -qE "^  $n +.*\(sudo\)$" <<<"$output" && marked=1
    [ "$uses" -eq "$declared" ] || { echo "$n: uses root=$uses, STEP_SUDO=1=$declared"; false; }
    [ "$declared" -eq "$marked" ] || { echo "$n: declared=$declared, --list mark=$marked"; false; }
  done
}

@test "sudo: as_root names the missing STEP_SUDO when no selected step needs root" {
  [ "$EUID" -ne 0 ] || skip "running as root"
  NEED_SUDO=0 run _lib 'as_root true'
  [ "$status" -eq 1 ]
  [[ "$output" == *"needs root (true) but no selected step declares STEP_SUDO=1"* ]]
}

@test "deploy rejects unknown options and tiers" {
  run "$DEPLOY_ROOT/deploy" --bogus
  [ "$status" -eq 2 ]
  run "$DEPLOY_ROOT/deploy" --tier huge
  [ "$status" -eq 2 ]
}

@test "deploy rejects unknown post-steps" {
  run "$DEPLOY_ROOT/deploy" --dry-run --with nope
  [ "$status" -eq 2 ]
  [[ "$output" =~ "unknown post-step nope" ]]
}

@test "deploy --dry-run in a fresh HOME plans changes and makes none" {
  curl -fsS -o /dev/null --max-time 5 https://api.github.com 2>/dev/null || skip "offline"
  ln -s "$SHELL_ROOT" "$TMP_HOME/.shell"
  run env -u SHELL_ROOT HOME="$TMP_HOME" NO_COLOR=1 "$DEPLOY_ROOT/deploy" --dry-run --tier minimal --skip verify
  [ "$status" -eq 0 ]
  [[ "$output" =~ "dry run complete" ]]
  [[ "$output" =~ "~/.zshrc" ]]
  # Only the deploy log directory may appear.
  run find "$TMP_HOME" -mindepth 1 -not -path "$TMP_HOME/.cache*" -not -path "$TMP_HOME/.shell"
  [ -z "$output" ]
}

# --- startup side effects -------------------------------------------------------

@test "shell startup never invokes sudo or apt (bash and zsh)" {
  local bin="$TMP_HOME/bin" c
  mkdir -p "$bin"
  for c in sudo apt apt-get; do
    printf '#!/bin/sh\necho "%s $*" >>"%s/called"\n' "$c" "$TMP_HOME" >"$bin/$c"
    chmod +x "$bin/$c"
  done
  env PATH="$bin:$PATH" bash -c ". '$SHELL_ROOT/init.sh'" </dev/null >/dev/null 2>&1 || true
  env PATH="$bin:$PATH" zsh -c ". '$SHELL_ROOT/init.sh'" </dev/null >/dev/null 2>&1 || true
  if [ -e "$TMP_HOME/called" ]; then
    cat "$TMP_HOME/called"
    return 1
  fi
}

@test "sudoers step: drop-in passes visudo and keeps HOME/XDG cache+data reset" {
  [ -x /usr/sbin/visudo ] || skip "visudo not installed"
  run _lib ". '$DEPLOY_ROOT/steps/65-sudoers.sh' && sudoers_env_content"
  [ "$status" -eq 0 ]
  [[ "$output" =~ 'Defaults env_keep += "' ]]
  [[ ! "$output" =~ [\ \"](HOME|XDG_CACHE_HOME|XDG_DATA_HOME|XDG_STATE_HOME)[\ \"] ]]
  local f="$BATS_TEST_TMPDIR/shell-env"
  printf '%s\n' "$output" >"$f"
  run /usr/sbin/visudo -cqf "$f"
  [ "$status" -eq 0 ]
}

@test "claude step: merge replaces our hook entries (old or new path), keeps the rest, is idempotent" {
  local d; d=$(mktemp -d)
  cat >"$d/settings.json" <<'JSON'
{"model": "opus", "hooks": {
  "UserPromptSubmit": [
    {"hooks": [{"type": "command", "command": "/bin/bash ~/.config/claude/hooks/prompt_summary.sh"}]},
    {"hooks": [{"type": "command", "command": "\"$HOME/.shell/scripts/claude-session-title\"", "timeout": 15}]}
  ],
  "Stop": [{"hooks": [{"type": "command", "command": "on_finish.sh"}]},
           {"hooks": [{"type": "command", "command": "\"$HOME/.shell/claude/hooks/claude-finish-notify\""}]}],
  "SubagentStop": [{"hooks": [{"type": "command", "command": "\"$HOME/.shell/claude/hooks/claude-gone\""}]}]
}}
JSON
  run _lib ". '$DEPLOY_ROOT/steps/75-claude.sh' && claude_merge_hooks '$d/settings.json' '$SHELL_ROOT/claude/settings.hooks.json' >'$d/m1' && claude_merge_hooks '$d/m1' '$SHELL_ROOT/claude/settings.hooks.json' >'$d/m2'"
  [ "$status" -eq 0 ]
  [ "$(jq -r .model "$d/m1")" = opus ]
  [ "$(jq -r '.hooks.Stop[0].hooks[0].command' "$d/m1")" = on_finish.sh ]
  # Ours on an event the fragment no longer has: dropped; an event left empty goes too.
  # the user's own Stop entry, then ours (shell 0.182.0 added claude-tmux-activity there)
  [ "$(jq '.hooks.Stop | length' "$d/m1")" = "$(( $(jq '.hooks.Stop // [] | length' "$SHELL_ROOT/claude/settings.hooks.json") + 1 ))" ]
  [ "$(jq '.hooks | has("SubagentStop")' "$d/m1")" = false ]
  [ "$(jq -r '[.hooks.UserPromptSubmit[].hooks[].command] | map(select(test("scripts/claude-"))) | length' "$d/m1")" = 0 ]
  [ "$(jq -r '[.hooks[][].hooks[].command] | map(select(test("config/claude/hooks"))) | length' "$d/m1")" = 0 ]
  [ "$(jq '[.hooks[][]] | length' "$d/m1")" = "$(( $(jq '[.hooks[][]] | length' "$SHELL_ROOT/claude/settings.hooks.json") + 1 ))" ]
  diff <(jq -S . "$d/m1") <(jq -S . "$d/m2")
  run _lib ". '$DEPLOY_ROOT/steps/75-claude.sh' && claude_merge_hooks '$d/missing.json' '$SHELL_ROOT/claude/settings.hooks.json'"
  [ "$status" -eq 0 ]
  [ "$(jq '[.hooks[][]] | length' <<<"$output")" = "$(jq '[.hooks[][]] | length' "$SHELL_ROOT/claude/settings.hooks.json")" ]
  rm -rf "$d"
}

@test "claude step: install reports up to date on a second run, even with globs in the settings" {
  mkdir -p "$TMP_HOME/.claude"
  printf '%s\n' '{"hooks": {"PostToolUse": [{"matcher": "Write(*.py)", "hooks": [{"type": "command", "command": "black [x]"}]}]}}' >"$TMP_HOME/.claude/settings.json"
  run _lib "SHELL_ROOT='$SHELL_ROOT' CLAUDE_CONFIG_DIR='$TMP_HOME/.claude'; . '$DEPLOY_ROOT/steps/75-claude.sh' && claude_install_hooks && claude_install_hooks"
  [ "$status" -eq 0 ]
  [[ "$output" == *"hooks merged"* ]]
  [[ "$output" == *"hooks up to date"* ]]
}

@test "claude step: base settings win key by key, hooks and permission rules added here stay, idempotent" {
  local d="$BATS_TEST_TMPDIR/cs" root="$BATS_TEST_TMPDIR/shellroot"
  mkdir -p "$d" "$root/claude"
  cp "$SHELL_ROOT/claude/settings.hooks.json" "$root/claude/"
  printf '%s\n' '{"editorMode":"vim","statusLine":{"type":"command","command":"new"},"permissions":{"allow":["A","B"],"defaultMode":"auto"},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"ignored"}]}]}}' >"$root/claude/settings.base.json"
  printf '%s\n' '{"editorMode":"normal","theme":"dark","statusLine":{"type":"command","command":"old","padding":0},"permissions":{"allow":["C","A"]},"hooks":{"Notification":[{"hooks":[{"type":"command","command":"mine"}]}]}}' >"$d/settings.json"
  run _lib "SHELL_ROOT='$root' CLAUDE_CONFIG_DIR='$d'; . '$DEPLOY_ROOT/steps/75-claude.sh' && claude_install_hooks && claude_install_hooks"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [[ "$output" == *"settings and hooks merged"* ]]
  [[ "$output" == *"settings and hooks up to date"* ]]
  run jq -c '[.editorMode, .theme, .statusLine, .permissions]' "$d/settings.json"
  [ "$output" = '["vim","dark",{"type":"command","command":"new","padding":0},{"allow":["A","B","C"],"defaultMode":"auto"}]' ]
  # the base file's hooks are not merged; this host's own hook stays
  [ "$(jq '[.hooks[][].hooks[].command] | map(select(. == "ignored")) | length' "$d/settings.json")" = 0 ]
  [ "$(jq '[.hooks[][].hooks[].command] | map(select(. == "mine")) | length' "$d/settings.json")" = 1 ]
}

@test "claude step: without a base file only the hooks merge; claude_save_base writes the settings without hooks" {
  local d="$BATS_TEST_TMPDIR/cs" root="$BATS_TEST_TMPDIR/shellroot"
  mkdir -p "$d" "$root/claude"
  cp "$SHELL_ROOT/claude/settings.hooks.json" "$root/claude/"
  printf '%s\n' '{"editorMode":"normal","hooks":{}}' >"$d/settings.json"
  run _lib "SHELL_ROOT='$root' CLAUDE_CONFIG_DIR='$d'; . '$DEPLOY_ROOT/steps/75-claude.sh' && claude_install_hooks"
  [ "$status" -eq 0 ]
  [[ "$output" == *"hooks merged"* && "$output" != *"settings and hooks"* ]]
  [ "$(jq -r .editorMode "$d/settings.json")" = normal ]
  run _lib ". '$DEPLOY_ROOT/steps/75-claude.sh' && claude_save_base '$d/settings.json' '$root/claude/settings.base.json'"
  [ "$status" -eq 0 ]
  [ "$(jq -c . "$root/claude/settings.base.json")" = '{"editorMode":"normal"}' ]
}

@test "claude step: keybindings link only when the shell config has the file" {
  local root="$BATS_TEST_TMPDIR/shellroot"
  mkdir -p "$root/claude" "$TMP_HOME/.claude"
  run _lib "SHELL_ROOT='$root' CLAUDE_CONFIG_DIR='$TMP_HOME/.claude'; . '$DEPLOY_ROOT/steps/75-claude.sh' && claude_link_keybindings"
  [ "$status" -eq 0 ]
  [ ! -e "$TMP_HOME/.claude/keybindings.json" ]
  echo '{}' >"$root/claude/keybindings.json"
  echo old >"$TMP_HOME/.claude/keybindings.json"
  run _lib "SHELL_ROOT='$root' CLAUDE_CONFIG_DIR='$TMP_HOME/.claude'; . '$DEPLOY_ROOT/steps/75-claude.sh' && claude_link_keybindings && claude_link_keybindings"
  [ "$status" -eq 0 ]
  [ "$(readlink "$TMP_HOME/.claude/keybindings.json")" = "$root/claude/keybindings.json" ]
  [ "$(cat "$TMP_HOME/.shell-backup/test/.claude/keybindings.json")" = old ]
  [[ "$output" == *"linked to claude/keybindings.json"* ]]
}

@test "claude step: adds missing marketplaces and installs the plugins enabled from them" {
  local d="$TMP_HOME/.claude"
  mkdir -p "$d/plugins" "$TMP_HOME/mods"
  _stub claude
  printf '%s\n' '{"extraKnownMarketplaces":{"have":{"source":{"source":"github","repo":"me/have"}},"mods":{"source":{"source":"directory","path":"'"$TMP_HOME"'/mods"}},"gone":{"source":{"source":"directory","path":"'"$TMP_HOME"'/gone"}}},"enabledPlugins":{"a@have":true,"b@have":true,"c@mods":true,"off@have":false,"x@claude-plugins-official":true,"g@gone":true}}' >"$d/settings.json"
  echo '{"have":{}}' >"$d/plugins/known_marketplaces.json"
  echo '{"plugins":{"a@have":[{}]}}' >"$d/plugins/installed_plugins.json"
  run _lib "export PATH='$TMP_HOME/bin':\$PATH CLAUDE_CONFIG_DIR='$d'; . '$DEPLOY_ROOT/steps/75-claude.sh' && claude_install_plugins"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  run cat "$TMP_HOME/calls"
  [ "${lines[0]}" = "claude plugin marketplace add $TMP_HOME/mods" ]
  [ "${lines[1]}" = "claude plugin install b@have" ]
  [ "${#lines[@]}" = 2 ]
}

@test "claude step: ~/.claude/CLAUDE.md becomes a link to claude/CLAUDE.global.md (old file backed up)" {
  mkdir -p "$TMP_HOME/.claude"
  echo old >"$TMP_HOME/.claude/CLAUDE.md"
  run _lib "SHELL_ROOT='$SHELL_ROOT' CLAUDE_CONFIG_DIR='$TMP_HOME/.claude'; . '$DEPLOY_ROOT/steps/75-claude.sh' && claude_link_instructions && claude_link_instructions"
  [ "$status" -eq 0 ]
  [ "$(readlink "$TMP_HOME/.claude/CLAUDE.md")" = "$SHELL_ROOT/claude/CLAUDE.global.md" ]
  [ "$(cat "$TMP_HOME/.shell-backup/test/.claude/CLAUDE.md")" = old ]
  [[ "$output" == *"linked to claude/CLAUDE.global.md"* ]]
}

@test "claude step: links the claude-shells units and enables only the timer" {
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\necho "$*" >>"%s/systemctl.log"\ncase "$*" in *is-enabled*) exit 1;; esac\n' "$TMP_HOME" >"$TMP_HOME/bin/systemctl"
  chmod +x "$TMP_HOME/bin/systemctl"
  run _lib "export XDG_CONFIG_HOME='$TMP_HOME/.config' PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/75-claude.sh' && claude_install_timer"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  for u in service timer; do
    [ "$(readlink "$TMP_HOME/.config/systemd/user/claude-shells.$u")" = "$DEPLOY_ROOT/systemd/claude-shells.$u" ]
  done
  grep -q 'enable --now claude-shells.timer' "$TMP_HOME/systemctl.log"
  ! grep -q 'enable --now claude-shells.service' "$TMP_HOME/systemctl.log"
  grep -q 'claude-shells check$' "$DEPLOY_ROOT/systemd/claude-shells.service"
}

@test "claude: every hook in settings.hooks.json exists and is executable" {
  local c
  for c in $(jq -r '.hooks[][].hooks[].command' "$SHELL_ROOT/claude/settings.hooks.json" | tr -d '"'); do
    c=${c/\$HOME\/.shell/$SHELL_ROOT}
    [ -x "$c" ] || { echo "not executable: $c"; false; }
  done
}

# --- zinit -----------------------------------------------------------------

@test "zinit step: the _zinit completion link is re-created when missing or dangling" {
  mkdir -p "$TMP_HOME/.zinit/plugins/_local---zinit" "$TMP_HOME/.zinit/completions"
  : >"$TMP_HOME/.zinit/plugins/_local---zinit/_zinit"
  local dest="$TMP_HOME/.zinit/completions/_zinit"
  run _lib ". '$DEPLOY_ROOT/steps/50-zinit.sh' && _zinit_completion_link"
  [ "$status" -eq 0 ]
  [ "$(readlink "$dest")" = "$TMP_HOME/.zinit/plugins/_local---zinit/_zinit" ]
  [[ $output == *"linked ~/.zinit/completions/_zinit"* ]]
  # Present: left alone, nothing reported.
  run _lib ". '$DEPLOY_ROOT/steps/50-zinit.sh' && _zinit_completion_link"
  [ -z "$output" ]
  # Dangling: replaced.
  rm "$dest" && ln -s "$TMP_HOME/nowhere" "$dest"
  run _lib ". '$DEPLOY_ROOT/steps/50-zinit.sh' && _zinit_completion_link"
  [ "$(readlink "$dest")" = "$TMP_HOME/.zinit/plugins/_local---zinit/_zinit" ]
  # Dry run: only planned.
  rm "$dest"
  DRY_RUN=1 run _lib ". '$DEPLOY_ROOT/steps/50-zinit.sh' && _zinit_completion_link"
  [ ! -e "$dest" ] && [ ! -L "$dest" ]
  [[ $output == *"would link"* ]]
}

@test "zinit step: powerlevel10k moves to the pinned commit through theme-check; a failure only warns" {
  local p="$TMP_HOME/.zinit/plugins/romkatv---powerlevel10k" c="$TMP_HOME/.shell/scripts/theme-check"
  run _lib ". '$DEPLOY_ROOT/steps/50-zinit.sh' && _zinit_pin_p10k"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  mkdir -p "$p" "${c%/*}"
  git -C "$p" init -q
  git -C "$p" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one
  git -C "$p" -c user.name=t -c user.email=t@t commit -q --allow-empty -m two
  # a theme-check from before --install is left alone
  printf '#!/bin/sh\ntouch "%s/ran"\n' "$TMP_HOME" >"$c" && chmod +x "$c"
  run _lib ". '$DEPLOY_ROOT/steps/50-zinit.sh' && _zinit_pin_p10k"
  [ ! -e "$TMP_HOME/ran" ]
  printf '#!/bin/sh\n[ "$1" = --install ] && git -C "%s" checkout -q --detach HEAD~1\n' "$p" >"$c"
  run _lib ". '$DEPLOY_ROOT/steps/50-zinit.sh' && _zinit_pin_p10k"
  [[ $output == *powerlevel10k*"(pinned)"* ]]
  printf '#!/bin/sh\n# --install\nexit 1\n' >"$c"
  run _lib ". '$DEPLOY_ROOT/steps/50-zinit.sh' && _zinit_pin_p10k"
  [ "$status" -eq 0 ]
  [[ $output == *"theme check --install"* ]]
}

@test "zinit step: no _local---zinit plugin, no link" {
  mkdir -p "$TMP_HOME/.zinit/completions"
  run _lib ". '$DEPLOY_ROOT/steps/50-zinit.sh' && _zinit_completion_link"
  [ "$status" -eq 0 ]
  [ ! -e "$TMP_HOME/.zinit/completions/_zinit" ]
}

@test "verify: a failing bats suite shows each failure's diagnostics and logs the whole TAP" {
  mkdir -p "$TMP_HOME/bin"
  cat >"$TMP_HOME/bin/bats" <<'STUB'
#!/bin/sh
printf '1..3\nok 1 fine\nnot ok 2 broken thing\n# (in test file t.bats, line 9)\n#   `[ 1 -eq 2 ]` failed\nok 3 also fine\n'
exit 1
STUB
  chmod +x "$TMP_HOME/bin/bats"
  run _lib "export PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/90-verify.sh' && _verify_bats_suite provision '$DEPLOY_ROOT/tests'"
  [ "$status" -eq 1 ]
  [[ $output == *"bats suite (provision)"*"1 of 3 failed; full TAP in $TMP_HOME/deploy.log"* ]]
  [[ $output == *"not ok 2 broken thing"* ]]
  [[ $output == *'`[ 1 -eq 2 ]` failed'* ]]
  [[ $output != *"ok 3 also fine"* ]]
  grep -q '^==> bats suite (provision) (TAP)' "$TMP_HOME/deploy.log"
  grep -q '^ok 3 also fine' "$TMP_HOME/deploy.log"
}

@test "verify: each repo's suite runs on its own and a failure names its repo" {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/shell/tests"
  : >"$TMP_HOME/shell/tests/a.bats"
  cat >"$TMP_HOME/bin/bats" <<STUB
#!/bin/sh
echo "bats \$*" >>'$TMP_HOME/calls'
case "\$*" in
  *'$TMP_HOME/shell/'*) printf '1..1\nnot ok 1 shell thing\n'; exit 1 ;;
  *) printf '1..2\nok 1 a\nok 2 b\n' ;;
esac
STUB
  chmod +x "$TMP_HOME/bin/bats"
  run _lib "export PATH='$TMP_HOME/bin':\$PATH; SHELL_ROOT='$TMP_HOME/shell'; . '$DEPLOY_ROOT/steps/90-verify.sh' && _verify_bats"
  [ "$status" -eq 1 ]
  [[ $output == *"bats suite (shell)"*"1 of 1 failed"* ]]
  [[ $output == *"bats suite (provision)"*"2 tests passed"* ]]
  [ "$(grep -c '^bats ' "$TMP_HOME/calls")" -eq 2 ]
  ! grep -q "$TMP_HOME/shell/.*$DEPLOY_ROOT/tests\|$DEPLOY_ROOT/tests.*$TMP_HOME/shell/" "$TMP_HOME/calls"
}

# A ~/.local/bin with a `#!/usr/bin/env mynode` tool, an ELF-like binary and a
# shell script, and ~/.zshenv from the shell repo
_noninteractive_home() {
  mkdir -p "$TMP_HOME/.local/bin" "$TMP_HOME/tools"
  printf '#!/usr/bin/env mynode\n' >"$TMP_HOME/.local/bin/nodetool"
  printf '#!/usr/bin/env -S mynode --flag\n' >"$TMP_HOME/.local/bin/flagtool"
  printf '\177ELF\0\0binary' >"$TMP_HOME/.local/bin/binary"
  printf '#!/usr/bin/env bash\necho hi\n' >"$TMP_HOME/.local/bin/script"
  chmod +x "$TMP_HOME/.local/bin/"*
  ln -s "$SHELL_ROOT/rc/zshenv" "$TMP_HOME/.zshenv"
}

@test "verify: non-interactive PATH fails naming an env interpreter only a login shell finds" {
  _noninteractive_home
  run _lib ". '$DEPLOY_ROOT/steps/90-verify.sh' && _verify_noninteractive"
  [ "$status" -eq 1 ]
  [[ $output == *"non-interactive PATH"*"cannot find: mynode (flagtool, nodetool)"* ]]
  [[ $output != *bash* ]]
}

@test "verify: non-interactive PATH passes once ~/.zshenv adds the interpreter's dir" {
  _noninteractive_home
  mkdir -p "$TMP_HOME/.local/share/pnpm/bin"
  printf '#!/bin/sh\n' >"$TMP_HOME/.local/share/pnpm/bin/mynode"
  chmod +x "$TMP_HOME/.local/share/pnpm/bin/mynode"
  run _lib ". '$DEPLOY_ROOT/steps/90-verify.sh' && _verify_noninteractive"
  [ "$status" -eq 0 ]
  [[ $output == *"non-interactive PATH"*"2 interpreter(s)"* ]]
}

@test "verify: non-interactive PATH is skipped without ~/.local/bin or env tools in it" {
  run _lib ". '$DEPLOY_ROOT/steps/90-verify.sh' && _verify_noninteractive"
  [ "$status" -eq 0 ]
  [[ $output == *"non-interactive PATH"*"no $TMP_HOME/.local/bin"* ]]
  mkdir -p "$TMP_HOME/.local/bin"
  printf '#!/bin/sh\n' >"$TMP_HOME/.local/bin/plain"
  chmod +x "$TMP_HOME/.local/bin/plain"
  run _lib ". '$DEPLOY_ROOT/steps/90-verify.sh' && _verify_noninteractive"
  [ "$status" -eq 0 ]
  [[ $output == *"no #!/usr/bin/env tools"* ]]
}

@test "verify: a repo without tests is skipped, not failed" {
  mkdir -p "$TMP_HOME/empty"
  run _lib ". '$DEPLOY_ROOT/steps/90-verify.sh' && _verify_bats_suite shell '$TMP_HOME/empty'"
  [ "$status" -eq 0 ]
  [[ $output == *"bats suite (shell)"*"no tests in $TMP_HOME/empty"* ]]
}

@test "detect_gui: DEPLOY_GUI=0/1 overrides the display and systemd default" {
  run _lib "DISPLAY=:0; DEPLOY_GUI=0 detect_gui"
  [ "$status" -eq 1 ]
  run _lib "unset DISPLAY WAYLAND_DISPLAY; DEPLOY_GUI=1 detect_gui"
  [ "$status" -eq 0 ]
  run _lib "DISPLAY=:0; unset DEPLOY_GUI; detect_gui"
  [ "$status" -eq 0 ]
}

@test "run-docker: both container runs pin DEPLOY_GUI, and completions count as expected changes" {
  grep -q -- '-e DEPLOY_GUI=0' "$DEPLOY_ROOT/docker/run-docker"
  grep -q 'configured completion sources|native completions|active completion links' "$DEPLOY_ROOT/docker/run-docker"
}

# --- preflight: network --------------------------------------------------

# The preflight step's GitHub check with a stub curl: it fails the first
# PREFLIGHT_FAILS calls (with curl's resolve timeout) and succeeds after.
_preflight_net() {
  mkdir -p "$TMP_HOME/bin"
  cat >"$TMP_HOME/bin/curl" <<STUB
#!/usr/bin/env bash
n=\$(( \$(cat "$TMP_HOME/curl.calls" 2>/dev/null || echo 0) + 1 ))
echo "\$n" >"$TMP_HOME/curl.calls"
if (( n <= ${PREFLIGHT_FAILS:-0} )); then
  echo 'curl: (28) Resolving timed out after 10002 milliseconds' >&2
  exit 28
fi
STUB
  chmod +x "$TMP_HOME/bin/curl"
  PATH="$TMP_HOME/bin:$PATH" _lib ". '$DEPLOY_ROOT/steps/10-preflight.sh' && $1"
}

@test "preflight: network check succeeds on the first try without a retry" {
  PREFLIGHT_FAILS=0 run _preflight_net '__preflight_github'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/curl.calls")" = 1 ]
}

@test "preflight: network check retries once after a slow DNS lookup" {
  PREFLIGHT_FAILS=1 run _preflight_net '__preflight_github'
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP_HOME/curl.calls")" = 2 ]
  grep -q 'try 1: curl: (28) Resolving timed out' "$TMP_HOME/deploy.log"
}

@test "preflight: network failure names curl's error after two tries" {
  PREFLIGHT_FAILS=5 run _preflight_net '__preflight_github; echo "rc=$? err=$PREFLIGHT_NET_ERR"'
  [ "$(cat "$TMP_HOME/curl.calls")" = 2 ]
  [[ "$output" == *"rc=1 err=curl: (28) Resolving timed out"* ]]
  [ "$(grep -c 'preflight: network try' "$TMP_HOME/deploy.log")" = 2 ]
}

# --- version-manager shims and partly installed rows ---------------------

@test "shims: asdf, pyenv, rbenv, nodenv and mise shims leave deploy's PATH, the rest stays in order" {
  run _lib 'PATH="/a:$HOME/.asdf/shims:/b:$HOME/.asdf/bin:/x/.pyenv/shims:/y/.rbenv/shims/:/z/.nodenv/shims:$HOME/.local/share/mise/shims:/c:$HOME/.asdf/installs"
    deploy_strip_shims; printf "%s\n%s\n" "$PATH" "$DEPLOY_SHIMS_DROPPED"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "/a:/b:/c:$TMP_HOME/.asdf/installs" ]
  [ "${lines[1]}" = "$TMP_HOME/.asdf/shims $TMP_HOME/.asdf/bin /x/.pyenv/shims /y/.rbenv/shims/ /z/.nodenv/shims $TMP_HOME/.local/share/mise/shims" ]
}

@test "shims: a PATH without any is left as it was, nothing reported" {
  run _lib 'PATH=/usr/local/bin:/usr/bin:/bin; deploy_strip_shims; printf "%s|%s\n" "$PATH" "$DEPLOY_SHIMS_DROPPED"'
  [ "$output" = "/usr/local/bin:/usr/bin:/bin|" ]
}

@test "shims: deploy drops them before its own PATH setup" {
  local strip setup
  strip=$(grep -n '^deploy_strip_shims$' "$DEPLOY_ROOT/deploy" | cut -d: -f1)
  setup=$(grep -n '^for _d in "$HOME/.local/opt/go/bin"' "$DEPLOY_ROOT/deploy" | cut -d: -f1)
  [ -n "$strip" ] && [ -n "$setup" ] && [ "$strip" -lt "$setup" ]
}

@test "shims: preflight names the directories it left out" {
  run _preflight_net 'DEPLOY_SHIMS_DROPPED="/h/.asdf/shims"; __preflight_shims'
  [[ "$output" == *"shims"*"left out of PATH"*"/h/.asdf/shims"* ]]
  run _preflight_net 'DEPLOY_SHIMS_DROPPED=; __preflight_shims'
  [ -z "$output" ]
}

@test "manifest: a row counts as installed only when all its commands are on PATH" {
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\n' >"$TMP_HOME/bin/ftee" && chmod +x "$TMP_HOME/bin/ftee"
  run _lib "PATH='$TMP_HOME/bin':\$PATH
    manifest_cmds_present ftee && echo one
    manifest_cmds_present ftee,dircnt-missing-here || echo partial
    manifest_cmds_present - || echo dash"
  [ "$output" = $'one\npartial\ndash' ]
}

# --- display: SDDM theme by greeter ----------------------------------------

_display() { # run 78-display.sh functions with a fake greeter and themes dir
  mkdir -p "$TMP_HOME/themes"
  _lib "SDDM_GREETER_QT6='$TMP_HOME/sddm-greeter-qt6' SDDM_THEMES='$TMP_HOME/themes'; . '$DEPLOY_ROOT/steps/78-display.sh'; $1"
}

@test "display: the Qt 6 greeter gets our theme in the drop-in" {
  printf '#!/bin/sh\n' >"$TMP_HOME/sddm-greeter-qt6" && chmod +x "$TMP_HOME/sddm-greeter-qt6"
  run _display "display_sddm_dropin '$TMP_HOME/out'"
  [ "$status" -eq 0 ]
  grep -qx 'Current=Gently-Blur-SDDM-6' "$TMP_HOME/out"
  # everything else is the vendored file
  diff <(grep -v '^Current=' "$DEPLOY_ROOT/sddm/zz-shell.conf") <(grep -v '^Current=' "$TMP_HOME/out")
}

@test "display: the drop-in raises X's open-file limit and keeps it off the network" {
  grep -qx 'ServerArguments=-nolisten tcp -lf 65536' <(sed -n '/^\[X11\]/,$p' "$DEPLOY_ROOT/sddm/zz-shell.conf")
}

@test "display: SDDM < 0.21 (no Qt 6 greeter) gets breeze, or the built-in default without it" {
  mkdir -p "$TMP_HOME/themes/breeze"
  run _display "display_sddm_dropin '$TMP_HOME/out'"
  [ "$status" -eq 0 ]
  grep -qx 'Current=breeze' "$TMP_HOME/out"
  rmdir "$TMP_HOME/themes/breeze"
  run _display "display_sddm_dropin '$TMP_HOME/out'"
  grep -qx 'Current=' "$TMP_HOME/out"
}

@test "display: this host's greeter.conf is installed, and a host without one is left alone" {
  local conf="$TMP_HOME/etc/greeter.conf" src="$TMP_HOME/shell/provision/greeter"
  local pre="SHELL_ROOT='$TMP_HOME/shell' DISPLAYD_GREETER_CONF='$conf'; as_root() { while [ \$# -gt 0 ]; do case \$1 in -o|-g) shift 2;; *) a+=(\"\$1\"); shift;; esac; done; \"\${a[@]}\"; }"
  mkdir -p "$src"
  printf 'primary = X\n' >"$src/some-other-host.conf"
  run _display "$pre; display_greeter_conf"
  [ "$status" -eq 0 ]
  [ ! -e "$conf" ]
  printf 'primary = DP-0\n' >"$src/$(uname -n | cut -d. -f1).conf"
  DRY_RUN=1 run _display "$pre; display_greeter_conf"
  [ ! -e "$conf" ]
  run _display "$pre; display_greeter_conf"
  [ "$status" -eq 0 ]
  [ "$(cat "$conf")" = "primary = DP-0" ]
}

# --- preflight: pending upgrades ---------------------------------------------

# __preflight_upgrades with a stub apt-get that simulates N upgrades.
_preflight_upgrades() {
  mkdir -p "$TMP_HOME/bin"
  cat >"$TMP_HOME/bin/apt-get" <<STUB
#!/bin/sh
echo "\$*" >>"$TMP_HOME/apt.calls"
i=0; while [ \$i -lt ${UPGRADES:-0} ]; do echo "Inst pkg\$i [1.0] (1.1 Ubuntu:24.04/noble-updates [amd64])"; i=\$((i+1)); done
echo "Conf pkg0 (1.1 Ubuntu:24.04/noble-updates [amd64])"
STUB
  chmod +x "$TMP_HOME/bin/apt-get"
  PATH="$TMP_HOME/bin:$PATH" PREFLIGHT_REBOOT_FILE="$TMP_HOME/reboot-required" \
    _lib ". '$DEPLOY_ROOT/steps/10-preflight.sh' && __preflight_upgrades"
}

@test "preflight: counts pending upgrades from a simulated apt run, never upgrading" {
  UPGRADES=3 run _preflight_upgrades
  [ "$status" -eq 0 ]
  [[ "$output" == *"upgrades"*"3 pending (sudo apt update && sudo apt full-upgrade)"* ]]
  grep -q -- '-s -o Debug::NoLocking=1 dist-upgrade' "$TMP_HOME/apt.calls"
}

@test "preflight: a pending reboot is named; nothing pending says so" {
  touch "$TMP_HOME/reboot-required"
  UPGRADES=0 run _preflight_upgrades
  [[ "$output" == *"0 pending, reboot required"* ]]
  rm "$TMP_HOME/reboot-required"
  UPGRADES=0 run _preflight_upgrades
  [[ "$output" == *"upgrades"*"none pending"* ]]
}

# --- display: i3 as SDDM's preselected session -------------------------------

# display_sddm_session against a fake state file: as_root runs as the test
# user and install is a stub that copies (no sddm user here).
_session() {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/xsessions"
  printf '#!/bin/sh\nfor a; do src=$dst; dst=$a; done; cp "$src" "$dst"; echo "install $*" >>"%s/calls"\n' "$TMP_HOME" >"$TMP_HOME/bin/install"
  chmod +x "$TMP_HOME/bin/install"
  PATH="$TMP_HOME/bin:$PATH" USER=me _lib "SDDM_STATE='$TMP_HOME/state.conf' SDDM_I3_SESSION='$TMP_HOME/xsessions/i3.desktop'
    . '$DEPLOY_ROOT/steps/78-display.sh'; as_root() { \"\$@\"; }; display_sddm_session"
}

@test "display: SDDM with no recorded session gets i3 preselected, root-only and owned by sddm" {
  mkdir -p "$TMP_HOME/xsessions" && touch "$TMP_HOME/xsessions/i3.desktop"
  run _session
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ "$(cat "$TMP_HOME/state.conf")" = $'[Last]\nSession='"$TMP_HOME"$'/xsessions/i3.desktop\nUser=me' ]
  grep -q -- '-m 0600 -o sddm -g sddm' "$TMP_HOME/calls"
}

@test "display: a session already recorded is left alone; a recorded user is kept" {
  mkdir -p "$TMP_HOME/xsessions" && touch "$TMP_HOME/xsessions/i3.desktop"
  printf '[Last]\nSession=/usr/share/xsessions/plasma.desktop\nUser=other\n' >"$TMP_HOME/state.conf"
  run _session
  [[ "$output" == *"a last session is recorded"* ]]
  grep -qx 'Session=/usr/share/xsessions/plasma.desktop' "$TMP_HOME/state.conf"
  printf '[Last]\nUser=other\n' >"$TMP_HOME/state.conf"
  run _session
  grep -qx 'User=other' "$TMP_HOME/state.conf"
  grep -qx "Session=$TMP_HOME/xsessions/i3.desktop" "$TMP_HOME/state.conf"
}

@test "display: without i3 installed the session is skipped" {
  run _session
  [[ "$output" == *"i3 not installed"* ]]
  [ ! -e "$TMP_HOME/state.conf" ]
}

# --- packages: Alacritty from apt on desktops, never over another build -----

@test "manifest: alacritty is an apt row for full-tier hosts outside WSL" {
  run awk -F'\t+' '$1 == "alacritty" { print $2, $3, $4, $6 }' "$DEPLOY_ROOT/manifest/packages.tsv"
  [ "$output" = "full apt alacritty nowsl" ]
}

@test "packages: a command already on PATH from another build is not shadowed by apt" {
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\n' >"$TMP_HOME/bin/alacritty" && chmod +x "$TMP_HOME/bin/alacritty"
  # alacritty is on PATH (a cargo build); nothing else from apt is missing.
  DRY_RUN=1 run _lib "PATH='$TMP_HOME/bin':\$PATH; . '$DEPLOY_ROOT/steps/20-packages.sh'
    manifest_rows() { printf 'alacritty\tfull\tapt\talacritty\t-\n'; }
    apt_missing() { ((\$#)) && printf '%s\n' \"\$@\"; return 0; }
    step_run"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  # The planned line is "apt install (N)"; "non-apt installs" must not count.
  [[ "$output" != *"apt install ("* ]] || { printf '%s\n' "$output"; false; }
  [[ "$output" == *"1 via non-apt installs"* ]]
}

@test "toolsets: a uv row with a git SOURCE installs --from git+URL" {
  mkdir -p "$TMP_HOME/ts"
  printf 'songs\t-\thttps://github.com/o/songs\n' >"$TMP_HOME/ts/uv.list"
  run _toolsets
  [ "$status" -eq 0 ]
  grep -qx "uv tool install --from git+https://github.com/o/songs songs" "$TMP_HOME/calls"
}

@test "toolsets: with pipx itself broken, uv still takes over its links and the orphaned venv goes" {
  mkdir -p "$TMP_HOME/ts" "$TMP_HOME/ubin" "$TMP_HOME/pipxhome/venvs/ut/bin"
  printf 'ut\t-\n' >"$TMP_HOME/ts/uv.list"
  ln -s "$TMP_HOME/pipxhome/venvs/ut/bin/ut" "$TMP_HOME/ubin/ut"
  printf 'ut\tut\n' >"$TMP_HOME/clash"
  PIPX_BROKEN=1 PIPX_HOME="$TMP_HOME/pipxhome" UV_TOOL_BIN_DIR="$TMP_HOME/ubin" run _toolsets
  [ "$status" -eq 0 ]
  grep -qx "uv tool install --force ut" "$TMP_HOME/calls"
  ! grep -q "^pipx uninstall" "$TMP_HOME/calls"
  [ ! -e "$TMP_HOME/pipxhome/venvs/ut" ]
  [[ "$output" =~ "replaced the pipx/pip copy" ]]
}

@test "tools: install_awscli runs AWS's installer per user, and --update when aws is present" {
  local b=$TMP_HOME/awsbin z=$TMP_HOME/zip
  mkdir -p "$b" "$z/aws"
  printf '#!/bin/sh\necho "install $*" >>"%s"\n' "$TMP_HOME/calls" >"$z/aws/install"
  chmod +x "$z/aws/install"
  (cd "$z" && zip -qr "$TMP_HOME/awscliv2.zip" aws)
  cat >"$b/curl" <<SH
#!/bin/sh
for a; do case \$prev in -o) out=\$a ;; esac; prev=\$a; last=\$a; done
echo "curl \$*" >>'$TMP_HOME/calls'; cp '$TMP_HOME/awscliv2.zip' "\$out"
SH
  chmod +x "$b/curl"
  run env PATH="$b:/usr/bin:/bin" bash -c "HOME='$TMP_HOME' DEPLOY_LOG='$TMP_HOME/deploy.log' NO_COLOR=1 DRY_RUN=0 DEPLOY_ROOT='$DEPLOY_ROOT' bash -c \". '$DEPLOY_ROOT/lib/ui.sh' && . '$DEPLOY_ROOT/lib/core.sh' && . '$DEPLOY_ROOT/steps/30-tools.sh' && install_awscli aws\""
  [ "$status" -eq 0 ]
  grep -qE "^curl .* https://awscli.amazonaws.com/awscli-exe-linux-(x86_64|aarch64).zip -o " "$TMP_HOME/calls"
  grep -qx "install -i $TMP_HOME/.local/aws-cli -b $TMP_HOME/.local/bin" "$TMP_HOME/calls"
  printf '#!/bin/sh\n' >"$b/aws" && chmod +x "$b/aws"
  run env PATH="$b:/usr/bin:/bin" bash -c "HOME='$TMP_HOME' DEPLOY_LOG='$TMP_HOME/deploy.log' NO_COLOR=1 DRY_RUN=0 DEPLOY_ROOT='$DEPLOY_ROOT' bash -c \". '$DEPLOY_ROOT/lib/ui.sh' && . '$DEPLOY_ROOT/lib/core.sh' && . '$DEPLOY_ROOT/steps/30-tools.sh' && install_awscli aws\""
  [ "$status" -eq 0 ]
  grep -qx "install -i $TMP_HOME/.local/aws-cli -b $TMP_HOME/.local/bin --update" "$TMP_HOME/calls"
}

@test "power step: a peripheral's battery (scope Device) is not the machine's" {
  local ps="$TMP_HOME/ps"
  mkdir -p "$ps/hidpp_battery_0"
  printf 'Battery\n' >"$ps/hidpp_battery_0/type"
  printf 'Device\n' >"$ps/hidpp_battery_0/scope"
  run _lib "export POWERD_SUPPLY_DIR='$ps'; . '$DEPLOY_ROOT/steps/79-power.sh' && power_has_battery"
  [ "$status" -eq 1 ]
  mkdir -p "$ps/BAT0"
  printf 'Battery\n' >"$ps/BAT0/type"
  printf 'System\n' >"$ps/BAT0/scope"
  run _lib "export POWERD_SUPPLY_DIR='$ps'; . '$DEPLOY_ROOT/steps/79-power.sh' && power_has_battery"
  [ "$status" -eq 0 ]
}

# earlyoom step with stubs: an earlyoom binary, systemctl (enabled/active once
# asked, restarts logged), sudo that runs its command, install that copies
# without changing the owner; the defaults file in $TMP_HOME.
_earlyoom_step() {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/st"
  cat >"$TMP_HOME/bin/systemctl" <<SH
#!/bin/sh
echo "\$*" >>"$TMP_HOME/systemctl.log"
case "\$*" in
  "is-enabled -q earlyoom.service") [ -e "$TMP_HOME/st/enabled" ] ;;
  "is-active -q earlyoom.service") [ -e "$TMP_HOME/st/enabled" ] ;;
  "enable --now earlyoom.service") touch "$TMP_HOME/st/enabled" ;;
  "is-enabled -q systemd-oomd.service" | "is-active -q systemd-oomd.service") [ -e "$TMP_HOME/st/oomd" ] ;;
  "mask --now systemd-oomd.service systemd-oomd.socket") rm "$TMP_HOME/st/oomd" ;;
esac
SH
  printf '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$TMP_HOME/bin/sudo"
  printf '#!/bin/sh\nfor a; do :; done\neval "src=\\${$(($#-1))}"\ncp "$src" "$a"\n' >"$TMP_HOME/bin/install"
  printf '#!/bin/sh\n' >"$TMP_HOME/bin/earlyoom"
  chmod +x "$TMP_HOME/bin/"*
  _lib "DEPLOY_WSL=0; SHELL_WSL=0; EARLYOOM_DEFAULTS='$TMP_HOME/earlyoom'; EARLYOOM_CMD='${EARLYOOM_CMD:-earlyoom}'; export PATH='$TMP_HOME/bin':\$PATH
    . '$DEPLOY_ROOT/steps/67-earlyoom.sh' && step_run"
}

@test "earlyoom step: writes memory-only arguments, restarts and enables it; a second run changes nothing" {
  printf 'EARLYOOM_ARGS="-r 3600"\n' >"$TMP_HOME/earlyoom"
  run _earlyoom_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -q "^EARLYOOM_ARGS=\"-m 5 -s 100 -r 0 --prefer '(^|/)(ffmpeg|" "$TMP_HOME/earlyoom"
  grep -q 'restart earlyoom.service' "$TMP_HOME/systemctl.log"
  grep -q 'enable --now earlyoom.service' "$TMP_HOME/systemctl.log"
  : >"$TMP_HOME/systemctl.log"
  run _earlyoom_step
  [ "$status" -eq 0 ]
  [[ $output == *'enabled, running'* ]]
  ! grep -qE 'restart|enable --now' "$TMP_HOME/systemctl.log"
}

@test "earlyoom step: masks systemd-oomd once, only after earlyoom runs" {
  mkdir -p "$TMP_HOME/st" && : >"$TMP_HOME/st/oomd"
  DRY_RUN=1 run _earlyoom_step
  [[ $output == *systemd-oomd*mask* ]]
  [ -e "$TMP_HOME/st/oomd" ]
  run _earlyoom_step
  [ "$status" -eq 0 ]
  [ ! -e "$TMP_HOME/st/oomd" ]
  grep -nE 'enable --now|mask --now' "$TMP_HOME/systemctl.log" | tail -2 | tr '\n' ' ' | grep -q 'enable.*mask'
  : >"$TMP_HOME/systemctl.log"
  run _earlyoom_step
  [ "$status" -eq 0 ]
  ! grep -q mask "$TMP_HOME/systemctl.log"
}

@test "earlyoom step: installs the package when it is missing, then configures it" {
  mkdir -p "$TMP_HOME/bin"
  # apt-get "installs" the command the step looks for
  printf '#!/bin/sh\necho "apt-get $*" >>"%s/apt.log"\nprintf "#!/bin/sh\\n" >"%s/bin/earlyoom-missing"\nchmod +x "%s/bin/earlyoom-missing"\n' \
    "$TMP_HOME" "$TMP_HOME" "$TMP_HOME" >"$TMP_HOME/bin/apt-get"
  chmod +x "$TMP_HOME/bin/apt-get"
  EARLYOOM_CMD=earlyoom-missing run _earlyoom_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -q 'apt-get install -y --no-install-recommends earlyoom' "$TMP_HOME/apt.log"
  grep -q 'enable --now earlyoom.service' "$TMP_HOME/systemctl.log"
}

@test "earlyoom step: a failed install fails the step" {
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\nexit 100\n' >"$TMP_HOME/bin/apt-get"
  chmod +x "$TMP_HOME/bin/apt-get"
  EARLYOOM_CMD=earlyoom-missing run _earlyoom_step
  [ "$status" -ne 0 ]
  [[ $output == *'apt install failed'* ]]
  [ ! -e "$TMP_HOME/earlyoom" ]
}

@test "earlyoom step: dry run plans the install" {
  EARLYOOM_CMD=earlyoom-missing DRY_RUN=1 run _earlyoom_step
  [ "$status" -eq 0 ]
  [[ $output == *'apt install'* ]]
}

@test "earlyoom step: skipped under WSL" {
  run _lib "DEPLOY_WSL=1; SHELL_WSL=1; . '$DEPLOY_ROOT/steps/67-earlyoom.sh' && step_run"
  [ "$status" -eq 0 ]
  [[ $output == *'not under WSL'* ]]
}

# sunshine step with stubs: os-release, curl that writes a key, gpg that
# passes it through, sudo that runs its command, dpkg-query/apt-cache/apt-get
# backed by marker files in $TMP_HOME/pkg, and a user systemctl backed by
# $TMP_HOME/st (graphical-session.target is up when st/session exists). The
# keyring and source land in $TMP_HOME/keyrings and $TMP_HOME/sources.
_sunshine_step() {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/st" "$TMP_HOME/pkg"
  [ -e "$TMP_HOME/os-release" ] || printf 'ID=ubuntu\nVERSION_CODENAME=noble\n' >"$TMP_HOME/os-release"
  cat >"$TMP_HOME/bin/curl" <<SH
#!/bin/sh
echo "curl \$*" >>"$TMP_HOME/cmd.log"
while [ \$# -gt 0 ]; do [ "\$1" = -o ] && { echo KEY >"\$2"; exit 0; }; shift; done
SH
  printf '#!/bin/sh\ncat\n' >"$TMP_HOME/bin/gpg"
  printf '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$TMP_HOME/bin/sudo"
  cat >"$TMP_HOME/bin/dpkg-query" <<SH
#!/bin/sh
for p; do :; done
[ -e "$TMP_HOME/pkg/\$p" ] && printf installed
SH
  cat >"$TMP_HOME/bin/apt-cache" <<SH
#!/bin/sh
[ -e "$TMP_HOME/nocandidate" ] || echo "  Candidate: 1.0"
SH
  cat >"$TMP_HOME/bin/apt-get" <<SH
#!/bin/sh
echo "apt-get \$*" >>"$TMP_HOME/cmd.log"
for p; do :; done
case "\$*" in *install*) touch "$TMP_HOME/pkg/\$p" ;; esac
SH
  cat >"$TMP_HOME/bin/systemctl" <<SH
#!/bin/sh
echo "systemctl \$*" >>"$TMP_HOME/cmd.log"
case "\$*" in
  "--user show-environment") ;;
  "--user is-enabled -q "*) [ -e "$TMP_HOME/st/enabled" ] ;;
  "--user enable "*) touch "$TMP_HOME/st/enabled" ;;
  "--user is-active -q graphical-session.target") [ -e "$TMP_HOME/st/session" ] ;;
  "--user is-active -q "*) [ -e "$TMP_HOME/st/started" ] ;;
  "--user start "*) touch "$TMP_HOME/st/started" ;;
esac
SH
  chmod +x "$TMP_HOME/bin/"*
  _lib "GUI=\${GUI:-1}; DEPLOY_WSL=0; SHELL_WSL=0; SUNSHINE_OS_RELEASE='$TMP_HOME/os-release'
    export APT_KEYRINGS_DIR='$TMP_HOME/keyrings' APT_SOURCES_DIR='$TMP_HOME/sources' PATH='$TMP_HOME/bin':\$PATH
    . '$DEPLOY_ROOT/steps/77-sunshine.sh' && step_run"
}

@test "sunshine step: adds the repo, installs setcap then sunshine, enables and starts the unit; a second run changes nothing" {
  mkdir -p "$TMP_HOME/st" && touch "$TMP_HOME/st/session"
  run _sunshine_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ "$(cat "$TMP_HOME/keyrings/lizardbyte-stable.gpg")" = KEY ]
  [ "$(cat "$TMP_HOME/sources/lizardbyte-stable.list")" = "deb [signed-by=$TMP_HOME/keyrings/lizardbyte-stable.gpg] https://dl.cloudsmith.io/public/lizardbyte/stable/deb/ubuntu noble main" ]
  grep -q 'curl .*/gpg.04C871E8D308324E.key' "$TMP_HOME/cmd.log"
  grep -q '^apt-get update$' "$TMP_HOME/cmd.log"
  run grep -o 'install -y --no-install-recommends [a-z0-9-]*' "$TMP_HOME/cmd.log"
  [ "$output" = $'install -y --no-install-recommends libcap2-bin\ninstall -y --no-install-recommends sunshine' ]
  grep -q 'systemctl --user enable app-dev.lizardbyte.app.Sunshine.service' "$TMP_HOME/cmd.log"
  grep -q 'systemctl --user start app-dev.lizardbyte.app.Sunshine.service' "$TMP_HOME/cmd.log"
  : >"$TMP_HOME/cmd.log"
  run _sunshine_step
  [ "$status" -eq 0 ]
  [[ $output == *'enabled'* && $output == *'running'* ]]
  ! grep -qE 'curl|apt-get|--user (enable|start)' "$TMP_HOME/cmd.log"
}

@test "sunshine step: rewrites the source a host got from LizardByte's setup script" {
  mkdir -p "$TMP_HOME/sources" "$TMP_HOME/keyrings"
  echo KEY >"$TMP_HOME/keyrings/lizardbyte-stable.gpg"
  echo 'deb [signed-by=/usr/share/keyrings/lizardbyte-stable-archive-keyring.gpg] https://dl.cloudsmith.io/public/lizardbyte/stable/deb/ubuntu noble main' \
    >"$TMP_HOME/sources/lizardbyte-stable.list"
  run _sunshine_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -q "signed-by=$TMP_HOME/keyrings/lizardbyte-stable.gpg" "$TMP_HOME/sources/lizardbyte-stable.list"
}

@test "sunshine step: debian uses its own repo path; enabled but not started without a graphical session" {
  printf 'ID=debian\nVERSION_CODENAME=trixie\n' >"$TMP_HOME/os-release"
  run _sunshine_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  grep -q 'stable/deb/debian trixie main$' "$TMP_HOME/sources/lizardbyte-stable.list"
  grep -q 'systemctl --user enable ' "$TMP_HOME/cmd.log"
  ! grep -q 'systemctl --user start ' "$TMP_HOME/cmd.log"
  [[ $output == *'starts with the next one'* ]]
}

@test "sunshine step: no install candidate fails the step" {
  touch "$TMP_HOME/nocandidate"
  run _sunshine_step
  [ "$status" -ne 0 ]
  [[ $output == *'no install candidate'* ]]
  ! grep -q 'systemctl --user enable' "$TMP_HOME/cmd.log"
}

@test "sunshine step: a dry run plans everything and changes nothing" {
  DRY_RUN=1 run _sunshine_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ ! -e "$TMP_HOME/sources/lizardbyte-stable.list" ]
  ! grep -qE 'curl|apt-get|--user (enable|start)' "$TMP_HOME/cmd.log" 2>/dev/null
}

@test "sunshine step: skipped without a graphical session, under WSL or on another distro" {
  GUI=0 run _sunshine_step
  [ "$status" -eq 0 ]
  [[ $output == *'no graphical session'* ]]
  run _lib "GUI=1; DEPLOY_WSL=1; SHELL_WSL=1; . '$DEPLOY_ROOT/steps/77-sunshine.sh' && step_run"
  [[ $output == *'no graphical session'* ]]
  printf 'ID=fedora\nVERSION_CODENAME=\n' >"$TMP_HOME/os-release"
  run _sunshine_step
  [ "$status" -eq 0 ]
  [[ $output == *'no LizardByte repo'* ]]
  [ ! -e "$TMP_HOME/cmd.log" ] || ! grep -q apt-get "$TMP_HOME/cmd.log"
}

# git step: $TMP_HOME/git-version is what git reports, $TMP_HOME/git-next what apt-get installs.
_git_step() {
  mkdir -p "$TMP_HOME/bin"
  [ -e "$TMP_HOME/os-release" ] || printf 'ID=ubuntu\nVERSION_CODENAME=resolute\n' >"$TMP_HOME/os-release"
  [ -e "$TMP_HOME/git-version" ] || echo 2.53.0 >"$TMP_HOME/git-version"
  [ -e "$TMP_HOME/git-next" ] || echo 2.56.1 >"$TMP_HOME/git-next"
  : >"$TMP_HOME/cmd.log"
  cat >"$TMP_HOME/bin/curl" <<SH
#!/bin/sh
echo "curl \$*" >>"$TMP_HOME/cmd.log"
case "\$*" in */Release) [ ! -e "$TMP_HOME/norelease" ]; exit ;; esac
while [ \$# -gt 0 ]; do [ "\$1" = -o ] && { echo KEY >"\$2"; exit 0; }; shift; done
SH
  printf '#!/bin/sh\ncat\n' >"$TMP_HOME/bin/gpg"
  printf '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$TMP_HOME/bin/sudo"
  printf '#!/bin/sh\necho "git version $(cat "%s/git-version")"\n' "$TMP_HOME" >"$TMP_HOME/bin/git"
  cat >"$TMP_HOME/bin/apt-get" <<SH
#!/bin/sh
echo "apt-get \$*" >>"$TMP_HOME/cmd.log"
case "\$*" in *install*) cp "$TMP_HOME/git-next" "$TMP_HOME/git-version" ;; esac
SH
  chmod +x "$TMP_HOME/bin/"*
  _lib "GIT_OS_RELEASE='$TMP_HOME/os-release'
    export APT_KEYRINGS_DIR='$TMP_HOME/keyrings' APT_SOURCES_DIR='$TMP_HOME/sources' PATH='$TMP_HOME/bin':\$PATH
    . '$DEPLOY_ROOT/steps/21-git.sh' && step_run"
}

@test "git step: an old git is upgraded from the git-core PPA; a second run changes nothing" {
  DRY_RUN=1 run _git_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [[ $output == *'2.53.0 -> 2.54 or newer'* ]]
  [ ! -s "$TMP_HOME/cmd.log" ] && [ ! -e "$TMP_HOME/sources/git-core.list" ]
  run _git_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ "$(cat "$TMP_HOME/sources/git-core.list")" = "deb [signed-by=$TMP_HOME/keyrings/git-core.gpg] https://ppa.launchpadcontent.net/git-core/ppa/ubuntu resolute main" ]
  grep -q 'curl .*search=0xF911AB184317630C59970973E363C90F8F1B6217' "$TMP_HOME/cmd.log"
  grep -q 'apt-get install -y --no-install-recommends git$' "$TMP_HOME/cmd.log"
  run _git_step
  [ "$status" -eq 0 ]
  [[ $output == *2.56.1* ]]
  [ ! -s "$TMP_HOME/cmd.log" ]
}

@test "git step: no source for a release the PPA lacks or for Debian; a git that stays old fails" {
  touch "$TMP_HOME/norelease"
  run _git_step
  [ "$status" -eq 0 ]
  [[ $output == *'nothing for resolute'* ]]
  [ ! -e "$TMP_HOME/sources/git-core.list" ]
  printf 'ID=debian\nVERSION_CODENAME=trixie\n' >"$TMP_HOME/os-release"
  run _git_step
  [ "$status" -eq 0 ]
  [[ $output == *'Ubuntu only'* ]]
  [ ! -s "$TMP_HOME/cmd.log" ]
  rm "$TMP_HOME/os-release" "$TMP_HOME/norelease"
  echo 2.53.0 >"$TMP_HOME/git-next"
  run _git_step
  [ "$status" -ne 0 ]
  [[ $output == *'still 2.53.0'* ]]
}

# tailscale step with stubs like the sunshine step's; tailscaled is enabled and
# running once $TMP_HOME/st/up exists, logged in once $TMP_HOME/st/login does.
_tailscale_step() {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/st" "$TMP_HOME/pkg" "$TMP_HOME/systemd"
  [ -e "$TMP_HOME/os-release" ] || printf 'ID=ubuntu\nVERSION_CODENAME=resolute\n' >"$TMP_HOME/os-release"
  cat >"$TMP_HOME/bin/curl" <<SH
#!/bin/sh
echo "curl \$*" >>"$TMP_HOME/cmd.log"
while [ \$# -gt 0 ]; do [ "\$1" = -o ] && { echo KEY >"\$2"; exit 0; }; shift; done
SH
  printf '#!/bin/sh\ncat\n' >"$TMP_HOME/bin/gpg"
  printf '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$TMP_HOME/bin/sudo"
  printf '#!/bin/sh\nfor p; do :; done\n[ -e "%s/pkg/$p" ] && printf installed\n' "$TMP_HOME" >"$TMP_HOME/bin/dpkg-query"
  printf '#!/bin/sh\n[ -e "%s/nocandidate" ] || echo "  Candidate: 1.0"\n' "$TMP_HOME" >"$TMP_HOME/bin/apt-cache"
  printf '#!/bin/sh\n[ -e "%s/st/login" ]\n' "$TMP_HOME" >"$TMP_HOME/bin/tailscale"
  cat >"$TMP_HOME/bin/apt-get" <<SH
#!/bin/sh
echo "apt-get \$*" >>"$TMP_HOME/cmd.log"
for p; do :; done
case "\$*" in *install*) touch "$TMP_HOME/pkg/\$p" ;; esac
SH
  cat >"$TMP_HOME/bin/systemctl" <<SH
#!/bin/sh
echo "systemctl \$*" >>"$TMP_HOME/cmd.log"
case "\$*" in
  "is-enabled -q "* | "is-active -q "*) [ -e "$TMP_HOME/st/up" ] ;;
  "enable --now tailscaled.service") touch "$TMP_HOME/st/up" ;;
esac
SH
  chmod +x "$TMP_HOME/bin/"*
  _lib "DEPLOY_WSL=0; SHELL_WSL=0; TAILSCALE_OS_RELEASE='$TMP_HOME/os-release'; SYSTEMD_RUN_DIR='$TMP_HOME/systemd'
    export APT_KEYRINGS_DIR='$TMP_HOME/keyrings' APT_SOURCES_DIR='$TMP_HOME/sources' PATH='$TMP_HOME/bin':\$PATH
    . '$DEPLOY_ROOT/steps/68-tailscale.sh' && step_run; rc=\$?; printf 'NOTE %s\n' \"\${SUM_NOTES[@]}\"; exit \$rc"
}

@test "tailscale step: adds the repo, installs, enables tailscaled and says to log in; a second run changes nothing" {
  run _tailscale_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [[ $output == *'NOTE Tailscale is not connected'* ]]
  [ "$(cat "$TMP_HOME/sources/tailscale.list")" = "deb [signed-by=$TMP_HOME/keyrings/tailscale.gpg] https://pkgs.tailscale.com/stable/ubuntu resolute main" ]
  grep -q 'curl .*pkgs.tailscale.com/stable/ubuntu/resolute.asc' "$TMP_HOME/cmd.log"
  grep -q 'apt-get install -y --no-install-recommends tailscale$' "$TMP_HOME/cmd.log"
  grep -q 'systemctl enable --now tailscaled.service' "$TMP_HOME/cmd.log"
  : >"$TMP_HOME/cmd.log"
  touch "$TMP_HOME/st/login"
  run _tailscale_step
  [ "$status" -eq 0 ]
  [[ $output == *'enabled, running'* && $output != *'not connected'* ]]
  ! grep -qE 'curl|apt-get|enable --now' "$TMP_HOME/cmd.log"
}

@test "tailscale step: rewrites the source install.sh wrote; debian uses its own repo path" {
  printf 'ID=debian\nVERSION_CODENAME=trixie\n' >"$TMP_HOME/os-release"
  mkdir -p "$TMP_HOME/sources"
  echo 'deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] https://pkgs.tailscale.com/stable/debian trixie main' \
    >"$TMP_HOME/sources/tailscale.list"
  run _tailscale_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ "$(cat "$TMP_HOME/sources/tailscale.list")" = "deb [signed-by=$TMP_HOME/keyrings/tailscale.gpg] https://pkgs.tailscale.com/stable/debian trixie main" ]
}

@test "tailscale step: a dry run plans everything and changes nothing; an old go build is named" {
  mkdir -p "$TMP_HOME/go/bin" && touch "$TMP_HOME/go/bin/tailscale"
  DRY_RUN=1 HOME=$TMP_HOME run _tailscale_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [[ $output == *'go/bin/tailscale'* && $output == *'enable and start'* ]]
  [ ! -e "$TMP_HOME/sources/tailscale.list" ]
  ! grep -qE 'curl|apt-get|enable --now' "$TMP_HOME/cmd.log"
}

@test "tailscale step: no install candidate fails; skipped under WSL and on another distro" {
  touch "$TMP_HOME/nocandidate"
  run _tailscale_step
  [ "$status" -ne 0 ]
  [[ $output == *'no install candidate'* ]]
  run _lib "DEPLOY_WSL=1; SHELL_WSL=1; . '$DEPLOY_ROOT/steps/68-tailscale.sh' && step_run"
  [ "$status" -eq 0 ]
  [[ $output == *'not under WSL'* ]]
  printf 'ID=fedora\nVERSION_CODENAME=\n' >"$TMP_HOME/os-release"
  run _tailscale_step
  [ "$status" -eq 0 ]
  [[ $output == *'no Tailscale repo'* ]]
}

# thumbnails step with stubs: bwrap that starts only once the profile is
# "loaded" (apparmor_parser -r touches a marker), sudo that runs its command,
# install that copies; the sysctl, profile and fail cache in $TMP_HOME.
_thumbnails_stubs() {
  mkdir -p "$TMP_HOME/bin"
  printf '#!/bin/sh\n[ -e "%s/loaded" ]\n' "$TMP_HOME" >"$TMP_HOME/bin/bwrap"
  printf '#!/bin/sh\necho "$*" >>"%s/parser.log"\ntouch "%s/loaded"\n' "$TMP_HOME" "$TMP_HOME" >"$TMP_HOME/bin/apparmor_parser"
  printf '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$TMP_HOME/bin/sudo"
  printf '#!/bin/sh\nfor a; do :; done\neval "src=\\${$(($#-1))}"\ncp "$src" "$a"\n' >"$TMP_HOME/bin/install"
  chmod +x "$TMP_HOME/bin/"*
}

_thumbnails_run() {
  _lib "DEPLOY_WSL=0; SHELL_WSL=0; GUI=${GUI:-1}; BWRAP_BIN='$TMP_HOME/bin/bwrap'
    BWRAP_PROFILE='$TMP_HOME/bwrap.profile'; USERNS_RESTRICT='$TMP_HOME/restrict'
    THUMBNAIL_FAIL_DIR='$TMP_HOME/.cache/thumbnails/fail'; export PATH='$TMP_HOME/bin':\$PATH
    . '$DEPLOY_ROOT/steps/77-thumbnails.sh' && step_run"
}

_thumbnails_step() {
  _thumbnails_stubs
  _thumbnails_run
}

@test "thumbnails step: installs and loads the bwrap profile, clears failures; a second run changes nothing" {
  echo 1 >"$TMP_HOME/restrict"
  mkdir -p "$TMP_HOME/.cache/thumbnails/fail/gnome-thumbnail-factory"
  touch "$TMP_HOME/.cache/thumbnails/fail/gnome-thumbnail-factory/x.png"
  run _thumbnails_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  cmp -s "$DEPLOY_ROOT/apparmor/bwrap" "$TMP_HOME/bwrap.profile"
  [ "$(cat "$TMP_HOME/parser.log")" = "-r $TMP_HOME/bwrap.profile" ]
  [ ! -e "$TMP_HOME/.cache/thumbnails/fail" ]
  run _thumbnails_step
  [ "$status" -eq 0 ]
  [[ $output == *'installed, bwrap starts'* ]]
  [ "$(wc -l <"$TMP_HOME/parser.log")" -eq 1 ]
}

@test "thumbnails step: skipped where user namespaces are not restricted" {
  echo 0 >"$TMP_HOME/restrict"
  run _thumbnails_step
  [ "$status" -eq 0 ]
  [[ $output == *'not restricted here'* ]]
  [ ! -e "$TMP_HOME/bwrap.profile" ]
}

@test "thumbnails step: skipped without a graphical session" {
  echo 1 >"$TMP_HOME/restrict"
  GUI=0 run _thumbnails_step
  [ "$status" -eq 0 ]
  [[ $output == *'no graphical session'* ]]
  [ ! -e "$TMP_HOME/bwrap.profile" ]
}

@test "thumbnails step: a dry run plans the profile and changes nothing" {
  echo 1 >"$TMP_HOME/restrict"
  DRY_RUN=1 run _thumbnails_step
  [ "$status" -eq 0 ]
  [[ $output == *'load it, clear'* ]]
  [ ! -e "$TMP_HOME/bwrap.profile" ] && [ ! -e "$TMP_HOME/parser.log" ]
}

@test "thumbnails step: fails when bwrap still cannot start after loading" {
  echo 1 >"$TMP_HOME/restrict"
  _thumbnails_stubs
  printf '#!/bin/sh\nexit 1\n' >"$TMP_HOME/bin/bwrap"
  run _thumbnails_run
  [ "$status" -eq 1 ]
  [[ $output == *'still cannot create its namespace'* ]]
}

@test "thumbnails step: the shipped profile parses" {
  command -v apparmor_parser >/dev/null || skip "apparmor_parser not installed"
  run apparmor_parser --skip-kernel-load --skip-cache -I /etc/apparmor.d "$DEPLOY_ROOT/apparmor/bwrap"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

# wifi step with stubs: a fake sysfs (USB drivers, the rtw88 parameter), sudo
# that runs its command, install that copies, systemctl that logs (is-active
# succeeds once the watchdog was restarted); the modprobe, NetworkManager and
# watchdog files in $TMP_HOME.
_wifi_stubs() {
  mkdir -p "$TMP_HOME/bin" "$TMP_HOME/usb" "$TMP_HOME/nm" "$TMP_HOME/modprobe" "$TMP_HOME/sbin" "$TMP_HOME/units"
  printf '#!/bin/sh\nlog="%s/systemctl.log"\nif [ "$1" = is-active ]; then grep -qx "restart rtw88-watchdog.service" "$log" 2>/dev/null; exit; fi\necho "$*" >>"$log"\n' "$TMP_HOME" >"$TMP_HOME/bin/systemctl"
  printf '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$TMP_HOME/bin/sudo"
  printf '#!/bin/sh\nfor a; do :; done\neval "src=\\${$(($#-1))}"\ncp "$src" "$a"\n' >"$TMP_HOME/bin/install"
  chmod +x "$TMP_HOME/bin/"*
  echo N >"$TMP_HOME/lps"
  echo Y >"$TMP_HOME/usbmode"
}

_wifi_adapter() { mkdir -p "$TMP_HOME/usb/$1/5-4:1.0"; }

_wifi_run() {
  _lib "DEPLOY_WSL=0; SHELL_WSL=0; WIFI_USB_DRIVERS='$TMP_HOME/usb'
    WIFI_MODPROBE='$TMP_HOME/modprobe/rtw88.conf'; WIFI_NM_CONF='$TMP_HOME/nm/99-wifi-powersave-off.conf'
    WIFI_LPS_PARAM='$TMP_HOME/lps'; WIFI_USB_MODE_PARAM='$TMP_HOME/usbmode'; WIFI_WATCHDOG_BIN='$TMP_HOME/sbin/rtw88-watchdog'
    WIFI_WATCHDOG_UNIT='$TMP_HOME/units/rtw88-watchdog.service'; export PATH='$TMP_HOME/bin':\$PATH
    . '$DEPLOY_ROOT/steps/77-wifi.sh' && step_run"
}

@test "wifi step: with an rtw88 USB adapter, installs the files and the watchdog, sets the driver now; a second run changes nothing" {
  _wifi_stubs
  _wifi_adapter rtw_8822bu
  run _wifi_run
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  cmp -s "$DEPLOY_ROOT/modprobe/rtw88.conf" "$TMP_HOME/modprobe/rtw88.conf"
  cmp -s "$DEPLOY_ROOT/networkmanager/99-wifi-powersave-off.conf" "$TMP_HOME/nm/99-wifi-powersave-off.conf"
  [ "$(cat "$TMP_HOME/lps")" = Y ]
  [ "$(cat "$TMP_HOME/usbmode")" = N ]
  [[ $output == *'USB 2 mode'*'from the next replug'* ]]
  cmp -s "$DEPLOY_ROOT/wifi/rtw88-watchdog" "$TMP_HOME/sbin/rtw88-watchdog"
  cmp -s "$DEPLOY_ROOT/wifi/rtw88-watchdog.service" "$TMP_HOME/units/rtw88-watchdog.service"
  [ "$(cat "$TMP_HOME/systemctl.log")" = "reload NetworkManager.service
daemon-reload
enable rtw88-watchdog.service
restart rtw88-watchdog.service" ]
  run _wifi_run
  [ "$status" -eq 0 ]
  [[ $output == *'disable_lps_deep=Y, switch_usb_mode=N (rtw_8822bu)'* ]]
  [[ $output == *'off in the running driver'* ]]
  [[ $output == *'USB 3 switch'*'off in the loaded driver'* ]]
  [[ $output == *'wifi.powersave = 2'* ]]
  [[ $output == *'rtw88-watchdog.service'*'running'* ]]
  [ "$(wc -l <"$TMP_HOME/systemctl.log")" -eq 4 ]
}

# rtw88-watchdog fed journalctl -o short-unix lines, with a fake USB sysfs.
_watchdog() {
  mkdir -p "$TMP_HOME/sys/5-1" "$TMP_HOME/sys/3-2"
  [ -e "$TMP_HOME/sys/5-1/authorized" ] || { echo 1 >"$TMP_HOME/sys/5-1/authorized"; echo 1 >"$TMP_HOME/sys/3-2/authorized"; }
  RTW88_WATCHDOG_SYSFS="$TMP_HOME/sys" RTW88_WATCHDOG_DELAY=0 "$DEPLOY_ROOT/wifi/rtw88-watchdog" --stdin
}
_tx() { printf '%s.123456 minerva kernel: rtw_8822bu %s:1.0: failed to get tx report from firmware\n' "$1" "${2:-5-1}"; }

@test "wifi watchdog: replugs on the third tx report failure within 20 s, once per cooldown" {
  run _watchdog < <(_tx 1000; _tx 1002; printf '1003.1 minerva kernel: rtw_8822bu 5-1:1.0: timed out to flush queue 1\n'; _tx 1004; _tx 1006; _tx 1008; _tx 1010)
  [ "$status" -eq 0 ]
  [ "$(grep -c replugged <<<"$output")" -eq 1 ]
  [[ $output == *'5-1 (rtw_8822bu): firmware hang (3 tx report failures in 20s)'* ]]
  [ "$(cat "$TMP_HOME/sys/5-1/authorized")" = 1 ]
  run _watchdog < <(_tx 1000; _tx 1002; _tx 1004; _tx 1200; _tx 1202; _tx 1204)
  [ "$(grep -c replugged <<<"$output")" -eq 2 ]
}

@test "wifi watchdog: matches the rtw88_<chip>u driver name of newer kernels (7.0)" {
  run _watchdog < <(for t in 1000 1001 1002; do printf '%s.5 minerva kernel: rtw88_8822bu 5-1:1.0: failed to get tx report from firmware\n' "$t"; done)
  [ "$status" -eq 0 ]
  [[ $output == *'5-1 (rtw88_8822bu): firmware hang (3 tx report failures in 20s)'* ]]
  [ "$(grep -c replugged <<<"$output")" -eq 1 ]
}

@test "wifi step: finds an adapter under the rtw88_<chip>u driver name of newer kernels (7.0)" {
  _wifi_stubs
  _wifi_adapter rtw88_8822bu
  run _wifi_run
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [[ $output != *'no Realtek rtw88 USB adapter'* ]]
  cmp -s "$DEPLOY_ROOT/modprobe/rtw88.conf" "$TMP_HOME/modprobe/rtw88.conf"
  grep -qx 'options rtw88_usb switch_usb_mode=N' "$TMP_HOME/modprobe/rtw88.conf"
  run _wifi_run
  [[ $output == *'switch_usb_mode=N (rtw88_8822bu)'* ]]
}

@test "wifi watchdog: failures spread out, flush warnings and other devices don't add up" {
  run _watchdog < <(_tx 1000; _tx 1030; _tx 1060; _tx 1061 3-2; _tx 1062; printf '1063.1 minerva kernel: rtw_8822bu 5-1:1.0: timed out to flush queue 1\n')
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "wifi watchdog: a device it cannot write is reported, not reset" {
  run _watchdog < <(_tx 1000 9-9; _tx 1002 9-9; _tx 1004 9-9)
  [[ $output == *'9-9: cannot write'* ]]
  [[ $output != *replugged* ]]
}

@test "wifi step: skipped without an rtw88 USB adapter, including a driver with nothing bound" {
  _wifi_stubs
  mkdir -p "$TMP_HOME/usb/rtw_8821cu" "$TMP_HOME/usb/rtw_8822be/0000:03:00.0" "$TMP_HOME/usb/usbhid/1-1:1.0"
  run _wifi_run
  [ "$status" -eq 0 ]
  [[ $output == *'no Realtek rtw88 USB adapter'* ]]
  [ ! -e "$TMP_HOME/modprobe/rtw88.conf" ] && [ ! -e "$TMP_HOME/nm/99-wifi-powersave-off.conf" ]
  [ "$(cat "$TMP_HOME/lps")" = N ] && [ "$(cat "$TMP_HOME/usbmode")" = Y ]
}

@test "wifi step: a dry run plans everything and changes nothing" {
  _wifi_stubs
  _wifi_adapter rtw_8821cu
  DRY_RUN=1 run _wifi_run
  [ "$status" -eq 0 ]
  [[ $output == *'turn off in the running driver'* ]]
  [[ $output == *'turn off in the loaded driver (USB 2 mode from the next replug)'* ]]
  [[ $output == *'applies from the next connect'* ]]
  [[ $output == *'install '*'rtw88-watchdog and the unit, enable and start'* ]]
  [ ! -e "$TMP_HOME/modprobe/rtw88.conf" ] && [ ! -e "$TMP_HOME/nm/99-wifi-powersave-off.conf" ]
  [ ! -e "$TMP_HOME/sbin/rtw88-watchdog" ]
  [ "$(cat "$TMP_HOME/lps")" = N ] && [ "$(cat "$TMP_HOME/usbmode")" = Y ] && [ ! -e "$TMP_HOME/systemctl.log" ]
}

@test "wifi step: without NetworkManager only the driver part is done" {
  _wifi_stubs
  _wifi_adapter rtw_8822bu
  rmdir "$TMP_HOME/nm"
  run _wifi_run
  [ "$status" -eq 0 ]
  [[ $output == *'NetworkManager not installed'* ]]
  [ -e "$TMP_HOME/modprobe/rtw88.conf" ] && [ "$(cat "$TMP_HOME/lps")" = Y ]
}

@test "wifi step: skipped under WSL" {
  run _lib "DEPLOY_WSL=1; SHELL_WSL=1; . '$DEPLOY_ROOT/steps/77-wifi.sh' && step_run"
  [ "$status" -eq 0 ]
  [[ $output == *'not under WSL'* ]]
}

# ssh step against $TMP_HOME, with the real shell repo's share/ssh/config.
_ssh_step() {
  _lib "SHELL_ROOT='$SHELL_ROOT'; . '$DEPLOY_ROOT/steps/42-ssh.sh' && step_run"
}

@test "ssh step: creates ~/.ssh/config with the Include and the sockets dir; a second run changes nothing" {
  run _ssh_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ "$(stat -c %a "$TMP_HOME/.ssh")" = 700 ]
  [ "$(stat -c %a "$TMP_HOME/.ssh/sockets")" = 700 ]
  [ "$(stat -c %a "$TMP_HOME/.ssh/config")" = 600 ]
  grep -qx 'Host \*' "$TMP_HOME/.ssh/config"
  grep -qxF "  Include $SHELL_ROOT/share/ssh/config" "$TMP_HOME/.ssh/config"
  local before
  before=$(cat "$TMP_HOME/.ssh/config")
  run _ssh_step
  [ "$status" -eq 0 ]
  [[ $output == *'includes share/ssh/config'* ]]
  [ "$(cat "$TMP_HOME/.ssh/config")" = "$before" ]
}

@test "ssh step: appends the block after a host's own entries, backed up; ssh reads the shared defaults" {
  mkdir -p "$TMP_HOME/.ssh"
  printf 'Host box\n  HostName 10.0.0.9\n  ServerAliveInterval 5' >"$TMP_HOME/.ssh/config"
  run _ssh_step
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [ "$(cat "$TMP_HOME/.shell-backup/test/.ssh/config")" = "$(printf 'Host box\n  HostName 10.0.0.9\n  ServerAliveInterval 5')" ]
  [ "$(head -3 "$TMP_HOME/.ssh/config")" = "$(printf 'Host box\n  HostName 10.0.0.9\n  ServerAliveInterval 5')" ]
  [ "$(tail -2 "$TMP_HOME/.ssh/config" | head -1)" = 'Host *' ]
  if command -v ssh >/dev/null 2>&1; then
    # the host's own value wins; the shared ones fill in the rest
    run ssh -F "$TMP_HOME/.ssh/config" -G box
    [[ $output == *$'\nserveraliveinterval 5\n'* ]]
    [[ $output == *$'\ncontrolmaster auto\n'* ]]
    run ssh -F "$TMP_HOME/.ssh/config" -G other
    [[ $output == *$'\nserveraliveinterval 30\n'* ]]
  fi
}

@test "ssh step: an Include already there under any spelling counts" {
  mkdir -p "$TMP_HOME/.ssh"
  printf 'Host *\n  Include %s/share/ssh/config\n' "$SHELL_ROOT" >"$TMP_HOME/.ssh/config"
  run _ssh_step
  [[ $output == *'includes share/ssh/config'* ]]
  [ "$(grep -c Include "$TMP_HOME/.ssh/config")" -eq 1 ]
}

@test "ssh step: a dry run plans and changes nothing" {
  DRY_RUN=1 run _ssh_step
  [ "$status" -eq 0 ]
  [[ $output == *'create with the share/ssh/config Include'* ]]
  [ ! -e "$TMP_HOME/.ssh" ]
}

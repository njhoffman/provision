#!/usr/bin/env bats
# bin/recipe and recipes/: catalog integrity, recipe files that are
# safe to source, and the CLI against a fixture catalog.

load helpers

setup() {
  export SHELL_ROOT="${SHELL_ROOT:-$HOME/.shell}"
  export RECIPES="$PROVISION_ROOT/recipes"
  export RECIPE="$PROVISION_ROOT/bin/recipe"
  export NO_COLOR=1
  TMP=$(mktemp -d)
}

teardown() {
  rm -rf "$TMP"
}

# Catalog rows without comments/blank lines.
_rows() {
  grep -vE '^[[:space:]]*(#|$)' "$RECIPES/catalog.tsv"
}

# Fixture: a catalog with a few known rows, a recipe file, and a stub sudo
# that records any call (dry runs must never reach it).
_fixture() {
  mkdir -p "$TMP/recipes" "$TMP/bin"
  printf '%s\n' \
    "# fixture" \
    "zz-apt-tool	apt	zz-pkg	fx,alpha	An apt row" \
    "zz-go-tool	go	example.com/zz/cmd/zz	fx,beta	A go row" \
    "zz-pinned	go	example.com/zz/cmd/pinned@v1.2.3	fx	Pinned go row" \
    "zz-oneliner	cmd	curl -fsSL https://example.com/i.sh | sh	fx	A cmd row" \
    "zz-recipe	recipe	-	fx,alpha	A recipe row" \
    "bash	apt	bash	fx	Already installed" >"$TMP/recipes/catalog.tsv"
  cat >"$TMP/recipes/zz-recipe.sh" <<'EOF'
#!/usr/bin/env bash
# zz-recipe: fixture
install() {
  sudo do-the-thing
}
install_alt() {
  sudo do-the-other-thing
}
EOF
  printf '#!/bin/sh\necho "sudo $*" >>"%s/sudo-called"\n' "$TMP" >"$TMP/bin/sudo"
  chmod +x "$TMP/bin/sudo"
  export RECIPE_ROOT="$TMP/recipes"
  export PATH="$TMP/bin:$PATH"
}

# --- catalog --------------------------------------------------------------------

@test "catalog: rows have 5 tab-separated fields and a known method" {
  run awk -F'\t+' '
    NF != 5 { print NR ": expected 5 fields, got " NF; next }
    $2 !~ /^(apt|ppa|cargo|go|uv|npm|gem|snap|flatpak|cmd|link|recipe)$/ { print NR ": bad method " $2 }
    $2 == "ppa" && $3 !~ /^ppa:[^ ]+ [^ ]/ { print NR ": ppa source needs ppa:owner/name and packages" }
    $2 == "link" && $3 !~ /^https?:/ { print NR ": link source must be a URL" }
  ' <(_rows)
  [ -z "$output" ]
}

@test "catalog: names are unique" {
  run bash -c "grep -vE '^[[:space:]]*(#|\$)' '$RECIPES/catalog.tsv' | cut -f1 | sort | uniq -d"
  [ -z "$output" ]
}

@test "catalog: every recipe row has a file and every file has a recipe row" {
  local name missing=() orphan=()
  while read -r name; do
    [ -f "$RECIPES/$name.sh" ] || missing+=("$name")
  done < <(_rows | awk -F'\t+' '$2 == "recipe" { print $1 }')
  for f in "$RECIPES"/*.sh; do
    name=$(basename "$f" .sh)
    _rows | awk -F'\t+' -v n="$name" '$1 == n && $2 == "recipe" { f = 1 } END { exit !f }' || orphan+=("$name")
  done
  [ ${#missing[@]} -eq 0 ] || { echo "rows without files: ${missing[*]}"; return 1; }
  [ ${#orphan[@]} -eq 0 ] || { echo "files without rows: ${orphan[*]}"; return 1; }
}

@test "catalog: programs deploy already installs are not repeated" {
  local cmd dup=()
  while read -r cmd; do
    _rows | awk -F'\t+' -v n="$cmd" '$1 == n && $2 != "recipe" { f = 1 } END { exit !f }' && dup+=("$cmd")
  done < <(grep -vE '^[[:space:]]*(#|$)' "$PROVISION_ROOT/manifest/packages.tsv" | awk '{ print $1 }' | tr ',' '\n' | grep -vx -- -)
  [ ${#dup[@]} -eq 0 ] || { echo "also in packages.tsv: ${dup[*]}"; return 1; }
}

# --- recipe files -----------------------------------------------------------------

@test "recipes: every file parses and defines install" {
  local f bad=()
  for f in "$RECIPES"/*.sh; do
    bash -n "$f" || { bad+=("$(basename "$f"): syntax"); continue; }
    bash -c ". '$f' && declare -F install >/dev/null" || bad+=("$(basename "$f"): no install()")
  done
  [ ${#bad[@]} -eq 0 ] || { printf '%s\n' "${bad[@]}"; return 1; }
}

@test "recipes: sourcing a file runs nothing (definitions only)" {
  local f out bad=()
  for f in "$RECIPES"/*.sh; do
    out=$(env -i HOME="$TMP" PATH=/nonexistent /bin/bash -c ". '$f'" 2>&1) || bad+=("$(basename "$f")")
    [ -z "$out" ] || bad+=("$(basename "$f"): $out")
  done
  [ ${#bad[@]} -eq 0 ] || { printf '%s\n' "${bad[@]}"; return 1; }
}

# --- CLI ----------------------------------------------------------------------------

@test "recipe list: all rows, marks installed, filters by tag" {
  _fixture
  run "$RECIPE" list
  [ "$status" -eq 0 ]
  [[ "$output" =~ "6 recipe(s)" ]]
  [[ "$output" =~ \*\ bash ]]
  run "$RECIPE" list alpha
  [[ "$output" =~ "2 recipe(s)" ]]
  run "$RECIPE" alpha
  [[ "$output" =~ "zz-recipe" ]]
  run "$RECIPE" list --missing
  [[ "$output" =~ "5 recipe(s)" ]]
}

@test "recipe search: matches name, tags and description" {
  _fixture
  run "$RECIPE" search "go row"
  [ "$status" -eq 0 ]
  [[ "$output" =~ "zz-go-tool" ]]
  [[ ! "$output" =~ "zz-apt-tool" ]]
  run "$RECIPE" search beta
  [[ "$output" =~ "zz-go-tool" ]]
}

@test "recipe install --dry-run: prints the command per method and runs nothing" {
  _fixture
  run "$RECIPE" install -n zz-apt-tool zz-go-tool zz-pinned zz-oneliner
  [ "$status" -eq 0 ]
  [[ "$output" =~ "sudo apt-get install -y zz-pkg" ]]
  [[ "$output" =~ "go install example.com/zz/cmd/zz@latest" ]]
  [[ "$output" =~ "go install example.com/zz/cmd/pinned@v1.2.3" ]]
  [[ ! "$output" =~ "pinned@v1.2.3@latest" ]]
  [[ "$output" =~ "curl -fsSL https://example.com/i.sh | sh" ]]
  [ ! -e "$TMP/sudo-called" ]
}

@test "recipe install --dry-run on a recipe shows its install function" {
  _fixture
  run "$RECIPE" install -n zz-recipe
  [ "$status" -eq 0 ]
  [[ "$output" =~ "sudo do-the-thing" ]]
  run "$RECIPE" install -n --variant alt zz-recipe
  [[ "$output" =~ "sudo do-the-other-thing" ]]
  [ ! -e "$TMP/sudo-called" ]
}

@test "recipe install -y runs a recipe function" {
  _fixture
  run "$RECIPE" install -y zz-recipe
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP/sudo-called")" = "sudo do-the-thing" ]
}

@test "recipe install: skips installed programs unless --force" {
  _fixture
  run "$RECIPE" install -n bash
  [[ "$output" =~ "already installed" ]]
  run "$RECIPE" install -n --force bash
  [[ "$output" =~ "sudo apt-get install -y bash" ]]
}

@test "recipe install --tag expands to every row with that tag" {
  _fixture
  run "$RECIPE" install -n --tag alpha
  [ "$status" -eq 0 ]
  [[ "$output" =~ "zz-apt-tool" ]]
  [[ "$output" =~ "zz-recipe" ]]
  [[ ! "$output" =~ "zz-go-tool" ]]
}

@test "recipe: unknown names, variants and commands fail" {
  _fixture
  run "$RECIPE" show nope
  [ "$status" -ne 0 ]
  run "$RECIPE" install -n --variant nope zz-recipe
  [ "$status" -ne 0 ]
  run "$RECIPE" frobnicate
  [ "$status" -ne 0 ]
}

@test "recipe show: real catalog row and recipe file" {
  run "$RECIPE" show tmux
  [ "$status" -eq 0 ]
  [[ "$output" =~ "method recipe" ]]
  [[ "$output" =~ "build-commit" ]]
}

# netdata's configure on a temp netdata.conf (NETDATA_CONF), with sudo running
# commands as the user and systemctl and ln stubbed: binds the dashboard to
# localhost once, and leaves a `bind to` the user set alone.
@test "netdata recipe: configure binds the dashboard to localhost, once" {
  local t
  t=$(mktemp -d)
  : >"$t/netdata.conf"
  # shellcheck disable=SC2016 # expanded by the inner bash
  local stub='sudo() { case $1 in systemctl) echo restarted ;; ln) echo linked ;; *) "$@" ;; esac; }'
  run env NETDATA_CONF="$t/netdata.conf" bash -c ". '$PROVISION_ROOT/recipes/netdata.sh'; $stub; configure; configure"
  [ "$status" -eq 0 ]
  [ "$(grep -c restarted <<<"$output")" -eq 1 ]
  [ "$(grep -c '^  bind to = localhost$' "$t/netdata.conf")" -eq 1 ]
  printf '[web]\n\tbind to = *\n' >"$t/netdata.conf"
  run env NETDATA_CONF="$t/netdata.conf" bash -c ". '$PROVISION_ROOT/recipes/netdata.sh'; $stub; configure"
  [ "$status" -eq 0 ]
  [[ $output != *restarted* ]]
  ! grep -q localhost "$t/netdata.conf"
  rm -rf "$t"
}

# pt recipe in a sandbox: paths moved under $TMP, sudo/apt/curl/dpkg-deb/ldd
# stubbed, so only the control flow runs (no network, no root). $1 = curl
# exit status for the PassMark zip; with $2 = elf an old ELF pt is present;
# $3 = what ldd reports for libncurses.so.5.
_pt_sandbox() {
  local zip_rc=$1 old=${2:-} lib=${3:-$TMP/lib/pt/libncurses.so.5}
  mkdir -p "$TMP/bin" "$TMP/work"
  sed -e "s#/usr/local/lib/pt#$TMP/lib/pt#; s#/usr/local/bin/pt#$TMP/bin/pt#" "$RECIPES/pt.sh" >"$TMP/pt.sh"
  [[ $old == elf ]] && printf '\177ELFold' >"$TMP/bin/pt"
  run bash -c '
    set -euo pipefail
    sudo() { [[ $1 == apt-get ]] && return 0; command "$@"; }
    curl() { [[ $* == *passmark* ]] && return '"$zip_rc"'
      local o; while (($#)); do [[ $1 == -o ]] && o=$2; shift; done; : >"$o"; }
    fetch() { cd "$RECIPE_TMP" && curl -fL --remote-name "$1" && basename "$1"; }
    sha256sum() { cat >/dev/null; }
    dpkg-deb() { mkdir -p "$3/lib/x86_64-linux-gnu"; touch "$3/lib/x86_64-linux-gnu/${2%5.deb}.so.5.9"; }
    unzip() { mkdir -p PerformanceTest; printf "\177ELFnew" >PerformanceTest/pt_linux_x64; }
    ldd() { echo "	libncurses.so.5 => '"$lib"'"; }
    . "$1"; RECIPE_TMP=$2; install' _ "$TMP/pt.sh" "$TMP/work"
}

@test "pt recipe: private ABI 5 libs, wrapper, fresh download" {
  _pt_sandbox 0
  [ "$status" -eq 0 ]
  [ -f "$TMP/lib/pt/libncurses.so.5.9" ] && [ -f "$TMP/lib/pt/libtinfo.so.5.9" ]
  [ "$(head -c7 "$TMP/lib/pt/pt_linux_x64")" = $'\177ELFnew' ]
  [ -x "$TMP/bin/pt" ]
  grep -q "^LD_LIBRARY_PATH=$TMP/lib/pt.* exec $TMP/lib/pt/pt_linux_x64 \"\$@\"$" "$TMP/bin/pt"
}

@test "pt recipe: failed download reuses an old binary, else fails loudly" {
  _pt_sandbox 22 elf
  [ "$status" -eq 0 ]
  [[ "$output" == *"reusing the binary"* ]]
  [ "$(head -c7 "$TMP/lib/pt/pt_linux_x64")" = $'\177ELFold' ]
  rm -rf "$TMP/lib" "$TMP/bin" "$TMP/work"
  _pt_sandbox 22
  [ "$status" -ne 0 ]
  [[ "$output" == *"get pt_linux_x64.zip in a browser"* ]]
  [ ! -e "$TMP/bin/pt" ]
}

@test "pt recipe: a library ldd cannot find fails the install" {
  _pt_sandbox 0 "" "not found"
  [ "$status" -ne 0 ]
  [[ "$output" == *"libncurses.so.5 => not found"* ]]
  [[ "$output" == *"pt is missing the libraries above"* ]]
}

@test "recipe install exports RECIPE_YES=1 under -y only" {
  _fixture
  printf 'install() { echo "yes=${RECIPE_YES:-unset}"; }\n' >"$TMP/recipes/zz-recipe.sh"
  run "$RECIPE" install -y zz-recipe
  [ "$status" -eq 0 ]
  [[ "$output" == *"yes=1"* ]]
}

# nvim recipe in a sandbox: an upstream repo with three dated commits (nightly
# on the last), a clone of it as NVIM_SRC, a stub nvim reporting $1 (a commit
# number, or "none" for no nvim), stub sudo/make/providers, HOME under $TMP.
# $2 = the answer on the "terminal"; extra env (NVIM_REF, RECIPE_YES) from $3.
_nvim_sandbox() {
  local have=$1 answer=${2:-} env=${3:-} i
  local g=(git -c user.name=t -c user.email=t@t -c init.defaultBranch=master)
  mkdir -p "$TMP/up" "$TMP/home/.local/share/nvim/runtime" "$TMP/nbin"
  "${g[@]}" -C "$TMP/up" init -q
  for i in 1 2 3; do
    GIT_COMMITTER_DATE="2026-10-0${i}T12:00:00" GIT_AUTHOR_DATE="2026-10-0${i}T12:00:00" \
      "${g[@]}" -C "$TMP/up" commit -q --allow-empty -m "change $i"
  done
  # commit 3 lands 25 days after commit 1
  GIT_COMMITTER_DATE="2026-10-26T12:00:00" "${g[@]}" -C "$TMP/up" commit -q --amend --allow-empty -m "change 3"
  "${g[@]}" -C "$TMP/up" tag nightly
  "${g[@]}" -C "$TMP/up" tag v0.1.0 HEAD~2
  git clone -q "$TMP/up" "$TMP/src"
  _hash() { git -C "$TMP/up" rev-parse --short=10 "HEAD~$((3 - $1))"; }
  [[ $have == none ]] || printf '#!/bin/sh\necho "NVIM v0.13.0-dev-1+g%s"\n' "$(_hash "$have")" >"$TMP/nbin/nvim"
  [[ $have == none ]] || chmod +x "$TMP/nbin/nvim"
  printf '%s\n' "$answer" >"$TMP/tty"
  run env -i PATH="$TMP/nbin:/usr/bin:/bin" HOME="$TMP/home" UPD_SRC="$TMP/src" RECIPE_TTY="$TMP/tty" $env \
    bash -c '
    set -euo pipefail
    sudo() { :; }
    make() { echo "make $*" >>"'"$TMP"'/calls"
      if [[ $* == *install* ]]; then printf "#!/bin/sh\necho NVIM v0.13.0-dev-9+g%s\n" "$(git rev-parse --short=10 HEAD)" >"'"$TMP"'/nbin/nvim"; chmod +x "'"$TMP"'/nbin/nvim"; fi; }
    uv() { echo provider >>"'"$TMP"'/calls"; }
    python3() { :; }; gem() { :; }; pnpm() { :; }; luarocks() { :; }
    src() { echo "src $*" >>"'"$TMP"'/calls"; }
    . "$1"; install; configure' _ "$RECIPES/nvim.sh"
}

@test "nvim recipe: lists the commits behind, summarizes, builds on yes" {
  _nvim_sandbox 1 y
  [ "$status" -eq 0 ]
  [[ "$output" == *"change 2"* && "$output" == *"change 3"* ]]
  [[ "$output" != *"  "*"change 1"* ]]
  [[ "$output" == *"2 commits behind nightly, 3 weeks 4 days"* ]]
  grep -q 'CMAKE_INSTALL_PREFIX='"$TMP"'/home/.local install' "$TMP/calls"
  [ ! -e "$TMP/home/.local/share/nvim/runtime" ]
  [ "$(git -C "$TMP/src" rev-parse HEAD)" = "$(git -C "$TMP/up" rev-parse nightly)" ]
  ! grep -q provider "$TMP/calls"
}

@test "nvim recipe: no answer cancels before touching anything" {
  _nvim_sandbox 1 n
  [ "$status" -eq 0 ]
  [[ "$output" == *"update cancelled"* ]]
  [ ! -e "$TMP/calls" ]
  [ -d "$TMP/home/.local/share/nvim/runtime" ]
}

@test "nvim recipe: already at the ref builds nothing" {
  _nvim_sandbox 3
  [ "$status" -eq 0 ]
  [[ "$output" == *"already at nightly"* ]]
  [ ! -e "$TMP/calls" ]
}

@test "nvim recipe: RECIPE_YES skips the question; an older ref is a downgrade" {
  _nvim_sandbox 3 "" "NVIM_REF=v0.1.0 RECIPE_YES=1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 commits ahead of v0.1.0"*"this is a downgrade"* ]]
  [[ "$output" != *"[y/N]"* ]]
  [ "$(git -C "$TMP/src" rev-parse HEAD)" = "$(git -C "$TMP/up" rev-parse v0.1.0)" ]
}

@test "nvim recipe: first install builds without asking and adds providers" {
  _nvim_sandbox none
  [ "$status" -eq 0 ]
  [[ "$output" != *"[y/N]"* ]]
  grep -q 'make .*install' "$TMP/calls"
  grep -q provider "$TMP/calls"
}

@test "nvim recipe: unknown ref fails" {
  _nvim_sandbox 1 y "NVIM_REF=v9.9.9"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no ref v9.9.9"* ]]
}

@test "nvim recipe: spans read as weeks, days or hours" {
  . "$RECIPES/nvim.sh"
  [ "$(upd_span $((3 * 604800 + 6 * 86400 + 5)))" = "3 weeks 6 days" ]
  [ "$(upd_span 604800)" = "1 week" ]
  [ "$(upd_span 86400)" = "1 day" ]
  [ "$(upd_span 7200)" = "2 hours" ]
  [ "$(upd_span 60)" = "under an hour" ]
  [ "$(upd_span -86400)" = "1 day" ]
}

@test "recipe install: f=\$(fetch URL) leaves the file where the recipe runs; RECIPE_TMP removed after" {
  _fixture
  printf '#!/bin/sh\nfor a; do u=$a; done; echo "got ${u##*/}" >"${u##*/}"\n' >"$TMP/bin/curl"
  chmod +x "$TMP/bin/curl"
  cat >"$TMP/recipes/zz-recipe.sh" <<'REC'
install() {
  local f
  f=$(fetch https://example.com/dl/tool.tar.gz)
  cat "$f"
  echo "tmp=$RECIPE_TMP"
}
REC
  cd "$TMP"
  run "$RECIPE" install -y zz-recipe
  [ "$status" -eq 0 ]
  [[ "$output" == *"got tool.tar.gz"* ]]
  [ ! -e "$TMP/tool.tar.gz" ]
  local tmp=${output##*tmp=}
  tmp=${tmp%%$'\n'*}
  [[ $tmp == */recipe-zz-recipe.* ]]
  [ ! -e "$tmp" ]
}

@test "recipe install: apt_repo is core.sh's apt_repo_add, through a sudo that may prompt" {
  _fixture
  printf '#!/bin/sh\nfor a; do case $a in -o) o=1 ;; *) [ -n "$o" ] && { echo KEY >"$a"; o=; } ;; esac; done\n' >"$TMP/bin/curl"
  printf '#!/bin/sh\nsed s/KEY/DEARMORED/\n' >"$TMP/bin/gpg"
  # sudo: logs, then runs the command (no -n: recipes may prompt)
  printf '#!/bin/sh\necho "sudo $*" >>"%s/sudo-called"\nexec "$@"\n' "$TMP" >"$TMP/bin/sudo"
  printf '#!/bin/sh\necho "apt-get $*" >>"%s/sudo-called"\n' "$TMP" >"$TMP/bin/apt-get"
  chmod +x "$TMP"/bin/*
  export APT_KEYRINGS_DIR="$TMP/keyrings" APT_SOURCES_DIR="$TMP/sources"
  cat >"$TMP/recipes/zz-recipe.sh" <<'REC'
install() {
  apt_repo demo https://k.example/key.asc "deb [signed-by={keyring}] https://repo.example/deb stable main"
  apt_repo_present demo "deb [signed-by={keyring}] https://repo.example/deb stable main" && echo present
}
REC
  run "$RECIPE" install -y zz-recipe
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
  [[ "$output" == *present* ]]
  [ "$(cat "$TMP/keyrings/demo.gpg")" = DEARMORED ]
  [ "$(cat "$TMP/sources/demo.list")" = "deb [signed-by=$TMP/keyrings/demo.gpg] https://repo.example/deb stable main" ]
  grep -q "^sudo install -D -m 0644 .* $TMP/keyrings/demo.gpg$" "$TMP/sudo-called"
  grep -qx 'sudo apt-get update' "$TMP/sudo-called"
  ! grep -q '^sudo -n' "$TMP/sudo-called"
}

@test "recipe install: a failing recipe still removes RECIPE_TMP and fails" {
  _fixture
  printf 'install() { echo "tmp=$RECIPE_TMP"; false; }\n' >"$TMP/recipes/zz-recipe.sh"
  run "$RECIPE" install -y zz-recipe
  [ "$status" -ne 0 ]
  local tmp=${output##*tmp=}
  tmp=${tmp%%$'\n'*}
  [ -n "$tmp" ] && [ ! -e "$tmp" ]
}

# tmux recipe in a sandbox: an upstream repo with three dated commits (with a
# stub autogen.sh and configure that records its arguments), a clone of it as
# UPD_SRC checked out at commit $1 ("none": no tmux installed), a stamp file
# naming commit $2 ("-": no stamp), stub tmux/sudo/make/tpm, HOME under $TMP.
# $3 = the answer on the "terminal"; extra env from $4.
_tmux_sandbox() {
  local at=$1 stamp=$2 answer=${3:-} env=${4:-} i
  local g=(git -c user.name=t -c user.email=t@t -c init.defaultBranch=master)
  mkdir -p "$TMP/up" "$TMP/tbin" "$TMP/home/.config/tmux/plugins/tpm/bin" "$TMP/home/.local/share/tmux"
  printf ':\n' >"$TMP/up/autogen.sh"
  printf '#!/bin/sh\necho "configure $*" >>"%s/calls"; echo "all:" >Makefile\n' "$TMP" >"$TMP/up/configure"
  chmod +x "$TMP/up/configure"
  "${g[@]}" -C "$TMP/up" init -q
  "${g[@]}" -C "$TMP/up" add autogen.sh configure
  for i in 1 2 3; do
    GIT_COMMITTER_DATE="2026-10-0${i}T12:00:00" GIT_AUTHOR_DATE="2026-10-0${i}T12:00:00" \
      "${g[@]}" -C "$TMP/up" commit -q --allow-empty -m "tmux change $i"
  done
  git clone -q "$TMP/up" "$TMP/src"
  local c1 c3
  c1=$(git -C "$TMP/up" rev-parse HEAD~2) c3=$(git -C "$TMP/up" rev-parse HEAD)
  [[ $at == none ]] || git -C "$TMP/src" checkout -q --detach "$(git -C "$TMP/up" rev-parse "HEAD~$((3 - at))")"
  [[ $stamp == - ]] || git -C "$TMP/up" rev-parse "HEAD~$((3 - stamp))" >"$TMP/home/.local/share/tmux/build-commit"
  [[ $at == none ]] || { printf '#!/bin/sh\necho "tmux next-3.9"\n' >"$TMP/tbin/tmux"; chmod +x "$TMP/tbin/tmux"; }
  [[ -z ${TMUX_STUB:-} ]] || cp "$TMUX_STUB" "$TMP/tbin/tmux"
  chmod +x "$TMP/tbin/"* 2>/dev/null || true
  printf '#!/bin/sh\necho tpm >>"%s/calls"\n' "$TMP" >"$TMP/home/.config/tmux/plugins/tpm/bin/install_plugins"
  chmod +x "$TMP/home/.config/tmux/plugins/tpm/bin/install_plugins"
  printf '%s\n' "$answer" >"$TMP/tty"
  # The system's commands minus tmux: a host with tmux in /usr/bin (apt) must still look
  # like one without tmux when the case says so.
  mkdir -p "$TMP/sys"
  for i in /usr/bin/* /bin/*; do
    [[ ${i##*/} == tmux || -L $TMP/sys/${i##*/} ]] || ln -s "$i" "$TMP/sys/${i##*/}"
  done
  run env -i PATH="$TMP/tbin:$TMP/sys" HOME="$TMP/home" UPD_SRC="$TMP/src" RECIPE_TTY="$TMP/tty" $env \
    bash -c '
    set -euo pipefail
    sudo() { :; }
    make() { echo "make $*" >>"'"$TMP"'/calls"
      if [[ $* == install ]]; then printf "#!/bin/sh\necho tmux next-3.9\n" >"'"$TMP"'/tbin/tmux"; chmod +x "'"$TMP"'/tbin/tmux"; fi; }
    src() { echo "src $*" >>"'"$TMP"'/calls"; }
    . "$1"; install; configure' _ "$RECIPES/tmux.sh"
  C1=$c1 C3=$c3
}

@test "tmux recipe: lists commits since the recorded build, builds on yes, records the commit" {
  _tmux_sandbox 1 1 y
  [ "$status" -eq 0 ]
  [[ "$output" == *"tmux change 2"* && "$output" == *"tmux change 3"* ]]
  [[ "$output" == *"2 commits behind master, 2 days"* ]]
  grep -q "configure --prefix=$TMP/home/.local --enable-utf8proc --enable-systemd --enable-sixel" "$TMP/calls"
  grep -qx 'make install' "$TMP/calls"
  [ "$(cat "$TMP/home/.local/share/tmux/build-commit")" = "$C3" ]
  ! grep -q tpm "$TMP/calls"
}

@test "tmux recipe: a tmux that does not run is rebuilt, though the record says it is current" {
  _tmux_sandbox 3 3
  [[ "$output" == *"already at master"* ]]
  rm -rf "$TMP/up" "$TMP/src" "$TMP/home"
  printf '#!/bin/sh\nexit 1\n' >"$TMP/tmux-broken"
  TMUX_STUB="$TMP/tmux-broken" _tmux_sandbox 3 3 y
  [ "$status" -eq 0 ]
  [[ "$output" != *"already at master"* ]]
  grep -qx 'make install' "$TMP/calls"
}

@test "tmux recipe: without a record compares the clone's HEAD, not origin/HEAD" {
  _tmux_sandbox 1 - n
  [ "$status" -eq 0 ]
  [[ "$output" == *"no record of the installed commit"* ]]
  [[ "$output" == *"2 commits behind master"* ]]
  [[ "$output" == *"update cancelled"* ]]
  [ ! -e "$TMP/calls" ]
}

@test "tmux recipe: already at the ref builds nothing; first install builds and adds tpm" {
  _tmux_sandbox 3 3
  [ "$status" -eq 0 ]
  [[ "$output" == *"already at master"* ]]
  [ ! -e "$TMP/calls" ]
  rm -rf "$TMP/up" "$TMP/src" "$TMP/tbin" "$TMP/home"
  _tmux_sandbox none -
  [ "$status" -eq 0 ]
  [[ "$output" != *"[y/N]"* ]]
  grep -qx 'make install' "$TMP/calls"
  grep -qx tpm "$TMP/calls"
  [ "$(cat "$TMP/home/.local/share/tmux/build-commit")" = "$C3" ]
}

@test "recipe check: sources, flags, apt repositories and renames (network faked)" {
  run python3 - "$PROVISION_ROOT" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + '/tools/recipe')
import check as C
seen = []
def fake_http(url, method='HEAD', headers=None):
    seen.append(url)
    if 'github.com/old/repo' in url:
        return 200, 'https://github.com/new/repo'
    if 'gone' in url or url.endswith('crates.io/api/v1/crates/nerdfix'):
        return 404, url
    return 200, url
C.http = fake_http
C.check_apt = lambda pkgs: ('ok', ' '.join(pkgs))
row = lambda m, s, n='x': C.check_row({'name': n, 'method': m, 'source': s})
assert C.positional(['-tags', 'postgres', 'github.com/a/b']) == ['github.com/a/b']
assert row('uv', 'httpie')[0] == 'ok' and seen[-1] == 'https://pypi.org/pypi/httpie/json'
assert row('uv', 'ansible --with-executables-from ansible-core')[0] == 'ok' and seen[-1].endswith('/ansible/json')
assert row('uv', '--with lxml visidata')[0] == 'ok' and seen[-1].endswith('/visidata/json')
assert row('cargo', 'nerdfix')[0] == 'missing'
assert row('cargo', '--git https://github.com/loichyan/nerdfix')[0] == 'ok'
assert row('link', 'https://github.com/old/repo') == ('moved', 'https://github.com/old/repo -> https://github.com/new/repo')
assert row('link', 'https://example.com/gone')[0] == 'missing'
assert C.combine([('ok', 'a'), ('moved', 'b'), ('skip', 'c')])[0] == 'moved'
import tempfile, pathlib
d = pathlib.Path(tempfile.mkdtemp())
(d / 'demo.sh').write_text('install() {\n  apt_repo demo https://k.example/key.gpg \\\n    "deb [signed-by={keyring}] https://repo.example/deb stable main"\n'
                           '  curl -fL -o libx.deb https://snap.example/file/abc\n  src old/repo\n}\n')
C.RECIPES = d
seen.clear()
st, detail = C.check_recipe('demo')
assert 'https://repo.example/deb/dists/stable/Release' in seen, seen
assert 'https://repo.example/deb' not in seen, 'the repo base has no index page'
assert not any('abc/dists' in u for u in seen), 'a .deb file name is not an apt source'
assert st == 'moved', (st, detail)
print('ok')
PY
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
}

@test "recipe check: release assets from download templates and jq filters (network faked)" {
  run python3 - "$PROVISION_ROOT" <<'PY'
import sys, tempfile, pathlib
sys.path.insert(0, sys.argv[1] + '/tools/recipe')
import check as C
seen, asked = [], []
C.http = lambda url, method='HEAD', headers=None: (seen.append(url), (200, url))[1]
RELEASES = {
    'https://api.github.com/repos/o/tool/releases/latest':
        {'tag_name': 'v2', 'assets': [{'name': 'tool_v2_x86_64.tar.gz'}]},
    'https://api.github.com/repos/o/viz/releases?per_page=10':
        [{'draft': True, 'tag_name': 'v9', 'assets': [{'name': 'viz-Linux-x86_64.tar.gz'}]},
         {'tag_name': 'v3-pre', 'assets': [{'name': 'viz-3-Linux.tar.gz'}, {'name': 'viz-3-Windows.zip'}]}],
}
def fake_json(url):
    asked.append(url)
    if 'limited' in url:
        return None, 'HTTP 403'
    return (RELEASES[url], '') if url in RELEASES else (None, 'HTTP 404')
C.fetch_json = fake_json
d = pathlib.Path(tempfile.mkdtemp())
C.RECIPES = d
def recipe(body):
    (d / 'r.sh').write_text(body)
    return C.check_recipe('r')
# A templated download URL matches an asset of the latest release.
tool = ('install() {\n  tag=$(curl -fsSL https://api.github.com/repos/o/tool/releases/latest | jq -r .tag_name)\n'
        '  fetch "https://github.com/o/tool/releases/download/$tag/tool_${tag}_x86_64.tar.gz"\n}\n')
assert recipe(tool)[0] == 'ok', recipe(tool)
st, detail = recipe(tool.replace('x86_64', 'amd64'))
assert st == 'missing' and 'none of the 1 assets of v2 match' in detail, detail
# A jq filter reads the release list (prereleases count, drafts do not), through a
# base URL variable, and the base itself is not fetched.
viz = ('API=${VIZ_API:-https://api.github.com/repos/o}\nrel=$(curl -fsSL "$API/viz/releases")\n'
       "url=$(jq -r '.assets[] | select(.name | endswith(\"-Linux.tar.gz\")) | .browser_download_url' <<<\"$rel\")\n")
seen.clear()
assert recipe(viz)[0] == 'ok', recipe(viz)
assert 'https://api.github.com/repos/o' not in seen, seen
assert 'https://api.github.com/repos/o/viz/releases' in seen, seen
st, detail = recipe(viz.replace('-Linux.tar.gz', 'Linux-x86_64.tar.gz'))
assert st == 'missing' and 'v3-pre' in detail, detail
# A rate limit says nothing about the recipe; an unknown repository does.
st, detail = recipe(tool.replace('o/tool', 'o/limited'))
assert st == 'ok' and 'HTTP 403' in detail, (st, detail)
assert recipe(tool.replace('o/tool', 'o/gone'))[0] == 'missing'
# One API call per release, however many rules read it.
asked.clear()
recipe(tool + tool.replace('tool_${tag}', 'tool-src_${tag}'))
assert asked.count('https://api.github.com/repos/o/tool/releases/latest') == 1, asked
print('ok')
PY
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
}

# stash recipe in a sandbox: an upstream repo with three dated commits on develop
# (v0.1.0 on the first), a clone of it as UPD_SRC with develop reset to commit 1,
# a stub stash reporting build $1 (a commit number, "none" for no binary, or
# "release" for a v0.1.0 release build), stub go/pnpm, and a stub make that writes
# ./stash (or fails with MAKE_FAIL=1). $2 = the answer on the "terminal"; extra env
# (STASH_REF, RECIPE_YES, MAKE_FAIL) from $3. $4: shell run before the recipe, in
# the clone (local commits, edits). Local patches come from $TMP/patches (empty
# unless a test writes some there first, see _stash_patch); the stub make appends
# the clone's ./file to $TMP/built, so a test sees what was built.
_stash_sandbox() {
  local have=$1 answer=${2:-} env=${3:-} pre=${4:-:} i
  local g=(git -c user.name=t -c user.email=t@t -c init.defaultBranch=develop)
  mkdir -p "$TMP/up" "$TMP/home/.local/bin" "$TMP/sbin" "$TMP/patches"
  "${g[@]}" -C "$TMP/up" init -q
  for i in 1 2 3; do
    printf '%s\n' "$i" >"$TMP/up/file"
    "${g[@]}" -C "$TMP/up" add file
    GIT_COMMITTER_DATE="2026-10-0${i}T12:00:00" GIT_AUTHOR_DATE="2026-10-0${i}T12:00:00" \
      "${g[@]}" -C "$TMP/up" commit -q -m "change $i"
  done
  "${g[@]}" -C "$TMP/up" tag v0.1.0 HEAD~2
  git clone -q "$TMP/up" "$TMP/src"
  git -C "$TMP/src" reset -q --hard HEAD~2
  _hash() { git -C "$TMP/up" rev-parse --short=8 "HEAD~$((3 - $1))"; }
  case $have in
    none) ;;
    release) printf '#!/bin/sh\necho "v0.1.0 - Official Build - 2026-10-01"\n' >"$TMP/home/.local/bin/stash" ;;
    *) printf '#!/bin/sh\necho "v0.1.0-%s-g%s - Unofficial Build - 2026-10-01"\n' "$have" "$(_hash "$have")" >"$TMP/home/.local/bin/stash" ;;
  esac
  [[ $have == none ]] || chmod +x "$TMP/home/.local/bin/stash"
  printf '#!/bin/sh\n' >"$TMP/sbin/go" && printf '#!/bin/sh\n' >"$TMP/sbin/pnpm" && chmod +x "$TMP/sbin/go" "$TMP/sbin/pnpm"
  (cd "$TMP/src" && eval "$pre")
  printf '%s\n' "$answer" >"$TMP/tty"
  _stash_run "$env"
}

# _stash_run [ENV]: run the recipe again on the sandbox as it stands.
_stash_run() {
  local env=${1:-}
  run env -i PATH="$TMP/sbin:/usr/bin:/bin" HOME="$TMP/home" UPD_SRC="$TMP/src" RECIPE_TTY="$TMP/tty" \
    STASH_PATCHES="$TMP/patches" $env \
    bash -c '
    set -euo pipefail
    make() { echo "make $*" >>"'"$TMP"'/calls"
      ((${MAKE_FAIL:-0})) && return 2
      cat file >>"'"$TMP"'/built"
      printf "#!/bin/sh\necho \"v0.1.0-9-g%s - Unofficial Build\"\n" "$(git rev-parse --short=8 HEAD)" >stash; chmod +x stash; }
    . "$1"; install; configure 2>/dev/null || true' _ "$RECIPES/stash.sh"
}

# _stash_patch NAME FROM TO: a patch in $TMP/patches changing ./file's one line
# FROM to TO (develop's file holds "3").
_stash_patch() {
  mkdir -p "$TMP/patches"
  printf 'A test patch.\n\ndiff --git a/file b/file\n--- a/file\n+++ b/file\n@@ -1 +1 @@\n-%s\n+%s\n' \
    "$2" "$3" >"$TMP/patches/$1.patch"
}

_stash_clean() { [ -z "$(git -C "$TMP/src" status --porcelain --untracked-files=no)" ]; }

_stash_version() { "$TMP/home/.local/bin/stash" --version; }

@test "stash recipe: lists the commits behind, builds on yes, fast-forwards develop" {
  _stash_sandbox 1 y
  [ "$status" -eq 0 ]
  [[ "$output" == *"change 2"* && "$output" == *"change 3"* ]]
  [[ "$output" == *"2 commits behind develop"* ]]
  [[ "$output" == *"last updated"*"ago"* ]]
  grep -qx 'make pre-ui generate ui build-release' "$TMP/calls"
  [ "$(git -C "$TMP/src" symbolic-ref --short HEAD)" = develop ]
  [ "$(git -C "$TMP/src" rev-parse HEAD)" = "$(git -C "$TMP/up" rev-parse develop)" ]
  [[ "$(_stash_version)" == *"-g$(git -C "$TMP/up" rev-parse --short=8 develop) "* ]]
}

@test "stash recipe: no answer cancels before touching anything" {
  _stash_sandbox 1 n
  [ "$status" -eq 0 ]
  [[ "$output" == *"update cancelled"* ]]
  [ ! -e "$TMP/calls" ]
  [ "$(git -C "$TMP/src" rev-parse HEAD)" = "$(git -C "$TMP/up" rev-parse v0.1.0)" ]
}

@test "stash recipe: already at the ref builds nothing" {
  _stash_sandbox 3
  [ "$status" -eq 0 ]
  [[ "$output" == *"already at develop"* ]]
  [ ! -e "$TMP/calls" ]
}

@test "stash recipe: a failed build puts the checkout back and keeps the binary" {
  _stash_sandbox 1 y MAKE_FAIL=1
  [ "$status" -ne 0 ]
  [[ "$output" == *"the build failed on develop"* ]]
  [ "$(git -C "$TMP/src" symbolic-ref --short HEAD)" = develop ]
  [ "$(git -C "$TMP/src" rev-parse HEAD)" = "$(git -C "$TMP/up" rev-parse v0.1.0)" ]
  [[ "$(_stash_version)" == "v0.1.0-1-g"* ]]
}

@test "stash recipe: another ref (a tag) is built detached; a release build counts as its tag" {
  _stash_sandbox release "" "STASH_REF=develop RECIPE_YES=1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 commits behind develop"* ]]
  [[ "$output" != *"[y/N]"* ]]
  rm -rf "$TMP/up" "$TMP/src" "$TMP/home" "$TMP/sbin" "$TMP/calls"
  _stash_sandbox 3 "" "STASH_REF=v0.1.0 RECIPE_YES=1" 'git checkout -q -b topic'
  [ "$status" -eq 0 ]
  [[ "$output" == *"this is a downgrade"* ]]
  ! git -C "$TMP/src" symbolic-ref -q HEAD
  [ "$(git -C "$TMP/src" rev-parse HEAD)" = "$(git -C "$TMP/up" rev-parse v0.1.0)" ]
}

@test "stash recipe: local commits on develop or changed files stop it before building" {
  _stash_sandbox 1 y "" 'echo local >file && git -c user.name=t -c user.email=t@t commit -qam local'
  [ "$status" -ne 0 ]
  [[ "$output" == *"develop has commits that are not on origin/develop"* ]]
  [ ! -e "$TMP/calls" ]
  rm -rf "$TMP/up" "$TMP/src" "$TMP/home" "$TMP/calls"
  _stash_sandbox 1 y "" 'echo edit >file'
  [ "$status" -ne 0 ]
  [[ "$output" == *"has uncommitted changes"* || "$output" == *"has changes to tracked files"* ]]
  [ ! -e "$TMP/calls" ]
}

@test "stash recipe: first install builds without asking" {
  _stash_sandbox none
  [ "$status" -eq 0 ]
  [[ "$output" != *"[y/N]"* ]]
  grep -q 'make pre-ui' "$TMP/calls"
  [ -x "$TMP/home/.local/bin/stash" ]
}

@test "stash recipe: local patches are applied for the build, reverted after, and recorded" {
  _stash_patch 0001-fix 3 patched
  _stash_sandbox 1 y
  [ "$status" -eq 0 ]
  [[ "$output" == *"patch 0001-fix: applied"* ]]
  [ "$(cat "$TMP/built")" = patched ]
  _stash_clean
  [ "$(cat "$TMP/src/file")" = 3 ]
  [[ "$(cat "$TMP/home/.local/state/stash/recipe-patches")" =~ ^[0-9a-f]{64}$ ]]
}

@test "stash recipe: already at the ref rebuilds when the patches changed, not when they did not" {
  _stash_sandbox 3
  [[ "$output" == *"already at develop"* ]]
  [ ! -e "$TMP/calls" ]
  _stash_patch 0001-fix 3 patched
  _stash_run RECIPE_YES=1
  [ "$status" -eq 0 ]
  [[ "$output" == *"local patches"*"changed since this build"* ]]
  [ "$(cat "$TMP/built")" = patched ]
  rm "$TMP/calls"
  _stash_run RECIPE_YES=1
  [ "$status" -eq 0 ]
  [[ "$output" == *"already at develop"* && "$output" != *"changed since"* ]]
  [ ! -e "$TMP/calls" ]
  # A changed patch counts as a change.
  _stash_patch 0001-fix 3 patched-again
  _stash_run RECIPE_YES=1
  [[ "$output" == *"changed since this build"* ]]
  [ "$(tail -n1 "$TMP/built")" = patched-again ]
}

@test "stash recipe: declining the rebuild for changed patches builds nothing" {
  _stash_patch 0001-fix 3 patched
  _stash_sandbox 3 n
  [ "$status" -eq 0 ]
  [[ "$output" == *"changed since this build"* && "$output" == *"update cancelled"* ]]
  [ ! -e "$TMP/calls" ]
}

@test "stash recipe: a patch the ref already has is skipped with a note" {
  _stash_patch 0001-upstream 2 3
  _stash_sandbox 1 y
  [ "$status" -eq 0 ]
  [[ "$output" == *"patch 0001-upstream: already in this commit; delete"* ]]
  [ "$(cat "$TMP/built")" = 3 ]
  _stash_clean
}

@test "stash recipe: a patch that does not apply stops before building and puts everything back" {
  _stash_patch 0001-fix 3 patched
  _stash_patch 0002-stale 9 10
  _stash_sandbox 1 y
  [ "$status" -ne 0 ]
  [[ "$output" == *"patch 0002-stale does not apply"* ]]
  [ ! -e "$TMP/calls" ]
  _stash_clean
  [ "$(git -C "$TMP/src" symbolic-ref --short HEAD)" = develop ]
  [ "$(git -C "$TMP/src" rev-parse HEAD)" = "$(git -C "$TMP/up" rev-parse v0.1.0)" ]
  [[ "$(_stash_version)" == "v0.1.0-1-g"* ]]
  [ ! -e "$TMP/home/.local/state/stash/recipe-patches" ]
}

@test "stash recipe: a failed build reverts the patches" {
  _stash_patch 0001-fix 3 patched
  _stash_sandbox 1 y MAKE_FAIL=1
  [ "$status" -ne 0 ]
  _stash_clean
  [ "$(git -C "$TMP/src" rev-parse HEAD)" = "$(git -C "$TMP/up" rev-parse v0.1.0)" ]
  [ ! -e "$TMP/home/.local/state/stash/recipe-patches" ]
}

@test "recipe completion: commands, names with descriptions, tags, install flags and variants" {
  local cap="$SHELL_ROOT/scripts/capture.zsh"
  run timeout 20 zsh "$cap" recipe ''
  [ "$status" -eq 0 ] && [[ $output == *"install -- print the commands"* && $output == *"check -- "* ]]
  run timeout 20 zsh "$cap" recipe install sta
  [[ $output == *"stash -- Stash media organizer"* ]]
  run timeout 20 zsh "$cap" recipe install --
  [[ $output == *"--variant"* && $output == *"--force"* && $output == *"--dry-run"* ]]
  run timeout 20 zsh "$cap" recipe install alacritty --variant ''
  [[ $output == *apt* ]]
  run timeout 20 zsh "$cap" recipe list vid
  [[ $output == *"video -- "*" recipes"* ]]
}

# stash_gotoolchain in a directory holding the go.mod lines given ("" for no go.mod).
_toolchain() {
  local d=$TMP/gomod
  rm -rf "$d" && mkdir -p "$d"
  [[ -n $1 ]] && printf '%s\n' "$1" >"$d/go.mod"
  (cd "$d" && bash -c ". '$PROVISION_ROOT/recipes/stash.sh' && stash_gotoolchain")
}

@test "stash recipe: builds with go.mod's toolchain, else its go version; STASH_GOTOOLCHAIN wins" {
  [ "$(_toolchain $'module x\ngo 1.25.0')" = go1.25.0 ]
  [ "$(_toolchain $'module x\ngo 1.22')" = go1.22.0 ]
  [ "$(_toolchain $'module x\ngo 1.25.0\ntoolchain go1.25.7')" = go1.25.7 ]
  [ -z "$(_toolchain '')" ]
  [ "$(STASH_GOTOOLCHAIN=local _toolchain $'go 1.25.0')" = local ]
}

# glava_installed with GLAVA_PREFIX and GLAVA_STAMP in $TMP.
_glava_installed() {
  GLAVA_PREFIX="$TMP/prefix" GLAVA_STAMP="$TMP/stamp" \
    bash -c ". '$PROVISION_ROOT/recipes/glava.sh' && glava_installed"
}

@test "glava recipe: installed means the prefix's glava (a system one does not count), at the recorded commit" {
  [ "$(_glava_installed)" = none ]
  mkdir -p "$TMP/prefix/bin" && printf '#!/bin/sh\n' >"$TMP/prefix/bin/glava" && chmod +x "$TMP/prefix/bin/glava"
  [ "$(_glava_installed)" = HEAD ]
  echo abc123 >"$TMP/stamp"
  [ "$(_glava_installed)" = abc123 ]
}

@test "glava recipe: config links into a missing shader path move to the build's, copied files and others stay" {
  local cfg="$TMP/cfg" sh="$TMP/prefix/etc/xdg/glava"
  mkdir -p "$cfg" "$sh/bars" "$sh/util" "$TMP/elsewhere"
  ln -s /etc/xdg/glava/bars "$cfg/bars"
  ln -s /etc/xdg/glava/util "$cfg/util"
  ln -s /etc/xdg/glava/gone "$cfg/gone"
  ln -s "$TMP/elsewhere" "$cfg/mine"
  echo copy >"$cfg/bars.glsl"
  run env GLAVA_PREFIX="$TMP/prefix" GLAVA_USER_CONFIG="$cfg" \
    bash -c ". '$PROVISION_ROOT/recipes/glava.sh' && glava_relink_config"
  [ "$status" -eq 0 ]
  [ "$(readlink "$cfg/bars")" = "$sh/bars" ] && [ "$(readlink "$cfg/util")" = "$sh/util" ]
  [ "$(readlink "$cfg/gone")" = /etc/xdg/glava/gone ]
  [ "$(readlink "$cfg/mine")" = "$TMP/elsewhere" ]
  [ "$(cat "$cfg/bars.glsl")" = copy ]
  [[ "$output" == *"bars now links to"*"(was /etc/xdg/glava/bars)"* ]]
  run env GLAVA_PREFIX="$TMP/prefix" GLAVA_USER_CONFIG="$cfg" \
    bash -c ". '$PROVISION_ROOT/recipes/glava.sh' && glava_relink_config"
  [ -z "$output" ]
}

@test "glava recipe: builds the fork's newest release by default, never the upstream clone" {
  run bash -c ". '$PROVISION_ROOT/recipes/glava.sh' && echo \"\$GLAVA_REPO\""
  [ "$output" = njhoffman/glava ]
  grep -q 'upd_prepare glava "$GLAVA_REPO" "${GLAVA_REF:-@release}"' "$PROVISION_ROOT/recipes/glava.sh"
}

@test "glava recipe: links from a checkout's just release are replaced, installed files are kept" {
  local lib="$TMP/prefix/lib/x86_64-linux-gnu" dev="$TMP/checkout/build"
  mkdir -p "$TMP/prefix/bin" "$lib" "$dev"
  echo bin >"$dev/glava" && echo lib >"$dev/libglava.so"
  ln -s "$dev/glava" "$TMP/prefix/bin/glava"
  ln -s "$dev/libglava.so" "$lib/libglava.so"
  run env GLAVA_PREFIX="$TMP/prefix" bash -c ". '$PROVISION_ROOT/recipes/glava.sh' && glava_unlink_dev '$lib'"
  [ "$status" -eq 0 ]
  [ ! -e "$TMP/prefix/bin/glava" ] && [ ! -e "$lib/libglava.so" ]
  [ "$(cat "$dev/glava")" = bin ] && [ "$(cat "$dev/libglava.so")" = lib ]
  [[ "$output" == *"replacing"*"bin/glava (a link to $dev/glava)"* ]]
  echo installed >"$TMP/prefix/bin/glava"
  run env GLAVA_PREFIX="$TMP/prefix" bash -c ". '$PROVISION_ROOT/recipes/glava.sh' && glava_unlink_dev '$lib'"
  [ -z "$output" ] && [ "$(cat "$TMP/prefix/bin/glava")" = installed ]
}

# picom_installed with PICOM_PREFIX in $TMP and a stub picom printing $1.
_picom_installed() {
  mkdir -p "$TMP/prefix/bin"
  printf '#!/bin/sh\necho "%s"\n' "$1" >"$TMP/prefix/bin/picom" && chmod +x "$TMP/prefix/bin/picom"
  PICOM_PREFIX="$TMP/prefix" bash -c ". '$PROVISION_ROOT/recipes/picom.sh' && picom_installed"
}

@test "picom recipe: the installed commit comes from the prefix's picom --version" {
  [ "$(PICOM_PREFIX="$TMP/none" bash -c ". '$PROVISION_ROOT/recipes/picom.sh' && picom_installed")" = none ]
  [ "$(_picom_installed 'v12 (git@github.com:yshui/picom revision dce4d9b)')" = dce4d9b ]
  [ "$(_picom_installed 'vgit-1926b')" = 1926b ]
  [ "$(_picom_installed 'v13')" = HEAD ]
  # one that does not run: unknown, so it is rebuilt
  printf '#!/bin/sh\nexit 127\n' >"$TMP/prefix/bin/picom"
  [ -z "$(PICOM_PREFIX="$TMP/prefix" bash -c ". '$PROVISION_ROOT/recipes/picom.sh' && picom_installed")" ]
}

# i3_installed with I3_PREFIX in $TMP and a stub i3 printing $1.
_i3_installed() {
  mkdir -p "$TMP/prefix/bin"
  printf '#!/bin/sh\necho "%s"\n' "$1" >"$TMP/prefix/bin/i3" && chmod +x "$TMP/prefix/bin/i3"
  I3_PREFIX="$TMP/prefix" bash -c ". '$PROVISION_ROOT/recipes/i3.sh' && i3_installed"
}

@test "i3 recipe: the installed version is the prefix's i3 --version (git describe output)" {
  [ "$(I3_PREFIX="$TMP/none" bash -c ". '$PROVISION_ROOT/recipes/i3.sh' && i3_installed")" = none ]
  [ "$(_i3_installed 'i3 version 4.24-20-g683c4f77 © 2009 Michael Stapelberg and contributors')" = 4.24-20-g683c4f77 ]
  [ "$(_i3_installed 'i3 version 4.25.1 © 2009 Michael Stapelberg and contributors')" = 4.25.1 ]
  [ "$(_i3_installed 'something else')" = HEAD ]
  printf '#!/bin/sh\nexit 127\n' >"$TMP/prefix/bin/i3"
  [ -z "$(I3_PREFIX="$TMP/prefix" bash -c ". '$PROVISION_ROOT/recipes/i3.sh' && i3_installed")" ]
}

@test "recipe broken: programs missing a library, with the recipe that rebuilds them" {
  mkdir -p "$TMP/b1" "$TMP/b2" "$TMP/stub"
  cp /bin/true "$TMP/b1/tmux"
  cp /bin/true "$TMP/b1/fine"
  cp /bin/true "$TMP/b2/strange"
  printf '#!/bin/sh\n' >"$TMP/b2/script" && chmod +x "$TMP/b2/script"
  printf '#!/bin/sh\ncase $1 in */fine) ;; */script) echo "not found" ;; *) printf "\\tlibgone.so.1 => not found\\n" ;; esac\n' >"$TMP/stub/ldd"
  chmod +x "$TMP/stub/ldd"
  PATH="$TMP/stub:$PATH" RECIPE_BIN_DIRS="$TMP/b1:$TMP/b2:$TMP/none" run "$PROVISION_ROOT/bin/recipe" broken
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "$TMP/b1/tmux: libgone.so.1 => not found  (recipe install tmux -f)" ]
  [ "${lines[1]}" = "$TMP/b2/strange: libgone.so.1 => not found" ]
  RECIPE_BIN_DIRS="$TMP/b1" run "$PROVISION_ROOT/bin/recipe" broken
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# glimmer_installed with GLIMMER_BIN in $TMP, a stub printing $1.
_glimmer_installed() {
  mkdir -p "$TMP/cargo/bin"
  printf '#!/bin/sh\necho "%s"\n' "$1" >"$TMP/cargo/bin/glimmer" && chmod +x "$TMP/cargo/bin/glimmer"
  GLIMMER_BIN="$TMP/cargo/bin/glimmer" bash -c ". '$PROVISION_ROOT/recipes/glimmer.sh' && glimmer_installed"
}

@test "glimmer recipe: the installed version is the tag of glimmer --version" {
  [ "$(GLIMMER_BIN="$TMP/none/glimmer" bash -c ". '$PROVISION_ROOT/recipes/glimmer.sh' && glimmer_installed")" = none ]
  [ "$(_glimmer_installed 'glimmer 0.13.0')" = v0.13.0 ]
  [ "$(_glimmer_installed 'glimmer 0.0.6')" = v0.0.6 ]
  [ "$(_glimmer_installed 'glimmer 0.13.0-dev')" = HEAD ]
  [ "$(_glimmer_installed '')" = HEAD ]
}

@test "glimmer recipe: the fork at a release tag, built by its own just install, on graphical hosts" {
  f="$PROVISION_ROOT/recipes/glimmer.sh"
  grep -qF 'upd_prepare glimmer njhoffman/glimmer "${GLIMMER_REF:-@release}"' "$f"
  grep -q '^  just install$' "$f"
  grep -qE '^glimmer[[:space:]]+gui$' "$PROVISION_ROOT/post/recipes.list"
  # crates.io's glimmer is the unmaintained upstream: never from the toolsets.
  ! grep -qE '^glimmer[[:space:]]' "$PROVISION_ROOT/manifest/toolsets/cargo.list"
  run "$PROVISION_ROOT/bin/recipe" show glimmer
  [ "$status" -eq 0 ]
  [[ $output == *"method recipe"* ]]
}

# --- soloist ---------------------------------------------------------------------

# _soloist_stub FILE DATE: a soloist printing a version with build DATE and,
# for `ctl now --json`, a playback_state with status $SOLOIST_STATUS.
_soloist_stub() {
  mkdir -p "${1%/*}"
  cat >"$1" <<STUB
#!/bin/sh
case "\$1" in
  --version) echo "soloist 1.3.10.71 build 1794592912 ($2) (g19412df6ea) (linux/x86_64)" ;;
  ctl) echo "{\"type\":\"playback_state\",\"status\":\"\${SOLOIST_STATUS:-paused}\"}" ;;
esac
STUB
  chmod +x "$1"
}

# Fixture: SOLOIST_BIN in $TMP; a stub curl whose HEAD answers Last-Modified
# $REMOTE_LM and whose download is a tarball holding a soloist of build
# $REMOTE_DATE (each download logged); a stub systemctl whose soloist MainPID
# is $SOLOIST_PID and which logs restarts.
_soloist_fixture() {
  mkdir -p "$TMP/bin" "$TMP/pkg"
  _soloist_stub "$TMP/pkg/soloist" "$REMOTE_DATE"
  tar -czf "$TMP/release.tar.gz" -C "$TMP/pkg" soloist
  cat >"$TMP/bin/curl" <<STUB
#!/bin/bash
for a; do [[ \$a == -*I* && \$a != --* ]] && { printf 'HTTP/2 200\r\nlast-modified: %s\r\n\r\n' "\$REMOTE_LM"; exit 0; }; done
while (( \$# )); do [[ \$1 == -o ]] && { echo download >>"$TMP/curl.log"; cp "$TMP/release.tar.gz" "\$2"; exit 0; }; shift; done
exit 1
STUB
  cat >"$TMP/bin/systemctl" <<STUB
#!/bin/sh
case "\$*" in
  *show*) echo "\${SOLOIST_PID:-0}" ;;
  *restart*) echo restart >>"$TMP/systemctl.log" ;;
  *) exit 1 ;;
esac
STUB
  chmod +x "$TMP/bin/curl" "$TMP/bin/systemctl"
  export PATH="$TMP/bin:$PATH" SOLOIST_BIN="$TMP/home/bin/soloist" SOLOIST_PROC="$TMP/proc"
}

_soloist() {
  bash -c ". '$PROVISION_ROOT/recipes/soloist.sh' && $*"
}

@test "soloist recipe: the build date comes from --version; none without a binary, unknown without a date" {
  export SOLOIST_BIN="$TMP/soloist"
  [ "$(_soloist soloist_build_date)" = none ]
  _soloist_stub "$SOLOIST_BIN" 20261113
  [ "$(_soloist soloist_build_date)" = 20261113 ]
  printf '#!/bin/sh\necho soloist dev\n' >"$SOLOIST_BIN"
  [ "$(_soloist soloist_build_date)" = unknown ]
}

@test "soloist recipe: days left count 90 days from the build date" {
  [ "$(_soloist "soloist_days_left $(date -u +%Y%m%d)")" -ge 89 ]
  [ "$(_soloist "soloist_days_left $(date -u -d '-100 days' +%Y%m%d)")" -lt 0 ]
}

@test "soloist recipe: installs when missing" {
  export REMOTE_LM='Fri, 13 Nov 2026 18:27:14 GMT' REMOTE_DATE=20261113
  _soloist_fixture
  run _soloist install
  [ "$status" -eq 0 ]
  [[ $output == *'soloist: none -> 20261113'* ]]
  [ "$(cat "$TMP/curl.log")" = download ]
  [ -x "$SOLOIST_BIN" ]
}

@test "soloist recipe: downloads nothing while the published build is not newer" {
  export REMOTE_LM='Fri, 13 Nov 2026 18:27:14 GMT' REMOTE_DATE=20261113
  _soloist_fixture
  _soloist_stub "$SOLOIST_BIN" 20261113
  run _soloist install
  [ "$status" -eq 0 ]
  [[ $output == *'build 20261113 is the newest;'*'days left'* ]]
  [ ! -e "$TMP/curl.log" ]
}

@test "soloist recipe: a newer published build replaces the binary" {
  export REMOTE_LM='Tue, 01 Dec 2026 10:00:00 GMT' REMOTE_DATE=20261201
  _soloist_fixture
  _soloist_stub "$SOLOIST_BIN" 20261113
  run _soloist install
  [ "$status" -eq 0 ]
  [[ $output == *'soloist: 20261113 -> 20261201'* ]]
  [ "$(_soloist soloist_build_date)" = 20261201 ]
}

@test "soloist recipe: an unreadable Last-Modified fails without touching the binary" {
  export REMOTE_LM='' REMOTE_DATE=20261201
  _soloist_fixture
  _soloist_stub "$SOLOIST_BIN" 20261113
  run _soloist install
  [ "$status" -eq 1 ]
  [[ $output == *'cannot read the build date'* ]]
  [ "$(_soloist soloist_build_date)" = 20261113 ]
}

@test "soloist recipe: a daemon on a replaced binary restarts unless it is playing; a current one is left alone" {
  export REMOTE_LM='' REMOTE_DATE=20261113 SOLOIST_PID=4242
  _soloist_fixture
  _soloist_stub "$SOLOIST_BIN" 20261113
  mkdir -p "$TMP/proc/4242"
  ln -s "$SOLOIST_BIN" "$TMP/proc/4242/exe"
  run _soloist soloist_restart_if_idle
  [ -z "$output" ] && [ ! -e "$TMP/systemctl.log" ]
  ln -sfn "$SOLOIST_BIN (deleted)" "$TMP/proc/4242/exe"
  SOLOIST_STATUS=playing run _soloist soloist_restart_if_idle
  [[ $output == *'is playing; systemctl --user restart soloist'* ]]
  [ ! -e "$TMP/systemctl.log" ]
  SOLOIST_STATUS=paused run _soloist soloist_restart_if_idle
  [[ $output == *'restarted on the new build'* ]]
  [ "$(cat "$TMP/systemctl.log")" = restart ]
}

@test "glava recipe: the OBS option matches the checkout (obs feature since 1.12.0, disable_obs before)" {
  mkdir -p "$TMP/new" "$TMP/old"
  printf "option('obs', type: 'feature', value: 'auto')\n" >"$TMP/new/meson_options.txt"
  printf "option('disable_obs', type: 'boolean', value: false)\n" >"$TMP/old/meson_options.txt"
  run bash -c ". '$PROVISION_ROOT/recipes/glava.sh' && glava_obs_off '$TMP/new' && glava_obs_off '$TMP/old'"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = -Dobs=disabled ]
  [ "${lines[1]}" = -Ddisable_obs=true ]
}


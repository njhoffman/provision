#!/usr/bin/env bash
# Shared helpers for deploy steps: privilege, manifest parsing, apt queries,
# GitHub-release installs, backups, and the rc-template linker.
#
# Globals provided by deploy: DEPLOY_ROOT SHELL_ROOT TIER DRY_RUN UPGRADE
# BACKUP_DIR DEPLOY_LOG GUI.

# shellcheck disable=SC2088 # "~/..." strings are display labels, not paths
has() { command -v "$1" >/dev/null 2>&1; }

# Run as root. `sudo -n` never prompts: preflight primes the credential cache
# and a keepalive keeps it warm, so a prompt here would mean the cache was
# lost; failing beats hanging behind a spinner.
# A step that calls this declares STEP_SUDO=1; with none selected preflight
# skipped sudo (NEED_SUDO=0), so say which declaration is missing.
as_root() {
  if ((EUID == 0)); then
    "$@"
  elif [[ ${NEED_SUDO:-1} == 0 ]]; then
    printf 'deploy: needs root (%s) but no selected step declares STEP_SUDO=1\n' "$1" >&2
    return 1
  else
    sudo -n "$@"
  fi
}

# Arch regex substituted for {arch} in manifest asset patterns. Release
# assets disagree on naming, so each arch matches all of its common spellings.
deploy_arch_re() {
  case $(uname -m) in
    x86_64 | amd64) printf '(x86_64|amd64|x64)' ;;
    aarch64 | arm64) printf '(aarch64|arm64)' ;;
    *) uname -m ;;
  esac
}

# Is a manifest row's tier included in the current deploy tier?
tier_includes() {
  # shellcheck disable=SC2153 # TIER is set by deploy
  [[ $1 == minimal || $TIER == full ]]
}

# Does a manifest row's hosts column (wsl, nowsl, or empty) match this host?
hosts_includes() {
  case ${1:-} in
    wsl) is_wsl ;;
    nowsl) ! is_wsl ;;
    *) return 0 ;;
  esac
}

# manifest_rows [method-glob]
# Emit "cmd<TAB>tier<TAB>method<TAB>source<TAB>extra" for rows in the current
# tier and host kind, optionally filtered by method (e.g. 'apt', 'gh*').
manifest_rows() {
  local filter=${1:-*} cmd tier method source extra hosts
  while IFS=$'\t' read -r cmd tier method source extra hosts; do
    [[ -z $cmd || $cmd == \#* ]] && continue
    # shellcheck disable=SC2053
    [[ $method == $filter ]] || continue
    tier_includes "$tier" || continue
    hosts_includes "$hosts" || continue
    printf '%s\t%s\t%s\t%s\t%s\n' "$cmd" "$tier" "$method" "$source" "${extra:--}"
  done <"$DEPLOY_ROOT/manifest/packages.tsv"
}

# apt_missing pkg... -> prints packages not currently installed
apt_missing() {
  local pkg status
  for pkg in "$@"; do
    # one line per architecture: a multiarch package (amd64 and i386) prints two
    status=$(dpkg-query -W -f='${db:Status-Status}\n' "$pkg" 2>/dev/null)
    grep -qx installed <<<"$status" || printf '%s\n' "$pkg"
  done
}

# apt_available pkg -> 0 if the configured repos have an install candidate
apt_available() {
  local cand
  cand=$(apt-cache policy "$1" 2>/dev/null | awk '/Candidate:/ {print $2}')
  [[ -n $cand && $cand != '(none)' ]]
}

apt_install() {
  as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"
}

# Third-party apt repos, one signed-by source per NAME: the keyring is
# $APT_KEYRINGS_DIR/NAME.gpg, the source $APT_SOURCES_DIR/NAME.list, and LINE
# is the deb line with {keyring} where the keyring path goes. bin/recipe gives
# recipes these too, as apt_repo, with an as_root that lets sudo prompt.
apt_repo_keyring() { printf '%s/%s.gpg' "${APT_KEYRINGS_DIR:-/etc/apt/keyrings}" "$1"; }
apt_repo_file() { printf '%s/%s.list' "${APT_SOURCES_DIR:-/etc/apt/sources.list.d}" "$1"; }

# apt_repo_present NAME LINE -> 0 when NAME's keyring is there and its source
# holds exactly LINE.
apt_repo_present() {
  local keyring
  keyring=$(apt_repo_keyring "$1")
  [[ -s $keyring && $(cat "$(apt_repo_file "$1")" 2>/dev/null) == "${2//\{keyring\}/$keyring}" ]]
}

# apt_repo_add NAME KEY_URL LINE: fetch the armored key into NAME's keyring,
# write the source, then apt-get update. Needs STEP_SUDO=1.
apt_repo_add() {
  local name=$1 key=$2 line=$3 keyring file tmp rc=0
  keyring=$(apt_repo_keyring "$name")
  file=$(apt_repo_file "$name")
  tmp=$(mktemp -d)
  if curl -fsSL "$key" -o "$tmp/key" &&
    gpg --batch --dearmor <"$tmp/key" >"$tmp/key.gpg" &&
    printf '%s\n' "${line//\{keyring\}/$keyring}" >"$tmp/list" &&
    as_root install -D -m 0644 "$tmp/key.gpg" "$keyring" &&
    as_root install -D -m 0644 "$tmp/list" "$file"; then
    as_root apt-get update || rc=1
  else
    rc=1
  fi
  rm -rf "$tmp"
  return "$rc"
}

# The first comma-separated command in a manifest cmd column, or '' for '-'.
manifest_primary_cmd() {
  [[ $1 == - ]] && return 0
  printf '%s' "${1%%,*}"
}

# Is every command of a manifest cmd column on PATH? A row is installed again
# when one is missing (dircnt added next to an ftee built before it existed),
# not only when its first command is. False for '-'.
manifest_cmds_present() {
  local c cmds
  [[ $1 == - ]] && return 1
  IFS=, read -ra cmds <<<"$1"
  for c in "${cmds[@]}"; do
    has "$c" || return 1
  done
}

# Version-manager shim directories from an older setup (asdf, pyenv, rbenv,
# nodenv, mise). A shim answers for a command with no version installed, so
# the command would look present and never be installed (minerva's asdf gh,
# node, pnpm). deploy runs with them left out of PATH; the ones dropped are in
# DEPLOY_SHIMS_DROPPED (space-separated) for preflight to name.
DEPLOY_SHIM_RE='/(\.asdf/(shims|bin)|\.pyenv/shims|\.rbenv/shims|\.nodenv/shims|mise/shims)/?$'
deploy_strip_shims() {
  local d kept='' parts
  DEPLOY_SHIMS_DROPPED=''
  IFS=: read -ra parts <<<"$PATH"
  for d in "${parts[@]}"; do
    [[ -n $d ]] || continue
    if [[ $d =~ $DEPLOY_SHIM_RE ]]; then
      DEPLOY_SHIMS_DROPPED+="${DEPLOY_SHIMS_DROPPED:+ }$d"
    else
      kept+="${kept:+:}$d"
    fi
  done
  PATH=$kept
}

# gh_asset_url <owner/repo> <asset-regex>
# Resolve the latest release asset matching the regex ({arch} expanded).
gh_asset_url() {
  local repo=$1 re=$2 auth=()
  re=${re//\{arch\}/$(deploy_arch_re)}
  [[ -n ${GITHUB_TOKEN:-} ]] && auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  curl -fsSL "${auth[@]}" "https://api.github.com/repos/$repo/releases/latest" |
    grep -oE '"browser_download_url": *"[^"]+"' |
    sed -E 's/.*"(https[^"]+)"/\1/' |
    grep -E "/$re\$" |
    head -n 1
}

# _extract <archive> <dest-dir>
_extract() {
  local f=$1 dest=$2
  mkdir -p "$dest"
  case $f in
    *.tar.gz | *.tgz) tar -xzf "$f" -C "$dest" ;;
    *.tar.xz) tar -xJf "$f" -C "$dest" ;;
    *.tar.bz2) tar -xjf "$f" -C "$dest" ;;
    *.zip) unzip -q -o "$f" -d "$dest" ;;
    *) cp "$f" "$dest/" ;;
  esac
}

# _shallowest <dir> <name> -> least-nested file called <name> (zip drops +x)
_shallowest() {
  find "$1" -type f -name "$2" -printf '%d %p\n' | sort -n | head -n 1 | cut -d' ' -f2-
}

# gh_install <cmd> <method> <owner/repo> <asset-regex>
#   gh      single executable copied to ~/.local/bin/<cmd> (from an archive,
#           or the asset itself when it is a bare binary)
#   gh-opt  whole archive tree kept in ~/.local/opt/<cmd>, executable symlinked
#   gh-deb  .deb installed through apt (pulls its dependencies)
gh_install() {
  local cmd=$1 method=$2 repo=$3 re=$4 url tmp exe
  url=$(gh_asset_url "$repo" "$re")
  if [[ -z $url ]]; then
    printf 'no release asset in %s matches %s\n' "$repo" "$re" >&2
    return 1
  fi
  printf 'asset: %s\n' "$url"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" RETURN
  curl -fsSL -o "$tmp/${url##*/}" "$url" || return 1

  mkdir -p "$HOME/.local/bin"
  case $method in
    gh-deb)
      # Needs root: the tools step is marked STEP_SUDO=1 for these rows.
      apt_install "$tmp/${url##*/}"
      ;;
    gh)
      _extract "$tmp/${url##*/}" "$tmp/x" || return 1
      exe=$(_shallowest "$tmp/x" "$cmd")
      # A bare executable asset (posh-linux-amd64) is the binary itself.
      [[ -z $exe && -f $tmp/x/${url##*/} ]] && exe="$tmp/x/${url##*/}"
      [[ -n $exe ]] || { printf 'no %s executable in archive\n' "$cmd" >&2; return 1; }
      install -m 0755 "$exe" "$HOME/.local/bin/$cmd"
      ;;
    gh-opt)
      local opt="$HOME/.local/opt/$cmd"
      _extract "$tmp/${url##*/}" "$tmp/x" || return 1
      # Unwrap a single top-level directory (nvim-linux-x86_64/ -> opt/nvim/)
      local top=("$tmp"/x/*)
      [[ ${#top[@]} -eq 1 && -d ${top[0]} ]] && top=("${top[0]}") || top=("$tmp/x")
      rm -rf "$opt" && mkdir -p "${opt%/*}" && mv "${top[0]}" "$opt"
      exe=$(_shallowest "$opt" "$cmd")
      [[ -n $exe ]] || { printf 'no %s executable in archive\n' "$cmd" >&2; return 1; }
      chmod +x "$exe" && ln -sfn "$exe" "$HOME/.local/bin/$cmd"
      ;;
    *)
      printf 'unknown method %s\n' "$method" >&2
      return 1
      ;;
  esac
}

# backup_path <path>
# Move a file/symlink/dir into $BACKUP_DIR, keeping its path relative to $HOME.
backup_path() {
  local src=$1 rel dest
  rel=${src#"$HOME"/}
  dest="$BACKUP_DIR/$rel"
  mkdir -p "${dest%/*}"
  mv "$src" "$dest"
}

# rc files: template name -> $HOME target; the templates are the shell
# configuration's own ($SHELL_ROOT/rc/)
RC_TEMPLATES=(profile bash_profile bashrc bashenv zshenv zprofile zshrc)

# link_rc_templates [record]
# Symlink each template into $HOME, backing up whatever was there. With
# "record", reports each file through the ui_* helpers.
link_rc_templates() {
  local record=${1:-} name src dest
  for name in "${RC_TEMPLATES[@]}"; do
    src="$SHELL_ROOT/rc/$name"
    dest="$HOME/.$name"
    if [[ -L $dest && $(readlink "$dest") == "$src" ]]; then
      [[ -n $record ]] && ui_present "~/.$name" "linked"
      continue
    fi
    if ((DRY_RUN)); then
      ui_planned "~/.$name" "$([[ -e $dest || -L $dest ]] && echo 'back up and ')link to rc/$name"
      continue
    fi
    local how='linked'
    if [[ -e $dest || -L $dest ]]; then
      backup_path "$dest" && how="linked, old file backed up"
    fi
    ln -s "$src" "$dest"
    [[ -n $record ]] && ui_changed "~/.$name" "$how"
  done
  return 0
}

# unlink_bin_compat [record]
# Earlier deploys linked ~/bin -> scripts/ for configs that still said
# ~/bin/<script>; those were rewritten, so remove that link. Only a symlink to
# this checkout's or ~/.shell's scripts/ is removed; a real ~/bin, or a link
# elsewhere, is left alone.
unlink_bin_compat() {
  local record=${1:-} dest="$HOME/bin" target
  [[ -L $dest ]] || return 0
  target=$(readlink "$dest")
  [[ $target == "$SHELL_ROOT/scripts" || $target == "$HOME/.shell/scripts" ]] || return 0
  if ((DRY_RUN)); then
    ui_planned "~/bin" "remove the old link to scripts/"
    return 0
  fi
  rm -f "$dest"
  [[ -n $record ]] && ui_changed "~/bin" "removed the old link to scripts/"
  return 0
}

# Host-local env file read by env/exports.sh. Deploy owns only the
# SHELL_TIER line; anything else in the file is preserved.
SHELL_LOCAL_ENV="${XDG_CONFIG_HOME:-$HOME/.config}/shell/local.sh"

# Point the repo at the tracked .githooks/ (prepare-commit-msg records shell
# env counts as commit trailers). Skipped where ~/.shell isn't a git checkout.
set_repo_hooks() {
  local record=${1:-}
  git -C "$SHELL_ROOT" rev-parse --git-dir >/dev/null 2>&1 || return 0
  [[ -d $SHELL_ROOT/.githooks ]] || return 0
  if [[ $(git -C "$SHELL_ROOT" config --get core.hooksPath) == .githooks ]]; then
    [[ -n $record ]] && ui_present "git hooks" "core.hooksPath=.githooks"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "git hooks" "set core.hooksPath=.githooks"
    return 0
  fi
  git -C "$SHELL_ROOT" config core.hooksPath .githooks
  [[ -n $record ]] && ui_changed "git hooks" "core.hooksPath=.githooks"
  return 0
}

write_tier_file() {
  local line="export SHELL_TIER=$TIER"
  if [[ -r $SHELL_LOCAL_ENV ]] && grep -qxF "$line" "$SHELL_LOCAL_ENV"; then
    ui_present "~/${SHELL_LOCAL_ENV#"$HOME"/}" "SHELL_TIER=$TIER"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "~/${SHELL_LOCAL_ENV#"$HOME"/}" "set SHELL_TIER=$TIER"
    return 0
  fi
  mkdir -p "${SHELL_LOCAL_ENV%/*}"
  local tmp
  tmp=$(mktemp)
  if [[ -r $SHELL_LOCAL_ENV ]]; then
    grep -v '^export SHELL_TIER=' "$SHELL_LOCAL_ENV" >"$tmp"
  else
    printf '# Host-local shell env. Sourced by ~/.shell/env/exports.sh; not in git.\n' >"$tmp"
  fi
  printf '%s\n' "$line" >>"$tmp"
  mv "$tmp" "$SHELL_LOCAL_ENV"
  ui_changed "~/${SHELL_LOCAL_ENV#"$HOME"/}" "SHELL_TIER=$TIER"
}

# Detect a graphical environment on this host (fonts, clipboard tools, and
# X-forwarding hints only make sense with one).
detect_gui() {
  # DEPLOY_GUI=0/1 overrides detection (run-docker pins it: a first run that installs a
  # display manager makes graphical.target the default, so the second would differ).
  [[ -n ${DEPLOY_GUI:-} ]] && { [[ $DEPLOY_GUI == 1 ]]; return; }
  [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]] && return 0
  [[ $(systemctl get-default 2>/dev/null) == graphical.target ]] && return 0
  return 1
}

# Running under WSL? Terminal-side concerns (fonts) belong to Windows there.
# DEPLOY_WSL=0/1 overrides detection (tests).
is_wsl() {
  [[ -n ${DEPLOY_WSL:-} ]] && { [[ $DEPLOY_WSL == 1 ]]; return; }
  [[ -n ${WSL_DISTRO_NAME:-} ]] || grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null
}

# --- project clones: ghq's layout, linked into ~/git ---------------------------
# A repo is host/owner/name. Its clone lives at ghq_dir (ghq.root, default
# ~/ghq) and ~/git/<name> ($GIT_LINK_DIR) links to it. Plain git clones the
# same layout ghq get would, so this works before ghq is installed.

# ghq_dir REPO: the clone's path.
ghq_dir() {
  local root
  root=$(git config --global ghq.root 2>/dev/null || true)
  root=${root:-$HOME/ghq}
  printf '%s/%s\n' "${root/#\~/$HOME}" "$1"
}

# repo_url_key URL: host/owner/name from an ssh, scp-style or https URL, for
# telling whether two clones are the same repository.
repo_url_key() {
  sed -E 's#^[a-z+]+://##; s#^[^@/]*@##; s#:#/#; s#\.git$##; s#/+$##' <<<"$1"
}

# _repo_clean DIR: no changes to tracked files and no stashes.
_repo_clean() {
  [[ -z $(git -C "$1" status --porcelain --untracked-files=no --ignore-submodules=all) &&
    -z $(git -C "$1" stash list) ]]
}

# repo_checkout REPO URL [REF]: adopt a real clone at ~/git/<name> into ghq
# (when it is the same repository, clean, and ghq has none), clone or update
# the ghq clone (repo_sync), then link ~/git/<name> to it (repo_link).
repo_checkout() {
  local repo=$1 url=$2 ref=${3:-} dir link label
  dir=$(ghq_dir "$repo")
  link=${GIT_LINK_DIR:-$HOME/git}/${repo##*/}
  label=${link/#$HOME/\~}
  if [[ -d $link && ! -L $link && -d $link/.git && ! -e $dir ]] &&
    [[ $(repo_url_key "$(git -C "$link" remote get-url origin 2>/dev/null)") == "$(repo_url_key "$url")" ]]; then
    if ! _repo_clean "$link"; then
      ui_skipped "$label" "a clone, not a link; not moved into ghq: it has local changes or stashes"
    elif ((DRY_RUN)); then
      ui_planned "$label" "move to ${dir/#$HOME/\~}, link here"
      return 0
    else
      mkdir -p "${dir%/*}" && mv "$link" "$dir" && ln -s "$dir" "$link" &&
        ui_changed "$label" "moved to ${dir/#$HOME/\~}, linked"
    fi
  fi
  repo_sync "$repo" "$url" "$ref" || return 1
  repo_link "$repo"
}

# repo_sync REPO URL [REF]: clone into ghq_dir (at REF), or fast-forward an
# existing clone when that loses nothing: on origin's default branch (REF when
# given), no local changes, nothing unpushed. Otherwise says why not.
repo_sync() {
  repo_sync_dir "$(ghq_dir "$1")" "$1" "$2" "${3:-}"
}

# repo_sync_dir DIR LABEL URL [REF]: repo_sync for a clone at DIR (not ghq's).
repo_sync_dir() {
  local dir=$1 repo=$2 url=$3 ref=${4:-} branch default up behind ahead note=
  if [[ ! -d $dir/.git ]]; then
    if [[ -e $dir ]]; then
      ui_failed "$repo" "${dir/#$HOME/\~} exists and is not a git clone"
      return 1
    fi
    ((DRY_RUN)) || mkdir -p "${dir%/*}"
    ui_run "$repo${ref:+@$ref}" git clone -q ${ref:+--branch "$ref"} "$url" "$dir"
    return
  fi
  if ((DRY_RUN)); then
    ui_planned "$repo" "fetch, fast-forward when clean"
    return 0
  fi
  if ! git -C "$dir" fetch -q origin 2>>"$DEPLOY_LOG"; then
    ui_skipped "$repo" "cannot fetch origin"
    return 0
  fi
  branch=$(git -C "$dir" symbolic-ref -q --short HEAD) || {
    ui_skipped "$repo" "detached HEAD; not updated"
    return 0
  }
  default=$ref
  if [[ -z $default ]]; then
    default=$(git -C "$dir" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) &&
      default=${default#origin/}
  fi
  if [[ -n $default && $branch != "$default" ]]; then
    ui_skipped "$repo" "on $branch, not $default; not updated"
    return 0
  fi
  up=refs/remotes/origin/$branch
  if ! git -C "$dir" rev-parse -q --verify "$up" >/dev/null; then
    ui_skipped "$repo" "origin has no $branch; not updated"
    return 0
  fi
  behind=$(git -C "$dir" rev-list --count "HEAD..$up")
  ahead=$(git -C "$dir" rev-list --count "$up..HEAD")
  if ((behind == 0)); then
    ((ahead)) && note="; $ahead unpushed"
    ui_present "$repo" "$branch up to date$note"
    return 0
  fi
  if ((ahead)); then
    ui_skipped "$repo" "$branch has diverged ($ahead ahead, $behind behind); not updated"
    return 0
  fi
  if [[ -n $(git -C "$dir" status --porcelain --untracked-files=no --ignore-submodules=all) ]]; then
    ui_skipped "$repo" "$behind behind, local changes; not updated"
    return 0
  fi
  ui_run "$repo ($behind new)" git -C "$dir" merge -q --ff-only "$up"
}

# repo_link REPO: ~/git/<name> -> the ghq clone. A link elsewhere or a real
# directory there is reported and left alone.
repo_link() {
  local repo=$1 dir link label target
  dir=$(ghq_dir "$repo")
  link=${GIT_LINK_DIR:-$HOME/git}/${repo##*/}
  label=${link/#$HOME/\~}
  if [[ -L $link ]]; then
    target=$(readlink -f "$link")
    if [[ $target == "$(readlink -f "$dir")" ]]; then
      ui_present "$label" "-> ${dir/#$HOME/\~}"
    else
      ui_skipped "$label" "links to ${target/#$HOME/\~}, not ${dir/#$HOME/\~}; left alone"
    fi
    return 0
  fi
  if [[ -e $link ]]; then
    ui_skipped "$label" "a directory, not a link to ${dir/#$HOME/\~}; left alone"
    return 0
  fi
  if ((DRY_RUN)); then
    ui_planned "$label" "link -> ${dir/#$HOME/\~}"
    return 0
  fi
  [[ -d $dir ]] || return 0
  mkdir -p "${link%/*}" && ln -s "$dir" "$link" && ui_changed "$label" "-> ${dir/#$HOME/\~}"
}

# user_unit_stale UNIT [CHANGED]: why running user UNIT needs a restart, or nothing
# when it is up to date. CHANGED=1: its link was made this run. Otherwise its unit
# file changed (NeedDaemonReload, or newer than the unit's start), or its code did:
# the ExecStart program, or every file of the tool package it links into
# (scripts/tools/NAME/), newer than the start. Bytecode (__pycache__, *.pyc, *.zwc)
# does not count: a daemon writes it after it starts. No start time (systemd
# without --timestamp=unix) counts as up to date.
user_unit_stale() {
  local unit=$1 changed=${2:-0} props start frag path target
  if ((changed)); then
    echo "link changed"
    return 0
  fi
  props=$(systemctl --user show "$unit" -p ActiveEnterTimestamp -p NeedDaemonReload \
    -p FragmentPath -p ExecStart --timestamp=unix 2>/dev/null) || return 0
  start=$(sed -n 's/^ActiveEnterTimestamp=@\([0-9][0-9]*\).*/\1/p' <<<"$props")
  [[ -n $start ]] || return 0
  if grep -qx 'NeedDaemonReload=yes' <<<"$props"; then
    echo "unit file changed"
    return 0
  fi
  frag=$(sed -n 's/^FragmentPath=//p' <<<"$props")
  if [[ -n $frag && -e $frag ]] && (($(stat -L -c %Y "$frag") > start)); then
    echo "unit file changed"
    return 0
  fi
  path=$(sed -n 's/^ExecStart={ path=\([^ ;]*\).*/\1/p' <<<"$props" | head -n 1)
  [[ -n $path && -e $path ]] || return 0
  target=$(readlink -f "$path")
  if [[ $target != "$path" ]]; then
    # a link into a tool package: any of its files
    [[ -n $(find "${target%/*}" -type f ! -path '*/__pycache__/*' ! -name '*.pyc' \
      ! -name '*.zwc' -newermt "@$start" -print -quit 2>/dev/null) ]] && echo "code changed"
  elif (($(stat -c %Y "$target") > start)); then
    echo "code changed"
  fi
  return 0
}

# user_unit_refresh UNIT [CHANGED]: with the X session up, start user UNIT when it
# is not running, restart it when user_unit_stale gives a reason (reloading systemd
# first for a changed unit file), else report it running. Nothing outside an X
# session, where the units start with xsession.target, except under WSL, which has none.
user_unit_refresh() {
  local unit=$1 changed=${2:-0} why
  is_wsl || systemctl --user is-active -q xsession.target 2>/dev/null || return 0
  if ! systemctl --user is-active -q "$unit" 2>/dev/null; then
    ui_run "start $unit" systemctl --user start "$unit"
    return
  fi
  why=$(user_unit_stale "$unit" "$changed")
  if [[ -z $why ]]; then
    ui_present "$unit" "running, up to date"
    return 0
  fi
  if [[ $why == "unit file changed" ]] && ((!DRY_RUN)); then
    systemctl --user daemon-reload || return 1
  fi
  ui_run "restart $unit ($why)" systemctl --user restart "$unit"
}

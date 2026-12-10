#!/usr/bin/env bash
# Install the tools in manifest/toolsets/*.list (written on a configured
# host by bin/tools-snapshot) that this host lacks: cargo crates through
# cargo-binstall when it is installed (prebuilt binaries, compiling only as its
# fallback), else cargo install --locked; go install PACKAGE@latest; uv tool
# install (with its --with extras, and --from git+SOURCE); pnpm add -g;
# luarocks install --local; gem install --user-install. Present tools are counted,
# not reinstalled (updates stay with cargo install-update, gup, uv tool
# upgrade, pnpm update -g). A uv install blocked by executables an old pipx
# venv or pip --user install left in ~/.local/bin takes them over (pipx
# uninstall, then --force); other clashing files are kept and the install fails.
# Lua rocks go in ~/.luarocks, gems in the user's gem directory. A failed install is reported and the rest go on.
# No root needed.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
STEP_TITLE='Toolsets (cargo, go, uv, pnpm, luarocks, gem lists)'
STEP_TIERS='full'

TOOLSETS_DIR=${TOOLSETS_DIR:-$DEPLOY_ROOT/manifest/toolsets}

# _toolset_rows FILE: the list's rows, comments and blank lines left out.
_toolset_rows() { [[ -f $1 ]] && grep -vE '^[[:space:]]*(#|$)' "$1"; }

# _toolset_install NAME LABEL CMD...: run one install, report it.
_toolset_install() {
  local name=$1 label=$2
  shift 2
  if ((DRY_RUN)); then
    ui_planned "$label" "$*"
    return 0
  fi
  ui_run "$label" "$@"
}

# _toolset_summary KIND PRESENT TOTAL FAILED
_toolset_summary() {
  local kind=$1 present=$2 total=$3 failed=$4
  if ((total == 0)); then
    ui_skipped "$kind" "no ${kind}.list rows"
  elif ((failed)); then
    ui_failed "$kind" "$failed of $total failed ($present already here)"
  else
    ui_present "$kind" "$present of $total already here"
  fi
}

_toolsets_cargo() {
  local list=$TOOLSETS_DIR/cargo.list crate bins src have total=0 present=0 failed=0 b missing
  local -a cmd
  [[ -f $list ]] || return 0
  if ! has cargo; then
    ui_skipped "cargo" "cargo not found (the tools step installs Rust)"
    return 0
  fi
  have=" $(cargo install --list 2>/dev/null | awk '/^[^ ]/ { print $1 }' | tr '\n' ' ') "
  while IFS=$'\t' read -r crate bins src; do
    total=$((total + 1))
    missing=0
    IFS=, read -ra bl <<<"$bins"
    for b in "${bl[@]}"; do has "$b" || missing=1; done
    if [[ $have == *" $crate "* ]] || ((!missing)); then
      present=$((present + 1))
      continue
    fi
    # cargo-binstall ignores --git when it falls back to compiling (it runs
    # cargo install CRATE --version from crates.io), so git rows use cargo.
    if [[ -n $src && $src != - ]]; then
      cmd=(cargo install --locked --git "$src")
    elif has cargo-binstall; then
      cmd=(cargo binstall --no-confirm --locked)
    else
      cmd=(cargo install --locked)
    fi
    _toolset_install "$crate" "cargo $crate" "${cmd[@]}" "$crate" || failed=$((failed + 1))
  done < <(_toolset_rows "$list")
  _toolset_summary cargo "$present" "$total" "$failed"
  ((failed == 0))
}

_toolsets_go() {
  local list=$TOOLSETS_DIR/go.list bin pkg total=0 present=0 failed=0 gobin
  [[ -f $list ]] || return 0
  if ! has go; then
    ui_skipped "go" "go not found (the tools step installs Go)"
    return 0
  fi
  gobin=${GOBIN:-$(go env GOPATH 2>/dev/null)/bin}
  while IFS=$'\t' read -r bin pkg; do
    total=$((total + 1))
    if [[ -x $gobin/$bin ]] || has "$bin"; then
      present=$((present + 1))
      continue
    fi
    _toolset_install "$bin" "go $bin" go install "$pkg@latest" || failed=$((failed + 1))
  done < <(_toolset_rows "$list")
  _toolset_summary go "$present" "$total" "$failed"
  ((failed == 0))
}

# _uv_clashes: the executables uv refused to overwrite in its last install,
# space-separated, read from the log ("Executable(s) already exist(s): a, b").
_uv_clashes() {
  # shellcheck disable=SC2016 # literal backticks in the message
  tail -n 40 "$DEPLOY_LOG" 2>/dev/null |
    sed -nE 's/^error: Executables? already exists?: (.*) \(use `--force` to overwrite\)$/\1/p' |
    tail -n 1 | tr -d ','
}

# _uv_owner EXE: what put EXE in uv's bin directory, when uv may replace it:
# "pipx VENV" (a link into a pipx venv) or "pip" (a pip console-script stub).
# Anything else (a binary, a hand-written script) returns 1 and is kept.
_uv_owner() {
  local f=${UV_TOOL_BIN_DIR:-${XDG_BIN_HOME:-$HOME/.local/bin}}/$1
  if [[ -L $f ]]; then
    local t venvs=${PIPX_HOME:-$HOME/.local/share/pipx}/venvs/
    t=$(readlink "$f")
    if [[ $t == "$venvs"* ]]; then
      t=${t#"$venvs"}
      printf 'pipx %s\n' "${t%%/*}"
    elif [[ $t =~ /pipx/venvs/([^/]+)/ ]]; then
      printf 'pipx %s\n' "${BASH_REMATCH[1]}"
    else
      return 1
    fi
    return 0
  fi
  [[ -f $f ]] || return 1
  head -n 1 "$f" | grep -qE '^#!.*python' || return 1
  (($(wc -l <"$f") <= 12)) || return 1
  grep -qE '^from [A-Za-z0-9_.]+ import ' "$f" && grep -q 'sys.exit(' "$f" || return 1
  echo pip
}

# _toolset_uv TOOL CMD...: uv tool install CMD; when it stops on executables a
# pipx venv or pip --user install left behind, uninstall those pipx venvs and
# install again with --force, so uv manages the tool from then on.
_toolset_uv() {
  local tool=$1 label="uv $1" rc e owner ok=1 v
  shift
  local -a venvs=()
  if ((DRY_RUN)); then
    ui_planned "$label" "$*"
    return 0
  fi
  ui_wait "$label" "$@" && { ui_changed "$label" "$UI_TOOK"; return 0; }
  rc=$?
  local clashes
  clashes=$(_uv_clashes)
  [[ -n $clashes ]] || ok=0
  for e in $clashes; do
    owner=$(_uv_owner "$e") || { ok=0; break; }
    [[ $owner == pipx\ * && " ${venvs[*]} " != *" ${owner#pipx } "* ]] && venvs+=("${owner#pipx }")
  done
  # pipx itself can be broken (its interpreter gone) while its venvs still
  # run; then uv overwrites the links and the orphaned venvs are removed after.
  local pipx_ok=0 pipx_home=${PIPX_HOME:-$HOME/.local/share/pipx}
  has pipx && pipx --version >/dev/null 2>&1 && pipx_ok=1
  if ((ok && pipx_ok)); then
    for v in "${venvs[@]}"; do ui_wait "pipx uninstall $v" pipx uninstall "$v" || { ok=0; break; }; done
  fi
  if ((ok)); then
    ui_wait "$label" "${@:1:3}" --force "${@:4}"
    rc=$?
    if ((rc == 0)); then
      if ((!pipx_ok)); then
        for v in "${venvs[@]}"; do
          [[ -n $v && $v != */* && -d $pipx_home/venvs/$v ]] && rm -r -- "${pipx_home:?}/venvs/$v"
        done
      fi
      ui_changed "$label" "replaced the pipx/pip copy ($UI_TOOK)"
      return 0
    fi
  fi
  ui_failed "$label" "exit $rc after $UI_TOOK"
  ui_log_tail 8
  return "$rc"
}

_toolsets_uv() {
  local list=$TOOLSETS_DIR/uv.list tool with src have total=0 present=0 failed=0 w
  local -a cmd
  [[ -f $list ]] || return 0
  if ! has uv; then
    ui_skipped "uv" "uv not found (the tools step installs it)"
    return 0
  fi
  have=" $(uv tool list 2>/dev/null | awk '/^[^ -]/ { print $1 }' | tr '\n' ' ') "
  while IFS=$'\t' read -r tool with src; do
    total=$((total + 1))
    if [[ $have == *" $tool "* ]]; then
      present=$((present + 1))
      continue
    fi
    cmd=(uv tool install)
    if [[ -n $with && $with != - ]]; then
      IFS=, read -ra wl <<<"$with"
      for w in "${wl[@]}"; do cmd+=(--with "$w"); done
    fi
    [[ -n $src && $src != - ]] && cmd+=(--from "git+$src")
    _toolset_uv "$tool" "${cmd[@]}" "$tool" || failed=$((failed + 1))
  done < <(_toolset_rows "$list")
  _toolset_summary uv "$present" "$total" "$failed"
  ((failed == 0))
}

_toolsets_pnpm() {
  local list=$TOOLSETS_DIR/pnpm.list pkg have total=0 present=0 failed=0
  [[ -f $list ]] || return 0
  if ! has pnpm; then
    ui_skipped "pnpm" "pnpm not found (the tools step installs it)"
    return 0
  fi
  have=" $(pnpm ls -g --depth 0 --json 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except ValueError:
    d = {}
d = d[0] if isinstance(d, list) and d else d
print(" ".join((d or {}).get("dependencies", {})))' 2>/dev/null) "
  while read -r pkg _; do
    total=$((total + 1))
    if [[ $have == *" $pkg "* ]]; then
      present=$((present + 1))
      continue
    fi
    _toolset_install "$pkg" "pnpm $pkg" pnpm add -g "$pkg" || failed=$((failed + 1))
  done < <(_toolset_rows "$list")
  _toolset_summary pnpm "$present" "$total" "$failed"
  ((failed == 0))
}

# _toolsets_names KIND HAVE CMD...: KIND.list's names (one a line) not among
# HAVE (space-separated), each installed with CMD NAME.
_toolsets_names() {
  local kind=$1 have=" $2 " name total=0 present=0 failed=0
  shift 2
  # fd 3: an install must not read the list from stdin.
  while read -r -u 3 name _; do
    total=$((total + 1))
    if [[ $have == *" $name "* ]]; then
      present=$((present + 1))
      continue
    fi
    _toolset_install "$name" "$kind $name" "$@" "$name" || failed=$((failed + 1))
  done 3< <(_toolset_rows "$TOOLSETS_DIR/$kind.list")
  _toolset_summary "$kind" "$present" "$total" "$failed"
  ((failed == 0))
}

_toolsets_luarocks() {
  [[ -f $TOOLSETS_DIR/luarocks.list ]] || return 0
  if ! has luarocks; then
    ui_skipped "luarocks" "luarocks not found (the packages step installs it)"
    return 0
  fi
  # Lua 5.1, which Neovim's LuaJIT runs.
  _toolsets_names luarocks "$(luarocks --lua-version 5.1 list --porcelain 2>/dev/null | cut -f1 | tr '\n' ' ')" \
    luarocks --lua-version 5.1 install --local
}

_toolsets_gem() {
  [[ -f $TOOLSETS_DIR/gem.list ]] || return 0
  if ! has gem; then
    ui_skipped "gem" "gem not found"
    return 0
  fi
  _toolsets_names gem "$(gem list --local --no-versions 2>/dev/null | tr '\n' ' ')" gem install --user-install --no-document
}

step_run() {
  local rc=0
  if ! ls "$TOOLSETS_DIR"/*.list >/dev/null 2>&1; then
    ui_skipped "toolsets" "no lists in ${TOOLSETS_DIR/#$HOME/\~} (bin/tools-snapshot writes them)"
    return 0
  fi
  _toolsets_cargo || rc=1
  _toolsets_go || rc=1
  _toolsets_uv || rc=1
  _toolsets_pnpm || rc=1
  _toolsets_luarocks || rc=1
  _toolsets_gem || rc=1
  return "$rc"
}

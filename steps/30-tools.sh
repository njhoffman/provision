#!/usr/bin/env bash
# Tools in manifest/packages.tsv that apt does not install: GitHub releases (fzf,
# nvim and lsd lag years behind in apt), fn rows, language package managers, ghq
# clones linked into ~/.local/bin, and single scripts fetched from a URL.

# shellcheck disable=SC2034 # STEP_* (and globals like SUDO_KEEPALIVE_PID) are read by ./deploy
# gh-deb rows (fastfetch, gh) install their .deb through apt, as root.
STEP_SUDO=1
STEP_TITLE='Release tools'

step_run() {
  local rc=0 cmd tier method source extra primary
  local -A seen=()
  while IFS=$'\t' read -r cmd _ method source extra; do
    [[ $method == apt ]] && continue
    primary=$(manifest_primary_cmd "$cmd")
    # A later row for the same commands is the fallback of an earlier one (fzf):
    # not a second copy on --upgrade.
    if [[ -n ${seen[$cmd]:-} ]] && manifest_cmds_present "$cmd"; then continue; fi
    seen[$cmd]=1
    if manifest_cmds_present "$cmd" && ((!UPGRADE)); then
      ui_present "$primary" "$(command -v "$primary")"
      continue
    fi
    case $method in
      gh | gh-opt | gh-deb)
        ui_run "$primary ($source)" gh_install "$primary" "$method" "$source" "$extra" || rc=1
        ;;
      fn)
        if ! declare -F "$source" >/dev/null; then
          ui_failed "$primary" "manifest names unknown function $source"
          rc=1
          continue
        fi
        "$source" "$primary" || rc=1
        ;;
      go | cargo | pnpm | uv | ghq)
        # The toolchain is installed per host (or by an earlier row), and a host
        # without it just goes without these programs.
        if ! has "$method"; then
          ui_skipped "$primary" "$method not installed"
          continue
        fi
        ui_run "$primary ($method: $source)" "_install_$method" "$source" "$extra" || rc=1
        ;;
      url)
        ui_run "$primary ($source)" _install_url "$primary" "$source" || rc=1
        ;;
    esac
  done < <(manifest_rows)
  return "$rc"
}

_install_go() { go install "$1@latest"; }
# _install_cargo CRATE [FEATURES]: FEATURES comma-separated, or - for none
_install_cargo() {
  local -a features=()
  [[ -n ${2-} && $2 != - ]] && features=(--features "$2")
  cargo install --locked "${features[@]}" "$1"
}
_install_pnpm() { pnpm add -g "$1"; }
_install_uv() { uv tool install --upgrade "$1"; }

# _install_ghq OWNER/REPO PATH[,PATH...]: clone or update, then link each path in
# the repo into ~/.local/bin under its base name.
_install_ghq() {
  local repo=$1 root path
  local -a paths
  IFS=, read -ra paths <<<"$2"
  ghq get -u "$repo" || return
  root="$(ghq root)/github.com/$repo"
  mkdir -p "$HOME/.local/bin"
  for path in "${paths[@]}"; do
    [[ -x $root/$path ]] || { printf 'no executable %s in %s\n' "$path" "$repo" >&2; return 1; }
    ln -sfn "$root/$path" "$HOME/.local/bin/${path##*/}" || return
  done
}

# fn row: Go from go.dev into ~/.local/opt/go. Not apt, whose Go is too old on some
# releases to fetch the toolchain a module asks for. A go from elsewhere (apt, say)
# is left alone, even on --upgrade.
install_go_toolchain() {
  local active
  active=$(command -v go 2>/dev/null)
  if [[ -n $active && $active != "$HOME/.local/opt/go/bin/go" ]]; then
    ui_present "$1" "$active"
    return 0
  fi
  ui_run "$1 (go.dev)" _fetch_go
}

_fetch_go() (
  local arch tmp file sum
  case $(uname -m) in
    x86_64) arch=amd64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) printf 'no Go download for %s\n' "$(uname -m)" >&2; exit 1 ;;
  esac
  tmp=$(mktemp -d) || exit
  trap 'rm -rf "$tmp"' EXIT
  read -r file sum < <(curl -fsSL 'https://go.dev/dl/?mode=json' | python3 -c '
import json, sys
release = next(r for r in json.load(sys.stdin) if r["stable"])
f = next(f for f in release["files"]
         if f["os"] == "linux" and f["arch"] == sys.argv[1] and f["kind"] == "archive")
print(f["filename"], f["sha256"])' "$arch")
  [[ -n ${sum:-} ]] || { printf 'no Go release found for linux/%s\n' "$arch" >&2; exit 1; }
  curl -fsSL "https://go.dev/dl/$file" -o "$tmp/$file" || exit
  if [[ $(sha256sum "$tmp/$file" | cut -d' ' -f1) != "$sum" ]]; then
    printf 'checksum mismatch for %s\n' "$file" >&2
    exit 1
  fi
  tar -xzf "$tmp/$file" -C "$tmp" && [[ -x $tmp/go/bin/go ]] || exit 1
  mkdir -p "$HOME/.local/opt" || exit
  rm -rf "$HOME/.local/opt/go"
  mv "$tmp/go" "$HOME/.local/opt/go"
)

# fn row: Rust from rustup. --no-modify-path: env/paths.sh already reads ~/.cargo/env.
install_rustup() {
  if has rustup; then
    ui_run "$1 (update)" rustup update
  else
    ui_run "$1 (rustup.rs)" _fetch_rustup
  fi
}

_fetch_rustup() (
  local tmp
  tmp=$(mktemp -d) || exit
  trap 'rm -rf "$tmp"' EXIT
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs -o "$tmp/rustup-init.sh" || exit
  sh "$tmp/rustup-init.sh" -y --no-modify-path --profile minimal --default-toolchain stable
)

# fn row: uv, the one Python tool manager (pip/pipx are not installed). The
# standalone installer puts uv and uvx in ~/.local/bin; UV_NO_MODIFY_PATH: the
# rc files are deploy's. `uv self update` keeps that install current.
install_uv() {
  if has uv; then
    ui_run "$1 (update)" uv self update
  else
    ui_run "$1 (astral.sh)" _fetch_uv
  fi
}

_fetch_uv() (
  local tmp
  tmp=$(mktemp -d) || exit
  trap 'rm -rf "$tmp"' EXIT
  curl --proto '=https' --tlsv1.2 -LsSf https://astral.sh/uv/install.sh -o "$tmp/uv-install.sh" || exit
  UV_NO_MODIFY_PATH=1 sh "$tmp/uv-install.sh"
)

# fn row: Claude Code from Anthropic's native installer (claude.ai/install.sh),
# as on charon: the binary in ~/.local/bin/claude, versions under
# ~/.local/share/claude. It updates itself in the background; --upgrade runs
# `claude update` now. Logging in, and the claude step's links into ~/.claude,
# wait until it has been run once.
install_claude() {
  if has claude; then
    ui_run "$1 (update)" claude update
  else
    ui_run "$1 (claude.ai)" _fetch_claude
  fi
}

_fetch_claude() (
  local tmp
  tmp=$(mktemp -d) || exit
  trap 'rm -rf "$tmp"' EXIT
  curl --proto '=https' --tlsv1.2 -fsSL https://claude.ai/install.sh -o "$tmp/claude-install.sh" || exit
  bash "$tmp/claude-install.sh"
)

# fn row: bats from bats-core's newest release (it has no assets: the tag's source and its
# install.sh; apt's is one or more releases behind), in ~/.local/opt/bats, linked into
# ~/.local/bin, before /usr/bin in PATH: apt's bats can stay.
install_bats() { ui_run "$1 (bats-core/bats-core)" _fetch_bats; }

_fetch_bats() (
  local tag tmp opt=$HOME/.local/opt/bats
  tag=$(curl --proto '=https' -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/bats-core/bats-core/releases/latest) || exit
  tag=${tag##*/}
  [[ $tag == v[0-9]* ]] || { printf 'no bats release found: %s\n' "$tag" >&2; exit 1; }
  tmp=$(mktemp -d) || exit
  trap 'rm -rf "$tmp"' EXIT
  curl --proto '=https' -fsSL "https://github.com/bats-core/bats-core/archive/refs/tags/$tag.tar.gz" -o "$tmp/bats.tar.gz" || exit
  mkdir -p "$tmp/src" "$HOME/.local/opt" "$HOME/.local/bin" &&
    tar -xzf "$tmp/bats.tar.gz" -C "$tmp/src" --strip-components=1 &&
    bash "$tmp/src/install.sh" "$tmp/bats" && [[ -x $tmp/bats/bin/bats ]] || exit 1
  rm -rf "$opt"
  mv "$tmp/bats" "$opt" && ln -sfn "$opt/bin/bats" "$HOME/.local/bin/bats"
)

# fn row: AWS CLI v2 from AWS's installer (apt has none on Ubuntu 24.04; PyPI's
# awscli is v1), per user: the install in ~/.local/aws-cli, aws and aws_completer
# linked into ~/.local/bin. --upgrade reinstalls the latest (--update).
install_awscli() {
  if has aws; then
    ui_run "$1 (update)" _fetch_awscli --update
  else
    ui_run "$1 (awscli.amazonaws.com)" _fetch_awscli
  fi
}

_fetch_awscli() (
  local arch tmp
  case $(uname -m) in
    x86_64) arch=x86_64 ;;
    aarch64 | arm64) arch=aarch64 ;;
    *) printf 'no AWS CLI download for %s\n' "$(uname -m)" >&2; exit 1 ;;
  esac
  tmp=$(mktemp -d) || exit
  trap 'rm -rf "$tmp"' EXIT
  curl --proto '=https' --tlsv1.2 -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-$arch.zip" \
    -o "$tmp/awscliv2.zip" || exit
  unzip -q "$tmp/awscliv2.zip" -d "$tmp" && [[ -x $tmp/aws/install ]] || exit 1
  mkdir -p "$HOME/.local/bin" || exit
  "$tmp/aws/install" -i "$HOME/.local/aws-cli" -b "$HOME/.local/bin" "$@"
)

# fn row. The scripts are generated by make, and zgiturl, which git-url needs on
# PATH, is in a submodule. cgiturl (C++, the other submodule) is optional.
install_git_url() {
  _build_git_url() {
    local root
    ghq get -u zdharma-continuum/git-url || return
    root="$(ghq root)/github.com/zdharma-continuum/git-url"
    git -C "$root" submodule update --init giturl || return
    GITURL_NO_CGITURL=1 make -C "$root" git-url git-guclone giturl/zgiturl || return
    mkdir -p "$HOME/.local/bin"
    ln -sfn "$root/git-url" "$HOME/.local/bin/git-url" &&
      ln -sfn "$root/git-guclone" "$HOME/.local/bin/git-guclone" &&
      ln -sfn "$root/giturl/zgiturl" "$HOME/.local/bin/zgiturl"
  }
  if ! has ghq; then
    ui_skipped "$1" "ghq not installed"
    return 0
  fi
  ui_run "$1 (ghq + make)" _build_git_url
}

# _install_url NAME URL: only a complete download replaces the program.
_install_url() {
  local dest=$HOME/.local/bin/$1 tmp
  mkdir -p "$HOME/.local/bin"
  tmp=$(mktemp "$dest.XXXXXX") || return
  if curl -fsSL "$2" -o "$tmp" && [[ -s $tmp ]] && chmod +x "$tmp" && mv -f "$tmp" "$dest"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# Small C helpers whose sources live in scripts/<name>/<name>.c, compiled into
# ~/.local/bin (build-essential comes from the minimal apt rows).
DEPLOY_C_TOOLS=(ftee bftee dircnt)

# build_c_tools: each tool in DEPLOY_C_TOOLS compiled into ~/.local/bin, unless the
# one installed is newer than its source (a pull that changed the .c rebuilds it).
build_c_tools() {
  local name bin src rc=0
  for name in "${DEPLOY_C_TOOLS[@]}"; do
    bin=$(command -v "$name" 2>/dev/null)
    src=$SHELL_ROOT/scripts/$name/$name.c
    if [[ -n $bin && ( ! -r $src || $bin -nt $src ) ]] && ((!UPGRADE)); then
      ui_present "$name" "$bin"
      continue
    fi
    ui_run "$name (cc scripts/$name/$name.c)" _build_c_tool "$name" || rc=1
  done
  return "$rc"
}

_build_c_tool() {
  local src="$SHELL_ROOT/scripts/$1/$1.c"
  [[ -r $src ]] || { printf 'missing source %s\n' "$src" >&2; return 1; }
  mkdir -p "$HOME/.local/bin"
  cc -O2 -o "$HOME/.local/bin/$1" "$src"
}

# node + npm are owned by pnpm (see env/paths.sh): `pnpm runtime set` links
# node into $PNPM_HOME/bin and npm is a pnpm global.
install_node() {
  local pnpm_home="$HOME/.local/share/pnpm"
  if ! has pnpm && ((!DRY_RUN)); then
    ui_skipped "node" "pnpm not installed"
    return 1
  fi
  _pnpm_node() {
    mkdir -p "$pnpm_home/bin"
    export PNPM_HOME="$pnpm_home"
    PATH="$PNPM_HOME/bin:$PNPM_HOME:$PATH"
    pnpm runtime set node "${DEPLOY_NODE_VERSION:-lts}" -g &&
      pnpm add -g npm &&
      node --version && npm --version
  }
  ui_run "node + npm (pnpm runtime ${DEPLOY_NODE_VERSION:-lts})" _pnpm_node
}

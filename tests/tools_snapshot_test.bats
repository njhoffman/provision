#!/usr/bin/env bats
# bin/tools-snapshot with stub cargo, go, uv and pnpm, and a manifest of its own.

load helpers

setup() {
  T=$BATS_TEST_TMPDIR
  SNAP="$PROVISION_ROOT/bin/tools-snapshot"
  mkdir -p "$T/bin" "$T/root/manifest" "$T/gopath/bin"
  printf 'covered\t\t\tfull\tcargo\tcovered\t\t-\nlazygit\t\t\tfull\tgo\tgithub.com/jesseduffield/lazygit\t-\nknownpkg\t\t\tfull\tpnpm\tknownpkg\t\t-\n' \
    >"$T/root/manifest/packages.tsv"
  cat >"$T/bin/cargo" <<'SH'
#!/bin/sh
cat <<EOF
alacritty v0.18.0 (/home/u/ghq/alacritty/alacritty):
    alacritty
covered v1.0.0:
    covered
du-dust v1.2.0:
    dust
gitty v0.1.0 (git+https://github.com/o/gitty?branch=main#abc):
    gitty
    gitty-helper
EOF
SH
  cat >"$T/bin/go" <<SH
#!/bin/sh
case "\$1" in
  env) echo '$T/gopath' ;;
  version) case "\$3" in
    */gdu) printf '%s\\n\\tpath\\tgithub.com/dundee/gdu/v5/cmd/gdu\\n' "\$3" ;;
    */lazygit) printf '%s\\n\\tpath\\tgithub.com/jesseduffield/lazygit\\n' "\$3" ;;
    */audit) printf '%s\\n\\tpath\\tgithub.com/njhoffman/audit/cmd/audit\\n' "\$3" ;;
  esac ;;
esac
SH
  cat >"$T/bin/uv" <<SH
#!/bin/sh
[ "\$1 \$2" = "tool dir" ] && { echo '$T/uvtools'; exit 0; }
printf 'beets v2 [with: pylast, flask]\n- beet\nblack v26\n- black\n'
[ -f '$T/uv-extra' ] && cat '$T/uv-extra'
exit 0
SH
  cat >"$T/bin/pnpm" <<'SH'
#!/bin/sh
echo '[{"dependencies":{"@scope/pk":{},"knownpkg":{},"zx":{},"pnpm":{}}}]'
SH
  for b in gdu lazygit audit; do printf '#!/bin/sh\n' >"$T/gopath/bin/$b"; done
  chmod +x "$T/bin"/* "$T/gopath/bin"/*
}

_snap() { PATH="$T/bin:/usr/bin:/bin" PROVISION_ROOT="$T/root" GOBIN='' "$SNAP" "$@"; }

@test "tools-snapshot: writes the four lists, without what deploy covers or the skip list names" {
  run _snap
  [ "$status" -eq 0 ]
  local d="$T/root/manifest/toolsets"
  [ "$(grep -v '^#' "$d/cargo.list")" = "$(printf 'du-dust\tdust\t-\ngitty\tgitty,gitty-helper\thttps://github.com/o/gitty')" ]
  [ "$(grep -v '^#' "$d/go.list")" = "$(printf 'gdu\tgithub.com/dundee/gdu/v5/cmd/gdu')" ]
  [ "$(grep -v '^#' "$d/uv.list")" = "$(printf 'beets\tpylast,flask\t-\nblack\t-\t-')" ]
  [ "$(grep -v '^#' "$d/pnpm.list")" = "$(printf '@scope/pk\nzx')" ]
  [[ "$output" == *"cargo.list: 2"* ]]
}

@test "tools-snapshot: --dry-run prints the lists and writes nothing; -o picks the directory" {
  run _snap --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"== go.list (1)"* ]]
  [ ! -e "$T/root/manifest/toolsets" ]
  run _snap -o "$T/out"
  [ -f "$T/out/pnpm.list" ]
}

@test "tools-snapshot: a crate or uv tool built from a local clone gets the clone's origin as its source" {
  # cargo: a path install whose clone has an ssh origin, and one with no remote.
  git init -q "$T/src/dog" && git -C "$T/src/dog" remote add origin git@github.com:ogham/dog.git
  git init -q "$T/src/lonely"
  cat >"$T/bin/cargo" <<SH
#!/bin/sh
cat <<EOF2
dog v0.2.0 ($T/src/dog):
    dog
lonely v0.1.0 ($T/src/lonely):
    lonely
EOF2
SH
  # uv: one tool from git, one from a local directory with an https origin.
  git init -q "$T/src/songs" && git -C "$T/src/songs" remote add origin https://github.com/o/songs.git
  mkdir -p "$T/uvtools/gitty" "$T/uvtools/songs"
  printf '[tool]\nrequirements = [{ name = "gitty", git = "https://github.com/o/gitty?rev=abc#def" }]\n' >"$T/uvtools/gitty/uv-receipt.toml"
  printf '[tool]\nrequirements = [{ name = "songs", directory = "%s" }]\n' "$T/src/songs" >"$T/uvtools/songs/uv-receipt.toml"
  printf 'gitty v1\n- gitty\nsongs v1\n- songs\n' >"$T/uv-extra"
  run _snap
  [ "$status" -eq 0 ]
  local d="$T/root/manifest/toolsets"
  [ "$(grep -v '^#' "$d/cargo.list")" = "$(printf 'dog\tdog\thttps://github.com/ogham/dog')" ]
  [[ "$output" == *"lonely was built from"*"no origin remote; left out"* ]]
  grep -qx "$(printf 'gitty\t-\thttps://github.com/o/gitty')" "$d/uv.list"
  grep -qx "$(printf 'songs\t-\thttps://github.com/o/songs')" "$d/uv.list"
}

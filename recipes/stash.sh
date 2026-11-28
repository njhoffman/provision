#!/usr/bin/env bash
# stash: Stash (stashapp/stash, a media organizer with a web UI) built from the
# newest commits on develop into ~/.local/bin/stash. Releases are months apart;
# develop carries the fixes in between. https://github.com/stashapp/stash/blob/develop/docs/DEVELOPMENT.md
#
# Update: `recipe install stash -f` (or the stash.update alias). It fetches, lists
# the commits since the installed build (the hash in `stash --version`), says how
# far behind that is and when the binary was last updated, and asks to continue
# (RECIPE_YES=1, set by `recipe install -y`, skips the question). Already at the
# ref: nothing is built. STASH_REF picks the ref (default develop; a tag such as
# v0.32.0, a branch or a commit). UPD_SRC overrides the clone (default the ghq
# tree, which ~/git/stash links to). See lib/git-update.sh.
#
# The checkout stays on its branch when that branch is the ref (fast-forwarded,
# so local commits stop it), else it is detached at the ref. A failed build puts
# the checkout back and leaves the binary alone. Changes to tracked files stop it
# before anything happens. The binary is replaced with install(1), which unlinks
# first, so a running stash keeps its old copy until restarted.
#
# Local patches: every stash.patches/*.patch (STASH_PATCHES overrides the
# directory), in name order, is applied with git apply after the checkout and
# reverted after the build, so the checkout stays clean. A patch the ref already
# contains is skipped with a note to delete it; one that does not apply stops
# before building, with the checkout put back. The patch set's sha256 is kept in
# ~/.local/state/stash/recipe-patches (STASH_PATCH_STAMP), so a binary already at
# the ref is rebuilt (after asking) when the patches changed since its build.
#
# Build: Go, pnpm (the UI, `pnpm install --frozen-lockfile` in ui/v2.5), make and
# a C compiler (sqlite). Stash needs ffmpeg and ffprobe at run time. The build
# runs under the Go toolchain go.mod names (stash_gotoolchain).

# shellcheck source=lib/git-update.sh
# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

STASH_BIN=${STASH_BIN:-$HOME/.local/bin/stash}
STASH_PATCHES=${STASH_PATCHES:-${BASH_SOURCE[0]%/*}/stash.patches}
STASH_PATCH_STAMP=${STASH_PATCH_STAMP:-${XDG_STATE_HOME:-$HOME/.local/state}/stash/recipe-patches}

stash_warn() { printf 'stash: %s\n' "$*" >&2; }

# stash_patch_files: the patches, in name order (none: nothing printed).
stash_patch_files() {
  local p
  for p in "$STASH_PATCHES"/*.patch; do
    [[ -f $p ]] && printf '%s\n' "$p"
  done
  return 0
}

# stash_patch_id: sha256 of the patch set (names and contents); "none" without patches.
stash_patch_id() {
  local files p
  mapfile -t files < <(stash_patch_files)
  ((${#files[@]})) || { echo none; return 0; }
  { for p in "${files[@]}"; do printf '%s\n' "${p##*/}"; cat "$p"; done; } | sha256sum | cut -d' ' -f1
}

# stash_patch_built: the patch set id the installed binary was built with ("none"
# when no stamp: built without patches).
stash_patch_built() {
  [[ -s $STASH_PATCH_STAMP ]] && head -n1 "$STASH_PATCH_STAMP" || echo none
}

# stash_apply_patches: apply each patch to the checkout; sets STASH_APPLIED (the
# ones applied, for stash_revert_patches). A patch already in the ref is skipped;
# one that does not apply reverts the others and returns 1.
stash_apply_patches() {
  local p name
  STASH_APPLIED=()
  while IFS= read -r p; do
    name=${p##*/}
    name=${name%.patch}
    if git apply --check "$p" 2>/dev/null; then
      git apply "$p"
      STASH_APPLIED+=("$p")
      printf 'patch %s: applied\n' "$name"
    elif git apply --check -R "$p" 2>/dev/null; then
      printf 'patch %s: already in this commit; delete %s\n' "$name" "$p"
    else
      stash_warn "patch $name does not apply to $(git log -1 --format=%h); update or delete $p"
      stash_revert_patches
      return 1
    fi
  done < <(stash_patch_files)
}

# stash_revert_patches: undo stash_apply_patches, newest first.
stash_revert_patches() {
  local i
  for ((i = ${#STASH_APPLIED[@]} - 1; i >= 0; i--)); do
    git apply -R "${STASH_APPLIED[i]}" || stash_warn "could not revert ${STASH_APPLIED[i]}; check git status in $PWD"
  done
  STASH_APPLIED=()
}

# stash_installed: the installed build's commit (`v0.32.0-8-gaefc9373 - ...`) or tag
# (a release: `v0.32.0 - ...`); "none" when there is no binary, empty when its
# version says neither.
stash_installed() {
  local line
  [[ -x $STASH_BIN ]] || { echo none; return 0; }
  line=$("$STASH_BIN" --version 2>/dev/null | head -n1) || return 0
  line=${line%% *}
  if [[ $line =~ -g([0-9a-f]{7,})$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  elif [[ $line == v[0-9]* ]]; then
    printf '%s\n' "$line"
  fi
}

# stash_clean: stop on a merge or rebase in progress, or changed tracked files
# (generated files are ignored by the repo, so a build leaves it clean).
stash_clean() {
  if [[ -e $(git rev-parse --git-path rebase-merge) || -e $(git rev-parse --git-path rebase-apply) ||
    -e $(git rev-parse --git-path MERGE_HEAD) ]]; then
    stash_warn "a merge or rebase is in progress in $PWD; finish or abort it first"
    return 1
  fi
  if [[ -n $(git status --porcelain --untracked-files=no) ]]; then
    stash_warn "$PWD has uncommitted changes; commit or discard them first:"
    git status --short --untracked-files=no >&2
    return 1
  fi
}

# stash_checkout REF: move the checkout to UPD_NEW: fast-forward when HEAD is the
# branch REF, else detach.
stash_checkout() {
  local ref=$1
  if [[ $(git symbolic-ref -q --short HEAD) == "$ref" ]]; then
    git merge --ff-only --quiet "$UPD_NEW" || {
      stash_warn "$ref has commits that are not on origin/$ref; rebase or reset them first"
      return 1
    }
  else
    git checkout --quiet --detach "$UPD_NEW"
  fi
}

# stash_restore COMMIT BRANCH: back to where the checkout was before the build
# (BRANCH empty: it was detached at COMMIT).
stash_restore() {
  local commit=$1 branch=$2
  if [[ -z $branch ]]; then
    git checkout --quiet --detach "$commit"
  elif [[ $(git symbolic-ref -q --short HEAD) == "$branch" ]]; then
    git reset --hard --quiet "$commit"
  else
    git checkout --quiet "$branch"
  fi
}

# stash_gotoolchain: the GOTOOLCHAIN to build with, from the checkout's go.mod:
# its toolchain line, else its go line (1.25 or 1.25.0 -> go1.25.0); nothing
# without a go.mod. STASH_GOTOOLCHAIN overrides it ("local": the installed Go).
# Upstream's code generation (gqlgen and golang.org/x/tools) breaks on Go
# releases newer than the one it names: go generate failed on Go 1.27.4 and
# passes on go1.25.0, which go downloads on its own.
stash_gotoolchain() {
  local v
  if [[ -n ${STASH_GOTOOLCHAIN:-} ]]; then
    printf '%s\n' "$STASH_GOTOOLCHAIN"
    return 0
  fi
  [[ -f go.mod ]] || return 0
  v=$(awk '$1 == "toolchain" { print $2; exit }' go.mod)
  if [[ -n $v ]]; then
    printf '%s\n' "$v"
    return 0
  fi
  v=$(awk '$1 == "go" { print $2; exit }' go.mod)
  [[ -n $v ]] || return 0
  [[ $v =~ ^[0-9]+\.[0-9]+$ ]] && v=$v.0
  printf 'go%s\n' "$v"
}

install() {
  local ref=${STASH_REF:-develop} before old_commit old_branch
  before=$("$STASH_BIN" --version 2>/dev/null | head -n1) || before=none
  local patch_id
  upd_prepare stash stashapp/stash "$ref" "$(stash_installed)"
  patch_id=$(stash_patch_id)
  if ((UPD_SKIP)); then
    # Declined, or already at the ref with the patches it was built with.
    [[ -n $UPD_OLD && $UPD_OLD == "$UPD_NEW" && $patch_id != "$(stash_patch_built)" ]] || return 0
    printf 'the local patches (%s) changed since this build\n' "$STASH_PATCHES"
    upd_ask "Rebuild stash $ref with them?" || { echo "stash: update cancelled"; return 0; }
  fi
  if ((!UPD_FIRST)); then
    printf 'last updated %s ago\n' "$(upd_span $(($(date +%s) - $(stat -L -c %Y "$STASH_BIN"))))"
  fi
  command -v go >/dev/null || { stash_warn "go not found; deploy installs Go"; return 1; }
  command -v pnpm >/dev/null || { stash_warn "pnpm not found; deploy installs pnpm"; return 1; }
  stash_clean
  old_commit=$(git rev-parse HEAD)
  old_branch=$(git symbolic-ref -q --short HEAD) || old_branch=''
  stash_checkout "$ref"
  if ! stash_apply_patches; then
    stash_restore "$old_commit" "$old_branch"
    stash_warn "nothing built; checkout and binary left as they were"
    return 1
  fi
  local toolchain
  toolchain=$(stash_gotoolchain)
  [[ -n $toolchain ]] && printf 'stash: building with GOTOOLCHAIN=%s\n' "$toolchain"
  if ! (if [[ -n $toolchain ]]; then export GOTOOLCHAIN=$toolchain; fi; make pre-ui generate ui build-release) ||
    [[ ! -x stash ]]; then
    stash_revert_patches
    stash_restore "$old_commit" "$old_branch"
    stash_warn "the build failed on $ref $(git log -1 --format=%h "$UPD_NEW"); checkout and binary left as they were"
    return 1
  fi
  stash_revert_patches
  mkdir -p "${STASH_BIN%/*}" "${STASH_PATCH_STAMP%/*}"
  command install -m 755 stash "$STASH_BIN"
  printf '%s\n' "$patch_id" >"$STASH_PATCH_STAMP"
  printf 'stash: %s -> %s\n' "$before" "$("$STASH_BIN" --version 2>/dev/null | head -n1)"
}

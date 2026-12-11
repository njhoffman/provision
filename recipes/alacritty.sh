#!/usr/bin/env bash
# alacritty: built from the njhoffman/alacritty fork, which is upstream plus a
# few commits on one branch (font.size_step, the font size notification), kept
# current by rebasing. https://github.com/alacritty/alacritty/blob/master/INSTALL.md
# `deploy --with recipes` runs it on graphical hosts (post/recipes.list).
#
# Update: `recipe install alacritty -f` (or the alacritty.update alias). It
# fetches upstream, lists the commits since the installed build, says how far
# behind that is and when the binary was last updated, and asks to continue
# (RECIPE_YES=1, set by `recipe install -y`, skips the question). Then it rebases
# the branch onto upstream, builds and installs into ~/.cargo/bin, and asks
# whether to force-push the rebased branch to the fork (-y never pushes, it only
# prints the command). Nothing new upstream and no new commits: nothing is built.
#
# A conflict or a failed build puts the branch back and leaves the binary alone.
# For a conflict: `git rebase upstream/master` in the checkout, resolve, then run
# the recipe again. Changes to tracked files stop it before anything happens.
#
# The rebased commit in `alacritty --version` is not comparable with upstream, so
# each build records its upstream base and branch tip in
# ~/.local/share/alacritty/build-base. Without a record the base is worked out
# from the commit in --version.
#
# ALACRITTY_REF: upstream branch (default master). ALACRITTY_BRANCH: the fork's
# branch. ALACRITTY_SRC: the checkout (default the ghq tree).
# `recipe install alacritty --variant apt` is the distro's stock package.

# shellcheck source=lib/git-update.sh
# shellcheck source=lib/git-update.sh
. "${BASH_SOURCE[0]%/*}/lib/git-update.sh"

ALA_BRANCH=${ALACRITTY_BRANCH:-font_step_size}
ALA_REF=${ALACRITTY_REF:-master}
ALA_FORK=${ALACRITTY_FORK:-git@github.com:njhoffman/alacritty}
ALA_UPSTREAM=${ALACRITTY_UPSTREAM:-https://github.com/alacritty/alacritty}
ALA_ROOT=${ALACRITTY_ROOT:-$HOME/.cargo}
ALA_STAMP=${ALACRITTY_STAMP:-$HOME/.local/share/alacritty/build-base}

ala_warn() { printf 'alacritty: %s\n' "$*" >&2; }

# ala_checkout: cd to the fork's checkout, cloned when missing, with its upstream
# remote. Stops on changes to tracked files or a rebase in progress.
ala_checkout() {
  local src=${ALACRITTY_SRC:-} root
  if [[ -z $src ]]; then
    root=$(git config --global ghq.root 2>/dev/null || echo "$HOME/ghq")
    src=$root/github.com/njhoffman/alacritty
  fi
  [[ -d $src/.git ]] || git clone --branch "$ALA_BRANCH" "$ALA_FORK" "$src"
  cd "$src" || return
  git remote get-url upstream >/dev/null 2>&1 || git remote add upstream "$ALA_UPSTREAM"
  if [[ -e $(git rev-parse --git-path rebase-merge) || -e $(git rev-parse --git-path rebase-apply) ]]; then
    ala_warn "a rebase is in progress in $src; finish or abort it first"
    return 1
  fi
  if [[ -n $(git status --porcelain --untracked-files=no) ]]; then
    ala_warn "$src has uncommitted changes; commit or discard them first:"
    git status --short --untracked-files=no >&2
    return 1
  fi
  git checkout -q "$ALA_BRANCH"
}

# ala_installed_base: the upstream commit the installed binary was built on: the
# record when its commit is known here, else from the hash in --version.
ala_installed_base() {
  local base hash
  if [[ -s $ALA_STAMP ]]; then
    read -r base _ <"$ALA_STAMP"
    if git rev-parse -q --verify "$base^{commit}" >/dev/null; then
      printf '%s\n' "$base"
      return 0
    fi
  fi
  hash=$(command alacritty --version 2>/dev/null | sed -nE 's/.*\(([0-9a-f]+)\).*/\1/p') || return 0
  [[ -n $hash ]] || return 0
  git merge-base "$hash" "$UPD_NEW" 2>/dev/null || true
}

# ala_prepare: fetch, report and decide. Sets UPD_NEW (upstream's commit), UPD_OLD
# (the installed base, when known), ALA_FIRST (no alacritty yet), ALA_SKIP
# (nothing to do, or declined).
ala_prepare() {
  local -
  set +x # the comparison reads better without the trace
  local tip recorded='' extra binary
  ALA_FIRST=0 ALA_SKIP=0 UPD_OLD='' UPD_NEW=''
  ala_checkout
  git fetch --quiet upstream "+refs/heads/$ALA_REF:refs/remotes/upstream/$ALA_REF"
  git fetch --quiet origin "+refs/heads/$ALA_BRANCH:refs/remotes/origin/$ALA_BRANCH"
  UPD_NEW=$(git rev-parse "refs/remotes/upstream/$ALA_REF")
  tip=$(git rev-parse HEAD)

  # Commits on the fork this branch lacks, say pushed from another host: a push
  # from here would replace them.
  extra=$(git log --cherry-pick --right-only --no-merges --format='  %h %s' \
    "HEAD...refs/remotes/origin/$ALA_BRANCH" "^$UPD_NEW")
  if [[ -n $extra ]]; then
    printf '\norigin/%s has commits this branch lacks (a push from here would replace them):\n%s\n' "$ALA_BRANCH" "$extra"
  fi

  if ! binary=$(command -v alacritty); then
    ALA_FIRST=1
    return 0
  fi
  [[ -s $ALA_STAMP ]] && read -r _ recorded <"$ALA_STAMP"
  UPD_OLD=$(ala_installed_base)
  if ! "$binary" --version >/dev/null 2>&1; then
    ala_warn "the installed $binary does not run; rebuilding"
    UPD_OLD='' recorded=''
  fi

  if [[ $UPD_OLD == "$UPD_NEW" && $recorded == "$tip" ]]; then
    printf 'alacritty is already on %s (%s) with %s; nothing to build\n' \
      "$ALA_REF" "$(git log -1 --format='%h %cs' "$UPD_NEW")" "$ALA_BRANCH"
    ALA_SKIP=1
    return 0
  fi
  if [[ $UPD_OLD == "$UPD_NEW" ]]; then
    printf '\nalacritty is on %s, but %s has changed since the build\n' "$ALA_REF" "$ALA_BRANCH"
  elif [[ -n $UPD_OLD ]]; then
    upd_compare alacritty "$UPD_OLD" "$UPD_NEW" "$ALA_REF" || true
  else
    printf 'the installed alacritty commit is unknown or not in the clone, so no comparison\n'
  fi
  printf 'last updated %s ago\n' "$(upd_span $(($(date +%s) - $(stat -L -c %Y "$binary"))))"
  printf '\nYour commits on %s:\n' "$ALA_BRANCH"
  git --no-pager log --no-decorate --format='  %h %s' "$(git merge-base HEAD "$UPD_NEW")..HEAD"
  upd_ask "Rebase onto $ALA_REF, build and install alacritty?" || {
    echo "alacritty: update cancelled"
    ALA_SKIP=1
  }
}

# ala_build_deps: asks for sudo only when a package is missing.
ala_build_deps() {
  local p missing=()
  for p in cmake g++ pkg-config libfreetype-dev libfontconfig1-dev libxcb-xfixes0-dev libxkbcommon-dev python3; do
    # one line per architecture: a multiarch package (amd64 and i386) prints two
    dpkg-query -W -f='${db:Status-Status}\n' "$p" 2>/dev/null | grep -qx installed || missing+=("$p")
  done
  ((${#missing[@]} == 0)) || sudo apt-get install -y "${missing[@]}"
}

install() {
  local before old_tip
  ALA_BUILT=0
  before=$(command alacritty --version 2>/dev/null) || before=none
  ala_prepare
  ((!ALA_SKIP)) || return 0
  command -v cargo >/dev/null || { ala_warn "cargo not found; deploy installs Rust"; return 1; }
  ala_build_deps
  old_tip=$(git rev-parse HEAD)
  if ! git rebase "$UPD_NEW"; then
    ala_warn "your commits conflict with upstream:"
    git diff --name-only --diff-filter=U >&2
    git rebase --abort 2>/dev/null || true
    ala_warn "nothing changed; run \`git rebase upstream/$ALA_REF\` in $PWD, resolve, then run this again"
    return 1
  fi
  if ! cargo install --locked --force --path alacritty --root "$ALA_ROOT"; then
    git reset --hard --quiet "$old_tip"
    ala_warn "the build failed on $ALA_REF $(git log -1 --format=%h "$UPD_NEW"); branch and binary left as they were"
    return 1
  fi
  mkdir -p "${ALA_STAMP%/*}"
  printf '%s %s\n' "$UPD_NEW" "$(git rev-parse HEAD)" >"$ALA_STAMP"
  ALA_BUILT=1
  printf 'alacritty: %s -> %s\n' "$before" "$(command alacritty --version 2>/dev/null || echo unknown)"
}

# ala_extras: run from the checkout. Terminfo (so TERM=alacritty works over ssh
# too) and man pages follow each build; the icon and desktop entry need sudo, so
# they come only with a first install.
ala_extras() {
  local page name
  tic -xe alacritty,alacritty-direct extra/alacritty.info
  if command -v scdoc >/dev/null; then
    for page in extra/man/*.scd; do
      [[ -f $page ]] || continue
      name=${page##*/}
      name=${name%.scd}
      mkdir -p "$HOME/.local/share/man/man${name##*.}"
      scdoc <"$page" | gzip -c >"$HOME/.local/share/man/man${name##*.}/$name.gz"
    done
  else
    ala_warn "scdoc not found; man pages not installed"
  fi
  if ((ALA_FIRST)); then
    sudo cp extra/logo/alacritty-term.svg /usr/share/pixmaps/Alacritty.svg
    sudo desktop-file-install extra/linux/Alacritty.desktop
    sudo update-desktop-database
  fi
}

# ala_push: the rebased branch to the fork, leased on what was just fetched. Only
# on an explicit yes: -y prints the command instead, and a failed push is reported
# without failing the install.
ala_push() {
  local origin tip cmd
  origin=$(git rev-parse "refs/remotes/origin/$ALA_BRANCH")
  tip=$(git rev-parse HEAD)
  [[ $origin != "$tip" ]] || return 0
  cmd="git push --force-with-lease=$ALA_BRANCH:$origin origin $ALA_BRANCH"
  if ((${RECIPE_YES:-0})); then
    printf 'not pushing under -y; to update the fork, in %s:\n  %s\n' "$PWD" "$cmd"
    return 0
  fi
  if upd_ask "Force-push $ALA_BRANCH to the fork?"; then
    $cmd || ala_warn "push failed; to retry, in $PWD: $cmd"
  else
    printf 'not pushed; to update the fork, in %s:\n  %s\n' "$PWD" "$cmd"
  fi
}

configure() {
  ((${ALA_BUILT:-0})) || return 0
  ala_extras
  ala_push
}

install_apt() {
  sudo apt-get install -y alacritty
}

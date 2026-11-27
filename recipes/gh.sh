#!/usr/bin/env bash
# gh: GitHub CLI from the official apt repo, plus the extensions used before.
# https://github.com/cli/cli/blob/trunk/docs/install_linux.md

install() {
  apt_repo github-cli https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    "deb [arch=$(dpkg --print-architecture) signed-by={keyring}] https://cli.github.com/packages stable main"
  sudo apt-get install -y gh
}

configure() {
  gh auth status >/dev/null 2>&1 || gh auth login
  local ext
  # gh-dash: PR/issue dashboard (~/.config/gh-dash/config.yml sections: my PRs,
  # needs my review, subscribed); gh-f / gh-s: fzf over repos; gh-cp: copy a
  # file from a repo; gh-graph: contribution graph; gh-userfetch: neofetch for users.
  for ext in dlvhdr/gh-dash mislav/gh-branch davidraviv/gh-clean-branches yusukebe/gh-markdown-preview \
    mislav/gh-cp kawarimidoll/gh-graph gennaro-tedesco/gh-f gennaro-tedesco/gh-s \
    korosuke613/gh-user-stars sheepla/gh-userfetch k1LoW/gh-grep; do
    gh extension install "$ext" || true
  done
}

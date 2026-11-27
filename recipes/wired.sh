#!/usr/bin/env bash
# wired: notification daemon with configurable layout blocks, newest release
# binary into ~/.local/bin, plus a systemd user unit and the default
# ~/.config/wired/wired.ron. Select it with `notify-daemon use wired`.
# https://github.com/Toqozz/wired-notify

install() {
  local tag
  tag=$(curl -fsSL https://api.github.com/repos/Toqozz/wired-notify/releases/latest | jq -r .tag_name)
  fetch "https://github.com/Toqozz/wired-notify/releases/download/$tag/wired_${tag}_x86_64.tar.gz" >/dev/null
  tar -xzf "wired_${tag}_x86_64.tar.gz"
  command install -Dm755 bin/wired ~/.local/bin/wired
}

configure() {
  mkdir -p ~/.config/wired ~/.config/systemd/user
  [[ -e ~/.config/wired/wired.ron ]] ||
    curl -fsSL -o ~/.config/wired/wired.ron https://raw.githubusercontent.com/Toqozz/wired-notify/master/wired.ron
  curl -fsSL https://raw.githubusercontent.com/Toqozz/wired-notify/master/wired.service |
    sed 's|^ExecStart=.*|ExecStart=%h/.local/bin/wired|' >~/.config/systemd/user/wired.service
  systemctl --user daemon-reload
}

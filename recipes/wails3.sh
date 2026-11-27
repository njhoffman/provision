#!/usr/bin/env bash
# wails3: the Wails v3 CLI (desktop apps with Go and a web frontend).
# https://v3.wails.io/getting-started/installation/
#
# Since v3.0.0 the Linux build is GTK4 + WebKitGTK 6.0 (cgo), so the dev
# packages must be there before `go install`; without libwebkitgtk-6.0-dev it
# fails with "Package webkitgtk-6.0 was not found" (the v3 alphas used
# webkit2gtk-4.1). v3 needs a newer Go than Ubuntu ships: the go command
# fetches it (Ubuntu's /usr/lib/go/go.env sets GOTOOLCHAIN=auto).

install() {
  sudo apt-get install -y build-essential pkg-config libgtk-4-dev libwebkitgtk-6.0-dev
  go install github.com/wailsapp/wails/v3/cmd/wails3@latest
}

configure() {
  wails3 doctor
}

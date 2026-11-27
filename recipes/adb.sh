#!/usr/bin/env bash
# adb: Android platform tools (latest from Google rather than the distro).
# Usage notes (pairing, file transfer, TV screensaver settings) are in
# ~/.shell/notes/android.md.
# https://developer.android.com/tools/releases/platform-tools

install() {
  local f
  f=$(fetch https://dl.google.com/android/repository/platform-tools-latest-linux.zip)
  unzip -o "$f"
  # shellcheck disable=SC2033 # /usr/bin/install, not the recipe function
  sudo install platform-tools/adb platform-tools/fastboot /usr/local/bin
}

install_apt() {
  sudo apt-get install -y adb fastboot
}

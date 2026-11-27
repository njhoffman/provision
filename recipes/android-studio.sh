#!/usr/bin/env bash
# android-studio: Android Studio (snap), or just the SDK command-line tools.
# Env vars, plugins and SDK layout notes: ~/.shell/notes/android.md.
# https://developer.android.com/studio

install() {
  sudo snap install android-studio --classic
}

# SDK without the IDE: cmdline-tools into ~/.local/lib/android_sdk. Needs java
# (recipe install java) and ANDROID_HOME=~/.local/lib/android_sdk.
install_sdk() {
  local sdk="$HOME/.local/lib/android_sdk" f
  local zip
  zip=$(curl -fsSL https://developer.android.com/studio | grep -oE 'commandlinetools-linux-[0-9]+_latest\.zip' | head -n 1)
  [[ -n $zip ]] || { echo "could not find the cmdline-tools zip name on developer.android.com/studio"; return 1; }
  f=$(fetch "https://dl.google.com/android/repository/$zip")
  unzip -o -q "$f"
  mkdir -p "$sdk/cmdline-tools"
  rm -rf "$sdk/cmdline-tools/latest"
  mv cmdline-tools "$sdk/cmdline-tools/latest"
  yes | "$sdk/cmdline-tools/latest/bin/sdkmanager" --sdk_root="$sdk" --licenses >/dev/null
  "$sdk/cmdline-tools/latest/bin/sdkmanager" --sdk_root="$sdk" --install "platform-tools" "build-tools;34.0.0" "emulator"
}

# 32-bit libraries the emulator and older build tools load.
install_i386_libs() {
  sudo dpkg --add-architecture i386
  sudo apt-get update
  sudo apt-get install -y libc6:i386 libncurses6:i386 libstdc++6:i386 lib32z1 libbz2-1.0:i386
}

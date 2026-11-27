#!/usr/bin/env bash
# sdk: SDKMAN for JVM tools (kotlin, gradle), without editing rc files; the
# init line belongs in env/ if SDKMAN becomes permanent.
# https://sdkman.io/install

install() {
  curl -s "https://get.sdkman.io?rcupdate=false" | bash
}

configure() {
  set +u
  # shellcheck disable=SC1091
  source "$HOME/.sdkman/bin/sdkman-init.sh"
  sdk install kotlin
  sdk install gradle
  set -u
}

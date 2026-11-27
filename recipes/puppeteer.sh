#!/usr/bin/env bash
# puppeteer: system libraries the bundled Chrome needs, and the sandbox fix.
# https://pptr.dev/troubleshooting
#
# "No usable sandbox!": either enable user namespace cloning
#   sudo sysctl -w kernel.unprivileged_userns_clone=1
# or install the setuid sandbox (configure below) and export
#   CHROME_DEVEL_SANDBOX=/usr/local/sbin/chrome-devel-sandbox
# Headless GPU: puppeteer.launch({ headless: 'shell', args: ['--enable-gpu'] })
# Docker images (node:slim + google-chrome-stable, or alpine + chromium with
# PUPPETEER_EXECUTABLE_PATH=/usr/bin/chromium-browser) run as a non-root
# pptruser so --no-sandbox is not needed: https://github.com/ebidel/try-puppeteer

install() {
  # Ubuntu 24.04+ renamed libasound2 for the 64-bit time_t transition.
  local asound=libasound2
  apt-cache show libasound2t64 >/dev/null 2>&1 && asound=libasound2t64
  sudo apt-get install -y ca-certificates fonts-liberation "$asound" libatk-bridge2.0-0 libatk1.0-0 \
    libc6 libcairo2 libcups2 libdbus-1-3 libexpat1 libfontconfig1 libgbm1 libgcc-s1 libglib2.0-0 \
    libgtk-3-0 libnspr4 libnss3 libpango-1.0-0 libpangocairo-1.0-0 libstdc++6 libx11-6 libx11-xcb1 \
    libxcb1 libxcomposite1 libxcursor1 libxdamage1 libxext6 libxfixes3 libxi6 libxrandr2 libxrender1 \
    libxss1 libxtst6 lsb-release wget xdg-utils
}

configure() {
  local sandbox
  sandbox=$(find ~/.cache/puppeteer/chrome -name chrome_sandbox 2>/dev/null | sort | tail -n 1)
  [[ -n $sandbox ]] || { echo "run puppeteer once so it downloads chrome, then rerun"; return 0; }
  # shellcheck disable=SC2033 # /usr/bin/install, not the recipe function
  sudo install -o root -g root -m 4755 "$sandbox" /usr/local/sbin/chrome-devel-sandbox
  echo "export CHROME_DEVEL_SANDBOX=/usr/local/sbin/chrome-devel-sandbox"
}

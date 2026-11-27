#!/usr/bin/env bash
# hurl: run and test HTTP requests defined in plain text.
# https://hurl.dev  (examples: https://hurl.dev/docs/samples.html)
#
#   hurl basic.hurl            run
#   hurl --test basic.hurl     assert (HTTP 200, [Asserts], [Captures])
# Tutorial server: docker run --rm -d -p 3000:3000 ghcr.io/jcamiel/hurl-express-tutorial:latest

install() {
  local ver
  ver=$(curl -fsSL https://api.github.com/repos/Orange-OpenSource/hurl/releases/latest | grep -oP '"tag_name": *"\K[^"]+')
  local f
  f=$(fetch "https://github.com/Orange-OpenSource/hurl/releases/download/$ver/hurl_${ver}_amd64.deb")
  sudo apt-get install -y "./$f"
}

install_cargo() {
  sudo apt-get install -y libxml2-dev libcurl4-openssl-dev pkg-config
  cargo install --locked hurl
}

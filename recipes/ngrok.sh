#!/usr/bin/env bash
# ngrok: expose local ports through a public tunnel.
# https://ngrok.com/download

install() {
  curl -fsSL https://ngrok-agent.s3.amazonaws.com/ngrok.asc | sudo tee /etc/apt/trusted.gpg.d/ngrok.asc >/dev/null
  echo "deb https://ngrok-agent.s3.amazonaws.com buster main" | sudo tee /etc/apt/sources.list.d/ngrok.list
  sudo apt-get update
  sudo apt-get install -y ngrok
}

configure() {
  echo "then: ngrok config add-authtoken <token>"
}

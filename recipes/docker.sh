#!/usr/bin/env bash
# docker: Docker CE from the official apt repo (Ubuntu; use linux/debian on Debian).
# https://docs.docker.com/engine/install/ubuntu/

install() {
  sudo apt-get remove -y docker.io docker-doc docker-compose podman-docker containerd runc 2>/dev/null || true
  . /etc/os-release
  apt_repo docker "https://download.docker.com/linux/$ID/gpg" \
    "deb [arch=$(dpkg --print-architecture) signed-by={keyring}] https://download.docker.com/linux/$ID $VERSION_CODENAME stable"
  sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
}

configure() {
  sudo usermod -aG docker "$USER"
  echo "log out and back in for the docker group; then: docker run hello-world"
}

install_script() {
  curl -fsSL https://get.docker.com | sudo sh
}

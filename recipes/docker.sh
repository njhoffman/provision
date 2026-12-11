#!/usr/bin/env bash
# docker: Ubuntu's own Docker packages, which keep their updates over a release upgrade
# (Docker's repo is per release, so an upgrade turns it off). Replaces Docker CE when it
# is installed; images, containers and volumes (/var/lib/docker) stay.

DOCKER_PKGS=(docker.io docker-buildx docker-compose-v2)
DOCKER_CE_PKGS=(docker-ce docker-ce-cli docker-ce-rootless-extras docker-buildx-plugin
  docker-compose-plugin docker-scan-plugin containerd.io)

install() {
  local -a ce=()
  mapfile -t ce < <(dpkg-query -W -f='${db:Status-Abbrev}${Package}\n' "${DOCKER_CE_PKGS[@]}" 2>/dev/null |
    sed -n 's/^ii *//p')
  sudo apt-get update || true # another source may fail; the download below is what counts
  # Downloaded before the old one goes. ubuntu-fan (recommended): overlay networking, not wanted.
  sudo apt-get install -y --download-only "${DOCKER_PKGS[@]}" ubuntu-fan- "${ce[@]/%/-}" || return 1
  if ((${#ce[@]})); then
    # Purged before the install: Docker CE's purge would disable the new docker.service.
    sudo apt-get purge -y "${ce[@]}" || return 1
  fi
  sudo apt-get install -y "${DOCKER_PKGS[@]}" ubuntu-fan- || return 1
  sudo rm -f /etc/apt/sources.list.d/docker.{list,list.save,list.disabled,sources}
  sudo systemctl enable --now docker.service
}

configure() {
  sudo usermod -aG docker "$USER"
  echo "log out and back in for the docker group (if it is new); then: docker run hello-world"
}

install_script() {
  curl -fsSL https://get.docker.com | sudo sh
}

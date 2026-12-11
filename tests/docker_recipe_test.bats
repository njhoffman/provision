#!/usr/bin/env bats
# recipes/docker.sh: Ubuntu's packages in place of Docker CE (apt stubbed).

load helpers

# _install INSTALLED...: run install with those packages present; "sudo ..." lines
_install() {
  run bash -c '
    installed=" $1 "; fail=$2
    sudo() { echo "sudo $*"; [[ -z $fail || "$*" != *"$fail"* ]]; }
    dpkg-query() {
      local p
      for p in "${@:3}"; do [[ $installed == *" $p "* ]] && echo "ii $p"; done
      echo "rc docker-scan-plugin"
      return 1
    }
    . "$0/recipes/docker.sh"; install' "$PROVISION_ROOT" "$1" "${2:-}"
}

@test "docker: Docker CE is downloaded-over, purged, then replaced, in that order" {
  _install "docker-ce docker-ce-cli containerd.io"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "sudo apt-get update" ]
  [ "${lines[1]}" = "sudo apt-get install -y --download-only docker.io docker-buildx docker-compose-v2 ubuntu-fan- docker-ce- docker-ce-cli- containerd.io-" ]
  [ "${lines[2]}" = "sudo apt-get purge -y docker-ce docker-ce-cli containerd.io" ]
  [ "${lines[3]}" = "sudo apt-get install -y docker.io docker-buildx docker-compose-v2 ubuntu-fan-" ]
  [[ "${lines[4]}" == "sudo rm -f /etc/apt/sources.list.d/docker.list "* ]]
  [ "${lines[5]}" = "sudo systemctl enable --now docker.service" ]
}

@test "docker: without Docker CE nothing is purged" {
  _install ""
  [ "$status" -eq 0 ]
  [[ "$output" != *purge* ]]
  [ "${lines[1]}" = "sudo apt-get install -y --download-only docker.io docker-buildx docker-compose-v2 ubuntu-fan-" ]
}

@test "docker: a failed download leaves Docker CE alone" {
  _install "docker-ce" --download-only
  [ "$status" -ne 0 ]
  [[ "$output" != *purge* ]]
}

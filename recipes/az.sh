#!/usr/bin/env bash
# az: Azure CLI from Microsoft's apt repo.
# https://learn.microsoft.com/cli/azure/install-azure-cli-linux
#
# Docker alternative: docker run -it -v ~/.ssh:/root/.ssh mcr.microsoft.com/azure-cli
# Azure VPN (IKEv2) needs: strongswan strongswan-pki libstrongswan-extra-plugins network-manager-strongswan

install() {
  sudo apt-get install -y ca-certificates curl apt-transport-https lsb-release gnupg
  apt_repo azure-cli https://packages.microsoft.com/keys/microsoft.asc \
    "deb [arch=$(dpkg --print-architecture) signed-by={keyring}] https://packages.microsoft.com/repos/azure-cli/ $(lsb_release -cs) main"
  sudo apt-get install -y azure-cli
}

configure() {
  az login
}

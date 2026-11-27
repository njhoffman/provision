#!/usr/bin/env bash
# metasploit: framework via Rapid7's omnibus installer.
# https://docs.metasploit.com/docs/using-metasploit/getting-started/nightly-installers.html
#
# Practice target: metasploitable3 (Vagrant)
#   mkdir metasploitable3 && cd metasploitable3
#   curl -O https://raw.githubusercontent.com/rapid7/metasploitable3/master/Vagrantfile && vagrant up

install() {
  cd "$(mktemp -d)" || return 1
  curl -fsSL https://raw.githubusercontent.com/rapid7/metasploit-omnibus/master/config/templates/metasploit-framework-wrappers/msfupdate.erb >msfinstall
  chmod 755 msfinstall
  ./msfinstall
}

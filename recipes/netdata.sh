#!/usr/bin/env bash
# netdata: real-time system metrics (CPU, disk I/O per device and process,
# network, systemd units), a web dashboard at http://localhost:19999.
# https://learn.netdata.cloud/docs/netdata-agent/installation/linux
#
# Ubuntu's apt has no netdata package, so this runs Netdata's kickstart
# script: native packages from Netdata's own apt repository where it has a
# build for this release, else its static build in /opt/netdata. Stable
# channel, anonymous telemetry off, no prompts; kickstart enables its own
# automatic updates. It does not claim the agent to Netdata Cloud.
#
# The dashboard listens on every interface by default; configure binds it to
# localhost, unless netdata.conf already sets `bind to`. Reach it from another
# machine with `ssh -L 19999:localhost:19999 HOST`.

install() {
  local f
  f=$(fetch https://get.netdata.cloud/kickstart.sh)
  sh "$f" --stable-channel --disable-telemetry --non-interactive
}

configure() {
  # A static build lives in /opt/netdata and puts nothing on PATH; link its
  # launcher, so `recipe list` sees it installed.
  if [[ -x /opt/netdata/bin/netdata ]] && ! command -v netdata >/dev/null; then
    sudo ln -s /opt/netdata/bin/netdata /usr/local/bin/netdata
  fi
  local conf=${NETDATA_CONF:-/etc/netdata/netdata.conf}
  [[ -z ${NETDATA_CONF:-} && ! -d /etc/netdata && -d /opt/netdata/etc/netdata ]] &&
    conf=/opt/netdata/etc/netdata/netdata.conf
  if sudo grep -qsE '^[[:space:]]*bind to[[:space:]]*=' "$conf"; then
    return 0
  fi
  printf '\n[web]\n  bind to = localhost\n' | sudo tee -a "$conf" >/dev/null
  sudo systemctl restart netdata
}

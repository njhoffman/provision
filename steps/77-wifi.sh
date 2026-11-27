#!/usr/bin/env bash
# Wi-Fi on Realtek rtw88 USB adapters (the kernel's rtw88_8822bu, rtw88_8821cu,
# ... on 7.0; rtw_8822bu and so on on 6.8): their firmware hangs ("failed to
# get tx report from firmware"), the link drops and only unplugging the
# adapter brings it back (minerva's Archer T3U, 2026-11-17 on 6.8, still on
# 7.0 on 2026-11-20). Power saving is the usual trigger, so on a
# host with such an adapter plugged in this step installs:
#   - modprobe/rtw88.conf as /etc/modprobe.d/rtw88.conf
#     (rtw88_core disable_lps_deep=Y, and rtw88_usb switch_usb_mode=N: the
#     adapter stays in USB 2 mode, out of USB 3's 2.4 GHz interference), and
#     sets both parameters in the loaded driver at once: modprobe.d is only
#     read when the module loads, and a replug does not reload it. Deep power
#     save applies at once, USB 2 mode from the adapter's next replug (it is
#     read when the adapter is probed);
#   - networkmanager/99-wifi-powersave-off.conf into
#     /etc/NetworkManager/conf.d/ (wifi.powersave = 2) and reloads
#     NetworkManager; it applies from the next connect;
#   - wifi/rtw88-watchdog as /usr/local/sbin/rtw88-watchdog and its
#     unit as /etc/systemd/system/rtw88-watchdog.service (enabled, started):
#     power saving off did not stop the hangs (2026-11-19), so the watchdog
#     replugs the adapter (USB authorized 0, then 1) when it logs the hang.
# Other hosts are left alone: turning Wi-Fi power saving off everywhere would
# cost laptops battery for nothing. Not under WSL.

# shellcheck disable=SC2034 # STEP_* are read by ./deploy
STEP_TITLE='Wi-Fi (rtw88 USB power saving off, hang watchdog)'
STEP_TIERS='full'
STEP_SUDO=1

WIFI_USB_DRIVERS=${WIFI_USB_DRIVERS:-/sys/bus/usb/drivers}
WIFI_MODPROBE=${WIFI_MODPROBE:-/etc/modprobe.d/rtw88.conf}
WIFI_NM_CONF=${WIFI_NM_CONF:-/etc/NetworkManager/conf.d/99-wifi-powersave-off.conf}
WIFI_LPS_PARAM=${WIFI_LPS_PARAM:-/sys/module/rtw88_core/parameters/disable_lps_deep}
WIFI_USB_MODE_PARAM=${WIFI_USB_MODE_PARAM:-/sys/module/rtw88_usb/parameters/switch_usb_mode}
WIFI_WATCHDOG_BIN=${WIFI_WATCHDOG_BIN:-/usr/local/sbin/rtw88-watchdog}
WIFI_WATCHDOG_UNIT=${WIFI_WATCHDOG_UNIT:-/etc/systemd/system/rtw88-watchdog.service}

# The rtw88 USB drivers (rtw88_<chip>u, rtw_<chip>u on older kernels) with a
# device bound, one per line.
wifi_rtw88_usb() {
  local d dev
  for d in "$WIFI_USB_DRIVERS"/rtw88_*u "$WIFI_USB_DRIVERS"/rtw_*u; do
    [[ -d $d ]] || continue
    for dev in "$d"/*:*; do
      if [[ -e $dev ]]; then
        printf '%s\n' "${d##*/}"
        break
      fi
    done
  done
}

wifi_install_modprobe() {
  as_root install -m 0644 -o root -g root "$DEPLOY_ROOT/modprobe/rtw88.conf" "$WIFI_MODPROBE"
}

wifi_set_lps_param() {
  printf 'Y\n' | as_root tee "$WIFI_LPS_PARAM" >/dev/null
}

wifi_set_usb_mode_param() {
  printf 'N\n' | as_root tee "$WIFI_USB_MODE_PARAM" >/dev/null
}

wifi_install_nm_conf() {
  as_root install -m 0644 -o root -g root "$DEPLOY_ROOT/networkmanager/99-wifi-powersave-off.conf" "$WIFI_NM_CONF" &&
    as_root systemctl reload NetworkManager.service
}

wifi_install_watchdog() {
  as_root install -m 0755 -o root -g root "$DEPLOY_ROOT/wifi/rtw88-watchdog" "$WIFI_WATCHDOG_BIN" &&
    as_root install -m 0644 -o root -g root "$DEPLOY_ROOT/wifi/rtw88-watchdog.service" "$WIFI_WATCHDOG_UNIT" &&
    as_root systemctl daemon-reload &&
    as_root systemctl enable rtw88-watchdog.service &&
    as_root systemctl restart rtw88-watchdog.service
}

step_run() {
  if is_wsl; then
    ui_skipped "wifi" "not under WSL"
    return 0
  fi
  local drivers
  drivers=$(wifi_rtw88_usb)
  if [[ -z $drivers ]]; then
    ui_skipped "wifi" "no Realtek rtw88 USB adapter plugged in"
    return 0
  fi
  drivers=${drivers//$'\n'/, }
  local rc=0

  if cmp -s "$DEPLOY_ROOT/modprobe/rtw88.conf" "$WIFI_MODPROBE"; then
    ui_present "$WIFI_MODPROBE" "disable_lps_deep=Y, switch_usb_mode=N ($drivers)"
  elif ((DRY_RUN)); then
    ui_planned "$WIFI_MODPROBE" "disable_lps_deep=Y, switch_usb_mode=N ($drivers)"
  else
    ui_run "install $WIFI_MODPROBE" wifi_install_modprobe || rc=1
  fi

  if [[ -e $WIFI_LPS_PARAM ]]; then
    if [[ $(cat "$WIFI_LPS_PARAM" 2>/dev/null) == Y ]]; then
      ui_present "rtw88 deep power save" "off in the running driver"
    elif ((DRY_RUN)); then
      ui_planned "rtw88 deep power save" "turn off in the running driver"
    else
      ui_run "turn off rtw88 deep power save now" wifi_set_lps_param || rc=1
    fi
  fi

  if [[ -e $WIFI_USB_MODE_PARAM ]]; then
    if [[ $(cat "$WIFI_USB_MODE_PARAM" 2>/dev/null) == N ]]; then
      ui_present "rtw88 USB 3 switch" "off in the loaded driver"
    elif ((DRY_RUN)); then
      ui_planned "rtw88 USB 3 switch" "turn off in the loaded driver (USB 2 mode from the next replug)"
    else
      ui_run "turn off the rtw88 USB 3 switch now" wifi_set_usb_mode_param &&
        ui_changed "rtw88 USB 2 mode" "from the next replug of the adapter" || rc=1
    fi
  fi

  if [[ ! -d ${WIFI_NM_CONF%/*} ]]; then
    ui_skipped "$WIFI_NM_CONF" "NetworkManager not installed"
  elif cmp -s "$DEPLOY_ROOT/networkmanager/99-wifi-powersave-off.conf" "$WIFI_NM_CONF"; then
    ui_present "$WIFI_NM_CONF" "wifi.powersave = 2"
  elif ((DRY_RUN)); then
    ui_planned "$WIFI_NM_CONF" "wifi.powersave = 2, reload NetworkManager (applies from the next connect)"
  else
    ui_run "install $WIFI_NM_CONF" wifi_install_nm_conf &&
      ui_changed "Wi-Fi power saving" "off from the next connect" || rc=1
  fi

  if cmp -s "$DEPLOY_ROOT/wifi/rtw88-watchdog" "$WIFI_WATCHDOG_BIN" &&
    cmp -s "$DEPLOY_ROOT/wifi/rtw88-watchdog.service" "$WIFI_WATCHDOG_UNIT" &&
    systemctl is-active -q rtw88-watchdog.service 2>/dev/null; then
    ui_present "rtw88-watchdog.service" "running"
  elif ((DRY_RUN)); then
    ui_planned "rtw88-watchdog.service" "install $WIFI_WATCHDOG_BIN and the unit, enable and start"
  else
    ui_run "install and start rtw88-watchdog.service" wifi_install_watchdog || rc=1
  fi
  return "$rc"
}

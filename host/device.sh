# shellcheck shell=bash
# Tablet checks (model, Developer Mode, OS version, space, battery, Wi-Fi) and the install-state files.
# Sourced by install-omarchy.sh. Needs host/common.sh and host/ssh.sh.

# reMarkable OS versions omarkable was tested on (IMG_VERSION in /etc/os-release).
# Other versions continue with a warning; the display bridge depends on reMarkable's
# display library, which an OS update can change.
OMK_SUPPORTED_OS_VERSIONS="3.29.1.0"

OMK_NEED_KB_LIGHT=4194304  # first light install: root tarball, unpacked root, packages (about 4 GB)
OMK_NEED_KB_UPDATE=1048576 # light install over an existing root/ (about 1 GB)
OMK_NEED_KB_FULL=2097152   # full mode keeps the tarball and staging under /home (about 2 GB)
OMK_MIN_BATTERY=30
OMK_ALLOW_UNTESTED_OS=${OMK_ALLOW_UNTESTED_OS:-1}

omk_run_probe() {
  if ! omk_remote_script <"$OMK_REPO/host/remote/probe.sh" >"$OMK_TMP/probe.out" 2>"$OMK_TMP/probe.err" ||
    ! grep -q '^omk-probe-end' "$OMK_TMP/probe.out"; then
    omk_die "$OMK_E_UNREACHABLE" "reading the tablet's details failed." \
      "ssh said: $(tail -n 2 "$OMK_TMP/probe.err" 2>/dev/null | tr '\n' ' ')" "Check the cable and rerun."
  fi
  OMK_DEV_MODEL='' OMK_DEV_SECBOOT='' OMK_DEV_OS='' OMK_DEV_OS_NAME='' OMK_DEV_AVAIL_KB='' OMK_DEV_DIR=0
  OMK_DEV_ROOT=0 OMK_DEV_UNINSTALL=0 OMK_DEV_BATT='' OMK_DEV_BATT_STATUS='' OMK_DEV_CHG_STATUS='' OMK_DEV_CHG_ONLINE=''
  OMK_DEV_OS_ID='' OMK_DEV_INSTALLED=0 OMK_DEV_SESSION=0 OMK_DEV_FULL_DIR=0 OMK_DEV_FULL_INSTALLED='' OMK_DEV_AUTO_UPDATE=''
  local line
  while IFS= read -r line; do
    case $line in
      model=*) OMK_DEV_MODEL=${line#*=} ;;
      secboot=*) OMK_DEV_SECBOOT=${line#*=} ;;
      os_version=*) OMK_DEV_OS=${line#*=} ;;
      os_name=*) OMK_DEV_OS_NAME=${line#*=} ;;
      home_avail_kb=*) OMK_DEV_AVAIL_KB=${line#*=} ;;
      omk_dir=*) OMK_DEV_DIR=${line#*=} ;;
      omk_root=*) OMK_DEV_ROOT=${line#*=} ;;
      omk_uninstall=*) OMK_DEV_UNINSTALL=${line#*=} ;;
      battery_capacity=*) OMK_DEV_BATT=${line#*=} ;;
      battery_status=*) OMK_DEV_BATT_STATUS=${line#*=} ;;
      charger_status=*) OMK_DEV_CHG_STATUS=${line#*=} ;;
      charger_online=*) OMK_DEV_CHG_ONLINE=${line#*=} ;;
      os_id=*) OMK_DEV_OS_ID=${line#*=} ;;
      omk_installed=*) OMK_DEV_INSTALLED=${line#*=} ;;
      omk_session=*) OMK_DEV_SESSION=${line#*=} ;;
      full_dir=*) OMK_DEV_FULL_DIR=${line#*=} ;;
      full_installed=*) OMK_DEV_FULL_INSTALLED=${line#*=} ;;
      auto_update=*) OMK_DEV_AUTO_UPDATE=${line#*=} ;;
    esac
  done <"$OMK_TMP/probe.out"
}

omk_check_model() {
  local what=
  case $OMK_DEV_MODEL in
    *"reMarkable Ferrari"*)
      omk_ok "model: reMarkable Paper Pro ($OMK_DEV_MODEL)"
      return 0
      ;;
    *Chiappa* | *chiappa*) what="a reMarkable Paper Pro Move" ;;
    *Tatsu* | *tatsu*) what="a reMarkable Paper Pure" ;;
    *"reMarkable 2"*) what="a reMarkable 2" ;;
    *"reMarkable 1"* | *"reMarkable Prototype"*) what="a reMarkable 1" ;;
    "") what="a device whose model could not be read" ;;
    *) what="'$OMK_DEV_MODEL'" ;;
  esac
  omk_die "$OMK_E_MODEL" "this tablet is $what." \
    "omarkable supports only the reMarkable Paper Pro (11.8 inch color screen, Type Folio keyboard;" \
    "its system calls it 'reMarkable Ferrari'). Nothing was changed on the tablet."
}

omk_check_devmode() {
  case $OMK_DEV_SECBOOT in
    unlocked) omk_ok "Developer Mode: on" ;;
    "") omk_ok "Developer Mode: on (SSH login works)" ;;
    *) omk_warn "the secure-boot state reads '$OMK_DEV_SECBOOT', but SSH login works, so Developer Mode is on" ;;
  esac
}

omk_os_supported() {
  local v
  for v in $OMK_SUPPORTED_OS_VERSIONS; do
    [ "$v" = "$1" ] && return 0
  done
  return 1
}

omk_check_os() {
  local shown=${OMK_DEV_OS:-unknown}
  if [ -n "$OMK_DEV_OS" ] && omk_os_supported "$OMK_DEV_OS"; then
    omk_ok "reMarkable OS $OMK_DEV_OS (tested)"
    return 0
  fi
  omk_warn "reMarkable OS $shown has not been tested with omarkable (tested: $OMK_SUPPORTED_OS_VERSIONS)."
  omk_info "The display bridge uses reMarkable's own display library, which an OS update can change; the desktop"
  omk_info "may not show up. Light mode never changes the stock system, so a reboot always brings it back."
  if [ "$OMK_ALLOW_UNTESTED_OS" = 1 ]; then
    omk_info "continuing on untested reMarkable OS"
    return 0
  fi
  if [ "$OMK_DRY_RUN" = 1 ]; then
    omk_info "[dry-run] a real run would ask whether to continue (or need --allow-untested-os with --yes)"
    return 0
  fi
  if [ "$OMK_YES" = 1 ]; then
    omk_die "$OMK_E_OSVERSION" "refusing an untested reMarkable OS version ($shown) under --yes." \
      "Add --allow-untested-os to try anyway."
  fi
  omk_confirm "Try anyway on reMarkable OS $shown?" ||
    omk_die "$OMK_E_OSVERSION" "stopped: reMarkable OS $shown is not on the tested list. Nothing was changed."
}

# omk_check_space NEED_KB WHAT
omk_check_space() {
  local need=$1 what=$2
  case $OMK_DEV_AVAIL_KB in
    '' | *[!0-9]*) omk_die "$OMK_E_SPACE" "could not read the free space on the tablet's /home." ;;
  esac
  if [ "$OMK_DEV_AVAIL_KB" -lt "$need" ]; then
    omk_die "$OMK_E_SPACE" "not enough free space on the tablet: $(omk_human_kb "$OMK_DEV_AVAIL_KB") free, $what needs about $(omk_human_kb "$need")." \
      "Free up space on the tablet (delete or offload documents), then rerun. Nothing was changed."
  fi
  omk_ok "free space on /home: $(omk_human_kb "$OMK_DEV_AVAIL_KB") ($what needs about $(omk_human_kb "$need"))"
}

omk_check_battery() {
  local charging=0 state
  case $OMK_DEV_BATT_STATUS in Charging | Full) charging=1 ;; esac
  case $OMK_DEV_CHG_STATUS in Charging) charging=1 ;; esac
  if [ "$charging" = 1 ]; then state="charging"; else state="not charging"; fi
  case $OMK_DEV_BATT in
    '' | *[!0-9]*)
      omk_warn "could not read the battery level (max1726x_battery)."
      if [ "$OMK_DRY_RUN" = 1 ]; then return 0; fi
      if [ "$charging" = 1 ]; then return 0; fi
      if [ "$OMK_YES" = 1 ]; then
        omk_die "$OMK_E_BATTERY" "refusing to install with an unknown battery level under --yes." \
          "Plug the tablet into power (the computer's USB port is enough) and rerun."
      fi
      omk_confirm "Continue without knowing the battery level?" ||
        omk_die "$OMK_E_BATTERY" "stopped: unknown battery level. Nothing was changed."
      return 0
      ;;
  esac
  if [ "$OMK_DEV_BATT" -lt "$OMK_MIN_BATTERY" ] && [ "$charging" = 0 ]; then
    omk_die "$OMK_E_BATTERY" "the tablet's battery is at $OMK_DEV_BATT% and not charging; the install needs at least $OMK_MIN_BATTERY% or a charger." \
      "Charge the tablet (or connect it to power) and rerun. Nothing was changed."
  fi
  omk_ok "battery: $OMK_DEV_BATT%, $state"
}

omk_run_net_probe() {
  { cat "$OMK_REPO/host/remote/net-probe.sh"; printf '\nomk_net_probe\n'; } |
    omk_remote_script >"$OMK_TMP/net.out" 2>"$OMK_TMP/net.err"
  OMK_NET_STATE='' OMK_NET_ADDR='' OMK_NET_IP='' OMK_NET_GW='' OMK_NET_SSID='' OMK_NET_CONN='' OMK_NET_INTERNET=''
  local line
  while IFS= read -r line; do
    case $line in
      wifi_state=*) OMK_NET_STATE=${line#*=} ;;
      wifi_addr=*) OMK_NET_ADDR=${line#*=} ;;
      wifi_ip=*) OMK_NET_IP=${line#*=} ;;
      wifi_gateway=*) OMK_NET_GW=${line#*=} ;;
      wifi_ssid=*) OMK_NET_SSID=${line#*=} ;;
      connectivity=*) OMK_NET_CONN=${line#*=} ;;
      internet=*) OMK_NET_INTERNET=${line#*=} ;;
    esac
  done <"$OMK_TMP/net.out"
  grep -q '^omk-net-end' "$OMK_TMP/net.out"
}

# omk_check_network: the tablet itself needs the internet (pacman downloads packages on the tablet).
omk_check_network() {
  local tries=0
  while :; do
    if ! omk_run_net_probe; then
      omk_die "$OMK_E_UNREACHABLE" "reading the tablet's Wi-Fi state failed." \
        "ssh said: $(tail -n 1 "$OMK_TMP/net.err" 2>/dev/null)"
    fi
    if [ "$OMK_NET_INTERNET" = ok ]; then
      # The name and the address are the user's own network: hidden unless --verbose (omk_mask).
      if [ "$OMK_VERBOSE" = 1 ] && [ -n "$OMK_NET_SSID" ]; then
        omk_ok "Wi-Fi: connected to \"$OMK_NET_SSID\" as $OMK_NET_IP; the tablet reaches the internet"
      elif [ -n "$OMK_NET_SSID" ] || [ -n "$OMK_NET_IP" ]; then
        omk_ok "Wi-Fi: connected (name and address hidden; --verbose shows them); the tablet reaches the internet"
      else
        omk_ok "network: the tablet reaches the internet"
      fi
      return 0
    fi
    if [ -n "$OMK_NET_IP" ]; then
      omk_warn "the tablet is on Wi-Fi but cannot reach the Arch Linux ARM servers (connectivity: ${OMK_NET_CONN:-unknown})."
      omk_verbose "Wi-Fi address: $OMK_NET_IP, gateway: ${OMK_NET_GW:-none}"
    else
      omk_warn "the tablet is not connected to Wi-Fi."
    fi
    omk_info "The install downloads packages on the tablet itself, so the tablet needs the internet."
    omk_info "On the tablet: Settings > Wi-Fi, join your network (a network with a sign-in page will not work)."
    if [ "$OMK_DRY_RUN" = 1 ]; then
      omk_info "[dry-run] a real run would wait here until the tablet is online"
      return 0
    fi
    if [ "$OMK_YES" = 1 ]; then
      omk_die "$OMK_E_NETWORK" "the tablet has no internet connection." "Join Wi-Fi on the tablet and rerun."
    fi
    tries=$((tries + 1))
    if [ "$tries" -gt 10 ]; then
      omk_die "$OMK_E_NETWORK" "the tablet still has no internet connection." "Join Wi-Fi on the tablet and rerun."
    fi
    if ! omk_ask "Press Enter to check again once the tablet is on Wi-Fi (or type q and Enter to stop):"; then
      omk_die "$OMK_E_NETWORK" "the tablet has no internet connection." "Join Wi-Fi on the tablet and rerun."
    fi
    case $(omk_lower "$OMK_ANSWER") in
      q | quit | n | no) omk_die "$OMK_E_NETWORK" "stopped: the tablet has no internet connection. Nothing was changed." ;;
    esac
  done
}

# omk_write_device_state: record the Wi-Fi state on the tablet (state/network.env) for later updates.
omk_write_device_state_now() {
  { cat "$OMK_REPO/host/remote/net-probe.sh" "$OMK_REPO/host/remote/net-state.sh"; } |
    omk_remote_script >"$OMK_TMP/state.out" 2>"$OMK_TMP/state.err" &&
    grep -q '^omk-state-ok' "$OMK_TMP/state.out"
}

omk_write_device_state() {
  if omk_do "record the tablet's Wi-Fi state in /home/root/omarkable/state/network.env" omk_write_device_state_now; then
    [ "$OMK_DRY_RUN" = 1 ] || omk_ok "recorded the tablet's Wi-Fi state in /home/root/omarkable/state/network.env"
  else
    omk_warn "could not record the Wi-Fi state on the tablet (not needed for this install)"
  fi
}

omk_host_state_file() {
  printf '%s/omarkable/tablet.env' "${XDG_CONFIG_HOME:-$HOME/.config}"
}

omk_write_host_state_now() {
  local f dir ssid
  f=$(omk_host_state_file)
  dir=$(dirname "$f")
  mkdir -p "$dir" || return 1
  ssid=$(printf '%s' "$OMK_NET_SSID" | tr -cd 'A-Za-z0-9 ._:/@+-')
  (
    umask 077
    {
      echo "# Written by install-omarchy.sh after an install. Read by the update feature. Safe to delete."
      printf 'OMK_INSTALL_MODE=%s\n' "$OMK_MODE"
      printf 'OMK_INSTALLED_AT=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      printf 'OMK_TABLET_USB_HOST=%s\n' "$OMK_HOST"
      printf 'OMK_TABLET_OS_VERSION=%s\n' "$OMK_DEV_OS"
      printf 'OMK_TABLET_WIFI_IP=%s\n' "$OMK_NET_IP"
      printf 'OMK_TABLET_WIFI_ADDR=%s\n' "$OMK_NET_ADDR"
      printf 'OMK_TABLET_WIFI_GATEWAY=%s\n' "$OMK_NET_GW"
      printf 'OMK_TABLET_WIFI_SSID="%s"\n' "$ssid"
      printf 'OMK_PAYLOAD_ID=%s\n' "$OMK_LOCAL_PAYLOAD_ID"
      printf 'OMK_SSH_KEY=%s\n' "$OMK_KEY"
      printf 'OMK_SSH_KEY_FINGERPRINT=%s\n' "$(omk_key_fingerprint "$OMK_KEY.pub" | tr -cd 'A-Za-z0-9:+/=')"
    } >"$f.tmp" && mv -f "$f.tmp" "$f"
  )
}

omk_write_host_state() {
  if omk_do "record the install in $(omk_tilde "$(omk_host_state_file)")" omk_write_host_state_now; then
    [ "$OMK_DRY_RUN" = 1 ] || omk_ok "recorded the install in $(omk_tilde "$(omk_host_state_file)")"
  else
    omk_warn "could not write $(omk_tilde "$(omk_host_state_file)") (not needed for this install)"
  fi
}

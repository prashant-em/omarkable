#!/usr/bin/env bash
# Host installer tests. No tablet needed: fake ssh, scp, curl, ssh-keygen and checksum tools on PATH
# answer like a reMarkable Paper Pro over USB and record every argv. Each case runs install-omarchy.sh
# in a sandbox (own HOME, caches, fake device tree, a PATH with only the declared tools).
# Usage: tests/host/run.sh [-k] [NAME-FILTER]   (-k keeps the work folder for inspection)
# Runs every case once per tool flavor: BSD tools (md5, shasum) and GNU tools (md5sum, sha256sum),
# each with the oldest and newest bash found (macOS /bin/bash 3.2 and a bash 4+ if installed).
# Test cases are called through a list (SC2329); fake scripts are written literally (SC2016);
# EXTRA_ENV is split into env assignments on purpose (SC2086).
# shellcheck disable=SC2329,SC2016,SC2086
set -u

HERE=$(cd "$(dirname "$0")" && pwd -P)
REPO=$(cd "$HERE/../.." && pwd -P)
KEEP=0
if [ "${1:-}" = -k ]; then KEEP=1; shift; fi
FILTER=${1:-}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/omk-host-tests.XXXXXX") || exit 1
WORK=$(cd "$WORK" && pwd -P) || exit 1 # one canonical spelling: the fakes compare paths
cleanup() { if [ "$KEEP" = 1 ]; then echo "kept: $WORK"; else rm -rf "$WORK"; fi; }
trap cleanup EXIT

PASS=0
FAIL=0
FAILED=""
PW="pw-T3st-$$-secret"
# The no-warranty line every installer run prints once at its start (docs/disclaimer.md).
DISCLAIMER_LINE="omarkable comes with no warranty. Back up your notebooks first. Read docs/disclaimer.md."

real() { command -v "$1" 2>/dev/null || true; }
REAL_MD5SUM=$(real md5sum)
REAL_MD5=$(real md5)
REAL_SHA256SUM=$(real sha256sum)
REAL_SHASUM=$(real shasum)
export REAL_MD5SUM REAL_MD5 REAL_SHA256SUM REAL_SHASUM
# No base image mirror in these tests (host/image-mirrors.conf names the real ones): the on-tablet method
# runs; tools/tests/test-image.sh covers the image side against local mirrors.
export OMK_IMAGE_MIRRORS=

# Real tools the installer, the fakes and the device scripts may use. Anything else is absent, which
# also proves the installer's dependency list (ssh, curl, tar, coreutils).
TOOLS="sh env awk sed grep find sort cut tr wc head tail cat cp mv rm mkdir chmod date dirname basename mktemp sleep tar ls od expr uname touch cmp readlink cksum tee"

# Pick the bash versions to run under.
BASHES=""
for b in /bin/bash /usr/local/bin/bash /opt/homebrew/bin/bash /usr/bin/bash; do
  [ -x "$b" ] || continue
  v=$("$b" -c 'echo ${BASH_VERSINFO[0]}')
  case " $BASHES " in *" v$v="*) continue ;; esac
  BASHES="$BASHES v$v=$b"
done

# build_bin DIR FLAVOR BASH: a PATH folder with the real tools, the fakes and the checksum shims.
build_bin() {
  local dir=$1 flavor=$2 bash=$3 t p
  mkdir -p "$dir"
  for t in $TOOLS; do
    p=$(real "$t")
    [ -n "$p" ] && ln -sf "$p" "$dir/$t"
  done
  ln -sf "$bash" "$dir/bash"
  for t in ssh scp curl ssh-keygen; do ln -sf "$HERE/fakes/$t" "$dir/$t"; done
  if [ "$flavor" = gnu ]; then
    ln -sf "$HERE/fakes/hashshim" "$dir/md5sum"
    ln -sf "$HERE/fakes/hashshim" "$dir/sha256sum"
  else
    ln -sf "$HERE/fakes/hashshim" "$dir/md5"
    ln -sf "$HERE/fakes/hashshim" "$dir/shasum"
  fi
}

build_devbin() {
  local dir=$1 t
  mkdir -p "$dir"
  for t in df ip iw nmcli wget; do ln -sf "$HERE/fakes/device/$t" "$dir/$t"; done
  ln -sf "$HERE/fakes/hashshim" "$dir/md5sum"
  ln -sf "$HERE/fakes/hashshim" "$dir/sha256sum"
  for t in systemctl reboot mount; do ln -sf "$HERE/fakes/device/forbidden" "$dir/$t"; done
}

# new_case NAME: fresh sandbox in $C (fake home, device, repo copy) with the stock answers.
new_case() {
  CASE=$1
  C=$WORK/$FLAVOR-$BASHV/$CASE
  RUN=0
  mkdir -p "$C/home" "$C/cache" "$C/config" "$C/tmp" "$C/devcfg" "$C/dev/home/root/.ssh" "$C/dev/home/root/.config/remarkable" \
    "$C/dev/proc/device-tree" "$C/dev/sys/devices/platform/lpgpr" "$C/dev/etc" \
    "$C/dev/sys/class/power_supply/max1726x_battery" "$C/dev/sys/class/power_supply/max77963-charger" \
    "$C/dev/sys/class/power_supply/elants-marker-battery"
  cp -R "$BIN" "$C/bin"
  # The tablet: an earlier key whose line has no final newline, a Paper Pro, OS 3.29.1.0, Wi-Fi up.
  printf 'ssh-ed25519 AAAAC3NzaOTHERKEY earlier-key' >"$C/dev/home/root/.ssh/authorized_keys"
  chmod 700 "$C/dev/home/root/.ssh"
  chmod 600 "$C/dev/home/root/.ssh/authorized_keys"
  printf 'reMarkable Ferrari\000' >"$C/dev/proc/device-tree/model"
  echo unlocked >"$C/dev/sys/devices/platform/lpgpr/secboot"
  printf '%s\n' 'ID=codex' 'NAME="Codex Linux"' 'PRETTY_NAME="Codex Linux 6.0.112 (wrynose)"' 'IMG_VERSION="3.29.1.0"' >"$C/dev/etc/os-release"
  set_battery 83 Charging Charging
  echo 0 >"$C/dev/sys/class/power_supply/elants-marker-battery/capacity"
  echo Wireless >"$C/dev/sys/class/power_supply/elants-marker-battery/type"
  echo 48025980 >"$C/devcfg/avail_kb"
  echo 192.168.1.50/24 >"$C/devcfg/wifi_addr"
  echo "Example Net" >"$C/devcfg/ssid"
  echo full >"$C/devcfg/connectivity"
  echo ok >"$C/devcfg/internet"
  # The reMarkable's settings: AutoUpdate absent (the factory default, on). The tablet runs stock.
  printf '[General]\nInputLocale=en_US\n' >"$C/dev/home/root/.config/remarkable/xochitl.conf"
  echo stock >"$C/devcfg/os"
  # Full mode, once the tablet starts it: its own tree with the boot acknowledgement in place.
  mkdir -p "$C/devfull/etc" "$C/devfull/sys/devices/platform/lpgpr" "$C/devfull/run/omarkable" "$C/devfull/usr/bin"
  printf '%s\n' 'NAME="omarkable"' 'ID=omarkable' 'ID_LIKE=arch' >"$C/devfull/etc/os-release"
  echo b >"$C/devfull/sys/devices/platform/lpgpr/root_part"
  echo 0 >"$C/devfull/sys/devices/platform/lpgpr/rootb_errcnt"
  echo 1 >"$C/devfull/sys/devices/platform/lpgpr/swu_applied"
  : >"$C/devfull/run/omarkable/boot-ok"
  : >"$C/devfull/run/omarkable/panel-ready"
  cat >"$C/devfull/usr/bin/omarkable-reboot-to-remarkable" <<'EOS'
#!/bin/sh
echo "omarkable-reboot-to-remarkable $*" >>"$FAKE_LOG_DIR/device-scripts.log"
[ "${1:-}" = --yes ] || { echo "refused: no terminal to confirm on" >&2; exit 5; }
echo "Next start: reMarkable 3.29.1.0 on root_a. omarkable stays on root_b."
echo
echo "With its automatic updates on, the next update erases omarkable's system: the installed apps"
echo
echo "next start: root_a (boot partition 1)"
echo stock >"$FAKE_DEVCFG/os"
EOS
  chmod 755 "$C/devfull/usr/bin/omarkable-reboot-to-remarkable"
  # The repo copy: the real installer plus stand-ins for the other parts' payload.
  mkdir -p "$C/repo/device" "$C/repo/rootfs" "$C/repo/bridge/dist" "$C/repo/bridge/device"
  cp -R "$REPO/install-omarchy.sh" "$REPO/install-omarchy-light.sh" "$REPO/install-omarchy-full.sh" "$REPO/uninstall-omarchy.sh" "$REPO/reMarkable-clean-wipe.sh" "$REPO/host" "$C/repo/"
  cat >"$C/repo/device/install-light.sh" <<'EOS'
#!/bin/sh
echo "fake install-light: OMK_YES=${OMK_YES:-} OMK_DRY_RUN=${OMK_DRY_RUN:-}"
printf 'install-light OMK_YES=%s OMK_DRY_RUN=%s\n' "${OMK_YES:-}" "${OMK_DRY_RUN:-}" >>"$FAKE_LOG_DIR/device-scripts.log"
if [ -n "${FAKE_INSTALL_FAIL:-}" ]; then echo "fake install-light: failing on purpose" >&2; exit 3; fi
if [ -z "${OMK_DRY_RUN:-}" ]; then
  mkdir -p "$FAKE_DEV/home/root/omarkable/root/usr/bin" "$FAKE_DEV/home/root/omarkable/state"
  echo "light fake" >"$FAKE_DEV/home/root/omarkable/state/installed"
fi
exit 0
EOS
  cat >"$C/repo/device/uninstall-light.sh" <<'EOS'
#!/bin/sh
printf 'uninstall-light OMK_YES=%s OMK_DRY_RUN=%s ALL=%s\n' "${OMK_YES:-}" "${OMK_DRY_RUN:-}" "${OMK_UNINSTALL_ALL:-}" >>"$FAKE_LOG_DIR/device-scripts.log"
[ -f "$FAKE_DEV/run/systemd/transient/omarkable-session.service" ] && { echo "refused: a light-mode session is running" >&2; exit 3; }
[ -n "${OMK_DRY_RUN:-}" ] && exit 0
d=$(cd "$(dirname "$0")/../.." && pwd)
case $d in "$FAKE_DEV"/home/root/omarkable) ;; *) echo "fake uninstall: odd path $d" >&2; exit 9 ;; esac
if [ "${OMK_UNINSTALL_ALL:-0}" != 1 ] && [ -d "$d/full/state" ]; then
  for e in "$d"/*; do [ "$e" = "$d/full" ] || rm -rf "$e"; done
  for e in "$d"/full/*; do case $e in */backup | */state) ;; *) rm -rf "$e" ;; esac; done
else
  rm -rf "$d"
fi
EOS
  chmod 755 "$C/repo/device/install-light.sh" "$C/repo/device/uninstall-light.sh"
  echo "base linux sway foot" >"$C/repo/rootfs/packages.txt"
  printf 'fake bridge build\n' >"$C/repo/bridge/dist/omk-bridge"
  chmod 755 "$C/repo/bridge/dist/omk-bridge"
  printf '#!/bin/sh\nexit 0\n' >"$C/repo/bridge/device/collect-vendor.sh"
  ln -s omk-bridge "$C/repo/bridge/dist/omk-bridge-link"
}

set_battery() {
  echo "$1" >"$C/dev/sys/class/power_supply/max1726x_battery/capacity"
  echo "$2" >"$C/dev/sys/class/power_supply/max1726x_battery/status"
  echo "$3" >"$C/dev/sys/class/power_supply/max77963-charger/status"
  echo 1 >"$C/dev/sys/class/power_supply/max77963-charger/online"
}

# preseed_key: give the sandbox user a key that the fake tablet already accepts, and pin the host key.
preseed_key() {
  mkdir -p "$C/home/.ssh"
  printf '%s\n' '-----BEGIN '"OPENSSH PRIVATE"' KEY-----' 'FAKE-PRIVATE-KEY-MATERIAL-preseed' '-----END OPENSSH PRIVATE KEY-----' >"$C/home/.ssh/omarkable_ed25519"
  echo "ssh-ed25519 AAAAC3NzaFAKEPUBpreseed omarkable" >"$C/home/.ssh/omarkable_ed25519.pub"
  printf '\nssh-ed25519 AAAAC3NzaFAKEPUBpreseed omarkable\n' >>"$C/dev/home/root/.ssh/authorized_keys"
  echo "10.11.99.1 ssh-ed25519 AAAAC3NzaFAKEHOSTKEYONE" >"$C/home/.ssh/omarkable_known_hosts"
}

# with_full: this copy has full mode (the fake install-full.sh with the real interface).
with_full() {
  mkdir -p "$C/repo/full"
  cp "$HERE/fakes/install-full.sh" "$C/repo/full/install-full.sh"
}

sha_real() { if [ -n "$REAL_SHA256SUM" ]; then "$REAL_SHA256SUM" | cut -d' ' -f1; else "$REAL_SHASUM" -a 256 | cut -d' ' -f1; fi; }

# with_kernel_pin: this copy pins a (fake) omarkable kernel; its files are in $C/kart.
with_kernel_pin() {
  local k=$C/kart
  mkdir -p "$k" "$C/repo/full"
  printf 'fake omarkable fitImage\n' >"$k/fitImage"
  printf 'fake modules tarball\n' >"$k/modules-6.12.49-omarkable-3.29.1.0.tar.gz"
  {
    echo "OMK_KERNEL_REPO=peconi/omarkable-kernel"
    echo "OMK_KERNEL_TAG=vtest-omk1"
    echo "OMK_KERNEL_RELEASE=6.12.49-omarkable-3.29.1.0"
    echo "OMK_KERNEL_FITIMAGE=fitImage"
    echo "OMK_KERNEL_FITIMAGE_SHA256=$(sha_real <"$k/fitImage")"
    echo "OMK_KERNEL_FITIMAGE_BYTES=$(wc -c <"$k/fitImage" | tr -d ' ')"
    echo "OMK_KERNEL_MODULES=modules-6.12.49-omarkable-3.29.1.0.tar.gz"
    echo "OMK_KERNEL_MODULES_SHA256=$(sha_real <"$k/modules-6.12.49-omarkable-3.29.1.0.tar.gz")"
    echo "OMK_KERNEL_MODULES_BYTES=$(wc -c <"$k/modules-6.12.49-omarkable-3.29.1.0.tar.gz" | tr -d ' ')"
  } >"$C/repo/full/kernel-pin.env"
}

# fake_gh: a gh on PATH that "downloads" release assets from $C/kart and logs its arguments.
fake_gh() {
  cat >"$C/bin/gh" <<EOS
#!/bin/sh
echo "gh \$*" >>"$C/gh.log"
[ "\$1 \$2" = "release download" ] || exit 1
dir=.; pats=
while [ \$# -gt 0 ]; do case \$1 in -D) dir=\$2; shift ;; -p) pats="\$pats \$2"; shift ;; esac; shift; done
for p in \$pats; do cp "$C/kart/\$p" "\$dir/\$p" || exit 1; done
EOS
  chmod 755 "$C/bin/gh"
}

# light_installed: the tablet has a finished light install.
light_installed() {
  mkdir -p "$C/dev/home/root/omarkable/root/usr/bin" "$C/dev/home/root/omarkable/state"
  echo "light fake" >"$C/dev/home/root/omarkable/state/installed"
}

# uninst STDIN ARGS...: run uninstall-omarchy.sh like inst runs the installer.
uninst() { INST_SCRIPT=uninstall-omarchy.sh inst "$@"; }

# inst STDIN ARGS...: run the installer in the sandbox. Sets RC, OUT (file) and LOG (fake log dir).
inst() {
  local input=$1
  shift
  RUN=$((RUN + 1))
  LOG=$C/log.$RUN
  OUT=$C/out.$RUN
  mkdir -p "$LOG"
  printf '%s' "$input" | env -i HOME="$C/home" PATH="$C/bin" TMPDIR="$C/tmp" LANG=C \
    XDG_CACHE_HOME="$C/cache" XDG_CONFIG_HOME="$C/config" \
    FAKE_LOG_DIR="$LOG" FAKE_DEV="$C/dev" FAKE_DEV_FULL="$C/devfull" FAKE_DEVBIN="$DEVBIN" FAKE_DEVCFG="$C/devcfg" \
    FAKE_UPSTREAM="$UPSTREAM" FAKE_KART="$C/kart" FAKE_ROOT_PW="$PW" REAL_MD5SUM="$REAL_MD5SUM" REAL_MD5="$REAL_MD5" \
    REAL_SHA256SUM="$REAL_SHA256SUM" REAL_SHASUM="$REAL_SHASUM" ${EXTRA_ENV:-} ${EXTRA_ONE:+"$EXTRA_ONE"} \
    "$C/bin/bash" "$C/repo/${INST_SCRIPT:-install-omarchy.sh}" "$@" >"$OUT" 2>&1
  RC=$?
  touch "$LOG/argv.log" "$LOG/curl.log" "$LOG/auth.log" "$LOG/device-scripts.log"
}

CHECK_FAILED=0
bad() {
  CHECK_FAILED=1
  printf '    FAIL [%s %s %s run %s]: %s\n' "$FLAVOR" "$BASHV" "$CASE" "$RUN" "$1"
}
expect_rc() { [ "$RC" = "$1" ] || bad "exit code $RC, expected $1 (output: $OUT)"; }
has() { grep -qF -- "$1" "$OUT" || bad "output lacks: $1"; }
lacks() { if grep -qF -- "$1" "$OUT"; then bad "output has: $1"; fi; }
file_has() { grep -qF -- "$2" "$1" 2>/dev/null || bad "$1 lacks: $2"; }
file_lacks() { if grep -qF -- "$2" "$1" 2>/dev/null; then bad "$1 has: $2"; fi; }
exists() { [ -e "$1" ] || bad "missing: $1"; }
absent() { if [ -e "$1" ]; then bad "should not exist: $1"; fi; }
count() { # count FILE FIXED-STRING N
  local n
  n=$(grep -cF -- "$2" "$1" 2>/dev/null)
  [ "${n:-0}" = "$3" ] || bad "$1: '$2' seen ${n:-0} times, expected $3"
}
# Remote commands that change the tablet (by the marker each state-changing script carries).
remote_writes() { cat "$LOG"/cmds/* 2>/dev/null | grep -cE 'OMK_EXPECT_MD5=|OMK_EXPECT=|omk-key-added|omk-state-ok' || true; }
tarball_downloads() { grep -v '\.md5\]' "$LOG/curl.log" | grep -c 'tar\.gz\]' || true; }
snap() { (cd "$1" && find . -print | LC_ALL=C sort | while IFS= read -r f; do
  if [ -f "$f" ]; then printf '%s %s\n' "$(cksum <"$f")" "$f"; else printf 'd %s\n' "$f"; fi
done); }
no_secrets() {
  # The typed password and the private key never appear on argv, in output or in any file.
  if grep -rqF -- "$PW" "$C" 2>/dev/null; then bad "the password appears under $C: $(grep -rlF -- "$PW" "$C" | head -n 3 | tr '\n' ' ')"; fi
  if grep -qF 'FAKE-PRIVATE-KEY-MATERIAL' "$LOG/argv.log" "$OUT" 2>/dev/null; then bad "private key material on argv or in output"; fi
  if grep -rqF 'FAKE-PRIVATE-KEY-MATERIAL' "$C/dev" 2>/dev/null; then bad "private key material on the tablet"; fi
  file_lacks "$LOG/argv.log" sshpass
}

finish_case() {
  if [ "$CHECK_FAILED" = 0 ]; then
    PASS=$((PASS + 1))
    printf '  ok   %s\n' "$CASE"
  else
    FAIL=$((FAIL + 1))
    FAILED="$FAILED $FLAVOR/$BASHV/$CASE"
    printf '  FAIL %s\n' "$CASE"
  fi
  CHECK_FAILED=0
}

want() { [ -z "$FILTER" ] || case $1 in *"$FILTER"*) return 0 ;; *) return 1 ;; esac; }

# ---------------------------------------------------------------- cases

t_fresh_install_and_rerun() {
  new_case fresh-install-and-rerun
  inst "$PW
" --light --yes --wait 0
  expect_rc 0
  has "omarkable light mode is installed"
  count "$OUT" "$DISCLAIMER_LINE" 1
  has "Settings > General > Help > About > Copyrights and licenses"
  exists "$C/home/.ssh/omarkable_ed25519"
  exists "$C/home/.ssh/omarkable_ed25519.pub"
  file_has "$C/home/.ssh/omarkable_known_hosts" "10.11.99.1 ssh-ed25519 AAAAC3NzaFAKEHOSTKEYONE"
  count "$C/dev/home/root/.ssh/authorized_keys" "$(cat "$C/home/.ssh/omarkable_ed25519.pub" 2>/dev/null)" 1
  count "$C/dev/home/root/.ssh/authorized_keys" "ssh-ed25519 AAAAC3NzaOTHERKEY earlier-key" 1
  file_lacks "$C/dev/home/root/.ssh/authorized_keys" "earlier-keyssh-ed25519"
  count "$LOG/auth.log" "password-auth:ok" 1
  exists "$C/cache/omarkable/ArchLinuxARM-aarch64-latest.tar.gz"
  exists "$C/cache/omarkable/ArchLinuxARM-aarch64-latest.tar.gz.md5"
  cmp -s "$UPSTREAM/ArchLinuxARM-aarch64-latest.tar.gz" "$C/dev/home/root/omarkable/cache/alarm-aarch64.tar.gz" ||
    bad "the tablet's tarball differs from upstream"
  absent "$C/dev/home/root/omarkable/cache/alarm-aarch64.tar.gz.part"
  exists "$C/dev/home/root/omarkable/payload/device/install-light.sh"
  exists "$C/dev/home/root/omarkable/payload/rootfs/packages.txt"
  exists "$C/dev/home/root/omarkable/payload/bridge/dist/omk-bridge"
  [ -L "$C/dev/home/root/omarkable/payload/bridge/dist/omk-bridge-link" ] || bad "symlink not kept in the payload"
  [ -x "$C/dev/home/root/omarkable/payload/bridge/dist/omk-bridge" ] || bad "executable bit lost"
  exists "$C/dev/home/root/omarkable/payload/.omk-payload-id"
  absent "$C/dev/home/root/omarkable/payload.new"
  has "battery: 83%, charging"
  has "reMarkable OS 3.29.1.0 (tested)"
  has "omarkable version: unknown (not a git checkout and no VERSION file)"
  absent "$C/dev/home/root/omarkable/payload/VERSION"
  file_has "$LOG/device-scripts.log" "install-light OMK_YES=1 OMK_DRY_RUN="
  file_has "$C/dev/home/root/omarkable/state/network.env" 'OMK_WIFI_IP="192.168.1.50"'
  file_has "$C/dev/home/root/omarkable/state/network.env" 'OMK_WIFI_SSID="Example Net"'
  file_has "$C/config/omarkable/tablet.env" "OMK_TABLET_WIFI_IP=192.168.1.50"
  file_has "$C/config/omarkable/tablet.env" "OMK_INSTALL_MODE=light"
  [ "$(tarball_downloads)" = 1 ] || bad "expected one tarball download, saw $(tarball_downloads)"
  absent "$LOG/scp.log"
  absent "$LOG/forbidden.log"
  file_lacks "$LOG/wget.log" "-O"
  no_secrets
  local pub
  pub=$(cat "$C/home/.ssh/omarkable_ed25519.pub")

  # Rerun: nothing is uploaded again, no password asked, the device installer runs again.
  inst "" --light --yes --wait 0
  expect_rc 0
  [ "$(tarball_downloads)" = 0 ] || bad "rerun downloaded the tarball again"
  [ "$(remote_writes)" = 1 ] || bad "rerun made $(remote_writes) writes on the tablet (expected only the Wi-Fi state)"
  [ ! -s "$LOG/auth.log" ] || bad "rerun used a password"
  has "already downloaded and verified"
  has "the tablet already has this root tarball"
  has "the tablet already has these omarkable files"
  file_has "$LOG/device-scripts.log" "install-light OMK_YES=1"
  count "$C/dev/home/root/.ssh/authorized_keys" "$pub" 1
  count "$C/home/.ssh/omarkable_known_hosts" "10.11.99.1" 1
  no_secrets

  # A changed payload file: only the payload goes again.
  echo "base linux sway foot neovim" >"$C/repo/rootfs/packages.txt"
  inst "" --light --yes --wait 0
  expect_rc 0
  [ "$(tarball_downloads)" = 0 ] || bad "payload change downloaded the tarball"
  cat "$LOG"/cmds/* | grep -q 'OMK_EXPECT=' || bad "changed payload was not uploaded"
  if cat "$LOG"/cmds/* | grep -q 'OMK_EXPECT_MD5='; then bad "tarball re-uploaded on a payload change"; fi
  file_has "$C/dev/home/root/omarkable/payload/rootfs/packages.txt" "neovim"

  # A copy without .git that brings its VERSION (a release): the installer names it and pushes it
  # with the payload; a new version alone is a new payload.
  echo v1.0.612-3eae645 >"$C/repo/VERSION"
  inst "" --light --yes --wait 0
  expect_rc 0
  has "omarkable version to install: 1.0.612"
  cat "$LOG"/cmds/* | grep -q 'OMK_EXPECT=' || bad "a new VERSION was not uploaded"
  file_has "$C/dev/home/root/omarkable/payload/VERSION" "v1.0.612-3eae645"
  finish_case
}

t_dry_run_fresh() {
  new_case dry-run-fresh
  local before
  before=$(snap "$C/dev")
  inst "" --light --dry-run --wait 0
  expect_rc 0
  has "DRY RUN"
  count "$OUT" "$DISCLAIMER_LINE" 1
  has "[dry-run] would create the SSH key"
  has "Dry run finished"
  absent "$C/home/.ssh/omarkable_ed25519"
  absent "$C/home/.ssh/omarkable_known_hosts"
  absent "$C/cache/omarkable"
  absent "$C/config/omarkable"
  [ "$(snap "$C/dev")" = "$before" ] || bad "the dry run changed the fake tablet"
  absent "$LOG/keygen.log"
  [ "$(tarball_downloads)" = 0 ] || bad "the dry run downloaded the tarball"
  [ "$(remote_writes)" = 0 ] || bad "the dry run sent $(remote_writes) writing commands"
  finish_case
}

t_dry_run_installed() {
  new_case dry-run-installed
  inst "$PW
" --light --yes --wait 0
  expect_rc 0
  local before hbefore
  before=$(snap "$C/dev")
  hbefore=$(snap "$C/home")$(snap "$C/cache")$(snap "$C/config")
  echo "base linux sway foot changed" >"$C/repo/rootfs/packages.txt"
  inst "" --light --dry-run --yes --wait 0
  expect_rc 0
  [ "$(snap "$C/dev")" = "$before" ] || bad "the dry run changed the fake tablet"
  [ "$(snap "$C/home")$(snap "$C/cache")$(snap "$C/config")" = "$hbefore" ] || bad "the dry run changed files on the host"
  [ "$(remote_writes)" = 0 ] || bad "the dry run sent $(remote_writes) writing commands"
  has "[dry-run] would copy device rootfs bridge/dist bridge/device"
  has "its own dry run is skipped"
  # Payload unchanged: the tablet's installer runs in its own dry-run mode.
  echo "base linux sway foot" >"$C/repo/rootfs/packages.txt"
  inst "" --light --dry-run --wait 0
  expect_rc 0
  [ "$(snap "$C/dev")" = "$before" ] || bad "the second dry run changed the fake tablet"
  file_has "$LOG/device-scripts.log" "install-light OMK_YES= OMK_DRY_RUN=1"
  [ "$(remote_writes)" = 0 ] || bad "the dry run sent writing commands"
  finish_case
}

t_refusals() {
  new_case refuse-wrong-model
  preseed_key
  printf 'reMarkable Chiappa\000' >"$C/dev/proc/device-tree/model"
  inst "" --light --yes --wait 0
  expect_rc 6
  has "reMarkable Paper Pro Move"
  has "omarkable supports only the reMarkable Paper Pro"
  absent "$C/dev/home/root/omarkable"
  finish_case

  new_case refuse-low-battery
  preseed_key
  set_battery 20 Discharging "Not charging"
  inst "" --light --yes --wait 0
  expect_rc 9
  has "battery is at 20%"
  absent "$C/dev/home/root/omarkable"
  set_battery 20 Charging Charging
  inst "" --light --yes --wait 0
  expect_rc 0
  has "battery: 20%, charging"
  # The pen reports capacity 0: only the tablet's own battery may count.
  set_battery 83 Discharging "Not charging"
  inst "" --light --yes --wait 0
  expect_rc 0
  has "battery: 83%, not charging"
  finish_case

  new_case refuse-low-space
  preseed_key
  echo 2000000 >"$C/devcfg/avail_kb"
  inst "" --light --yes --wait 0
  expect_rc 8
  has "not enough free space on the tablet: 1.9 GB free, light mode needs about 4.0 GB"
  absent "$C/dev/home/root/omarkable"
  finish_case

  new_case refuse-unreachable
  EXTRA_ENV="FAKE_NET=down" inst "" --light --yes --wait 0
  expect_rc 4
  has "the tablet does not answer at 10.11.99.1"
  has "USB-C"
  has "Developer Mode"
  absent "$C/home/.ssh/omarkable_ed25519"
  finish_case

  new_case refuse-ssh-closed
  EXTRA_ENV="FAKE_NET=refused" inst "" --light --yes --wait 0
  expect_rc 4
  has "Developer Mode is off"
  finish_case

  new_case refuse-changed-hostkey
  preseed_key
  echo "10.11.99.1 ssh-ed25519 AAAAC3NzaOLDHOSTKEY" >"$C/home/.ssh/omarkable_known_hosts"
  inst "" --light --yes --wait 0
  expect_rc 5
  has "ssh-keygen -R 10.11.99.1 -f ~/.ssh/omarkable_known_hosts"
  absent "$C/dev/home/root/omarkable"
  finish_case

  new_case allow-untested-os
  preseed_key
  sed 's/3.29.1.0/3.31.0.9/' "$C/dev/etc/os-release" >"$C/tmp/os" && cp "$C/tmp/os" "$C/dev/etc/os-release"
  inst "" --light --yes --wait 0
  expect_rc 0
  has "reMarkable OS 3.31.0.9 has not been tested"
  has "continuing on untested reMarkable OS"
  finish_case

  new_case allow-untested-os-flag
  preseed_key
  sed 's/3.29.1.0/3.31.0.9/' "$C/dev/etc/os-release" >"$C/tmp/os" && cp "$C/tmp/os" "$C/dev/etc/os-release"
  inst "" --light --yes --allow-untested-os --wait 0
  expect_rc 0
  finish_case

  new_case refuse-no-internet
  preseed_key
  : >"$C/devcfg/wifi_addr"
  echo fail >"$C/devcfg/internet"
  inst "" --light --yes --wait 0
  expect_rc 16
  has "Settings > Wi-Fi"
  absent "$C/dev/home/root/omarkable"
  finish_case

  new_case refuse-missing-tool
  preseed_key
  rm -f "$C/bin/curl"
  inst "" --light --yes --wait 0
  expect_rc 3
  has "this computer is missing: curl"
  finish_case
}

t_password() {
  new_case password-retry
  inst "wrong-one
$PW
" --light --yes --wait 0
  expect_rc 0
  count "$LOG/auth.log" "password-auth:fail" 1
  count "$LOG/auth.log" "password-auth:ok" 1
  has "that password did not work (attempt 1 of 3)"
  no_secrets
  finish_case

  new_case password-refused
  inst "a
b
c
" --light --yes --wait 0
  expect_rc 5
  count "$LOG/auth.log" "password-auth:fail" 3
  has "refused the password 3 times"
  absent "$C/dev/home/root/omarkable"
  no_secrets
  finish_case
}

t_wifi_wait() {
  new_case wifi-comes-up
  preseed_key
  echo 3 >"$C/devcfg/internet_after"
  # Two failed checks, Enter after each, then the install confirmation.
  inst "

y
" --light --wait 0
  expect_rc 0
  has "the tablet is on Wi-Fi but cannot reach"
  has "Press Enter to check again"
  has "the tablet reaches the internet"
  lacks "192.168.1.50"
  finish_case
}

# Users paste installer and uninstaller output into issues: the Wi-Fi name and the addresses of the
# user's own network stay out of it unless --verbose asks; the USB address 10.11.99.1 (the same on
# every tablet) is shown.
t_privacy() {
  new_case privacy-masked
  preseed_key
  inst "" --light --yes --wait 0
  expect_rc 0
  has "Wi-Fi: connected (name and address hidden; --verbose shows them); the tablet reaches the internet"
  has "the tablet answers at 10.11.99.1"
  lacks "Example Net"
  lacks "192.168.1.50"
  # the files that keep them for later updates stay on the tablet and this computer
  file_has "$C/config/omarkable/tablet.env" "OMK_TABLET_WIFI_IP=192.168.1.50"
  inst "" --light --yes --wait 0 --verbose
  expect_rc 0
  has "Wi-Fi: connected to \"Example Net\" as 192.168.1.50"
  # an address given with --host is the user's own network too: HOST in the output
  inst "" --light --yes --wait 0 --host 192.168.1.77
  expect_rc 0
  lacks "192.168.1.77"
  has "the tablet answers at HOST"
  has "root@HOST"
  inst "" --light --yes --wait 0 --host 192.168.1.77 --verbose
  expect_rc 0
  has "the tablet answers at 192.168.1.77"
  # the uninstaller too
  uninst "" --light --wait 0 --host 192.168.1.77
  lacks "192.168.1.77"
  lacks "Example Net"
  finish_case
}

t_declined() {
  new_case declined
  preseed_key
  inst "n
" --light --wait 0
  expect_rc 13
  has "Nothing was installed"
  absent "$C/dev/home/root/omarkable"
  [ "$(tarball_downloads)" = 0 ] || bad "downloaded after a no"
  finish_case
}

t_device_failure() {
  new_case device-installer-fails
  preseed_key
  EXTRA_ENV="FAKE_INSTALL_FAIL=1" inst "" --light --yes --wait 0
  expect_rc 12
  has "the installer on the tablet reported a failure"
  absent "$C/config/omarkable/tablet.env"
  finish_case
}

t_download() {
  new_case download-resume
  EXTRA_ENV="FAKE_CURL_CUT_FIRST=70000" inst "" --download-only
  expect_rc 0
  [ "$(tarball_downloads)" = 2 ] || bad "expected two download calls (cut, then resume), saw $(tarball_downloads)"
  tail -n 1 "$LOG/curl.log" | grep -qF '[-C] [-]' || bad "the second call did not resume"
  cmp -s "$UPSTREAM/ArchLinuxARM-aarch64-latest.tar.gz" "$C/cache/omarkable/ArchLinuxARM-aarch64-latest.tar.gz" || bad "resumed file differs"
  absent "$C/cache/omarkable/ArchLinuxARM-aarch64-latest.tar.gz.part"
  inst "" --download-only
  expect_rc 0
  [ "$(tarball_downloads)" = 0 ] || bad "second --download-only downloaded again"
  EXTRA_ENV="FAKE_HOST_NET=down" inst "" --download-only
  expect_rc 0
  has "using the copy downloaded earlier"
  finish_case

  new_case download-corrupt
  preseed_key
  EXTRA_ENV="FAKE_CURL_CORRUPT=1" inst "" --light --yes --wait 0
  expect_rc 10
  has "does not match the published MD5"
  absent "$C/cache/omarkable/ArchLinuxARM-aarch64-latest.tar.gz"
  absent "$C/dev/home/root/omarkable"
  finish_case

  new_case download-offline-first-time
  EXTRA_ENV="FAKE_HOST_NET=down" inst "" --download-only
  expect_rc 10
  has "could not download the checksum file"
  finish_case
}

t_full_a() {
  new_case full-not-ready
  preseed_key
  inst "" --full --yes --wait 0
  expect_rc 14
  has "full mode is not ready yet"
  absent "$C/dev/home/root/omarkable"
  finish_case

  new_case full-install-backup
  preseed_key
  with_full
  light_installed
  EXTRA_ONE=OMK_BACKUP=keep inst "off
FULL
" --full --yes --wait 0
  expect_rc 0
  has "Install on the tablet: about 13 minutes (light mode is already installed)"
  has "Download the base image"
  file_has "$LOG/device-scripts.log" "install-full install execute=1 plan-id=fake-install confirm=ERASE root_b"
  file_lacks "$LOG/device-scripts.log" "backup=skip"
  has "backup: keep (OMK_BACKUP)"
  finish_case

  new_case full-install
  preseed_key
  with_full
  light_installed
  inst "off
FULL
" --full --yes --wait 0
  expect_rc 0
  count "$OUT" "$DISCLAIMER_LINE" 1
  has "Type OFF to switch them off"
  has "Type FULL (in capitals)"
  has "pinned full mode's SSH identity as omarkable-full"
  has "boot acknowledged: root_b runs omarkable"
  has "omarkable full mode is running on root_b"
  # The root_b backup is a choice; on a slot that holds a reMarkable release --yes skips it.
  has "A backup of it is not needed"
  grep -q '^install-full install execute=1 .*confirm=ERASE root_b.* backup=skip$' "$LOG/device-scripts.log" || bad "--yes on a reMarkable root_b did not skip the backup"
  file_has "$LOG/device-scripts.log" "install-full prepare execute=1"
  file_has "$LOG/device-scripts.log" "install-full install execute=1 plan-id=fake-install confirm=ERASE root_b auto-update=off"
  file_has "$LOG/device-scripts.log" "install-full switch execute=1 plan-id=fake-switch confirm=BOOT root_b auto-update=off"
  # The home on the data partition: install-full.sh storage between the write and the switch.
  file_has "$LOG/device-scripts.log" "install-full storage execute=1 plan-id=fake-storage confirm=HOME root_b"
  exists "$C/dev/home/omarkable/full-home/omk"
  has "full mode's home is /home/omarkable/full-home/omk"
  # The reMarkable-side launcher with its startup unit on root_a, after the write and before the switch.
  file_has "$LOG/device-scripts.log" "install-full launcher-install-persist execute=1 plan-id=fake-launcher-install-persist confirm=STARTUP root_a auto-update=off"
  exists "$C/dev/stock-root/etc/systemd/system/omarkable-stock-launcher.service"
  has "the startup unit is on root_a"
  l1=$(grep -n '^install-full launcher-install-persist execute=1' "$LOG/device-scripts.log" | head -n 1 | cut -d: -f1)
  l2=$(grep -n '^install-full switch execute=1' "$LOG/device-scripts.log" | head -n 1 | cut -d: -f1)
  [ -n "$l1" ] && [ -n "$l2" ] && [ "$l1" -lt "$l2" ] || bad "the launcher was not installed before the switch"
  file_has "$C/home/.ssh/omarkable_known_hosts" "omarkable-full ssh-ed25519 AAAAC3NzaFAKEFULLKEY"
  count "$C/home/.ssh/omarkable_known_hosts" "10.11.99.1 ssh-ed25519 AAAAC3NzaFAKEHOSTKEYONE" 1
  file_has "$C/config/omarkable/tablet.env" "OMK_INSTALL_MODE=full"
  file_has "$C/dev/home/root/.config/remarkable/xochitl.conf" "AutoUpdate=false"
  file_has "$C/dev/home/root/omarkable/full/state/auto-update.env" "previous=absent"
  [ ! -s "$LOG/auth.log" ] || bad "full install used a password"
  # Rerun while full mode runs: nothing to do, nothing sent to install-full.sh.
  inst "" --full --yes --wait 0
  expect_rc 0
  has "installed and running on root_b"
  file_lacks "$LOG/device-scripts.log" "install-full"
  # Light mode installs from the reMarkable side only.
  inst "" --light --yes --wait 0
  expect_rc 18
  has "the tablet runs omarkable full mode"
  finish_case

  # A fresh user's first full install, as the README says: ./install-omarchy-full.sh with no key and
  # no --key. The installer creates ~/.ssh/omarkable_ed25519, asks for the root password once in the
  # hidden prompt (read from stdin here), adds the key, installs light mode, then full mode; the full
  # mode it starts accepts that key. The password is never on argv, in output or in a file.
  new_case full-fresh-user-key
  with_full
  INST_SCRIPT=install-omarchy-full.sh inst "$PW
off
FULL
" --yes --wait 0
  expect_rc 0
  has "No key at ~/.ssh/omarkable_ed25519 yet."
  has "created ~/.ssh/omarkable_ed25519"
  has "Type the tablet's root password (hidden) and press Enter:"
  has "password accepted; added your key to the tablet"
  has "key login works now; the password will not be asked again"
  has "omarkable full mode is running on root_b"
  exists "$C/home/.ssh/omarkable_ed25519"
  count "$C/dev/home/root/.ssh/authorized_keys" "$(cat "$C/home/.ssh/omarkable_ed25519.pub" 2>/dev/null)" 1
  count "$LOG/auth.log" "password-auth:ok" 1
  file_has "$LOG/device-scripts.log" "install-light OMK_YES=1"
  file_has "$LOG/device-scripts.log" "install-full switch execute=1"
  file_has "$C/home/.ssh/omarkable_known_hosts" "omarkable-full ssh-ed25519"
  file_has "$C/config/omarkable/tablet.env" "OMK_SSH_KEY=$C/home/.ssh/omarkable_ed25519"
  file_lacks "$LOG/argv.log" "$PW"
  no_secrets
  # the next run (the uninstaller, an update) uses the key: no password
  uninst "" --full --dry-run --wait 0
  expect_rc 0
  [ ! -s "$LOG/auth.log" ] || bad "a run after the first used a password"
  finish_case

  # A light-mode update from the reMarkable side carries no full/: the installed full mode's copy in
  # the payload stays (install-full.sh switch and the reMarkable-side launcher run it from there).
  new_case light-update-keeps-full
  preseed_key
  light_installed
  mkdir -p "$C/dev/home/root/omarkable/payload/full/lib"
  echo "# the installed full mode's installer" >"$C/dev/home/root/omarkable/payload/full/install-full.sh"
  echo "# its slot library" >"$C/dev/home/root/omarkable/payload/full/lib/omk-slot.sh"
  inst "" --light --yes --wait 0
  expect_rc 0
  [ -f "$C/dev/home/root/omarkable/payload/device/install-light.sh" ] || bad "the light update did not push the payload"
  file_has "$C/dev/home/root/omarkable/payload/full/install-full.sh" "the installed full mode's installer"
  file_has "$C/dev/home/root/omarkable/payload/full/lib/omk-slot.sh" "its slot library"
  finish_case

  # The launcher is the default; OMK_STOCK_LAUNCHER=0 leaves it out, and a refusal only warns.
  new_case full-launcher-optional
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off OMK_STOCK_LAUNCHER=0" inst "" --full --yes --wait 0
  expect_rc 0
  has "OMK_STOCK_LAUNCHER=0: no launcher on the reMarkable side"
  file_lacks "$LOG/device-scripts.log" "launcher-install"
  absent "$C/dev/stock-root/etc/systemd/system/omarkable-stock-launcher.service"
  has "omarkable full mode is running on root_b"
  finish_case

  new_case full-launcher-refused
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off FAKE_LAUNCHER_REFUSE=1" inst "" --full --yes --wait 0
  expect_rc 0
  has "no launcher on the reMarkable side (the BLOCKED lines above say why)"
  file_lacks "$LOG/device-scripts.log" "launcher-install-persist execute=1"
  has "omarkable full mode is running on root_b"
  finish_case

  new_case full-yes-alone
  preseed_key
  with_full
  light_installed
  inst "" --full --yes --wait 0
  expect_rc 13
  has "no answer about the reMarkable's automatic updates"
  file_lacks "$LOG/device-scripts.log" "execute=1"
  # Automatic updates already off: FULL is the remaining typed question, and --yes does not type it.
  printf '[General]\nAutoUpdate=false\n' >"$C/dev/home/root/.config/remarkable/xochitl.conf"
  inst "" --full --yes --wait 0
  expect_rc 13
  has "FULL was not typed"
  file_lacks "$LOG/device-scripts.log" "install execute=1"
  inst "full
" --full --yes --wait 0
  expect_rc 13
  file_lacks "$LOG/device-scripts.log" "install execute=1"
  absent "$C/dev/home/root/omarkable/full/state/installed-root_b.env"
  finish_case

  new_case full-env-answers
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off" inst "" --full --yes --wait 0
  expect_rc 0
  has "(from OMK_AUTO_UPDATE)"
  has "(from OMK_CONFIRM_FULL)"
  [ "$(cat "$C/devcfg/os")" = full ] || bad "the tablet did not end in full mode"
  finish_case

  new_case full-installs-light-first
  preseed_key
  with_full
  inst "off
FULL
" --full --yes --wait 0
  expect_rc 0
  has "Light mode is not installed yet"
  local l1 l2
  l1=$(grep -n '^install-light OMK_YES=1' "$LOG/device-scripts.log" | head -n 1 | cut -d: -f1)
  l2=$(grep -n '^install-full prepare execute=1' "$LOG/device-scripts.log" | head -n 1 | cut -d: -f1)
  [ -n "$l1" ] && [ -n "$l2" ] && [ "$l1" -lt "$l2" ] || bad "light mode was not installed before prepare (lines $l1, $l2)"
  finish_case

  new_case full-fallback
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="FAKE_SWITCH_FALLBACK=1" inst "off
FULL
" --full --yes --wait 0
  expect_rc 17
  has "full mode did not start: the tablet runs the reMarkable OS again"
  has "docs/recovery.md"
  absent "$C/config/omarkable/tablet.env"
  finish_case

  new_case full-foreign-key
  preseed_key
  with_full
  light_installed
  echo "ssh-ed25519 AAAAC3NzaMITMKEY" >"$C/devcfg/full_hostkey"
  inst "off
FULL
" --full --yes --wait 0
  expect_rc 5
  has "neither the reMarkable OS's nor full mode's"
  file_lacks "$C/home/.ssh/omarkable_known_hosts" "AAAAC3NzaMITMKEY"
  finish_case
}

# Full mode, second part (split so each part runs well under the gate time on a loaded Mac).
t_full_b() {
  # Full mode runs, and this computer's key has another name than the default: the default key file
  # is missing. Full mode answers with its own pinned identity, so that is a missing key (exit 19),
  # not a changed identity; --key FILE gets through. A key that is missing while the device answers
  # with an identity nobody pinned is still a changed identity (exit 5).
  new_case full-missing-default-key
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off" inst "" --full --yes --wait 0
  expect_rc 0
  [ "$(cat "$C/devcfg/os")" = full ] || bad "the setup did not end in full mode"
  mv "$C/home/.ssh/omarkable_ed25519" "$C/home/.ssh/work_ed25519"
  mv "$C/home/.ssh/omarkable_ed25519.pub" "$C/home/.ssh/work_ed25519.pub"
  for s in install-omarchy.sh uninstall-omarchy.sh reMarkable-clean-wipe.sh; do
    case $s in
      install-omarchy.sh) a=--full ;;
      uninstall-omarchy.sh) a=--all ;;
      *) a=--verbose ;;
    esac
    INST_SCRIPT=$s inst "" "$a" --dry-run --wait 0
    expect_rc 19
    has "the key ~/.ssh/omarkable_ed25519 is not on this computer."
    has "--key FILE"
    lacks "not the one this computer pinned"
  done
  if [ -e "$C/home/.ssh/omarkable_ed25519" ]; then bad "a run made a new default key while full mode runs"; fi
  uninst "" --all --dry-run --wait 0 --key "$C/home/.ssh/work_ed25519"
  expect_rc 0
  has "runs omarkable full mode"
  uninst "" --all --dry-run --wait 0 --key "$C/home/.ssh/nope_ed25519"
  expect_rc 19
  has "the key ~/.ssh/nope_ed25519 is not on this computer."
  has "Check the --key value"
  echo "ssh-ed25519 AAAAC3NzaMITMKEY" >"$C/devcfg/full_hostkey"
  uninst "" --all --dry-run --wait 0
  expect_rc 5
  has "not the one this computer pinned"
  lacks "is not on this computer"
  for s in install-omarchy.sh uninstall-omarchy.sh reMarkable-clean-wipe.sh; do
    INST_SCRIPT=$s inst "" --help
    expect_rc 0
    has "19  the SSH key file is not on this computer"
  done
  finish_case

  new_case full-prepare-fails
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="FAKE_PREPARE_FAIL=1" inst "off
FULL
" --full --yes --wait 0
  expect_rc 12
  has "building full mode's image failed"
  file_lacks "$LOG/device-scripts.log" "install execute=1"
  finish_case

  new_case full-dry-run
  preseed_key
  with_full
  light_installed
  local before hbefore
  before=$(snap "$C/dev")
  hbefore=$(snap "$C/home")
  inst "" --full --dry-run --wait 0
  expect_rc 0
  has "Dry run finished"
  [ "$(snap "$C/dev")" = "$before" ] || bad "the full dry run changed the fake tablet"
  [ "$(snap "$C/home")" = "$hbefore" ] || bad "the full dry run changed files on the host"
  [ "$(remote_writes)" = 0 ] || bad "the full dry run sent $(remote_writes) writing commands"
  file_lacks "$LOG/device-scripts.log" "execute=1"
  finish_case

  new_case mode-question
  preseed_key
  inst "2
" --wait 0
  expect_rc 14
  has "Which mode?"
  finish_case

  # The kernel: stock by default (passed to prepare and install explicitly); --kernel omarkable checks
  # the pinned files here, copies them to the tablet, and passes the choice on.
  new_case full-kernel-omarkable
  preseed_key
  with_full
  with_kernel_pin
  light_installed
  EXTRA_ENV="OMK_KERNEL_DIR=$C/kart" inst "off
FULL
" --full --kernel omarkable --yes --wait 0
  expect_rc 0
  has "kernel: omarkable's vtest-omk1"
  has "with omarkable's own kernel vtest-omk1"
  has "copied fitImage to the tablet and checked it"
  has "full mode runs omarkable's kernel 6.12.49-omarkable-3.29.1.0"
  file_has "$LOG/device-scripts.log" "install-full prepare execute=1 plan-id= confirm= auto-update= kernel=omarkable"
  file_has "$LOG/device-scripts.log" "install-full install execute=1 plan-id=fake-install confirm=ERASE root_b auto-update=off kernel=omarkable"
  cmp -s "$C/kart/fitImage" "$C/dev/home/root/omarkable/full/kernel/vtest-omk1/fitImage" || bad "the fitImage on the tablet differs from the pinned one"
  cmp -s "$C/kart/modules-6.12.49-omarkable-3.29.1.0.tar.gz" "$C/dev/home/root/omarkable/full/kernel/vtest-omk1/modules-6.12.49-omarkable-3.29.1.0.tar.gz" ||
    bad "the modules on the tablet differ from the pinned ones"
  absent "$C/dev/home/root/omarkable/full/kernel/vtest-omk1/fitImage.part"
  finish_case

  # The default is omarkable's kernel: without --kernel the pinned files are downloaded over plain
  # https from the public release (no gh), checked, and passed on as --kernel omarkable.
  new_case full-kernel-default-omarkable
  preseed_key
  with_full
  with_kernel_pin
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off" inst "" --full --yes --wait 0
  expect_rc 0
  file_has "$LOG/curl.log" "https://github.com/peconi/omarkable-kernel/releases/download/vtest-omk1/fitImage"
  file_has "$LOG/curl.log" "https://github.com/peconi/omarkable-kernel/releases/download/vtest-omk1/modules-6.12.49-omarkable-3.29.1.0.tar.gz"
  absent "$C/gh.log"
  has "downloaded and checked omarkable's kernel vtest-omk1"
  file_has "$LOG/device-scripts.log" "install-full prepare execute=1 plan-id= confirm= auto-update= kernel=omarkable"
  file_has "$LOG/device-scripts.log" "install-full install execute=1 plan-id=fake-install confirm=ERASE root_b auto-update=off kernel=omarkable"
  cmp -s "$C/kart/fitImage" "$C/cache/omarkable/kernel/vtest-omk1/fitImage" || bad "the cached fitImage differs"
  cmp -s "$C/kart/fitImage" "$C/dev/home/root/omarkable/full/kernel/vtest-omk1/fitImage" || bad "the fitImage on the tablet differs from the pinned one"
  absent "$C/cache/omarkable/kernel/vtest-omk1/fitImage.part"
  # the cache is used again: no second download
  echo stock >"$C/devcfg/os"
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off" inst "" --full --dry-run --wait 0
  expect_rc 0
  has "kernel: omarkable's vtest-omk1"
  file_lacks "$LOG/curl.log" "omarkable-kernel/releases/download"
  finish_case

  # reMarkable's own kernel stays a choice
  new_case full-kernel-stock
  preseed_key
  with_full
  with_kernel_pin
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off" inst "" --full --kernel stock --yes --wait 0
  expect_rc 0
  has "kernel: reMarkable's own (--kernel stock)"
  has "full mode runs reMarkable's kernel 6.12.49+git-imx8mm-ferrari-geadc2c7b4701"
  file_has "$LOG/device-scripts.log" "install-full prepare execute=1 plan-id= confirm= auto-update= kernel=stock"
  file_has "$LOG/device-scripts.log" "install-full install execute=1 plan-id=fake-install confirm=ERASE root_b auto-update=off kernel=stock"
  file_lacks "$LOG/curl.log" "omarkable-kernel/releases/download"
  absent "$C/dev/home/root/omarkable/full/kernel"
  finish_case

  new_case full-kernel-bad-file
  preseed_key
  with_full
  with_kernel_pin
  light_installed
  printf 'tampered\n' >>"$C/kart/fitImage"
  EXTRA_ENV="OMK_KERNEL_DIR=$C/kart" inst "off
FULL
" --full --kernel omarkable --yes --wait 0
  expect_rc 10
  has "do not match full/kernel-pin.env"
  file_lacks "$LOG/device-scripts.log" "install-full"
  absent "$C/dev/home/root/omarkable/full/kernel"
  finish_case

  # While the kernel repository is still private, GitHub answers 404 to plain https: gh (when it is
  # installed and logged in) is the fallback.
  new_case full-kernel-gh-fallback
  preseed_key
  with_full
  with_kernel_pin
  light_installed
  fake_gh
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off FAKE_KERNEL_HTTP=404" inst "" --full --yes --wait 0
  expect_rc 0
  file_has "$LOG/curl.log" "releases/download/vtest-omk1/fitImage"
  file_has "$C/gh.log" "gh release download vtest-omk1 -R peconi/omarkable-kernel -p fitImage -p modules-6.12.49-omarkable-3.29.1.0.tar.gz -D $C/cache/omarkable/kernel/vtest-omk1 --clobber"
  has "downloaded and checked omarkable's kernel vtest-omk1"
  finish_case

  new_case full-kernel-no-download
  preseed_key
  with_full
  with_kernel_pin
  light_installed
  EXTRA_ENV="FAKE_KERNEL_HTTP=404" inst "" --full --yes --wait 0
  expect_rc 10
  has "could not download omarkable's kernel"
  has "https://github.com/peconi/omarkable-kernel/releases/download/vtest-omk1/"
  has "--kernel stock"
  file_lacks "$LOG/device-scripts.log" "install-full"
  absent "$C/dev/home/root/omarkable/full/kernel"
  # a dry run says what a real run would download, and changes nothing
  local kb
  kb=$(snap "$C/home")
  inst "" --full --dry-run --wait 0
  expect_rc 0
  has "[dry-run] would download fitImage and modules-6.12.49-omarkable-3.29.1.0.tar.gz from https://github.com/peconi/omarkable-kernel/releases/download/vtest-omk1/"
  [ "$(snap "$C/home")" = "$kb" ] || bad "a dry run changed files on the host"
  absent "$C/cache/omarkable/kernel"
  finish_case

  # A copy without a kernel pin (an old checkout) installs with reMarkable's kernel and says so,
  # unless --kernel omarkable asked for omarkable's.
  new_case full-kernel-no-pin
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off" inst "" --full --yes --wait 0
  expect_rc 0
  has "no full/kernel-pin.env"
  file_has "$LOG/device-scripts.log" "install-full prepare execute=1 plan-id= confirm= auto-update= kernel=stock"
  inst "" --full --kernel omarkable --yes --wait 0
  expect_rc 14
  has "no full/kernel-pin.env"
  finish_case
}

t_uninstall() {
  new_case uninstall-light
  preseed_key
  uninst "" --light --wait 0
  expect_rc 0
  has "nothing to remove"
  light_installed
  uninst "" --light --yes --wait 0
  expect_rc 13
  has "REMOVE was not typed"
  exists "$C/dev/home/root/omarkable/root"
  uninst "" --light --dry-run --wait 0
  expect_rc 0
  exists "$C/dev/home/root/omarkable/root"
  file_has "$LOG/device-scripts.log" "uninstall-light OMK_YES= OMK_DRY_RUN=1"
  uninst "REMOVE
" --light --wait 0
  expect_rc 0
  file_has "$LOG/device-scripts.log" "uninstall-light OMK_YES= OMK_DRY_RUN= ALL="
  absent "$C/dev/home/root/omarkable"
  exists "$C/dev/home/root/.ssh/authorized_keys"
  has "omarkable light mode is removed"
  # The installer's --uninstall is the same uninstaller.
  inst "" --uninstall --wait 0
  expect_rc 0
  has "omarkable uninstaller: light"
  has "nothing to remove"
  finish_case

  new_case uninstall-light-session
  preseed_key
  light_installed
  mkdir -p "$C/dev/run/systemd/transient"
  : >"$C/dev/run/systemd/transient/omarkable-session.service"
  uninst "REMOVE
" --light --wait 0
  expect_rc 15
  has "a light-mode session is running"
  exists "$C/dev/home/root/omarkable/root"
  finish_case

  new_case uninstall-all-from-full
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off" inst "" --full --yes --wait 0
  expect_rc 0
  local before
  before=$(snap "$C/dev")$(snap "$C/devfull")
  uninst "" --all --dry-run --wait 0
  expect_rc 0
  [ "$(cat "$C/devcfg/os")" = full ] || bad "the dry run restarted the tablet"
  [ "$(snap "$C/dev")$(snap "$C/devfull")" = "$before" ] || bad "the dry run changed the fake tablet"
  uninst "" --light --wait 0
  expect_rc 18
  uninst "nope
" --all --wait 0
  expect_rc 13
  [ "$(cat "$C/devcfg/os")" = full ] || bad "a wrong word restarted the tablet"
  uninst "reMarkable
RESTORE root_b

REMOVE
" --all --wait 0
  expect_rc 0
  # One step count from the start: the way back to the reMarkable OS is one of the seven.
  has "[3/7] Checking the SSH key"
  has "[4/7] Back to the reMarkable OS"
  has "[7/7] Checking the result"
  lacks "/6] "
  # Its own automatic-update notice belongs to Reboot into reMarkable, not to an uninstall that puts
  # AutoUpdate back as it was.
  lacks "automatic updates on, the next update erases"
  # Full mode's own files on the data partition: Enter keeps them (the default), and the end says where.
  has "Type REMOVE DATA to delete them, or press Enter to keep them"
  has "kept: /home/omarkable on the tablet"
  exists "$C/dev/home/omarkable/full-home/omk"
  file_lacks "$LOG/device-scripts.log" "install-full storage execute=1 plan-id=fake-storage-remove"
  file_has "$LOG/device-scripts.log" "omarkable-reboot-to-remarkable --yes"
  file_has "$LOG/device-scripts.log" "install-full uninstall execute=1 plan-id=fake-uninstall confirm=RESTORE root_b"
  file_has "$LOG/device-scripts.log" "uninstall-light OMK_YES= OMK_DRY_RUN= ALL=1"
  [ "$(cat "$C/devcfg/os")" = stock ] || bad "the tablet is not on the reMarkable OS"
  [ "$(cat "$C/devcfg/slot_b")" = stock ] || bad "root_b does not hold the reMarkable OS"
  absent "$C/dev/home/root/omarkable"
  file_lacks "$C/dev/home/root/.config/remarkable/xochitl.conf" "AutoUpdate"
  file_has "$C/dev/home/root/.config/remarkable/xochitl.conf" "InputLocale=en_US"
  file_lacks "$C/home/.ssh/omarkable_known_hosts" "omarkable-full"
  file_has "$C/home/.ssh/omarkable_known_hosts" "10.11.99.1 ssh-ed25519 AAAAC3NzaFAKEHOSTKEYONE"
  absent "$C/config/omarkable/tablet.env"
  has "omarkable is removed from the tablet"
  # Idempotent: a second run finds nothing.
  uninst "" --all --wait 0
  expect_rc 0
  has "full mode is not installed"
  has "nothing to remove"
  file_lacks "$LOG/device-scripts.log" "execute=1"
  finish_case

  new_case uninstall-full-keeps-light
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off" inst "" --full --yes --wait 0
  expect_rc 0
  echo stock >"$C/devcfg/os" # back to the reMarkable OS by hand (the power menu)
  exists "$C/dev/stock-root/etc/systemd/system/omarkable-stock-launcher.service"
  uninst "" --full --yes --wait 0
  expect_rc 13
  exists "$C/dev/home/root/omarkable/full/state/installed-root_b.env"
  EXTRA_ONE="OMK_CONFIRM_RESTORE=RESTORE root_b" uninst "" --full --wait 0
  expect_rc 0
  has "(from OMK_CONFIRM_RESTORE)"
  has "[4/6] Back to the reMarkable OS"
  has "the tablet already runs the reMarkable OS"
  has "[6/6] Checking the result"
  absent "$C/dev/home/root/omarkable/full"
  absent "$C/dev/stock-root/etc/systemd/system/omarkable-stock-launcher.service"
  exists "$C/dev/home/omarkable/full-home/omk"
  # Asked again on a later run (full mode gone), this time removed with the typed REMOVE DATA.
  uninst "REMOVE DATA
" --full --wait 0
  expect_rc 0
  file_has "$LOG/device-scripts.log" "install-full storage execute=1 plan-id=fake-storage-remove confirm=REMOVE DATA"
  absent "$C/dev/home/omarkable"
  has "/home/omarkable is removed"
  exists "$C/dev/home/root/omarkable/root"
  file_lacks "$C/dev/home/root/.config/remarkable/xochitl.conf" "AutoUpdate"
  finish_case

  new_case uninstall-full-fails
  preseed_key
  with_full
  light_installed
  EXTRA_ENV="OMK_CONFIRM_FULL=FULL OMK_AUTO_UPDATE=off" inst "" --full --yes --wait 0
  expect_rc 0
  echo stock >"$C/devcfg/os"
  EXTRA_ENV="FAKE_UNINSTALL_FAIL=1" uninst "RESTORE root_b
" --full --wait 0
  expect_rc 15
  has "did not finish"
  exists "$C/dev/home/root/omarkable/full/backup/root_b-1.img.gz"
  file_has "$C/home/.ssh/omarkable_known_hosts" "omarkable-full"
  finish_case

  new_case uninstall-cli
  uninst "" --help
  expect_rc 0
  has "Exit codes:"
  has "REMOVE DATA"
  has "OMK_CONFIRM_REMOVE_DATA"
  uninst "" --wait 0
  expect_rc 2
  uninst "" --light --full
  expect_rc 2
  finish_case
}

# ---------------------------------------------------------------- the tablet-side light uninstaller
# Runs the real device/uninstall-light.sh once (not per flavor) against a sandbox OMK_HOME, with
# stubs for id and systemctl: refuses during a session, keeps full mode's backup and state unless
# OMK_UNINSTALL_ALL=1, removes everything else, and a rerun has nothing to do.
t_device_uninstall_light() {
  local d=$WORK/device-uninstall h stub out rc
  CASE=device-uninstall-light FLAVOR=dev BASHV=sh RUN=0
  rm -rf "$d"; mkdir -p "$d/stub"
  stub=$d/stub
  printf '#!/bin/sh\necho 0\n' >"$stub/id"
  printf '#!/bin/sh\ncase "$*" in *"is-active omarkable-session"*) cat "%s/session" ;; *"is-active xochitl"*) echo active ;; esac\nexit 0\n' "$d" >"$stub/systemctl"
  chmod 755 "$stub"/*
  mkhome() {
    h=$d/home/root/omarkable
    rm -rf "$d/home"
    mkdir -p "$h/root/usr/bin" "$h/payload/device" "$h/state" "$h/full/stage/root" "$h/full/backup" "$h/full/state" "$h/bin"
    echo x >"$h/root/usr/bin/sway"; echo x >"$h/state/session.conf"; echo img >"$h/full/stage/root.img"
    echo gz >"$h/full/backup/root_b-1.img.gz"; echo "abc  raw" >"$h/full/backup/root_b-1.img.gz.sha256"
    echo "previous=absent" >"$h/full/state/auto-update.env"; echo slot=b >"$h/full/state/installed-root_b.env"
    echo inactive >"$d/session"
  }
  dun() { # env... : run the real uninstaller; sets rc, out
    RUN=$((RUN + 1)); out=$d/out.$RUN
    env PATH="$stub:$PATH" OMK_HOME="$h" "$@" sh "$REPO/device/uninstall-light.sh" >"$out" 2>&1
    rc=$?
  }
  mkhome
  echo active >"$d/session"
  dun
  [ "$rc" = 3 ] && grep -q 'session is running' "$out" && [ -f "$h/root/usr/bin/sway" ] || bad "a running session must refuse (rc=$rc, $out)"
  echo inactive >"$d/session"
  dun OMK_DRY_RUN=1
  [ "$rc" = 0 ] && [ -f "$h/root/usr/bin/sway" ] && grep -q 'would keep' "$out" || bad "dry run (rc=$rc, $out)"
  dun
  [ "$rc" = 0 ] || bad "uninstall with full state (rc=$rc, $out)"
  [ ! -e "$h/root" ] && [ ! -e "$h/payload" ] && [ ! -e "$h/state" ] && [ ! -e "$h/full/stage" ] || bad "light files left behind ($out)"
  [ -f "$h/full/backup/root_b-1.img.gz" ] && [ -f "$h/full/state/auto-update.env" ] || bad "full mode's backup and state were removed ($out)"
  grep -q 'kept .*full/backup' "$out" || bad "output does not say what was kept ($out)"
  dun OMK_UNINSTALL_ALL=1
  [ "$rc" = 0 ] && [ ! -e "$h" ] || bad "--all did not remove $h (rc=$rc, $out)"
  dun
  [ "$rc" = 0 ] && grep -q 'nothing to remove' "$out" || bad "rerun (rc=$rc, $out)"
  mkhome
  rm -rf "$h/full"
  dun
  [ "$rc" = 0 ] && [ ! -e "$h" ] || bad "without full state everything goes (rc=$rc, $out)"
  # Found on the tablet (2026-12-25): an overlayfs work dir left by a pen test held a character
  # device (work/work/#68c) that "-type f -o -type l -o -type s -o -type p" never matched, so the
  # uninstall stopped half done. Creating a device node needs root, so check the expression: every
  # entry that is not a directory is removed.
  grep -q -- "-depth ! -type d -exec rm -f" "$REPO/device/uninstall-light.sh" || bad "uninstall-light.sh does not remove every non-directory entry (device nodes)"
  finish_case
}

# ---------------------------------------------------------------- the dev loop (device/omk-sync.sh)
# Runs the real omk-sync.sh once (not per flavor) against a fake ssh that answers "full mode" and
# unpacks the pushed tree, then the real omk-apply.sh's slot-files step (test hook _slot-files)
# into a sandbox folder standing in for /usr/lib/omarkable/full. A running full-mode slot that
# predates a change to the installer must get the same install-full.sh, slot library, kernel pin
# and omarkable-kernel that install-full.sh prepare puts into a new slot.
t_omk_sync() {
  local d=$WORK/omk-sync stub out rc f
  CASE=omk-sync FLAVOR=dev BASHV=bash RUN=0
  rm -rf "$d"; mkdir -p "$d/stub" "$d/tmp"
  stub=$d/stub
  cat >"$stub/ssh" <<EOS
#!/bin/sh
while [ \$# -gt 0 ]; do case \$1 in -o) shift 2 ;; -*) shift ;; *) shift; break ;; esac; done
echo "\$*" >>"$d/ssh.log"
case "\$*" in
  *boot-ok*setup-chroot.sh*) echo full ;;
  *"tar --no-same-owner -xzf -"*) rm -rf "$d/pushed" && mkdir -p "$d/pushed" && tar -xzf - -C "$d/pushed" ;;
  *omk-apply.sh*) echo "restart: none" ;;
  *) echo "fake ssh: unexpected command: \$*" >&2; exit 97 ;;
esac
EOS
  chmod 755 "$stub/ssh"
  RUN=1; out=$d/out.1
  env PATH="$stub:$PATH" TMPDIR="$d/tmp" bash "$REPO/device/omk-sync.sh" --host fake-full --restart none >"$out" 2>&1
  rc=$?
  [ "$rc" = 0 ] || bad "omk-sync.sh exited $rc ($out)"
  for f in install-full.sh kernel-pin.env lib/omk-slot.sh overlay/usr/bin/omarkable-kernel; do
    cmp -s "$REPO/full/$f" "$d/pushed/full/$f" || bad "omk-sync.sh did not push full/$f ($out)"
  done
  [ -x "$d/pushed/full/overlay/usr/bin/omarkable-kernel" ] || bad "omarkable-kernel lost its execute bit in the push"
  # the version (tools/version.sh) rides along as the root's VERSION file
  [ "$(cat "$d/pushed/share/VERSION" 2>/dev/null)" = "$(bash "$REPO/tools/version.sh" 2>/dev/null)" ] && [ -s "$d/pushed/share/VERSION" ] ||
    bad "omk-sync.sh did not push the checkout's version as share/VERSION ($out)"
  # the device half: the slot's flat copies, as install-full.sh's do_overlay lays them out
  RUN=2; out=$d/out.2
  bash "$REPO/device/omk-apply.sh" _slot-files "$d/pushed" "$d/slot" >"$out" 2>&1
  rc=$?
  [ "$rc" = 0 ] || bad "omk-apply.sh _slot-files exited $rc ($out)"
  for f in install-full.sh kernel-pin.env lib/omk-slot.sh; do
    cmp -s "$REPO/full/$f" "$d/slot/${f##*/}" || bad "omk-apply.sh did not install full/$f as ${f##*/} ($out)"
    grep -qxF "changed: full/$f" "$out" || bad "omk-apply.sh did not report full/$f as changed ($out)"
    [ "$(ls -l "$d/slot/${f##*/}" 2>/dev/null | cut -c1-10)" = "-rw-r--r--" ] || bad "${f##*/} is not mode 0644 in the slot"
  done
  ls "$d/slot" 2>/dev/null | grep -q 'omk-new' && bad "temporary .omk-new files left in the slot"
  RUN=3; out=$d/out.3
  bash "$REPO/device/omk-apply.sh" _slot-files "$d/pushed" "$d/slot" >"$out" 2>&1
  rc=$?
  [ "$rc" = 0 ] && ! grep -q '^changed:' "$out" || bad "a second apply with no change must change nothing (rc=$rc, $out)"
  # the main path uses the same step for the real slot directory
  grep -q 'slot_files_changed "\$SRC" /usr/lib/omarkable/full' "$REPO/device/omk-apply.sh" \
    && grep -q 'slot_files_install "\$SRC" /usr/lib/omarkable/full' "$REPO/device/omk-apply.sh" \
    || bad "omk-apply.sh's full-mode path does not use the slot-files step for /usr/lib/omarkable/full"
  finish_case
}

# The dev loop's route options (device/omk-sync.sh --wifi, --ssh-config, --hostname and their env
# forms). A fake ssh records each call's whole argv (one line per call, fields ending in '|'):
# without them nothing changes; with them every call (mode check, push, apply, and in light mode the
# reMarkable-side refresh and the session restart) carries -F FILE and -o HostName=NAME, the
# destination stays the alias (omk-full, so its HostKeyAlias and StrictHostKeyChecking yes still
# refuse another device), and a config file that is not there is refused before any ssh runs.
t_omk_sync_route() {
  local d=$WORK/omk-sync-route stub out rc n line r
  CASE=omk-sync-route FLAVOR=dev BASHV=bash RUN=0 CHECK_FAILED=0
  rm -rf "$d"; mkdir -p "$d/stub" "$d/tmp"
  stub=$d/stub
  : >"$d/hosts.conf"
  cat >"$stub/ssh" <<EOS
#!/bin/sh
for a in "\$@"; do printf '%s|' "\$a"; done | tr '\n' ' ' >>"$d/ssh.log"
echo >>"$d/ssh.log"
for a in "\$@"; do cmd=\$a; done
case "\$cmd" in
  *boot-ok*setup-chroot.sh*) echo "\${FAKE_MODE:-full}" ;;
  *"tar --no-same-owner -xzf -"*) cat >/dev/null ;;
  *omk-apply.sh*) echo "restart: \${FAKE_NEED:-none}" ;;
  *omk-light-refresh.sh*) : ;;
  *"omarkable status"*) echo "session: active" ;;
  *"omarkable stop"*) : ;;
  *) echo "fake ssh: unexpected command: \$cmd" >&2; exit 97 ;;
esac
EOS
  chmod 755 "$stub/ssh"
  # sync ARGS...: one run with the fake ssh; sets rc, out and a fresh ssh.log
  sync_() {
    RUN=$((RUN + 1)); out=$d/out.$RUN; : >"$d/ssh.log"
    env -u OMK_SYNC_SSH_CONFIG -u OMK_SYNC_HOSTNAME -u OMK_SYNC_HOST PATH="$stub:$PATH" TMPDIR="$d/tmp" "$@" >"$out" 2>&1
    rc=$?
  }
  # every_ WHAT PATTERN: each recorded call matches the shell PATTERN (at least 3 calls)
  every_() {
    n=0
    while IFS= read -r line; do
      n=$((n + 1))
      # shellcheck disable=SC2254
      case $line in $2) ;; *) bad "run $RUN: call $n lacks $1: $line" ;; esac
    done <"$d/ssh.log"
    [ "$n" -ge 3 ] || bad "run $RUN: only $n ssh call(s) recorded ($out)"
  }

  # 1. default: unchanged (no -F, no HostName, the given destination)
  sync_ bash "$REPO/device/omk-sync.sh" --host fake-full --restart none
  [ "$rc" = 0 ] || bad "default run exited $rc ($out)"
  every_ "the plain options" "-o|BatchMode=yes|-o|ConnectTimeout=6|-o|ServerAliveInterval=10|fake-full|*"
  if grep -qE -- '(^|\|)-F\||HostName=' "$d/ssh.log"; then bad "the default run added a route option"; fi

  # 2. --wifi: -F (OMK_SYNC_SSH_CONFIG here; git config omarkable.sshConfig by default, case 6) and
  # HostName=omarkable.local on every call, the destination the omk-full alias; full mode, oldest bash
  for b in bash /bin/bash; do
    command -v "$b" >/dev/null 2>&1 || continue
    sync_ env OMK_SYNC_SSH_CONFIG="$d/hosts.conf" "$b" "$REPO/device/omk-sync.sh" --wifi --restart none
    [ "$rc" = 0 ] || bad "--wifi ($b) exited $rc ($out)"
    every_ "-F and HostName=omarkable.local and the alias omk-full" "*-F|$d/hosts.conf|*-o|HostName=omarkable.local|omk-full|*"
  done

  # 3. light mode with a session restart: the refresh and the restart calls carry the route too
  sync_ env FAKE_MODE=light FAKE_NEED=session OMK_SYNC_SSH_CONFIG="$d/hosts.conf" bash "$REPO/device/omk-sync.sh" --wifi
  [ "$rc" = 0 ] || bad "--wifi in light mode exited $rc ($out)"
  every_ "-F and HostName=omarkable.local and the alias omk-full" "*-F|$d/hosts.conf|*-o|HostName=omarkable.local|omk-full|*"
  grep -q 'omk-light-refresh' "$d/ssh.log" && grep -q 'omarkable stop' "$d/ssh.log" ||
    bad "light-mode run did not reach the refresh and the restart ($out)"

  # 4. --ssh-config and --hostname with an explicit --host; the same by env alone
  sync_ bash "$REPO/device/omk-sync.sh" --ssh-config "$d/hosts.conf" --hostname 192.0.2.7 --host omk-full --restart none
  [ "$rc" = 0 ] || bad "--ssh-config --hostname exited $rc ($out)"
  every_ "-F and HostName=192.0.2.7" "*-F|$d/hosts.conf|*-o|HostName=192.0.2.7|omk-full|*"
  sync_ env OMK_SYNC_SSH_CONFIG="$d/hosts.conf" OMK_SYNC_HOSTNAME=omk.example OMK_SYNC_HOST=omk-full bash "$REPO/device/omk-sync.sh" --restart none
  [ "$rc" = 0 ] || bad "OMK_SYNC_SSH_CONFIG/OMK_SYNC_HOSTNAME exited $rc ($out)"
  every_ "-F and HostName=omk.example" "*-F|$d/hosts.conf|*-o|HostName=omk.example|omk-full|*"

  # 5. a config file that is not there is refused (exit 2) before any ssh call
  for r in "--ssh-config $d/nope.conf --host omk-full" "--wifi"; do
    # shellcheck disable=SC2086
    sync_ env OMK_SYNC_SSH_CONFIG="$d/nope.conf" bash "$REPO/device/omk-sync.sh" $r --restart none
    [ "$rc" = 2 ] || bad "missing config ($r) exited $rc, expected 2 ($out)"
    [ -s "$d/ssh.log" ] && bad "missing config ($r): ssh ran anyway"
    grep -q 'nope.conf' "$out" || bad "missing config ($r): the refusal does not name the file ($out)"
  done
  sync_ bash "$REPO/device/omk-sync.sh" --hostname 'bad host;x' --host omk-full --restart none
  [ "$rc" = 2 ] && [ ! -s "$d/ssh.log" ] || bad "a bad --hostname was not refused (rc=$rc, $out)"

  # 6. --wifi's own default: the clone's git config omarkable.sshConfig (outside the tree, never on
  # PATH); refused when it is not set or names a file that is not there
  mkdir -p "$d/r/repo/device"
  cp "$REPO/device/omk-sync.sh" "$d/r/repo/device/"
  git init -q "$d/r/repo"
  sync_ bash "$d/r/repo/device/omk-sync.sh" --wifi
  [ "$rc" = 2 ] && [ ! -s "$d/ssh.log" ] || bad "--wifi with no ssh config set was not refused (rc=$rc, $out)"
  grep -q 'omarkable.sshConfig' "$out" || bad "--wifi refusal does not say how to set the config ($out)"
  git -C "$d/r/repo" config omarkable.sshConfig "$d/r/gone.conf"
  sync_ bash "$d/r/repo/device/omk-sync.sh" --wifi
  [ "$rc" = 2 ] && [ ! -s "$d/ssh.log" ] && grep -q 'gone.conf' "$out" ||
    bad "--wifi with omarkable.sshConfig naming a missing file was not refused (rc=$rc, $out)"
  : >"$d/r/hosts.conf"
  git -C "$d/r/repo" config omarkable.sshConfig "$d/r/hosts.conf"
  sync_ env FAKE_MODE=none bash "$d/r/repo/device/omk-sync.sh" --wifi
  [ "$rc" = 3 ] || bad "--wifi with omarkable.sshConfig: exit $rc, expected 3 from the fake 'none' ($out)"
  line=$(head -n 1 "$d/ssh.log")
  case $line in *"-F|$d/r/hosts.conf|"*"-o|HostName=omarkable.local|omk-full|"*) ;;
    *) bad "--wifi did not use omarkable.sshConfig: $line" ;; esac
  # ...and the default run of that clone stays unchanged (the setting is for --wifi only)
  sync_ env FAKE_MODE=none bash "$d/r/repo/device/omk-sync.sh" --host fake-full
  if grep -qE -- '(^|\|)-F\||HostName=' "$d/ssh.log"; then bad "omarkable.sshConfig leaked into a run without --wifi"; fi
  finish_case
}

t_cli() {
  new_case cli
  inst "" --help
  expect_rc 0
  has "Exit codes:"
  inst "" --bogus
  expect_rc 2
  inst "" --light --full
  expect_rc 2
  inst "" --light --host 'bad host;rm'
  expect_rc 2
  inst "" --light --wait soon
  expect_rc 2
  # --method (docs/images.md): image or tablet, full mode only
  inst "" --light --method image
  expect_rc 2
  has "--method goes with --full"
  inst "" --full --method usb
  expect_rc 2
  has "--method takes image or tablet"
  inst "" --help
  has "--method image|tablet"
  inst "" --light --kernel omarkable
  expect_rc 2
  has "--kernel goes with --full"
  inst "" --full --kernel newest
  expect_rc 2
  has "--kernel takes stock or omarkable"
  inst "" --help
  has "--kernel stock|omarkable"
  finish_case
}

# The tablet key made visible and the owner's own keys (host/keys.sh): every install records the key's
# name and fingerprint (tablet: state/install.env, this computer: tablet.env) and ends naming it; own
# public keys in ~/.ssh and ssh-agent are listed and added only on a y, never with --yes, never an RSA
# key under 3072 bits, never a private key; --add-key FILE adds one public key; the post-quantum key
# exchange goes first when this ssh knows it.
t_keys() {
  new_case keys
  mkdir -p "$C/home/.ssh"
  echo "ssh-ed25519 AAAAC3NzaOWNKEYED own@laptop" >"$C/home/.ssh/id_ed25519.pub"
  printf '%s\n' '-----BEGIN '"OPENSSH PRIVATE"' KEY-----' 'OWN-PRIVATE-MATERIAL' '-----END OPENSSH PRIVATE KEY-----' >"$C/home/.ssh/id_ed25519"
  echo "ecdsa-sha2-nistp256 AAAAE2VjZOWNECDSA own@ecdsa" >"$C/home/.ssh/id_ecdsa.pub"
  echo "ssh-rsa AAAAB3NzaSMALLRSA old@rsa" >"$C/home/.ssh/id_rsa.pub"
  EXTRA_ENV="FAKE_SSH_KEX=sntrup761x25519-sha512,mlkem768x25519-sha256,curve25519-sha256" inst "$PW
" --light --yes --wait 0
  expect_rc 0
  has "Your tablet key: ~/.ssh/omarkable_ed25519 (keep it; it is how you get root on the tablet, e.g. to reset a forgotten PIN)"
  has "omarkable pin reset"
  has "--yes never adds your own keys"
  has "ED25519 256-bit own@laptop"
  lacks "old@rsa"
  file_lacks "$C/dev/home/root/.ssh/authorized_keys" "OWNKEYED"
  file_lacks "$C/dev/home/root/.ssh/authorized_keys" "OWNECDSA"
  file_has "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_KEY_HINT=~/.ssh/omarkable_ed25519"
  file_has "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_KEY_FINGERPRINT=SHA256:FAKEFP"
  file_has "$C/config/omarkable/tablet.env" "OMK_SSH_KEY_FINGERPRINT=SHA256:FAKEFP"
  [ "$(stat -c %a "$C/dev/home/root/omarkable/state/install.env" 2>/dev/null || stat -f %Lp "$C/dev/home/root/omarkable/state/install.env")" = 644 ] ||
    bad "install.env is not mode 644 (the lock screen reads it as the session user)"
  file_has "$LOG/argv.log" "[KexAlgorithms=^mlkem768x25519-sha256,sntrup761x25519-sha512]"
  # interactive --add-key: y for the ed25519 key, no answer (EOF) for the rest
  inst "y
" --add-key --wait 0
  expect_rc 0
  count "$C/dev/home/root/.ssh/authorized_keys" "ssh-ed25519 AAAAC3NzaOWNKEYED own@laptop" 1
  file_lacks "$C/dev/home/root/.ssh/authorized_keys" "OWNECDSA"
  file_lacks "$C/dev/home/root/.ssh/authorized_keys" "SMALLRSA"
  file_lacks "$C/dev/home/root/.ssh/authorized_keys" "PRIVATE"
  has "added to the tablet: ED25519 256-bit own@laptop"
  file_lacks "$LOG/argv.log" "KexAlgorithms"
  # ssh-agent's keys are offered too; a 4096-bit RSA key qualifies; n, n, then y for it
  cat >"$C/bin/ssh-add" <<'EOS'
#!/bin/sh
[ "$1" = -L ] && echo "ssh-rsa AAAAB3NzaAGENTRSA4096 agent@card" && exit 0
exit 1
EOS
  chmod 755 "$C/bin/ssh-add"
  EXTRA_ENV="SSH_AUTH_SOCK=$C/agent.sock FAKE_SSH_KEX=mlkem768x25519-sha256 FAKE_SSH_NO_CARET=1" inst "n
n
y
" --add-key --wait 0
  expect_rc 0
  has "ssh-agent: RSA 4096-bit agent@card"
  count "$C/dev/home/root/.ssh/authorized_keys" "ssh-rsa AAAAB3NzaAGENTRSA4096 agent@card" 1
  file_lacks "$C/dev/home/root/.ssh/authorized_keys" "OWNECDSA"
  file_lacks "$LOG/argv.log" "KexAlgorithms"
  # --add-key FILE: the public half only
  inst "" --add-key "$C/home/.ssh/id_ed25519" --wait 0
  expect_rc 2
  has "looks like a private key"
  inst "" --add-key "$C/home/.ssh/id_ecdsa.pub" --yes --wait 0
  expect_rc 0
  count "$C/dev/home/root/.ssh/authorized_keys" "ecdsa-sha2-nistp256 AAAAE2VjZOWNECDSA own@ecdsa" 1
  file_lacks "$C/dev/home/root/.ssh/authorized_keys" "OWN-PRIVATE-MATERIAL"
  # --add-key FILE offers to name the key in the lock screen's Forgot PIN? help (--yes: yes); the
  # install record's own lines stay, and a later record of the installer's key keeps the owner's
  has "Name ~/.ssh/id_ecdsa in the lock screen's Forgot PIN? help as your key? [Y/n] yes (--yes)"
  has "the lock screen's Forgot PIN? help names ~/.ssh/id_ecdsa"
  file_has "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_OWNER_KEY_HINT=~/.ssh/id_ecdsa"
  file_has "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_OWNER_KEY_FINGERPRINT=SHA256:FAKEFP"
  file_has "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_KEY_HINT=~/.ssh/omarkable_ed25519"
  inst "" --add-key --wait 0
  expect_rc 0
  file_has "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_OWNER_KEY_HINT=~/.ssh/id_ecdsa"
  count "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_KEY_HINT=" 1
  # n keeps the earlier record; Enter records the new key
  inst "n
" --add-key "$C/home/.ssh/id_ed25519.pub" --wait 0
  expect_rc 0
  has "not recorded"
  file_has "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_OWNER_KEY_HINT=~/.ssh/id_ecdsa"
  inst "
" --add-key "$C/home/.ssh/id_ed25519.pub" --wait 0
  expect_rc 0
  file_has "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_OWNER_KEY_HINT=~/.ssh/id_ed25519"
  count "$C/dev/home/root/omarkable/state/install.env" "OMK_SSH_OWNER_KEY_HINT=" 1
  inst "" --add-key --light
  expect_rc 2
  finish_case
}

# The `ssh omarkable` alias (host/ssh.sh): a plain `ssh root@10.11.99.1` fails with "REMOTE HOST
# IDENTIFICATION HAS CHANGED" for anyone whose ~/.ssh/known_hosts holds the reMarkable OS's key for
# that address. An install offers a marked Host block at the top of ~/.ssh/config (asked, Enter = yes, no
# answer = no; --yes only with --ssh-alias): the cable's address, root, the tablet key, the pinned
# identity (full mode's alias in full mode), strict checking. The record on the tablet says so, a rerun
# changes nothing, the rest of the file keeps its meaning (ssh -G), an owner's own Host omarkable is left
# alone, and the uninstaller of that mode takes the block away, leaving the file as it was.
t_ssh_alias() {
  local cfg cfg0 env real_ssh
  new_case sshalias
  cfg=$C/home/.ssh/config
  cfg0=$C/ssh-config.before
  env=$C/dev/home/root/omarkable/state/install.env
  mkdir -p "$C/home/.ssh"
  printf '%s\n' 'IdentityFile ~/.ssh/id_work' '' 'Host work' '  HostName 192.0.2.10' >"$cfg"
  cp "$cfg" "$cfg0"
  inst "$PW
" --light --yes --wait 0
  expect_rc 0
  has "--yes leaves ~/.ssh/config alone"
  cmp -s "$cfg0" "$cfg" || bad "--yes changed ~/.ssh/config"
  file_lacks "$env" "OMK_SSH_ALIAS"
  has "Forgot the PIN: ssh -i ~/.ssh/omarkable_ed25519 root@10.11.99.1 omarkable pin reset"
  # no answer: not added
  inst "y
" --light --wait 0
  expect_rc 0
  has "no answer: not added"
  cmp -s "$cfg0" "$cfg" || bad "no answer changed ~/.ssh/config"
  # Enter: added, first in the file, recorded on the tablet
  inst "y

" --light --wait 0
  expect_rc 0
  has "Add it to ~/.ssh/config (a marked Host block; the uninstaller removes it)? [Y/n]"
  has "\"ssh omarkable\" reaches the tablet's light mode over the cable (~/.ssh/config)"
  has "Forgot the PIN: ssh omarkable omarkable pin reset"
  head -n 1 "$cfg" | grep -q '^# >>> omarkable ssh alias (light mode)' || bad "the block is not the first line of ~/.ssh/config"
  for l in "Host omarkable" "  HostName 10.11.99.1" "  User root" "  IdentityFile ~/.ssh/omarkable_ed25519" "  IdentitiesOnly yes" \
    "  UserKnownHostsFile ~/.ssh/omarkable_known_hosts" "  HostKeyAlias 10.11.99.1" "  StrictHostKeyChecking yes" "Host *"; do
    count "$cfg" "$l" 1
  done
  sed -n '/^# <<< omarkable ssh alias$/,$p' "$cfg" | sed 1d | cmp -s - "$cfg0" || bad "the rest of ~/.ssh/config changed"
  [ "$(stat -c %a "$cfg" 2>/dev/null || stat -f %Lp "$cfg")" = 600 ] || bad "the ssh config is not mode 600"
  file_has "$env" "OMK_SSH_ALIAS=omarkable"
  file_has "$env" "OMK_SSH_ALIAS_MODE=light"
  file_has "$env" "OMK_SSH_KEY_HINT=~/.ssh/omarkable_ed25519"
  real_ssh=$(real ssh)
  if [ -n "$real_ssh" ]; then
    HOME=$C/home "$real_ssh" -G -F "$cfg" omarkable >"$C/ssh-G.omk" 2>&1 </dev/null || bad "ssh -G omarkable failed"
    for l in "hostname 10.11.99.1" "user root" "hostkeyalias 10.11.99.1" "stricthostkeychecking true" "identitiesonly yes"; do
      file_has "$C/ssh-G.omk" "$l"
    done
    # ssh expands ~ to the account's own home, not $HOME
    grep -q '^userknownhostsfile [^ ]*/\.ssh/omarkable_known_hosts$' "$C/ssh-G.omk" || bad "ssh -G: not only ~/.ssh/omarkable_known_hosts"
    grep -m 1 '^identityfile ' "$C/ssh-G.omk" | grep -q "omarkable_ed25519" || bad "ssh -G: the tablet key is not the first identity"
    HOME=$C/home "$real_ssh" -G -F "$cfg" work >"$C/ssh-G.work" 2>&1 </dev/null || bad "ssh -G work failed"
    file_has "$C/ssh-G.work" "hostname 192.0.2.10"
    file_has "$C/ssh-G.work" "identityfile ~/.ssh/id_work"
    file_lacks "$C/ssh-G.work" "hostkeyalias"
    file_lacks "$C/ssh-G.work" "omarkable_ed25519"
  fi
  # a rerun changes nothing; --yes keeps an existing block
  cp "$cfg" "$C/ssh-config.once"
  inst "" --light --yes --wait 0
  expect_rc 0
  cmp -s "$C/ssh-config.once" "$cfg" || bad "a rerun changed ~/.ssh/config"
  count "$cfg" "# >>> omarkable ssh alias" 1
  file_has "$env" "OMK_SSH_ALIAS_MODE=light"
  # a dry run of the uninstaller only says it; uninstalling light mode takes the block away
  uninst "" --light --dry-run --wait 0
  has "[dry-run] would remove the Host omarkable block from ~/.ssh/config"
  cmp -s "$C/ssh-config.once" "$cfg" || bad "a dry run changed ~/.ssh/config"
  uninst "REMOVE
" --light --wait 0
  expect_rc 0
  has "removed \"ssh omarkable\" from ~/.ssh/config"
  cmp -s "$cfg0" "$cfg" || bad "the ssh config is not as it was after the uninstall"
  # --add-key --ssh-alias: the alias for the system the tablet runs now, without a reinstall, and the
  # record says so; the owner's own Host omarkable is left alone
  rm -f "$cfg"
  inst "" --add-key --ssh-alias --wait 0
  expect_rc 0
  count "$cfg" "Host omarkable" 1
  count "$cfg" "# >>> omarkable ssh alias (light mode)" 1
  file_has "$env" "OMK_SSH_ALIAS_MODE=light"
  printf '%s\n' 'Host omarkable' '  HostName 192.0.2.99' >"$cfg"
  inst "" --light --ssh-alias --yes --wait 0
  expect_rc 0
  has "has its own Host omarkable; left as it is"
  file_lacks "$cfg" "# >>> omarkable ssh alias"
  file_lacks "$env" "OMK_SSH_ALIAS"
  # full mode's block checks full mode's pinned identity
  (HOME=$C/home OMK_KEY=$C/home/.ssh/omarkable_ed25519 && . "$C/repo/host/common.sh" && . "$C/repo/host/ssh.sh" &&
    omk_ssh_alias_block full) >"$C/block.full" 2>&1
  file_has "$C/block.full" "# >>> omarkable ssh alias (full mode)"
  file_has "$C/block.full" "  HostKeyAlias omarkable-full"
  file_has "$C/block.full" "  IdentityFile ~/.ssh/omarkable_ed25519"
  finish_case
}

# ---------------------------------------------------------------- main

UPSTREAM=$WORK/upstream
mkdir -p "$UPSTREAM"
awk 'BEGIN { srand(7); for (i = 0; i < 30000; i++) printf "%08x\n", int(rand() * 4294967295) }' >"$UPSTREAM/ArchLinuxARM-aarch64-latest.tar.gz"

CASES="t_fresh_install_and_rerun t_dry_run_fresh t_dry_run_installed t_refusals t_password t_wifi_wait t_privacy t_declined t_device_failure t_download t_full_a t_full_b t_uninstall t_cli t_keys t_ssh_alias"
for FLAVOR in bsd gnu; do
  for pair in $BASHES; do
    BASHV=bash${pair%%=*}
    BASHV=${BASHV#bashv}
    BASHV=bash$BASHV
    BASHBIN=${pair#*=}
    BIN=$WORK/bin-$FLAVOR-$BASHV
    DEVBIN=$WORK/devbin
    build_bin "$BIN" "$FLAVOR" "$BASHBIN"
    build_devbin "$DEVBIN"
    echo "== $FLAVOR tools, $BASHV ($BASHBIN)"
    for t in $CASES; do
      want "$t" && "$t"
    done
  done
done

echo
echo "== tablet-side scripts"
want t_device_uninstall_light && t_device_uninstall_light
want t_omk_sync && t_omk_sync
want t_omk_sync_route && t_omk_sync_route

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" = 0 ] || { echo "failed:$FAILED"; exit 1; }
exit 0

#!/bin/sh
# install-full.sh: install omarkable on the inactive A/B root slot of a reMarkable Paper Pro.
#
# Runs ON THE TABLET, on the stock reMarkable OS, as root. The host installer calls it as
#   sh <dir>/full/install-full.sh <command> [options]
# Design, rationale and the verified run: docs/full-mode.md.
#
# Commands:
#   prepare          build the slot content under /home/root/omarkable/full/stage: a slimmed copy
#                    of the light-mode root plus the stock kernel, modules, firmware, waveforms and
#                    display runtime and the full-mode overlay, then an ext4 image of exactly the
#                    slot's size. Writes nothing outside /home/root/omarkable/full/
#                    --from-image FILE: start from a downloaded base image instead of the light-mode
#                    root (FILE: omarkable-base-*.tar.gz, checked against FILE.env, which the host
#                    writes from the signed index): unpack it into the stage, then the same per-device
#                    steps (reMarkable files from the running slot, machine-id, SSH host key, Wi-Fi,
#                    authorized_keys, the pacman keyring made here, the kernel), the same image and
#                    checks. Light mode is not needed (docs/images.md)
#   base-image       on a build host only (tools/image/build.sh): the device-independent steps of
#                    prepare on a root built from scratch (OMK_HOME/root carrying build.sh's marker,
#                    never a tablet's light-mode root), leaving the base tree in the stage
#   plan | install   back up the inactive slot, write the prepared image to it, read it back;
#                    no boot selection change (plan = the dry run of install)
#   switch           make the installed slot the next to start, then reboot into it
#   launcher status|install [--persist]|remove   the reMarkable-side launcher: Ctrl + Alt + the
#                    reMarkable key twice on the Type Folio runs this switch; --persist adds its
#                    startup unit to the running reMarkable root (docs/stock-launcher.md)
#   restore BACKUP   write a backup made by install back to the inactive slot
#   uninstall        leave full mode for good, from the reMarkable side: put the reMarkable
#                    OS back on the inactive slot (the oldest backup install made, which is
#                    the slot as it was before omarkable; without one, a copy of the running stock
#                    slot, the same image the vendor's updater writes to either slot), check it,
#                    put AutoUpdate back as it was, remove /home/root/omarkable/full; first of all
#                    the launcher's startup unit comes off the running reMarkable root.
#                    --from running|backup chooses the source (default: backup when one exists)
#   auto-update off|on|restore   switch the reMarkable OS's automatic updates off (or
#                    back on, or back to the value recorded when omarkable switched them off):
#                    its updater writes new releases into the inactive slot, which is omarkable's
#   status           read-only: slots, counters, flags, automatic updates, what is installed
#   kernel status    read-only: which kernel the omarkable slot starts, checked against its manifest
#   storage          put full mode's home on the reMarkable's data partition (docs/storage.md):
#                    /home/omarkable/full-home/omk, seeded from the slot's /home/omk and verified,
#                    and OMK_STORAGE=data in the slot's /etc/omarkable/storage.env. Typed phrase
#                    "HOME root_b". In full mode it runs omarkable-storage setup.
#   storage remove   remove /home/omarkable (the uninstaller asks; typed phrase "REMOVE DATA")
#   kernel set stock|omarkable|omarkable-gpu   change the kernel of the installed omarkable slot.
#                    From the reMarkable side it writes the inactive slot (the next switch gives the
#                    new kernel its one attempt); from omarkable full mode itself (omarkable-kernel) it
#                    changes the running slot, arms one attempt and restarts. Typed phrase "KERNEL root_b".
#
# The kernel (prepare, plan, install):
#   --kernel omarkable  omarkable's kernel from the pinned release in full/kernel-pin.env, with its
#                       modules next to the stock ones (the default for prepare; install follows the
#                       image); the stock kernel stays in the slot as /boot/fitImage.stock. A start
#                       that fails falls back to the reMarkable OS.
#   --kernel stock      reMarkable's own kernel, byte for byte
#   --kernel omarkable-gpu  the same kernel and modules, started with the release's fitImage-gpu
#                       (device trees that switch the Vivante GPU on for etnaviv; pinned by its own
#                       sha256 in full/kernel-pin.env)
#   --artifacts DIR     where the pinned kernel files are (default: full/kernel/<tag> under the
#                       omarkable folder on the reMarkable side, /var/lib/omarkable/kernel/<tag> in
#                       full mode); the host installer copies them there
#
# switch needs a decision about the reMarkable's automatic updates while they are on:
#   --auto-update off   switch them off (recommended; undo with: auto-update on)
#   --auto-update keep  leave them on (the next reMarkable update erases omarkable's slot)
#
# install backs up the inactive slot first (--backup keep, the default). --backup skip leaves the
# backup out when the slot holds a reMarkable release (checked read-only when the install runs): the
# reMarkable OS stays on the running slot and the uninstaller rebuilds the spare slot from it
# (uninstall --from running). Anything else in the slot is still backed up (docs/install-speed.md).
#
# A dry run writes nothing (the plan is held in memory). The switch dry run mounts the
# inactive slot read-only (ro,noload, no journal replay) to check what is installed there.
#
# prepare runs with --execute alone (it only writes under /home/root/omarkable/full/). The
# commands that write a partition or the boot selection are dry runs unless all three are given:
#   --execute                   do it
#   --plan-id ID                the PLAN_ID printed by the dry run of the same command;
#                               recomputed from a fresh inventory, any change refuses
#   --confirm "ERASE root_b"    typed by the user ("BOOT root_b" for switch, "RESTORE root_b"
#                               for restore and uninstall, "KERNEL root_b" for kernel set);
#                               --yes on the host never fills it in
# Environment equivalents: OMK_FULL_PLAN_ID, OMK_FULL_CONFIRM.
#
# What it never writes: the running stock slot (one exception the owner approved: the launcher's
# startup unit and its link, `launcher install --persist`, removed by uninstall), the eMMC boot partitions (bootloaders,
# persist, devconfig), the partition table, the data partition (p1), the swap partition
# (p4), the encrypted home partition (p5) as a block device, fuses or secure-boot state, the
# light-mode root (read only, as the source of the copy).
# What it writes, listed in the plan: files under /home/root/omarkable/full/ (stage, image,
# backups, state); the inactive root partition (install, restore); for `switch` only, the
# inactive slot's error counter, the swu_applied flag (boot_flow only if it is not already
# regular) and the eMMC PARTITION_CONFIG boot-partition-enable field, each read back and
# restored on failure.
#
# Exit codes: 0 done (or dry run printed), 2 usage, 3 refused by a check, 4 plan id
# mismatch, 5 confirmation missing or wrong, 6 a write or the check after it failed (the
# boot selection is rolled back; a half-written inactive slot is left for a new install).

set -eu

OMK_SELF_DIR=$(cd "$(dirname "$0")" && pwd -P)
if ! command -v omk_identify_slots >/dev/null 2>&1; then
  if [ -f "$OMK_SELF_DIR/lib/omk-slot.sh" ]; then
    # shellcheck source=full/lib/omk-slot.sh
    . "$OMK_SELF_DIR/lib/omk-slot.sh"
  else
    # the copy inside an omarkable slot: /usr/lib/omarkable/full/{install-full.sh,omk-slot.sh}
    # shellcheck source=full/lib/omk-slot.sh
    . "$OMK_SELF_DIR/omk-slot.sh"
  fi
fi
# The user data on the reMarkable's data partition (storage; docs/storage.md).
for _l in "$OMK_SELF_DIR/lib/omk-storage.sh" "$OMK_SELF_DIR/omk-storage.sh"; do
  # shellcheck source=full/lib/omk-storage.sh
  [ -f "$_l" ] && { . "$_l"; break; }
done

OMK_HOME=${OMK_HOME:-/home/root/omarkable}
case $OMK_HOME in
  /*/omarkable) ;;
  *) echo "refusing OMK_HOME=$OMK_HOME (must be an absolute path ending in /omarkable)" >&2; exit 2 ;;
esac
case $OMK_HOME in *..* | *//*) echo "refusing OMK_HOME=$OMK_HOME" >&2; exit 2 ;; esac

S=$OMK_FULL_SYSROOT                       # empty on a device; a fake tree in tests
OMK_LIGHT_ROOT=$OMK_HOME/root             # the light-mode Arch Linux ARM root (SPEC)
OMK_PAYLOAD=$OMK_HOME/payload
OMK_FULL_DIR=$OMK_HOME/full
OMK_STAGE=$OMK_FULL_DIR/stage
OMK_STAGE_ROOT=$OMK_STAGE/root
OMK_IMAGE=$OMK_STAGE/root.img
OMK_IMAGE_ENV=$OMK_STAGE/image.env
OMK_VERIFY_MNT=/run/omarkable-full/verify
OMK_RUN_DIR=$OMK_FULL_SYSROOT/run/omarkable-full   # /run/omarkable-full on a device
OMK_LOCK=$OMK_FULL_SYSROOT/run/omarkable-full.lock  # one write run at a time
OMK_COLLECT_VENDOR=$OMK_PAYLOAD/bridge/device/collect-vendor.sh
OMK_PANEL_BIN=$OMK_PAYLOAD/bridge/dist/aarch64/omarkable-panel
OMK_STOCK_BASES=$OMK_SELF_DIR/stock-bases.txt
OMK_OVERLAY=$OMK_SELF_DIR/overlay
OMK_SLIM_PATHS=$OMK_SELF_DIR/slim-paths.txt
OMK_SLIM_PKGS=$OMK_SELF_DIR/slim-packages.txt
OMK_KEEP=$OMK_SELF_DIR/keep.txt
# App directories kept on the data partition instead of the slot (lib/data-apps.txt; in a slot
# beside this script); prepare moves them out of the image into OMK_STAGE_APPS, and storage puts
# them in /home/omarkable/full-apps (docs/storage.md section 11).
OMK_DATA_APPS=$OMK_SELF_DIR/lib/data-apps.txt
[ -f "$OMK_DATA_APPS" ] || OMK_DATA_APPS=$OMK_SELF_DIR/data-apps.txt
OMK_STAGE_APPS=$OMK_STAGE/full-apps
OMK_STAGE_APPS_ENV=$OMK_STAGE/full-apps.env
# omarkable's own kernel: the pinned release of peconi/omarkable-kernel (tag, file names, sha256)
OMK_KERNEL_PIN=$OMK_SELF_DIR/kernel-pin.env
# The omarkable slot mounted read-write while `kernel set` changes it from the reMarkable side.
OMK_KERNEL_MNT=/run/omarkable-full/kernel
# verify_release: unmount the read-only look at a slot and take its empty mount point away again, so
# a run leaves nothing in /run/omarkable-full (seen on the tablet: an empty verify/ after uninstall).
# rmdir never removes a mount point that is still mounted or a folder that holds anything.
verify_release() {
  umount "$OMK_VERIFY_MNT" 2>/dev/null || umount -l "$OMK_VERIFY_MNT" 2>/dev/null || _vr=1
  rmdir "$OMK_VERIFY_MNT" 2>/dev/null || true
  [ -z "${_vr:-}" ] || { unset _vr; return 1; }
}
run_dirs_tidy() {   # the empty mount points of this run, then /run/omarkable-full when it is empty
  for _d in "$OMK_VERIFY_MNT" "$OMK_KERNEL_MNT" "${OMK_STORAGE_MNT:-}"; do [ -z "$_d" ] || rmdir "$_d" 2>/dev/null || true; done
  [ -n "$OMK_FULL_SYSROOT" ] || rmdir /run/omarkable-full 2>/dev/null || true
}
OMK_NM_DIR=/home/root/.config/NetworkManager/system-connections
# xochitl's settings: [General] AutoUpdate (absent = the factory default, on)
OMK_XOCHITL_CONF=/home/root/.config/remarkable/xochitl.conf
# Features of the stock root filesystem (dumpe2fs on 3.29.1.0), which the stock U-Boot reads.
OMK_EXT4_FEATURES=none,has_journal,ext_attr,resize_inode,dir_index,filetype,extent,64bit,flex_bg,sparse_super,large_file,huge_file,dir_nlink,extra_isize,metadata_csum
OMK_EXT4_FEATURE_LINE="has_journal ext_attr resize_inode dir_index filetype extent 64bit flex_bg sparse_super large_file huge_file dir_nlink extra_isize metadata_csum"
# Light-root paths never copied: runtime trees, machine identity, and the trees full mode takes
# from the stock slot instead. The slimming list (docs, caches, ...) is in slim-paths.txt.
OMK_EXCLUDES="/proc/* /sys/* /dev/* /run/* /tmp/* /mnt/* /boot/* /usr/lib/modules/* /usr/lib/firmware/* /usr/share/remarkable /usr/lib/omarkable/vendor /etc/machine-id /etc/fstab /etc/hostname /etc/ssh/ssh_host_*"
# Packages a booted system needs that a chroot does not; added to the stage copy only.
# bluez and bluez-utils: upstream Omarchy's Bluetooth set (bluetoothd, bluetoothctl for its
# omarchy-bluetooth and the bar's panel); light mode uses the reMarkable's own bluetoothd instead.
# bluez-tools: upstream's pairing agent (bt-agent, its user unit bt-agent.service; docs/bluetooth.md).
# pipewire ... pamixer: upstream's PipeWire audio set (apps/audio/install.sh OMK_AUDIO_PKGS), for
# Bluetooth headphones, the tablet's only sound output; 5.4 MB to download, 18 MB on the slot (measured).
OMK_FULL_PKGS="mmc-utils zram-generator iwd e2fsprogs bluez bluez-utils bluez-tools pipewire wireplumber pipewire-audio pipewire-pulse pipewire-alsa pamixer"
# Budget for the used space in the 4 GiB slot (operator, 2026-12-24: at most about 3.2 GB).
OMK_MAX_USED_BYTES=3200000000
# Inodes in the slot's filesystem: 128 Ki (32 MiB of tables) for a root of about 50,000 files;
# mke2fs's default for 4 GiB, 256 Ki, would spend 32 MiB more of the budget on empty tables.
OMK_INODES=131072
OMK_UPDATER_UNITS="swupdate.service swupdate.socket update-engine.service rm-apply-ota.service mdm-software-force-restart.service"
OMK_SLEEP_UNITS="sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target"
# getty@ (Arch enables getty@tty1) and autovt@ (logind's getty on a VT switch): no login prompt on any
# text console (VT), because every tablet keyboard also types into the active VT whenever sway does not
# hold it, and a getty resets its VT to text mode with the keyboard on as it starts: a PIN typed on the
# lock screen reached login on tty1 and landed in the journal as a login name (docs/full-mode.md,
# "Keyboards and the text consoles"). serial-getty@ (a serial cable) stays, as does SSH.
OMK_MASK_IN_FULL="sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target systemd-suspend.service systemd-hibernate.service systemd-hybrid-sleep.service systemd-suspend-then-hibernate.service systemd-hibernate-resume.service systemd-networkd-wait-online.service systemd-firstboot.service systemd-backlight@backlight:rm_frontlight.service getty@.service getty@tty1.service autovt@.service"
# Time zone when the reMarkable has none set (it ships Universal); the first-run wizard asks.
OMK_DEFAULT_ZONE=${OMK_DEFAULT_ZONE:-America/New_York}
OMK_MASK_GENERATORS="systemd-gpt-auto-generator systemd-hibernate-resume-generator"
# User units masked for every user (links of our own in /etc/systemd/user; upstream's unit files stay
# as they ship). None today.
OMK_USER_MASK_IN_FULL=""
# User units an earlier omarkable masked that are no longer masked: our mask link (to /dev/null) goes,
# an owner's own unit file of that name stays. xdg-document-portal needs FUSE (/dev/fuse), which
# reMarkable's kernel and omarkable's before omk6 lack; our drop-in in the overlay
# (etc/systemd/user/xdg-document-portal.service.d/omarkable-fuse.conf, ConditionPathExists=/dev/fuse)
# lets D-Bus start it where the running kernel has FUSE and skips it, with no failed unit, where it has
# none (docs/app-integration.md).
OMK_USER_UNMASK_IN_FULL="xdg-document-portal.service"
OMK_ENABLE_IN_FULL="omarkable-boot-ok.service omarkable-boot-deadline.timer omarkable-usb-gadget.service omarkable-session.service omarkable-storage.service omarkable-frontlight.service omarkable-marker.service omarkable-slumber.service systemd-networkd.service systemd-resolved.service systemd-timesyncd.service sshd.service iwd.service omarkable-bluetooth-hw.service bluetooth.service"

cmd=plan; execute=0; plan_id_given=${OMK_FULL_PLAN_ID:-}; confirm_given=${OMK_FULL_CONFIRM:-}; backup_arg=; auto_update_decision=
backup_choice=keep
uninstall_from=
from_image=
# A base image keeps this much of the slot budget free for what the tablet adds at install (the
# reMarkable kernel, modules, firmware, waveforms and display runtime, omarkable's kernel; measured
# on 3.29.1.0 at about 330 MiB together, plus room).
OMK_BASE_RESERVE_KB=460800
# Omarchy's packaging key (rootfs/bin/omarkable-pacman OMARCHY_KEY): its public half goes into a base
# image, so the tablet can trust it in the keyring it makes itself, offline.
OMK_OMARCHY_KEY=40DFB630FF42BCFFB047046CF0134EE680CAC571
OMK_BASE_KEY_FILE=usr/lib/omarkable/keys/omarchy-packaging.gpg
OMK_BASE_ENV_FILE=usr/lib/omarkable/full/base-image.env
OMK_BASE_CAPS_FILE=usr/lib/omarkable/full/base-caps.txt
OMK_BASE_MARK=var/lib/omarkable/base-image-build
kernel_opt=; kernel_action=; kernel_artifacts=; kernel_hook_tree=; kernel_flag=0; tree_kernel_expect=; ks_ready=0
usage() { sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; }
# `launcher ...`: the reMarkable-side launcher (Type Folio chord -> this script's switch), with its
# own plan, plan id, phrase and read-back in full/stock-launcher/ (docs/stock-launcher.md).
stock_launcher() {
  [ -f "$OMK_SELF_DIR/stock-launcher/install-launcher.sh" ] \
    || { echo "launcher: run it from the payload on the reMarkable side (sh /home/root/omarkable/payload/full/install-full.sh launcher ...)" >&2; exit 2; }
  exec sh "$OMK_SELF_DIR/stock-launcher/install-launcher.sh" "$@"
}
# The launcher's startup unit on the running reMarkable root (launcher install --persist). uninstall
# takes it off first, so a copy of that root (--from running) carries no omarkable file.
stock_launcher_startup() {   # prints present, absent or unknown (read-only)
  if [ -f "$OMK_SELF_DIR/stock-launcher/install-launcher.sh" ]; then
    sh "$OMK_SELF_DIR/stock-launcher/install-launcher.sh" _persist-state 2>/dev/null | sed -n '1p'
  elif [ -e "$OMK_FULL_SYSROOT/etc/systemd/system/omarkable-stock-launcher.service" ]; then echo unknown
  else echo absent; fi
}
stock_launcher_uninstall() { OMK_LAUNCHER_CALLER=install-full sh "$OMK_SELF_DIR/stock-launcher/install-launcher.sh" _uninstall; }
while [ $# -gt 0 ]; do
  case $1 in
    launcher) shift; stock_launcher "$@" ;;
    storage) cmd=storage
      case ${2:-} in remove) backup_arg=remove; shift ;; esac ;;
    plan | prepare | install | switch | status | uninstall | base-image) cmd=$1 ;;
    --from-image) [ $# -ge 2 ] || { usage >&2; exit 2; }; from_image=$2; shift
      case $from_image in /*) ;; *) echo "--from-image takes an absolute path" >&2; exit 2 ;; esac
      case $from_image in *..* | *[!A-Za-z0-9._/+-]*) echo "--from-image: refusing the path $from_image" >&2; exit 2 ;; esac ;;
    --from) [ $# -ge 2 ] || { usage >&2; exit 2; }; uninstall_from=$2; shift
      case $uninstall_from in running | backup) ;; *) echo "--from takes running or backup" >&2; exit 2 ;; esac ;;
    kernel) cmd=kernel; [ $# -ge 2 ] || { usage >&2; exit 2; }
      case $2 in
        status) kernel_action=status; shift ;;
        set) [ $# -ge 3 ] || { echo "kernel set takes stock, omarkable or omarkable-gpu" >&2; exit 2; }
          kernel_action='set'; kernel_opt=$3; shift 2
          case $kernel_opt in stock | omarkable | omarkable-gpu) ;; *) echo "kernel set takes stock, omarkable or omarkable-gpu" >&2; exit 2 ;; esac ;;
        *) echo "kernel takes status or set stock|omarkable|omarkable-gpu" >&2; exit 2 ;;
      esac ;;
    --backup) [ $# -ge 2 ] || { usage >&2; exit 2; }; backup_choice=$2; shift
      case $backup_choice in keep | skip) ;; *) echo "--backup takes keep or skip" >&2; exit 2 ;; esac ;;
    --kernel) [ $# -ge 2 ] || { usage >&2; exit 2; }; kernel_opt=$2; shift
      case $kernel_opt in stock | omarkable | omarkable-gpu) ;; *) echo "--kernel takes stock, omarkable or omarkable-gpu" >&2; exit 2 ;; esac
      kernel_flag=1 ;;
    --artifacts) [ $# -ge 2 ] || { usage >&2; exit 2; }; kernel_artifacts=$2; shift
      case $kernel_artifacts in /*) ;; *) echo "--artifacts takes an absolute path" >&2; exit 2 ;; esac ;;
    _print-filters | _rollback | _arm-watchdog | _install-exit | _auto-update-restore) cmd=$1 ;;   # test hooks only (below)
    _slot-check) cmd=$1; [ $# -ge 2 ] || { usage >&2; exit 2; }; kernel_hook_tree=$2; shift ;;   # test hook only
    _data-apps) cmd=$1; [ $# -ge 2 ] || { usage >&2; exit 2; }; kernel_hook_tree=$2; shift ;;   # test hook only
    _kernel-apply) cmd=$1; [ $# -ge 3 ] || { usage >&2; exit 2; }; kernel_hook_tree=$2; kernel_opt=$3; shift 2 ;;   # test hook only
    _auto-update-write) cmd=$1; [ $# -ge 2 ] || { usage >&2; exit 2; }; backup_arg=$2; shift ;;
    _wifi) cmd=$1; [ $# -ge 2 ] || { usage >&2; exit 2; }; backup_arg=$2; shift ;;   # test hook only
    _rm-prefs) cmd=$1; [ $# -ge 2 ] || { usage >&2; exit 2; }; backup_arg=$2; shift ;;   # test hook only
    restore) cmd=restore; [ $# -ge 2 ] || { usage >&2; exit 2; }; backup_arg=$2; shift ;;
    auto-update) cmd=auto-update; [ $# -ge 2 ] || { usage >&2; exit 2; }; backup_arg=$2; shift
      case $backup_arg in on | off | restore) ;; *) usage >&2; exit 2 ;; esac ;;
    --auto-update) [ $# -ge 2 ] || { usage >&2; exit 2; }; auto_update_decision=$2; shift
      case $auto_update_decision in off | keep) ;; *) echo "--auto-update takes off or keep" >&2; exit 2 ;; esac ;;
    --execute) execute=1 ;;
    --plan-id) [ $# -ge 2 ] || { usage >&2; exit 2; }; plan_id_given=$2; shift ;;
    --confirm) [ $# -ge 2 ] || { usage >&2; exit 2; }; confirm_given=$2; shift ;;
    -h | --help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
if [ "$execute" = 1 ] && [ -n "$S" ]; then
  echo "refused: --execute with the OMK_FULL_SYSROOT test hook set" >&2; exit 2
fi
if [ "$kernel_flag" = 1 ]; then
  case $cmd in
    plan | prepare | install) ;;
    *) echo "--kernel goes with prepare, plan and install; to change the kernel of an installed slot: $0 kernel set stock|omarkable|omarkable-gpu" >&2; exit 2 ;;
  esac
fi
# prepare builds the stock kernel unless told otherwise; install takes what the image holds.
[ -n "$from_image" ] && [ "$cmd" != prepare ] && { echo "--from-image goes with prepare" >&2; exit 2; }
[ "$cmd" = prepare ] && [ -z "$kernel_opt" ] && kernel_opt=omarkable
# Tests may point at their own pins and budget; only together with the sysroot hook.
if [ -n "$S" ]; then
  OMK_STOCK_BASES=${OMK_FULL_TEST_STOCK_BASES:-$OMK_STOCK_BASES}
  OMK_MAX_USED_BYTES=${OMK_FULL_TEST_MAX_USED_BYTES:-$OMK_MAX_USED_BYTES}
  OMK_KERNEL_PIN=${OMK_FULL_TEST_KERNEL_PIN:-$OMK_KERNEL_PIN}
  OMK_NM_DIR=$S$OMK_NM_DIR
  OMK_XOCHITL_CONF=$S$OMK_XOCHITL_CONF
fi
case $cmd in
  _*) [ -n "$S" ] && [ "$(cd "$S" 2>/dev/null && pwd -P)" != / ] && [ -f "$S/fake-partition-config" ] \
        || { echo "refused: $cmd is a test hook (needs OMK_FULL_SYSROOT pointing at a fake tree)" >&2; exit 2; } ;;
esac
[ "$cmd" = plan ] && cmd=install
# storage in full mode itself: omarkable-storage setup (the same layout, with the running system's paths)
if [ "$cmd" = storage ] && [ -z "$S" ] && grep -q '^ID=omarkable' /etc/os-release 2>/dev/null; then
  [ "$backup_arg" = remove ] && { echo "storage remove runs on the reMarkable side (the data is in use here)" >&2; exit 2; }
  set -- setup
  [ "$execute" = 1 ] && set -- "$@" --execute
  [ -n "$plan_id_given" ] && set -- "$@" --plan-id "$plan_id_given"
  [ -n "$confirm_given" ] && set -- "$@" --confirm "$confirm_given"
  exec /usr/bin/omarkable-storage "$@"
fi

blockers=
# A blocker is printed into the plan (so the plan carries it) and remembered here.
block() { echo "BLOCKED: $*"; blockers="${blockers}  - $*
"; }
have() { command -v "$1" >/dev/null 2>&1; }
# SHA-256 of a stream. The whole-slot hashes (4 GiB a pass, five passes in an install) dominated
# the install: the stock sha256sum is BusyBox's, about 48 MB/s on the A53 cores (95 s a pass), while
# the stock openssl uses the cores' SHA-2 instructions, about 280 MB/s through a pipe, faster than
# the eMMC reads (measured 2026-12-27, docs/install-speed.md). openssl is used only when its answer for
# "abc" (the FIPS 180-2 test vector) is right, so a missing or different openssl falls back to
# sha256sum before the stream is read; a failure part way leaves the output empty, which every caller
# treats as a mismatch. The choice is made once per run (OMK_SHA_TOOL, set below), not per file.
sha_tool() {
  if [ "$(printf abc | openssl dgst -sha256 -r 2>/dev/null | cut -d' ' -f1)" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ]; then
    echo openssl
  else
    echo sha256sum
  fi
}
sha_stream() {
  if [ "${OMK_SHA_TOOL:-$(sha_tool)}" = openssl ]; then
    openssl dgst -sha256 -r | cut -d' ' -f1
  else
    sha256sum | cut -d' ' -f1
  fi
}
sha_of() {   # file -> its sha256; empty for a missing file or a folder
  if [ -f "$1" ] && [ -r "$1" ]; then sha_stream < "$1" 2>/dev/null; fi
}
# The backup's compressor: GNU gzip from the light-mode root when it is there, about 4 times the
# stock BusyBox gzip on the A53 (16.9 against 4.1 MB/s on program files, 125 against 54 MB/s on a
# slot's empty blocks, measured 2026-12-27), run with chroot, which a filter from stdin to stdout
# needs nothing mounted for; otherwise the stock gzip. The format is gzip either way, and the backup
# is checked with the stock gunzip, the tool a restore uses.
gzip_fast() {
  if [ -x "$OMK_LIGHT_ROOT/usr/bin/gzip" ] && chroot "$OMK_LIGHT_ROOT" /usr/bin/gzip --version >/dev/null 2>&1; then
    chroot "$OMK_LIGHT_ROOT" /usr/bin/gzip -1 -c
  else
    gzip -1 -c
  fi
}
OMK_SHA_TOOL=$(sha_tool)
lp() { omk_lp_get "$1" 2>/dev/null || echo "?"; }
# An Arch Linux ARM root: ID=archarm, or a derivative that says ID_LIKE=arch (the Omarchy
# integration sets ID=omarchy, ID_LIKE=arch in /etc/os-release).
is_arch_root() {
  awk -F= '$1 == "ID" || $1 == "ID_LIKE" { gsub(/"/, "", $2); n = split($2, w, " "); for (i = 1; i <= n; i++) if (w[i] == "archarm" || w[i] == "arch") ok = 1 }
           END { exit ok ? 0 : 1 }' "$1/etc/os-release" 2>/dev/null
}
env_get() { sed -n "s/^$2=//p" "$1" 2>/dev/null | sed -n '1p'; }   # file key
# Size in bytes. The stock BusyBox wc cannot count a 4 GiB file (prints nothing); stat can.
file_size() { stat -L -c %s "$1" 2>/dev/null || wc -c < "$1" 2>/dev/null | tr -d ' '; }

# ---------------------------------------------------------------- read-only inventory
# Prints the inventory lines that go into the plan id (stable values only) and fills
# $blockers. Never writes.
inventory_common() {
  model=$(tr -d '\000' < "$S/proc/device-tree/model" 2>/dev/null || echo "?")
  echo "device_model=$model"
  [ "$model" = "reMarkable Ferrari" ] || block "not a reMarkable Paper Pro (model: $model)"

  os_name=$(sed -n 's/^NAME=//p' "$S/etc/os-release" | tr -d '"')
  os_version=$(sed -n 's/^IMG_VERSION=//p' "$S/etc/os-release" | tr -d '"')
  kernel=$(omk_read "$S/proc/sys/kernel/osrelease" 2>/dev/null || echo "?")
  echo "stock_os=$os_name $os_version"
  echo "kernel_release=$kernel"
  [ "$os_name" = "Codex Linux" ] || block "not running the stock reMarkable OS (NAME=$os_name); run from stock"

  fit_sha=$(sha_of "$S/boot/fitImage"); qsg_sha=$(sha_of "$S/usr/lib/plugins/scenegraph/libqsgepaper.so")
  echo "stock_fitimage_sha256=$fit_sha"
  echo "stock_libqsgepaper_sha256=$qsg_sha"
  if ! awk -v o="$os_version" -v k="$kernel" -v f="$fit_sha" -v q="$qsg_sha" \
      '!/^#/ && NF >= 4 && $1 == o && $2 == k && $3 == f && $4 == q { ok = 1 } END { exit ok ? 0 : 1 }' "$OMK_STOCK_BASES"; then
    block "stock OS $os_version (kernel $kernel) is not a supported base in full/stock-bases.txt, or its fitImage or libqsgepaper differs"
  fi

    [ "$os_version" != "3.30.0.121" ] || echo "WARNING: 3.30.0.121 is experimental; a full-mode attempt returned to stock without boot acknowledgment. Cause unknown; display is unverified."

  secboot=$(lp secboot)
  echo "secboot=$secboot"
  [ "$secboot" = unlocked ] || block "Developer Mode is not on (secboot=$secboot)"

  if omk_identify_slots; then
    echo "running_slot=$OMK_RUN_SLOT (/dev/$OMK_RUN_DEV)"
    echo "target_slot=$OMK_TGT_SLOT (/dev/$OMK_TGT_DEV)"
    slot_bytes=$(( $(omk_read "$S/sys/class/block/$OMK_TGT_DEV/size") * 512 ))
    echo "target_slot_bytes=$slot_bytes"
    # ferrari's root slots are 4 GiB each; anything far off means a GPT we do not know.
    if [ "$slot_bytes" -lt 3758096384 ] || [ "$slot_bytes" -gt 4831838208 ]; then
      block "the inactive slot is $slot_bytes bytes; a Paper Pro root slot is 4 GiB"
    fi
  else
    block "the inactive slot could not be identified with certainty (see messages above)"
    slot_bytes=0
  fi

  for k in roota_errcnt rootb_errcnt swu_status swu_applied; do
    v=$(lp "$k"); echo "$k=$v"
    [ "$v" = 0 ] || block "$k is $v, expected 0 (a pending update, an unacknowledged start or a fallback; after reading the logs of a failed omarkable start, clear it with: echo 0 > /sys/devices/platform/lpgpr/$k)"
  done
  bf=$(lp boot_flow); echo "boot_flow=$bf"
  [ "$bf" = regular ] || block "boot_flow is $bf, expected regular"

  if awk '$5 == "/" { split($6, o, ","); for (i in o) if (o[i] == "ro") ro = 1 } END { exit ro ? 0 : 1 }' "$S/proc/self/mountinfo"; then
    echo "stock_root_mounted=ro"
  else
    block "the stock root is mounted read-write; reboot to get the normal read-only stock root"
  fi

  bat=$(cat "$S/sys/class/power_supply/max1726x_battery/capacity" 2>/dev/null || echo 0)
  batst=$(cat "$S/sys/class/power_supply/max1726x_battery/status" 2>/dev/null || echo unknown)
  if [ "$bat" -ge 50 ] 2>/dev/null || [ "$batst" = Charging ] || [ "$batst" = Full ]; then
    echo "battery_ok=yes"
  else
    block "battery at $bat% and not charging; charge to 50% or plug in"
  fi

  for t in mmc sha256sum dd mount umount systemctl sync chroot stat; do
    have "$t" || block "missing tool on the stock OS: $t"
  done
}

# prepare --from-image: a base image and its record (the host writes FILE.env from the signed index)
inventory_prepare_image() {
  for t in tar gunzip mke2fs e2fsck dumpe2fs du df chroot; do have "$t" || block "missing tool on the stock OS: $t"; done
  if [ -f "$from_image" ] && [ -f "$from_image.env" ]; then
    echo "base_image=$from_image"
    echo "base_version=$(base_env version) base_channel=$(base_env channel)"
    echo "base_sha256=$(base_env sha256) base_size=$(base_env size)"
    is_sha "$(base_env sha256)" || block "$from_image.env has no valid sha256"
    _tested=$(base_env tested_remarkable_os)
    case " $_tested " in
      *" $os_version "*) echo "base_tested_on=$os_version" ;;
      *) if [ "$(base_env allow_untested)" = 1 ]; then echo "base_tested_on=not $os_version (allowed: --allow-untested-os)"
         else block "the base image was not tested on reMarkable OS $os_version (tested: ${_tested:-none})"; fi ;;
    esac
    _need=$(( $(base_env tree_kib 2>/dev/null || echo 0) * 2 + 1048576 ))
    free_kb=$(df -Pk "$S/home" 2>/dev/null | awk 'NR == 2 { print $4 }')
    if [ -n "$free_kb" ] && [ "$free_kb" -gt "$_need" ]; then echo "home_space_for_stage=ok"; else block "not enough free space on /home for the unpacked base image and the slot image"; fi
  else
    block "no base image at $from_image with its record $from_image.env (the host installer downloads both)"
  fi
  [ -f "$OMK_COLLECT_VENDOR" ] || block "the bridge's collect-vendor.sh is missing at $OMK_COLLECT_VENDOR (payload: bridge/device)"
  echo "kernel=$kernel_opt"
  is_omk_kernel "$kernel_opt" && kernel_pin_inventory "$kernel"
  tree_kernel_expect=$kernel_opt
  [ -d "$S/usr/share/remarkable" ] || block "the stock waveforms /usr/share/remarkable are missing"
  [ -s "$S/home/root/.ssh/authorized_keys" ] || block "no /home/root/.ssh/authorized_keys; full mode accepts only key logins"
  return 0
}

inventory_prepare() {
  [ -n "$from_image" ] && { inventory_prepare_image; return 0; }
  for t in rsync mke2fs e2fsck dumpe2fs du df; do
    have "$t" || block "missing tool on the stock OS: $t"
  done
  if have rsync && ! rsync --version 2>/dev/null | grep -q xattrs; then
    block "the stock rsync has no xattr support; file capabilities would be lost"
  fi
  if [ -x "$OMK_LIGHT_ROOT/usr/lib/systemd/systemd" ] && is_arch_root "$OMK_LIGHT_ROOT"; then
    echo "light_root=$OMK_LIGHT_ROOT"
  else
    block "no light-mode Arch Linux ARM root at $OMK_LIGHT_ROOT; install and test light mode first"
  fi
  [ -e "$OMK_LIGHT_ROOT/var/lib/pacman/db.lck" ] && block "pacman is running in the light-mode root ($OMK_LIGHT_ROOT/var/lib/pacman/db.lck); wait for it to finish"
  if awk -v r="$OMK_LIGHT_ROOT" 'index($5, r "/") == 1 || $5 == r { found = 1 } END { exit found ? 0 : 1 }' "$S/proc/self/mountinfo"; then
    echo "light_root_note=a light-mode session or chroot shell is running; the copy skips its mounts, but stop it (omarkable stop) before the final prepare so no file changes during the copy"
  fi
  [ -d "$OMK_OVERLAY" ] || block "payload is incomplete: $OMK_OVERLAY is missing"
  if [ -f "$OMK_SLIM_PATHS" ] && [ -f "$OMK_SLIM_PKGS" ] && [ -f "$OMK_KEEP" ]; then
    keep_check_light
  else
    block "payload is incomplete: slim-paths.txt, slim-packages.txt or keep.txt is missing"
  fi
  [ -f "$OMK_COLLECT_VENDOR" ] || block "the bridge's collect-vendor.sh is missing at $OMK_COLLECT_VENDOR (payload: bridge/device)"
  [ -f "$OMK_PANEL_BIN" ] || block "the panel bridge binary is missing at $OMK_PANEL_BIN (payload: bridge/dist)"
  echo "kernel=$kernel_opt"
  is_omk_kernel "$kernel_opt" && kernel_pin_inventory "$kernel"
  tree_kernel_expect=$kernel_opt
  [ -d "$S/usr/share/remarkable" ] || block "the stock waveforms /usr/share/remarkable are missing"
  [ -s "$S/home/root/.ssh/authorized_keys" ] || block "no /home/root/.ssh/authorized_keys; full mode accepts only key logins"
  if [ -d "$OMK_LIGHT_ROOT" ]; then
    light_kb=$(du -sxk "$OMK_LIGHT_ROOT" 2>/dev/null | cut -f1)
    echo "light_root_kib=$light_kb"
    free_kb=$(df -Pk "$S/home" 2>/dev/null | awk 'NR == 2 { print $4 }')
    # The stage (at most the light root) plus the image (its used blocks) plus 1 GiB.
    if [ -n "$free_kb" ] && [ "$free_kb" -gt $((2 * light_kb + 1048576)) ]; then
      echo "home_space_for_stage=ok"
    else
      block "not enough free space on /home for the stage and the image (needs twice the light root plus 1 GiB)"
    fi
  fi
}

inventory_install() {
  for t in gzip gunzip e2fsck; do have "$t" || block "missing tool on the stock OS: $t"; done
  if [ -f "$OMK_IMAGE" ] && [ -f "$OMK_IMAGE_ENV" ]; then
    img_sha=$(env_get "$OMK_IMAGE_ENV" image_sha256)
    img_bytes=$(env_get "$OMK_IMAGE_ENV" image_bytes)
    echo "image=$OMK_IMAGE"
    echo "image_sha256=$img_sha"
    echo "image_built_utc=$(env_get "$OMK_IMAGE_ENV" built_utc)"
    echo "image_used_bytes=$(env_get "$OMK_IMAGE_ENV" used_bytes)"
    [ -n "$img_sha" ] || block "$OMK_IMAGE_ENV has no image_sha256; run prepare again"
    real_bytes=$(file_size "$OMK_IMAGE")
    [ "$real_bytes" = "$img_bytes" ] || block "the image size ($real_bytes) is not the one prepare recorded ($img_bytes); run prepare again"
    [ "$img_bytes" = "${slot_bytes:-0}" ] || block "the image ($img_bytes bytes) is not exactly the size of the inactive slot (${slot_bytes:-0} bytes)"
    [ "$(env_get "$OMK_IMAGE_ENV" fitimage_sha256)" = "$fit_sha" ] && [ "$(env_get "$OMK_IMAGE_ENV" stock_os)" = "$os_version" ] \
      || block "the image was prepared from another stock release; run prepare again"
    [ "$(env_get "$OMK_IMAGE_ENV" target_slot)" = "${OMK_TGT_SLOT:-}" ] || block "the image was prepared for another slot; run prepare again"
    # The kernel inside the image (an image from before the kernel choice holds the stock kernel).
    img_kernel=$(env_get "$OMK_IMAGE_ENV" kernel); [ -n "$img_kernel" ] || img_kernel=stock
    echo "image_kernel=$img_kernel $(env_get "$OMK_IMAGE_ENV" kernel_release) (fitImage sha256 $(env_get "$OMK_IMAGE_ENV" kernel_fitimage_sha256))"
    if [ "$kernel_flag" = 1 ] && [ "$kernel_opt" != "$img_kernel" ]; then
      block "the image holds the $img_kernel kernel, not $kernel_opt; build it again: $0 prepare --kernel $kernel_opt --execute"
    fi
    tree_kernel_expect=$img_kernel
  else
    block "no prepared image ($OMK_IMAGE and $OMK_IMAGE_ENV); run: $0 prepare --execute"
  fi
  free_kb=$(df -Pk "$S/home" 2>/dev/null | awk 'NR == 2 { print $4 }')
  if [ -n "$free_kb" ] && [ "${slot_bytes:-0}" -gt 0 ] && [ "$free_kb" -gt $((slot_bytes / 1024 + 1048576)) ]; then
    echo "home_space_for_backup=ok"
  else
    block "not enough free space on /home for a full backup of the inactive slot (needs slot size + 1 GiB)"
  fi
  [ -f "$OMK_FULL_DIR/state/installing-root_${OMK_TGT_SLOT:-x}.env" ] && echo "previous_install=interrupted (the slot holds a partial write of ours; it is rewritten, and not backed up again)"
  # What the slot holds now (read-only, ro,noload): the host asks about the backup from this.
  [ -n "${OMK_TGT_DEV:-}" ] && echo "target_holds=$(target_os)"
  echo "backup_choice=$backup_choice"
  return 0
}

# What the inactive slot holds now (stable, read-only), so the plan id changes if it does.
target_description() {
  [ -n "${OMK_TGT_DEV:-}" ] || return 0
  if have dumpe2fs && dumpe2fs -h "$S/dev/$OMK_TGT_DEV" >/dev/null 2>&1; then
    dumpe2fs -h "$S/dev/$OMK_TGT_DEV" 2>/dev/null | sed -n -e 's/^Filesystem created: *\(.*\)/target_fs_created=\1/p' \
      -e 's/^Filesystem volume name: *\(.*\)/target_fs_label=\1/p' -e 's/^Last write time: *\(.*\)/target_fs_last_write=\1/p'
  else
    echo "target_fs=none or unreadable"
  fi
  for f in "$OMK_FULL_DIR/state/installed-root_$OMK_TGT_SLOT.env" "$OMK_FULL_DIR/state/installing-root_$OMK_TGT_SLOT.env"; do
    [ -f "$f" ] && echo "marker_$(basename "$f" .env)=$(sha_of "$f")"
  done
  return 0
}

# Next free backup name: deterministic from what is already there, never overwritten.
backup_path() {
  n=1
  while [ -e "$OMK_FULL_DIR/backup/root_$OMK_TGT_SLOT-$n.img.gz" ]; do n=$((n + 1)); done
  echo "$OMK_FULL_DIR/backup/root_$OMK_TGT_SLOT-$n.img.gz"
}

# ---------------------------------------------------------------- prepare helpers
# The stage is rebuilt from the light root on every prepare (rsync --delete), so a second run
# gives the same result and picks up what changed in light mode.

# ---- the keep list (keep.txt): what the slot copy must have
keep_entries() { sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$OMK_KEEP" | awk 'NF { print }'; }
pkg_in() {   # root name: is the pacman package installed in that root
  ls -d "$1/var/lib/pacman/local/$2"-[0-9]* >/dev/null 2>&1
}
# A base image built with --proprietary leave-out (tools/image/build.sh) lacks the packages its
# image-left-out.txt names (not under a free license; omarkable-left-out installs them on the tablet
# after the first start), so the keep list does not require them in that root or tree.
left_out() {   # root name
  [ -f "$1/var/lib/omarkable/image-left-out.txt" ] || return 1
  sed 's/#.*//' "$1/var/lib/omarkable/image-left-out.txt" | awk -v n="$2" '$1 == "package" && $2 == n { f = 1 } END { exit !f }'
}
slim_listed() { sed 's/#.*//' "$OMK_SLIM_PKGS" | awk 'NF { sub(/^\?/, "", $1); print $1 }' | grep -qx -- "$1"; }
keep_light_msgs() {   # one line per problem with the keep list against the light root
  keep_entries | while IFS= read -r k; do
    case $k in
      'path? '*) ;;
      'path '*) [ -e "$OMK_LIGHT_ROOT${k#path }" ] || echo "keep.txt requires ${k#path }, the light root does not have it" ;;
      '?'*) slim_listed "${k#?}" && echo "${k#?} is in keep.txt and in slim-packages.txt" ;;
      *) pkg_in "$OMK_LIGHT_ROOT" "$k" || left_out "$OMK_LIGHT_ROOT" "$k" || echo "keep.txt requires the package $k, the light root does not have it"
         slim_listed "$k" && echo "$k is in keep.txt and in slim-packages.txt" ;;
    esac
  done
  return 0
}
keep_check_light() {   # inventory: required entries present in the light root, no conflicts
  _msgs=$(keep_light_msgs) || true
  if [ -n "$_msgs" ]; then
    while IFS= read -r m; do block "$m"; done <<EOF
$_msgs
EOF
  fi
  return 0
}
keep_check_tree() {   # tree: every kept entry the light root has is in the tree
  keep_entries | while IFS= read -r k; do
    case $k in
      'path? '*) p=${k#path? }; if [ -e "$OMK_LIGHT_ROOT$p" ] && [ ! -e "$1$p" ]; then echo "kept path $p is missing in $1" >&2; exit 1; fi ;;
      'path '*) p=${k#path }; [ -e "$1$p" ] || { echo "kept path $p is missing in $1" >&2; exit 1; } ;;
      '?'*) n=${k#?}; if pkg_in "$OMK_LIGHT_ROOT" "$n" && ! pkg_in "$1" "$n"; then echo "kept package $n is missing in $1" >&2; exit 1; fi ;;
      *) pkg_in "$1" "$k" || left_out "$1" "$k" || { echo "kept package $k is missing in $1" >&2; exit 1; } ;;
    esac
  done
}
keep_summary() {   # one line: the kept entries present in the light root
  keep_entries | while IFS= read -r k; do
    case $k in
      'path? '*) [ -e "$OMK_LIGHT_ROOT${k#path? }" ] && printf '%s ' "${k#path? }" ;;
      'path '*) printf '%s ' "${k#path }" ;;
      '?'*) pkg_in "$OMK_LIGHT_ROOT" "${k#?}" && printf '%s ' "${k#?}" ;;
      *) printf '%s ' "$k" ;;
    esac
  done || true
  echo
}

stage_guard() {   # every rm or --delete below is built from $OMK_STAGE_ROOT; refuse anything odd
  case $OMK_STAGE_ROOT in "$OMK_HOME"/full/stage/root) ;; *) echo "refusing stage path $OMK_STAGE_ROOT" >&2; return 1 ;; esac
  if awk -v r="$OMK_STAGE_ROOT" 'index($5, r "/") == 1 || $5 == r { f = 1 } END { exit f ? 0 : 1 }' /proc/self/mountinfo; then
    echo "something is still mounted inside $OMK_STAGE_ROOT" >&2; return 1
  fi
}

rsync_filters() {   # one rsync filter argument per line; patterns stay literal (no globbing here)
  (
    set -f
    for e in $OMK_EXCLUDES; do echo "--exclude=$e"; done
    sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$OMK_SLIM_PATHS" | awk 'NF { print }' | while IFS= read -r l; do
      case $l in '+ '*) echo "--include=${l#+ }" ;; *) echo "--exclude=$l" ;; esac
    done
  )
}

do_stage_copy() {
  stage_guard || return 1
  mkdir -p "$OMK_STAGE_ROOT"
  # The filter list is built from our own files; no element contains whitespace. Globbing is
  # off while it is split into words, so /tmp/* stays a pattern for rsync and never becomes the
  # stock OS's /tmp entries.
  set -f
  # shellcheck disable=SC2046
  rsync -aHAX --numeric-ids --one-file-system --delete --delete-excluded $(rsync_filters) "$OMK_LIGHT_ROOT/" "$OMK_STAGE_ROOT/"
  rc=$?
  set +f
  # 24: files vanished during the copy (something changed the light root meanwhile); the copy
  # is complete for what exists. Said loudly, because the final prepare should see a quiet root.
  [ "$rc" = 24 ] && { echo "warning: files vanished from the light root during the copy; run prepare again once nothing changes it" >&2; rc=0; }
  return "$rc"
}

stage_mounts() { awk -v r="$OMK_STAGE_ROOT" 'index($5, r "/") == 1 || $5 == r { print $5 }' /proc/self/mountinfo | sort -r; }
# stage_mount gives the chroot a plain copy of this system's resolv.conf (pacman needs names); the
# slot itself always resolves through systemd-resolved's stub (do_system_config_base). Put the link
# back at every unmount: a step that runs after the system config (do_keyring, on an install from a
# base image) otherwise shipped the copy, and every network but the install's own then failed for
# programs that read the file (rmapi off the owner's home Wi-Fi, 2026-12-29).
stage_resolv_link() { # ROOT
  [ -d "$1/etc" ] && [ "$1" != / ] || return 0
  [ -L "$1/etc/resolv.conf" ] && return 0
  # a new link under a temp name, then a rename over the copy: never a moment without the file
  ln -sfn ../run/systemd/resolve/stub-resolv.conf "$1/etc/.resolv.conf.omk" &&
    mv -f "$1/etc/.resolv.conf.omk" "$1/etc/resolv.conf"
}
stage_umount() {
  if [ -d "$OMK_STAGE_ROOT/etc/pacman.d/gnupg" ] && [ -n "$(stage_mounts)" ]; then
    chroot "$OMK_STAGE_ROOT" /usr/bin/gpgconf --homedir /etc/pacman.d/gnupg --kill all >/dev/null 2>&1 || true
  fi
  for p in /proc/[0-9]*; do
    [ "$(readlink "$p/root" 2>/dev/null)" = "$OMK_STAGE_ROOT" ] && kill -KILL "${p#/proc/}" 2>/dev/null
  done
  for m in $(stage_mounts) $(stage_mounts); do umount "$m" 2>/dev/null || umount -l "$m" 2>/dev/null || true; done
  [ -z "$(stage_mounts)" ] || { echo "could not unmount everything under $OMK_STAGE_ROOT" >&2; return 1; }
  stage_resolv_link "$OMK_STAGE_ROOT"
}
stage_mount() {
  stage_guard || return 1
  mount --bind "$OMK_STAGE_ROOT" "$OMK_STAGE_ROOT" && mount --make-private "$OMK_STAGE_ROOT" || return 1
  mount -t proc proc "$OMK_STAGE_ROOT/proc" -o nosuid,nodev,noexec || return 1
  mount -t sysfs sysfs "$OMK_STAGE_ROOT/sys" -o nosuid,nodev,noexec || return 1
  mount -t devtmpfs devtmpfs "$OMK_STAGE_ROOT/dev" -o mode=0755,nosuid || return 1
  mkdir -p "$OMK_STAGE_ROOT/dev/pts" && mount -t devpts devpts "$OMK_STAGE_ROOT/dev/pts" -o nosuid,noexec,gid=5,mode=0620,ptmxmode=0666 || return 1
  mount -t tmpfs run "$OMK_STAGE_ROOT/run" -o nosuid,nodev,mode=0755,size=64m || return 1
  rm -f "$OMK_STAGE_ROOT/etc/resolv.conf" && cp /etc/resolv.conf "$OMK_STAGE_ROOT/etc/resolv.conf"
}
in_stage() { chroot "$OMK_STAGE_ROOT" /usr/bin/env -i HOME=/root LANG=C.UTF-8 PATH=/usr/bin:/usr/sbin "$@"; }
pkg_installed() { pkg_in "$OMK_STAGE_ROOT" "$1"; }

# Bytes the slot will hold besides the stage's packages: the stock pieces copied later and the
# display runtime (about 60 MB). The filesystem's own metadata is left out of the estimate: du on
# the stage overcounts by about as much as the slot's inode tables and journal add (measured:
# a 2983 MiB stage became an image with 2924 MiB used). The image check is the exact gate.
slot_extra_kb() {
  # a base image (build host): the reserve for what the tablet adds, never the build host's own /boot
  [ "$cmd" = base-image ] && { echo "$OMK_BASE_RESERVE_KB"; return 0; }
  st=$(du -sk /boot "/lib/modules/$kernel" /lib/firmware /usr/share/remarkable 2>/dev/null | awk '{ s += $1 } END { print s + 0 }')
  echo $((st + 61440 + $(kernel_extra_kb)))
}
# omarkable's kernel adds a second fitImage (the stock one stays as fitImage.stock) and its modules.
kernel_extra_kb() {
  is_omk_kernel "$kernel_opt" || { echo 0; return 0; }
  _mb=$(gunzip -c "$(kernel_artifacts_dir)/$(pin OMK_KERNEL_MODULES)" 2>/dev/null | wc -c | tr -d ' ')
  echo $(( ($(pin "$(fit_key "$kernel_opt")_BYTES") + ${_mb:-0}) / 1024 + 1024 ))
}
stage_fits() { [ $(( ($(du -sxk "$OMK_STAGE_ROOT" | cut -f1) + $(slot_extra_kb)) * 1024 )) -le "$OMK_MAX_USED_BYTES" ]; }

remove_pkg() {   # name: pacman -Rns in the stage, the result recorded
  if ! pkg_installed "$1"; then echo "$1 removed (with a package above)" >> "$OMK_STAGE/packages-removed.txt"; return 0; fi
  if in_stage pacman -Rns --noconfirm "$1" > "$OMK_STAGE/pacman-remove-$1.log" 2>&1; then
    echo "$1 removed$2: $(sed -n 's/^Packages ([0-9]*) //p' "$OMK_STAGE/pacman-remove-$1.log" | sed -n '1p')" >> "$OMK_STAGE/packages-removed.txt"
  else echo "$1 kept (other installed packages need it; see $OMK_STAGE/pacman-remove-$1.log)" >> "$OMK_STAGE/packages-removed.txt"; fi
}

do_stage_packages() {   # add OMK_FULL_PKGS, remove the slim packages, in a chroot of the stage
  missing=
  for p in $OMK_FULL_PKGS; do pkg_installed "$p" || missing="$missing $p"; done
  # Plain names always go; "?NAME" goes only while the slot would still be over the budget,
  # in the order listed.
  slim=$(sed 's/#.*//' "$OMK_SLIM_PKGS" | awk 'NF && $1 !~ /^\?/ { print $1 }')
  slim2=$(sed 's/#.*//' "$OMK_SLIM_PKGS" | awk '$1 ~ /^\?/ { sub(/^\?/, "", $1); print $1 }')
  remove=
  for p in $slim; do pkg_installed "$p" && remove="$remove $p"; done
  : > "$OMK_STAGE/packages-removed.txt"
  stage_mount || { stage_umount; return 1; }
  rc=0
  if [ -n "$missing" ]; then
    # shellcheck disable=SC2086
    in_stage pacman -S --needed --noconfirm $missing || in_stage pacman -Sy --needed --noconfirm $missing || rc=1
  fi
  if [ "$rc" = 0 ]; then
    for p in $remove; do remove_pkg "$p" ""; done
    rm -rf "$OMK_STAGE_ROOT/var/cache/pacman/pkg/"*
    for p in $slim2; do
      stage_fits && break
      pkg_installed "$p" || continue
      remove_pkg "$p" " (only because the slot was over the budget)"
      rm -rf "$OMK_STAGE_ROOT/var/cache/pacman/pkg/"*
    done
  fi
  rm -rf "$OMK_STAGE_ROOT/var/cache/pacman/pkg/"*
  stage_umount || rc=1
  return "$rc"
}

# The apps of data-apps.txt (Brave, 1Password, Codex, Claude Code, the compiler, ...) go to the data
# partition, not the image: moved (same filesystem) into $OMK_STAGE_APPS at the same path, an empty
# directory (or an empty file) left as the mount point, and each one recorded with its file count,
# bytes and sum, which storage compares after its copy. Rebuilt from scratch on every prepare.
do_data_apps() {   # tree
  t=$1
  case $OMK_STAGE_APPS in "$OMK_HOME"/full/stage/full-apps) ;; *) echo "refusing app directory path $OMK_STAGE_APPS" >&2; return 1 ;; esac
  rm -rf "$OMK_STAGE_APPS" "$OMK_STAGE_APPS_ENV" "$OMK_STAGE_APPS_ENV.partial" && mkdir -p "$OMK_STAGE_APPS" || return 1
  : > "$OMK_STAGE_APPS_ENV.partial" || return 1
  omk_data_apps_list "$OMK_DATA_APPS" > "$OMK_STAGE/data-apps.list" || return 1
  while read -r d p k; do
    [ ! -L "$t$d" ] || continue
    case $k in
      file) [ -f "$t$d" ] && [ -s "$t$d" ] || continue
        mkdir -p "$OMK_STAGE_APPS${d%/*}" && mv "$t$d" "$OMK_STAGE_APPS$d" && : > "$t$d" \
          && chmod "$(stat -c %a "$OMK_STAGE_APPS$d")" "$t$d" || return 1 ;;
      *) [ -d "$t$d" ] && [ -n "$(ls -A "$t$d" 2>/dev/null)" ] || continue
        mkdir -p "$OMK_STAGE_APPS${d%/*}" && mv "$t$d" "$OMK_STAGE_APPS$d" && mkdir "$t$d" && chmod 0755 "$t$d" || return 1 ;;
    esac
    echo "$d $p $k $(omk_tally "$OMK_STAGE_APPS$d") manifest=$(omk_app_sum "$OMK_STAGE_APPS$d")" >> "$OMK_STAGE_APPS_ENV.partial" || return 1
    echo "data apps: $d ($p) kept out of the image: $(omk_tally "$OMK_STAGE_APPS$d")"
  done < "$OMK_STAGE/data-apps.list"
  rm -f "$OMK_STAGE/data-apps.list"
  mv "$OMK_STAGE_APPS_ENV.partial" "$OMK_STAGE_APPS_ENV"
}
data_apps_tree_check() {   # tree: every app prepare moved out is an empty mount point there
  [ -f "$OMK_STAGE_APPS_ENV" ] || return 0
  while read -r d p k _rest; do
    [ -n "$d" ] || continue
    if [ "$k" = file ]; then [ -f "$1$d" ] && [ ! -s "$1$d" ]; else [ -d "$1$d" ] && [ -z "$(ls -A "$1$d" 2>/dev/null)" ]; fi \
      || { echo "$d ($p) should be an empty mount point in $1" >&2; return 1; }
  done < "$OMK_STAGE_APPS_ENV"
}

do_copy_stock() {   # target kernel_release
  t=$1; rel=$2
  mkdir -p "$t/boot" "$t/usr/lib/modules" "$t/usr/lib/firmware" "$t/etc/modprobe.d" "$t/usr/share" "$t/usr/lib/omarkable/bin"
  cp -a /boot/. "$t/boot/" || return 1
  cp -a "/lib/modules/$rel" "$t/usr/lib/modules/" || return 1
  cp -a /lib/firmware/. "$t/usr/lib/firmware/" || return 1
  cp -a /usr/share/remarkable "$t/usr/share/" || return 1
  for f in /etc/modprobe.d/*.conf; do [ -f "$f" ] && { cp -p "$f" "$t/etc/modprobe.d/" || return 1; }; done
  # a base image brings its own bridge binary (the payload here may be another version)
  [ -n "$from_image" ] && return 0
  do_panel_bin "$t"
}
do_panel_bin() {   # target: omarkable's own panel bridge build (never a reMarkable file)
  mkdir -p "$1/usr/lib/omarkable/bin" || return 1
  cp "$OMK_PANEL_BIN" "$1/usr/lib/omarkable/bin/omarkable-panel" && chmod 0755 "$1/usr/lib/omarkable/bin/omarkable-panel"
}

do_collect_vendor() {   # target: the display runtime with its own loader, via the bridge's collector
  mkdir -p "$1/usr/lib/omarkable" || return 1
  OMK_VENDOR_DIR="$1/usr/lib/omarkable/vendor" sh "$OMK_COLLECT_VENDOR" || return 1
  [ -x "$1/usr/lib/omarkable/vendor/lib/ld-linux-aarch64.so.1" ] && [ -f "$1/usr/lib/omarkable/vendor/lib/libqsgepaper.so" ] \
    || { echo "the collector did not produce vendor/lib with the loader and libqsgepaper.so" >&2; return 1; }
}

do_overlay() {   # target: copy the overlay and the slot library, all owned by root
  t=$1
  cp -a "$OMK_OVERLAY/." "$t/" || return 1
  (cd "$OMK_OVERLAY" && find . -mindepth 1) | while IFS= read -r f; do chown -h 0:0 "$t/${f#./}" || exit 1; done || return 1
  mkdir -p "$t/usr/lib/omarkable/full" || return 1
  for f in omk-slot.sh omk-storage.sh data-apps.txt; do
    cp "$OMK_SELF_DIR/lib/$f" "$t/usr/lib/omarkable/full/$f" && chown 0:0 "$t/usr/lib/omarkable/full/$f" \
      && chmod 0644 "$t/usr/lib/omarkable/full/$f" || return 1
  done
  # omarkable-kernel (kernel status, kernel set) runs this script from inside the slot
  for f in install-full.sh kernel-pin.env; do
    cp "$OMK_SELF_DIR/$f" "$t/usr/lib/omarkable/full/$f" && chown 0:0 "$t/usr/lib/omarkable/full/$f" \
      && chmod 0644 "$t/usr/lib/omarkable/full/$f" || return 1
  done
  for f in usr/lib/omarkable/full/boot-ok usr/lib/omarkable/full/usb-gadget usr/lib/omarkable/full/session \
      usr/lib/omarkable/full/session-ready usr/lib/omarkable/full/emergency-reboot usr/lib/omarkable/full/frontlight \
      usr/bin/omarkable-reboot-to-remarkable usr/bin/omarkable-reboot usr/bin/omarkable-kernel usr/bin/omarkable-storage; do
    chmod 0755 "$t/$f" || return 1
  done
  chmod 0440 "$t/etc/sudoers.d/20-omarkable-full" || return 1
  chmod 0750 "$t/etc/sudoers.d" || return 1   # cp -a gave it the repo directory's 0755
}

do_fstab() {   # target dev
  cat > "$1/etc/fstab" <<EOF
# omarkable full mode. / is the slot U-Boot starts ($2). Never add the stock partitions:
# p1 (data), p4 (encrypted swap), p5 (encrypted home) and the eMMC boot partitions belong
# to the stock reMarkable OS.
$2  /     ext4   rw,noatime                0 1
tmpfs          /tmp  tmpfs  mode=1777,nosuid,nodev    0 0
EOF
}

do_pacman_guard() {   # target: pacman must never write the stock kernel, modules or firmware
  conf=$1/etc/pacman.conf
  [ -f "$conf" ] || { echo "no $conf" >&2; return 1; }
  grep -q '^# omarkable full mode' "$conf" && return 0
  # Below omarkable's sandbox lines when the conf has them, where omarkable-pacman renders the guard:
  # otherwise the first omarkable update rewrites the file for the order alone and reports changed
  # package sources (it did on a fresh install, 2026-12-26).
  sb=0; grep -q '^DisableSandboxSyscalls' "$conf" && sb=1
  awk -v sb="$sb" '{ print } ((sb == 1 && $0 == "DisableSandboxSyscalls") || (sb == 0 && /^\[options\]/)) && !done {
      print "# omarkable full mode: the kernel, modules and firmware come from the stock slot; docs stay out (4 GiB slot)"
      print "NoExtract = boot/* usr/lib/modules/* usr/lib/firmware/* usr/share/doc/* usr/share/man/* usr/share/gtk-doc/* usr/share/help/*"
      print "IgnorePkg = linux-aarch64 linux-firmware* mkinitcpio uboot-*"
      done = 1 }' "$conf" > "$conf.omk" && mv "$conf.omk" "$conf"
}

do_system_config() {   # target dev: identity, accounts, units
  do_system_config_base "$1" && do_system_config_device "$1" "$2"
}
# The per-device part: run on the tablet (prepare, and prepare --from-image on a base image).
do_system_config_device() {   # target dev: machine-id, time zone, fstab
  t=$1
  # A machine-id written now (fresh, never the light root's) makes the first start a normal
  # start: with an empty one systemd treats it as a first boot and systemd-firstboot could wait
  # for answers on the serial console forever, before the boot deadline timer even exists.
  mid=$(tr -d -- '-\n' < /proc/sys/kernel/random/uuid 2>/dev/null)
  case $mid in *[!0-9a-f]* | '') echo "could not make a machine-id" >&2; return 1 ;; esac
  [ ${#mid} = 32 ] || { echo "could not make a machine-id" >&2; return 1; }
  echo "$mid" > "$t/etc/machine-id" || return 1
  tz=$(stock_zone); [ -f "$t/usr/share/zoneinfo/$tz" ] || tz=$OMK_DEFAULT_ZONE
  [ -f "$t/usr/share/zoneinfo/$tz" ] || tz=UTC
  ln -sfn "../usr/share/zoneinfo/$tz" "$t/etc/localtime" || return 1
  do_fstab "$t" "$2"
}
# The device-independent part: also what a base image holds (base-image, on a build host): an
# empty machine-id (the tablet writes one), UTC until the tablet sets its zone, no fstab yet.
do_user_masks() {   # target: each of OMK_USER_MASK_IN_FULL linked to /dev/null in /etc/systemd/user,
  # the mask links of OMK_USER_UNMASK_IN_FULL removed (only links to /dev/null: never an owner's file)
  mkdir -p "$1/etc/systemd/user" || return 1
  for _um in $OMK_USER_MASK_IN_FULL; do ln -sfn /dev/null "$1/etc/systemd/user/$_um" || return 1; done
  for _um in ${OMK_USER_UNMASK_IN_FULL:-}; do
    [ "$(readlink "$1/etc/systemd/user/$_um" 2>/dev/null)" != /dev/null ] || rm -f "$1/etc/systemd/user/$_um" || return 1
  done
}

do_system_config_base() {   # target
  t=$1
  : > "$t/etc/machine-id" && echo omarkable > "$t/etc/hostname" || return 1
  [ -e "$t/etc/localtime" ] || ln -sfn ../usr/share/zoneinfo/UTC "$t/etc/localtime" || return 1
  [ -f "$t/etc/vconsole.conf" ] || echo "KEYMAP=us" > "$t/etc/vconsole.conf" || return 1
  do_pacman_guard "$t" || return 1
  rm -f "$t/etc/resolv.conf" && ln -s ../run/systemd/resolve/stub-resolv.conf "$t/etc/resolv.conf" || return 1
  # A locked root ("!" in /etc/shadow) makes sshd refuse even key logins (it does not use PAM
  # here); "*" allows key logins and still no password login.
  awk -F: 'BEGIN { OFS = ":" } $1 == "root" { $2 = "*" } { print }' "$t/etc/shadow" > "$t/etc/shadow.omk" \
    && chmod 0600 "$t/etc/shadow.omk" && mv "$t/etc/shadow.omk" "$t/etc/shadow" || return 1
  # shellcheck disable=SC2086
  systemctl --root="$t" mask $OMK_MASK_IN_FULL >/dev/null 2>&1 || return 1
  mkdir -p "$t/etc/systemd/system-generators" || return 1
  for g in $OMK_MASK_GENERATORS; do ln -sf /dev/null "$t/etc/systemd/system-generators/$g" || return 1; done
  do_user_masks "$t" || return 1
  # shellcheck disable=SC2086
  systemctl --root="$t" enable $OMK_ENABLE_IN_FULL >/dev/null 2>&1 || { echo "could not enable: $OMK_ENABLE_IN_FULL" >&2; return 1; }
  mkdir -p "$t/var/log/journal" "$t/var/log/omarkable"
}

# The slot's own SSH host key, made fresh by every prepare (the light root's keys are never
# copied). Its public half goes into image.env and the install marker, so the computer can pin
# full mode's key over the trusted connection to the stock OS before the first start, instead of
# trusting whatever answers at 10.11.99.1 afterwards. ssh-keygen opens /dev/null, which the stage
# does not have (its /dev is left out of the copy), so a node exists only while it runs.
do_host_key() {   # target
  t=$1
  rm -f "$t"/etc/ssh/ssh_host_* && mkdir -p "$t/etc/ssh" || return 1
  made_null=0
  [ -e "$t/dev/null" ] || { mkdir -p "$t/dev" && mknod -m 666 "$t/dev/null" c 1 3 && made_null=1; } || return 1
  rc=0
  chroot "$t" /usr/bin/ssh-keygen -q -t ed25519 -N '' -C omarkable-full -f /etc/ssh/ssh_host_ed25519_key < /dev/null || rc=1
  [ "$made_null" = 1 ] && rm -f "$t/dev/null"
  [ "$rc" = 0 ] && [ -s "$t/etc/ssh/ssh_host_ed25519_key" ] && [ -n "$(host_key_of "$t")" ] || { echo "could not make the slot's SSH host key" >&2; return 1; }
  chown 0:0 "$t/etc/ssh/ssh_host_ed25519_key" "$t/etc/ssh/ssh_host_ed25519_key.pub" \
    && chmod 0600 "$t/etc/ssh/ssh_host_ed25519_key" && chmod 0644 "$t/etc/ssh/ssh_host_ed25519_key.pub"
}
host_key_of() {   # tree -> "ssh-ed25519 AAAA..." (type and key, no comment)
  awk 'NR == 1 && $1 == "ssh-ed25519" && $2 ~ /^AAAA[A-Za-z0-9+\/=]+$/ { print $1 " " $2 }' "$1/etc/ssh/ssh_host_ed25519_key.pub" 2>/dev/null
}

# The stock OS's time zone, when it has one set (the running /etc/localtime; root_a itself ships
# Universal), else OMK_DEFAULT_ZONE until the first-run wizard asks.
stock_zone() {
  z=$(readlink -f "${OMK_STOCK_LOCALTIME:-/etc/localtime}" 2>/dev/null)
  case $z in */zoneinfo/*) z=${z#*/zoneinfo/} ;; *) z= ;; esac
  case $z in '' | UTC | Universal | Zulu | Etc/* | posix/* | right/* | *..*) z=$OMK_DEFAULT_ZONE ;; esac
  echo "$z"
}

# A new install's session.conf (no light-mode settings copied): color in the apps only, and the
# developer switches measured on the owner's tablet on (the owner's ruling of 2026-12-31; slumber and
# color-ink-final stay off). The same switch lines as install-light.sh's template (its commented-out
# off lines and per-line notes are left out here). A session.conf that exists is never rewritten, so an
# install from before keeps its own switches (no line = off).
new_session_conf() {
  printf '%s\n' \
    '# Color: the apps only for new installs (Settings > Display & power > Color)' \
    'OMK_COLOR=off' \
    '# New installs start with these switches on (omarkable-display feature list)' \
    'OMK_FEAT_DRAW_ONCE=on' 'OMK_FEAT_FLASH_ON_VIEW=on' 'OMK_FEAT_DIRECT_INK=on' \
    'OMK_FEAT_OSK_DARK=on' 'OMK_FEAT_OSK_COMPACT=on' 'OMK_FEAT_OSK_LAYOUT=on' 'OMK_FEAT_OSK_SHORTCUTS=on' \
    'OMK_FEAT_OSK_LONGPRESS=on' 'OMK_FEAT_OSK_OVERLAY=on'
}

do_keys_and_state() {   # target
  mkdir -p "$1/root/.ssh" && chmod 700 "$1/root/.ssh" || return 1
  cp /home/root/.ssh/authorized_keys "$1/root/.ssh/authorized_keys" && chmod 600 "$1/root/.ssh/authorized_keys" || return 1
  chown -R 0:0 "$1/root/.ssh" || return 1
  mkdir -p "$1/var/lib/omarkable/state" || return 1
  if [ -d "$OMK_HOME/state" ]; then
    for f in "$OMK_HOME/state"/*; do
      case $f in *.png) continue ;; esac
      [ -f "$f" ] && { cp -p "$f" "$1/var/lib/omarkable/state/" || return 1; }
    done
  fi
  do_rm_prefs "$1" || return 1
  # Keep the zone chosen above for the root's own setup (setup-chroot.sh reads OMK_TIMEZONE).
  sc=$1/var/lib/omarkable/state/session.conf
  # A new install (no light-mode settings copied above): color in the apps only. A session.conf
  # without OMK_COLOR comes from an older build, which showed the bar and the wallpaper in color, and
  # keeps that (rootfs/bin/omarkable-display, LEGACY_PARTS).
  if [ ! -f "$sc" ]; then
    new_session_conf > "$sc" || return 1
  fi
  if ! grep -q '^[[:space:]]*OMK_TIMEZONE=' "$sc" 2>/dev/null; then
    tz=$(readlink "$1/etc/localtime" 2>/dev/null); tz=${tz#*/zoneinfo/}
    [ -n "$tz" ] && { printf '# Time zone (full-mode installer: the reMarkable'"'"'s zone, else the default)\nOMK_TIMEZONE=%s\n' "$tz" >> "$sc" || return 1; }
  fi
  return 0
}

# The reMarkable's keyboard settings for the first-run wizard, which preselects from them
# (InputFlavor=Apple: Mac-style shortcuts; InputLocale: the layout): only those two keys, checked,
# into the slot's state/remarkable.env (the light-mode launcher writes the same file at each start).
# Nothing when xochitl.conf is unreadable.
do_rm_prefs() {   # target
  [ -r "$OMK_XOCHITL_CONF" ] || return 0
  mkdir -p "$1/var/lib/omarkable/state" || return 1
  awk -F= '
    $1 == "InputFlavor" && f == "" && $2 ~ /^[A-Za-z]+$/ { f = $2 }
    $1 == "InputLocale" && l == "" && $2 ~ /^[a-z][a-z]_[A-Z][A-Z]$/ { l = $2 }
    END {
      print "# The reMarkable'"'"'s keyboard settings (xochitl.conf), read by omarkable'"'"'s installer for the first-run wizard"
      if (f != "") print "RM_INPUT_FLAVOR=" f
      if (l != "") print "RM_INPUT_LOCALE=" l
    }' "$OMK_XOCHITL_CONF" > "$1/var/lib/omarkable/state/remarkable.env" &&
    chmod 0644 "$1/var/lib/omarkable/state/remarkable.env"
}

# iwd network file name for an SSID: the SSID itself when it has only letters, digits, space,
# '-' and '_', otherwise '=' and the SSID's bytes in hex (iwd's rule).
iwd_name() {
  case $1 in
    *[!A-Za-z0-9\ _-]* | '') printf '=%s' "$(printf '%s' "$1" | hexdump -v -e '/1 "%02x"')" ;;
    *) printf '%s' "$1" ;;
  esac
}

do_wifi() {   # target: the Wi-Fi networks saved on the stock OS (NetworkManager keyfiles) -> iwd
  d=$1/var/lib/iwd
  mkdir -p "$d" && chmod 700 "$d" || return 1
  n=0
  for f in "$OMK_NM_DIR"/*.nmconnection; do
    [ -f "$f" ] || continue
    typ=$(awk -F= '/^\[connection\]/ { s = 1; next } /^\[/ { s = 0 } s && $1 == "type" { print $2 }' "$f")
    case $typ in wifi | 802-11-wireless) ;; *) continue ;; esac
    ssid=$(awk -F= '/^\[wifi\]/ { s = 1; next } /^\[/ { s = 0 } s && $1 == "ssid" { sub(/^ssid=/, ""); print }' "$f")
    km=$(awk -F= '/^\[wifi-security\]/ { s = 1; next } /^\[/ { s = 0 } s && $1 == "key-mgmt" { print $2 }' "$f")
    psk=$(awk '/^\[wifi-security\]/ { s = 1; next } /^\[/ { s = 0 } s && /^psk=/ { sub(/^psk=/, ""); print }' "$f")
    case $ssid in '' | *';'*) echo "wifi: skipped a network whose SSID is stored as bytes" >&2; continue ;; esac
    name=$(iwd_name "$ssid")
    case $km in
      wpa-psk | sae)
        [ -n "$psk" ] || continue
        (umask 077
         if printf '%s' "$psk" | grep -Eq '^[0-9A-Fa-f]{64}$'; then printf '[Security]\nPreSharedKey=%s\n' "$psk"
         else printf '[Security]\nPassphrase=%s\n' "$psk"; fi > "$d/$name.psk") || return 1 ;;
      '') (umask 077; printf '[Settings]\nAutoConnect=true\n' > "$d/$name.open") || return 1 ;;
      *) echo "wifi: skipped a network with key management $km (not converted)" >&2; continue ;;
    esac
    n=$((n + 1))
  done
  echo "wifi: converted $n saved network(s) for iwd"
}

do_stock_pin() {   # target
  {
    echo "os_version=$os_version"
    echo "kernel_release=$kernel"
    echo "fitimage_sha256=$fit_sha"
    echo "libqsgepaper_sha256=$qsg_sha"
    echo "stock_slot=$OMK_RUN_SLOT"
    echo "omarkable_slot=$OMK_TGT_SLOT"
  } > "$1/usr/lib/omarkable/full/stock-pin.env"
}

do_manifest() {   # target kernel_release -> sha256 of every stock file copied, relative to the target
  t=$1; rel=$2
  (cd "$t" && find boot "usr/lib/modules/$rel" usr/lib/firmware usr/share/remarkable usr/lib/omarkable/vendor etc/modprobe.d -type f | LC_ALL=C sort \
    | while IFS= read -r f; do sha256sum "$f"; done) > "$t/usr/lib/omarkable/full/stock-manifest.sha256"
}

do_left_out() {   # target: what the slim lists left out, with the light root's sizes
  o=$1/usr/lib/omarkable/full/left-out.txt
  {
    echo "# omarkable full mode: left out of this slot (light-mode root $OMK_LIGHT_ROOT, $(date -u +%Y-%m-%dT%H:%M:%SZ))"
    echo "# paths (KiB in the light root):"
    sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$OMK_SLIM_PATHS" | awk 'NF && !/^\+ /' | while IFS= read -r l; do
      p=${l%/\*}; p=${p%/\*\*\*}
      case $p in *'*'*) kb='?' ;; *) kb=$(du -sk "$OMK_LIGHT_ROOT$p" 2>/dev/null | cut -f1) ;; esac
      echo "path $l ${kb:-0}"
    done
    echo "# packages:"
    sed 's/^/package /' "$OMK_STAGE/packages-removed.txt" 2>/dev/null
    echo "# kept (keep.txt): $(keep_summary)"
  } > "$o"
  cp "$o" "$OMK_STAGE/left-out.txt"
}

do_stock_pieces() { do_stock_pin "$OMK_STAGE_ROOT" && do_manifest "$OMK_STAGE_ROOT" "$kernel" && do_left_out "$OMK_STAGE_ROOT"; }

# The slot's content, checked in a directory (the stage, or the written slot mounted read-only).
verify_tree() {   # dir kernel_release
  t=$1; rel=$2
  [ "$(env_get "$t/usr/lib/omarkable/full/stock-pin.env" fitimage_sha256)" = "$fit_sha" ] \
    || { echo "stock-pin.env in $t names another stock kernel than the running one ($fit_sha)" >&2; return 1; }
  # the stock files byte-identical, and the kernel it starts the one its records name (either kernel)
  slot_kernel_check "$t" "$tree_kernel_expect" >/dev/null || return 1
  [ "$(sha_of "$t/usr/lib/firmware/cumulus_bridge.bit")" = "$(sha_of /lib/firmware/cumulus_bridge.bit)" ] || { echo "panel FPGA firmware missing in $t" >&2; return 1; }
  [ -f "$t/usr/lib/modules/$rel/modules.dep" ] || { echo "modules.dep missing in $t" >&2; return 1; }
  init=$(chroot "$t" /usr/bin/readlink -f /sbin/init 2>/dev/null) || init=
  [ "$init" = /usr/lib/systemd/systemd ] || { echo "$t/sbin/init resolves to '$init'" >&2; return 1; }
  if grep -Eq 'mmcblk0p[145]|mmcblk0boot|home-encrypted|swap-encrypted|PARTLABEL=(home|swap|data)' "$t/etc/fstab"; then
    echo "$t/etc/fstab references a stock partition" >&2; return 1
  fi
  grep -q "^/dev/$OMK_TGT_DEV " "$t/etc/fstab" || { echo "$t/etc/fstab does not mount /dev/$OMK_TGT_DEV at /" >&2; return 1; }
  is_arch_root "$t" || { echo "$t is not Arch Linux ARM (or a derivative with ID_LIKE=arch)" >&2; return 1; }
  grep -Eqx '[0-9a-f]{32}' "$t/etc/machine-id" || { echo "$t/etc/machine-id is not set (a first boot would run systemd-firstboot)" >&2; return 1; }
  [ "$(readlink "$t/etc/systemd/system/systemd-firstboot.service")" = /dev/null ] || { echo "systemd-firstboot is not masked in $t" >&2; return 1; }
  [ "$(awk -F: '$1 == "root" { print substr($2, 1, 1) }' "$t/etc/shadow")" != "!" ] || { echo "root is locked in $t/etc/shadow; sshd would refuse key logins" >&2; return 1; }
  [ -s "$t/root/.ssh/authorized_keys" ] || { echo "no authorized_keys in $t/root/.ssh" >&2; return 1; }
  [ -n "$(host_key_of "$t")" ] || { echo "SSH host key missing in $t/etc/ssh (ssh_host_ed25519_key.pub)" >&2; return 1; }
  keep_check_tree "$t" || return 1
  data_apps_tree_check "$t" || return 1
  for f in usr/bin/sshd usr/bin/mmc usr/bin/ip usr/bin/ss usr/bin/seatd usr/bin/sway usr/lib/iwd/iwd usr/bin/fsck.ext4 \
      usr/lib/systemd/system-generators/zram-generator usr/lib/omarkable/bin/omarkable-panel \
      usr/lib/omarkable/vendor/lib/ld-linux-aarch64.so.1 usr/lib/omarkable/full/boot-ok usr/lib/omarkable/full/session \
      usr/lib/omarkable/full/usb-gadget usr/lib/omarkable/full/emergency-reboot usr/bin/omarkable-return-to-remarkable \
      usr/bin/omarkable-reboot-to-remarkable usr/bin/omarkable-reboot usr/bin/omarkable-kernel usr/bin/omarkable-storage; do
    [ -x "$t/$f" ] || { echo "missing or not executable in $t: /$f" >&2; return 1; }
  done
  for f in usr/lib/omarkable/full/install-full.sh usr/lib/omarkable/full/omk-slot.sh usr/lib/omarkable/full/kernel-pin.env; do
    [ -f "$t/$f" ] || { echo "missing in $t: /$f (omarkable-kernel needs it)" >&2; return 1; }
  done
  # Unit links are absolute (/etc/systemd/system/...): resolve them inside the tree, never on
  # the stock OS running this.
  enabled_in() {   # tree wants-dir unit
    _l="$1/etc/systemd/system/$2/$3"
    [ -L "$_l" ] || return 1
    _to=$(readlink "$_l")
    case $_to in /*) [ -f "$1$_to" ] ;; *) [ -f "$1/etc/systemd/system/$2/$_to" ] ;; esac
  }
  for u in omarkable-boot-ok.service omarkable-session.service omarkable-usb-gadget.service sshd.service iwd.service; do
    enabled_in "$t" multi-user.target.wants "$u" || { echo "$u is not enabled in $t" >&2; return 1; }
  done
  enabled_in "$t" timers.target.wants omarkable-boot-deadline.timer || { echo "the boot deadline timer is not enabled in $t" >&2; return 1; }
  [ "$(sed -n 's/^omarkable_slot=//p' "$t/usr/lib/omarkable/full/stock-pin.env")" = "$OMK_TGT_SLOT" ] \
    && [ "$(sed -n 's/^stock_slot=//p' "$t/usr/lib/omarkable/full/stock-pin.env")" = "$OMK_RUN_SLOT" ] || { echo "stock-pin.env in $t names the wrong slots" >&2; return 1; }
}

do_size_check() {   # dir: the stage must fit the budget
  used_kb=$(du -sxk "$1" | cut -f1)
  echo "stage size: $((used_kb / 1024)) MiB (budget $((OMK_MAX_USED_BYTES / 1048576)) MiB)"
  [ $((used_kb * 1024)) -le "$OMK_MAX_USED_BYTES" ] || {
    echo "the stage is over the budget; add entries to slim-paths.txt or slim-packages.txt. Largest trees (KiB):" >&2
    du -xk -d 2 "$1/usr" "$1/opt" "$1/home" "$1/var" 2>/dev/null | sort -n | tail -n 12 >&2
    return 1
  }
}

do_build_image() {   # stage dir -> image file of exactly the slot's size, checked, with image.env
  rm -f "$OMK_IMAGE.partial" "$OMK_IMAGE_ENV"
  blocks=$((slot_bytes / 4096))
  [ $((blocks * 4096)) = "$slot_bytes" ] || { echo "slot size is not a multiple of 4 KiB" >&2; return 1; }
  # A 16 MiB journal (mke2fs would pick 64 MiB) leaves 48 MiB more for the system.
  mke2fs -t ext4 -F -q -L omarkable -b 4096 -I 256 -N "$OMK_INODES" -m 1 -J size=16 -O "$OMK_EXT4_FEATURES" \
    -E lazy_itable_init=0,lazy_journal_init=0 -d "$OMK_STAGE_ROOT" "$OMK_IMAGE.partial" "$blocks" || return 1
  e2fsck -fn "$OMK_IMAGE.partial" >/dev/null 2>&1 || { echo "e2fsck found problems in the new image" >&2; return 1; }
  feats=$(dumpe2fs -h "$OMK_IMAGE.partial" 2>/dev/null | sed -n 's/^Filesystem features: *//p')
  [ "$feats" = "$OMK_EXT4_FEATURE_LINE" ] || { echo "image features '$feats' differ from the stock root's" >&2; return 1; }
  bc=$(dumpe2fs -h "$OMK_IMAGE.partial" 2>/dev/null | sed -n 's/^Block count: *//p')
  fb=$(dumpe2fs -h "$OMK_IMAGE.partial" 2>/dev/null | sed -n 's/^Free blocks: *//p')
  [ "$bc" = "$blocks" ] || { echo "image block count $bc, wanted $blocks" >&2; return 1; }
  used=$(((bc - fb) * 4096))
  echo "image: $((used / 1048576)) MiB used of $((slot_bytes / 1048576)) MiB"
  [ "$used" -le "$OMK_MAX_USED_BYTES" ] || { echo "the image uses more than the budget" >&2; return 1; }
  bytes=$(file_size "$OMK_IMAGE.partial")
  [ "$bytes" = "$slot_bytes" ] || { echo "image file is $bytes bytes, wanted $slot_bytes" >&2; return 1; }
  sum=$(sha_of "$OMK_IMAGE.partial")
  hk=$(host_key_of "$OMK_STAGE_ROOT")
  [ -n "$hk" ] || { echo "the stage has no SSH host key" >&2; return 1; }
  mv "$OMK_IMAGE.partial" "$OMK_IMAGE" || return 1
  {
    echo "image_sha256=$sum"
    echo "image_bytes=$bytes"
    echo "used_bytes=$used"
    echo "target_slot=$OMK_TGT_SLOT"
    echo "stock_os=$os_version"
    echo "fitimage_sha256=$fit_sha"
    echo "kernel=$(env_get "$OMK_STAGE_ROOT/usr/lib/omarkable/full/kernel.env" kernel)"
    echo "kernel_release=$(env_get "$OMK_STAGE_ROOT/usr/lib/omarkable/full/kernel.env" kernel_release)"
    echo "kernel_fitimage_sha256=$(sha_of "$OMK_STAGE_ROOT/boot/fitImage")"
    echo "host_key_ed25519=$hk"
    echo "built_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$OMK_IMAGE_ENV.partial" && mv "$OMK_IMAGE_ENV.partial" "$OMK_IMAGE_ENV"
}

# ---------------------------------------------------------------- base images (docs/images.md)
# A base image is the device-independent part of the stage, built on a build host from a root made
# from scratch (tools/image/build.sh), never from a tablet. The tablet unpacks it into the stage and
# runs only the per-device steps (prepare --from-image).

# base-image: the source root must be one build.sh made in this build folder (its marker), and never
# the reMarkable side's own light-mode root.
inventory_base() {
  echo "base_source_root=$OMK_LIGHT_ROOT"
  [ "$OMK_LIGHT_ROOT" != /home/root/omarkable/root ] || block "base-image never reads a tablet's light-mode root; build a fresh root with tools/image/build.sh"
  [ -f "$OMK_LIGHT_ROOT/$OMK_BASE_MARK" ] || block "$OMK_LIGHT_ROOT has no $OMK_BASE_MARK: base-image takes only a root tools/image/build.sh extracted from the Arch Linux ARM tarball itself"
  [ -x "$OMK_LIGHT_ROOT/usr/lib/systemd/systemd" ] && is_arch_root "$OMK_LIGHT_ROOT" || block "no Arch Linux ARM root at $OMK_LIGHT_ROOT"
  for t in rsync chroot du; do have "$t" || block "missing tool on the build host: $t"; done
  [ -d "$OMK_OVERLAY" ] || block "payload is incomplete: $OMK_OVERLAY is missing"
  [ -f "$OMK_PANEL_BIN" ] || block "the panel bridge binary is missing at $OMK_PANEL_BIN"
  if [ -f "$OMK_SLIM_PATHS" ] && [ -f "$OMK_SLIM_PKGS" ] && [ -f "$OMK_KEEP" ]; then keep_check_light; else block "slim-paths.txt, slim-packages.txt or keep.txt is missing"; fi
  echo "base_version=${OMK_BASE_VERSION:-?} channel=${OMK_BASE_CHANNEL:-stable}"
  case ${OMK_BASE_VERSION:-} in v[0-9]*) ;; *) block "OMK_BASE_VERSION is not set to an omarkable version (tools/image/build.sh sets it)" ;; esac
}

# What a base image must not hold, removed from the stage: per-device identity and secrets, the
# pacman keyring (the tablet makes its own; Omarchy's public key is exported first), the settings
# and logs a build left, shell histories, caches.
do_base_scrub() {   # tree
  t=$1
  mkdir -p "$t/${OMK_BASE_KEY_FILE%/*}" || return 1
  chroot "$t" /usr/bin/gpg --homedir /etc/pacman.d/gnupg --batch --quiet --export "$OMK_OMARCHY_KEY" > "$t/$OMK_BASE_KEY_FILE" 2>/dev/null
  [ -s "$t/$OMK_BASE_KEY_FILE" ] || { echo "Omarchy's packaging key $OMK_OMARCHY_KEY is not in the root's keyring" >&2; return 1; }
  chroot "$t" /usr/bin/gpgconf --homedir /etc/pacman.d/gnupg --kill all >/dev/null 2>&1 || true
  rm -rf "$t/etc/pacman.d/gnupg" "$t/etc/ssh/ssh_host_"* "$t/root/.ssh" "$t/var/lib/iwd" "$t/var/lib/omarkable/state" \
    "$t/${OMK_BASE_MARK:?}" "$t/var/lib/systemd/random-seed" "$t/var/lib/systemd/credential.secret" \
    "$t/var/cache/pacman/pkg" "$t/var/lib/pacman/sync" "$t/etc/NetworkManager/system-connections" || return 1
  mkdir -p "$t/etc/pacman.d/gnupg" "$t/var/cache/pacman/pkg" "$t/var/lib/pacman/sync" "$t/var/lib/omarkable/state" || return 1
  chmod 0700 "$t/etc/pacman.d/gnupg" || return 1
  find "$t/var/log" -xdev ! -type d -exec rm -f {} + 2>/dev/null
  find "$t/root" "$t/home" -xdev \( -name '.*_history' -o -name '.lesshst' -o -name '.viminfo' -o -name '.python_history' -o -name '.wget-hsts' \) ! -type d -exec rm -f {} + 2>/dev/null
  rm -rf "$t/root/.cache" "$t/root/.gnupg" "$t/tmp/"* "$t/var/tmp/"* || return 1
  : > "$t/etc/machine-id" && ln -sfn ../usr/share/zoneinfo/UTC "$t/etc/localtime" && rm -f "$t/etc/fstab"
}

# File capabilities, listed for the tablet: BusyBox tar unpacks no extended attributes, so the
# tablet puts them back with the image's own setcap (do_restore_caps).
do_base_caps() {   # tree
  chroot "$1" /usr/bin/getcap -r / 2>/dev/null | awk '$1 ~ /^\// && $1 !~ /^\/(proc|sys|dev|run)\// { print }' | LC_ALL=C sort > "$1/$OMK_BASE_CAPS_FILE"
}

do_base_record() {   # tree
  {
    echo "version=$OMK_BASE_VERSION"
    echo "channel=${OMK_BASE_CHANNEL:-stable}"
    echo "omarchy_key=$OMK_OMARCHY_KEY"
    echo "omarchy_version=$(sed -n 's/^omarchy-pkgs \(.*\)/\1/p;s/^omarchy \(.*\)/\1/p' "$1/var/lib/omarkable/pkg-versions" 2>/dev/null | head -n 1)"
    echo "kernel_included=none"
    echo "reserve_kib=$OMK_BASE_RESERVE_KB"
  } > "$1/$OMK_BASE_ENV_FILE"
}

# The base tree has no per-device material and has what full mode needs. Run on the build host
# after base-image, and on the tablet right after unpacking (prepare --from-image).
base_clean_check() {   # tree
  t=$1
  [ -f "$t/$OMK_BASE_ENV_FILE" ] || { echo "$t is not a base image (no $OMK_BASE_ENV_FILE)" >&2; return 1; }
  [ ! -s "$t/etc/machine-id" ] || { echo "the base image has a machine-id" >&2; return 1; }
  for f in "$t"/etc/ssh/ssh_host_*; do [ -e "$f" ] && { echo "the base image has an SSH host key: ${f#"$t"}" >&2; return 1; }; done
  [ -z "$(ls -A "$t/etc/pacman.d/gnupg" 2>/dev/null)" ] || { echo "the base image has a pacman keyring" >&2; return 1; }
  [ -z "$(ls -A "$t/var/lib/iwd" 2>/dev/null)" ] || { echo "the base image has Wi-Fi networks" >&2; return 1; }
  [ ! -e "$t/root/.ssh/authorized_keys" ] || { echo "the base image has authorized_keys" >&2; return 1; }
  [ -z "$(ls -A "$t/var/lib/omarkable/state" 2>/dev/null)" ] || { echo "the base image has omarkable settings" >&2; return 1; }
  for d in boot usr/lib/modules usr/lib/firmware usr/share/remarkable usr/lib/omarkable/vendor; do
    [ -z "$(ls -A "$t/$d" 2>/dev/null)" ] || { echo "the base image holds /$d (reMarkable's files come from the tablet)" >&2; return 1; }
  done
  [ -s "$t/$OMK_BASE_KEY_FILE" ] || { echo "the base image lacks Omarchy's public packaging key" >&2; return 1; }
  keep_check_tree "$t" || return 1
  for f in usr/bin/sshd usr/bin/sway usr/lib/omarkable/bin/omarkable-panel usr/lib/omarkable/full/boot-ok usr/lib/omarkable/full/session \
      usr/bin/omarkable-kernel usr/bin/omarkable-storage usr/bin/pacman-key usr/bin/setcap; do
    [ -x "$t/$f" ] || { echo "missing in the base image: /$f" >&2; return 1; }
  done
  [ "$(readlink "$t/etc/systemd/system/systemd-firstboot.service")" = /dev/null ] || { echo "systemd-firstboot is not masked in the base image" >&2; return 1; }
}

base_image_steps() {
  R=$OMK_STAGE_ROOT
  omk_write "copy the fresh root $OMK_LIGHT_ROOT to $R (rsync -aHAX; the same leave-out lists as prepare: runtime trees, the reMarkable-provided trees, slim-paths.txt)" \
    do_stage_copy || return 1
  omk_write "in a chroot of $R: add $OMK_FULL_PKGS, remove slim-packages.txt (the ?-marked ones while over the budget less a $((OMK_BASE_RESERVE_KB / 1024)) MiB reserve for the tablet's files), empty the package cache" \
    do_stage_packages || return 1
  omk_write "omarkable's panel bridge binary into $R" do_panel_bin "$R" || return 1
  omk_write "copy the full-mode overlay and the slot library into $R, owned by root" do_overlay "$R" || return 1
  omk_write "device-independent system config in $R: empty machine-id, hostname, pacman guard, resolv.conf, root key logins only, masks, enabled units" \
    do_system_config_base "$R" || return 1
  omk_write "export Omarchy's public packaging key, then remove what is per-device or personal: SSH host keys, the pacman keyring, Wi-Fi, authorized_keys, settings, logs, shell histories, caches" \
    do_base_scrub "$R" || return 1
  omk_write "list file capabilities in $R/$OMK_BASE_CAPS_FILE and record $R/$OMK_BASE_ENV_FILE" \
    do_base_caps_record "$R" || return 1
  omk_write "record the left-out list" do_left_out "$R" || return 1
  omk_check "the base tree: nothing per-device, nothing of reMarkable's, the kept entries and full-mode programs present" base_clean_check "$R" || return 1
  omk_check "the base tree fits the budget less the reserve" base_size_check "$R" || return 1
}
do_base_caps_record() { do_base_caps "$1" && do_base_record "$1"; }
do_stock_pin_manifest() { do_stock_pin "$1" && do_manifest "$1" "$kernel"; }
base_size_check() {   # tree: what stays in the slot (the data apps move to the data partition on the tablet)
  used_kb=$(du -sxk "$1" | cut -f1)
  apps_kb=$(omk_data_apps_list "$OMK_DATA_APPS" | while read -r d _p _k; do [ -e "$1$d" ] && [ ! -L "$1$d" ] && du -sxk "$1$d" | cut -f1; done | awk '{ s += $1 } END { print s + 0 }')
  used_kb=$((used_kb - apps_kb))
  echo "base tree: $((used_kb / 1024)) MiB in the slot, $((apps_kb / 1024)) MiB of data apps (budget $((OMK_MAX_USED_BYTES / 1048576 - OMK_BASE_RESERVE_KB / 1024)) MiB)"
  [ $(( (used_kb + OMK_BASE_RESERVE_KB) * 1024 )) -le "$OMK_MAX_USED_BYTES" ]
}

# ---- prepare --from-image FILE (the tablet)
base_env() { env_get "$from_image.env" "$1"; }
check_base_archive() {
  got=$(sha_of "$from_image")
  [ "$got" = "$(base_env sha256)" ] || { echo "$from_image has sha256 $got, the signed index says $(base_env sha256)" >&2; return 1; }
  [ "$(file_size "$from_image")" = "$(base_env size)" ] || { echo "$from_image is not $(base_env size) bytes" >&2; return 1; }
}
do_unpack_base() {
  stage_guard || return 1
  rm -rf "$OMK_STAGE_ROOT" && mkdir -p "$OMK_STAGE_ROOT" || return 1
  gunzip -c "$from_image" | tar -xf - -C "$OMK_STAGE_ROOT" || return 1
}
# File capabilities back from the base image's own list, with its own setcap. The reMarkable's own
# kernel cannot store them on its /home (setcap: "Operation not supported", seen on a Paper Pro with
# reMarkable OS 3.29.1.0 on 2026-12-28), so there the stage goes on without them and names the files,
# as the on-tablet method's root does (its packages' setcap hooks fail the same way in the chroot).
# Any other setcap failure stops prepare.
do_restore_caps() {   # tree
  [ -f "$1/$OMK_BASE_CAPS_FILE" ] || return 0
  nocaps=
  while read -r f c; do
    [ -n "$f" ] && [ -n "$c" ] || continue
    case $f in /*) ;; *) continue ;; esac
    if [ -n "$nocaps" ]; then nocaps="$nocaps $f"; continue; fi
    err=$(chroot "$1" /usr/bin/setcap "$c" "$f" 2>&1) && continue
    case $err in
      *"Operation not supported"*) nocaps=$f ;;
      *) [ -z "$err" ] || echo "$err" >&2; echo "setcap $c $f failed" >&2; return 1 ;;
    esac
  done < "$1/$OMK_BASE_CAPS_FILE"
  [ -z "$nocaps" ] || echo "note: the reMarkable's kernel cannot hold file capabilities on /home; these run without them, as with the on-tablet method: $nocaps"
}
# File owners and modes from the packages' own records. The first published image
# (v1.0.605-eab0acd) stored every file as root (tools/image/build.sh used tar --owner=0 --group=0,
# fixed since): its /home/omk was root's, so omarkable-storage fell back to a temporary home, and
# package files kept for a group (cups' lp, dbus-daemon-launch-helper's dbus, wall and write's tty)
# lost it. pacman's mtree of every installed package names each file's uid, gid and mode; the
# session user's home goes to that user (uid and gid from the image's /etc/passwd). Directories in
# tmpfiles.d are also put right by systemd-tmpfiles at every start. A correct image changes nothing.
OMK_MTREE_AWK='
function unvis(s,   o, i, c) {
  o = ""
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c == "\\" && substr(s, i + 1, 3) ~ /^[0-7][0-7][0-7]$/) {
      o = o sprintf("%c", substr(s, i + 1, 1) * 64 + substr(s, i + 2, 1) * 8 + substr(s, i + 3, 1)); i += 3
    } else o = o c
  }
  return o
}
/^#/ || NF == 0 { next }
$0 == "OMK_MTREE_UNREADABLE" { bad = 1; next }
$1 == "/set" { for (i = 2; i <= NF; i++) { n = index($i, "="); if (n) d[substr($i, 1, n - 1)] = substr($i, n + 1) } next }
$1 == "/unset" { for (i = 2; i <= NF; i++) { if ($i == "all") { for (k in d) delete d[k] } else delete d[$i] } next }
$1 ~ /^\.\/\.(BUILDINFO|PKGINFO|INSTALL|CHANGELOG|MTREE)$/ { next }
{
  u = ("uid" in d) ? d["uid"] : 0; g = ("gid" in d) ? d["gid"] : 0
  m = ("mode" in d) ? d["mode"] : "-"; t = ("type" in d) ? d["type"] : "file"
  for (i = 2; i <= NF; i++) {
    n = index($i, "="); if (!n) continue
    k = substr($i, 1, n - 1); v = substr($i, n + 1)
    if (k == "uid") u = v; else if (k == "gid") g = v; else if (k == "mode") m = v; else if (k == "type") t = v
  }
  if (u + 0 != 0 || g + 0 != 0) print u, g, m, t, unvis($1)
}
END { exit bad }'
do_restore_owners() {   # tree
  list=$1.owners
  for m in "$1"/var/lib/pacman/local/*/mtree; do
    [ -f "$m" ] || continue
    gunzip -c "$m" || echo OMK_MTREE_UNREADABLE
  done | awk "$OMK_MTREE_AWK" > "$list" || { rm -f "$list"; echo "the packages' records (mtree) could not be read" >&2; return 1; }
  while read -r u g m t p; do
    f=$1/${p#./}
    [ -e "$f" ] || [ -h "$f" ] || continue
    if ! chown -h "$u:$g" "$f" || { [ "$t" != link ] && [ "$m" != - ] && ! chmod "$m" "$f"; }; then
      rm -f "$list"; echo "could not set the owner or mode of $f" >&2; return 1
    fi
  done < "$list"
  n=$(wc -l < "$list" | tr -d ' '); rm -f "$list"
  ug=$(awk -F: '$1 == "omk" { print $3 ":" $4; exit }' "$1/etc/passwd" 2>/dev/null)
  if [ -n "$ug" ] && [ -d "$1/home/omk" ]; then chown -R -h "$ug" "$1/home/omk" || return 1; fi
  echo "owners: $n package files that belong to a user or group other than root checked; /home/omk owned by omk (${ug:-no such user})"
}
# The tablet's own pacman keyring: a new master key made here (never one shared by every image),
# Arch Linux ARM's keys from the image's archlinuxarm-keyring, Omarchy's public key from the image,
# checked against its pinned fingerprint before it is signed locally.
do_keyring() {   # tree (the stage)
  stage_mount || { stage_umount; return 1; }
  rc=0
  in_stage pacman-key --init >/dev/null 2>&1 && in_stage pacman-key --populate archlinuxarm >/dev/null 2>&1 || rc=1
  if [ "$rc" = 0 ]; then
    in_stage pacman-key --add "/$OMK_BASE_KEY_FILE" >/dev/null 2>&1 \
      && in_stage gpg --homedir /etc/pacman.d/gnupg --batch --with-colons --fingerprint "$OMK_OMARCHY_KEY" 2>/dev/null | grep -q "^fpr:::::::::$OMK_OMARCHY_KEY:" \
      && in_stage pacman-key --lsign-key "$OMK_OMARCHY_KEY" >/dev/null 2>&1 || rc=1
  fi
  in_stage gpgconf --homedir /etc/pacman.d/gnupg --kill all >/dev/null 2>&1 || true
  stage_umount || rc=1
  [ "$rc" = 0 ] || echo "the pacman keyring could not be made in $1" >&2
  return "$rc"
}

prepare_steps_from_image() {
  R=$OMK_STAGE_ROOT
  dev=/dev/$OMK_TGT_DEV
  omk_check "$from_image matches the signed index (sha256 $(base_env sha256), $(base_env size) bytes)" check_base_archive || return 1
  omk_write "unpack the base image $(base_env version) into $R (replaces the stage; gunzip | tar)" do_unpack_base || return 1
  omk_check "the base image holds no per-device material and nothing of reMarkable's" base_clean_check "$R" || return 1
  omk_write "file capabilities back from the image's own list (setcap)" do_restore_caps "$R" || return 1
  omk_write "file owners and modes from the packages' own records (pacman's mtree), the session user's home to omk" do_restore_owners "$R" || return 1
  omk_write "move the app directories of data-apps.txt out of $R into $OMK_STAGE_APPS (storage puts them on the data partition)" \
    do_data_apps "$R" || return 1
  omk_write "copy from the running stock slot, on the tablet: /boot, /lib/modules/$kernel, /lib/firmware, /usr/share/remarkable (waveforms), /etc/modprobe.d/*.conf" \
    do_copy_stock "$R" "$kernel" || return 1
  omk_write "collect the display runtime into $R/usr/lib/omarkable/vendor with the bridge's collector" do_collect_vendor "$R" || return 1
  omk_write "per-device system config in $R: a new machine-id, the reMarkable's time zone, fstab (/ = $dev only)" \
    do_system_config_device "$R" "$dev" || return 1
  omk_write "copy /home/root/.ssh/authorized_keys to $R/root/.ssh (and light-mode settings when there are any)" do_keys_and_state "$R" || return 1
  omk_write "generate the slot's own SSH host key (ed25519) in $R/etc/ssh; the computer pins its public half" do_host_key "$R" || return 1
  omk_write "convert the Wi-Fi networks saved on the stock OS into $R/var/lib/iwd (mode 0600)" do_wifi "$R" || return 1
  omk_write "make the pacman keyring here: a new master key, Arch Linux ARM's keys, Omarchy's public key (fingerprint $OMK_OMARCHY_KEY)" \
    do_keyring "$R" || return 1
  omk_write "record the stock pin and the sha256 manifest of every copied stock file" \
    do_stock_pin_manifest "$R" || return 1
  omk_write "$(kernel_apply_text "$R")" kernel_apply "$R" "$kernel_opt" || return 1
  omk_check "the stage: stock files byte-identical, the $kernel_opt kernel matching its manifest, init is systemd, fstab names only $dev, root key login possible, every full-mode program present and enabled" \
    verify_tree "$R" "$kernel" || return 1
  omk_check "the stage fits the budget of $OMK_MAX_USED_BYTES bytes" do_size_check "$R" || return 1
  omk_write "build $OMK_IMAGE: ext4 of exactly $slot_bytes bytes with the stock root's feature set (mke2fs -d $R), e2fsck -fn, feature and size check, sha256 into $OMK_IMAGE_ENV" \
    do_build_image || return 1
}

prepare_steps() {
  [ -n "$from_image" ] && { prepare_steps_from_image; return $?; }
  R=$OMK_STAGE_ROOT
  dev=/dev/$OMK_TGT_DEV
  omk_write "copy the light-mode root $OMK_LIGHT_ROOT to $R (rsync -aHAX --numeric-ids --one-file-system --delete; leaves out the runtime trees, the stock-provided trees and everything in slim-paths.txt)" \
    do_stage_copy || return 1
  omk_write "in a chroot of $R only (never the light root): add $OMK_FULL_PKGS if missing, remove the packages in slim-packages.txt (the ?-marked ones only while over the budget), empty the package cache" \
    do_stage_packages || return 1
  omk_write "move the app directories of data-apps.txt ($(omk_data_apps_list "$OMK_DATA_APPS" | awk '{ printf "%s%s", s, $1; s = " " }')) out of $R into $OMK_STAGE_APPS, leaving empty mount points: storage puts them on the data partition and full mode binds them at every start" \
    do_data_apps "$R" || return 1
  omk_write "copy from the running stock slot, on the tablet: /boot (fitImage, u-boot.itb, SRK hash), /lib/modules/$kernel, /lib/firmware, /usr/share/remarkable (waveforms), /etc/modprobe.d/*.conf; and the panel bridge binary" \
    do_copy_stock "$R" "$kernel" || return 1
  omk_write "collect the display runtime (engine, Qt, stock glibc and loader, devconfig shim) into $R/usr/lib/omarkable/vendor with the bridge's collector" \
    do_collect_vendor "$R" || return 1
  omk_write "copy the full-mode overlay and the slot library into $R, owned by root" do_overlay "$R" || return 1
  omk_write "system config in $R: empty machine-id, hostname, fstab (/ = $dev only), pacman guard, resolv.conf to systemd-resolved, root without a locked password field (key logins), masks ($OMK_MASK_IN_FULL; generators $OMK_MASK_GENERATORS), enable $OMK_ENABLE_IN_FULL" \
    do_system_config "$R" "$dev" || return 1
  omk_write "copy /home/root/.ssh/authorized_keys to $R/root/.ssh and the light-mode settings from $OMK_HOME/state to $R/var/lib/omarkable/state" \
    do_keys_and_state "$R" || return 1
  omk_write "generate the slot's own SSH host key (ed25519) in $R/etc/ssh; its public half goes into image.env and the install marker for the computer to pin" \
    do_host_key "$R" || return 1
  omk_write "convert the Wi-Fi networks saved on the stock OS ($OMK_NM_DIR) into $R/var/lib/iwd (mode 0600)" do_wifi "$R" || return 1
  omk_write "record the stock pin, the sha256 manifest of every copied stock file, and the left-out list in $R/usr/lib/omarkable/full/" \
    do_stock_pieces || return 1
  omk_write "$(kernel_apply_text "$R")" kernel_apply "$R" "$kernel_opt" || return 1
  omk_check "the stage: stock files byte-identical, the $kernel_opt kernel matching its manifest, init is systemd, fstab names only $dev, root key login possible, every full-mode program present and enabled" \
    verify_tree "$R" "$kernel" || return 1
  omk_check "the stage fits the budget of $OMK_MAX_USED_BYTES bytes" do_size_check "$R" || return 1
  omk_write "build $OMK_IMAGE: ext4 of exactly $slot_bytes bytes with the stock root's feature set (mke2fs -d $R), e2fsck -fn, feature and size check, sha256 into $OMK_IMAGE_ENV" \
    do_build_image || return 1
}

# ---------------------------------------------------------------- install helpers
updater_restart_list=
record_updater_state() {
  updater_restart_list=
  for u in swupdate.service update-engine.service; do
    systemctl -q is-active "$u" 2>/dev/null && updater_restart_list="$updater_restart_list $u"
  done
  return 0
}
restore_updater() {
  # shellcheck disable=SC2086
  systemctl unmask --runtime $OMK_UPDATER_UNITS >/dev/null 2>&1 || true
  # shellcheck disable=SC2086
  [ -n "$updater_restart_list" ] && systemctl start $updater_restart_list >/dev/null 2>&1 || true
}

# Exit traps run under set -e: one failing command ends the trap before the lock is removed and
# turns a finished run into a failed exit code. On the tablet (2026-12-25) a successful install
# left the lock behind because its trap's umount of the already unmounted verify mount failed,
# and the next command refused to run. Every step of a trap ends in || true.
install_cleanup() {
  verify_release || true
  restore_updater || true
  run_dirs_tidy || true
  rm -f "$OMK_LOCK" || true
}
set_install_trap() {
  # shellcheck disable=SC2154  # rc is assigned inside the trap string
  trap 'rc=$?; install_cleanup; exit $rc' EXIT INT TERM HUP
}

check_no_update() { [ "$(lp swu_status)" = 0 ] || { echo "a stock update became pending" >&2; return 1; }; }
check_target_idle() { if omk_block_busy "$1"; then return 1; fi; omk_node_matches "$1"; }
check_image() { [ "$(sha_of "$OMK_IMAGE")" = "$img_sha" ] || { echo "$OMK_IMAGE does not match the sha256 prepare recorded" >&2; return 1; }; }

# Back up the inactive slot unless what it holds is already saved: an existing backup with the
# same bytes, exactly the image we installed last time (never started), or a partial write of
# ours from an interrupted install.
do_backup_if_needed() {   # dev file
  dev=$1; file=$2
  raw=$(dd if="$dev" bs=4M 2>/dev/null | sha_stream)
  [ -n "$raw" ] || { echo "could not read $dev" >&2; return 1; }
  for s in "$OMK_FULL_DIR"/backup/root_"$OMK_TGT_SLOT"-*.img.gz.sha256; do
    [ -f "$s" ] && [ "$(cut -d' ' -f1 "$s")" = "$raw" ] && { echo "backup: $dev is already saved in ${s%.sha256}"; return 0; }
  done
  if [ -f "$OMK_FULL_DIR/state/installing-root_$OMK_TGT_SLOT.env" ]; then
    echo "backup: skipped, $dev holds a partial write from an interrupted install"; return 0
  fi
  if backup_skippable; then
    echo "backup: skipped as chosen: $dev holds a reMarkable release; the reMarkable OS stays on root_$OMK_RUN_SLOT, and the uninstaller rebuilds root_$OMK_TGT_SLOT from it (uninstall --from running)"
    return 0
  fi
  [ "$backup_choice" = skip ] && echo "backup: $dev does not hold a reMarkable release ($(target_os)), so it is backed up although --backup skip was given"
  last=$OMK_FULL_DIR/state/installed-root_$OMK_TGT_SLOT.env.prev
  if [ -f "$last" ] && [ "$(env_get "$last" image_sha256)" = "$raw" ]; then
    echo "backup: skipped, $dev holds exactly the image installed before (never started)"; return 0
  fi
  dd if="$dev" bs=4M 2>/dev/null | gzip_fast > "$file.partial" || { rm -f "$file.partial"; return 1; }
  back=$(gunzip -c "$file.partial" | sha_stream)
  [ "$raw" = "$back" ] || { echo "backup does not decompress to the slot's bytes" >&2; rm -f "$file.partial"; return 1; }
  mv "$file.partial" "$file" || return 1
  printf '%s  raw-%s\n' "$raw" "$(basename "$dev")" > "$file.sha256"
  sync
  echo "backup: $file ($(du -k "$file" | cut -f1) KiB, sha256 of the slot $raw)"
}

# --backup skip leaves the backup out only when the slot holds a reMarkable release (target_os reads
# it read-only, ro,noload): the uninstaller can then rebuild the slot from the running reMarkable slot.
backup_skippable() {
  [ "$backup_choice" = skip ] && [ "$(target_os)" = stock ]
}

begin_write() {   # markers: the slot is about to hold a partial write
  m=$OMK_FULL_DIR/state/installed-root_$OMK_TGT_SLOT.env
  [ -f "$m" ] && { mv "$m" "$m.prev" || return 1; }
  { echo "slot=$OMK_TGT_SLOT"; echo "image_sha256=$img_sha"; echo "started_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; } \
    > "$OMK_FULL_DIR/state/installing-root_$OMK_TGT_SLOT.env" && sync
}

do_write_image() {   # dev
  dd if="$OMK_IMAGE" of="$1" bs=4M conv=fsync 2>/dev/null || return 1
  sync
}

check_readback() {   # dev
  got=$(dd if="$1" bs=4M 2>/dev/null | sha_stream)
  [ "$got" = "$img_sha" ] || { echo "$1 reads back as $got, the image is $img_sha" >&2; return 1; }
}

verify_slot_mounted() {   # dev: mount read-only without journal replay, check the tree, unmount
  mkdir -p "$OMK_VERIFY_MNT" || return 1
  mount -t ext4 -o ro,noload "$1" "$OMK_VERIFY_MNT" || return 1
  rc=0
  verify_tree "$OMK_VERIFY_MNT" "$kernel" || rc=1
  verify_release || rc=1
  return "$rc"
}

write_marker() {
  {
    echo "slot=$OMK_TGT_SLOT"
    echo "device=/dev/$OMK_TGT_DEV"
    echo "stock_os=$os_version"
    echo "fitimage_sha256=$fit_sha"
    echo "image_sha256=$img_sha"
    # full mode's SSH host key, for the computer to pin before the first start (host installer)
    echo "host_key_ed25519=$(env_get "$OMK_IMAGE_ENV" host_key_ed25519)"
    echo "installed_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "omarkable_version=$(head -n 1 "$OMK_STAGE_ROOT/usr/local/share/omarkable/VERSION" 2>/dev/null)"
  } > "$OMK_FULL_DIR/state/installed-root_$OMK_TGT_SLOT.env" || return 1
  rm -f "$OMK_FULL_DIR/state/installing-root_$OMK_TGT_SLOT.env"
  sync
}

install_steps() {
  # set -e does not apply inside a function called from `||`, so every step ends in
  # `|| return 1`: the first failed write stops the run.
  dev=/dev/$OMK_TGT_DEV
  bk=$(backup_path)
  # shellcheck disable=SC2086
  omk_write "stop the stock updater for this session only (masks live in /run and vanish at reboot): $OMK_UPDATER_UNITS" \
    systemctl mask --runtime --now $OMK_UPDATER_UNITS || return 1
  omk_check "no stock update became pending (swu_status=0)" check_no_update || return 1
  omk_write "create $OMK_FULL_DIR/backup and state" mkdir -p "$OMK_FULL_DIR/backup" "$OMK_FULL_DIR/state" || return 1
  omk_check "$OMK_IMAGE still has sha256 $img_sha" check_image || return 1
  omk_write "back up all of $dev (root_$OMK_TGT_SLOT) to $bk (dd | gzip -1, verified by gunzip | sha256), unless its bytes are already saved, it holds exactly the image installed before, or a partial write of ours$( [ "$backup_choice" = skip ] && echo "; and (--backup skip) only if it does not hold the reMarkable OS, which the uninstaller rebuilds from root_$OMK_RUN_SLOT")" \
    do_backup_if_needed "$dev" "$bk" || return 1
  omk_check "$dev is not mounted, not swap, not held, not open, and its device node is the partition sysfs describes" \
    check_target_idle "$OMK_TGT_DEV" || return 1
  omk_write "mark root_$OMK_TGT_SLOT as being written ($OMK_FULL_DIR/state/installing-root_$OMK_TGT_SLOT.env)" begin_write || return 1
  omk_write "write the image to $dev (root_$OMK_TGT_SLOT, the inactive slot): dd if=$OMK_IMAGE of=$dev bs=4M conv=fsync" \
    do_write_image "$dev" || return 1
  omk_check "$dev reads back with the image's sha256 $img_sha" check_readback "$dev" || return 1
  omk_check "$dev mounted read-only (ro,noload): stock files byte-identical, init is systemd, fstab names only $dev, full-mode programs present" \
    verify_slot_mounted "$dev" || return 1
  omk_write "restart the stock updater for this session" restore_updater || return 1
  omk_write "write $OMK_FULL_DIR/state/installed-root_$OMK_TGT_SLOT.env (what was installed, for switch and status)" write_marker || return 1
  auto_update_step || return 1
}

# ---------------------------------------------------------------- the kernel of an omarkable slot
# A slot starts /boot/fitImage. With the stock kernel that is reMarkable's file byte for byte; with
# omarkable's kernel it is the pinned release's fitImage, its modules sit next to the stock ones in
# /usr/lib/modules/<release>, and the stock kernel stays in the slot as /boot/fitImage.stock (the
# way back from either side). What the slot holds is recorded in the slot itself:
#   usr/lib/omarkable/full/stock-manifest.sha256  the stock files prepare copied, never rewritten
#   usr/lib/omarkable/full/kernel.env             kernel=stock|omarkable|omarkable-gpu, its release, the sha256
#                                                  of the fitImage it starts, the module trees
#   usr/lib/omarkable/full/kernel-manifest.sha256 sha256 of boot/fitImage and, for omarkable's
#                                                  kernel, of every file of its module tree
# A slot from before the kernel choice has no kernel.env; it counts as the stock kernel.
# omarkable-gpu is omarkable's kernel with the same modules, started from the release's
# fitImage-gpu (the device trees that switch the GPU on); everything else is as for omarkable.
# kernel set writes kernel-pending.env first and removes it last, so an interrupted change is seen.

kdir() { echo "$1/usr/lib/omarkable/full"; }
flush() { sync 2>/dev/null || true; }   # a flush to the card; never a reason to stop on its own
skc_ignore_pending=0
pin() { env_get "$OMK_KERNEL_PIN" "$1"; }
is_sha() { case $1 in *[!0-9a-f]*) return 1 ;; esac; [ ${#1} = 64 ]; }
# omarkable kernel releases look like 6.12.49-omarkable-3.29.1.0; nothing else is ever removed.
is_omk_release() { case $1 in '' | */* | *..* | *[!A-Za-z0-9._+-]*) return 1 ;; *-omarkable-*) return 0 ;; *) return 1 ;; esac; }
is_plain_name() { case $1 in '' | */* | .*) return 1 ;; *) return 0 ;; esac; }
# omarkable's own kernels (with its module tree and the stock kernel kept as fitImage.stock)
is_omk_kernel() { case $1 in omarkable | omarkable-gpu) return 0 ;; *) return 1 ;; esac; }
# The pin keys of the fitImage a kernel choice starts: OMK_KERNEL_FITIMAGE or OMK_KERNEL_GPU_FITIMAGE.
fit_key() { if [ "$1" = omarkable-gpu ]; then echo OMK_KERNEL_GPU_FITIMAGE; else echo OMK_KERNEL_FITIMAGE; fi; }

# Which side runs this: the reMarkable OS (stock), or omarkable full mode (full).
detect_side() {
  if grep -q '^NAME="Codex Linux"' "$S/etc/os-release" 2>/dev/null; then echo stock
  elif grep -q '^ID=omarkable' "$S/etc/os-release" 2>/dev/null && [ -f "$(kdir "$S")/stock-pin.env" ]; then echo full
  else echo unknown; fi
}

kernel_artifacts_dir() {
  if [ -n "$kernel_artifacts" ]; then echo "$kernel_artifacts"
  elif [ "$(detect_side)" = full ]; then echo "$S/var/lib/omarkable/kernel/$(pin OMK_KERNEL_TAG)"
  else echo "$OMK_FULL_DIR/kernel/$(pin OMK_KERNEL_TAG)"; fi
}

# Every member of the modules tarball lies under lib/modules/<release>/, no "..": it is unpacked
# into a staging directory and only that one release directory is moved into the slot (never
# tar -C /, which would replace the merged-usr /lib symlink).
modules_tar_ok() {   # tarball release
  tar -tzf "$1" 2>/dev/null | awk -v r="$2" '
    { n++; p = $0; sub(/^\.\//, "", p); sub(/\/$/, "", p)
      if (p == "" || p == "." || p == "lib" || p == "lib/modules" || p == "lib/modules/" r) next
      if (index(p, "lib/modules/" r "/") != 1 || p ~ /(^|\/)\.\.(\/|$)/) bad = 1 }
    END { exit (n > 0 && !bad) ? 0 : 1 }'
}

# The pinned kernel and its files in the artifacts folder; plan lines and blockers.
kernel_pin_inventory() {   # stock kernel release of the slot or of the running stock OS
  if [ ! -f "$OMK_KERNEL_PIN" ]; then block "no kernel pin ($OMK_KERNEL_PIN); the payload is incomplete"; return 0; fi
  ktag=$(pin OMK_KERNEL_TAG); krel=$(pin OMK_KERNEL_RELEASE); kfk=$(fit_key "$kernel_opt")
  kfit_name=$(pin "$kfk"); kfit_sha=$(pin "${kfk}_SHA256"); kfit_bytes=$(pin "${kfk}_BYTES")
  if [ "$kernel_opt" = omarkable-gpu ] && [ -z "$kfit_name$kfit_sha" ]; then
    block "the kernel pin $OMK_KERNEL_PIN names no GPU fitImage (OMK_KERNEL_GPU_FITIMAGE); this release of omarkable cannot start the GPU kernel"; return 0
  fi
  kmod_name=$(pin OMK_KERNEL_MODULES); kmod_sha=$(pin OMK_KERNEL_MODULES_SHA256); kmod_bytes=$(pin OMK_KERNEL_MODULES_BYTES)
  if ! is_omk_release "$krel" || ! is_sha "$kfit_sha" || ! is_sha "$kmod_sha" || ! is_plain_name "$kfit_name" || ! is_plain_name "$kmod_name" \
      || ! is_plain_name "$ktag"; then
    block "the kernel pin $OMK_KERNEL_PIN is malformed"; return 0
  fi
  echo "kernel_pin=$ktag ($krel, built beside the stock kernel $(pin OMK_KERNEL_STOCK_RELEASE))"
  echo "kernel_fitimage=$kfit_name sha256 $kfit_sha"
  echo "kernel_modules=$kmod_name sha256 $kmod_sha"
  [ "$(pin OMK_KERNEL_STOCK_RELEASE)" = "$1" ] \
    || block "omarkable's kernel $ktag was built from the source of the stock kernel $(pin OMK_KERNEL_STOCK_RELEASE); this slot's stock kernel is $1"
  kart=$(kernel_artifacts_dir); echo "kernel_artifacts=$kart"
  if [ ! -f "$kart/$kfit_name" ] || [ ! -f "$kart/$kmod_name" ]; then
    block "omarkable's kernel files are not in $kart ($kfit_name, $kmod_name); the host installer copies them (./install-omarchy-full.sh), or copy them there from https://github.com/$(pin OMK_KERNEL_REPO)/releases/tag/$ktag; or choose reMarkable's kernel with --kernel stock"
    return 0
  fi
  [ "$(file_size "$kart/$kfit_name")" = "$kfit_bytes" ] && [ "$(sha_of "$kart/$kfit_name")" = "$kfit_sha" ] \
    || block "$kart/$kfit_name is not the pinned $kfit_name (sha256 $kfit_sha, $kfit_bytes bytes)"
  [ "$(file_size "$kart/$kmod_name")" = "$kmod_bytes" ] && [ "$(sha_of "$kart/$kmod_name")" = "$kmod_sha" ] \
    || block "$kart/$kmod_name is not the pinned modules tarball (sha256 $kmod_sha, $kmod_bytes bytes)"
  modules_tar_ok "$kart/$kmod_name" "$krel" || block "$kart/$kmod_name holds files outside lib/modules/$krel/"
  have tar || block "missing tool: tar"
  have gzip || block "missing tool: gzip"
  return 0
}

# The slot's kernel matches its own records: either kernel is accepted, as long as what it starts
# is what kernel.env and kernel-manifest.sha256 say, the stock files are what prepare copied, and
# with omarkable's kernel the stock kernel is still there as boot/fitImage.stock. Prints the
# kernel (stock, omarkable) on success; the reason on stderr otherwise. WANT, when given, must match.
slot_kernel_check() {   # tree [want]
  _t=$1; _d=$(kdir "$1")
  _sfit=$(env_get "$_d/stock-pin.env" fitimage_sha256)
  is_sha "$_sfit" || { echo "no stock-pin.env with the stock kernel's sha256 in $_d" >&2; return 1; }
  if [ -f "$_d/kernel-pending.env" ] && [ "$skc_ignore_pending" != 1 ]; then
    echo "a kernel change was interrupted ($_d/kernel-pending.env); run kernel set again" >&2; return 1
  fi
  [ -f "$_d/stock-manifest.sha256" ] || { echo "no stock-manifest.sha256 in $_d" >&2; return 1; }
  [ "$(awk '$2 == "boot/fitImage" { print $1 }' "$_d/stock-manifest.sha256")" = "$_sfit" ] \
    || { echo "stock-manifest.sha256 and stock-pin.env disagree about the stock kernel" >&2; return 1; }
  # The stock files other than the kernel the slot starts: byte-identical to what prepare copied.
  grep -v '  boot/fitImage$' "$_d/stock-manifest.sha256" | (cd "$_t/" && sha256sum -c - >/dev/null 2>&1) \
    || { echo "stock files in $_t differ from stock-manifest.sha256" >&2; return 1; }
  _fit=$(sha_of "$_t/boot/fitImage")
  if [ ! -f "$_d/kernel.env" ]; then
    [ "$_fit" = "$_sfit" ] || { echo "boot/fitImage (sha256 $_fit) is not the stock kernel, and the slot records no kernel choice (no kernel.env); record it with: kernel set omarkable, or put the stock kernel back with: kernel set stock" >&2; return 1; }
    _k=stock
  else
    _k=$(env_get "$_d/kernel.env" kernel)
    case $_k in stock | omarkable | omarkable-gpu) ;; *) echo "kernel.env names no kernel ('$_k')" >&2; return 1 ;; esac
    [ "$(env_get "$_d/kernel.env" fitimage_sha256)" = "$(awk '$2 == "boot/fitImage" { print $1 }' "$_d/kernel-manifest.sha256" 2>/dev/null)" ] \
      || { echo "kernel.env and kernel-manifest.sha256 disagree about boot/fitImage" >&2; return 1; }
    (cd "$_t/" && sha256sum -c usr/lib/omarkable/full/kernel-manifest.sha256 >/dev/null 2>&1) \
      || { echo "the kernel files in $_t differ from kernel-manifest.sha256 (boot/fitImage sha256 $_fit)" >&2; return 1; }
    if [ "$_k" = stock ]; then
      [ "$_fit" = "$_sfit" ] || { echo "kernel.env says stock, but boot/fitImage is not the stock kernel" >&2; return 1; }
    else
      [ "$_fit" != "$_sfit" ] || { echo "kernel.env says $_k, but boot/fitImage is the stock kernel" >&2; return 1; }
      [ "$(sha_of "$_t/boot/fitImage.stock")" = "$_sfit" ] || { echo "the stock kernel is not kept as boot/fitImage.stock (the way back)" >&2; return 1; }
      _r=$(env_get "$_d/kernel.env" kernel_release)
      is_omk_release "$_r" || { echo "kernel.env names no omarkable kernel release ('$_r')" >&2; return 1; }
      grep -q "  usr/lib/modules/$_r/modules.dep\$" "$_d/kernel-manifest.sha256" \
        || { echo "kernel-manifest.sha256 does not cover the module tree usr/lib/modules/$_r" >&2; return 1; }
    fi
  fi
  if [ -n "${2:-}" ] && [ "$2" != "$_k" ]; then echo "the slot holds the $_k kernel, expected $2" >&2; return 1; fi
  echo "$_k"
}

# Plan lines describing the kernel a slot tree holds now.
kernel_describe() {   # tree
  _d=$(kdir "$1")
  if [ -f "$_d/kernel.env" ]; then
    echo "slot_kernel=$(env_get "$_d/kernel.env" kernel) $(env_get "$_d/kernel.env" kernel_release) (fitImage sha256 $(env_get "$_d/kernel.env" fitimage_sha256))"
    _tag=$(env_get "$_d/kernel.env" kernel_tag); [ -n "$_tag" ] && echo "slot_kernel_tag=$_tag"
    echo "slot_module_trees=$(env_get "$_d/kernel.env" module_trees)"
  else
    echo "slot_kernel=unrecorded (no kernel.env; a slot prepared before the kernel choice counts as the stock kernel)"
  fi
  if _why=$(slot_kernel_check "$1" 2>&1 >/dev/null); then echo "slot_kernel_check=ok"; else echo "slot_kernel_check=FAILED: $_why"; fi
  return 0
}

# A copy of the stock kernel (sha256 from the slot's stock-pin.env): the slot's own fitImage.stock or
# fitImage, or on the reMarkable side the running stock slot's /boot/fitImage (the same release).
stock_fit_source() {   # tree
  _sf=$(env_get "$(kdir "$1")/stock-pin.env" fitimage_sha256)
  for _c in "$1/boot/fitImage.stock" "$1/boot/fitImage"; do
    [ "$(sha_of "$_c")" = "$_sf" ] && { echo "$_c"; return 0; }
  done
  if [ "$(detect_side)" = stock ] && [ "$(sha_of "$S/boot/fitImage")" = "$_sf" ]; then echo "$S/boot/fitImage"; return 0; fi
  return 1
}

# Put WANT's kernel into TREE (a prepare stage, the omarkable slot mounted read-write, or / in full
# mode), with its records. New pieces are written next to the old ones and verified, then renamed
# into place one by one; the previous fitImage and records stay as hard links until the result
# checks out against its own manifest, and come back if it does not.
kernel_apply() {   # tree want
  ka_t=$1; ka_want=$2; ka_d=$(kdir "$1")
  ka_sfit=$(env_get "$ka_d/stock-pin.env" fitimage_sha256); ka_srel=$(env_get "$ka_d/stock-pin.env" kernel_release)
  is_sha "$ka_sfit" && [ -n "$ka_srel" ] || { echo "no stock-pin.env in $ka_d" >&2; return 1; }
  case $ka_t in *..*) echo "refusing tree $ka_t" >&2; return 1 ;; esac
  ka_oldrel=$(env_get "$ka_d/kernel.env" kernel_release); ka_oldtrees=$(env_get "$ka_d/kernel.env" module_trees)
  ka_m=$ka_t/usr/lib/modules
  rm -rf "$ka_t/boot/fitImage.new" "$ka_t/boot/fitImage.stock.new" "$ka_d/kernel.env.new" "$ka_d/kernel-manifest.sha256.new" \
    "$ka_m/.omk-stage" "$ka_m/.omk-old" || return 1
  ka_new_tree=0; ka_made_stock=0
  if is_omk_kernel "$ka_want"; then
    ka_rel=$(pin OMK_KERNEL_RELEASE); ka_tag=$(pin OMK_KERNEL_TAG); ka_art=$(kernel_artifacts_dir); ka_fk=$(fit_key "$ka_want")
    ka_fitname=$(pin "$ka_fk"); ka_fit=$ka_art/$ka_fitname; ka_mod=$ka_art/$(pin OMK_KERNEL_MODULES); ka_fitsha=$(pin "${ka_fk}_SHA256")
    is_omk_release "$ka_rel" && [ "$ka_rel" != "$ka_srel" ] || { echo "the pin names no omarkable kernel release" >&2; ka_abort; return 1; }
    is_plain_name "$ka_fitname" && is_sha "$ka_fitsha" || { echo "the pin names no fitImage for the $ka_want kernel ($ka_fk)" >&2; ka_abort; return 1; }
    [ "$(sha_of "$ka_fit")" = "$ka_fitsha" ] || { echo "$ka_fit is not the pinned $ka_fitname" >&2; ka_abort; return 1; }
    [ "$(sha_of "$ka_mod")" = "$(pin OMK_KERNEL_MODULES_SHA256)" ] || { echo "$ka_mod is not the pinned modules tarball" >&2; ka_abort; return 1; }
    modules_tar_ok "$ka_mod" "$ka_rel" || { echo "$ka_mod holds files outside lib/modules/$ka_rel/" >&2; ka_abort; return 1; }
    # the stock kernel stays in the slot as the way back
    if [ "$(sha_of "$ka_t/boot/fitImage.stock")" != "$ka_sfit" ]; then
      ka_src=$(stock_fit_source "$ka_t") || { echo "no copy of the stock kernel (sha256 $ka_sfit) to keep as boot/fitImage.stock" >&2; ka_abort; return 1; }
      cp "$ka_src" "$ka_t/boot/fitImage.stock.new" && flush && [ "$(sha_of "$ka_t/boot/fitImage.stock.new")" = "$ka_sfit" ] \
        && mv "$ka_t/boot/fitImage.stock.new" "$ka_t/boot/fitImage.stock" || { echo "could not keep the stock kernel as boot/fitImage.stock" >&2; ka_abort; return 1; }
      ka_made_stock=1
    fi
    if [ "$(sha_of "$ka_t/boot/fitImage")" != "$ka_fitsha" ]; then
      cp "$ka_fit" "$ka_t/boot/fitImage.new" && flush && [ "$(sha_of "$ka_t/boot/fitImage.new")" = "$ka_fitsha" ] \
        || { echo "copying the fitImage into $ka_t/boot failed" >&2; ka_abort; return 1; }
    fi
    mkdir -p "$ka_m/.omk-stage" && tar -xzf "$ka_mod" -C "$ka_m/.omk-stage" || { echo "unpacking $ka_mod failed" >&2; ka_abort; return 1; }
    [ -f "$ka_m/.omk-stage/lib/modules/$ka_rel/modules.dep" ] && [ -z "$(find "$ka_m/.omk-stage" ! -type f ! -type d)" ] \
      || { echo "$ka_mod did not unpack to lib/modules/$ka_rel with plain files only" >&2; ka_abort; return 1; }
    [ "$(id -u)" = 0 ] && { chown -R 0:0 "$ka_m/.omk-stage" || { ka_abort; return 1; }; }
    ka_newfit=$ka_fitsha; ka_trees="$ka_srel $ka_rel"
  else
    ka_rel=$ka_srel; ka_tag=
    if [ "$(sha_of "$ka_t/boot/fitImage")" != "$ka_sfit" ]; then
      ka_src=$(stock_fit_source "$ka_t") || { echo "no copy of the stock kernel (sha256 $ka_sfit): neither $ka_t/boot/fitImage.stock nor, on the reMarkable side, its own /boot/fitImage" >&2; ka_abort; return 1; }
      cp "$ka_src" "$ka_t/boot/fitImage.new" && flush && [ "$(sha_of "$ka_t/boot/fitImage.new")" = "$ka_sfit" ] \
        || { echo "copying the stock fitImage into $ka_t/boot failed" >&2; ka_abort; return 1; }
    fi
    ka_newfit=$ka_sfit; ka_trees=$ka_srel
  fi
  # the new records, next to the old ones
  {
    echo "kernel=$ka_want"
    echo "kernel_release=$ka_rel"
    echo "fitimage_sha256=$ka_newfit"
    echo "stock_fitimage_sha256=$ka_sfit"
    echo "kernel_tag=$ka_tag"
    echo "module_trees=$ka_trees"
    echo "changed_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$ka_d/kernel.env.new" || { ka_abort; return 1; }
  {
    printf '%s  boot/fitImage\n' "$ka_newfit"
    if is_omk_kernel "$ka_want"; then
      (cd "$ka_m/.omk-stage/lib/modules" && find "$ka_rel" -type f | LC_ALL=C sort | while IFS= read -r f; do
        printf '%s  usr/lib/modules/%s\n' "$(sha_of "$f")" "$f"; done)
    fi
  } > "$ka_d/kernel-manifest.sha256.new" || { ka_abort; return 1; }
  echo "kernel=$ka_want started_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$ka_d/kernel-pending.env" && flush || { ka_abort; return 1; }
  # the swap: each rename is atomic, the old pieces stay reachable until the check passed
  for f in "$ka_t/boot/fitImage" "$ka_d/kernel.env" "$ka_d/kernel-manifest.sha256"; do
    rm -f "$f.prev"; [ -f "$f" ] && { ln -f "$f" "$f.prev" || return 1; }
  done
  ka_ok=1
  if is_omk_kernel "$ka_want"; then
    if [ -e "$ka_m/$ka_rel" ]; then mv "$ka_m/$ka_rel" "$ka_m/.omk-old" || ka_ok=0; else ka_new_tree=1; fi
    [ "$ka_ok" = 1 ] && { mv "$ka_m/.omk-stage/lib/modules/$ka_rel" "$ka_m/$ka_rel" || ka_ok=0; }
  fi
  if [ "$ka_ok" = 1 ] && [ -f "$ka_t/boot/fitImage.new" ]; then mv "$ka_t/boot/fitImage.new" "$ka_t/boot/fitImage" || ka_ok=0; fi
  [ "$ka_ok" = 1 ] && { mv "$ka_d/kernel-manifest.sha256.new" "$ka_d/kernel-manifest.sha256" || ka_ok=0; }
  [ "$ka_ok" = 1 ] && { mv "$ka_d/kernel.env.new" "$ka_d/kernel.env" || ka_ok=0; }
  flush
  # test hook only (with OMK_FULL_SYSROOT): a check that fails after the swap, to prove the rollback
  if [ -n "$S" ] && [ "${OMK_FULL_TEST_KERNEL_FAIL:-}" = after-swap ]; then ka_ok=0; fi
  # The new state must check out against its own records (the pending marker aside, removed below).
  if [ "$ka_ok" = 1 ]; then
    skc_ignore_pending=1
    slot_kernel_check "$ka_t" "$ka_want" >/dev/null || ka_ok=0
    skc_ignore_pending=0
  fi
  if [ "$ka_ok" != 1 ]; then kernel_rollback; return 1; fi
  # what the previous kernel left that this one does not start: only omarkable module trees
  if [ "$ka_want" = stock ]; then
    rm -f "$ka_t/boot/fitImage.stock"
    for r in $ka_oldtrees $ka_oldrel $(pin OMK_KERNEL_RELEASE 2>/dev/null); do
      is_omk_release "$r" && [ "$r" != "$ka_srel" ] && [ -d "$ka_m/$r" ] && { rm -rf "${ka_m:?}/$r" || return 1; }
    done
  else
    for r in $ka_oldtrees $ka_oldrel; do
      is_omk_release "$r" && [ "$r" != "$ka_rel" ] && [ "$r" != "$ka_srel" ] && [ -d "$ka_m/$r" ] && { rm -rf "${ka_m:?}/$r" || return 1; }
    done
  fi
  rm -rf "$ka_m/.omk-stage" "$ka_m/.omk-old" && rm -f "$ka_t/boot/fitImage.prev" "$ka_d/kernel.env.prev" "$ka_d/kernel-manifest.sha256.prev" \
    && rm -f "$ka_d/kernel-pending.env" && flush || return 1
  echo "kernel: ${ka_t:-/} now starts the $ka_want kernel ($ka_rel, fitImage sha256 $ka_newfit)"
}

ka_abort() {   # a failure before the swap: remove what kernel_apply staged, the slot stays as it was
  rm -rf "$ka_m/.omk-stage" "$ka_t/boot/fitImage.new" "$ka_t/boot/fitImage.stock.new" "$ka_d/kernel.env.new" \
    "$ka_d/kernel-manifest.sha256.new"
  [ "$ka_made_stock" = 1 ] && rm -f "$ka_t/boot/fitImage.stock"
  flush
}
kernel_rollback() {   # after a failed kernel_apply swap: the previous fitImage, records and module tree
  echo "the kernel change did not check out; putting the previous kernel back" >&2
  [ -f "$ka_t/boot/fitImage.prev" ] && mv -f "$ka_t/boot/fitImage.prev" "$ka_t/boot/fitImage"
  for f in kernel.env kernel-manifest.sha256; do
    if [ -f "$ka_d/$f.prev" ]; then mv -f "$ka_d/$f.prev" "$ka_d/$f"; else rm -f "$ka_d/$f"; fi
  done
  if [ -d "$ka_m/.omk-old" ]; then rm -rf "${ka_m:?}/$ka_rel" && mv "$ka_m/.omk-old" "$ka_m/$ka_rel"
  elif [ "$ka_new_tree" = 1 ]; then rm -rf "${ka_m:?}/$ka_rel"; fi
  [ "$ka_made_stock" = 1 ] && rm -f "$ka_t/boot/fitImage.stock"
  rm -rf "$ka_m/.omk-stage" "$ka_t/boot/fitImage.new" "$ka_d/kernel.env.new" "$ka_d/kernel-manifest.sha256.new"
  flush
  rm -f "$ka_d/kernel-pending.env"
  if slot_kernel_check "$ka_t" >/dev/null; then
    echo "the previous kernel is back in $ka_t" >&2
  else
    echo "kernel=unknown rollback_failed_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$ka_d/kernel-pending.env"
    echo "CRITICAL: $ka_t does not match its records after the rollback; switch refuses this slot until kernel set runs again (kernel-pending.env)" >&2
  fi
  flush
}

# The tree of a slot, read-only: a ro,noload mount (never replays the journal) at $OMK_VERIFY_MNT,
# or under the test hook the fake tree $S/fake-mnt/<dev>. Runs FN TREE ARGS..., then unmounts.
with_slot_ro() {   # dev fn args...
  _wdev=$1; _wfn=$2; shift 2
  if [ -n "$S" ]; then
    [ -d "$S/fake-mnt/$_wdev" ] || { echo "cannot read /dev/$_wdev" >&2; return 1; }
    "$_wfn" "$S/fake-mnt/$_wdev" "$@"; return $?
  fi
  mkdir -p "$OMK_VERIFY_MNT" || return 1
  mount -t ext4 -o ro,noload "/dev/$_wdev" "$OMK_VERIFY_MNT" 2>/dev/null || { rmdir "$OMK_VERIFY_MNT" 2>/dev/null; echo "could not mount /dev/$_wdev read-only" >&2; return 1; }
  _wrc=0; "$_wfn" "$OMK_VERIFY_MNT" "$@" || _wrc=$?
  verify_release || true
  return "$_wrc"
}

kernel_apply_text() {   # tree as shown in the plan
  if is_omk_kernel "$kernel_opt"; then
    _fk=$(fit_key "$kernel_opt"); _what="omarkable's kernel"; [ "$kernel_opt" = omarkable-gpu ] && _what="omarkable's GPU kernel (the omarkable-gpu kernel: omarkable's kernel with the device trees that switch the GPU on)"
    echo "put $_what $(pin OMK_KERNEL_TAG) into $1: the stock fitImage kept as boot/fitImage.stock, boot/fitImage replaced by $(pin "$_fk") (sha256 $(pin "${_fk}_SHA256")) through fitImage.new and a rename, its modules unpacked into a staging folder and moved to usr/lib/modules/$(pin OMK_KERNEL_RELEASE), kernel.env and kernel-manifest.sha256 written; checked against them, the previous kernel put back if the check fails"
  else
    echo "record the stock kernel in $1: boot/fitImage = the stock fitImage (its sha256 from stock-pin.env; copied from boot/fitImage.stock when another kernel is there), omarkable's module trees and boot/fitImage.stock removed, kernel.env and kernel-manifest.sha256 written; checked against them, the previous kernel put back if the check fails"
  fi
}

# What the omarkable slot's kernel is now and whether the change can be made (plan lines).
kernel_tree_inventory() {   # tree
  _os=$(slot_os_in "$1"); echo "target_holds=$_os"
  [ "$_os" = omarkable ] || { block "root_${OMK_TGT_SLOT:-?} does not hold omarkable (it holds: $_os); kernel set changes only an installed omarkable slot"; return 0; }
  kernel_describe "$1"
  ks_srel=$(env_get "$(kdir "$1")/stock-pin.env" kernel_release); echo "slot_stock_kernel=$ks_srel"
  if is_omk_kernel "$kernel_opt"; then
    kernel_pin_inventory "$ks_srel"
    _free=$(df -Pk "$1/" 2>/dev/null | awk 'NR == 2 { print $4 }')
    [ "${_free:-0}" -ge 65536 ] 2>/dev/null || block "less than 64 MiB free in root_${OMK_TGT_SLOT:-?} for the new kernel and its modules"
  else
    stock_fit_source "$1" >/dev/null || block "no copy of the stock kernel (sha256 $(env_get "$(kdir "$1")/stock-pin.env" fitimage_sha256)) to put back: neither boot/fitImage.stock in the slot nor, on the reMarkable side, the running /boot/fitImage of the same release"
  fi
  ks_ready=1
  return 0
}

kernel_inventory_stock() {
  os_version=$(sed -n 's/^IMG_VERSION=//p' "$S/etc/os-release" | tr -d '"')
  echo "stock_os=Codex Linux $os_version"
  echo "kernel_release=$(omk_read "$S/proc/sys/kernel/osrelease" 2>/dev/null || echo "?")"
  if omk_identify_slots; then
    echo "running_slot=$OMK_RUN_SLOT (/dev/$OMK_RUN_DEV)"
    echo "target_slot=$OMK_TGT_SLOT (/dev/$OMK_TGT_DEV)"
  else
    block "the inactive slot could not be identified with certainty (see messages above)"; return 0
  fi
  [ "$(lp swu_status)" = 0 ] || block "a stock update is staged (swu_status=$(lp swu_status)); it writes root_$OMK_TGT_SLOT at the next reboot"
  [ -f "$OMK_FULL_DIR/state/installed-root_$OMK_TGT_SLOT.env" ] || block "nothing installed on root_$OMK_TGT_SLOT by this tool ($OMK_FULL_DIR/state/installed-root_$OMK_TGT_SLOT.env missing)"
  [ -f "$OMK_FULL_DIR/state/installing-root_$OMK_TGT_SLOT.env" ] && block "an install of root_$OMK_TGT_SLOT was interrupted; run install again"
  tgt_err=$(lp "root${OMK_TGT_SLOT}_errcnt"); echo "root${OMK_TGT_SLOT}_errcnt=$tgt_err"
  for t in tar gzip sha256sum mount umount sync systemctl df; do have "$t" || block "missing tool on the stock OS: $t"; done
  with_slot_ro "$OMK_TGT_DEV" kernel_tree_inventory || block "could not read root_$OMK_TGT_SLOT read-only"
  return 0
}

kernel_inventory_full() {
  _kd=$(kdir "$S")
  _oslot=$(env_get "$_kd/stock-pin.env" omarkable_slot); ks_stock_slot=$(env_get "$_kd/stock-pin.env" stock_slot)
  _rp=$(omk_root_part) || { block "root_part is unreadable"; return 0; }
  echo "running_slot=$_rp"
  [ "$_rp" = "$_oslot" ] || { block "this system is omarkable's slot root_$_oslot (stock-pin.env), but SPL started root_$_rp"; return 0; }
  _n=$(omk_slot_partno "$_rp")
  [ "$(omk_cmdline_root)" = "/dev/mmcblk0p$_n" ] || block "the kernel command line says root=$(omk_cmdline_root), not /dev/mmcblk0p$_n"
  [ "$(omk_root_majmin)" = "$(omk_block_majmin "mmcblk0p$_n")" ] || block "/ is not mounted from /dev/mmcblk0p$_n"
  OMK_RUN_SLOT=$_rp; OMK_TGT_SLOT=$_rp; OMK_RUN_DEV=mmcblk0p$_n; OMK_TGT_DEV=$OMK_RUN_DEV
  echo "target_slot=$_rp (/dev/$OMK_TGT_DEV, the running omarkable slot)"
  echo "running_kernel=$(omk_read "$S/proc/sys/kernel/osrelease" 2>/dev/null || echo "?")"
  _e=$(lp "root${_rp}_errcnt"); echo "root${_rp}_errcnt=$_e"
  [ "$_e" = 0 ] || block "this start of omarkable is not acknowledged yet (root${_rp}_errcnt=$_e); wait for omarkable-boot-ok (journalctl -u omarkable-boot-ok)"
  echo "swu_applied=$(lp swu_applied)"
  [ "$(lp swu_status)" = 0 ] || block "swu_status is $(lp swu_status), expected 0"
  [ "$(lp boot_flow)" = regular ] || block "boot_flow is $(lp boot_flow): a falcon start would reuse the device tree of the previous start; expected regular"
  # The way back: a failed start falls back to the other slot, which must hold the reMarkable OS.
  _sdev=mmcblk0p$(omk_slot_partno "$ks_stock_slot" 2>/dev/null)
  _so=$(with_slot_ro "$_sdev" slot_os_in 2>/dev/null) || _so=unreadable
  echo "stock_slot=root_$ks_stock_slot holds $_so"
  [ "$_so" = stock ] || block "root_$ks_stock_slot does not hold a readable reMarkable OS (it holds: $_so); a failed start would have no way back"
  for t in tar gzip sha256sum sync systemctl df; do have "$t" || block "missing tool: $t"; done
  kernel_tree_inventory "$S"
  return 0
}

kernel_steps_stock() {
  dev=/dev/$OMK_TGT_DEV
  # shellcheck disable=SC2086
  omk_write "stop the stock updater for this session only (runtime masks): $OMK_UPDATER_UNITS" systemctl mask --runtime --now $OMK_UPDATER_UNITS || return 1
  omk_check "no stock update became pending (swu_status=0)" check_no_update || return 1
  omk_check "$dev is not mounted, not swap, not held, not open, and its device node is the partition sysfs describes" \
    check_target_idle "$OMK_TGT_DEV" || return 1
  omk_write "mount $dev (root_$OMK_TGT_SLOT, omarkable's slot) read-write at $OMK_KERNEL_MNT" mount_kernel_rw "$dev" || return 1
  omk_write "$(kernel_apply_text "root_$OMK_TGT_SLOT ($OMK_KERNEL_MNT)")" kernel_apply "$OMK_KERNEL_MNT" "$kernel_opt" || return 1
  omk_write "sync and unmount $OMK_KERNEL_MNT" umount_kernel_mnt || return 1
  omk_check "$dev mounted read-only again starts the $kernel_opt kernel and matches its manifests" verify_slot_kernel "$OMK_TGT_DEV" || return 1
  if [ "$tgt_err" != 0 ]; then
    omk_lp_set "root${OMK_TGT_SLOT}_errcnt" 0 || return 1   # a failed start left it; switch arms one attempt again
  fi
  omk_write "restart the stock updater for this session" restore_updater || return 1
}
mount_kernel_rw() { mkdir -p "$OMK_KERNEL_MNT" && mount -t ext4 -o rw,noatime "$1" "$OMK_KERNEL_MNT"; }
umount_kernel_mnt() { sync; umount "$OMK_KERNEL_MNT"; }
verify_slot_kernel() { with_slot_ro "$1" slot_kernel_check "$kernel_opt" >/dev/null; }

kernel_steps_full() {
  rp=$OMK_RUN_SLOT
  # One attempt for the next start first: whatever happens below, an unacknowledged start of this
  # slot falls back to the reMarkable OS (a good start clears it, omarkable-boot-ok).
  omk_lp_set "root${rp}_errcnt" 2 || return 1
  if [ "$(lp swu_applied)" != 1 ]; then omk_lp_set swu_applied 1 || return 1; fi   # a fallback then leaves stock clean
  omk_write "$(kernel_apply_text "/ (root_$rp, running)")" kernel_apply "$S" "$kernel_opt" || return 1
  omk_write "sync and restart: the next start of root_$rp gets one attempt with the $kernel_opt kernel; unacknowledged, the tablet falls back to the reMarkable OS on root_$ks_stock_slot" \
    sh -c 'sync && systemctl reboot' || return 1
}

kernel_status_tree() {   # tree
  echo "slot_holds=$(slot_os_in "$1")"
  kernel_describe "$1"
  _fit=$(sha_of "$1/boot/fitImage")
  if [ -f "$OMK_KERNEL_PIN" ]; then
    echo "kernel_pin=$(pin OMK_KERNEL_TAG) $(pin OMK_KERNEL_RELEASE) (fitImage sha256 $(pin OMK_KERNEL_FITIMAGE_SHA256))"
    [ -n "$(pin OMK_KERNEL_GPU_FITIMAGE_SHA256)" ] && echo "kernel_pin_gpu=$(pin OMK_KERNEL_GPU_FITIMAGE) (sha256 $(pin OMK_KERNEL_GPU_FITIMAGE_SHA256))"
    if [ "$_fit" = "$(pin OMK_KERNEL_FITIMAGE_SHA256)" ]; then echo "slot_fitimage=the pinned omarkable kernel"
    elif [ -n "$(pin OMK_KERNEL_GPU_FITIMAGE_SHA256)" ] && [ "$_fit" = "$(pin OMK_KERNEL_GPU_FITIMAGE_SHA256)" ]; then echo "slot_fitimage=the pinned omarkable GPU kernel (fitImage-gpu)"
    elif [ "$_fit" = "$(env_get "$(kdir "$1")/stock-pin.env" fitimage_sha256)" ]; then echo "slot_fitimage=the stock kernel"
    else echo "slot_fitimage=neither the stock kernel nor the pinned one (sha256 $_fit)"; fi
  fi
  return 0
}
kernel_status() {
  side=$(detect_side); echo "side=$side"
  case $side in
    stock)
      if omk_identify_slots; then
        echo "omarkable_slot=root_$OMK_TGT_SLOT (/dev/$OMK_TGT_DEV)"
        with_slot_ro "$OMK_TGT_DEV" kernel_status_tree || echo "slot=unreadable"
      else echo "slots: not identified with certainty (normal while a switch is pending)"; fi ;;
    full)
      echo "running_kernel=$(omk_read "$S/proc/sys/kernel/osrelease" 2>/dev/null || echo "?")"
      echo "omarkable_slot=root_$(omk_root_part 2>/dev/null || echo "?") (running)"
      kernel_status_tree "$S" ;;
    *) echo "run this on the reMarkable OS or in omarkable full mode" >&2; return 3 ;;
  esac
}

# ---------------------------------------------------------------- the switch steps
# ---------------------------------------------------------------- reMarkable automatic updates
# The stock updater (swupdate in suricatta mode with polling off, driven over D-Bus by
# fakeupdateengine_service when xochitl asks) installs a new release into the slot the stock OS is
# NOT running from: `-e stable,copy2` from root_a. With omarkable there, an automatic update
# erases omarkable's slot. xochitl keeps the setting as [General] AutoUpdate in its config.
stock_auto_update() {   # prints on or off
  v=$(awk -F= '/^\[/ { g = $0; next } g == "[General]" && $1 == "AutoUpdate" { print $2 }' "$OMK_XOCHITL_CONF" 2>/dev/null | sed -n '1p')
  case $v in false) echo off ;; *) echo on ;; esac
}
auto_update_raw() {   # the raw [General] AutoUpdate value, empty when the key is absent
  awk -F= '/^\[/ { g = $0; next } g == "[General]" && $1 == "AutoUpdate" { print $2 }' "$OMK_XOCHITL_CONF" 2>/dev/null | sed -n '1p'
}
# Set [General] AutoUpdate to VALUE ('' removes the key, the factory state), keeping every other
# line of xochitl.conf; the file is replaced by a rename in the same folder.
write_auto_update_key() {
  f=$OMK_XOCHITL_CONF
  [ -f "$f" ] || { echo "no $f (has the reMarkable been set up?)" >&2; return 1; }
  awk -v val="$1" '
    /^\[/ { if (g == "[General]" && !done) { if (val != "") print "AutoUpdate=" val; done = 1 } g = $0; print; next }
    g == "[General]" && /^AutoUpdate=/ { if (!done) { if (val != "") print "AutoUpdate=" val; done = 1 } next }
    { print }
    END { if (!done && val != "") { if (g != "[General]") print "[General]"; print "AutoUpdate=" val } }' "$f" > "$f.omk" || return 1
  chmod --reference="$f" "$f.omk" 2>/dev/null || chmod 0644 "$f.omk"
  mv "$f.omk" "$f" || return 1
  sync || true
}
do_set_auto_update() {   # on|off: set [General] AutoUpdate, keep everything else, record the old value
  f=$OMK_XOCHITL_CONF
  [ -f "$f" ] || { echo "no $f (has the reMarkable been set up?)" >&2; return 1; }
  case $1 in off) val=false ;; on) val=true ;; *) return 1 ;; esac
  old=$(auto_update_raw)
  write_auto_update_key "$val" || return 1
  mkdir -p "$OMK_FULL_DIR/state" && { echo "auto_update=$1"; echo "previous=${old:-absent}"; echo "changed_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; } \
    > "$OMK_FULL_DIR/state/auto-update.env"
  sync || true
  echo "reMarkable automatic updates: $1 (AutoUpdate=$val in $f; takes effect when the reMarkable OS next starts)"
}
recorded_auto_update() { env_get "$OMK_FULL_DIR/state/auto-update.env" previous; }
# Put AutoUpdate back to the value recorded when omarkable switched it off (absent = remove the
# key, the factory default, which means on).
do_restore_auto_update() {
  prev=$(recorded_auto_update)
  case $prev in
    '') echo "reMarkable automatic updates: no value recorded; left as they are ($(stock_auto_update))"; return 0 ;;
    absent) want= ;;
    *[!A-Za-z0-9]*) echo "refusing the recorded AutoUpdate value '$prev'" >&2; return 1 ;;
    *) want=$prev ;;
  esac
  write_auto_update_key "$want" || return 1
  rm -f "$OMK_FULL_DIR/state/auto-update.env"
  echo "reMarkable automatic updates: back as they were (AutoUpdate ${want:-absent, the factory default: on}); takes effect when the reMarkable OS next starts"
}

# install and switch: while the reMarkable's automatic updates are on, the user decides.
auto_update_decision_check() {
  au=$(stock_auto_update); echo "stock_auto_update=$au"
  if [ "$au" = on ]; then
    case $auto_update_decision in
      off) echo "auto_update_decision=off" ;;
      keep) echo "auto_update_decision=keep: the next reMarkable update will erase omarkable's slot" ;;
      *) block "the reMarkable's automatic updates are on, and its updater writes new releases into root_${OMK_TGT_SLOT:-?} (omarkable's slot); decide: --auto-update off (recommended; undo with auto-update on) or --auto-update keep" ;;
    esac
  fi
  return 0
}
auto_update_step() {   # the write, when the user chose off
  if [ "$(stock_auto_update)" = on ] && [ "$auto_update_decision" = off ]; then
    omk_write "switch the reMarkable's automatic updates off: [General] AutoUpdate=false in $OMK_XOCHITL_CONF (old value in $OMK_FULL_DIR/state/auto-update.env)" \
      do_set_auto_update off || return 1
  fi
  return 0
}

switch_preflight() {
  m=$OMK_FULL_DIR/state/installed-root_$OMK_TGT_SLOT.env
  [ -f "$m" ] || { block "nothing installed on root_$OMK_TGT_SLOT by this tool ($m missing); run install first"; return 0; }
  [ -f "$OMK_FULL_DIR/state/installing-root_$OMK_TGT_SLOT.env" ] && block "an install of root_$OMK_TGT_SLOT was interrupted; run install again"
  grep -q "^fitimage_sha256=$fit_sha\$" "$m" || block "root_$OMK_TGT_SLOT was installed from another stock release; reinstall"
  # rm-sanity.timer clears swu_applied 60 s after a stock start; switching before it ran would
  # lose the flag that keeps a fallback from setting RESCUE on stock.
  auto_update_decision_check
  up=$(cut -d. -f1 "$S/proc/uptime" 2>/dev/null || echo 0)
  [ "$up" -ge 120 ] 2>/dev/null || block "the stock OS started $up s ago; wait until it has run for 2 minutes (its rm-sanity check runs at 60 s)"
  # Read-only look inside the slot (ro,noload never replays the journal; under the test hook the
  # fake tree $S/fake-mnt/<dev> when a test provides one).
  if [ -z "$S" ] || [ -d "$S/fake-mnt/$OMK_TGT_DEV" ]; then
    with_slot_ro "$OMK_TGT_DEV" switch_slot_checks || block "could not mount root_$OMK_TGT_SLOT read-only to check it"
  fi
}

# Inside the slot to be started: either kernel, as long as the slot matches its own manifests.
switch_slot_checks() {   # tree
  if _sk=$(slot_kernel_check "$1" 2>&1); then
    echo "slot_kernel=$_sk$( [ -f "$(kdir "$1")/kernel.env" ] && echo " $(env_get "$(kdir "$1")/kernel.env" kernel_release) (fitImage sha256 $(env_get "$(kdir "$1")/kernel.env" fitimage_sha256))")"
    is_omk_kernel "$_sk" && echo "note: root_$OMK_TGT_SLOT starts omarkable's kernel ($_sk); like every switch, its start gets one attempt, then the reMarkable OS"
  else
    block "root_$OMK_TGT_SLOT does not match its manifests: $_sk. Put a known kernel in place with: $0 kernel set stock (or omarkable), or reinstall"
  fi
  for f in usr/lib/omarkable/full/boot-ok usr/lib/omarkable/full/session usr/bin/omarkable-return-to-remarkable; do
    [ -x "$1/$f" ] || block "root_$OMK_TGT_SLOT has no /$f"
  done
  [ "$(sed -n 's/^omarkable_slot=//p' "$1/usr/lib/omarkable/full/stock-pin.env" 2>/dev/null)" = "$OMK_TGT_SLOT" ] \
    || block "root_$OMK_TGT_SLOT's stock-pin.env does not name it as the omarkable slot"
  return 0
}

switch_steps() {
  tgt=$OMK_TGT_SLOT; run=$OMK_RUN_SLOT
  # shellcheck disable=SC2086
  omk_write "stop the stock updater and block sleep and hibernation for this session (runtime masks): $OMK_UPDATER_UNITS $OMK_SLEEP_UNITS" \
    systemctl mask --runtime --now $OMK_UPDATER_UNITS $OMK_SLEEP_UNITS || return 1
  omk_write "save the boot state before the change to $OMK_FULL_DIR/state/boot-state-before-switch.env" save_boot_state || return 1
  auto_update_step || return 1
  omk_check "no stock update became pending (swu_status=0)" check_no_update || return 1
  omk_lp_set "root${tgt}_errcnt" 2 || return 1   # one attempt: SPL raises it to 3 for this start; unacknowledged, the next start falls back
  omk_lp_set swu_applied 1 || return 1           # a fallback then clears this flag instead of setting RESCUE
  if [ "$(lp boot_flow)" != regular ]; then omk_lp_set boot_flow regular || return 1; fi
  omk_select_slot "$tgt" || return 1
  omk_write "arm a 90 s watchdog (a transient systemd timer) that puts the selection, counter and flag back if the reboot does not happen" arm_switch_watchdog || return 1
  omk_write "sync and reboot into root_$tgt (stock stays on root_$run)" sh -c 'sync && systemctl reboot' || return 1
}

save_boot_state() { mkdir -p "$OMK_FULL_DIR/state" && omk_boot_state > "$OMK_FULL_DIR/state/boot-state-before-switch.env"; }

switch_rollback() {
  echo "rolling back the boot selection" >&2
  OMK_EXECUTE=1
  if omk_select_slot "$OMK_RUN_SLOT"; then
    omk_lp_set "root${OMK_TGT_SLOT}_errcnt" 0 || true
    omk_lp_set swu_applied 0 || true
  else
    # The selection may still point at our slot. Leave exactly one armed attempt and
    # swu_applied=1, so a failed start of our slot falls back to stock the way a failed vendor
    # update does (no RESCUE flag on stock).
    echo "CRITICAL: could not restore the boot selection; check: mmc extcsd read /dev/mmcblk0. Leaving root${OMK_TGT_SLOT}_errcnt=2 and swu_applied=1 so a failed start falls back cleanly" >&2
    omk_lp_set "root${OMK_TGT_SLOT}_errcnt" 2 || true
    omk_lp_set swu_applied 1 || true
  fi
  # shellcheck disable=SC2086
  systemctl unmask --runtime $OMK_UPDATER_UNITS $OMK_SLEEP_UNITS >/dev/null 2>&1 || true
}

arm_switch_watchdog() {
  w=$OMK_RUN_DIR/switch-watchdog.sh
  mkdir -p "$OMK_RUN_DIR" || return 1
  cat > "$w" <<EOF
#!/bin/sh
. '$OMK_SELF_DIR/lib/omk-slot.sh'
OMK_EXECUTE=1
[ "\$(omk_root_part)" = '$OMK_RUN_SLOT' ] || exit 0
if omk_select_slot '$OMK_RUN_SLOT'; then
  omk_lp_set 'root${OMK_TGT_SLOT}_errcnt' 0
  omk_lp_set swu_applied 0
fi
systemctl unmask --runtime $OMK_UPDATER_UNITS $OMK_SLEEP_UNITS
echo 'omarkable: switch watchdog restored the stock boot selection' > /dev/kmsg
EOF
  chmod 700 "$w" || return 1
  # Only a transient systemd timer outlives the SSH session that runs this; without it the
  # switch is refused (the trap rolls the selection back) rather than left unguarded.
  systemctl stop omarkable-switch-watchdog.timer omarkable-switch-watchdog.service >/dev/null 2>&1 || true
  systemctl reset-failed omarkable-switch-watchdog.service >/dev/null 2>&1 || true
  systemd-run --unit=omarkable-switch-watchdog --on-active=90 --timer-property=AccuracySec=1s /bin/sh "$w" >/dev/null 2>&1 \
    || { echo "could not arm the switch watchdog (systemd-run failed); not rebooting" >&2; return 1; }
}

# ---------------------------------------------------------------- restore
restore_steps() {
  dev=/dev/$OMK_TGT_DEV
  # shellcheck disable=SC2086
  omk_write "stop the stock updater for this session only (runtime masks): $OMK_UPDATER_UNITS" systemctl mask --runtime --now $OMK_UPDATER_UNITS || return 1
  omk_check "$dev is not mounted, not swap, not held, not open, and its device node is the partition sysfs describes" \
    check_target_idle "$OMK_TGT_DEV" || return 1
  omk_write "write the backup $backup_arg back to $dev (root_$OMK_TGT_SLOT): gunzip -c | dd of=$dev bs=4M conv=fsync, then compare the slot's sha256 with $backup_arg.sha256" \
    do_restore "$backup_arg" "$dev" || return 1
  omk_write "forget the omarkable install marker of root_$OMK_TGT_SLOT and restart the stock updater" \
    sh -c "rm -f '$OMK_FULL_DIR/state/installed-root_$OMK_TGT_SLOT.env' '$OMK_FULL_DIR/state/installing-root_$OMK_TGT_SLOT.env'" || return 1
  omk_write "restart the stock updater for this session" restore_updater || return 1
}
do_restore() {
  want=$(cut -d' ' -f1 "$1.sha256")
  gunzip -c "$1" | dd of="$2" bs=4M conv=fsync 2>/dev/null
  got=$(dd if="$2" bs=4M 2>/dev/null | sha_stream)
  [ "$got" = "$want" ] || { echo "restored slot does not match the backup" >&2; return 1; }
}

# ---------------------------------------------------------------- uninstall
# Leave full mode for good, from the stock OS: the inactive slot gets the reMarkable OS back,
# AutoUpdate goes back to the recorded value, and $OMK_FULL_DIR is removed. Never touches the boot
# selection (the stock OS already runs) or the eMMC boot partitions: the slot's bootloader copy in
# mmcblk0boot1 stays the one the vendor left there (it starts the 3.29.1.0 kernel; verified by
# full mode itself, docs/full-mode.md section 11).

# What the inactive slot holds: omarkable, stock or unknown (read-only; ro,noload never replays
# the journal). Test hook: with OMK_FULL_SYSROOT the slot's tree is $S/fake-mnt/<dev>.
slot_os_in() {   # tree
  _osr=$1/etc/os-release; [ -f "$_osr" ] || _osr=$1/usr/lib/os-release
  if grep -q '^ID=omarkable' "$_osr" 2>/dev/null || [ -f "$1/usr/lib/omarkable/full/stock-pin.env" ]; then echo omarkable
  elif grep -q '^NAME="Codex Linux"' "$_osr" 2>/dev/null && [ -s "$1/boot/fitImage" ]; then echo stock
  else echo unknown; fi
}
target_os() {
  if [ -n "$S" ]; then
    if [ -d "$S/fake-mnt/$OMK_TGT_DEV" ]; then slot_os_in "$S/fake-mnt/$OMK_TGT_DEV"; else echo unknown; fi
    return 0
  fi
  mkdir -p "$OMK_VERIFY_MNT" 2>/dev/null || { echo unknown; return 0; }
  mount -t ext4 -o ro,noload "/dev/$OMK_TGT_DEV" "$OMK_VERIFY_MNT" 2>/dev/null || { rmdir "$OMK_VERIFY_MNT" 2>/dev/null; echo unknown; return 0; }
  slot_os_in "$OMK_VERIFY_MNT"
  verify_release || true
}
# The oldest backup of the inactive slot (root_X-1 is the slot as it was before omarkable's first
# install; later numbers can hold an earlier omarkable system).
oldest_backup() {
  _n=1
  while [ "$_n" -le 99 ]; do
    _b=$OMK_FULL_DIR/backup/root_$OMK_TGT_SLOT-$_n.img.gz
    [ -f "$_b" ] && [ -f "$_b.sha256" ] && { echo "$_b"; return 0; }
    _n=$((_n + 1))
  done
  return 1
}

inventory_uninstall() {
  model=$(tr -d '\000' < "$S/proc/device-tree/model" 2>/dev/null || echo "?")
  echo "device_model=$model"
  [ "$model" = "reMarkable Ferrari" ] || block "not a reMarkable Paper Pro (model: $model)"
  os_name=$(sed -n 's/^NAME=//p' "$S/etc/os-release" | tr -d '"')
  [ "$os_name" = "Codex Linux" ] || { block "run this on the reMarkable OS (the stock OS), not in omarkable (NAME=$os_name); from omarkable: omarkable-reboot-to-remarkable"; return 0; }
  if omk_identify_slots; then
    echo "running_slot=$OMK_RUN_SLOT (/dev/$OMK_RUN_DEV)"
    echo "target_slot=$OMK_TGT_SLOT (/dev/$OMK_TGT_DEV)"
  else
    block "the inactive slot could not be identified with certainty (see messages above)"; return 0
  fi
  [ "$(lp swu_status)" = 0 ] || block "a stock update is staged (swu_status=$(lp swu_status)); it writes root_$OMK_TGT_SLOT itself at the next reboot: reboot, let it finish, then run uninstall again"
  [ "$(lp swu_applied)" = 0 ] || block "swu_applied is $(lp swu_applied): the stock OS started less than a minute ago (its rm-sanity check clears it); wait 2 minutes"
  tos=$(target_os); echo "target_holds=$tos"
  src=
  if [ "$tos" != stock ]; then
    bk=$(oldest_backup) || bk=
    if [ "$uninstall_from" = running ] || [ -z "$bk" ]; then
      [ "$uninstall_from" = backup ] && block "--from backup: no backup of root_$OMK_TGT_SLOT in $OMK_FULL_DIR/backup"
      src=running; echo "source=running (/dev/$OMK_RUN_DEV, the reMarkable OS now running)"
    else
      src=backup; echo "source=backup $bk $(cut -d' ' -f1 "$bk.sha256")"
    fi
    have gunzip || block "missing tool on the stock OS: gunzip"
  fi
  tgt_err=$(lp "root${OMK_TGT_SLOT}_errcnt"); echo "root${OMK_TGT_SLOT}_errcnt=$tgt_err"
  echo "stock_auto_update=$(stock_auto_update) recorded_previous=$(recorded_auto_update)"
  if [ -d "$OMK_FULL_DIR" ]; then full_dir=present; else full_dir=absent; fi
  echo "full_dir=$full_dir"
  launcher_startup=$(stock_launcher_startup); echo "launcher_startup_unit=${launcher_startup:-unknown}"
  case $launcher_startup in present | absent) ;; *) block "the launcher's startup unit on root_$OMK_RUN_SLOT could not be checked (push the payload again: $OMK_SELF_DIR/stock-launcher is needed to remove it)" ;; esac
  for t in dd sha256sum mount umount systemctl sync; do have "$t" || block "missing tool on the stock OS: $t"; done
  return 0
}

check_target_stock() { [ "$(target_os)" = stock ] || { echo "/dev/$OMK_TGT_DEV does not hold the reMarkable OS after the restore" >&2; return 1; }; }

# Copy the running stock slot (mounted read-only, so its bytes cannot change) into the inactive
# one and compare both. The vendor's updater writes the same image to either slot, so this is what
# an update to the running release would have written there.
do_clone_running() {   # dev
  want=$(dd if="/dev/$OMK_RUN_DEV" bs=4M 2>/dev/null | sha_stream)
  [ -n "$want" ] || { echo "could not read /dev/$OMK_RUN_DEV" >&2; return 1; }
  dd if="/dev/$OMK_RUN_DEV" of="$1" bs=4M conv=fsync 2>/dev/null || return 1
  sync
  got=$(dd if="$1" bs=4M 2>/dev/null | sha_stream)
  [ "$got" = "$want" ] || { echo "$1 reads back as $got, the running slot is $want" >&2; return 1; }
}

do_remove_full_dir() {
  case $OMK_FULL_DIR in "$OMK_HOME"/full) ;; *) echo "refusing to remove $OMK_FULL_DIR" >&2; return 1 ;; esac
  [ -d "$OMK_FULL_DIR" ] || return 0
  if awk -v r="$OMK_FULL_DIR" 'index($5, r "/") == 1 || $5 == r { f = 1 } END { exit f ? 0 : 1 }' /proc/self/mountinfo; then
    echo "something is still mounted inside $OMK_FULL_DIR" >&2; return 1
  fi
  rm -rf "$OMK_FULL_DIR" && [ ! -e "$OMK_FULL_DIR" ]
}

uninstall_steps() {
  dev=/dev/$OMK_TGT_DEV
  if [ "$launcher_startup" = present ]; then
    omk_write "remove the reMarkable-side launcher's startup unit and its link from root_$OMK_RUN_SLOT (the running slot, remounted read-write for that only, read back as before the launcher), stop the launcher, before anything is copied from root_$OMK_RUN_SLOT" \
      stock_launcher_uninstall || return 1
  fi
  if [ "$tos" != stock ]; then
    # shellcheck disable=SC2086
    omk_write "stop the stock updater for this session only (runtime masks): $OMK_UPDATER_UNITS" systemctl mask --runtime --now $OMK_UPDATER_UNITS || return 1
    omk_check "$dev is not mounted, not swap, not held, not open, and its device node is the partition sysfs describes" \
      check_target_idle "$OMK_TGT_DEV" || return 1
    if [ "$src" = backup ]; then
      omk_write "write the backup $bk back to $dev (root_$OMK_TGT_SLOT): gunzip -c | dd of=$dev bs=4M conv=fsync, then compare the slot's sha256 with $bk.sha256" \
        do_restore "$bk" "$dev" || return 1
    else
      omk_write "copy the running reMarkable slot /dev/$OMK_RUN_DEV (root_$OMK_RUN_SLOT, mounted read-only) into $dev: dd bs=4M conv=fsync, then compare both sha256" \
        do_clone_running "$dev" || return 1
    fi
    omk_check "$dev mounted read-only holds the reMarkable OS (Codex Linux, /boot/fitImage)" check_target_stock || return 1
    omk_write "restart the stock updater for this session" restore_updater || return 1
  fi
  if [ "$tgt_err" != 0 ]; then
    omk_lp_set "root${OMK_TGT_SLOT}_errcnt" 0 || return 1   # a failed start of omarkable left it; the slot holds stock again
  fi
  if [ -n "$(recorded_auto_update)" ]; then
    omk_write "put the reMarkable's automatic updates back as they were (previous=$(recorded_auto_update) in $OMK_FULL_DIR/state/auto-update.env): [General] AutoUpdate in $OMK_XOCHITL_CONF" \
      do_restore_auto_update || return 1
  fi
  if [ "$full_dir" = present ]; then
    omk_write "remove the full-mode files: $OMK_FULL_DIR (stage, image, backups, state)" do_remove_full_dir || return 1
  fi
}

# ---------------------------------------------------------------- driver
auto_update_steps() {
  echo "stock_auto_update=$(stock_auto_update)"
  if [ "$backup_arg" = restore ]; then
    echo "recorded_previous=$(recorded_auto_update)"
    omk_write "put the reMarkable's automatic updates back as they were (previous=$(recorded_auto_update)): [General] AutoUpdate in $OMK_XOCHITL_CONF" do_restore_auto_update
  else
    omk_write "set the reMarkable's automatic updates $backup_arg: [General] AutoUpdate in $OMK_XOCHITL_CONF" do_set_auto_update "$backup_arg"
  fi
}

phrase_for() {
  case $1 in install) echo "ERASE root_$OMK_TGT_SLOT" ;; switch) echo "BOOT root_$OMK_TGT_SLOT" ;; restore | uninstall) echo "RESTORE root_$OMK_TGT_SLOT" ;;
    kernel) echo "KERNEL root_$OMK_TGT_SLOT" ;;
    storage) if [ "$backup_arg" = remove ]; then echo "REMOVE DATA"; else echo "HOME root_${OMK_TGT_SLOT:-b}"; fi ;;
    *) echo "" ;; esac
}

make_plan() {   # prints inventory and the writes of $cmd, never writes
  if [ "$cmd" = base-image ]; then   # a build host: no tablet, no slot
    inventory_base
    [ -z "$blockers" ] && base_image_steps
    return 0
  fi
  if [ "$cmd" = kernel ]; then   # kernel set: the omarkable slot, from either side
    model=$(tr -d '\000' < "$S/proc/device-tree/model" 2>/dev/null || echo "?")
    echo "device_model=$model"
    [ "$model" = "reMarkable Ferrari" ] || block "not a reMarkable Paper Pro (model: $model)"
    kside=$(detect_side); echo "side=$kside"; ks_ready=0
    echo "kernel_wanted=$kernel_opt"
    case $kside in
      stock) kernel_inventory_stock; [ "$ks_ready" = 1 ] && kernel_steps_stock ;;
      full) kernel_inventory_full; [ "$ks_ready" = 1 ] && kernel_steps_full ;;
      *) block "run this on the reMarkable OS (install-full.sh) or in omarkable full mode (omarkable-kernel)" ;;
    esac
    return 0
  fi
  if [ "$cmd" = auto-update ]; then   # a settings change on the stock OS: no slot checks needed
    model=$(tr -d '\000' < "$S/proc/device-tree/model" 2>/dev/null || echo "?")
    [ "$model" = "reMarkable Ferrari" ] || block "not a reMarkable Paper Pro (model: $model)"
    grep -q '^NAME="Codex Linux"' "$S/etc/os-release" 2>/dev/null || block "run this on the reMarkable OS (the stock OS), not in omarkable"
    auto_update_steps
    return 0
  fi
  if [ "$cmd" = storage ]; then   # the reMarkable side: /home is the data partition
    grep -q '^NAME="Codex Linux"' "$S/etc/os-release" 2>/dev/null || { block "run this on the reMarkable OS, or omarkable-storage setup in full mode"; return 0; }
    if [ "$backup_arg" = remove ]; then storage_remove_inventory; return 0; fi
    storage_inventory_stock
    [ -z "$blockers" ] && [ -n "${OMK_TGT_DEV:-}" ] && storage_steps_stock
    return 0
  fi
  if [ "$cmd" = uninstall ]; then   # the stock OS only; no stock-release pin needed to put stock back
    inventory_uninstall
    [ -n "${OMK_TGT_DEV:-}" ] && [ -n "${tos:-}" ] || return 0
    if [ "$tos" = stock ] && [ "$full_dir" = absent ] && [ "$tgt_err" = 0 ] && [ "$launcher_startup" = absent ]; then
      echo "NOTHING_TO_DO: root_$OMK_TGT_SLOT holds the reMarkable OS and $OMK_FULL_DIR does not exist; full mode is not installed"
      return 0
    fi
    uninstall_steps
    return 0
  fi
  inventory_common
  case $cmd in
    prepare) inventory_prepare; [ -n "${OMK_TGT_DEV:-}" ] && prepare_steps ;;
    install) inventory_install; auto_update_decision_check; target_description; [ -n "${OMK_TGT_DEV:-}" ] && install_steps ;;
    switch) target_description; switch_preflight; [ -n "${OMK_TGT_DEV:-}" ] && switch_steps ;;
    auto-update) auto_update_steps ;;
    restore)
      target_description
      if [ -f "$backup_arg" ] && [ -f "$backup_arg.sha256" ]; then echo "backup=$backup_arg $(cut -d' ' -f1 "$backup_arg.sha256")"; else block "backup $backup_arg or its .sha256 is missing"; fi
      case $backup_arg in "$OMK_FULL_DIR"/backup/root_"${OMK_TGT_SLOT:-x}"-*.img.gz) ;; *) block "restore takes only a backup of root_${OMK_TGT_SLOT:-?} from $OMK_FULL_DIR/backup" ;; esac
      [ -n "${OMK_TGT_DEV:-}" ] && restore_steps ;;
    uninstall) ;;
  esac
  return 0
}

case $cmd in
  _print-filters) rsync_filters; exit 0 ;;
  _wifi) do_wifi "$backup_arg"; exit $? ;;
  _rm-prefs) do_rm_prefs "$backup_arg"; exit $? ;;
  _auto-update-write) do_set_auto_update "$backup_arg"; exit $? ;;
  _auto-update-restore) do_restore_auto_update; exit $? ;;
  _rollback | _arm-watchdog)
    OMK_RUN_SLOT=$(omk_root_part) && OMK_TGT_SLOT=$(omk_other_slot "$OMK_RUN_SLOT") || exit 3
    OMK_EXECUTE=1
    if [ "$cmd" = _rollback ]; then switch_rollback; else arm_switch_watchdog; fi
    exit $? ;;
  _install-exit)   # the install's exit trap after a good run: exit 0, lock gone (umount stub fails)
    mkdir -p "$(dirname "$OMK_LOCK")" && : > "$OMK_LOCK" || exit 3
    set_install_trap
    exit 0 ;;
  _data-apps)   # do_data_apps on a plain directory tree (the stage's full-apps under OMK_HOME)
    if do_data_apps "$kernel_hook_tree"; then exit 0; else exit 6; fi ;;
  _slot-check)   # the manifest rule on a plain directory tree: prints the kernel or the reason
    if slot_kernel_check "$kernel_hook_tree"; then exit 0; else exit 1; fi ;;
  _kernel-apply)   # kernel_apply on a plain directory tree (no mount, no counter, no restart)
    if kernel_apply "$kernel_hook_tree" "$kernel_opt"; then exit 0; else exit 6; fi ;;
esac

if [ "$cmd" = status ]; then
  omk_boot_state
  echo "stock_auto_update=$(stock_auto_update)"
  if omk_identify_slots; then echo "running=root_$OMK_RUN_SLOT inactive=root_$OMK_TGT_SLOT"; else echo "slots: not identified with certainty (normal while a switch is pending)"; fi
  [ -f "$OMK_IMAGE_ENV" ] && { echo "--- prepared image $OMK_IMAGE"; cat "$OMK_IMAGE_ENV"; }
  for f in "$OMK_FULL_DIR"/state/installed-root_*.env "$OMK_FULL_DIR"/state/installing-root_*.env; do [ -f "$f" ] && { echo "--- $f"; cat "$f"; }; done
  exit 0
fi

if [ "$cmd" = kernel ] && [ "$kernel_action" = status ]; then
  kernel_status; exit $?
fi

# The dry run creates no file at all: the plan is held in memory. make_plan runs in a
# command substitution (a subshell), so blockers travel as BLOCKED: lines in its output.
OMK_EXECUTE=0
plan_text=$(make_plan) || true
# --execute shows the same plan again (its plan id must match the reviewed one) before it writes.
if [ "$execute" = 1 ]; then plan_hdr="(the plan, checked again before it is performed)"; else plan_hdr="(dry run: nothing below has been written)"; fi
echo "=== omarkable full mode: $cmd${kernel_action:+ $kernel_action $kernel_opt} $plan_hdr"
printf '%s\n' "$plan_text"
case $plan_text in
  *BLOCKED:*) echo "REFUSED: fix every BLOCKED line above first."; exit 3 ;;
  *NOTHING_TO_DO:*) exit 0 ;;
esac
plan_id=$(printf '%s\n' "$plan_text" | sha256sum | cut -c1-16)
echo "PLAN_ID=$plan_id"
# Fill this shell's variables (slots, versions, hashes) for the steps; output already shown.
blockers=
make_plan > /dev/null 2>&1 || true
[ -z "$blockers" ] || { echo "REFUSED: the state changed while planning" >&2; exit 3; }
phrase=$(phrase_for "$cmd")
# the options that shaped the plan, repeated in the command that performs it
kopts=
[ "$kernel_flag" = 1 ] && kopts=" --kernel $kernel_opt"
[ -n "$kernel_artifacts" ] && kopts="$kopts --artifacts $kernel_artifacts"

if [ "$execute" != 1 ]; then
  if [ "$cmd" = prepare ]; then echo "To build exactly this: $0 prepare${from_image:+ --from-image $from_image}$kopts --execute"
  elif [ "$cmd" = base-image ]; then echo "To build exactly this: $0 base-image --execute"
  elif [ "$cmd" = auto-update ]; then echo "To do this: $0 auto-update $backup_arg --execute"
  elif [ "$cmd" = kernel ]; then
    # in full mode the command to run is omarkable-kernel (the same script, from the slot)
    kcmd="$0 kernel"; [ "${kside:-}" = full ] && kcmd=omarkable-kernel
    echo "To perform exactly this plan: $kcmd set $kernel_opt$kopts --execute --plan-id $plan_id --confirm \"$phrase\""
  else echo "To perform exactly this plan: $0 $cmd${backup_arg:+ $backup_arg}${uninstall_from:+ --from $uninstall_from}${auto_update_decision:+ --auto-update $auto_update_decision}$( [ "$backup_choice" = skip ] && echo " --backup skip")$kopts --execute --plan-id $plan_id --confirm \"$phrase\""; fi
  exit 0
fi

# ---- execute: the plan must be the one the user reviewed, and the phrase typed
if [ "$cmd" != prepare ] && [ "$cmd" != auto-update ] && [ "$cmd" != base-image ]; then
  [ "$plan_id_given" = "$plan_id" ] || { echo "refused: plan id '$plan_id_given' does not match the current plan $plan_id; review the new plan" >&2; exit 4; }
  if [ -z "$confirm_given" ] && [ -t 0 ]; then
    printf 'Type "%s" to continue: ' "$phrase"; IFS= read -r confirm_given || confirm_given=
  fi
  [ "$confirm_given" = "$phrase" ] || { echo "refused: confirmation must be exactly \"$phrase\"" >&2; exit 5; }
fi

if ! (set -C; : > "$OMK_LOCK") 2>/dev/null; then
  echo "refused: another full-mode run holds $OMK_LOCK (if no install-full.sh process is running, it is left from an interrupted run: rm $OMK_LOCK)" >&2; exit 3
fi
trap 'run_dirs_tidy || true; rm -f "$OMK_LOCK" || true' EXIT

# shellcheck disable=SC2034  # read by omk-slot.sh's omk_write, omk_check and omk_lp_set
OMK_EXECUTE=1
case $cmd in
  base-image)
    # shellcheck disable=SC2154  # rc is assigned inside the trap string
    trap 'rc=$?; stage_umount >/dev/null 2>&1 || true; rm -f "$OMK_LOCK" || true; exit $rc' EXIT INT TERM HUP
    base_image_steps || { echo "base-image failed; nothing outside $OMK_FULL_DIR was changed" >&2; exit 6; }
    echo "base tree ready in $OMK_STAGE_ROOT"
    ;;
  prepare)
    # shellcheck disable=SC2154  # rc is assigned inside the trap string
    trap 'rc=$?; stage_umount >/dev/null 2>&1 || true; run_dirs_tidy || true; rm -f "$OMK_LOCK" || true; exit $rc' EXIT INT TERM HUP
    prepare_steps || { echo "prepare failed; nothing outside $OMK_FULL_DIR was changed" >&2; exit 6; }
    echo "prepared $OMK_IMAGE for root_$OMK_TGT_SLOT; nothing on the slot changed. Next: $0 plan"
    ;;
  install)
    record_updater_state
    set_install_trap
    install_steps || { echo "install failed; root_$OMK_TGT_SLOT may be incomplete (install again), the boot selection was not touched; stock is unaffected" >&2; exit 6; }
    echo "installed on root_$OMK_TGT_SLOT; the tablet still starts stock. Next: $0 switch"
    ;;
  switch)
    # shellcheck disable=SC2154
    trap 'rc=$?; [ "$rc" = 0 ] || switch_rollback || true; run_dirs_tidy || true; rm -f "$OMK_LOCK" || true; exit $rc' EXIT INT TERM HUP
    switch_steps || exit 6
    echo "OMK_FULL_REBOOT_QUEUED"
    ;;
  auto-update)
    auto_update_steps || exit 6
    ;;
  restore)
    record_updater_state
    # shellcheck disable=SC2154
    trap 'rc=$?; restore_updater || true; run_dirs_tidy || true; rm -f "$OMK_LOCK" || true; exit $rc' EXIT INT TERM HUP
    restore_steps || exit 6
    echo "restored root_$OMK_TGT_SLOT from $backup_arg; the boot selection was not touched"
    ;;
  uninstall)
    record_updater_state
    # shellcheck disable=SC2154
    trap 'rc=$?; verify_release || true; restore_updater || true; run_dirs_tidy || true; rm -f "$OMK_LOCK" || true; exit $rc' EXIT INT TERM HUP
    uninstall_steps || { echo "uninstall failed; the boot selection was not touched (the reMarkable OS keeps running); $OMK_FULL_DIR is kept until the slot is restored" >&2; exit 6; }
    echo "OMK_FULL_UNINSTALLED: root_$OMK_TGT_SLOT holds the reMarkable OS, full mode's files are gone; the boot selection was not touched"
    ;;
  storage)
    if [ "$backup_arg" = remove ]; then
      storage_remove_inventory > /dev/null || exit 6
      [ -e "$S/home/$OMK_DATA_DIRNAME" ] && { echo "the removal did not finish" >&2; exit 6; }
      echo "OMK_STORAGE_REMOVED: /home/$OMK_DATA_DIRNAME is gone"
    else
      record_updater_state
      # shellcheck disable=SC2154
      trap 'rc=$?; umount "$OMK_STORAGE_MNT" 2>/dev/null || true; verify_release || true; restore_updater || true; run_dirs_tidy || true; rm -f "$OMK_LOCK" || true; exit $rc' EXIT INT TERM HUP
      storage_steps_stock || { echo "storage failed; the slot keeps its home where it was (an unverified copy in /home/$OMK_DATA_DIRNAME/full-home is marked incomplete and copied again next time)" >&2; exit 6; }
      echo "OMK_STORAGE_DONE: root_$OMK_TGT_SLOT keeps its home in /home/$OMK_DATA_DIRNAME/full-home/$OMK_STORAGE_USER"
    fi
    ;;
  kernel)
    if [ "$kside" = stock ]; then
      record_updater_state
      # shellcheck disable=SC2154
      trap 'rc=$?; umount "$OMK_KERNEL_MNT" 2>/dev/null || true; verify_release || true; restore_updater || true; run_dirs_tidy || true; rm -f "$OMK_LOCK" || true; exit $rc' EXIT INT TERM HUP
      kernel_steps_stock || { echo "kernel set failed; root_$OMK_TGT_SLOT keeps the previous kernel (or refuses to start until kernel set runs again, see above); the boot selection was not touched" >&2; exit 6; }
      echo "OMK_KERNEL_SET: root_$OMK_TGT_SLOT starts the $kernel_opt kernel; the boot selection was not touched. Next: $0 switch (its start gets one attempt)"
    else
      # The armed counter stays armed on a failure: one attempt is always the safe side.
      # shellcheck disable=SC2154
      trap 'rc=$?; run_dirs_tidy || true; rm -f "$OMK_LOCK" || true; exit $rc' EXIT INT TERM HUP
      kernel_steps_full || { echo "kernel set failed; this slot keeps the previous kernel (or refuses to switch until kernel set runs again, see above); its next start has one attempt" >&2; exit 6; }
      echo "OMK_KERNEL_REBOOT_QUEUED"
    fi
    ;;
esac

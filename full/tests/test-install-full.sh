#!/bin/sh
# Offline tests for full/install-full.sh and full/lib/omk-slot.sh: the read-only checks and the
# printed plans, against a fake /sys, /proc and /dev tree modeled on a Paper Pro on stock
# 3.29.1.0. Every tool that could write is replaced by a stub that records the call and fails,
# and each plan test asserts that no stub ran: a dry run must not write. --execute is refused
# while the test hook is set, so the write paths of install-full.sh cannot run here at all; the
# slot library's writes are tested against plain files standing in for the lpgpr attributes.
# Run: sh full/tests/test-install-full.sh   (OMK_FULL_UNDER_TEST=DIR tests another copy of full/)
set -u
here=$(cd "$(dirname "$0")" && pwd -P)
full=${OMK_FULL_UNDER_TEST:-$here/..}
script=$full/install-full.sh
work=$(mktemp -d "${TMPDIR:-/tmp}/omk-full-test.XXXXXX") || exit 1
work=$(cd "$work" && pwd -P)   # no // or symlinks: install-full.sh refuses such paths
trap 'rm -rf "$work"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; [ -n "${2:-}" ] && sed 's/^/     | /' "$2"; }

# ---- stub tools
bin=$work/bin; mkdir -p "$bin"; log=$work/writes.log; : > "$log"
stub_write() { printf '#!/bin/sh\necho "%s $*" >> "%s"\nexit 99\n' "$1" "$log" > "$bin/$1"; chmod +x "$bin/$1"; }
for t in mkfs.ext4 mke2fs e2fsck mount umount systemctl systemd-run chroot setsid dd gzip gunzip sync pacman; do stub_write "$t"; done
cat > "$bin/mmc" <<EOF
#!/bin/sh
if [ "\$1 \$2" = "extcsd read" ]; then
  pc=\$(cat "\$OMK_FULL_SYSROOT/fake-partition-config")
  echo "Boot configuration bytes [PARTITION_CONFIG: \$pc]"
  exit 0
fi
echo "mmc \$*" >> "$log"; exit 99
EOF
cat > "$bin/dumpe2fs" <<'EOF'
#!/bin/sh
echo "Filesystem volume name:   <none>"
echo "Filesystem created:       Fri Aug 28 09:14:01 2026"
echo "Last write time:          Fri Aug 28 09:14:07 2026"
EOF
cat > "$bin/rsync" <<EOF
#!/bin/sh
[ "\$1" = --version ] && { echo "rsync  version 3.4.1  protocol version 32"; echo "Capabilities: 64-bit files, ACLs, xattrs"; exit 0; }
echo "rsync \$*" >> "$log"; exit 99
EOF
if ! command -v sha256sum >/dev/null 2>&1; then
  printf '#!/bin/sh\nexec shasum -a 256 "$@"\n' > "$bin/sha256sum"
fi
# GNU stat -c on a host with BSD stat (macOS): the storage library tallies and lists files with it
if ! stat -c %s / >/dev/null 2>&1; then
  cat > "$bin/stat" <<'EOF'
#!/usr/bin/env python3
import os, sys, stat as S
args = sys.argv[1:]; fmt = None; follow = False; files = []; i = 0
while i < len(args):
    if args[i] == "-c": fmt = args[i + 1]; i += 2; continue
    if args[i] == "-L": follow = True; i += 1; continue
    files.append(args[i]); i += 1
rc = 0
for f in files:
    try: st = os.stat(f) if follow else os.lstat(f)
    except OSError: sys.stderr.write("stat: cannot stat '%s'\n" % f); rc = 1; continue
    t = "directory" if S.S_ISDIR(st.st_mode) else "symbolic link" if S.S_ISLNK(st.st_mode) else "regular file" if S.S_ISREG(st.st_mode) else "other"
    m = {"n": f, "F": t, "a": "%o" % S.S_IMODE(st.st_mode), "u": str(st.st_uid), "g": str(st.st_gid), "s": str(st.st_size), "Y": str(int(st.st_mtime))}
    out = ""; j = 0
    while j < len(fmt):
        if fmt[j] == "%" and j + 1 < len(fmt): out += m.get(fmt[j + 1], ""); j += 2
        else: out += fmt[j]; j += 1
    print(out)
sys.exit(rc)
EOF
fi
chmod +x "$bin"/*

# ---- fixture: a stock tablet running slot $1 (a or b), 4 GiB slots as on the device
fixture() {
  r=$work/sys-$1; rm -rf "$r"; mkdir -p "$r"
  run=$1; if [ "$run" = a ]; then rn=2; pc=0x08; else rn=3; pc=0x10; fi
  mkdir -p "$r/proc/device-tree" "$r/proc/sys/kernel" "$r/proc/self" "$r/etc" "$r/boot" \
    "$r/usr/lib/plugins/scenegraph" "$r/sys/devices/platform/lpgpr" "$r/sys/class/block/mmcblk0/device" \
    "$r/sys/class/power_supply/max1726x_battery" "$r/home/root/.ssh" "$r/lib/firmware" \
    "$r/lib/modules/6.12.49+git-imx8mm-ferrari-geadc2c7b4701" "$r/dev" "$r/usr/share/remarkable"
  printf 'reMarkable Ferrari\000' > "$r/proc/device-tree/model"
  printf 'NAME="Codex Linux"\nIMG_VERSION="3.29.1.0"\n' > "$r/etc/os-release"
  echo 6.12.49+git-imx8mm-ferrari-geadc2c7b4701 > "$r/proc/sys/kernel/osrelease"
  echo "3600.12 1000.00" > "$r/proc/uptime"
  echo "fake kernel image" > "$r/boot/fitImage"
  echo "fake display library" > "$r/usr/lib/plugins/scenegraph/libqsgepaper.so"
  echo "console=ttymxc1,115200 root=/dev/mmcblk0p$rn rootwait=5 quiet ro rootfstype=ext4 panic=2" > "$r/proc/cmdline"
  printf '22 1 179:%s / / ro,relatime shared:1 - ext4 /dev/root ro\n117 22 254:2 / /home rw,relatime shared:152 - ext4 /dev/mapper/home-encrypted-disk rw\n' "$rn" > "$r/proc/self/mountinfo"
  printf 'Filename Type Size Used Priority\n/dev/dm-1 partition 1572860 0 -3\n' > "$r/proc/swaps"
  echo "$pc" > "$r/fake-partition-config"
  for k in roota_errcnt rootb_errcnt swu_status swu_applied; do echo 0 > "$r/sys/devices/platform/lpgpr/$k"; done
  echo "$run" > "$r/sys/devices/platform/lpgpr/root_part"
  echo regular > "$r/sys/devices/platform/lpgpr/boot_flow"
  echo unlocked > "$r/sys/devices/platform/lpgpr/secboot"
  [ "$run" = a ] && echo 1 > "$r/sys/class/block/mmcblk0/device/boot_part" || echo 2 > "$r/sys/class/block/mmcblk0/device/boot_part"
  for n in 2 3; do
    d=$r/sys/class/block/mmcblk0p$n; mkdir -p "$d/holders"
    echo "179:$n" > "$d/dev"; echo 8388608 > "$d/size"; echo "179:$n" > "$r/dev/mmcblk0p$n.majmin"
    [ $n = 2 ] && echo PARTNAME=root_a > "$d/uevent" || echo PARTNAME=root_b > "$d/uevent"
  done
  echo 82 > "$r/sys/class/power_supply/max1726x_battery/capacity"
  echo Discharging > "$r/sys/class/power_supply/max1726x_battery/status"
  echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKE test" > "$r/home/root/.ssh/authorized_keys"
  echo fw > "$r/lib/firmware/cumulus_bridge.bit"
  # the reMarkable's settings; automatic updates already off unless a test says otherwise
  mkdir -p "$r/home/root/.config/remarkable"
  printf '[General]\nAutoUpdate=false\nInputLocale=en_US\n' > "$r/home/root/.config/remarkable/xochitl.conf"
  h=$r/home/root/omarkable
  mkdir -p "$h/root/usr/lib/systemd" "$h/root/etc" "$h/payload/bridge/device" "$h/payload/bridge/dist/aarch64"
  printf '#!/bin/sh\n' > "$h/root/usr/lib/systemd/systemd"; chmod +x "$h/root/usr/lib/systemd/systemd"
  echo ID=archarm > "$h/root/etc/os-release"
  # what keep.txt requires: the packages (pacman's local database) and paths
  for p in $(sed -e 's/#.*//' "$full/keep.txt" | awk 'NF == 1 && $1 !~ /^\?/ { print $1 }'); do mkdir -p "$h/root/var/lib/pacman/local/$p-1.0-1"; done
  for p in $(sed -e 's/#.*//' "$full/keep.txt" | awk '$1 == "path" { print $2 }'); do mkdir -p "$h/root$p"; done
  echo '#!/bin/sh' > "$h/payload/bridge/device/collect-vendor.sh"
  echo 'fake bridge' > "$h/payload/bridge/dist/aarch64/omarkable-panel"
  fit=$(sha256sum "$r/boot/fitImage" | cut -d' ' -f1)
  qsg=$(sha256sum "$r/usr/lib/plugins/scenegraph/libqsgepaper.so" | cut -d' ' -f1)
  echo "3.29.1.0 6.12.49+git-imx8mm-ferrari-geadc2c7b4701 $fit $qsg" > "$work/bases-$run.txt"
  R=$r; H=$h; BASES=$work/bases-$run.txt; FIT=$fit
}

# A prepared image for the inactive slot ($1 = slot letter), as prepare leaves it: a sparse file
# of the slot's size (a dry run never hashes it, so the recorded sum is a placeholder).
prepared_image() {
  st=$H/full/stage; mkdir -p "$st"
  dd if=/dev/zero of="$st/root.img" bs=1 count=0 seek=4294967296 2>/dev/null
  printf 'image_sha256=%s\nimage_bytes=4294967296\nused_bytes=2147483648\ntarget_slot=%s\nstock_os=3.29.1.0\nfitimage_sha256=%s\nbuilt_utc=2026-12-24T22:00:00Z\n' \
    "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" "$1" "$FIT" > "$st/image.env"
}

# Stubs that succeed (for the slot library's own writes against the fake tree): mmc bootpart
# enable sets the fake PARTITION_CONFIG; systemd-run records its arguments.
okbin=$work/okbin; mkdir -p "$okbin"
cat > "$okbin/mmc" <<EOF
#!/bin/sh
if [ "\$1 \$2" = "extcsd read" ]; then
  echo "Boot configuration bytes [PARTITION_CONFIG: \$(cat "\$OMK_FULL_SYSROOT/fake-partition-config")]"; exit 0
fi
if [ "\$1 \$2" = "bootpart enable" ]; then
  printf '0x%02x\n' \$((\$3 << 3)) > "\$OMK_FULL_SYSROOT/fake-partition-config"; echo "mmc \$*" >> "$work/ok.log"; exit 0
fi
exit 99
EOF
printf '#!/bin/sh\necho "systemd-run $*" >> "%s"\nexit 0\n' "$work/ok.log" > "$okbin/systemd-run"
chmod +x "$okbin"/*
XPATH=

runit() {   # out-file args...
  o=$1; shift
  : > "$log"
  PATH="$XPATH$bin:$PATH" OMK_FULL_SYSROOT=$R OMK_HOME=$H OMK_FULL_TEST_STOCK_BASES=$BASES OMK_MMC=mmc \
    OMK_FULL_TEST_KERNEL_PIN=$work/kernel-pin.env sh "$script" "$@" > "$o" 2>&1
}
no_writes() { if [ -s "$log" ]; then bad "$1: a write tool ran" "$log"; else ok "$1: no write tool ran"; fi; }

# 1. install plan on a healthy stock tablet running root_a with a prepared image
fixture a; prepared_image b; runit "$work/o1" plan; rc=$?
if [ $rc = 0 ] && grep -q '^PLAN_ID=' "$work/o1" && grep -q 'would write: write the image to /dev/mmcblk0p3 (root_b' "$work/o1" \
   && grep -q 'target_slot=b (/dev/mmcblk0p3)' "$work/o1" && ! grep -q 'PARTITION_CONFIG' "$work/o1" \
   && grep -q 'will check: /dev/mmcblk0p3 reads back' "$work/o1"; then
  ok "install plan from root_a targets root_b, writes the image with a read-back, never touches the boot selection"
else bad "install plan from root_a (rc=$rc)" "$work/o1"; fi
no_writes "install plan"

# 2. the plan id is stable for an unchanged tablet
runit "$work/o2" plan
id1=$(grep '^PLAN_ID=' "$work/o1"); id2=$(grep '^PLAN_ID=' "$work/o2")
if [ -n "$id1" ] && [ "$id1" = "$id2" ]; then ok "plan id is stable"; else bad "plan id changed between two dry runs" "$work/o2"; fi

# 3. the plan id changes when the target slot's content changes
cp "$bin/dumpe2fs" "$work/dumpe2fs.orig"
sed 's/Aug 28 09:14:07/Aug 29 10:00:00/' "$work/dumpe2fs.orig" > "$bin/dumpe2fs"; chmod +x "$bin/dumpe2fs"
runit "$work/o3" plan
cp "$work/dumpe2fs.orig" "$bin/dumpe2fs"
id3=$(grep '^PLAN_ID=' "$work/o3")
if [ -n "$id1" ] && [ -n "$id3" ] && [ "$id1" != "$id3" ]; then ok "plan id changes when the inactive slot changes"; else bad "plan id ignored a changed inactive slot" "$work/o3"; fi

# 4. --execute is refused under the test hook (so tests can never write)
runit "$work/o4" install --execute --plan-id x --confirm "ERASE root_b"; rc=$?
if [ $rc = 2 ] && grep -q 'test hook' "$work/o4"; then ok "--execute refused with the test hook"; else bad "--execute under test hook (rc=$rc)" "$work/o4"; fi
runit "$work/o4b" prepare --execute; rc=$?
if [ $rc = 2 ] && grep -q 'test hook' "$work/o4b"; then ok "prepare --execute refused with the test hook"; else bad "prepare --execute under test hook (rc=$rc)" "$work/o4b"; fi
no_writes "execute attempt"

# 5. running-slot sources disagree: root_part=a but the kernel booted p3
fixture a; prepared_image b; echo "root=/dev/mmcblk0p3 ro" > "$R/proc/cmdline"; runit "$work/o5" plan; rc=$?
if [ $rc = 3 ] && grep -q 'could not be identified with certainty' "$work/o5" && ! grep -q '^PLAN_ID=' "$work/o5"; then ok "refuses when root_part and root= disagree"; else bad "root_part vs cmdline (rc=$rc)" "$work/o5"; fi

# 6. the inactive slot is mounted
fixture a; prepared_image b; echo '200 22 179:3 / /mnt rw,relatime - ext4 /dev/mmcblk0p3 rw' >> "$R/proc/self/mountinfo"; runit "$work/o6" plan; rc=$?
if [ $rc = 3 ] && grep -q 'mmcblk0p3 is mounted' "$work/o6"; then ok "refuses when the inactive slot is mounted"; else bad "mounted target (rc=$rc)" "$work/o6"; fi

# 7. a slot switch is already pending (next start = root_b while running root_a)
fixture a; prepared_image b; echo 0x10 > "$R/fake-partition-config"; runit "$work/o7" plan; rc=$?
if [ $rc = 3 ] && grep -q 'switch is already pending' "$work/o7"; then ok "refuses when a switch is pending"; else bad "pending switch (rc=$rc)" "$work/o7"; fi

# 8. an unacknowledged boot or a pending stock update
fixture a; prepared_image b; echo 1 > "$R/sys/devices/platform/lpgpr/swu_status"; runit "$work/o8" plan; rc=$?
if [ $rc = 3 ] && grep -q 'swu_status is 1' "$work/o8"; then ok "refuses with a pending stock update"; else bad "pending update (rc=$rc)" "$work/o8"; fi

# 9. a stock release that is not pinned
fixture a; prepared_image b; echo "other kernel" > "$R/boot/fitImage"; runit "$work/o9" plan; rc=$?
if [ $rc = 3 ] && grep -q 'not a supported base' "$work/o9"; then ok "refuses an unpinned stock release"; else bad "unpinned stock (rc=$rc)" "$work/o9"; fi

# 9b. An experimental matching base warns, while a changed library is still blocked.
fixture a; prepared_image b
printf 'NAME="Codex Linux"\nIMG_VERSION=3.30.0.121\n' > "$R/etc/os-release"
echo "3.30.0.121 6.12.49+git-imx8mm-ferrari-geadc2c7b4701 $fit $qsg" > "$BASES"
sed 's/stock_os=3.29.1.0/stock_os=3.30.0.121/' "$st/image.env" > "$st/image.tmp"
mv "$st/image.tmp" "$st/image.env"
runit "$work/o9b" plan; rc=$?
if [ "$rc" = 0 ] && grep -q 'WARNING: 3.30.0.121 is experimental' "$work/o9b" && grep -q 'returned to stock without boot acknowledgment' "$work/o9b"; then ok "experimental base warns"; else bad "experimental base (rc=$rc)" "$work/o9b"; fi
no_writes "experimental plan"
echo changed > "$R/usr/lib/plugins/scenegraph/libqsgepaper.so"
runit "$work/o9c" plan; rc=$?
if [ "$rc" = 3 ] && grep -q 'not a supported base' "$work/o9c"; then ok "changed experimental library is blocked"; else bad "changed experimental library (rc=$rc)" "$work/o9c"; fi
no_writes "changed experimental base"

# 10. switch before install: refused
fixture a; runit "$work/o10" switch; rc=$?
if [ $rc = 3 ] && grep -q 'nothing installed on root_b' "$work/o10"; then ok "switch refused before install"; else bad "switch before install (rc=$rc)" "$work/o10"; fi

# 11. switch plan after install: counter 2, swu_applied 1, boot partition 1 -> 2, as stock rootdev does
fixture a; mkdir -p "$H/full/state"
printf 'slot=b\nfitimage_sha256=%s\n' "$FIT" > "$H/full/state/installed-root_b.env"
printf '[General]\nInputLocale=en_US\n' > "$R/home/root/.config/remarkable/xochitl.conf"   # factory default: on
runit "$work/o11" switch --auto-update off; rc=$?
if [ $rc = 0 ] && grep -q 'lpgpr rootb_errcnt=2' "$work/o11" && grep -q 'lpgpr swu_applied=1' "$work/o11" \
   && grep -q 'mmc bootpart enable 2 0 /dev/mmcblk0boot1' "$work/o11" && grep -q 'BOOT root_b' "$work/o11" \
   && grep -q "would write: switch the reMarkable's automatic updates off" "$work/o11" && grep -q -- '--auto-update off --execute' "$work/o11"; then
  ok "switch plan: one attempt, swu_applied, boot partition 2, automatic updates off, typed BOOT root_b"
else bad "switch plan (rc=$rc)" "$work/o11"; fi
no_writes "switch plan"
# 11b. without a decision about the reMarkable's automatic updates the switch is refused;
#      with them already off no decision is needed
runit "$work/o11b" switch; rc=$?
if [ $rc = 3 ] && grep -q 'automatic updates are on' "$work/o11b"; then ok "switch refused without an automatic-update decision"; else bad "auto-update decision (rc=$rc)" "$work/o11b"; fi
printf '[General]\nAutoUpdate=false\n' > "$R/home/root/.config/remarkable/xochitl.conf"
runit "$work/o11c" switch; rc=$?
if [ $rc = 0 ] && grep -q 'stock_auto_update=off' "$work/o11c" && ! grep -q "automatic updates off: " "$work/o11c"; then ok "switch needs no decision when automatic updates are already off"; else bad "auto-update already off (rc=$rc)" "$work/o11c"; fi

# 12. running from root_b: the target is root_a
fixture b; prepared_image a; runit "$work/o12" plan; rc=$?
if [ $rc = 0 ] && grep -q 'would write: write the image to /dev/mmcblk0p2 (root_a' "$work/o12"; then ok "plan from root_b targets root_a"; else bad "plan from root_b (rc=$rc)" "$work/o12"; fi

# 13. restore accepts only this tool's backups of the inactive slot
fixture a; runit "$work/o13" restore /tmp/elsewhere.img.gz; rc=$?
if [ $rc = 3 ] && grep -q 'restore takes only a backup' "$work/o13"; then ok "restore refuses a foreign backup path"; else bad "restore path check (rc=$rc)" "$work/o13"; fi

# 14. prepare without a light-mode root
fixture a; rm -rf "${H:?}/root"; runit "$work/o14" prepare; rc=$?
if [ $rc = 3 ] && grep -q 'install and test light mode first' "$work/o14"; then ok "prepare refuses without a light-mode root"; else bad "no light root (rc=$rc)" "$work/o14"; fi

# 15. install before prepare: refused, and says how to prepare
fixture a; runit "$work/o15" plan; rc=$?
if [ $rc = 3 ] && grep -q 'no prepared image' "$work/o15" && grep -q 'prepare --execute' "$work/o15"; then ok "install refused without a prepared image"; else bad "install without image (rc=$rc)" "$work/o15"; fi

# 16. prepare plan: stage copy, stock pieces, the bridge's collector, the image; nothing written
fixture a; runit "$work/o16" prepare --kernel stock; rc=$?
if [ $rc = 0 ] && grep -q 'would write: copy the light-mode root' "$work/o16" && grep -q 'collect the display runtime' "$work/o16" \
   && grep -q '/usr/share/remarkable (waveforms)' "$work/o16" && grep -q 'build .*root.img' "$work/o16" \
   && grep -q 'prepare --kernel stock --execute' "$work/o16" && ! grep -q 'mmcblk0p3 bs=4M' "$work/o16"; then
  ok "prepare plan builds stage and image, never the slot"
else bad "prepare plan (rc=$rc)" "$work/o16"; fi
no_writes "prepare plan"

# 17. prepare refuses while pacman runs in the light root
fixture a; mkdir -p "$H/root/var/lib/pacman"; : > "$H/root/var/lib/pacman/db.lck"; runit "$work/o17" prepare; rc=$?
if [ $rc = 3 ] && grep -q 'pacman is running in the light-mode root' "$work/o17"; then ok "prepare refuses during a pacman run in the light root"; else bad "pacman lock (rc=$rc)" "$work/o17"; fi

# 18. an image of the wrong size, from another stock release, or for the other slot is refused
fixture a; prepared_image b; sed 's/^image_bytes=.*/image_bytes=8192/' "$H/full/stage/image.env" > "$work/env" && cp "$work/env" "$H/full/stage/image.env"
runit "$work/o18" plan; rc=$?
if [ $rc = 3 ] && grep -q 'not the one prepare recorded' "$work/o18"; then ok "refuses an image whose size changed"; else bad "image size (rc=$rc)" "$work/o18"; fi
fixture a; prepared_image b; sed 's/^fitimage_sha256=.*/fitimage_sha256=0000/' "$H/full/stage/image.env" > "$work/env" && cp "$work/env" "$H/full/stage/image.env"
runit "$work/o18b" plan; rc=$?
if [ $rc = 3 ] && grep -q 'prepared from another stock release' "$work/o18b"; then ok "refuses an image from another stock release"; else bad "image release (rc=$rc)" "$work/o18b"; fi
fixture a; prepared_image a; runit "$work/o18c" plan; rc=$?
if [ $rc = 3 ] && grep -q 'prepared for another slot' "$work/o18c"; then ok "refuses an image prepared for the other slot"; else bad "image slot (rc=$rc)" "$work/o18c"; fi

# 18d. a slot that is not 4 GiB (an unknown partition table) is refused (review F6)
fixture a; prepared_image b; for n in 2 3; do echo 4194304 > "$R/sys/class/block/mmcblk0p$n/size"; done; runit "$work/o18d" plan; rc=$?
if [ $rc = 3 ] && grep -q 'a Paper Pro root slot is 4 GiB' "$work/o18d"; then ok "refuses a slot that is not 4 GiB"; else bad "slot size bound (rc=$rc)" "$work/o18d"; fi

# 19. the device node must be the partition sysfs describes
fixture a; prepared_image b; echo "179:5" > "$R/dev/mmcblk0p3.majmin"; runit "$work/o19" plan; rc=$?
if [ $rc = 3 ] && grep -q '/dev/mmcblk0p3 is 179:5, sysfs says 179:3' "$work/o19"; then ok "refuses when /dev/mmcblk0p3 is not partition 179:3"; else bad "device node check (rc=$rc)" "$work/o19"; fi

# 20. switch soon after a stock start (before rm-sanity ran) is refused
fixture a; mkdir -p "$H/full/state"; printf 'slot=b\nfitimage_sha256=%s\n' "$FIT" > "$H/full/state/installed-root_b.env"
echo "45.10 30.00" > "$R/proc/uptime"; runit "$work/o20" switch; rc=$?
if [ $rc = 3 ] && grep -q 'wait until it has run for 2 minutes' "$work/o20"; then ok "switch refused in the first 2 minutes of a stock start"; else bad "early switch (rc=$rc)" "$work/o20"; fi

# 21. switch refused after an interrupted install
fixture a; mkdir -p "$H/full/state"; printf 'slot=b\nfitimage_sha256=%s\n' "$FIT" > "$H/full/state/installed-root_b.env"
: > "$H/full/state/installing-root_b.env"; runit "$work/o21" switch; rc=$?
if [ $rc = 3 ] && grep -q 'was interrupted' "$work/o21"; then ok "switch refused while an install is unfinished"; else bad "interrupted install (rc=$rc)" "$work/o21"; fi

# 22. rsync filters stay literal patterns (no shell globbing of /dev/* into the stock's /dev)
fixture a; runit "$work/o22" _print-filters; rc=$?
if [ $rc = 0 ] && grep -qx -- '--exclude=/dev/\*' "$work/o22" && grep -qx -- '--exclude=/var/cache/pacman/pkg/\*' "$work/o22" \
   && grep -qx -- '--include=/usr/share/locale/en_US/\*\*\*' "$work/o22" && ! grep -q -- '--exclude=/dev/[a-z]' "$work/o22"; then
  ok "rsync filters are literal patterns, slim list included"
else bad "rsync filters (rc=$rc)" "$work/o22"; fi

# 23. Wi-Fi networks saved on stock become iwd files; secrets are never printed
fixture a; nm=$R/home/root/.config/NetworkManager/system-connections; mkdir -p "$nm"
printf '[connection]\nid=Home Net\ntype=wifi\n\n[wifi]\nmode=infrastructure\nssid=Home Net\n\n[wifi-security]\nkey-mgmt=wpa-psk\npsk=s3cret-pass\n' > "$nm/Home Net.nmconnection"
printf '[connection]\nid=cafe\ntype=wifi\n\n[wifi]\nssid=Caf\303\251!\n' > "$nm/cafe.nmconnection"
printf '[connection]\nid=vpn\ntype=vpn\n' > "$nm/vpn.nmconnection"
tgt=$work/wifi-target; rm -rf "$tgt"; mkdir -p "$tgt"
runit "$work/o23" _wifi "$tgt"; rc=$?
hexname="=$(printf 'Caf\303\251!' | od -An -tx1 | tr -d ' \n')"
mode=$(ls -l "$tgt/var/lib/iwd/Home Net.psk" 2>/dev/null | cut -c1-10)
if [ $rc = 0 ] && grep -qx 'Passphrase=s3cret-pass' "$tgt/var/lib/iwd/Home Net.psk" 2>/dev/null && [ "$mode" = "-rw-------" ] \
   && [ -f "$tgt/var/lib/iwd/$hexname.open" ] && ! grep -q 's3cret' "$work/o23" && grep -q 'converted 2 saved network' "$work/o23" \
   && [ "$(ls "$tgt/var/lib/iwd" | wc -l | tr -d ' ')" = 2 ]; then
  ok "Wi-Fi: WPA-PSK and open networks converted (0600, iwd names), VPN skipped, no secret printed"
else bad "wifi conversion (rc=$rc, mode=$mode)" "$work/o23"; ls -la "$tgt/var/lib/iwd" 2>&1 | sed 's/^/     | /'; fi

# 23b. the reMarkable's keyboard settings reach the slot's state (InputFlavor, InputLocale only)
fixture a; xc=$R/home/root/.config/remarkable; mkdir -p "$xc"
printf '[General]\nAutoUpdate=false\nInputFlavor=Apple\nInputLocale=en_US\nWifiPassword=nope\n' > "$xc/xochitl.conf"
tgt=$work/prefs-target; rm -rf "$tgt"; mkdir -p "$tgt"
runit "$work/o23b" _rm-prefs "$tgt"; rc=$?
env_f=$tgt/var/lib/omarkable/state/remarkable.env
if [ $rc = 0 ] && grep -qx 'RM_INPUT_FLAVOR=Apple' "$env_f" 2>/dev/null && grep -qx 'RM_INPUT_LOCALE=en_US' "$env_f" \
   && ! grep -q 'nope\|AutoUpdate' "$env_f" && [ "$(grep -vc '^#' "$env_f")" = 2 ]; then
  ok "reMarkable keyboard settings: InputFlavor and InputLocale copied, nothing else"
else bad "reMarkable keyboard settings (rc=$rc)" "$work/o23b"; cat "$env_f" 2>&1 | sed 's/^/     | /'; fi
printf '[General]\nInputFlavor=App le;rm\nInputLocale=../../x\n' > "$xc/xochitl.conf"; rm -rf "$tgt"; mkdir -p "$tgt"
runit "$work/o23c" _rm-prefs "$tgt"; rc=$?
if [ $rc = 0 ] && [ "$(grep -vc '^#' "$env_f")" = 0 ]; then ok "reMarkable keyboard settings: malformed values dropped"
else bad "malformed reMarkable settings (rc=$rc)" "$work/o23c"; fi
rm -f "$xc/xochitl.conf"; rm -rf "$tgt"; mkdir -p "$tgt"
runit "$work/o23d" _rm-prefs "$tgt"; rc=$?
if [ $rc = 0 ] && [ ! -e "$env_f" ]; then ok "reMarkable keyboard settings: no xochitl.conf, no file"
else bad "missing xochitl.conf (rc=$rc)" "$work/o23d"; fi

# 24. the boot acknowledgement clears the counter and keeps swu_applied=1 (no RESCUE after a
#     later fallback)
fixture b; lpd=$R/sys/devices/platform/lpgpr; echo 3 > "$lpd/rootb_errcnt"; echo 0 > "$lpd/swu_applied"
( OMK_FULL_SYSROOT=$R OMK_MMC=mmc PATH="$bin:$PATH"; . "$full/lib/omk-slot.sh"; OMK_EXECUTE=1; omk_ack_boot ) > "$work/o24" 2>&1; rc=$?
if [ $rc = 0 ] && [ "$(cat "$lpd/rootb_errcnt")" = 0 ] && [ "$(cat "$lpd/swu_applied")" = 1 ]; then
  ok "boot ack: counter 0, swu_applied kept at 1"
else bad "boot ack (rc=$rc, errcnt=$(cat "$lpd/rootb_errcnt"), swu_applied=$(cat "$lpd/swu_applied"))" "$work/o24"; fi

# 25. the overlay has what a booted system needs: the session, emergency reboot, the deadline
ov=$full/overlay; okk=1
for f in etc/systemd/system/omarkable-session.service usr/lib/omarkable/full/session usr/lib/omarkable/full/emergency-reboot \
    etc/systemd/system/emergency.service.d/10-omarkable-reboot.conf etc/systemd/system/rescue.service.d/10-omarkable-reboot.conf \
    etc/systemd/logind.conf.d/10-omarkable.conf etc/sysctl.d/10-omarkable-usb.conf etc/iwd/main.conf; do
  [ -f "$ov/$f" ] || { echo "missing $f"; okk=0; }
done > "$work/o25"
grep -q '^ExecStart=-/usr/lib/omarkable/full/emergency-reboot' "$ov/etc/systemd/system/emergency.service.d/10-omarkable-reboot.conf" 2>/dev/null || { echo "emergency drop-in"; okk=0; } >> "$work/o25"
grep -q 'panel-ready' "$ov/usr/lib/omarkable/full/session" 2>/dev/null || { echo "session never signals panel-ready"; okk=0; } >> "$work/o25"
grep -q 'omarkable-session.service' "$script" || { echo "install-full.sh does not enable the session"; okk=0; } >> "$work/o25"
{ grep -q 'OMK_VENDOR_DIR=' "$script" && ! grep -q -- '--copy --dest' "$script"; } || { echo "collector called with options it does not have"; okk=0; } >> "$work/o25"
if [ "$okk" = 1 ]; then ok "overlay: session, emergency reboot, logind, sysctl, iwd; collector called as it is written"; else bad "overlay contents" "$work/o25"; fi

# 26. shell syntax of every script that runs on the tablet or in the slot
okk=1; : > "$work/o26"
for f in "$script" "$full/lib/omk-slot.sh" "$ov/usr/lib/omarkable/full/boot-ok" "$ov/usr/lib/omarkable/full/usb-gadget" \
    "$ov/usr/lib/omarkable/full/session" "$ov/usr/lib/omarkable/full/emergency-reboot" "$ov/usr/bin/omarkable-return-to-remarkable" \
    "$ov/usr/bin/omarkable-kernel"; do
  sh -n "$f" >> "$work/o26" 2>&1 || { echo "syntax: $f" >> "$work/o26"; okk=0; }
done
if [ "$okk" = 1 ]; then ok "sh -n passes for every device and slot script"; else bad "syntax" "$work/o26"; fi

# 27. review F1: without systemd-run the switch watchdog is not armed and the switch fails (the
#     trap then rolls back); no background sleep is left behind to die with the SSH session
# Only a "sleep 90" this run started counts: other programs on the computer may run their own.
ps -ax -o pid=,command= 2>/dev/null | grep "[s]leep 90" | awk '{print $1}' | sort > "$work/sleep90-before"
fixture a; runit "$work/o27" _arm-watchdog; rc=$?
ps -ax -o pid=,command= 2>/dev/null | grep "[s]leep 90" | awk '{print $1}' | sort > "$work/sleep90-after"
if [ $rc != 0 ] && grep -q 'could not arm the switch watchdog' "$work/o27" && [ -z "$(comm -13 "$work/sleep90-before" "$work/sleep90-after")" ]; then
  ok "watchdog: refuses to switch unguarded when systemd-run fails"
else bad "watchdog without systemd-run (rc=$rc)" "$work/o27"; fi
fixture a; : > "$work/ok.log"; XPATH="$okbin:"; runit "$work/o27b" _arm-watchdog; rc=$?; XPATH=
if [ $rc = 0 ] && grep -q 'systemd-run --unit=omarkable-switch-watchdog --on-active=90' "$work/ok.log" \
   && grep -q "omk_select_slot 'a'" "$R/run/omarkable-full/switch-watchdog.sh"; then
  ok "watchdog: a transient 90 s timer that restores root_a"
else bad "watchdog with systemd-run (rc=$rc)" "$work/o27b"; sed 's/^/     | /' "$work/ok.log" 2>/dev/null; fi

# 28. review F2: a rollback whose selection restore fails leaves one armed attempt and
#     swu_applied=1 (a later fallback cannot set RESCUE on stock); a good restore clears both
fixture a; lpd=$R/sys/devices/platform/lpgpr; echo 0x10 > "$R/fake-partition-config"; echo 2 > "$lpd/rootb_errcnt"; echo 1 > "$lpd/swu_applied"
runit "$work/o28" _rollback; rc=$?
if [ $rc = 0 ] && [ "$(cat "$lpd/swu_applied")" = 1 ] && [ "$(cat "$lpd/rootb_errcnt")" = 2 ] && grep -q CRITICAL "$work/o28"; then
  ok "rollback with a failed selection restore: errcnt 2, swu_applied 1"
else bad "failed rollback (rc=$rc, errcnt=$(cat "$lpd/rootb_errcnt"), swu_applied=$(cat "$lpd/swu_applied"))" "$work/o28"; fi
fixture a; lpd=$R/sys/devices/platform/lpgpr; echo 0x10 > "$R/fake-partition-config"; echo 2 > "$lpd/rootb_errcnt"; echo 1 > "$lpd/swu_applied"
XPATH="$okbin:"; runit "$work/o28b" _rollback; rc=$?; XPATH=
if [ $rc = 0 ] && [ "$(cat "$lpd/swu_applied")" = 0 ] && [ "$(cat "$lpd/rootb_errcnt")" = 0 ] && [ "$(cat "$R/fake-partition-config")" = 0x08 ]; then
  ok "rollback with a good restore: boot partition 1, errcnt 0, swu_applied 0"
else bad "good rollback (rc=$rc, pc=$(cat "$R/fake-partition-config"))" "$work/o28b"; fi

# 29. review F3, F5, F7: the return command selects before clearing the flag and refuses with a
#     staged stock update; boot-ok looks for 10.11.99.1 on the USB gadget only
rt=$ov/usr/bin/omarkable-return-to-remarkable; bo=$ov/usr/lib/omarkable/full/boot-ok
sel=$(grep -n '^omk_select_slot "$stock"' "$rt" | cut -d: -f1); clr=$(grep -n '^omk_lp_set swu_applied 0' "$rt" | cut -d: -f1)
if [ -n "$sel" ] && [ -n "$clr" ] && [ "$sel" -lt "$clr" ] && grep -q 'swu_status' "$rt" \
   && grep -q 'addr show dev usb1' "$bo" && ! grep -q 'addr show 2>' "$bo"; then
  ok "return: select then clear, refuse a staged update; boot-ok checks usb0/usb1 only"
else bad "return command and boot-ok order/scope (select line $sel, clear line $clr)"; fi

# 30. the USB network is configured without a cable too (else every start without one fails)
if grep -q '^ConfigureWithoutCarrier=yes' "$ov/etc/systemd/network/20-omarkable-usb0.network" \
   && grep -q '^ConfigureWithoutCarrier=yes' "$ov/etc/systemd/network/20-omarkable-usb1.network"; then
  ok "USB network configured with or without a cable"
else bad "ConfigureWithoutCarrier missing"; fi

# 31. the keep list: a required package missing from the light root refuses prepare, and no
#     kept package is on the leave-out list (operator: full mode gets light mode's default app
#     set, Codex, the compiler and the 1Password app included, now that the home lives on the data
#     partition; Firefox is not shipped at all, 2026-12-26)
fixture a; rm -rf "$H/root/var/lib/pacman/local/claude-code-1.0-1"; runit "$work/o31" prepare; rc=$?
if [ $rc = 3 ] && grep -q 'keep.txt requires the package claude-code' "$work/o31"; then ok "prepare refuses when a kept package is missing"; else bad "keep list (rc=$rc)" "$work/o31"; fi
# 31b. a base image root built with --proprietary leave-out names claude-code in image-left-out.txt:
#      the keep list does not require it there (omarkable-left-out installs it after the first start)
mkdir -p "$H/root/var/lib/omarkable"; printf '# left out\npackage claude-code defaults LicenseRef-claude-code\n' > "$H/root/var/lib/omarkable/image-left-out.txt"
runit "$work/o31b" prepare; rc=$?
if ! grep -q 'keep.txt requires the package claude-code' "$work/o31b"; then ok "a package the base image left out (image-left-out.txt) is not required by the keep list"; else bad "keep list with image-left-out.txt (rc=$rc)" "$work/o31b"; fi
rm -f "$H/root/var/lib/omarkable/image-left-out.txt"
clash=$(sed 's/#.*//' "$full/keep.txt" | awk 'NF == 1 { sub(/^\?/, "", $1); print $1 }' | while read -r k; do
  sed 's/#.*//' "$full/slim-packages.txt" | awk 'NF { sub(/^\?/, "", $1); print $1 }' | grep -qx -- "$k" && echo "$k"; done)
left=$(sed 's/#.*//' "$full/slim-packages.txt" | awk 'NF { sub(/^\?/, "", $1); print $1 }' | grep -x -e openai-codex -e 1password -e base-devel -e gcc -e libmakepkg-dropins)
if [ -z "$clash" ] && [ -z "$left" ] && grep -qx 'brave-bin' "$full/keep.txt" && grep -qx 'claude-code' "$full/keep.txt" \
   && grep -qx 'openai-codex' "$full/keep.txt" && grep -qx 'base-devel' "$full/keep.txt" && grep -qx '?1password' "$full/keep.txt" \
   && ! grep -qi firefox "$full/keep.txt" "$full/slim-packages.txt"; then
  ok "keep and leave-out lists give full mode light mode's default apps (Brave, Claude Code, Codex, the compiler; the 1Password app when light mode has it; no Firefox)"
else bad "keep/leave-out: clash '$clash', still left out '$left'"; fi
# 31c. the compiler works in the slot: C headers, libc_nonshared.a and the other build files of
#      light mode's root are no longer left out
built=$(sed 's/#.*//' "$full/slim-paths.txt" | awk 'NF' | grep -x -e '/usr/include/\*' -e '/usr/lib/pkgconfig/\*' -e '/usr/share/pkgconfig/\*' -e '/usr/share/aclocal/\*' -e '/usr/lib/cmake/\*')
runit "$work/o31c" _print-filters
glibc_a=1; for a in c_nonshared c pthread dl m rt; do
  awk -v k="--include=/usr/lib/lib$a.a" -v x='--exclude=/usr/lib/*.a' '$0 == k { i = NR } $0 == x { e = NR } END { exit (i && e && i < e) ? 0 : 1 }' "$work/o31c" || glibc_a=0
done
if [ -z "$built" ] && [ "$glibc_a" = 1 ] && grep -q '^/usr/include ' "$full/lib/data-apps.txt"; then
  ok "the compiler works in the slot: headers (on the data partition), pkg-config and CMake files, and glibc's static stubs (libc_nonshared.a) stay"
else bad "slim-paths.txt still leaves out build files ($built), or glibc's static libraries ($glibc_a)" "$work/o31c"; fi
# 31b. what the full-mode session runs from rootfs/packages.txt stays in the slot: swayidle (auto-sleep,
#      omarkable-display) and iw (Wi-Fi power save in the power profiles)
if grep -qx 'swayidle' "$full/keep.txt" && grep -qx 'iw' "$full/keep.txt" \
   && grep -qx 'swayidle' "$here/../../rootfs/packages.txt" && grep -qx 'iw' "$here/../../rootfs/packages.txt"; then
  ok "keep.txt keeps swayidle and iw, which the session's auto-sleep and power profiles run"
else bad "keep.txt lacks swayidle or iw"; fi

# 32. the reMarkable's automatic updates: switched off and back on in xochitl.conf, every other
#     setting kept, the old value recorded
fixture a; xc=$R/home/root/.config/remarkable/xochitl.conf; mkdir -p "$(dirname "$xc")"
printf '[General]\nInputLocale=en_US\nUserToken=SECRET\n\n[Tooltips]\nQuickSettings=true\n' > "$xc"
runit "$work/o32" auto-update off; rc=$?
if [ $rc = 0 ] && grep -q "would write: set the reMarkable's automatic updates off" "$work/o32" && grep -q 'auto-update off --execute' "$work/o32" \
   && ! grep -q AutoUpdate "$xc"; then ok "auto-update dry run writes nothing"; else bad "auto-update dry run (rc=$rc)" "$work/o32"; fi
runit "$work/o32b" _auto-update-write off; rc1=$?
g=$(awk '/^\[/ { g = $0; next } /^AutoUpdate=/ { print g "|" $0 }' "$xc")
runit "$work/o32c" _auto-update-write on; rc2=$?
g2=$(awk '/^\[/ { g = $0; next } /^AutoUpdate=/ { print g "|" $0 }' "$xc")
if [ $rc1 = 0 ] && [ "$g" = "[General]|AutoUpdate=false" ] && [ $rc2 = 0 ] && [ "$g2" = "[General]|AutoUpdate=true" ] \
   && [ "$(grep -c AutoUpdate "$xc")" = 1 ] && grep -qx 'UserToken=SECRET' "$xc" && grep -qx 'QuickSettings=true' "$xc" \
   && grep -qx 'previous=false' "$H/full/state/auto-update.env" && ! grep -q SECRET "$work/o32b" "$work/o32c"; then
  ok "auto-update off then on: one AutoUpdate key under [General], other settings kept, old value recorded"
else bad "auto-update write ($rc1/$rc2: $g / $g2)" "$xc"; fi

# 33. install asks the same automatic-update question, and the write comes after the slot is in
fixture a; prepared_image b; printf '[General]\nInputLocale=en_US\n' > "$R/home/root/.config/remarkable/xochitl.conf"
runit "$work/o33" plan; rc=$?
runit "$work/o33b" plan --auto-update off; rc2=$?
wl=$(grep -n "would write: write the image" "$work/o33b" | cut -d: -f1); al=$(grep -n "would write: switch the reMarkable's automatic updates off" "$work/o33b" | cut -d: -f1)
if [ $rc = 3 ] && grep -q 'automatic updates are on' "$work/o33" && [ $rc2 = 0 ] && [ -n "$wl" ] && [ -n "$al" ] && [ "$wl" -lt "$al" ] \
   && grep -q -- 'install --auto-update off --execute' "$work/o33b"; then
  ok "install: automatic-update decision required; switched off after the slot is written"
else bad "install auto-update (rc=$rc/$rc2)" "$work/o33b"; fi

# 34. the power menu's commands: reboot and reboot into the reMarkable OS, both with a
#     confirmation (or --yes from a menu that asked), allowed to the session user through sudo
ov=$full/overlay
if [ -x "$ov/usr/bin/omarkable-reboot" ] && [ -x "$ov/usr/bin/omarkable-reboot-to-remarkable" ] \
   && [ "$(readlink "$ov/usr/bin/omarkable-return-to-remarkable")" = omarkable-reboot-to-remarkable ] \
   && grep -q 'NOPASSWD: /usr/bin/omarkable-reboot --yes, /usr/bin/omarkable-reboot-to-remarkable --yes' "$ov/etc/sudoers.d/20-omarkable-full" \
   && PATH="$bin:$PATH" sh "$ov/usr/bin/omarkable-reboot" < /dev/null > "$work/o34" 2>&1; then
  bad "power menu commands (reboot ran without root or confirmation)" "$work/o34"
elif grep -q 'run as root' "$work/o34" && grep -q 'auto-update off --execute' "$ov/usr/bin/omarkable-reboot-to-remarkable"; then
  ok "power menu: omarkable-reboot and omarkable-reboot-to-remarkable, confirmation or --yes, sudo rule for omk"
else bad "power menu commands" "$work/o34"; fi
# 34b. its notice about the reMarkable's automatic updates reads the setting from the reMarkable's
#      home (mounted at /run/omarkable/data in full mode) and makes no stale claim: the home is on the
#      data partition, which a stock update does not touch, and the setting can be read from here
rtr=$ov/usr/bin/omarkable-reboot-to-remarkable
printf '[General]\nAutoUpdate=false\n' > "$work/xc-off"; printf '[General]\nInputLocale=en_US\n' > "$work/xc-absent"
w_off=$(OMK_STOCK_XOCHITL_CONF=$work/xc-off sh "$rtr" --warning 2>&1)
w_abs=$(OMK_STOCK_XOCHITL_CONF=$work/xc-absent sh "$rtr" --warning 2>&1)
w_unk=$(OMK_STOCK_XOCHITL_CONF=$work/nonexistent sh "$rtr" --warning 2>&1)
case $w_off in *"automatic updates are off (AutoUpdate=false)"*) ok "reboot to reMarkable: automatic updates already off, said so" ;; *) bad "reboot to reMarkable with AutoUpdate=false: $w_off" ;; esac
case $w_abs in *"are on (the factory default"*"auto-update off --execute"*) ok "reboot to reMarkable: the factory default (on) named, with the way to switch it off" ;; *) bad "reboot to reMarkable with AutoUpdate absent: $w_abs" ;; esac
case $w_unk in *"could not be read here"*) ok "reboot to reMarkable: an unreadable setting is not guessed" ;; *) bad "reboot to reMarkable without the data partition: $w_unk" ;; esac
case "$w_off$w_abs$w_unk" in *"until the encrypted data area exists"* | *"cannot change that setting from here"*) bad "reboot to reMarkable: the stale notice is still there" ;; *) ok "reboot to reMarkable: no stale notice (encrypted data area, cannot change from here)" ;; esac
# 34c. --check (the Ctrl + Alt + reMarkable key chord asks it before its feedback, through sudo):
#      every check Go to reMarkable runs, and nothing written; a staged stock update is refused.
#      A copy of the command with its fixed paths pointed at a fake slot library and stock slot.
ck=$work/rtr-check; rm -rf "$ck"; mkdir -p "$ck/lib" "$ck/bin" "$ck/mnt"
cat > "$ck/lib/omk-slot.sh" <<EOF
omk_root_part() { echo b; }
omk_other_slot() { echo a; }
omk_slot_partno() { echo 2; }
omk_block_busy() { return 1; }
omk_lp_get() { case \$1 in swu_status) cat "$ck/swu" ;; boot_flow) echo regular ;; *) echo 0 ;; esac; }
omk_lp_set() { echo "lp_set \$*" >> "$ck/writes"; }
omk_select_slot() { echo "select \$*" >> "$ck/writes"; }
EOF
printf 'omarkable_slot=b\nstock_slot=a\n' > "$ck/lib/stock-pin.env"
printf '#!/bin/sh\necho 0\n' > "$ck/bin/id"
cat > "$ck/bin/mount" <<'EOF'
#!/bin/sh
for m; do :; done
mkdir -p "$m/boot" "$m/etc"; echo k > "$m/boot/fitImage"
printf 'NAME="Codex Linux"\nIMG_VERSION="3.29.1.0"\n' > "$m/etc/os-release"
EOF
printf '#!/bin/sh\nexit 0\n' > "$ck/bin/umount"; printf '#!/bin/sh\necho "systemctl $*" >> %s/writes\n' "$ck" > "$ck/bin/systemctl"
chmod +x "$ck/bin/"*
sed -e "s#/usr/lib/omarkable/full/#$ck/lib/#g" -e "s#/run/omarkable/stock-check#$ck/mnt#" "$rtr" > "$ck/rtr"
echo 0 > "$ck/swu"; PATH="$ck/bin:$PATH" sh "$ck/rtr" --check < /dev/null > "$work/o34c" 2>&1; rc1=$?
w1=$(cat "$ck/writes" 2>/dev/null)
echo 1 > "$ck/swu"; PATH="$ck/bin:$PATH" sh "$ck/rtr" --check < /dev/null > "$work/o34d" 2>&1; rc2=$?
w2=$(cat "$ck/writes" 2>/dev/null)
echo 0 > "$ck/swu"; PATH="$ck/bin:$PATH" sh "$ck/rtr" --yes --no-reboot < /dev/null > "$work/o34e" 2>&1; rc3=$?
if [ $rc1 = 0 ] && [ -z "$w1" ] && grep -q 'Next start: reMarkable 3.29.1.0 on root_a' "$work/o34c" \
   && [ $rc2 = 3 ] && [ -z "$w2" ] && grep -q 'refused: a stock OS update is staged' "$work/o34d" \
   && [ $rc3 = 0 ] && grep -q '^select a' "$ck/writes" \
   && grep -q 'omarkable-reboot-to-remarkable --check' "$ov/etc/sudoers.d/20-omarkable-full"; then
  ok "reboot to reMarkable --check: the same checks, nothing written, a staged update refused; sudo rule for omk"
else bad "reboot to reMarkable --check (rc=$rc1/$rc2/$rc3, writes: $w1 | $w2)" "$work/o34c"; fi

# 35. the session's panel-ready signal counts display interrupts over all CPU columns only (the
#     line from the tablet: IRQ 19, four CPUs, then the controller's own numbers)
lc=$(sed -n '/^lcdif_count() {/,/^}/p' "$ov/usr/lib/omarkable/full/session" | grep "awk" | sed 's/^ *//')
printf ' 19:      40759          5          0          2     GICv3  37 Level     imx-lcdif-crtc.0\n 20:  99 0 0 0 GICv3 38 Level other\n' > "$work/interrupts"
got=$(sed "s#/proc/interrupts#$work/interrupts#" <<EOF | sh
$lc
EOF
)
if [ "$got" = 40766 ]; then ok "session: lcdif interrupt count sums the CPU columns (40766)"; else bad "lcdif count: got '$got' from: $lc"; fi

# 36. the light root may say it is Omarchy (ID=omarchy, ID_LIKE=arch): still an Arch root
fixture a; printf 'NAME="Omarchy"\nID=omarchy\nID_LIKE=arch\n' > "$H/root/etc/os-release"; runit "$work/o36" prepare --kernel stock; rc=$?
fixture a; printf 'ID=debian\n' > "$H/root/etc/os-release"; runit "$work/o36b" prepare --kernel stock; rc2=$?
if [ $rc = 0 ] && [ $rc2 = 3 ] && grep -q 'install and test light mode first' "$work/o36b"; then ok "prepare accepts an Omarchy-branded Arch root, refuses a non-Arch one"; else bad "os-release check ($rc/$rc2)" "$work/o36"; fi

# 37. found on the tablet (2026-12-25): the install's exit trap runs under set -e, and its umount
#     of the verify mount (already unmounted after a good run) failed, which ended the trap before
#     the lock was removed and made a finished install exit non-zero. The trap must end in the
#     run's own status and remove the lock even when umount and systemctl fail (both stubs do).
fixture a; runit "$work/o37" _install-exit; rc=$?
if [ $rc = 0 ] && [ ! -e "$R/run/omarkable-full.lock" ] && grep -q '^umount ' "$log"; then
  ok "install exit trap: status 0 and the lock removed although umount and systemctl fail"
else bad "install exit trap (rc=$rc, lock $( [ -e "$R/run/omarkable-full.lock" ] && echo left || echo gone))" "$work/o37"; fi

# 38. prepare bakes a fresh SSH host key into the slot and records it, so the computer pins
#     full mode's key over the trusted stock connection before the first start (no trust on
#     first use); the tree check requires the key
fixture a; runit "$work/o38" prepare --kernel stock; rc=$?
if [ $rc = 0 ] && grep -q "would write: generate the slot's own SSH host key" "$work/o38" \
   && grep -q 'ssh_host_ed25519_key.pub' "$script" && grep -q 'host_key_ed25519=' "$script" \
   && grep -q 'host key missing in' "$script"; then
  ok "prepare: the slot gets its own SSH host key, recorded in image.env and the install marker"
else bad "host key in prepare (rc=$rc)" "$work/o38"; fi
no_writes "prepare plan with host key"

# Back on stock with omarkable installed on root_b: the installed marker, a backup of the
# previous stock release, automatic updates switched off with the old value recorded.
uninstall_fixture() {   # $1 = what root_b holds: omarkable | stock | unreadable
  fixture a; mkdir -p "$H/full/state" "$H/full/backup" "$H/full/stage"
  printf 'slot=b\nfitimage_sha256=%s\nhost_key_ed25519=ssh-ed25519 AAAAFAKE\n' "$FIT" > "$H/full/state/installed-root_b.env"
  printf 'auto_update=off\nprevious=absent\n' > "$H/full/state/auto-update.env"
  printf '[General]\nAutoUpdate=false\nInputLocale=en_US\n' > "$R/home/root/.config/remarkable/xochitl.conf"
  for n in 1 2; do echo "gz $n" > "$H/full/backup/root_b-$n.img.gz"; echo "abc$n  raw-mmcblk0p3" > "$H/full/backup/root_b-$n.img.gz.sha256"; done
  m=$R/fake-mnt/mmcblk0p3; mkdir -p "$m/etc" "$m/boot"
  case $1 in
    omarkable) printf 'NAME="omarkable"\nID=omarkable\nID_LIKE=arch\n' > "$m/etc/os-release" ;;
    stock) printf 'NAME="Codex Linux"\nIMG_VERSION="3.27.0.0"\n' > "$m/etc/os-release"; echo k > "$m/boot/fitImage" ;;
    unreadable) rm -rf "$m" ;;
  esac
}

# 39. uninstall plan: restore root_b from the oldest backup (the slot as it was before the first
#     install), restore AutoUpdate to the recorded value, remove the full-mode files; typed
#     RESTORE root_b; nothing written by the dry run
uninstall_fixture omarkable; runit "$work/o39" uninstall; rc=$?
if [ $rc = 0 ] && grep -q 'target_holds=omarkable' "$work/o39" && grep -q 'would write: write the backup .*root_b-1.img.gz back to /dev/mmcblk0p3' "$work/o39" \
   && ! grep -q 'root_b-2.img.gz back' "$work/o39" && grep -q "would write: put the reMarkable's automatic updates back as they were (previous=absent" "$work/o39" \
   && grep -q 'would write: remove the full-mode files' "$work/o39" && grep -q 'will check: /dev/mmcblk0p3 mounted read-only holds the reMarkable OS' "$work/o39" \
   && grep -q -- '--confirm "RESTORE root_b"' "$work/o39" && grep -q '^PLAN_ID=' "$work/o39" && ! grep -q 'bootpart enable' "$work/o39"; then
  ok "uninstall plan: oldest backup to root_b, AutoUpdate back, files removed, typed RESTORE root_b, boot selection untouched"
else bad "uninstall plan (rc=$rc)" "$work/o39"; fi
no_writes "uninstall plan"

# 40. no backup: the running stock slot (mounted read-only) is copied into root_b, the way the
#     vendor's updater writes the same image to either slot
uninstall_fixture omarkable; rm -f "$H"/full/backup/*; runit "$work/o40" uninstall; rc=$?
if [ $rc = 0 ] && grep -q 'would write: copy the running reMarkable slot /dev/mmcblk0p2 (root_a, mounted read-only) into /dev/mmcblk0p3' "$work/o40" \
   && grep -q 'source=running' "$work/o40"; then
  ok "uninstall without a backup copies the running stock slot into root_b"
else bad "uninstall without backup (rc=$rc)" "$work/o40"; fi
# 40b. --from running forces the copy even with a backup
uninstall_fixture omarkable; runit "$work/o40b" uninstall --from running; rc=$?
if [ $rc = 0 ] && grep -q 'source=running' "$work/o40b" && ! grep -q 'write the backup' "$work/o40b"; then ok "uninstall --from running ignores the backups"; else bad "--from running (rc=$rc)" "$work/o40b"; fi

# 41. root_b already holds the reMarkable OS (restored before, or replaced by a reMarkable
#     update): no slot write, only AutoUpdate and the files
uninstall_fixture stock; runit "$work/o41" uninstall; rc=$?
if [ $rc = 0 ] && grep -q 'target_holds=stock' "$work/o41" && ! grep -q 'would write: write the backup' "$work/o41" \
   && ! grep -q 'would write: copy the running' "$work/o41" && grep -q 'would write: remove the full-mode files' "$work/o41"; then
  ok "uninstall: a slot that already holds stock is not written"
else bad "uninstall with stock in root_b (rc=$rc)" "$work/o41"; fi

# 42. nothing to uninstall: says so and exits 0 without a plan id
fixture a; mkdir -p "$R/fake-mnt/mmcblk0p3/etc" "$R/fake-mnt/mmcblk0p3/boot"; printf 'NAME="Codex Linux"\n' > "$R/fake-mnt/mmcblk0p3/etc/os-release"; echo k > "$R/fake-mnt/mmcblk0p3/boot/fitImage"
runit "$work/o42" uninstall; rc=$?
if [ $rc = 0 ] && grep -q '^NOTHING_TO_DO:' "$work/o42" && ! grep -q '^PLAN_ID=' "$work/o42"; then ok "uninstall with nothing installed: NOTHING_TO_DO, exit 0"; else bad "nothing to uninstall (rc=$rc)" "$work/o42"; fi

# 43. uninstall refuses with a staged stock update, a pending switch, or from omarkable itself
uninstall_fixture omarkable; echo 1 > "$R/sys/devices/platform/lpgpr/swu_status"; runit "$work/o43" uninstall; rc=$?
uninstall_fixture omarkable; echo 0x10 > "$R/fake-partition-config"; runit "$work/o43b" uninstall; rc2=$?
uninstall_fixture omarkable; printf 'NAME="omarkable"\nID=omarkable\n' > "$R/etc/os-release"; runit "$work/o43c" uninstall; rc3=$?
if [ $rc = 3 ] && grep -q 'stock update is staged' "$work/o43" && [ $rc2 = 3 ] && grep -q 'switch is already pending' "$work/o43b" \
   && [ $rc3 = 3 ] && grep -q 'run this on the reMarkable OS' "$work/o43c"; then
  ok "uninstall refuses a staged update, a pending switch, and running outside the stock OS"
else bad "uninstall refusals ($rc/$rc2/$rc3)" "$work/o43"; fi

# 44. a failed-start counter left on root_b is reset after the restore
uninstall_fixture omarkable; echo 3 > "$R/sys/devices/platform/lpgpr/rootb_errcnt"; runit "$work/o44" uninstall; rc=$?
if [ $rc = 0 ] && grep -q 'would write: lpgpr rootb_errcnt=0' "$work/o44"; then ok "uninstall resets root_b's failed-start counter"; else bad "errcnt reset (rc=$rc)" "$work/o44"; fi

# 45. AutoUpdate restore: previous=absent removes the key (the factory default), previous=true
#     sets it; every other setting kept
fixture a; xc=$R/home/root/.config/remarkable/xochitl.conf; mkdir -p "$H/full/state"
printf '[General]\nAutoUpdate=false\nUserToken=SECRET\n\n[Tooltips]\nQuickSettings=true\n' > "$xc"
printf 'auto_update=off\nprevious=absent\n' > "$H/full/state/auto-update.env"
runit "$work/o45" _auto-update-restore; rc1=$?; c1=$(grep -c AutoUpdate "$xc")
printf 'auto_update=off\nprevious=true\n' > "$H/full/state/auto-update.env"
printf '[General]\nAutoUpdate=false\nUserToken=SECRET\n' > "$xc"
runit "$work/o45b" _auto-update-restore; rc2=$?
if [ $rc1 = 0 ] && [ "$c1" = 0 ] && grep -qx 'UserToken=SECRET' "$xc" && [ $rc2 = 0 ] && grep -qx 'AutoUpdate=true' "$xc" \
   && [ "$(grep -c AutoUpdate "$xc")" = 1 ] && ! grep -q SECRET "$work/o45" "$work/o45b"; then
  ok "AutoUpdate restore: absent removes the key, true sets it, other settings kept"
else bad "AutoUpdate restore ($rc1/$rc2, keys after absent: $c1)" "$work/o45"; fi

# ---------------------------------------------------------------- the kernel choice
# A slot tree as prepare leaves it (the stock kernel, the stock manifest, stock-pin.env), fake
# omarkable kernel artifacts with a test pin, and the trees for both sides. The real pin is
# full/kernel-pin.env; the tests use their own so no release file is needed.
SREL=6.12.49+git-imx8mm-ferrari-geadc2c7b4701
KREL=6.12.49-omarkable-3.29.1.0
KTAG=vtest-omk1
sha() { sha256sum "$1" | cut -d' ' -f1; }
make_slot_tree() {   # dir: an omarkable slot with the stock kernel (needs fixture's $FIT)
  t=$1; mkdir -p "$t/boot" "$t/usr/lib/omarkable/full" "$t/usr/lib/firmware" "$t/usr/lib/modules/$SREL" "$t/etc" "$t/usr/bin"
  echo "fake kernel image" > "$t/boot/fitImage"   # the fixture's stock /boot/fitImage, byte for byte
  echo "uboot" > "$t/boot/u-boot.itb"
  echo fw > "$t/usr/lib/firmware/cumulus_bridge.bit"
  echo "stock dep" > "$t/usr/lib/modules/$SREL/modules.dep"
  [ -f "$t/etc/os-release" ] || printf 'NAME="omarkable"\nID=omarkable\nID_LIKE=arch\n' > "$t/etc/os-release"
  printf 'os_version=3.29.1.0\nkernel_release=%s\nfitimage_sha256=%s\nlibqsgepaper_sha256=x\nstock_slot=a\nomarkable_slot=b\n' "$SREL" "$FIT" \
    > "$t/usr/lib/omarkable/full/stock-pin.env"
  for x in usr/lib/omarkable/full/boot-ok usr/lib/omarkable/full/session usr/bin/omarkable-return-to-remarkable; do
    printf '#!/bin/sh\n' > "$t/$x"; chmod +x "$t/$x"
  done
  (cd "$t" && find boot "usr/lib/modules/$SREL" usr/lib/firmware -type f | LC_ALL=C sort | while IFS= read -r f; do sha256sum "$f"; done) \
    > "$t/usr/lib/omarkable/full/stock-manifest.sha256"
}
make_artifacts() {   # dir: fake fitImage and modules tarball, and the test pin naming them
  a=$1; rm -rf "$a" "$work/modsrc"; mkdir -p "$a" "$work/modsrc/lib/modules/$KREL/kernel/net"
  echo "omarkable fake kernel" > "$a/fitImage"
  echo "omarkable fake kernel, gpu device trees" > "$a/fitImage-gpu"
  echo "omk dep" > "$work/modsrc/lib/modules/$KREL/modules.dep"; echo "ko" > "$work/modsrc/lib/modules/$KREL/kernel/net/tun.ko.zst"
  (cd "$work/modsrc" && tar -czf "$a/modules-$KREL.tar.gz" ./lib)
  {
    echo "OMK_KERNEL_REPO=peconi/omarkable-kernel"; echo "OMK_KERNEL_TAG=$KTAG"; echo "OMK_KERNEL_RELEASE=$KREL"
    echo "OMK_KERNEL_STOCK_RELEASE=$SREL"; echo "OMK_KERNEL_FITIMAGE=fitImage"
    echo "OMK_KERNEL_FITIMAGE_SHA256=$(sha "$a/fitImage")"; echo "OMK_KERNEL_FITIMAGE_BYTES=$(wc -c < "$a/fitImage" | tr -d ' ')"
    echo "OMK_KERNEL_GPU_FITIMAGE=fitImage-gpu"
    echo "OMK_KERNEL_GPU_FITIMAGE_SHA256=$(sha "$a/fitImage-gpu")"; echo "OMK_KERNEL_GPU_FITIMAGE_BYTES=$(wc -c < "$a/fitImage-gpu" | tr -d ' ')"
    echo "OMK_KERNEL_MODULES=modules-$KREL.tar.gz"
    echo "OMK_KERNEL_MODULES_SHA256=$(sha "$a/modules-$KREL.tar.gz")"; echo "OMK_KERNEL_MODULES_BYTES=$(wc -c < "$a/modules-$KREL.tar.gz" | tr -d ' ')"
  } > "$work/kernel-pin.env"
  KFIT=$(sha "$a/fitImage"); KGFIT=$(sha "$a/fitImage-gpu")
}
snaptree() { (cd "$1" && find . | LC_ALL=C sort | while IFS= read -r f; do if [ -f "$f" ]; then echo "$(sha256sum "$f" | cut -d' ' -f1) $f"; else echo "d $f"; fi; done); }
# omarkable full mode running on root_b with the stock kernel; the reMarkable OS on root_a
full_fixture() {
  fixture b
  printf 'NAME="omarkable"\nID=omarkable\nID_LIKE=arch\n' > "$R/etc/os-release"
  make_slot_tree "$R"
  echo 1 > "$R/sys/devices/platform/lpgpr/swu_applied"
  s=$R/fake-mnt/mmcblk0p2; mkdir -p "$s/etc" "$s/boot"; printf 'NAME="Codex Linux"\n' > "$s/etc/os-release"; echo k > "$s/boot/fitImage"
  make_artifacts "$R/var/lib/omarkable/kernel/$KTAG"
}
# the reMarkable OS on root_a, omarkable installed on root_b (its tree at fake-mnt/mmcblk0p3)
stock_kernel_fixture() {
  fixture a; mkdir -p "$H/full/state"
  printf 'slot=b\nfitimage_sha256=%s\n' "$FIT" > "$H/full/state/installed-root_b.env"
  make_slot_tree "$R/fake-mnt/mmcblk0p3"
  make_artifacts "$H/full/kernel/$KTAG"
}

# 46. the manifest rule accepts a slot as prepare leaves it (no kernel.env: the stock kernel)
fixture a; T=$work/slot46; rm -rf "$T"; make_slot_tree "$T"; make_artifacts "$work/art46"
runit "$work/o46" _slot-check "$T"; rc=$?
if [ $rc = 0 ] && grep -qx stock "$work/o46"; then ok "manifest rule: a slot from before the kernel choice counts as the stock kernel"
else bad "slot check on a stock slot (rc=$rc)" "$work/o46"; fi

# 47. kernel set omarkable on a slot tree: fitImage from the pin, the stock kernel kept as
#     fitImage.stock, the modules next to the stock ones, kernel.env and kernel-manifest, nothing left over
fixture a; T=$work/slot47; rm -rf "$T"; make_slot_tree "$T"; make_artifacts "$work/art47"
cp "$T/usr/lib/omarkable/full/stock-manifest.sha256" "$work/stockman47"
runit "$work/o47" _kernel-apply "$T" omarkable --artifacts "$work/art47"; rc=$?
runit "$work/o47b" _slot-check "$T"; rc2=$?
kd=$T/usr/lib/omarkable/full
if [ $rc = 0 ] && [ $rc2 = 0 ] && grep -qx omarkable "$work/o47b" && [ "$(sha "$T/boot/fitImage")" = "$KFIT" ] \
   && [ "$(sha "$T/boot/fitImage.stock")" = "$FIT" ] && [ -f "$T/usr/lib/modules/$KREL/modules.dep" ] && [ -f "$T/usr/lib/modules/$SREL/modules.dep" ] \
   && grep -qx 'kernel=omarkable' "$kd/kernel.env" && grep -qx "kernel_release=$KREL" "$kd/kernel.env" && grep -qx "fitimage_sha256=$KFIT" "$kd/kernel.env" \
   && grep -qx "module_trees=$SREL $KREL" "$kd/kernel.env" && grep -q "  usr/lib/modules/$KREL/kernel/net/tun.ko.zst\$" "$kd/kernel-manifest.sha256" \
   && grep -q "^$KFIT  boot/fitImage\$" "$kd/kernel-manifest.sha256" \
   && [ -z "$(find "$T/usr/lib/modules" -mindepth 1 -maxdepth 1 -name '.*')" ] && [ ! -e "$kd/kernel-pending.env" ] && [ ! -e "$T/boot/fitImage.prev" ] && [ ! -e "$T/boot/fitImage.new" ] \
   && [ ! -e "$T/lib" ] && cmp -s "$kd/stock-manifest.sha256" "$work/stockman47"; then
  ok "kernel set omarkable: pinned fitImage, stock kept as fitImage.stock, modules beside the stock ones, manifests written, no leftovers"
else bad "kernel set omarkable on a tree (rc=$rc/$rc2)" "$work/o47"; cat "$work/o47b" | sed 's/^/     | /'; fi

# 48. the manifest rule, each clause on its own: every broken slot is refused with its reason
skc() {   # name expected-reason: break a copy of the slot from 47 with the commands on stdin, check it
  rm -rf "$work/s48"; cp -Rp "$work/slot47" "$work/s48"; (cd "$work/s48" && sh -s); runit "$work/o48" _slot-check "$work/s48"; r=$?
  if [ $r != 0 ] && grep -q "$2" "$work/o48"; then ok "manifest rule refuses: $1"; else bad "manifest rule accepted: $1 (rc=$r)" "$work/o48"; fi
}
fixture a
skc "a module file changed" "differ from kernel-manifest" <<EOF
echo evil > usr/lib/modules/$KREL/kernel/net/tun.ko.zst
EOF
skc "another fitImage than the recorded one" "differ from kernel-manifest" <<'EOF'
echo other kernel > boot/fitImage
EOF
skc "the stock kernel copy missing (no way back)" "not kept as boot/fitImage.stock" <<'EOF'
rm boot/fitImage.stock
EOF
skc "kernel.env and the manifest disagree" "disagree about boot/fitImage" <<'EOF'
sed 's/^fitimage_sha256=.*/fitimage_sha256=0000000000000000000000000000000000000000000000000000000000000000/' usr/lib/omarkable/full/kernel.env > k && mv k usr/lib/omarkable/full/kernel.env
EOF
skc "a stock file changed" "stock files .* differ" <<'EOF'
echo bad > usr/lib/firmware/cumulus_bridge.bit
EOF
skc "an interrupted kernel change" "kernel change was interrupted" <<'EOF'
echo kernel=omarkable > usr/lib/omarkable/full/kernel-pending.env
EOF
skc "kernel.env says stock while the fitImage is not" "says stock, but boot/fitImage is not" <<'EOF'
sed 's/^kernel=.*/kernel=stock/' usr/lib/omarkable/full/kernel.env > k && mv k usr/lib/omarkable/full/kernel.env
EOF
skc "omarkable's kernel without its module tree in the manifest" "does not cover the module tree" <<EOF
grep -v '  usr/lib/modules/' usr/lib/omarkable/full/kernel-manifest.sha256 > m && mv m usr/lib/omarkable/full/kernel-manifest.sha256
EOF
# the state the tablet was left in on 2026-12-25: our fitImage copied in by hand, no record of it
skc "a hand-installed kernel with no record (no kernel.env)" "records no kernel choice" <<'EOF'
rm usr/lib/omarkable/full/kernel.env usr/lib/omarkable/full/kernel-manifest.sha256
EOF

# 49. kernel set stock on an omarkable slot: the stock fitImage back (from fitImage.stock), omarkable's
#     module tree and fitImage.stock gone, the records say stock
fixture a; T=$work/slot49; rm -rf "$T"; cp -Rp "$work/slot47" "$T"; make_artifacts "$work/art47"
runit "$work/o49" _kernel-apply "$T" stock; rc=$?
runit "$work/o49b" _slot-check "$T"; rc2=$?
kd=$T/usr/lib/omarkable/full
if [ $rc = 0 ] && [ $rc2 = 0 ] && grep -qx stock "$work/o49b" && [ "$(sha "$T/boot/fitImage")" = "$FIT" ] && [ ! -e "$T/boot/fitImage.stock" ] \
   && [ ! -e "$T/usr/lib/modules/$KREL" ] && [ -f "$T/usr/lib/modules/$SREL/modules.dep" ] && grep -qx 'kernel=stock' "$kd/kernel.env" \
   && grep -qx "module_trees=$SREL" "$kd/kernel.env" && [ "$(wc -l < "$kd/kernel-manifest.sha256" | tr -d ' ')" = 1 ] && [ ! -e "$kd/kernel-pending.env" ]; then
  ok "kernel set stock: the stock fitImage back, omarkable's modules and fitImage.stock removed, records say stock"
else bad "kernel set stock on a tree (rc=$rc/$rc2)" "$work/o49"; fi
# the same from the hand-installed state (no records): the stock kernel comes from fitImage.stock
T=$work/slot49c; rm -rf "$T"; cp -Rp "$work/slot47" "$T"; rm "$T/usr/lib/omarkable/full/kernel.env" "$T/usr/lib/omarkable/full/kernel-manifest.sha256"
runit "$work/o49c" _kernel-apply "$T" stock; rc=$?
if [ $rc = 0 ] && [ "$(sha "$T/boot/fitImage")" = "$FIT" ] && [ ! -e "$T/usr/lib/modules/$KREL" ]; then
  ok "kernel set stock repairs a hand-installed kernel (stock fitImage from fitImage.stock, the pinned module tree removed)"
else bad "kernel set stock from the hand-installed state (rc=$rc)" "$work/o49c"; fi

# 50. a fitImage that is not the pinned one is refused before anything changes
fixture a; T=$work/slot50; rm -rf "$T"; make_slot_tree "$T"; make_artifacts "$work/art50"; echo "tampered" > "$work/art50/fitImage"
before=$(snaptree "$T"); runit "$work/o50" _kernel-apply "$T" omarkable --artifacts "$work/art50"; rc=$?
if [ $rc = 6 ] && grep -q 'is not the pinned fitImage' "$work/o50" && [ "$(snaptree "$T")" = "$before" ]; then
  ok "kernel set omarkable refuses a fitImage that is not the pinned one; the slot is untouched"
else bad "tampered fitImage (rc=$rc)" "$work/o50"; fi
# a modules tarball (matching its pin) with a member outside lib/modules/<release> is refused too
fixture a; T=$work/slot50b; rm -rf "$T"; make_slot_tree "$T"; make_artifacts "$work/art50b"
mkdir -p "$work/modsrc/etc"; echo "root::0:0::/:/bin/sh" > "$work/modsrc/etc/passwd"
(cd "$work/modsrc" && tar -czf "$work/art50b/modules-$KREL.tar.gz" ./lib ./etc)
sed -e "s/^OMK_KERNEL_MODULES_SHA256=.*/OMK_KERNEL_MODULES_SHA256=$(sha "$work/art50b/modules-$KREL.tar.gz")/" \
  -e "s/^OMK_KERNEL_MODULES_BYTES=.*/OMK_KERNEL_MODULES_BYTES=$(wc -c < "$work/art50b/modules-$KREL.tar.gz" | tr -d ' ')/" "$work/kernel-pin.env" > "$work/pin50b" \
  && mv "$work/pin50b" "$work/kernel-pin.env"
before=$(snaptree "$T"); runit "$work/o50b" _kernel-apply "$T" omarkable --artifacts "$work/art50b"; rc=$?
if [ $rc = 6 ] && grep -q 'holds files outside lib/modules' "$work/o50b" && [ "$(snaptree "$T")" = "$before" ] && [ ! -e "$T/etc/passwd" ]; then
  ok "kernel set omarkable refuses a modules tarball with files outside lib/modules/<release> (never tar -C /)"
else bad "modules tarball members (rc=$rc)" "$work/o50b"; fi

# 51. a check that fails after the swap puts the previous kernel back, byte for byte
fixture a; T=$work/slot51; rm -rf "$T"; make_slot_tree "$T"; make_artifacts "$work/art51"
before=$(snaptree "$T"); OMK_FULL_TEST_KERNEL_FAIL=after-swap; export OMK_FULL_TEST_KERNEL_FAIL
runit "$work/o51" _kernel-apply "$T" omarkable --artifacts "$work/art51"; rc=$?; unset OMK_FULL_TEST_KERNEL_FAIL
if [ $rc = 6 ] && grep -q 'previous kernel is back' "$work/o51" && [ "$(snaptree "$T")" = "$before" ]; then
  ok "kernel set rollback: a failed check after the swap restores the previous slot exactly"
else bad "kernel rollback (rc=$rc)" "$work/o51"; echo "$before" > "$work/b51"; snaptree "$T" > "$work/a51"; diff "$work/b51" "$work/a51" | head -5 | sed 's/^/     | /'; fi

# 52. kernel set plan from the reMarkable side: mounts omarkable's slot read-write, puts the kernel in,
#     checks it read-only again; no boot selection change, no counter armed (switch arms it); typed KERNEL root_b
stock_kernel_fixture; runit "$work/o52" kernel set omarkable; rc=$?
if [ $rc = 0 ] && grep -q '^side=stock' "$work/o52" && grep -q '^slot_kernel=unrecorded' "$work/o52" && grep -q "^kernel_pin=$KTAG" "$work/o52" \
   && grep -q 'would write: mount /dev/mmcblk0p3 (root_b' "$work/o52" && grep -q "would write: put omarkable's kernel $KTAG into root_b" "$work/o52" \
   && grep -q 'will check: /dev/mmcblk0p3 mounted read-only again starts the omarkable kernel' "$work/o52" \
   && grep -q -- '--confirm "KERNEL root_b"' "$work/o52" && grep -q '^PLAN_ID=' "$work/o52" \
   && ! grep -q 'bootpart enable' "$work/o52" && ! grep -q 'rootb_errcnt=2' "$work/o52"; then
  ok "kernel set from the reMarkable side: plan writes only root_b's kernel, checks it, typed KERNEL root_b"
else bad "kernel set plan, stock side (rc=$rc)" "$work/o52"; fi
no_writes "kernel set plan, stock side"

# 53. after a failed start of the new kernel (rootb_errcnt=3) kernel set stock clears the counter;
#     a staged stock update refuses
stock_kernel_fixture; echo 3 > "$R/sys/devices/platform/lpgpr/rootb_errcnt"
runit "$work/o53" _kernel-apply "$R/fake-mnt/mmcblk0p3" omarkable --artifacts "$H/full/kernel/$KTAG"
runit "$work/o53" kernel set stock; rc=$?
stock_kernel_fixture; echo 1 > "$R/sys/devices/platform/lpgpr/swu_status"; runit "$work/o53b" kernel set stock; rc2=$?
if [ $rc = 0 ] && grep -q 'would write: lpgpr rootb_errcnt=0' "$work/o53" && grep -q 'slot_kernel=omarkable' "$work/o53" \
   && grep -q 'would write: record the stock kernel in root_b' "$work/o53" && [ $rc2 = 3 ] && grep -q 'stock update is staged' "$work/o53b"; then
  ok "kernel set stock after a fallback clears root_b's counter; a staged update refuses"
else bad "kernel set stock after a fallback ($rc/$rc2)" "$work/o53"; fi

# 54. kernel set omarkable without the kernel files (or with a wrong one) is refused in the plan
stock_kernel_fixture; rm -rf "$H/full/kernel"; runit "$work/o54" kernel set omarkable; rc=$?
stock_kernel_fixture; echo x >> "$H/full/kernel/$KTAG/modules-$KREL.tar.gz"; runit "$work/o54b" kernel set omarkable; rc2=$?
if [ $rc = 3 ] && grep -q "kernel files are not in" "$work/o54" && [ $rc2 = 3 ] && grep -q 'is not the pinned modules tarball' "$work/o54b"; then
  ok "kernel set omarkable refuses missing or wrong kernel files"
else bad "kernel files check ($rc/$rc2)" "$work/o54"; fi

# 55. kernel set from omarkable full mode: one attempt armed BEFORE the files change, then the
#     restart; no boot selection change; typed KERNEL root_b
full_fixture; runit "$work/o55" kernel set omarkable; rc=$?
al=$(grep -n 'would write: lpgpr rootb_errcnt=2' "$work/o55" | cut -d: -f1); kl=$(grep -n "would write: put omarkable's kernel" "$work/o55" | cut -d: -f1)
rl=$(grep -n 'would write: sync and restart' "$work/o55" | cut -d: -f1)
if [ $rc = 0 ] && grep -q '^side=full' "$work/o55" && grep -q 'target_slot=b (/dev/mmcblk0p3, the running omarkable slot)' "$work/o55" \
   && grep -q 'stock_slot=root_a holds stock' "$work/o55" && [ -n "$al" ] && [ -n "$kl" ] && [ -n "$rl" ] && [ "$al" -lt "$kl" ] && [ "$kl" -lt "$rl" ] \
   && grep -q -- '--confirm "KERNEL root_b"' "$work/o55" && ! grep -q 'bootpart enable' "$work/o55" \
   && grep -q '^To perform exactly this plan: omarkable-kernel set omarkable --execute --plan-id' "$work/o55"; then
  ok "kernel set in full mode: one attempt armed first, then the kernel, then the restart; typed KERNEL root_b; the command shown is omarkable-kernel"
else bad "kernel set plan, full side (rc=$rc, lines $al/$kl/$rl)" "$work/o55"; fi
no_writes "kernel set plan, full side"
runit "$work/o55b" kernel set stock; rc=$?
if [ $rc = 0 ] && grep -q 'would write: record the stock kernel in / (root_b, running)' "$work/o55b"; then ok "kernel set stock in full mode needs no kernel files"
else bad "kernel set stock, full side (rc=$rc)" "$work/o55b"; fi

# 56. full mode refuses without an acknowledged start, without a readable way back, on a falcon start
full_fixture; echo 1 > "$R/sys/devices/platform/lpgpr/rootb_errcnt"; runit "$work/o56" kernel set omarkable; rc=$?
full_fixture; rm -rf "$R/fake-mnt/mmcblk0p2"; runit "$work/o56b" kernel set omarkable; rc2=$?
full_fixture; echo falcon > "$R/sys/devices/platform/lpgpr/boot_flow"; runit "$work/o56c" kernel set stock; rc3=$?
if [ $rc = 3 ] && grep -q 'not acknowledged yet' "$work/o56" && [ $rc2 = 3 ] && grep -q 'no way back' "$work/o56b" \
   && [ $rc3 = 3 ] && grep -q 'falcon start would reuse' "$work/o56c"; then
  ok "kernel set in full mode refuses: unacknowledged start, no readable stock slot, falcon boot flow"
else bad "full-side refusals ($rc/$rc2/$rc3)" "$work/o56"; fi

# 57. switch accepts either kernel as long as the slot matches its manifests, and refuses the
#     state left on 2026-12-25 (our fitImage copied in by hand, no record) with the way out
stock_kernel_fixture; printf '[General]\nAutoUpdate=false\n' > "$R/home/root/.config/remarkable/xochitl.conf"
runit "$work/o57x" _kernel-apply "$R/fake-mnt/mmcblk0p3" omarkable --artifacts "$H/full/kernel/$KTAG"
runit "$work/o57" switch; rc=$?
rm "$R/fake-mnt/mmcblk0p3/usr/lib/omarkable/full/kernel.env" "$R/fake-mnt/mmcblk0p3/usr/lib/omarkable/full/kernel-manifest.sha256"
runit "$work/o57b" switch; rc2=$?
if [ $rc = 0 ] && grep -q "^slot_kernel=omarkable $KREL" "$work/o57" && grep -q 'lpgpr rootb_errcnt=2' "$work/o57" \
   && [ $rc2 = 3 ] && grep -q 'does not match its manifests' "$work/o57b" && grep -q 'kernel set stock' "$work/o57b"; then
  ok "switch: accepts omarkable's kernel matching its manifest, refuses an unrecorded one with the way out"
else bad "switch with either kernel ($rc/$rc2)" "$work/o57"; sed 's/^/     | /' "$work/o57b"; fi
# and the stock kernel recorded the new way
stock_kernel_fixture; printf '[General]\nAutoUpdate=false\n' > "$R/home/root/.config/remarkable/xochitl.conf"
runit "$work/o57c" _kernel-apply "$R/fake-mnt/mmcblk0p3" stock; runit "$work/o57d" switch; rc=$?
if [ $rc = 0 ] && grep -q "^slot_kernel=stock $SREL" "$work/o57d"; then ok "switch accepts the stock kernel recorded in kernel.env"
else bad "switch with the stock kernel recorded (rc=$rc)" "$work/o57d"; fi

# 58. prepare: --kernel omarkable puts the pinned kernel into the stage (refused without its
#     files, with --kernel stock named as the other choice); omarkable's kernel is the default;
#     --kernel stock records the stock kernel
fixture a; make_artifacts "$H/full/kernel/$KTAG"; runit "$work/o58" prepare --kernel omarkable; rc=$?
fixture a; make_artifacts "$work/elsewhere"; runit "$work/o58b" prepare --kernel omarkable; rc2=$?
fixture a; make_artifacts "$H/full/kernel/$KTAG"; runit "$work/o58c" prepare; rc3=$?
fixture a; runit "$work/o58d" prepare --kernel stock; rc4=$?
fixture a; runit "$work/o58e" prepare; rc5=$?
if [ $rc = 0 ] && grep -qx 'kernel=omarkable' "$work/o58" && grep -q "^kernel_pin=$KTAG" "$work/o58" \
   && grep -q "would write: put omarkable's kernel $KTAG into .*/full/stage/root" "$work/o58" && grep -q 'prepare --kernel omarkable --execute' "$work/o58" \
   && [ $rc2 = 3 ] && grep -q 'kernel files are not in' "$work/o58b" && grep -q -- '--kernel stock' "$work/o58b" \
   && [ $rc3 = 0 ] && grep -qx 'kernel=omarkable' "$work/o58c" && grep -q "would write: put omarkable's kernel $KTAG into .*/full/stage/root" "$work/o58c" \
   && [ $rc4 = 0 ] && grep -qx 'kernel=stock' "$work/o58d" && grep -q 'would write: record the stock kernel in .*/full/stage/root' "$work/o58d" \
   && [ $rc5 = 3 ] && grep -qx 'kernel=omarkable' "$work/o58e" && grep -q 'kernel files are not in' "$work/o58e"; then
  ok "prepare stages omarkable's pinned kernel by default and with --kernel omarkable; --kernel stock records the stock kernel"
else bad "prepare with a kernel choice ($rc/$rc2/$rc3/$rc4/$rc5)" "$work/o58c"; fi
no_writes "prepare plan with omarkable's kernel"

# 59. install: the plan names the image's kernel; --kernel must agree with it; --kernel elsewhere is a usage error
fixture a; prepared_image b; printf 'kernel=omarkable\nkernel_release=%s\nkernel_fitimage_sha256=abc\n' "$KREL" >> "$H/full/stage/image.env"
runit "$work/o59" plan; rc=$?; runit "$work/o59b" plan --kernel stock; rc2=$?; runit "$work/o59c" switch --kernel omarkable; rc3=$?
runit "$work/o59d" plan --kernel omarkable; rc4=$?
if [ $rc = 0 ] && grep -q "^image_kernel=omarkable $KREL" "$work/o59" && [ $rc2 = 3 ] && grep -q 'image holds the omarkable kernel, not stock' "$work/o59b" \
   && [ $rc3 = 2 ] && grep -q 'kernel set stock|omarkable' "$work/o59c" && [ $rc4 = 0 ] && grep -q 'install --kernel omarkable --execute' "$work/o59d"; then
  ok "install: plan names the image's kernel, --kernel must match it, --kernel with switch is refused"
else bad "install kernel checks ($rc/$rc2/$rc3/$rc4)" "$work/o59"; fi
fixture a; prepared_image b; runit "$work/o59e" plan; rc=$?
if [ $rc = 0 ] && grep -q '^image_kernel=stock' "$work/o59e"; then ok "install: an image from before the kernel choice holds the stock kernel"
else bad "old image.env (rc=$rc)" "$work/o59e"; fi

# 60. kernel status, both sides: read-only, says what the slot starts and whether it matches
stock_kernel_fixture; runit "$work/o60x" _kernel-apply "$R/fake-mnt/mmcblk0p3" omarkable --artifacts "$H/full/kernel/$KTAG"
runit "$work/o60" kernel status; rc=$?
full_fixture; runit "$work/o60b" kernel status; rc2=$?
if [ $rc = 0 ] && grep -q '^side=stock' "$work/o60" && grep -q "^slot_kernel=omarkable $KREL" "$work/o60" && grep -q '^slot_kernel_check=ok' "$work/o60" \
   && grep -q '^slot_fitimage=the pinned omarkable kernel' "$work/o60" && [ $rc2 = 0 ] && grep -q '^side=full' "$work/o60b" \
   && grep -q '^slot_fitimage=the stock kernel' "$work/o60b" && grep -q '^running_kernel=' "$work/o60b"; then
  ok "kernel status on both sides"
else bad "kernel status ($rc/$rc2)" "$work/o60"; fi
no_writes "kernel status"

# 61. uninstall takes a slot with omarkable's kernel like any omarkable slot
uninstall_fixture omarkable; make_slot_tree "$R/fake-mnt/mmcblk0p3"; make_artifacts "$work/art61"
runit "$work/o61x" _kernel-apply "$R/fake-mnt/mmcblk0p3" omarkable --artifacts "$work/art61"
runit "$work/o61" uninstall; rc=$?
if [ $rc = 0 ] && grep -q 'target_holds=omarkable' "$work/o61" && grep -q 'would write: write the backup .*root_b-1.img.gz back' "$work/o61"; then
  ok "uninstall restores a slot that runs omarkable's kernel"
else bad "uninstall with omarkable's kernel (rc=$rc)" "$work/o61"; fi

# 62. the slot carries omarkable-kernel and what it runs; the copy of install-full.sh in a slot finds
#     its library next to it (/usr/lib/omarkable/full has no lib/ folder)
fl=$work/flat62; rm -rf "$fl"; mkdir -p "$fl"; cp "$script" "$full/lib/omk-slot.sh" "$full/kernel-pin.env" "$fl/"
full_fixture
PATH="$bin:$PATH" OMK_FULL_SYSROOT=$R OMK_HOME=$H OMK_MMC=mmc OMK_FULL_TEST_KERNEL_PIN=$work/kernel-pin.env sh "$fl/install-full.sh" kernel status > "$work/o62" 2>&1; rc=$?
if [ $rc = 0 ] && grep -q '^side=full' "$work/o62" && [ -x "$ov/usr/bin/omarkable-kernel" ] \
   && grep -q 'exec sh /usr/lib/omarkable/full/install-full.sh kernel "$@"' "$ov/usr/bin/omarkable-kernel" \
   && grep -q 'for f in install-full.sh kernel-pin.env; do' "$script" && grep -q 'usr/bin/omarkable-kernel' "$script"; then
  ok "omarkable-kernel in the slot runs the slot's own install-full.sh, which finds omk-slot.sh beside it"
else bad "slot copy of install-full.sh (rc=$rc)" "$work/o62"; fi

# 63. the real pin is well formed, and no kernel file is ever tracked in this repository. Every value is read
#     from full/kernel-pin.env itself (the source of truth), so a kernel bump needs no edit here: the tag is
#     omarkable's release of this kernel version (v<version>-omk<N>), the commit a full sha, every sum a sha256
p=$full/kernel-pin.env
pv() { sed -n "s/^$1=//p" "$p"; }
ptag=$(pv OMK_KERNEL_TAG); pcommit=$(pv OMK_KERNEL_COMMIT)
shas_ok=1
for k in OMK_KERNEL_FITIMAGE_SHA256 OMK_KERNEL_GPU_FITIMAGE_SHA256 OMK_KERNEL_MODULES_SHA256 OMK_KERNEL_SHA256SUMS_SHA256; do
  pv "$k" | grep -Eqx '[0-9a-f]{64}' || { shas_ok=0; echo "     | pin $k is not a sha256: $(pv "$k")"; }
done
for k in OMK_KERNEL_FITIMAGE_BYTES OMK_KERNEL_GPU_FITIMAGE_BYTES OMK_KERNEL_MODULES_BYTES; do
  pv "$k" | grep -Eqx '[1-9][0-9]{6,}' || { shas_ok=0; echo "     | pin $k is not a size of 1 MB or more: $(pv "$k")"; }
done
printf '%s\n' "$pcommit" | grep -Eqx '[0-9a-f]{40}' || { shas_ok=0; echo "     | pin OMK_KERNEL_COMMIT is not a full sha: $pcommit"; }
printf '%s\n' "$ptag" | grep -Eqx "v${KREL%%-*}-omk[1-9][0-9]*" || { shas_ok=0; echo "     | pin OMK_KERNEL_TAG $ptag is not v${KREL%%-*}-omk<N>"; }
if [ "$shas_ok" = 1 ] && [ "$(pv OMK_KERNEL_REPO)" = peconi/omarkable-kernel ] \
   && [ "$(pv OMK_KERNEL_RELEASE)" = "$KREL" ] && [ "$(pv OMK_KERNEL_STOCK_RELEASE)" = "$SREL" ] \
   && [ "$(pv OMK_KERNEL_FITIMAGE)" = fitImage ] && [ "$(pv OMK_KERNEL_GPU_FITIMAGE)" = fitImage-gpu ] \
   && [ "$(pv OMK_KERNEL_MODULES)" = "modules-$KREL.tar.gz" ] \
   && ! (cd "$full/.." && git ls-files 2>/dev/null | grep -Eq '(^|/)fitImage[^/]*$|\.ko(\.zst|\.xz|\.gz)?$|modules-.*\.tar\.gz$'); then
  ok "kernel pin: $ptag of peconi/omarkable-kernel, well formed; no fitImage or module tracked in the repository"
else bad "kernel pin or tracked kernel files"; fi

# 63b. the pin agrees with itself and with the docs, whatever release it names: its comment names the commit
#      of the release's build-info.txt, docs/full-mode.md names the pinned release as omarkable's kernel (the
#      kernels table and the pin's paragraph: tag and short commit) and the pinned files by the prefixes of
#      their sums. A bump that leaves any of them behind fails here with the line to update
rc_ok=1
pshort=$(printf '%.7s' "$pcommit")
grep -q "build-info.txt: omarkable-kernel $pshort)" "$p" || { rc_ok=0; echo "     | the pin's comment does not name the commit $pshort (build-info.txt: omarkable-kernel $pshort)"; }
fm=$full/../docs/full-mode.md
grep -q "release \`$ptag\` (" "$fm" || { rc_ok=0; echo "     | docs/full-mode.md's kernels table does not name release \`$ptag\`"; }
grep -q "tag \`$ptag\`, commit \`$pshort\`" "$fm" || { rc_ok=0; echo "     | docs/full-mode.md does not name tag \`$ptag\`, commit \`$pshort\`"; }
for k in OMK_KERNEL_FITIMAGE_SHA256 OMK_KERNEL_GPU_FITIMAGE_SHA256 OMK_KERNEL_MODULES_SHA256; do
  pre=$(pv "$k" | cut -c1-8)
  grep -q "\`$pre\.\.\.\`" "$fm" || { rc_ok=0; echo "     | docs/full-mode.md does not name $k by its prefix $pre..."; }
done
if [ "$rc_ok" = 1 ]; then
  ok "kernel pin: $ptag (commit $pshort) named the same in the pin's comment and docs/full-mode.md, with the pinned files' sums"
else bad "kernel pin $ptag: its comment or docs/full-mode.md names another release or other files"; fi

# ---------------------------------------------------------------- the GPU kernel (omarkable-gpu)
# The same kernel and modules as omarkable, started with the device trees that enable the Vivante
# GPU for etnaviv (the release's fitImage-gpu, pinned by its own sha256). A third value of the
# same choice: recorded, manifest-checked and armed exactly like the other two.

# 64. kernel set omarkable-gpu on a slot tree: the pinned fitImage-gpu, the stock kernel kept, the
#     same module tree as omarkable's kernel, records say omarkable-gpu
fixture a; T=$work/slot64; rm -rf "$T"; make_slot_tree "$T"; make_artifacts "$work/art64"
runit "$work/o64" _kernel-apply "$T" omarkable-gpu --artifacts "$work/art64"; rc=$?
runit "$work/o64b" _slot-check "$T"; rc2=$?
kd=$T/usr/lib/omarkable/full
if [ $rc = 0 ] && [ $rc2 = 0 ] && grep -qx omarkable-gpu "$work/o64b" && [ "$(sha "$T/boot/fitImage")" = "$KGFIT" ] \
   && [ "$(sha "$T/boot/fitImage.stock")" = "$FIT" ] && [ -f "$T/usr/lib/modules/$KREL/modules.dep" ] \
   && grep -qx 'kernel=omarkable-gpu' "$kd/kernel.env" && grep -qx "kernel_release=$KREL" "$kd/kernel.env" && grep -qx "fitimage_sha256=$KGFIT" "$kd/kernel.env" \
   && grep -qx "module_trees=$SREL $KREL" "$kd/kernel.env" && grep -q "^$KGFIT  boot/fitImage\$" "$kd/kernel-manifest.sha256" \
   && grep -q "  usr/lib/modules/$KREL/kernel/net/tun.ko.zst\$" "$kd/kernel-manifest.sha256" \
   && [ -z "$(find "$T/usr/lib/modules" -mindepth 1 -maxdepth 1 -name '.*')" ] && [ ! -e "$kd/kernel-pending.env" ] && [ ! -e "$T/boot/fitImage.prev" ]; then
  ok "kernel set omarkable-gpu: the pinned fitImage-gpu, stock kept as fitImage.stock, omarkable's modules, records say omarkable-gpu"
else bad "kernel set omarkable-gpu on a tree (rc=$rc/$rc2)" "$work/o64"; sed 's/^/     | /' "$work/o64b"; fi

# 65. between the two omarkable kernels and back to stock: the module tree stays while either runs
T=$work/slot65; rm -rf "$T"; cp -Rp "$work/slot64" "$T"; kd=$T/usr/lib/omarkable/full
runit "$work/o65" _kernel-apply "$T" omarkable --artifacts "$work/art64"; rc=$?
runit "$work/o65b" _slot-check "$T"; rc2=$?
s1=$(sha "$T/boot/fitImage"); m1=$([ -f "$T/usr/lib/modules/$KREL/modules.dep" ] && echo y)
runit "$work/o65c" _kernel-apply "$T" omarkable-gpu --artifacts "$work/art64"; rc3=$?
s2=$(sha "$T/boot/fitImage")
runit "$work/o65d" _kernel-apply "$T" stock; rc4=$?
if [ $rc = 0 ] && [ $rc2 = 0 ] && grep -qx omarkable "$work/o65b" && [ "$s1" = "$KFIT" ] && [ "$m1" = y ] \
   && [ $rc3 = 0 ] && [ "$s2" = "$KGFIT" ] && [ $rc4 = 0 ] && [ "$(sha "$T/boot/fitImage")" = "$FIT" ] \
   && [ ! -e "$T/usr/lib/modules/$KREL" ] && [ ! -e "$T/boot/fitImage.stock" ] && grep -qx 'kernel=stock' "$kd/kernel.env"; then
  ok "kernel set: omarkable-gpu to omarkable and back keeps the module tree; stock afterwards removes it and fitImage.stock"
else bad "switching between omarkable and omarkable-gpu ($rc/$rc2/$rc3/$rc4)" "$work/o65"; sed 's/^/     | /' "$work/o65c" "$work/o65d"; fi

# 66. the manifest rule for the GPU kernel: an unknown kernel name and a swapped fitImage are refused
skg() {   # name expected-reason: break a copy of the slot from 64
  rm -rf "$work/s66"; cp -Rp "$work/slot64" "$work/s66"; (cd "$work/s66" && sh -s); runit "$work/o66" _slot-check "$work/s66"; r=$?
  if [ $r != 0 ] && grep -q "$2" "$work/o66"; then ok "manifest rule refuses: $1"; else bad "manifest rule accepted: $1 (rc=$r)" "$work/o66"; fi
}
fixture a
skg "kernel.env names an unknown kernel ('gpu')" "names no kernel" <<'EOF'
sed 's/^kernel=.*/kernel=gpu/' usr/lib/omarkable/full/kernel.env > k && mv k usr/lib/omarkable/full/kernel.env
EOF
skg "omarkable-gpu recorded, the plain fitImage in place" "differ from kernel-manifest" <<'EOF'
echo "omarkable fake kernel" > boot/fitImage
EOF
skg "omarkable-gpu without the stock kernel copy" "not kept as boot/fitImage.stock" <<'EOF'
rm boot/fitImage.stock
EOF

# 67. kernel set omarkable-gpu from full mode: one attempt armed first, fitImage-gpu named in the plan,
#     the command shown is omarkable-kernel; refused without its file or with a pin that names none
full_fixture; runit "$work/o67" kernel set omarkable-gpu; rc=$?
al=$(grep -n 'would write: lpgpr rootb_errcnt=2' "$work/o67" | cut -d: -f1); kl=$(grep -n "would write: put omarkable's GPU kernel" "$work/o67" | cut -d: -f1)
rl=$(grep -n 'would write: sync and restart' "$work/o67" | cut -d: -f1)
if [ $rc = 0 ] && grep -q "^kernel_fitimage=fitImage-gpu sha256 $KGFIT" "$work/o67" && [ -n "$al" ] && [ -n "$kl" ] && [ -n "$rl" ] \
   && [ "$al" -lt "$kl" ] && [ "$kl" -lt "$rl" ] && grep -q 'fitImage-gpu (sha256' "$work/o67" && grep -q 'omarkable-gpu kernel' "$work/o67" \
   && grep -q -- '--confirm "KERNEL root_b"' "$work/o67" && grep -q '^To perform exactly this plan: omarkable-kernel set omarkable-gpu --execute --plan-id' "$work/o67"; then
  ok "kernel set omarkable-gpu in full mode: one attempt armed first, then fitImage-gpu, then the restart; typed KERNEL root_b"
else bad "kernel set omarkable-gpu plan, full side (rc=$rc, lines $al/$kl/$rl)" "$work/o67"; fi
no_writes "kernel set omarkable-gpu plan"
full_fixture; rm "$R/var/lib/omarkable/kernel/$KTAG/fitImage-gpu"; runit "$work/o67b" kernel set omarkable-gpu; rc=$?
full_fixture; grep -v '^OMK_KERNEL_GPU_' "$work/kernel-pin.env" > "$work/pin67" && mv "$work/pin67" "$work/kernel-pin.env"
runit "$work/o67c" kernel set omarkable-gpu; rc2=$?; runit "$work/o67d" kernel set omarkable; rc3=$?
full_fixture; echo x >> "$R/var/lib/omarkable/kernel/$KTAG/fitImage-gpu"; runit "$work/o67e" kernel set omarkable-gpu; rc4=$?
if [ $rc = 3 ] && grep -q 'kernel files are not in .*fitImage-gpu' "$work/o67b" && [ $rc2 = 3 ] && grep -q 'names no GPU fitImage' "$work/o67c" \
   && [ $rc3 = 0 ] && [ $rc4 = 3 ] && grep -q 'is not the pinned fitImage-gpu' "$work/o67e"; then
  ok "kernel set omarkable-gpu refuses a missing or wrong fitImage-gpu and a pin without one; omarkable still works with such a pin"
else bad "omarkable-gpu refusals ($rc/$rc2/$rc3/$rc4)" "$work/o67b"; sed 's/^/     | /' "$work/o67c" "$work/o67e"; fi

# 68. the command line: omarkable-gpu is a kernel choice; anything else is a usage error
fixture a; runit "$work/o68" kernel set gpu; rc=$?; runit "$work/o68b" plan --kernel gpu; rc2=$?
if [ $rc = 2 ] && grep -q 'kernel set takes stock, omarkable or omarkable-gpu' "$work/o68" && [ $rc2 = 2 ] \
   && grep -q 'kernel set stock|omarkable|omarkable-gpu' "$script"; then
  ok "kernel set and --kernel take stock, omarkable or omarkable-gpu, nothing else"
else bad "omarkable-gpu on the command line ($rc/$rc2)" "$work/o68"; fi

# 69. status and switch know the GPU kernel
stock_kernel_fixture; printf '[General]\nAutoUpdate=false\n' > "$R/home/root/.config/remarkable/xochitl.conf"
runit "$work/o69x" _kernel-apply "$R/fake-mnt/mmcblk0p3" omarkable-gpu --artifacts "$H/full/kernel/$KTAG"
runit "$work/o69" kernel status; rc=$?; runit "$work/o69b" switch; rc2=$?
if [ $rc = 0 ] && grep -q "^slot_kernel=omarkable-gpu $KREL" "$work/o69" && grep -q '^slot_kernel_check=ok' "$work/o69" \
   && grep -q '^slot_fitimage=the pinned omarkable GPU kernel' "$work/o69" && [ $rc2 = 0 ] && grep -q "^slot_kernel=omarkable-gpu $KREL" "$work/o69b" \
   && grep -q "starts omarkable's kernel" "$work/o69b"; then
  ok "kernel status names the GPU kernel; switch accepts a slot that starts it"
else bad "status and switch with omarkable-gpu ($rc/$rc2)" "$work/o69"; sed 's/^/     | /' "$work/o69b"; fi
no_writes "kernel status with omarkable-gpu"

# 70. the real pin names the release's fitImage-gpu by sha256 and size
p=$full/kernel-pin.env   # (fixture's loops reuse $p)
if [ "$(pv OMK_KERNEL_GPU_FITIMAGE)" = fitImage-gpu ] && pv OMK_KERNEL_GPU_FITIMAGE_SHA256 | grep -Eqx '[0-9a-f]{64}' \
   && [ "$(pv OMK_KERNEL_GPU_FITIMAGE_BYTES)" -gt 1000000 ] && [ "$(pv OMK_KERNEL_GPU_FITIMAGE_SHA256)" != "$(pv OMK_KERNEL_FITIMAGE_SHA256)" ]; then
  ok "kernel pin: fitImage-gpu with its own sha256 and size"
else bad "kernel pin: no fitImage-gpu"; fi

# 71-76. storage: full mode's home on the reMarkable's data partition, set up from the reMarkable side
storage_fixture() {   # an installed omarkable slot on root_b; $1 = yes when it carries omarkable-storage
  stock_kernel_fixture
  m=$R/fake-mnt/mmcblk0p3; mkdir -p "$m/home/omk/.config/omarkable/rmsync" "$m/etc/systemd/system/multi-user.target.wants"
  echo "omk:x:1000:1000::/home/omk:/usr/bin/bash" > "$m/etc/passwd"
  echo "token" > "$m/home/omk/.config/omarkable/rmsync/rmapi.conf"
  if [ "$1" = yes ]; then
    printf '#!/usr/bin/bash\n' > "$m/usr/bin/omarkable-storage"; chmod +x "$m/usr/bin/omarkable-storage"
    cp "$full/lib/omk-storage.sh" "$m/usr/lib/omarkable/full/omk-storage.sh"
    # as systemctl enable makes it: an absolute link, dangling under the slot's mount point
    ln -s /etc/systemd/system/omarkable-storage.service "$m/etc/systemd/system/multi-user.target.wants/omarkable-storage.service"
  fi
}
storage_fixture yes; runit "$work/o71" storage; rc=$?
if [ $rc = 0 ] && grep -q '^PLAN_ID=' "$work/o71" && grep -q '^data_partition=/dev/mapper/home-encrypted-disk' "$work/o71" \
   && grep -q 'would write: create /home/omarkable (marker .omarkable-data), full-home/omk (0700, 1000:1000)' "$work/o71" \
   && grep -q "would write: copy root_b's /home/omk (mounted read-only)" "$work/o71" \
   && grep -q 'would write: write /etc/omarkable/storage.env (OMK_STORAGE=data) into root_b' "$work/o71" \
   && grep -q 'storage --execute --plan-id .* --confirm "HOME root_b"' "$work/o71" && [ ! -e "$R/home/omarkable" ]; then
  ok "storage plan from the reMarkable side: the layout in /home/omarkable, the seed copy, storage.env in the slot, phrase HOME root_b"
else bad "storage plan (rc=$rc)" "$work/o71"; fi
no_writes "storage plan"

storage_fixture no; runit "$work/o72" storage; rc=$?
if [ $rc = 3 ] && grep -q 'BLOCKED: root_b has no omarkable-storage yet' "$work/o72"; then
  ok "storage refuses a slot installed before omarkable-storage (says how to bring it)"
else bad "storage on an old slot (rc=$rc)" "$work/o72"; fi

storage_fixture yes; rm -f "$H/full/state/installed-root_b.env"; runit "$work/o73" storage; rc=$?
if [ $rc = 3 ] && grep -q 'BLOCKED: omarkable full mode is not installed on root_b' "$work/o73"; then
  ok "storage refuses when full mode is not installed"
else bad "storage without an install (rc=$rc)" "$work/o73"; fi

storage_fixture yes; mkdir -p "$R/home/omarkable"; runit "$work/o74" storage; rc=$?
if [ $rc = 3 ] && grep -q 'BLOCKED: /home/omarkable is not omarkable' "$work/o74"; then
  ok "storage never writes into a /home/omarkable that is not omarkable's"
else bad "storage with a foreign /home/omarkable (rc=$rc)" "$work/o74"; fi

storage_fixture yes; d=$R/home/omarkable; mkdir -p "$d/full-home/omk" "$d/full-cache/pacman"; echo x > "$d/.omarkable-data"; echo f > "$d/full-home/omk/f"
echo "OMK_STORAGE=data" > "$R/fake-mnt/mmcblk0p3/etc/omarkable.storage.tmp"; mkdir -p "$R/fake-mnt/mmcblk0p3/etc/omarkable"; mv "$R/fake-mnt/mmcblk0p3/etc/omarkable.storage.tmp" "$R/fake-mnt/mmcblk0p3/etc/omarkable/storage.env"
runit "$work/o75" storage; rc=$?
if [ $rc = 0 ] && grep -q '^NOTHING_TO_DO: root_b keeps its home in /home/omarkable/full-home/omk' "$work/o75" && ! grep -q '^PLAN_ID=' "$work/o75"; then
  ok "storage run again on a set-up tablet: nothing to do"
else bad "storage second run (rc=$rc)" "$work/o75"; fi
rm "$R/fake-mnt/mmcblk0p3/etc/omarkable/storage.env"; runit "$work/o75b" storage; rc=$?
if [ $rc = 0 ] && grep -q '^keep: /home/omarkable/full-home/omk already holds a home' "$work/o75b" && ! grep -q 'would write: copy' "$work/o75b"; then
  ok "storage keeps a home already in /home/omarkable (never copies the slot's over it)"
else bad "storage with a populated home (rc=$rc)" "$work/o75b"; fi

runit "$work/o76" storage remove; rc=$?
if [ $rc = 0 ] && grep -q 'would write: remove /home/omarkable' "$work/o76" && grep -q 'storage remove --execute --plan-id .* --confirm "REMOVE DATA"' "$work/o76" && [ -d "$R/home/omarkable" ]; then
  ok "storage remove: plan with the phrase REMOVE DATA, nothing removed by the dry run"
else bad "storage remove plan (rc=$rc)" "$work/o76"; fi
rm -rf "$R/home/omarkable"; runit "$work/o76b" storage remove; rc=$?
if [ $rc = 0 ] && grep -q '^NOTHING_TO_DO: /home/omarkable does not exist' "$work/o76b"; then ok "storage remove with nothing there: nothing to do"
else bad "storage remove without data (rc=$rc)" "$work/o76b"; fi
mkdir -p "$R/home/omarkable"; runit "$work/o76c" storage remove; rc=$?
if [ $rc = 3 ] && [ -d "$R/home/omarkable" ]; then ok "storage remove never removes a /home/omarkable without omarkable's marker"
else bad "storage remove foreign (rc=$rc)" "$work/o76c"; fi
no_writes "storage remove plans"

# 77. the image builder moves data-apps.txt's directories (Codex, 1Password) out of the image into
#     the stage's full-apps/, leaving empty mount points, and records what it moved
fixture a; t=$work/apps-tree; rm -rf "$t"; mkdir -p "$t/opt/1Password/resources" "$t/usr/lib/openai-codex/bin" "$t/usr/bin" "$t/usr/lib/omarkable/full"
echo xul > "$t/opt/1Password/1password"; echo pref > "$t/opt/1Password/resources/app.asar"; echo codex > "$t/usr/lib/openai-codex/bin/codex"; echo sh > "$t/usr/bin/sh"
printf 'ELF gh cli\n' > "$t/usr/bin/gh"; chmod 755 "$t/usr/bin/gh"
runit "$work/o77" _data-apps "$t"; rc=$?
A=$H/full/stage/full-apps
if [ $rc = 0 ] && [ -f "$A/opt/1Password/1password" ] && [ -f "$A/opt/1Password/resources/app.asar" ] && [ -f "$A/usr/lib/openai-codex/bin/codex" ] \
   && [ -d "$t/opt/1Password" ] && [ -z "$(ls -A "$t/opt/1Password")" ] && [ -d "$t/usr/lib/openai-codex" ] && [ -z "$(ls -A "$t/usr/lib/openai-codex")" ] \
   && [ -f "$t/usr/bin/sh" ] && grep -qx '/opt/1Password 1password dir files=2 bytes=9 manifest=[0-9a-f]\{64\}' "$H/full/stage/full-apps.env" \
   && grep -qx '/usr/lib/openai-codex openai-codex dir files=1 bytes=6 manifest=[0-9a-f]\{64\}' "$H/full/stage/full-apps.env" \
   && grep -qx '/usr/bin/gh github-cli file files=1 bytes=11 manifest=[0-9a-f]\{64\}' "$H/full/stage/full-apps.env" \
   && [ -f "$A/usr/bin/gh" ] && [ -f "$t/usr/bin/gh" ] && [ ! -s "$t/usr/bin/gh" ] && [ -x "$t/usr/bin/gh" ] && [ "$(cat "$t/usr/bin/sh")" = sh ] \
   && [ ! -e "$t/usr/lib/gcc" ] && [ ! -e "$A/usr/lib/gcc" ]; then
  ok "prepare moves the large apps (directories and the GitHub CLI's binary) out of the image into stage/full-apps, empty mount points stay, sizes recorded"
else bad "data apps in the image builder (rc=$rc)" "$work/o77"; ls -R "$t" "$A" 2>&1 | sed 's/^/     | /'; cat "$H/full/stage/full-apps.env" 2>&1 | sed 's/^/     | /'; fi
t2=$work/apps-tree2; rm -rf "$t2"; mkdir -p "$t2/usr/lib/openai-codex"; echo c > "$t2/usr/lib/openai-codex/codex"
runit "$work/o77b" _data-apps "$t2"; rc=$?
if [ $rc = 0 ] && [ ! -e "$A/opt/1Password" ] && [ ! -e "$t2/opt/1Password" ] && ! grep -q 1Password "$H/full/stage/full-apps.env" && [ -f "$A/usr/lib/openai-codex/codex" ]; then
  ok "prepare again: stage/full-apps holds only what this light root has (no 1Password there, none moved)"
else bad "data apps rebuilt (rc=$rc)" "$work/o77b"; fi

# 78. storage from the reMarkable side copies the moved app directories to /home/omarkable/full-apps
storage_fixture yes; cp "$full/lib/data-apps.txt" "$R/fake-mnt/mmcblk0p3/usr/lib/omarkable/full/data-apps.txt"
mkdir -p "$H/full/stage/full-apps/opt/1Password"; echo xul > "$H/full/stage/full-apps/opt/1Password/1password"
echo "/opt/1Password 1password dir files=1 bytes=4 manifest=$(PATH="$bin:$PATH"; . "$full/lib/omk-storage.sh"; omk_app_sum "$H/full/stage/full-apps/opt/1Password")" > "$H/full/stage/full-apps.env"
runit "$work/o78" storage; rc=$?
if [ $rc = 0 ] && grep -q "would write: copy the app directories prepare kept out of the image (/opt/1Password) from $H/full/stage/full-apps to /home/omarkable/full-apps" "$work/o78" \
   && [ ! -e "$R/home/omarkable" ]; then
  ok "storage plan copies the app directories prepare kept out of the image to the data partition"
else bad "storage plan with app directories (rc=$rc)" "$work/o78"; fi
no_writes "storage plan with app directories"
d=$R/home/omarkable; mkdir -p "$d/full-home/omk" "$d/full-cache/pacman" "$d/full-apps/opt/1Password"; echo x > "$d/.omarkable-data"; echo f > "$d/full-home/omk/f"
mkdir -p "$R/fake-mnt/mmcblk0p3/etc/omarkable"; echo "OMK_STORAGE=data" > "$R/fake-mnt/mmcblk0p3/etc/omarkable/storage.env"
echo old > "$d/full-apps/opt/1Password/1password"; touch -t 202001010000 "$d/full-apps/opt/1Password/1password"
runit "$work/o78b" storage; rc=$?
if [ $rc = 0 ] && grep -q 'would write: copy the app directories' "$work/o78b" && ! grep -q '^NOTHING_TO_DO' "$work/o78b"; then
  ok "storage on a set-up tablet still brings app directories that differ from the image's (an older 1Password there)"
else bad "storage with stale app directories (rc=$rc)" "$work/o78b"; fi
cp -p "$H/full/stage/full-apps/opt/1Password/1password" "$d/full-apps/opt/1Password/1password"
runit "$work/o78c" storage; rc=$?
if [ $rc = 0 ] && grep -q '^NOTHING_TO_DO' "$work/o78c"; then ok "storage with the app directories in place: nothing to do"
else bad "storage with app directories in place (rc=$rc)" "$work/o78c"; fi
rm "$R/fake-mnt/mmcblk0p3/usr/lib/omarkable/full/data-apps.txt"; rm -rf "$d/full-apps"
runit "$work/o78d" storage; rc=$?
if [ $rc = 3 ] && grep -q 'BLOCKED: root_b cannot bind the app directories' "$work/o78d"; then ok "storage refuses app directories for a slot that cannot bind them"
else bad "storage apps on an old slot (rc=$rc)" "$work/o78d"; fi

# --- an open slot device: udev's probe after a write-close is not a process that keeps it open ---
# On a fresh install the launcher step ran right after the storage step had mounted root_b read-write
# and unmounted it; udev's blkid probe (its watch rule) held /dev/mmcblk0p3 for a moment, fuser said
# "open", the launcher was refused (BLOCKED: the slots could not be identified), and the message named
# no process. omk_dev_open settles udev and looks three times before calling a device open.
ob=$work/openbin; mkdir -p "$ob"
cat > "$ob/fuser" <<'FAKE'
#!/bin/sh
n=$(cat "$FAKE_FUSER_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$FAKE_FUSER_COUNT"
[ "$n" -le "$FAKE_FUSER_OPEN" ] && { echo " 4242"; exit 0; }
exit 1
FAKE
printf '#!/bin/sh\necho "udevadm $*" >> "$FAKE_UDEV_LOG"\nexit 0\n' > "$ob/udevadm"
printf '#!/bin/sh\nexit 0\n' > "$ob/sleep"
chmod +x "$ob/fuser" "$ob/udevadm" "$ob/sleep"
devopen() { # OPEN_LOOKS: exit status of omk_dev_open when fuser says open on the first OPEN_LOOKS looks
  rm -f "$work/fuser.count" "$work/udev.log"
  ( PATH="$ob:$PATH"; FAKE_FUSER_COUNT=$work/fuser.count FAKE_FUSER_OPEN=$1 FAKE_UDEV_LOG=$work/udev.log
    export FAKE_FUSER_COUNT FAKE_FUSER_OPEN FAKE_UDEV_LOG
    . "$here/../lib/omk-slot.sh"; omk_dev_open /dev/mmcblk0p3 )
}
devopen 1; rc=$?
if [ $rc = 1 ]; then ok "a device open for a moment (udev's probe) is not open"; else bad "a moment's open counts as open (rc=$rc)"; fi
if grep -q 'udevadm settle' "$work/udev.log" 2>/dev/null; then ok "udev is settled before the device is looked at"; else bad "udev is settled first"; fi
devopen 99; rc=$?
if [ $rc = 0 ]; then ok "a device a process keeps open is open"; else bad "a device kept open is not reported (rc=$rc)"; fi
devopen 0; rc=$?
if [ $rc = 1 ]; then ok "a device nobody has open is not open"; else bad "a free device reads open (rc=$rc)"; fi
if grep -q 'omk_dev_open "/dev/$_name"' "$here/../lib/omk-slot.sh"; then ok "the busy check uses omk_dev_open"; else bad "the busy check uses omk_dev_open"; fi

# The read-only look at a slot leaves no empty mount point behind (seen on the tablet: an empty
# /run/omarkable-full/verify after the uninstall). Every unmount of it goes through verify_release,
# which takes the folder away; rmdir keeps a folder that holds anything (still mounted).
n=$(grep -c 'umount "$OMK_VERIFY_MNT"' "$full/install-full.sh")
if [ "$n" = 1 ] && sed -n '/^verify_release()/,/^}/p' "$full/install-full.sh" | grep -q 'rmdir "$OMK_VERIFY_MNT"'; then
  ok "every unmount of the verify mount point goes through verify_release"
else bad "the verify mount point is unmounted outside verify_release ($n places) or not removed"; fi
vb=$work/vrbin; mkdir -p "$vb"; printf '#!/bin/sh\nexit 0\n' > "$vb/umount"; chmod +x "$vb/umount"
# shellcheck disable=SC2034  # read by the evaluated verify_release
vr() { ( PATH="$vb:$PATH"; OMK_VERIFY_MNT=$1; eval "$(sed -n '/^verify_release()/,/^}/p' "$full/install-full.sh")"; verify_release ); }
mkdir -p "$work/vr-empty" "$work/vr-full"; : > "$work/vr-full/kept"
vr "$work/vr-empty"; rc=$?
if [ "$rc" = 0 ] && [ ! -e "$work/vr-empty" ]; then ok "verify_release removes the empty mount point"; else bad "verify_release left $work/vr-empty (rc=$rc)"; fi
vr "$work/vr-full"
if [ -f "$work/vr-full/kept" ]; then ok "verify_release never removes a folder that holds anything"; else bad "verify_release removed a non-empty folder"; fi
# --execute shows the plan again before it writes: under a header that does not say "dry run".
if grep -q 'plan, checked again before it is performed' "$full/install-full.sh" && grep -q 'dry run: nothing below has been written' "$full/install-full.sh"; then
  ok "install-full.sh: --execute's plan header is not the dry run's"
else bad "install-full.sh: the dry-run header is printed under --execute"; fi

# Install speed (docs/install-speed.md): every whole-slot SHA-256 goes through sha_stream, which
# takes the stock openssl (the cores' SHA-2 instructions, about 6 times BusyBox's sha256sum) when its
# answer for "abc" is right and sha256sum otherwise; the backup is compressed by gzip_fast, GNU gzip
# from the light-mode root (about 4 times BusyBox's gzip), and still checked with the stock gunzip.
hb=$work/hashbin; mkdir -p "$hb"; hl=$work/hash.log
real_sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
cat > "$hb/sha256sum" <<EOF
#!/bin/sh
echo sha256sum >> "$hl"
if command -v shasum >/dev/null 2>&1 && ! [ -x /usr/bin/sha256sum ] && ! [ -x /bin/sha256sum ]; then exec shasum -a 256 "\$@"; fi
for s in /usr/bin/sha256sum /bin/sha256sum /usr/local/bin/sha256sum; do [ -x "\$s" ] && exec "\$s" "\$@"; done
exec shasum -a 256 "\$@"
EOF
# a stand-in for openssl dgst -sha256 -r ("<hex> *stdin"); FAKE_SSL_BAD=1 answers wrongly
cat > "$hb/openssl" <<EOF
#!/bin/sh
echo "openssl \$*" >> "$hl"
[ "\$1 \$2 \$3" = "dgst -sha256 -r" ] || exit 1
if [ "\${FAKE_SSL_BAD:-0}" = 1 ]; then cat > /dev/null; echo "0000 *stdin"; exit 0; fi
h=\$(if [ -x /usr/bin/shasum ]; then /usr/bin/shasum -a 256; else for s in /usr/bin/sha256sum /bin/sha256sum; do [ -x "\$s" ] && { "\$s"; break; }; done; fi | cut -d' ' -f1)
printf '%s *stdin\n' "\$h"
EOF
chmod +x "$hb/sha256sum" "$hb/openssl"
head -c 300000 /dev/urandom > "$work/sample.bin" 2>/dev/null || dd if=/dev/urandom of="$work/sample.bin" bs=1000 count=300 2>/dev/null
want_sum=$(real_sha < "$work/sample.bin")
shs() { ( PATH="$hb:$PATH"; unset OMK_SHA_TOOL; eval "$(sed -n '/^sha_tool()/,/^}/p;/^sha_stream()/,/^}/p' "$full/install-full.sh")"; sha_stream ) < "$work/sample.bin"; }
: > "$hl"; got=$(shs)
if [ -n "$want_sum" ] && [ "$got" = "$want_sum" ] && grep -q '^openssl dgst -sha256 -r' "$hl" && ! grep -q '^sha256sum' "$hl"; then
  ok "sha_stream hashes a stream with openssl when its answer for abc is right"
else bad "sha_stream with a working openssl (got '$got', want '$want_sum')" "$hl"; fi
: > "$hl"; got=$(FAKE_SSL_BAD=1; export FAKE_SSL_BAD; shs)
if [ "$got" = "$want_sum" ] && grep -q '^sha256sum' "$hl"; then ok "sha_stream falls back to sha256sum when openssl answers wrongly"
else bad "sha_stream with a wrong openssl (got '$got')" "$hl"; fi
mv "$hb/openssl" "$hb/openssl.off"; : > "$hl"; got=$(shs); mv "$hb/openssl.off" "$hb/openssl"
if [ "$got" = "$want_sum" ]; then ok "sha_stream works without openssl"; else bad "sha_stream without openssl (got '$got')" "$hl"; fi
got=$( ( PATH="$hb:$PATH"; eval "$(sed -n '/^sha_tool()/,/^}/p' "$full/install-full.sh")"; sha_tool; FAKE_SSL_BAD=1; export FAKE_SSL_BAD; sha_tool ) | tr '\n' ' ')
if [ "$got" = "openssl sha256sum " ] && grep -q '^OMK_SHA_TOOL=$(sha_tool)$' "$full/install-full.sh"; then ok "the hash tool is chosen once per run by its answer for abc"
else bad "sha_tool gave '$got' (or install-full.sh does not set OMK_SHA_TOOL once)"; fi
got=$( ( PATH="$hb:$PATH"; unset OMK_SHA_TOOL; eval "$(sed -n '/^sha_tool()/,/^}/p;/^sha_stream()/,/^}/p;/^sha_of()/,/^}/p' "$full/install-full.sh")"; sha_of "$work/sample.bin"; printf '|'; sha_of "$work/no-such-file"; printf '|'; sha_of "$work" ) 2>/dev/null | tr -d '\n')
if [ "$got" = "$want_sum||" ]; then ok "sha_of: the file's sha256, empty for a missing file or a folder"; else bad "sha_of gave '$got'"; fi
n=$(grep -E -c '\| *sha256sum' "$full/install-full.sh")
m=$(grep -c 'dd if=[^|]*bs=4M[^|]*| *sha_stream' "$full/install-full.sh")
if [ "$n" = 1 ] && grep -q 'plan_text.*| sha256sum' "$full/install-full.sh" && [ "$m" -ge 5 ] && grep -q 'gunzip -c "$file.partial" | sha_stream' "$full/install-full.sh"; then
  ok "every whole-slot hash in install-full.sh goes through sha_stream ($m slot reads; the plan id's sha256sum is the one left)"
else bad "install-full.sh still pipes $n streams into sha256sum, $m slot reads into sha_stream"; fi
# gzip_fast: the light root's GNU gzip through chroot when it is there, the stock gzip otherwise
gb=$work/gzbin; lr=$work/lightroot; mkdir -p "$gb" "$lr/usr/bin"; gl=$work/gz.log
GZ=$(command -v gzip)
printf '#!/bin/sh\necho "stock-gzip $*" >> "%s"\nexec %s "$@"\n' "$gl" "$GZ" > "$gb/gzip"
printf '#!/bin/sh\n[ "$1" = --version ] && { echo "gzip 1.14"; exit 0; }\necho "light-gzip $*" >> "%s"\nexec %s "$@"\n' "$gl" "$GZ" > "$lr/usr/bin/gzip"
printf '#!/bin/sh\nr=$1; shift; p=$1; shift; echo "chroot $r $p" >> "%s"\nexec "$r$p" "$@"\n' "$gl" > "$gb/chroot"
chmod +x "$gb/gzip" "$gb/chroot" "$lr/usr/bin/gzip"
# shellcheck disable=SC2034  # read by the evaluated function
gzf() { ( PATH="$gb:$PATH"; OMK_LIGHT_ROOT=$1; eval "$(sed -n '/^gzip_fast()/,/^}/p' "$full/install-full.sh")"; gzip_fast ) < "$work/sample.bin" > "$work/sample.gz"; }
: > "$gl"; gzf "$lr"
if [ "$(gunzip -c "$work/sample.gz" 2>/dev/null | real_sha)" = "$want_sum" ] && grep -q "^light-gzip -1 -c" "$gl" && grep -q "^chroot $lr /usr/bin/gzip" "$gl" && ! grep -q '^stock-gzip' "$gl"; then
  ok "gzip_fast compresses with the light root's gzip (chroot) and the result decompresses to the input"
else bad "gzip_fast with a light root" "$gl"; fi
: > "$gl"; gzf "$work/no-light-root"
if [ "$(gunzip -c "$work/sample.gz" 2>/dev/null | real_sha)" = "$want_sum" ] && grep -q '^stock-gzip -1 -c' "$gl" && ! grep -q '^light-gzip' "$gl"; then
  ok "gzip_fast falls back to the stock gzip without a light root"
else bad "gzip_fast without a light root" "$gl"; fi
if grep -q 'dd if="$dev" bs=4M 2>/dev/null | gzip_fast > "$file.partial"' "$full/install-full.sh" && ! grep -q '| gzip -1 > "$file.partial"' "$full/install-full.sh"; then
  ok "the backup is compressed with gzip_fast and checked with the stock gunzip"
else bad "the backup does not use gzip_fast"; fi

# The root_b backup is a choice (owner decision 2026-12-27, docs/install-speed.md): --backup skip
# leaves it out only when the target slot holds a reMarkable release (the uninstaller rebuilds the slot
# from the running reMarkable slot); anything else is still backed up. keep is the default.
fixture a; prepared_image b; runit "$work/bk0" plan; id_keep=$(grep '^PLAN_ID=' "$work/bk0")
mkdir -p "$R/fake-mnt/mmcblk0p3/etc" "$R/fake-mnt/mmcblk0p3/boot"; printf 'NAME="Codex Linux"\n' > "$R/fake-mnt/mmcblk0p3/etc/os-release"; echo k > "$R/fake-mnt/mmcblk0p3/boot/fitImage"
runit "$work/bk1" plan --backup skip; rc=$?; id_skip=$(grep '^PLAN_ID=' "$work/bk1")
if [ $rc = 0 ] && grep -q '^target_holds=stock$' "$work/bk1" && grep -q 'would write: back up all of /dev/mmcblk0p3 (root_b).*only if it does not hold the reMarkable OS' "$work/bk1" \
   && [ -n "$id_skip" ] && [ "$id_skip" != "$id_keep" ] && grep -q -- '--backup skip --execute' "$work/bk1"; then
  ok "plan --backup skip: says what root_b holds, skips the backup of a reMarkable release, and binds the choice into the plan id"
else bad "plan --backup skip (rc=$rc)" "$work/bk1"; fi
no_writes "plan --backup skip"
runit "$work/bk2" plan --backup maybe; rc=$?
if [ $rc = 2 ]; then ok "--backup takes keep or skip"; else bad "--backup maybe accepted (rc=$rc)" "$work/bk2"; fi
if grep -q '^target_holds=stock$' "$work/bk0"; then :; else
  if grep -q '^target_holds=' "$work/bk0"; then ok "the install plan says what the target slot holds"; else bad "the install plan does not say what the target slot holds" "$work/bk0"; fi; fi
# the decision itself: skip only for keep=skip and a reMarkable release in the slot
# shellcheck disable=SC2034  # read by the evaluated function
bs() { ( backup_choice=$1; tos=$2; target_os() { echo "$tos"; }; eval "$(sed -n '/^backup_skippable()/,/^}/p' "$full/install-full.sh")"; backup_skippable ) >/dev/null 2>&1; }
r1=0; bs skip stock || r1=1; r2=0; bs skip omarkable || r2=1; r3=0; bs skip unknown || r3=1; r4=0; bs keep stock || r4=1
if [ "$r1$r2$r3$r4" = 0111 ]; then ok "backup_skippable: only --backup skip with a reMarkable release in the slot skips the backup"
else bad "backup_skippable gave $r1$r2$r3$r4 (want 0111 for skip+stock, skip+omarkable, skip+unknown, keep+stock)"; fi
if sed -n '/^do_backup_if_needed()/,/^}/p' "$full/install-full.sh" | grep -q 'backup_skippable'; then ok "the install's backup step asks backup_skippable"
else bad "do_backup_if_needed never asks backup_skippable"; fi

# Base images (docs/images.md). base-image runs only on a root tools/image/build.sh made from scratch
# (its marker), never on a tablet's light-mode root; prepare --from-image takes a downloaded base image
# with its record and needs no light-mode root.
fixture a
runit "$work/bi1" base-image; rc=$?
if [ $rc = 3 ] && grep -q 'base-image takes only a root tools/image/build.sh extracted' "$work/bi1"; then
  ok "base-image refuses a root without build.sh's from-scratch marker (a light-mode root)"
else bad "base-image without the marker (rc=$rc)" "$work/bi1"; fi
mkdir -p "$H/root/var/lib/omarkable"; echo "tarball=x" > "$H/root/var/lib/omarkable/base-image-build"
OMK_BASE_VERSION=v1.0.1-abcdef0 runit "$work/bi2" base-image; rc=$?
if [ $rc = 0 ] && grep -q 'would write: copy the fresh root' "$work/bi2" && grep -q 'remove what is per-device or personal' "$work/bi2" \
   && grep -q 'will check: the base tree: nothing per-device' "$work/bi2" && grep -q 'base-image --execute' "$work/bi2"; then
  ok "base-image plan on a from-scratch root: the copy, the scrub, the clean check"
else bad "base-image plan (rc=$rc)" "$work/bi2"; fi
no_writes "base-image plan"
unset OMK_BASE_VERSION   # an assignment before a function call can persist in sh
runit "$work/bi3" base-image; rc=$?
if [ $rc = 3 ] && grep -q 'OMK_BASE_VERSION is not set' "$work/bi3"; then ok "base-image needs the version build.sh gives"; else bad "base-image without a version (rc=$rc)" "$work/bi3"; fi
# prepare --from-image
img=$H/full/image/omarkable-base-v1.0.1-abcdef0-aarch64.tar.gz
runit "$work/fi1" prepare --from-image "$img" --kernel stock; rc=$?
if [ $rc = 3 ] && grep -q 'no base image at' "$work/fi1"; then ok "prepare --from-image refuses without the image and its record"; else bad "from-image without a file (rc=$rc)" "$work/fi1"; fi
mkdir -p "$H/full/image"; echo "fake archive" > "$img"
isha=$(sha256sum "$img" | cut -d' ' -f1); isz=$(wc -c < "$img" | tr -d ' ')
printf 'version=v1.0.1-abcdef0\nchannel=stable\nsha256=%s\nsize=%s\ntree_kib=1000\ntested_remarkable_os=3.28.0.0 3.29.1.0\nallow_untested=0\n' "$isha" "$isz" > "$img.env"
rm -rf "${H:?}/root"
runit "$work/fi2" prepare --from-image "$img" --kernel stock; rc=$?
if [ $rc = 0 ] && grep -q "will check: $img matches the signed index" "$work/fi2" && grep -q 'would write: unpack the base image v1.0.1-abcdef0' "$work/fi2" \
   && grep -q 'will check: the base image holds no per-device material' "$work/fi2" && grep -q 'would write: make the pacman keyring here: a new master key' "$work/fi2" \
   && grep -q 'would write: generate the slot.s own SSH host key' "$work/fi2" && grep -q "would write: file owners and modes from the packages' own records" "$work/fi2" && grep -q 'would write: per-device system config.*a new machine-id' "$work/fi2" \
   && ! grep -q 'copy the light-mode root' "$work/fi2" && grep -q -- "prepare --from-image $img --kernel stock --execute" "$work/fi2"; then
  ok "prepare --from-image: no light-mode root needed; checks the archive, unpacks, then only the per-device steps and the keyring made on the tablet"
else bad "prepare --from-image plan (rc=$rc)" "$work/fi2"; fi
no_writes "prepare --from-image plan"
sed -i.bak 's/^tested_remarkable_os=.*/tested_remarkable_os=3.28.0.0/' "$img.env" && rm -f "$img.env.bak"
runit "$work/fi3" prepare --from-image "$img" --kernel stock; rc=$?
if [ $rc = 3 ] && grep -q 'was not tested on reMarkable OS 3.29.1.0' "$work/fi3"; then ok "prepare --from-image refuses an image not tested on this reMarkable OS"; else bad "from-image untested OS (rc=$rc)" "$work/fi3"; fi
sed -i.bak 's/^allow_untested=0/allow_untested=1/' "$img.env" && rm -f "$img.env.bak"
runit "$work/fi4" prepare --from-image "$img" --kernel stock; rc=$?
if [ $rc = 0 ] && grep -q 'base_tested_on=not 3.29.1.0 (allowed' "$work/fi4"; then ok "prepare --from-image: --allow-untested-os passes it on"; else bad "from-image allowed untested (rc=$rc)" "$work/fi4"; fi
runit "$work/fi5" plan --from-image "$img"; rc=$?
if [ $rc = 2 ] && grep -q -- '--from-image goes with prepare' "$work/fi5"; then ok "--from-image goes with prepare only"; else bad "--from-image with plan (rc=$rc)" "$work/fi5"; fi
runit "$work/fi6" prepare --from-image relative.tar.gz; rc=$?
if [ $rc = 2 ]; then ok "--from-image takes an absolute path"; else bad "--from-image relative (rc=$rc)" "$work/fi6"; fi
# the clean check itself, on plain trees: a clean base passes, each per-device piece fails it
bc() { ( OMK_BASE_ENV_FILE=usr/lib/omarkable/full/base-image.env OMK_BASE_KEY_FILE=usr/lib/omarkable/keys/omarchy-packaging.gpg
  keep_check_tree() { return 0; }; eval "$(sed -n '/^base_clean_check()/,/^}/p' "$full/install-full.sh")"; base_clean_check "$1" ) >/dev/null 2>&1; }
cb=$work/cleanbase; rm -rf "$cb"; mkdir -p "$cb/usr/lib/omarkable/full" "$cb/usr/lib/omarkable/keys" "$cb/etc/ssh" "$cb/etc/pacman.d/gnupg" "$cb/etc/systemd/system" "$cb/usr/bin" "$cb/usr/lib/omarkable/bin"
echo version=x > "$cb/usr/lib/omarkable/full/base-image.env"; echo k > "$cb/usr/lib/omarkable/keys/omarchy-packaging.gpg"; : > "$cb/etc/machine-id"
for f in usr/bin/sshd usr/bin/sway usr/lib/omarkable/bin/omarkable-panel usr/lib/omarkable/full/boot-ok usr/lib/omarkable/full/session usr/bin/omarkable-kernel usr/bin/omarkable-storage usr/bin/pacman-key usr/bin/setcap; do printf '#!/bin/sh\n' > "$cb/$f"; chmod +x "$cb/$f"; done
ln -s /dev/null "$cb/etc/systemd/system/systemd-firstboot.service"
r0=0; bc "$cb" || r0=1
echo 0123456789abcdef0123456789abcdef > "$cb/etc/machine-id"; r1=0; bc "$cb" || r1=1; : > "$cb/etc/machine-id"
echo key > "$cb/etc/ssh/ssh_host_ed25519_key"; r2=0; bc "$cb" || r2=1; rm -f "$cb/etc/ssh/ssh_host_ed25519_key"
echo x > "$cb/etc/pacman.d/gnupg/pubring.gpg"; r3=0; bc "$cb" || r3=1; rm -f "$cb/etc/pacman.d/gnupg/pubring.gpg"
mkdir -p "$cb/var/lib/iwd"; echo x > "$cb/var/lib/iwd/net.psk"; r4=0; bc "$cb" || r4=1; rm -rf "$cb/var/lib/iwd"
mkdir -p "$cb/usr/share/remarkable"; echo x > "$cb/usr/share/remarkable/a.eink"; r5=0; bc "$cb" || r5=1; rm -rf "$cb/usr/share/remarkable"
mkdir -p "$cb/root/.ssh"; echo x > "$cb/root/.ssh/authorized_keys"; r6=0; bc "$cb" || r6=1; rm -rf "$cb/root"
if [ "$r0$r1$r2$r3$r4$r5$r6" = 0111111 ]; then ok "base_clean_check: a clean base passes; a machine-id, host key, keyring, Wi-Fi, reMarkable file or authorized_keys fails it"
else bad "base_clean_check gave $r0$r1$r2$r3$r4$r5$r6 (want 0111111)"; fi
# do_restore_caps: the reMarkable's kernel cannot store file capabilities on its /home (setcap:
# "Operation not supported", seen on the tablet 2026-12-28, which stopped the first image install);
# the stage then goes on without them, as the on-tablet method's root does. Any other setcap
# failure still stops prepare.
ct=$work/capstree; rm -rf "$ct"; mkdir -p "$ct/usr/lib/omarkable/full"
printf '/usr/bin/newgidmap cap_setgid=ep\n/usr/bin/sway cap_sys_nice=ep\n' > "$ct/usr/lib/omarkable/full/base-caps.txt"
# shellcheck disable=SC2034  # read by the eval'd do_restore_caps
rcaps() { ( OMK_BASE_CAPS_FILE=usr/lib/omarkable/full/base-caps.txt
  chroot() { echo "setcap $3 $4" >> "$ct/calls"
    case $CAPS_MODE in
      ok) return 0 ;;
      enotsup) echo "Failed to set capabilities on file '$4': Operation not supported" >&2; return 1 ;;
      *) echo "Failed to set capabilities on file '$4': Invalid argument" >&2; return 1 ;;
    esac; }
  eval "$(sed -n '/^do_restore_caps()/,/^}/p' "$full/install-full.sh")"; do_restore_caps "$ct" ) > "$ct/out" 2>&1; }
rm -f "$ct/calls"; CAPS_MODE=ok; rcaps; r0=$?; n0=$(wc -l < "$ct/calls" | tr -d ' ')
rm -f "$ct/calls"; CAPS_MODE=enotsup; rcaps; r1=$?; cp "$ct/out" "$ct/out1"
rm -f "$ct/calls"; CAPS_MODE=other; rcaps; r2=$?
if [ "$r0$r1$r2" = 001 ] && [ "$n0" = 2 ] && grep -q 'cannot hold file capabilities' "$ct/out1" && grep -q '/usr/bin/newgidmap /usr/bin/sway' "$ct/out1" \
   && grep -q 'setcap cap_setgid=ep /usr/bin/newgidmap failed' "$ct/out"; then
  ok "do_restore_caps: every listed capability set; a kernel that cannot store them (Operation not supported) goes on without them and names the files; any other setcap failure stops prepare"
else bad "do_restore_caps gave $r0$r1$r2 with $n0 setcap calls (want 001 and 2)" "$ct/out1"; fi
# do_restore_owners: the first published image stored every file as root (tar --owner=0 --group=0),
# so its /home/omk was root's (omarkable-storage then fell back to a temporary home, seen on the
# tablet 2026-12-28) and package files lost their group. The packages' mtree records put the owner,
# group and mode back (a /set default, a per-line override, a setgid mode, a symlink, an escaped
# name, metadata and root-owned files left alone) and the home goes to omk's uid from etc/passwd,
# its symlinks changed themselves (-h): the home's absolute links point outside the stage, and
# BusyBox chown -R without -h follows them (on the tablet: "theme.lua: No such file or directory").
ot=$work/ownerstree; rm -rf "$ot"; mkdir -p "$ot/var/lib/pacman/local/cups-1" "$ot/var/lib/pacman/local/util-1" "$ot/etc/cups" "$ot/usr/bin" "$ot/home/omk/Documents" "$ot/srv/my dir"
printf 'omk:x:1000:1000::/home/omk:/usr/bin/bash\n' > "$ot/etc/passwd"
: > "$ot/etc/cups/cupsd.conf"; : > "$ot/usr/bin/write"; : > "$ot/usr/bin/ls"; ln -s write "$ot/usr/bin/wlink"
printf '#mtree\n/set type=file uid=0 gid=0 mode=644\n./.PKGINFO time=1.0 size=1\n/set mode=755\n./etc time=1.0 type=dir\n/set gid=209 mode=640\n./etc/cups time=1.0 mode=755 type=dir\n./etc/cups/cupsd.conf time=1.0 size=0\n./etc/cups/gone.conf time=1.0 size=0\n' | gzip > "$ot/var/lib/pacman/local/cups-1/mtree"
printf '#mtree\n/set type=file uid=0 gid=0 mode=644\n./usr/bin/ls time=1.0 mode=755\n./usr/bin/write time=1.0 mode=2755 gid=5\n./usr/bin/wlink time=1.0 gid=5 type=link link=write\n./srv/my\\040dir time=1.0 uid=14 gid=11 mode=555 type=dir\n' | gzip > "$ot/var/lib/pacman/local/util-1/mtree"
ro() { ( chown() { if [ "$1" = -R ]; then echo "chown -R $2 $3 ${4#"$ot"/}"; else echo "chown $1 $2 ${3#"$ot"/}"; fi >> "$ot.calls"; }
  chmod() { echo "chmod $1 ${2#"$ot"/}" >> "$ot.calls"; }
  eval "$(sed -n "/^OMK_MTREE_AWK='/,/^END { exit bad }'\$/p; /^do_restore_owners()/,/^}/p" "$full/install-full.sh")"; do_restore_owners "$ot" ) > "$ot.out" 2>&1; }
rm -f "$ot.calls"; ro; r0=$?
want="chown -h 0:209 etc/cups
chmod 755 etc/cups
chown -h 0:209 etc/cups/cupsd.conf
chmod 640 etc/cups/cupsd.conf
chown -h 0:5 usr/bin/write
chmod 2755 usr/bin/write
chown -h 0:5 usr/bin/wlink
chown -h 14:11 srv/my dir
chmod 555 srv/my dir
chown -R -h 1000:1000 home/omk"
if [ "$r0" = 0 ] && [ "$(cat "$ot.calls" 2>/dev/null)" = "$want" ] && grep -q '^owners: 6 package files' "$ot.out" && [ ! -e "$ot.owners" ]; then
  ok "do_restore_owners: owners, groups and modes from the packages' mtree (defaults, overrides, setgid, symlink, escaped name; metadata, root's files and missing files left alone), /home/omk to omk"
else printf 'calls:\n%s\n' "$(cat "$ot.calls" 2>/dev/null)" >> "$ot.out"; bad "do_restore_owners (rc=$r0)" "$ot.out"; fi
printf 'broken' > "$ot/var/lib/pacman/local/util-1/mtree"; rm -f "$ot.calls"; ro; r1=$?
if [ "$r1" = 1 ] && grep -q 'could not be read' "$ot.out"; then ok "do_restore_owners: an unreadable package record stops prepare"; else bad "do_restore_owners with a broken mtree (rc=$r1)" "$ot.out"; fi

# xdg-document-portal needs FUSE (/dev/fuse): reMarkable's kernel and omarkable's before omk6 have none, so it
# failed at every start. It is no longer masked for every user: our own drop-in starts it only where /dev/fuse
# exists (omk6 and later), so D-Bus activation works there and is refused at once, with no failed unit, on
# omk5. A root an earlier omarkable masked loses that mask link (ours: a link to /dev/null); an owner's own
# unit file of that name stays. Upstream's unit file is never changed.
ut=$work/usermask; rm -rf "$ut"; mkdir -p "$ut/usr/lib/systemd/user" "$ut/etc/systemd/user"
echo upstream > "$ut/usr/lib/systemd/user/xdg-document-portal.service"
ln -s /dev/null "$ut/etc/systemd/user/xdg-document-portal.service"
( eval "$(sed -n '/^OMK_USER_MASK_IN_FULL=/p; /^OMK_USER_UNMASK_IN_FULL=/p; /^do_user_masks()/,/^}/p' "$full/install-full.sh")"; do_user_masks "$ut" && do_user_masks "$ut" ) > "$ut.out" 2>&1; r0=$?
if [ "$r0" = 0 ] && [ ! -e "$ut/etc/systemd/user/xdg-document-portal.service" ] && [ ! -L "$ut/etc/systemd/user/xdg-document-portal.service" ] &&
  [ "$(cat "$ut/usr/lib/systemd/user/xdg-document-portal.service")" = upstream ]; then
  ok "do_user_masks: an earlier omarkable's mask link of xdg-document-portal goes (upstream's unit untouched, a rerun changes nothing)"
else bad "do_user_masks leaves xdg-document-portal masked (rc=$r0)" "$ut.out"; fi
echo '[Service]' > "$ut/etc/systemd/user/xdg-document-portal.service"
( eval "$(sed -n '/^OMK_USER_MASK_IN_FULL=/p; /^OMK_USER_UNMASK_IN_FULL=/p; /^do_user_masks()/,/^}/p' "$full/install-full.sh")"; do_user_masks "$ut" ) > "$ut.out" 2>&1; r0=$?
if [ "$r0" = 0 ] && [ "$(cat "$ut/etc/systemd/user/xdg-document-portal.service")" = '[Service]' ]; then
  ok "do_user_masks: an owner's own xdg-document-portal.service in /etc/systemd/user stays"
else bad "do_user_masks removed an owner's own unit file (rc=$r0)" "$ut.out"; fi
case " $(sed -n 's/^OMK_USER_MASK_IN_FULL="\(.*\)"$/\1/p' "$full/install-full.sh") " in
  *" xdg-document-portal.service "*) bad "OMK_USER_MASK_IN_FULL still masks xdg-document-portal.service for every kernel" ;;
  *) ok "xdg-document-portal.service is not masked for every kernel" ;;
esac
dp=$full/overlay/etc/systemd/user/xdg-document-portal.service.d/omarkable-fuse.conf
if [ -f "$dp" ] && sed -n '/^\[Unit\]$/,/^\[/p' "$dp" | grep -qx 'ConditionPathExists=/dev/fuse' &&
  [ "$(grep -Ecv '^(#.*|\[Unit\]|ConditionPathExists=/dev/fuse)?$' "$dp")" = 0 ]; then
  ok "our drop-in starts xdg-document-portal only with FUSE (ConditionPathExists=/dev/fuse in [Unit], nothing else)"
else bad "no drop-in with ConditionPathExists=/dev/fuse for xdg-document-portal ($dp)"; fi
if sed -n '/^do_system_config_base()/,/^}/p' "$full/install-full.sh" | grep -q 'do_user_masks "$t"'; then ok "the system config (slot and base image) runs do_user_masks"
else bad "the system config never runs do_user_masks"; fi

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" = 0 ]

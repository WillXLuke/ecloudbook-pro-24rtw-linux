#!/bin/sh
# One-shot eMMC installer. Runs from the temporary boot_a initramfs.
PATH=/sbin:/bin:/usr/sbin:/usr/bin
export PATH

mount -t devtmpfs devtmpfs /dev 2>/dev/null
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sysfs /sys 2>/dev/null
mkdir -p /backup /emmc /tmp /run

echo "CLOUDBOOK_INSTALLER_START" > /dev/kmsg 2>/dev/null
echo "partitions:" > /dev/kmsg 2>/dev/null
cat /proc/partitions > /dev/kmsg 2>/dev/null

EMMC_BASE=""
for b in 0 1 2; do
    if [ -b "/dev/mmcblk${b}p13" ] && [ -b "/dev/mmcblk${b}p20" ]; then
        EMMC_BASE="/dev/mmcblk${b}"
        break
    fi
done
[ -n "$EMMC_BASE" ] || { echo "eMMC not found"; reboot -f; }
BACKUP_DEV="${EMMC_BASE}p13"
ROOT_DEV="${EMMC_BASE}p20"
BOOT_DEV="${EMMC_BASE}p11"
MISC_DEV="${EMMC_BASE}p6"
echo "EMMC_BASE=$EMMC_BASE" > /dev/kmsg 2>/dev/null

STAGE=/backup/cloudbook-install
LOG=$STAGE/installer.log
EMMC=/emmc

fail() {
    echo "FAILED: $*"
    sync
    if [ -f "$STAGE/misc_restore_slot_b.img" ]; then
        dd if="$STAGE/misc_restore_slot_b.img" of="$MISC_DEV" bs=4M conv=fsync
    fi
    sync
    echo "Rebooting..."
    sleep 5
    reboot -f
    while :; do sleep 3600; done
}

i=0
while [ ! -b "$BACKUP_DEV" ] || [ ! -b "$ROOT_DEV" ]; do
    sleep 1
    i=$((i + 1))
    [ "$i" -lt 60 ] || fail "eMMC devices not found"
done

ok=0
for t in 1 2 3; do
    if mount -t ext4 -o rw "$BACKUP_DEV" /backup; then
        ok=1
        break
    fi
    sleep 1
done
[ "$ok" = 1 ] || fail "cannot mount backup partition"

mkdir -p "$STAGE"
: > "$LOG"
exec >>"$LOG" 2>&1

echo "=== CloudBook installer $(date) ==="
echo "backup=$BACKUP_DEV root=$ROOT_DEV boot=$BOOT_DEV misc=$MISC_DEV"
for f in rootfs.tar.gz boot_linux_612_v30_emmc_rebuild.img \
         misc_try_slot_a.img misc_commit_slot_a.img \
         misc_restore_slot_b.img cloudbook-wifi.nmconnection authorized_keys; do
    [ -f "$STAGE/$f" ] || fail "missing $f"
done

echo "Formatting p20 as ext4..."
/sbin/mke2fs -t ext4 -F -L EMMC_ROOTFS -m 1 \
       -E lazy_itable_init=1,nodiscard \
       "$ROOT_DEV" || fail "mke2fs p20"

mkdir -p "$EMMC"
mount -t ext4 -o rw "$ROOT_DEV" "$EMMC" || fail "mount p20"

echo "Extracting rootfs ..."
tar -xzf "$STAGE/rootfs.tar.gz" -C "$EMMC" --numeric-owner || fail "extract rootfs"

for d in dev proc sys run tmp mnt media; do
    mkdir -p "$EMMC/$d"
done
chmod 1777 "$EMMC/tmp"
chown -R 1000:1000 "$EMMC/home/cloudbook"

# Keep the journal across boots and install a unit that records boot progress
# on p13. Without this a failed handover leaves no trace we can read from
# Android, because p20 is ext4 by then.
mkdir -p "$EMMC/var/log/journal" "$EMMC/usr/local/sbin" \
         "$EMMC/etc/systemd/system/multi-user.target.wants"
cat > "$EMMC/usr/local/sbin/cloudbook-bootlog.sh" <<'EOS'
#!/bin/sh
STAGE=/mnt/cloudbook-backup
DEV=""
mkdir -p "$STAGE"
for i in $(seq 1 40); do
  for b in 0 1 2; do
    if [ -b "/dev/mmcblk${b}p13" ]; then DEV="/dev/mmcblk${b}p13"; break 2; fi
  done
  sleep 1
done
[ -n "$DEV" ] || exit 0
mount -t ext4 -o rw "$DEV" "$STAGE" 2>/dev/null || exit 0
D="$STAGE/cloudbook-install"
mkdir -p "$D" 2>/dev/null
{
  echo "===== boot-reached-$1 $(date -Is) uptime=$(cut -d' ' -f1 /proc/uptime) ====="
  echo "--- failed units"
  systemctl --failed --no-pager 2>&1
  echo "--- addresses"
  ip -br a 2>&1
  echo "--- lightdm/ssh"
  systemctl is-active lightdm ssh 2>&1
  echo "--- journal tail"
  journalctl -b --no-pager 2>&1 | tail -200
} >> "$D/boot-log-last.txt" 2>&1
sync
umount "$STAGE" 2>/dev/null
exit 0
EOS
chmod 755 "$EMMC/usr/local/sbin/cloudbook-bootlog.sh"
cat > "$EMMC/etc/systemd/system/cloudbook-bootlog.service" <<'EOS'
[Unit]
Description=Record boot progress on the backup partition
After=multi-user.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/cloudbook-bootlog.sh multi
[Install]
WantedBy=multi-user.target
EOS
ln -sf /etc/systemd/system/cloudbook-bootlog.service \
      "$EMMC/etc/systemd/system/multi-user.target.wants/cloudbook-bootlog.service"
echo "boot logging unit installed"

if [ -f "$STAGE/cloudbook-wifi.nmconnection" ]; then
    mkdir -p "$EMMC/etc/NetworkManager/system-connections"
    cp "$STAGE/cloudbook-wifi.nmconnection" \
       "$EMMC/etc/NetworkManager/system-connections/cloudbook-wifi.nmconnection"
    chmod 600 "$EMMC/etc/NetworkManager/system-connections/cloudbook-wifi.nmconnection"
    chown 0:0 "$EMMC/etc/NetworkManager/system-connections/cloudbook-wifi.nmconnection"
fi
if [ -f "$STAGE/authorized_keys" ]; then
    mkdir -p "$EMMC/home/cloudbook/.ssh"
    cp "$STAGE/authorized_keys" "$EMMC/home/cloudbook/.ssh/authorized_keys"
    chown -R 1000:1000 "$EMMC/home/cloudbook/.ssh"
    chmod 700 "$EMMC/home/cloudbook/.ssh"
    chmod 600 "$EMMC/home/cloudbook/.ssh/authorized_keys"
fi

for f in usr/bin/sudo usr/bin/passwd usr/bin/su usr/bin/mount usr/bin/umount \
         usr/bin/chsh usr/bin/chfn usr/bin/newgrp usr/bin/gpasswd; do
    [ -e "$EMMC/$f" ] && chmod 4755 "$EMMC/$f"
done

# No e2fsprogs in the rootfs yet; skip boot-time root fsck.
sed -i 's/^\(LABEL=EMMC_ROOTFS.*\) 1$/\1 0/' "$EMMC/etc/fstab" 2>/dev/null

mkdir -p "$EMMC/root/install"
cp "$STAGE/misc_commit_slot_a.img" "$STAGE/misc_restore_slot_b.img" \
   "$EMMC/root/install/" || fail "copy misc files"

[ -x "$EMMC/usr/lib/systemd/systemd" ] || fail "systemd missing"
[ -d "$EMMC/usr/lib/modules/6.12.117-cloudbook" ] || fail "kernel modules missing"
[ -x "$EMMC/usr/bin/i3" ] || fail "i3 missing"
grep -q '^LABEL=EMMC_ROOTFS /' "$EMMC/etc/fstab" || fail "fstab label missing"

# Preflight the extracted rootfs from inside a chroot before handing over to it.
# Everything lands in installer.log on p13, so a failed final boot can still be
# diagnosed from Android after the A/B fallback.
echo "=== preflight (chroot into installed rootfs) ==="
if [ -x /bin/chroot ]; then
    chroot "$EMMC" /bin/sh -c '
        echo "chroot_ok"
        echo "arch: $(uname -m 2>&1)"
        echo "init: $(readlink -f /sbin/init 2>&1)"
        echo "modules: $(ls -d /usr/lib/modules/6.12.117-cloudbook 2>&1)"
        echo "--- systemd --version"
        /usr/lib/systemd/systemd --version 2>&1 | head -3
        echo "--- ld.so.cache"
        ls -l /etc/ld.so.cache 2>&1
        echo "--- fstab"
        cat /etc/fstab
        echo "--- top level"
        ls /
        echo "--- preflight_done"
    ' 2>&1 || echo "PREFLIGHT_RC=$?"
else
    echo "no chroot applet available"
fi
echo "=== end preflight ==="

echo "INSTALL_READY"
sync
cp "$LOG" "$EMMC/root/install.log" 2>/dev/null
umount "$EMMC" || fail "unmount p20"

echo "Writing final boot_a..."
dd if="$STAGE/boot_linux_612_v30_emmc_rebuild.img" \
   of="$BOOT_DEV" bs=4M conv=fsync || fail "write boot_a"
echo "Writing misc test slot A..."
dd if="$STAGE/misc_try_slot_a.img" \
   of="$MISC_DEV" bs=4M conv=fsync || fail "write misc"
sync

WANT=$(sha256sum "$STAGE/misc_try_slot_a.img" | awk '{print $1}')
GOT=$(dd if="$MISC_DEV" bs=4M 2>/dev/null | sha256sum | awk '{print $1}')
echo "misc expected=$WANT got=$GOT"
[ "$WANT" = "$GOT" ] || fail "misc verify failed"

mount -t ext4 "$ROOT_DEV" "$EMMC" 2>/dev/null && {
    cp "$LOG" "$EMMC/root/install.log" 2>/dev/null
    sync
    umount "$EMMC" 2>/dev/null
}

echo "=== installer dmesg tail ==="
dmesg 2>/dev/null | tail -30
echo "=== boot image written: $(sha256sum "$STAGE/boot_linux_612_v30_emmc_rebuild.img" | awk '{print $1}')"
echo "INSTALL_OK"
sync
umount /backup 2>/dev/null
sync
echo "Rebooting into eMMC Linux..."
reboot -f
while :; do sleep 3600; done

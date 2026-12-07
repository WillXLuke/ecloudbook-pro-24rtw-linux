#!/bin/sh
# eCloudBook Pro 24RTW (W600D2) eDP/panel diagnostic initramfs.
# Never writes p20. Writes a marker + full log to misc, and a copy to p13.
PATH=/sbin:/bin
mount -t devtmpfs devtmpfs /dev 2>/dev/null
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sysfs /sys 2>/dev/null
mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null
insmod /reed_solomon.ko 2>/dev/null
insmod /ramoops.ko 2>/dev/null

echo "CLOUDBOOK_DIAG4_START" > /dev/kmsg
cat /proc/partitions > /dev/kmsg

BASE=""
i=0
while [ "$i" -lt 30 ]; do
  for b in 0 1 2; do
    if [ -b "/dev/mmcblk${b}p6" ] && [ -b "/dev/mmcblk${b}p20" ]; then BASE="/dev/mmcblk${b}"; break 2; fi
  done
  sleep 1
  i=$((i + 1))
done

# Let deferred probes, DRM component binding and fbcon settle.
sleep 12

LOG=/tmp/diag.txt
{
  echo "=== model ==="
  cat /proc/device-tree/model 2>/dev/null; echo
  echo "=== cmdline ==="
  cat /proc/cmdline 2>/dev/null
  echo "=== partitions ==="
  cat /proc/partitions 2>/dev/null
  echo "=== backlight ==="
  ls -l /sys/class/backlight 2>/dev/null
  echo "=== drm nodes ==="
  ls -l /sys/class/drm 2>/dev/null
  for f in /sys/class/drm/*/status; do echo "$f = $(cat $f 2>/dev/null)"; done
  for f in /sys/class/drm/card*/modes; do echo "--- $f"; cat "$f" 2>/dev/null; done
  echo "=== drm summary ==="
  cat /sys/kernel/debug/dri/0/summary 2>/dev/null
  echo "=== edp phy/controller regs ==="
  cat /sys/kernel/debug/regulator/regulator_summary 2>/dev/null
  echo "=== dmesg ==="
  dmesg -s 524288 2>/dev/null || dmesg 2>/dev/null
} > "$LOG" 2>&1

if [ -n "$BASE" ]; then
  echo "DIAG4_BASE=$BASE" > /dev/kmsg
  # Marker at misc +3 MiB (verified unused on this board).
  printf 'CLOUDBOOK_DIAG4_BOOT_OK_%s_BACKUP=%s\n' "$BASE" \
    "$( [ -b ${BASE}p13 ] && echo yes || echo no )" \
    | dd of="${BASE}p6" bs=4096 seek=768 count=1 conv=fsync 2>/dev/null
  # Full log at misc +3 MiB + 64 KiB (about 950 KiB available).
  dd if="$LOG" of="${BASE}p6" bs=4096 seek=784 conv=fsync 2>/dev/null
  # Also drop it in the p13 backup install dir when it can be mounted.
  mkdir -p /backup
  if mount -t ext4 -o rw "${BASE}p13" /backup 2>/dev/null; then
    mkdir -p /backup/cloudbook-install 2>/dev/null
    cp "$LOG" /backup/cloudbook-install/diag-last.txt 2>/dev/null
    sync
    umount /backup 2>/dev/null
  fi
else
  echo "DIAG4_BASE_NOT_FOUND" > /dev/kmsg
fi

sync
sleep 2
echo "CLOUDBOOK_DIAG4_PANIC" > /dev/kmsg
echo c > /proc/sysrq-trigger
# If sysrq is unavailable, still stop here (panic=10 reboots via watchdog-less hang).
sleep 300
echo o > /proc/sysrq-trigger

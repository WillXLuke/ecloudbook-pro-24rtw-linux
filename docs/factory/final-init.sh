#!/bin/sh
# CloudBook eMMC root initramfs.
# Finds the root filesystem by ext4 label, mounts it and hands off to systemd.
# Every step is logged to the p13 "backup" partition so a failed boot can be
# inspected later from Android (the log survives a fallback to slot B).

PATH=/bin:/sbin:/usr/bin:/usr/sbin
export PATH

mount -t devtmpfs devtmpfs /dev 2>/dev/null
mkdir -p /proc /sys /run /newroot /logp
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sysfs /sys 2>/dev/null
mount -t tmpfs -o mode=0755 tmpfs /run 2>/dev/null

LOGFILE_FALLBACK=/dev/kmsg

# Locate the backup partition (p13) on whichever mmc/sd device hosts it.
find_backup() {
    for b in 0 1 2; do
        if [ -b "/dev/mmcblk${b}p13" ]; then
            echo "/dev/mmcblk${b}p13"
            return 0
        fi
    done
    return 1
}

# Set up logging before anything else can fail.
BACKUP_DEV=$(find_backup)
if [ -n "$BACKUP_DEV" ] && mount -t ext4 -o rw "$BACKUP_DEV" /logp 2>/dev/null; then
    LOGDIR=/logp/cloudbook-install
    mkdir -p "$LOGDIR" 2>/dev/null
    [ -f "$LOGDIR/final-boot-last.txt" ] && mv -f "$LOGDIR/final-boot-last.txt" "$LOGDIR/final-boot-prev.txt" 2>/dev/null
    LOG="$LOGDIR/final-boot-last.txt"
else
    LOG=""
fi

log() {
    if [ -n "$LOG" ]; then
        echo "$*" >> "$LOG" 2>/dev/null
    fi
    echo "$*" > /dev/kmsg 2>/dev/null
}

sync_log() {
    sync 2>/dev/null
}

log "===== final boot $(date 2>/dev/null) ====="
log "model: $(cat /proc/device-tree/model 2>/dev/null)"
log "cmdline: $(cat /proc/cmdline 2>/dev/null)"
log "backup_dev: ${BACKUP_DEV:-none} log: ${LOG:-none}"

fail_and_panic() {
    log "FATAL: $*"
    log "--- dmesg tail ---"
    dmesg 2>/dev/null | tail -60 >> "${LOG:-/dev/null}" 2>/dev/null
    log "--- /proc/partitions ---"
    cat /proc/partitions >> "${LOG:-/dev/null}" 2>/dev/null
    [ -n "$LOG" ] && umount /logp 2>/dev/null
    sync
    log "PANIC"
    echo c > /proc/sysrq-trigger
    sleep 300
    echo o > /proc/sysrq-trigger
    while :; do sleep 3600; done
}

# ext4 volume label is at byte 0x400 + 0x78 of the filesystem.
label_of() {
    dd if="$1" bs=1024 skip=1 count=1 2>/dev/null \
        | dd bs=1 skip=120 count=16 2>/dev/null \
        | tr -d '\000\n'
}

find_label() {
    want="$1"
    while read major minor blocks name; do
        case "$name" in
            mmcblk*p*|sd[a-z]*|nvme*p*|vd[a-z]*) ;;
            *) continue ;;
        esac
        [ "$blocks" -gt 0 ] 2>/dev/null || continue
        [ -b "/dev/$name" ] || continue
        if [ "$(label_of "/dev/$name")" = "$want" ]; then
            echo "/dev/$name"
            return 0
        fi
    done < /proc/partitions
    return 1
}

root_opt=""
for arg in $(cat /proc/cmdline); do
    case "$arg" in
        root=*) root_opt="${arg#root=}" ;;
    esac
done
[ -n "$root_opt" ] || root_opt="LABEL=EMMC_ROOTFS"

dev=""
want=""
case "$root_opt" in
    LABEL=*) want="${root_opt#LABEL=}" ;;
    /dev/*)  dev="$root_opt"; want="(device)" ;;
    *)       want="$root_opt" ;;
esac

log "waiting for root $root_opt (want=$want)"
i=0
while [ "$i" -lt 120 ]; do
    if [ -n "$dev" ] && [ -b "$dev" ]; then
        log "root device $dev appeared after ${i}s"
        break
    fi
    if [ "$want" != "(device)" ]; then
        dev="$(find_label "$want")"
        if [ -n "$dev" ]; then
            log "found label $want on $dev after ${i}s"
            break
        fi
    fi
    sleep 1
    i=$((i + 1))
done

if [ -z "$dev" ] || ! [ -b "$dev" ]; then
    fail_and_panic "root '$root_opt' not found after 120s"
fi

log "mounting $dev on /newroot"
mounted=""
if mount -t ext4 -o rw,noatime "$dev" /newroot 2>/dev/null; then
    mounted="rw"
elif mount -t ext4 -o ro "$dev" /newroot 2>/dev/null; then
    mounted="ro"
fi
if [ -z "$mounted" ]; then
    fail_and_panic "failed to mount $dev"
fi
log "mounted $dev ($mounted)"
log "sbin/init: $( [ -x /newroot/sbin/init ] && echo yes || echo no ) systemd: $( [ -x /newroot/usr/lib/systemd/systemd ] && echo yes || echo no )"

# Preflight the rootfs from inside a chroot so a broken rootfs is recorded
# instead of silently killing PID 1.
if [ -n "$LOG" ] && [ -x /bin/chroot ]; then
    log "--- preflight begin ---"
    chroot /newroot /bin/sh -c '
        echo "chroot_ok arch=$(uname -m 2>&1)"
        echo "init=$(readlink -f /sbin/init 2>&1)"
        ls -d /usr/lib/modules/6.12.117-cloudbook 2>&1
        /usr/lib/systemd/systemd --version 2>&1 | head -2
        cat /etc/fstab
    ' >> "$LOG" 2>&1
    log "--- preflight end (rc=$?) ---"
fi

if [ -x /newroot/sbin/init ]; then
    init=/sbin/init
elif [ -x /newroot/usr/lib/systemd/systemd ]; then
    init=/usr/lib/systemd/systemd
elif [ -x /newroot/bin/sh ]; then
    init=/bin/sh
else
    fail_and_panic "$dev does not look like a root filesystem"
fi

mkdir -p /newroot/dev /newroot/proc /newroot/sys /newroot/run
mount --move /dev /newroot/dev 2>/dev/null
mount --move /proc /newroot/proc 2>/dev/null
mount --move /sys /newroot/sys 2>/dev/null
mount --move /run /newroot/run 2>/dev/null

log "switching root to $init"
[ -n "$LOG" ] && umount /logp 2>/dev/null
sync
exec switch_root /newroot "$init"

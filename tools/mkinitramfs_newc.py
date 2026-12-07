#!/usr/bin/env python3
"""Build a newc cpio initramfs from a directory tree, adding static /dev nodes.

Usage: mkinitramfs_newc.py <srcdir> <output.cpio>
"""
import os
import stat
import sys


def write_entry(out, name, mode, ino, data=b"", nlink=1, rdev=0):
    namebytes = name.encode() + b"\0"
    hdr = b"070701"
    fields = [
        ino, mode, 0, 0, nlink, 0, len(data),
        0, 0, rdev >> 8, rdev & 0xFF, len(namebytes), 0,
    ]
    out.write(hdr + b"".join(b"%08X" % f for f in fields) + namebytes)
    pad = (-(110 + len(namebytes))) % 4
    out.write(b"\0" * pad)
    out.write(data)
    pad = (-len(data)) % 4
    out.write(b"\0" * pad)


def main():
    src, dst = sys.argv[1], sys.argv[2]
    ino = 1
    entries = []

    for root, dirs, files in os.walk(src):
        dirs.sort()
        for name in sorted(dirs) + sorted(files):
            path = os.path.join(root, name)
            rel = os.path.relpath(path, src)
            st = os.lstat(path)
            if stat.S_ISLNK(st.st_mode):
                entries.append((rel, stat.S_IFLNK | 0o777, os.readlink(path).encode(), 1, 0))
            elif stat.S_ISDIR(st.st_mode):
                entries.append((rel, stat.S_IFDIR | (st.st_mode & 0o7777), b"", 2, 0))
            elif stat.S_ISREG(st.st_mode):
                with open(path, "rb") as f:
                    data = f.read()
                entries.append((rel, stat.S_IFREG | (st.st_mode & 0o7777), data, 1, 0))

    # Static device nodes required before devtmpfs is mounted.
    devs = {
        "dev/console": (stat.S_IFCHR | 0o600, (5 << 8) | 1),
        "dev/null": (stat.S_IFCHR | 0o666, (1 << 8) | 3),
        "dev/zero": (stat.S_IFCHR | 0o666, (1 << 8) | 5),
        "dev/tty": (stat.S_IFCHR | 0o666, (5 << 8) | 0),
    }
    have = {e[0] for e in entries}
    for name, (mode, rdev) in devs.items():
        if name in have:
            entries = [e for e in entries if e[0] != name]
        entries.append((name, mode, b"", 1, rdev))

    # Deterministic order: directories first, then everything else.
    entries.sort(key=lambda e: (0 if stat.S_ISDIR(e[1]) else 1, e[0]))

    with open(dst, "wb") as out:
        nlink = {}
        for name, mode, data, links, rdev in entries:
            if stat.S_ISDIR(mode):
                nlink[name] = 2
        for parent in {"dev", "bin", "sbin", "proc", "sys", "run", "tmp", "etc", "lib",
                       "emmc", "backup", "lib/aarch64-linux-gnu"}:
            if parent in nlink:
                top = parent.split("/")[0]
                nlink[top] = nlink.get(top, 2) + 1

        for name, mode, data, links, rdev in entries:
            write_entry(out, name, mode, ino, data, nlink.get(name, links), rdev)
            ino += 1
        write_entry(out, "TRAILER!!!", 0, 0)

    total = os.path.getsize(dst)
    print(f"[OK] {dst} {total} bytes ({total/1024/1024:.2f} MiB)")


if __name__ == "__main__":
    main()

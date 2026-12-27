#!/usr/bin/env python3
"""Makes the backup system: Harman's service ramdisk (82_IMAGE, cpio newc + gzip) with a different start script.

  tools/mkramdisk.py <82_IMAGE> <output.cpio.gz>

The original start script mounts partitions of the flash memory, one of them writable, and starts Harman's programs. For
a raw backup nothing may be mounted. The new script is made here from the one in your own copy of 82_IMAGE: every step
that touches the flash memory is left out. The archive is rewritten as a stream, so all other files keep their rights and
owners, and no root is needed.
"""
import gzip
import hashlib
import re
import sys

LEAVE_OUT = re.compile(rb"^\s*(#|$)|usbfs|hotplug|yaffs|/bin/ln|mount_part|factory_setting|galois")
OWN = {b"/iProduct": b'echo "AFTERPARTY BACKUP" > /sys/class/android_usb/android0/iProduct',
       b"/iSerial": b"echo invokebackup > /sys/devices/virtual/android_usb/android0/iSerial"}
RESULT = "c872867bf28162a2f54078077f18438c34315f628cb44eb1b55ca438ce89bc93"      # exactly the steps that were tried on speakers


def start_script(original):
    lines = [b"#!/bin/sh"]
    for line in original.splitlines():
        if not LEAVE_OUT.search(line):
            lines.append(next((own for what, own in OWN.items() if line.endswith(what)), line))
    script = b"\n".join(lines + [b"echo ok > /tmp/INVOKE_BACKUP_RAMDISK", b""])
    if hashlib.sha256(script).hexdigest() != RESULT:
        raise SystemExit("82_IMAGE has an unexpected start script")
    return script


TARGET = "etc/init.d/rcS"


def records(data):
    off = 0
    while off < len(data):
        hdr = data[off:off + 110]
        if hdr[:6] not in (b"070701", b"070702"):
            raise SystemExit(f"no newc header at {off:#x}")
        f = [int(hdr[6 + 8 * i:14 + 8 * i], 16) for i in range(13)]
        namesize, filesize = f[11], f[6]
        name_end = off + 110 + namesize
        name = data[off + 110:name_end - 1].decode()
        data_off = (name_end + 3) & ~3
        data_end = data_off + filesize
        nxt = (data_end + 3) & ~3
        yield hdr, name, data[data_off:data_end], f
        off = nxt
        if name == "TRAILER!!!":
            return


def pack(hdr, name, body, fields):
    fields = list(fields)
    fields[6] = len(body)
    nb = name.encode() + b"\0"
    fields[11] = len(nb)
    out = hdr[:6] + b"".join(b"%08X" % v for v in fields) + nb
    out += b"\0" * (-len(out) % 4)
    out += body + b"\0" * (-len(body) % 4)
    return out


def main():
    src, dst = sys.argv[1:3]
    data = gzip.decompress(open(src, "rb").read())
    out, hit = [], False
    for hdr, name, body, f in records(data):
        n = name.lstrip("./")
        if n == TARGET:
            body, hit = start_script(body), True
        out.append(pack(hdr, name, body, f))
    if not hit:
        raise SystemExit(f"{TARGET} not found")
    blob = b"".join(out)
    blob += b"\0" * (-len(blob) % 512)
    with open(dst, "wb") as fh:
        fh.write(gzip.compress(blob, 9, mtime=0))
    print(dst)


if __name__ == "__main__":
    main()

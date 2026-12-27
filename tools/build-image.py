#!/usr/bin/env python3
"""Systemabbild für den Invoke bauen: StockRoot, aber Afterparty startet, ohne auf das WLAN zu warten.

  tools/build-image.py [--full] [-i firmware/83_IMAGE] [-o build/image/83_IMAGE]
  tools/build-image.py --join build/image/83_IMAGE [--check] -o build/image/83_IMAGE.full

Einzige Änderung am Dateisystem: /usr/bin/run-dnscacher.sh ruft vor seiner Warteschleife (wlan0 "up") boot.sh auf,
falls Afterparty installiert ist. Alles andere (Inhalt, Rechte, Besitzer, Zeiten) wird nach dem Bau gegen das Original
verglichen. Ohne --full enthält das Abbild nur den Eintrag rootfs: "l2nand -m 83" löscht und schreibt dann nur diese
Partition, Bootloader und /data (app) bleiben. --full übernimmt auch die übrigen Einträge (setzt /data zurück).

--join nimmt das rootfs aus einem schon gebauten Abbild und setzt es in Harmans vollständiges Abbild ein (wie --full, aber
ohne neuen Bau und ohne squashfs-tools). Mit --check wird -o nicht geschrieben, sondern Byte für Byte damit verglichen.

Das Ergebnis enthält Harmans Software: nur auf dem eigenen Rechner bauen, nie weitergeben.
Braucht squashfs-tools ab 4.6 (unsquashfs -pf).
"""
import argparse
import hashlib
import os
import pathlib
import re
import shlex
import struct
import subprocess
import sys
import tempfile
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHA_STOCKROOT = "f59d0a56f5d3d4cc90b146e2433ec32da36239e6c4373813d57fe92e19326cc7"
MAGIC, BLOCK = 0xD2ADA3F1, 128 * 1024
START = "/usr/bin/run-dnscacher.sh"
WAIT = b"\nwhile [ 1 ]\ndo\n"
# Nur was root gehört und kein Verweis ist: /data ist bis dahin für jeden schreibbar. Danach höchstens 30 s auf den Hook
# warten: sonst riefe dnsmasq boot.sh bei schon stehendem WLAN ein zweites Mal auf, bevor der erste Hook gemeldet ist.
EARLY = b"""
# Afterparty: start without waiting for Wi-Fi
ap=/data/afterparty
if [ -d $ap ] && [ ! -L $ap ] && [ -O $ap ] && [ -f $ap/boot.sh ] && [ ! -L $ap/boot.sh ] && [ -O $ap/boot.sh ]
then
	/bin/sh $ap/boot.sh init early </dev/null >/dev/null 2>&1 &
	n=0
	while [ $n -lt 30 ] && [ ! -s /run/afterparty-hook.pid ]
	do
		sleep 1
		n=$((n + 1))
	done
fi
"""


def entries(img):
    """[(Kopf-Eintrag 64 Byte, Name, Daten)] und die Daten danach; jede Prüfsumme geprüft."""
    if struct.unpack_from("<I", img)[0] != MAGIC:
        raise ValueError("not a NAND image")
    n = struct.unpack_from("<I", img, 28)[0]
    out, off = [], 64 + 64 * n  # U-Boot: die Daten folgen direkt auf die Einträge
    for i in range(n):
        e = img[64 + 64 * i:128 + 64 * i]
        size, crc = struct.unpack_from("<QI", e, 16)
        data = img[off:off + size]
        if len(data) != size or zlib.crc32(data) != crc:
            raise ValueError("checksum mismatch")
        out.append((e, e[:16].rstrip(b"\0").decode(), data))
        off += size
    return out, img[off:]


def pack(img, rootfs, full):
    """Abbild mit neuem rootfs: Kopf und Einträge wie im Original, nur Größe und CRC neu."""
    ents, tail = entries(img)
    rootfs += b"\0" * (-len(rootfs) % BLOCK)
    head, body = b"", b""
    for e, name, data in ents:
        if name == "rootfs":
            if len(rootfs) > struct.unpack_from("<I", e, 44)[0] * BLOCK:
                raise ValueError("rootfs too large for its partition")
            data, e = rootfs, e[:16] + struct.pack("<QI", len(rootfs), zlib.crc32(rootfs)) + e[28:]
        elif not full:
            continue
        head, body = head + e, body + data
    top = img[:28] + struct.pack("<I", len(head) // 64) + img[32:64]
    return top + head + body + (tail if full else b"")


def join(img, system):
    """Harmans vollständiges Abbild mit dem rootfs aus einem Abbild, das nur rootfs enthält."""
    ents, _ = entries(system)
    if [n for _, n, _ in ents] != ["rootfs"] or ents[0][2][:4] != b"hsqs":
        raise ValueError("not a system-only image")
    return pack(img, ents[0][2], True)

def patch(script):
    if script.count(WAIT) != 1 or b"Afterparty" in script:
        raise ValueError(f"{START}: unexpected content")
    return script.replace(WAIT, EARLY + WAIT)


def run(*cmd, **kw):
    return subprocess.run(cmd, check=True, stdout=subprocess.PIPE, **kw).stdout


def tree(sqfs, skip):
    """Rechte, Besitzer, Größe, Zeit, Pfad und Inhalt jeder Datei außer skip."""
    lines = [ln for ln in run("unsquashfs", "-llnumeric", sqfs).decode("utf-8", "surrogateescape").splitlines()
             if not ln.endswith("squashfs-root" + skip)]
    with tempfile.TemporaryDirectory() as t:
        run("unsquashfs", "-no-xattrs", "-d", t + "/r", sqfs)
        root = pathlib.Path(t, "r")
        sums = {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in root.rglob("*") if p.is_file() and not p.is_symlink() and "/" + str(p.relative_to(root)) != skip}
    return lines, sums


def rebuild(old, new, tmp):
    """Dateisystem ohne root neu packen: als Pseudodatei (mit allen Rechten und Besitzern) lesen und schreiben."""
    script = tmp + "/start.sh"
    with open(script, "wb") as h:
        h.write(patch(run("unsquashfs", "-cat", old, START)))
    run("unsquashfs", "-pf", tmp + "/pseudo", old)
    with open(tmp + "/pseudo", "rb") as h:
        text = h.read()
    pat = re.compile(rb"^(/?" + re.escape(START.lstrip("/")).encode() + rb") R (\d+ \d+ \d+ \d+) .*$", re.M)
    text, n = pat.subn(lambda m: m[1] + b" F " + m[2] + b" cat " + shlex.quote(script).encode(), text, count=1)
    if n != 1:
        raise ValueError(f"{START} not found")
    with open(tmp + "/pseudo", "wb") as h:
        h.write(text)
    stamp = struct.unpack("<I", open(old, "rb").read(12)[8:])[0]
    run("mksquashfs", "-", new, "-pf", tmp + "/pseudo", "-comp", "gzip", "-b", "131072", "-no-xattrs", "-noappend",
        "-mkfs-time", str(stamp), "-quiet", "-no-progress")
    if tree(old, START) != tree(new, START):
        raise ValueError("the new file system differs in more than the start script")
    if run("unsquashfs", "-cat", new, START) != open(script, "rb").read():
        raise ValueError("start script not in the new file system")


def write(path, out):
    entries(out)
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path + ".tmp", "wb") as h:
        h.write(out)
    os.replace(path + ".tmp", path)
    print(f"{path}: {len(out)} bytes, sha256 {hashlib.sha256(out).hexdigest()}")

def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("-i", default=ROOT + "/firmware/83_IMAGE")
    ap.add_argument("-o", default=ROOT + "/build/image/83_IMAGE")
    ap.add_argument("--full", action="store_true")
    ap.add_argument("--join", metavar="IMAGE")
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    with open(a.i, "rb") as h:
        img = h.read()
    if hashlib.sha256(img).hexdigest() != SHA_STOCKROOT:
        sys.exit(f"{a.i} is not StockRoot 11.1842")
    if a.join:
        try:
            with open(a.join, "rb") as h:
                out = join(img, h.read())
        except (OSError, ValueError, struct.error) as e:
            sys.exit(f"{a.join}: {e}")
        if a.check:
            with open(a.o, "rb") as h:
                if h.read() != out:
                    sys.exit(f"{a.o} is not Harman's image with the system from {a.join}")
            return
        return write(a.o, out)
    rootfs = next(d for _, n, d in entries(img)[0] if n == "rootfs")
    with tempfile.TemporaryDirectory() as t:
        with open(t + "/old", "wb") as h:
            h.write(rootfs)
        rebuild(t + "/old", t + "/new", t)
        with open(t + "/new", "rb") as h:
            out = pack(img, h.read(), a.full)
    write(a.o, out)


if __name__ == "__main__":
    main()

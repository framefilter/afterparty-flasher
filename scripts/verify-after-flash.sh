#!/usr/bin/env bash
# Prüft den NAND nach "l2nand 83" gegen Sicherung und Abbild (Gerät in der Sicherungs-Ramdisk,
# tools/uboot-send.sh ramdisk). Liest nur (nandread, alle Partitionen ro).
#   scripts/verify-after-flash.sh <sicherungsordner> [83_IMAGE] [Harmans 83_IMAGE]
# Erwartung:
#   - factory_setting, postbootloaderB, tz_en-B, fw_stat: Daten == Sicherung
#   - factory_setting und tail (BBT): Daten+OOB == Sicherung (nand_raw_oob.bin)
#   - block0, pre-/post-bootloader, tz_en, bootimgs(_B), bsl, rootfs: Anfang == Abbild
# Enthält das Abbild nur rootfs (tools/build-image.py): alle anderen Partitionen gegen die Sicherung. Lief seit der
# Sicherung schon ein voller Flash, steht in dessen Partitionen stattdessen Harmans Abbild (firmware/83_IMAGE, Prüfsumme
# geprüft); beides gilt, aber nur für alle zusammen, keine Mischung. factory_setting und fw_stat ändern sich im Betrieb;
# Abweichungen dort sind dann nur ein Hinweis, kein Fehler.
# Gibt nur Prüfsummen/Ergebnisse aus, nie Inhalte (factory_setting enthält Geräteschlüssel).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
bk=${1:?backup folder}
img=${2:-$here/firmware/83_IMAGE}
stock=${3:-$here/firmware/83_IMAGE}
STOCK_SHA=${STOCK_SHA:-f59d0a56f5d3d4cc90b146e2433ec32da36239e6c4373813d57fe92e19326cc7}   # wie tools/usb-flash.sh; Tests setzen eine eigene
tmp=$(mktemp -d "${TMPDIR:-/tmp}/invoke-verify.XXXXXX")
chmod 700 "$tmp"
trap 'rm -rf "$tmp"' EXIT
sh_(){ adb -s invokebackup shell "$*" </dev/null | tr -d '\r' | sed '1{/^\/$/d}'; }
adb -s invokebackup wait-for-device
[ "$(sh_ "cat /tmp/INVOKE_BACKUP_RAMDISK 2>/dev/null")" = ok ] || { echo "Not in the backup ramdisk"; exit 1; }
if sh_ "cat /proc/mounts" | grep -qE 'mtdblock|yaffs'; then echo "NAND mounted – aborting"; exit 1; fi
sh_ "cat /proc/mtd" > "$tmp/proc_mtd.txt"
diff <(grep -v '"nand"\|"mv_nand"' "$tmp/proc_mtd.txt") <(grep -v '"nand"\|"mv_nand"' "$bk/proc_mtd.txt") >/dev/null \
  || { echo "Partition table differs from the backup – aborting"; exit 1; }

# read <mtd> <datei> <oob 0|64> [offset len]
rd(){
  local off=${4:-} len=${5:-} extra=""
  [ -n "$off" ] && extra="-S $off -L $len"
  sh_ "nandread -d /dev/mtd/mtd$1 -f /tmp/v.bin -s $3 $extra >/dev/null 2>&1; /bin/busybox sha256sum /tmp/v.bin" | awk '{print $1}' > "$2.devsha"
  adb -s invokebackup pull /tmp/v.bin "$2" >/dev/null 2>&1 </dev/null
  sh_ "rm /tmp/v.bin"
  [ "$(sha256sum "$2" | cut -d' ' -f1)" = "$(cat "$2.devsha")" ] || { echo "Transfer of mtd$1 corrupted"; exit 1; }
}
for n in 0 1 2 3 4 5 6 7 8 9 10 12; do rd $n "$tmp/mtd$n.bin" 0; done
rd 4 "$tmp/mtd4.oob" 64
rd 14 "$tmp/tail.oob" 64 $((0x0ff20000)) $((0x000e0000))
python3 - "$bk" "$img" "$tmp" "$stock" "$STOCK_SHA" <<'EOF'
import hashlib, os, struct, sys
bk, img, t, stock, stock_sha = sys.argv[1:]
h = lambda b: hashlib.sha256(b).hexdigest()[:16]
ok = True
def res(name, good, note=""):
    global ok; ok &= good
    print(f"  {'OK    ' if good else 'ERROR '} {name} {note}")
names = {0: "block0", 1: "pre-bootloader", 2: "post-bootloader", 3: "postbootloaderB",
         4: "factory_setting", 5: "tz_en", 6: "tz_en-B", 7: "bootimgs_B", 8: "bsl",
         9: "bootimgs", 10: "rootfs", 12: "fw_stat"}
num = {v: k for k, v in names.items()}
d = open(img, "rb").read(); cnt = struct.unpack("<I", d[28:32])[0]
system = [d[64 + 64 * i:80 + 64 * i].rstrip(b"\0") for i in range(cnt)] == [b"rootfs"]
def own_data(new, old):
    """Are the files the speaker keeps in factory_setting (its certificate and key) still there? Compares every page of file
    content in the backup; the file system may move pages and rewrites its headers (bytes 8-9 are 0xff there)."""
    pages = lambda b: {b[i:i + 2048] for i in range(0, len(b), 2048)}
    files = {p for p in pages(old) if p != b"\xff" * 2048 and p[8:10] != b"\xff\xff"}
    return bool(files) and files <= pages(new)
own = own_data(open(f"{t}/mtd4.bin", "rb").read(), open(f"{bk}/04_factory_setting.bin", "rb").read())
def kept(name, good, note):
    """factory_setting and fw_stat: no flash writes them, but the speaker does whenever it runs."""
    if good: res(name, good, note)
    elif "factory_setting" in name and not own: res(name, False, note + " - the speaker's own certificate and key are NOT there any more")
    else: print(f"  CHANGED {name} {note} - normal if the speaker ran since the backup; not part of this image")
def full_flash():
    """{mtd: content} of every partition the full flash (Harman's image) writes, except rootfs and app"""
    s = open(stock, "rb").read() if os.path.exists(stock) else b""
    if hashlib.sha256(s).hexdigest() != stock_sha:
        print("  (no original 83_IMAGE to compare with: a full flash since the backup shows up as ERROR)"); return {}
    c = struct.unpack("<I", s[28:32])[0]; o = 64 + 64 * c; parts = {}
    for i in range(c):
        e = s[64 + 64 * i:128 + 64 * i]; name = e[:16].rstrip(b"\0").decode()
        size = struct.unpack("<Q", e[16:24])[0]; data = s[o:o + size]; o += size
        if name in ("rootfs", "app"): continue
        full = os.path.getsize(f"{bk}/{num[name]:02d}_{name}.bin")
        # U-Boot writes the one block of the pre-bootloader into all blocks of its partition
        parts[num[name]] = data * (full // size) if name == "pre-bootloader" else data.ljust(full, b"\xff")
    return parts
flashed = {}
if system:
    now = {n: open(f"{t}/mtd{n}.bin", "rb").read() for n in names}
    flashed = full_flash()
    # all of them together: from the full flash or from the backup, whichever fits better; the rest is an error
    old = sum(now[n] == open(f"{bk}/{n:02d}_{names[n]}.bin", "rb").read() for n in flashed)
    if sum(now[n] == flashed[n] for n in flashed) <= old: flashed = {}
if flashed:
    print("Written by the full flash since the backup:")
    for n in sorted(flashed):
        res(f"mtd{n} {names[n]} (data)", now[n] == flashed[n], f"sha256 {h(now[n])} / full flash {h(flashed[n])}")
print("Unchanged from the backup:")
for n in (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12) if system else (4, 3, 6, 12):
    if n in flashed: continue
    a = open(f"{t}/mtd{n}.bin", "rb").read(); b = open(f"{bk}/{n:02d}_{names[n]}.bin", "rb").read()
    (kept if n in (4, 12) else res)(f"mtd{n} {names[n]} (data)", a == b, f"sha256 {h(a)} / backup {h(b)}")
raw = open(f"{bk}/nand_raw_oob.bin", "rb").read()
P = 2112
for fn, name, start, size in (("mtd4.oob", "factory_setting", 0x520000, 0x500000),
                              ("tail.oob", "tail/BBT", 0xff20000, 0xe0000)):
    a = open(f"{t}/{fn}", "rb").read(); b = raw[start // 2048 * P:(start + size) // 2048 * P]
    (kept if fn == "mtd4.oob" else res)(f"{name} (data+OOB)", a == b, f"sha256 {h(a)} / backup {h(b)}")
print("Written from the image:")
off = 64 + 64 * cnt
for i in range(cnt):
    e = d[64 + 64 * i:128 + 64 * i]; name = e[:16].rstrip(b"\0").decode()
    size = struct.unpack("<Q", e[16:24])[0]; data = d[off:off + size]; off += size
    if name == "app":
        print("  (app: yaffs2 image with its own format, not directly comparable)"); continue
    a = open(f"{t}/mtd{num[name]}.bin", "rb").read()
    rest = set(a[size:]) <= {0xFF}
    res(f"mtd{num[name]} {name}", a[:size] == data, "" if rest else "(rest not empty)")
sys.exit(0 if ok else 1)
EOF

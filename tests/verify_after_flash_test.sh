#!/usr/bin/env bash
# scripts/verify-after-flash.sh ohne Gerät: kleine Abbilder, adb nachgebildet. Gute Flashs gehen durch, jede Abweichung fällt auf.
#   bash tests/verify_after_flash_test.sh        (VERIFY_SCRIPT=<datei>: eine andere Fassung prüfen)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
V=${VERIFY_SCRIPT:-$ROOT/scripts/verify-after-flash.sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
mkdir "$T/bin" "$T/bk" "$T/nand" && cp "$ROOT/tests/fake_ramdisk_adb.py" "$T/bin/adb" && chmod +x "$T/bin/adb"
cat > "$T/make.py" <<'P'
import os, random, struct, sys
T, B = sys.argv[1], 131072
names = {0: "block0", 1: "pre-bootloader", 2: "post-bootloader", 3: "postbootloaderB", 4: "factory_setting", 5: "tz_en",
         6: "tz_en-B", 7: "bootimgs_B", 8: "bsl", 9: "bootimgs", 10: "rootfs", 12: "fw_stat"}
blocks = {0: 1, 1: 8}
r = random.Random(1)
size = lambda n: B * blocks.get(n, 3)
pad = lambda b, n: b + b"\xff" * (size(n) - len(b))
def image(path, parts):
    head = b"".join(k.encode().ljust(16, b"\0") + struct.pack("<Q", len(d)).ljust(48, b"\0") for k, d in parts)
    open(path, "wb").write((b"\0" * 28 + struct.pack("<I", len(parts))).ljust(64, b"\0") + head + b"".join(d for _, d in parts))
stock = {k: r.randbytes(B if k in ("block0", "pre-bootloader") else B + 2048) for k in
         ("block0", "pre-bootloader", "post-bootloader", "tz_en", "bootimgs", "rootfs", "app", "bsl")}
stock["bootimgs_B"] = stock["bootimgs"]
image(T + "/stock", list(stock.items()))
system = r.randbytes(B + 4096); image(T + "/system", [("rootfs", system)])
w = lambda p, d: open(p, "wb").write(d)
for n, k in names.items():
    b = pad(r.randbytes(B - 2048), n); w(f"{T}/bk/{n:02d}_{k}.bin", b)
    s = stock.get(k)
    w(f"{T}/nand/mtd{n}.0", b if s is None else s * 8 if n == 1 else pad(s, n))     # nach dem vollen Flash
w(T + "/nand/full10", pad(stock["rootfs"], 10)); w(T + "/nand/mtd10.0", pad(system, 10))
with open(T + "/bk/nand_raw_oob.bin", "wb") as f: f.truncate(0x10000000 // 2048 * 2112)
w(T + "/nand/mtd4.64", bytes(0x500000 // 2048 * 2112)); w(T + "/nand/mtd14.64", bytes(0xe0000 // 2048 * 2112))
for d in ("bk", "nand"): open(f"{T}/{d}/proc_mtd.txt", "w").write('mtd0: 00020000 00020000 "block0"\n')
P
python3 -I "$T/make.py" "$T" || exit 1
sha=$(sha256sum "$T/stock" | cut -d' ' -f1)
cp -r "$T/nand" "$T/good"
# ONLY=<teil>: genau dieser eine Teil muss gemeldet sein.
# t ERWARTET(gut|falsch) NAME [IMAGE] [STOCK]: danach steht der Speicher wieder auf "nach vollem Flash + eigenes System"
t(){
  FAKE_NAND=$T/nand STOCK_SHA=${SHA:-$sha} PATH="$T/bin:$PATH" bash "$V" "$T/bk" "${3:-$T/system}" "${4:-$T/stock}" > "$T/out" 2>&1; rc=$?
  # "falsch" heißt gemeldet, nicht abgestürzt
  if { [ "$1" = gut ] && [ $rc = 0 ] && ! grep -q ERROR "$T/out"; } || { [ "$1" = falsch ] && [ $rc = 1 ] && grep -q ERROR "$T/out" &&
         { [ -z "${ONLY:-}" ] || [ "$(grep ERROR "$T/out" | grep -c .)$(grep ERROR "$T/out" | grep -c "$ONLY ")" = 11 ]; }; }
  then echo "ok    $2"; else echo "FEHLER $2 (exit $rc)"; grep -E 'ERROR|rror' "$T/out" | head -9 | sed 's/^/        /'; fail=1; fi
  rm -rf "$T/nand"; cp -r "$T/good" "$T/nand"
}
flip(){ python3 -I -c 'import sys; f=open(sys.argv[1],"r+b"); f.seek(int(sys.argv[2])); b=f.read(1); f.seek(-1,1); f.write(bytes([b[0]^1]))' "$T/nand/$1" "$2"; }
old(){ cp "$T"/bk/0"$1"_*.bin "$T/nand/mtd$1.0"; }

t gut "accepted: own system after a full flash"
for n in 0 1 2 5 7 8 9; do old $n; done
t gut "accepted: own system, the rest as in the backup"
cp "$T/nand/full10" "$T/nand/mtd10.0"
t gut "accepted: full flash" "$T/stock"
for n in 0 1 2 5 7 8 9; do flip mtd$n.0 1000; ONLY=mtd$n t falsch "refused: one bit changed in mtd$n"; done
flip mtd1.0 $((5 * 131072 + 9)); ONLY=mtd1 t falsch "refused: one bit changed in the sixth copy in mtd1"
flip mtd2.0 $((3 * 131072 - 1)); ONLY=mtd2 t falsch "refused: leftover data at the end of mtd2"
flip mtd3.0 1000; ONLY=mtd3 t falsch "refused: one bit changed in mtd3 (no flash writes it)"
flip mtd6.0 1000; ONLY=mtd6 t falsch "refused: one bit changed in mtd6 (no flash writes it)"
flip mtd10.0 1000; ONLY=mtd10 t falsch "refused: one bit changed in the system"
cp "$T/nand/full10" "$T/nand/mtd10.0"; ONLY=mtd10 t falsch "refused: old system instead of the own one"
flip mtd14.64 1000; ONLY=tail/BBT t falsch "refused: bad block table changed"
old 5; ONLY=mtd5 t falsch "refused: mixture: one part from the backup, the rest from the full flash"
SHA=0 t falsch "refused: stock image with a wrong checksum is not trusted"
t falsch "refused: without the stock image only the backup counts" "$T/system" "$T/none"
# the two parts the speaker writes itself: changes are normal, but its own certificate and key must still be there
flip mtd12.0 1000; t gut "accepted: firmware status changed, own system"
flip mtd12.0 1000; cp "$T/nand/full10" "$T/nand/mtd10.0"; t gut "accepted: firmware status changed, full flash" "$T/stock"
printf 'more' | dd of="$T/nand/mtd4.0" bs=1 seek=200000 conv=notrunc 2>/dev/null; t gut "accepted: something added to the speaker's own settings"
flip mtd4.0 1000; ONLY=mtd4 t falsch "refused: the speaker's own key damaged"
head -c 393216 /dev/zero | tr '\0' '\377' > "$T/nand/mtd4.0"; ONLY=mtd4 t falsch "refused: the speaker's own key erased"
exit $fail

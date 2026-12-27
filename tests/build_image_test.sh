#!/usr/bin/env bash
# Eigenes Systemabbild (tools/build-image.py): Kopf und Einträge, Größengrenze, die Einfügung ins Startskript, und (mit
# squashfs-tools ab 4.6) der ganze Umbau an einem kleinen Dateisystem. Ohne Harmans Abbild.
#   bash tests/build_image_test.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
check(){ if eval "$2"; then echo "ok    $1"; else echo "FEHLER $1"; fail=1; fi; }
cat > "$T/t.py" <<'EOF'
import importlib.util, os, struct, subprocess, sys, zlib
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("bi", sys.argv[1] + "/tools/build-image.py"); bi = importlib.util.module_from_spec(s); s.loader.exec_module(bi)
T = sys.argv[2]
VENDOR = b"""#!/bin/sh

[ -e x ] || true

while [ 1 ]
do
\techo wait
\tbreak
done
echo dnsmasq
"""
def image(parts, tail=b"TAIL"):
    head = b"".join(n.encode().ljust(16, b"\0") + struct.pack("<QIIIIII", len(d), zlib.crc32(d), 7, 8, 0, st, c).ljust(48, b"\0") for n, st, c, d in parts)
    top = struct.pack("<8I", bi.MAGIC, 7, 0, 2048, 0, 64, 2048, len(parts)).ljust(64, b"\0")
    return top + head + b"".join(d for *_, d in parts) + tail
def raises(f, *a):
    try: f(*a)
    except ValueError: return True
    return False
img = image([("block0", 0, 1, b"boot"), ("rootfs", 329, 2, b"old"), ("app", 1049, 984, b"data")])
ents, tail = bi.entries(bi.pack(img, b"new", False))
assert [n for _, n, _ in ents] == ["rootfs"] and tail == b"" and ents[0][2] == b"new".ljust(bi.BLOCK, b"\0")
assert struct.unpack_from("<II", ents[0][0], 40) == (329, 2)
# U-Boot sucht die Daten direkt hinter dem letzten Eintrag (am Gerät gesehen): bei einem Eintrag ab 0x80
assert bi.pack(img, b"new", False)[0x80:0x83] == b"new" and bi.pack(img, b"new", True)[0x100:0x104] == b"boot"
ents, tail = bi.entries(bi.pack(img, b"new", True))
assert [(n, d[:4]) for _, n, d in ents] == [("block0", b"boot"), ("rootfs", b"new\0"), ("app", b"data")] and tail == b"TAIL"
assert raises(bi.pack, img, b"x" * (2 * bi.BLOCK + 1), False)
assert raises(bi.entries, img.replace(b"boot", b"bad!")) and raises(bi.entries, b"\0" * 700)
assert bi.join(img, bi.pack(img, b"hsqs1", False)) == bi.pack(img, b"hsqs1", True)
assert raises(bi.join, img, bi.pack(img, b"junk", False)) and raises(bi.join, img, img)
print("header ok")
p = bi.patch(VENDOR)
assert p.replace(bi.EARLY, b"") == VENDOR and raises(bi.patch, p) and raises(bi.patch, b"#!/bin/sh\n")
open(T + "/start.sh", "wb").write(p.replace(b"/data/afterparty", T.encode() + b"/ap").replace(b"/run/", T.encode() + b"/run/"))
print("patch ok")
if "squash" in sys.argv:
    os.makedirs(T + "/fs/usr/bin"); open(T + "/fs/usr/bin/run-dnscacher.sh", "wb").write(VENDOR); os.chmod(T + "/fs/usr/bin/run-dnscacher.sh", 0o755)
    open(T + "/fs/secret", "w").write("s" * 9000); os.chmod(T + "/fs/secret", 0o640); os.symlink("secret", T + "/fs/link")
    subprocess.run(["mksquashfs", T + "/fs", T + "/old", "-quiet", "-no-progress", "-noappend", "-all-root", "-no-xattrs"], check=True, stdout=subprocess.DEVNULL)
    os.mkdir(T + "/work"); bi.rebuild(T + "/old", T + "/new", T + "/work")
    ls = subprocess.run(["unsquashfs", "-lln", T + "/new"], capture_output=True, text=True).stdout
    assert "-rwxr-xr-x 0/0" in ls and "-rw-r----- 0/0" in ls and "link -> secret" in ls, ls
    print("squash ok")
EOF
sq=; unsquashfs -help-all 2>&1 | grep -q -- '-pf' && command -v mksquashfs >/dev/null && sq=squash
python3 -I "$T/t.py" "$ROOT" "$T" $sq > "$T/out" 2>&1 || { cat "$T/out"; fail=1; }
check "Abbild: nur rootfs oder alle Einträge, Prüfsummen, Größengrenze" 'grep -q "header ok" "$T/out"'
check "Startskript: nur die Einfügung, nur einmal" 'grep -q "patch ok" "$T/out"'
if [ -n "$sq" ]; then check "Dateisystem: Rechte, Besitzer, Verweise bleiben" 'grep -q "squash ok" "$T/out"'
else echo "(ohne squashfs-tools ab 4.6: Umbau nicht geprüft)"; fi

# Das geänderte Startskript selbst
mkdir -p "$T/bin" "$T/run"; printf '#!/bin/sh\necho x >> "%s/sleeps"\n' "$T" > "$T/bin/sleep"; chmod 755 "$T/bin/sleep"
start(){ : > "$T/calls"; : > "$T/sleeps"; rm -f "$T/run/afterparty-hook.pid"; PATH=$T/bin:$PATH sh "$T/start.sh" > "$T/said"; }
said(){ [ "$(cat "$T/said")" = "$(printf 'wait\ndnsmasq')" ]; }
start
check "ohne Afterparty: wie beim Hersteller, ohne Warten" 'said && [ ! -s "$T/sleeps" ]'
mkdir "$T/ap"; printf 'echo "$*" >> "%s/calls"; echo 1 > "%s/run/afterparty-hook.pid"\n' "$T" "$T" > "$T/ap/boot.sh"
start
check "mit Afterparty: boot.sh init early, dann weiter wie beim Hersteller" 'said && [ "$(cat "$T/calls")" = "init early" ]'
echo ':' > "$T/ap/boot.sh"; start
check "Hook meldet sich nicht: nach 30 Runden trotzdem weiter" 'said && [ "$(wc -l < "$T/sleeps")" -eq 30 ]'
mv "$T/ap" "$T/real"; ln -s "$T/real" "$T/ap"; echo "echo bad >> $T/calls" > "$T/real/boot.sh"; start
check "untergeschobener Verweis: nicht ausgeführt" 'said && [ ! -s "$T/calls" ]'
exit $fail

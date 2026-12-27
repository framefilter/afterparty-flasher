#!/usr/bin/env bash
# Flashing-Modus für "l2nand -m 83" (StockRoot-Abbild) vorbereiten. NICHT "l2nand 83" ohne -m:
# das löscht den ganzen NAND inkl. factory_setting (gerätespezifische Zertifikate, MAC) – nur -m schont sie.
# Das Skript selbst schreibt NICHTS auf den NAND: es lädt U-Boot per USB in den RAM und hält
# an der U-Boot-Konsole. Befehle schickt man mit tools/uboot-send.sh "<befehl>".
#
#   tools/usb-flash.sh            -> startet usb_boot, Konsole -> recon/flash-<zeit>.log
#   tools/usb-flash.sh --system   -> dasselbe mit build/image/83_IMAGE (tools/build-image.py): nur das Systemabbild,
#                                    Bootloader und /data bleiben
#   tools/uboot-send.sh help      -> Befehl an U-Boot
#   tools/usb-flash.sh --full     -> alles wie ohne Option, aber mit dem eigenen System darin (build/image/83_IMAGE.full,
#                                    tools/build-image.py --join): ein Flash statt zwei
#   tools/uboot-send.sh "l2nand -m 83"            -> flasht firmware/83_IMAGE (StockRoot), ohne alles zu löschen
#   tools/uboot-send.sh ramdisk   -> danach (ohne Neustart) Sicherungs-Ramdisk booten,
#                                    dann scripts/verify-after-flash.sh
#
# Im Arbeitsverzeichnis liegen: 83_IMAGE (StockRoot, Prüfsumme geprüft), 81_IMAGE (SDK-Kernel)
# und 82_IMAGE (Sicherungs-Ramdisk aus tools/mkramdisk.py, hängt nichts ein).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
src=$here/firmware/extracted/flashing/marvell_flash_tool
img=$here/firmware/83_IMAGE
SHA_STOCKROOT=f59d0a56f5d3d4cc90b146e2433ec32da36239e6c4373813d57fe92e19326cc7
if [ "${1:-}" = --system ]; then
  img=$here/build/image/83_IMAGE
  # genau ein Eintrag: rootfs an seinem Platz
  [ -f "$img" ] || { echo "Build it first: tools/build-image.py" >&2; exit 1; }
  parts=$(python3 "$here/tools/check83.py" "$img" | grep ' CRC ') || { echo "header/CRC check failed" >&2; exit 1; }
  [ "$(echo "$parts" | wc -l)" = 1 ] && echo "$parts" | grep -Eq '^ *rootfs +Blöcke +329\.\. *1048 .*CRC ok' ||
    { echo "$img is not a system-only image – aborting" >&2; exit 1; }
elif [ "${1:-}" = --full ]; then
  img=$here/build/image/83_IMAGE.full
  # Harmans Abbild und das eigene System darin, sonst nichts: Byte für Byte nachgerechnet
  python3 "$here/tools/build-image.py" --join "$here/build/image/83_IMAGE" --check -o "$img" || { echo "the combined image does not check out – aborting" >&2; exit 1; }
elif [ $# -gt 0 ]; then echo "Usage: tools/usb-flash.sh [--system|--full]" >&2; exit 2
else
  [ "$(sha256sum "$img" | cut -d' ' -f1)" = "$SHA_STOCKROOT" ] || { echo "83_IMAGE is not StockRoot 11.1842 – aborting" >&2; exit 1; }
fi
grep -q Barracuda_rooted_libre-11.1842.0 <(python3 "$here/tools/check83.py" "$img") || { echo "header/CRC check failed" >&2; exit 1; }

work=$(mktemp -d "${TMPDIR:-/tmp}/invoke-flash.XXXXXX")
cp "$src"/{usb_boot,bcm_erom.bin.usb,bootloader.img,drm_erom.img,sysinit.img,0[6-9]_IMAGE,81_IMAGE} "$work"/
cp "$img" "$work/83_IMAGE"
python3 "$here/tools/mkramdisk.py" "$src/82_IMAGE" "$work/82_IMAGE" >/dev/null
printf '#skip //an der U-Boot-Konsole anhalten\n' > "$work/79_IMAGE"
stat -L -c %s "$work/82_IMAGE" > "$work/.ramdisk_size"
chmod +x "$work/usb_boot"

mkdir -p "$here/recon"
log=$here/recon/flash-$(date +%Y%m%d-%H%M%S).log
fifo=$work/console.in
mkfifo "$fifo"
echo "$log" > "$work/.log"
ln -sfn "$work" "${TMPDIR:-/tmp}/invoke-flash.current"
# FIFO offen halten, damit socat beim Schreiben einzelner Befehle kein EOF sieht
sleep infinity > "$fifo" &
keeper=$!
# auch den Warter auf die Konsole beenden: sonst griffe er nach der Konsole des nächsten Versuchs
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$work"' EXIT
( for _ in $(seq 900); do
    socat "PIPE:$fifo!!OPEN:$log,creat,append" TCP:127.0.0.1:8141 2>/dev/null && break
    sleep 1
  done ) &
echo "Work directory:     $work"
echo "Console log:        $log"
echo "Now trigger flashing mode (hold reset, power on, 4x mic off) ..."
cd "$work"
./usb_boot 1286 8174 ./ 8141 "${TERMCMD:-true}" > "$here/recon/usb_boot-flash.log" 2>&1

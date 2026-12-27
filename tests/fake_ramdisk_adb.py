#!/usr/bin/env python3
"""adb-Attrappe: ein Lautsprecher in der Sicherungs-Ramdisk. $FAKE_NAND/mtd<n>.<0|64> ist, was nandread dort läse."""
import hashlib, os, re, shutil, sys
N, a = os.environ["FAKE_NAND"], sys.argv[1:]
assert a[:2] == ["-s", "invokebackup"], a
a = a[2:]
if a[0] == "wait-for-device": sys.exit(0)
if a[0] == "pull": shutil.copyfile(open(N + "/current").read(), a[2]); sys.exit(0)
assert a[0] == "shell", a
c = a[1]
if "INVOKE_BACKUP_RAMDISK" in c: print("ok")
elif c == "cat /proc/mounts": print("rootfs / rootfs rw 0 0")
elif c == "cat /proc/mtd": sys.stdout.write(open(N + "/proc_mtd.txt").read())
elif m := re.match(r"nandread -d /dev/mtd/mtd(\d+) -f /tmp/v\.bin -s (0|64) ", c):
    p = f"{N}/mtd{m[1]}.{m[2]}"
    open(N + "/current", "w").write(p)
    print(hashlib.sha256(open(p, "rb").read()).hexdigest(), " /tmp/v.bin")
elif c == "rm /tmp/v.bin": pass
else: sys.exit("fake adb: unknown command: " + c)

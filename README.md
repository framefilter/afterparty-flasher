# Afterparty flasher

Installs a changed system on a Harman Kardon Invoke, the discontinued Cortana speaker, through the speaker's own service
mode and Harman's own flashing tool. After that it installs [Afterparty](https://github.com/framefilter/afterparty), the
software that runs on the speaker.

This is a hobby project for speakers you own. It is not connected to Harman, Harman Kardon or Microsoft.

`sudo ./speaker` leads through it: backup, flash, check, install. You can stop at any point and run it again. It starts by checking
your computer and shows everything that is missing in one list. It downloads and installs nothing by itself.

You need a PC with Linux (64-bit Intel or AMD), Wi-Fi and NetworkManager. The list names the programs.

**Flashing can brick the speaker.** The guide makes a full backup first. It is the only copy of the speaker's own keys and
calibration, so keep it.

**Status: not finished.** The guide in this form has not been run on a real speaker yet. `./test-guide` runs all tests
without one and lists what is not tested.

## Harman's files

This repository contains none of Harman's software and does not download it. You get these two files yourself from
[coggy9/HKHacking](https://github.com/coggy9/HKHacking/releases) and put them in `firmware/`, as they are:

| File | Release |
|---|---|
| `Harman.Kardon.INVOKE.Flashing.zip` | HarmanFlash |
| `83_IMAGE` | StockRoot |

`83_IMAGE` is Harman's last system, changed by that project: it opens root access over adb.

The guide checks that they are the right files, unpacks the flashing tool and builds the changed system.

`tools/build-image.py` builds the changed system from them on your computer (needs squashfs-tools 4.6 or newer). It
changes one start script, so that Afterparty starts without waiting for Wi-Fi. Every speaker
gets this same system; whether it is used with Home Assistant or on its own is a setting in Afterparty. The result contains Harman's software:
do not pass it on.

## What it does to the speaker

It uses the service mode that is built into the speaker's chip. As far as we could see, no lock is broken for that: the boot
log shows no maker's key in the chip, so secure boot does not seem to be on, and in the images we found a checksum but no signature.

Between the flash and the end of the install, anyone on the speaker's network can get in as root. That is why the install
follows straight after the flash, and why the guide warns you if you stop in between.

## What the guide uses from Afterparty

Afterparty comes ready-made, as one signed package with its installer, in `afterparty/` (or set `GUIDE_AP`). Nothing has to be built.
Get it with `git clone https://github.com/framefilter/afterparty` in this folder. Then download the
package and its `.sig` from [its releases](https://github.com/framefilter/afterparty/releases) and put both in `afterparty/dist/`.
The guide uses this and nothing else:

| In `afterparty/` | What must stay as it is |
|---|---|
| `dist/afterparty-<version>-invoke.tar.gz` and `.sig` | exactly one package |
| `docs/release-key.pub`, `scripts/verify-release.py` | the key and the check of the signature |
| `install.sh` | the options `--non-interactive --require-name --ha --solo --ip --key --config --no-tidal --package`; it ends with 0 for installed, 4 for installed but a check found something, anything else for not installed; its last lines include `Speaker address: <address>` |
| `scripts/wait-speaker.sh` | stores the speaker's host key as `afterparty-speaker` |
| `scripts/wifi-setup.sh` | puts a speaker on the Wi-Fi when it is used on its own |
| `device/afterparty/config.example` | one line each for the settings the guide fills in |

The changed system starts the installed `/data/afterparty/boot.sh` with `init early`.

## Credits

The flashing tools come from [Leuchtfeuer](https://github.com/shrippen/leuchtfeuer) (MIT, see [LICENSE](LICENSE)). The system
with root access and the flashing procedure come from [coggy9/HKHacking](https://github.com/coggy9/HKHacking).

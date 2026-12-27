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

**Status: not finished.** Backup, flash and install have been done on a real speaker with it; the installer's last check still
reported a problem with the setup over Bluetooth. The guide now puts the speaker on the Wi-Fi itself, also with Home Assistant;
that step has not been run on a real speaker yet. `./test-guide` runs all tests without a speaker and lists what is not tested.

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

## If something goes wrong

When the guide stops, its screen says what happened, whether the speaker is safe, and what to do now. Usually that is: run the same
command again. It goes on where it stopped.

**If the screen says "Not safe to restart", leave power and USB connected.** The speaker's memory is only partly written then.
Run the same command again to finish it.

| What you see | What it means | What to do |
|---|---|---|
| "this computer does not have everything yet" | Programs or files are missing. Nothing was done to the speaker. | Get what the list names. |
| The screen never says RIGHT MODE | The chip behind the buttons did not get the sequence. Right after the power goes in, mic-off must be pressed exactly 4 times, quickly, while reset stays down. If reset slips even briefly, the count is lost. | When the screen says DIDN'T WORK, unplug the power and try again. |
| NO ANSWER | The speaker is in the right mode, but the program on this computer does not reach it. Nothing was written. | Unplug the power, then let go of reset. The program is started again; try again when the screen says READY. |
| "usb_boot could not be started so that it watches USB" (in `tool.log`) | Harman's USB program hung at every start, or one from an earlier run is still running. This run did nothing to the speaker. | Run the command again. If it stays that way, and no flash is unfinished, restart the computer. |
| "the backup failed", "the backup's checksums do not match" | The backup cannot be used. Nothing was written to the speaker. | Run the command again. It makes a new backup. |
| "the speaker refused the new system" | Nothing was erased. | Unplug power and USB, then plug the power back in. The speaker works as before. |
| "the flash stopped before it finished" | The speaker's memory is only partly written. | Unplug nothing. Run the command again. |
| "the check after flashing found a problem" | What is on the speaker is not what should be there. | Unplug nothing. Run the command again. If it stops there again, look at the lines with ERROR in `verify-after-flash.log`. |
| "the speaker's setup network did not show up" | The speaker did not start fully, or this computer does not see its Wi-Fi. | Unplug the power, plug it back in, run the command again. If the speaker shows no sign of life, see below. |
| "could not join", "gives no access over its own network" | The Wi-Fi connection to the speaker failed. | Move the computer closer to the speaker and run the command again. |
| "the installer stopped with an error" | Afterparty is not fully installed. The speaker can still be open to anyone on its network. | Run the command again. If you stop here, unplug the speaker. |
| "the last check found a problem" | Afterparty is installed, but something in it does not work yet. | Look at the lines with MISSING in `install.log`. |
| "the speaker did not show up on the network" | It is not on your Wi-Fi: the password was wrong, or it was waiting for a touch on its top. What is installed stays. | Run the command again. It asks for the password again and installs nothing twice. |
| The guide says it is finished, but Home Assistant does not list the speaker | It may not be on your Wi-Fi. | If your router does not list it either: unplug its power, plug it back in, wait 3 minutes, connect this computer to `HK Invoke_...` and run `afterparty/scripts/wifi-setup.sh`. If the speaker asks for a touch, touch its top. If the router does list it, add the integration ESPHome in Home Assistant with its address. |
| Home Assistant offers the speaker over Bluetooth | That way did not work reliably on a real speaker. | Leave it. The guide puts the speaker on the Wi-Fi; then Home Assistant lists it as ESPHome. |
| "this is ..., not ..." | Another speaker is connected than the name you typed. | Do what the screen says. |

**The speaker does not start any more.** Service mode is in the chip and not in the memory that gets written, so it should still work.
Run `sudo ./speaker --flash`, type the speaker's name and use the buttons as before. This writes everything again and removes what
was installed. If the speaker does not get into service mode either, this guide cannot repair it.

The logs are in `speakers/<name>/`; `guide.log` is the one to start with. To show someone what happened, or to
[open an issue](https://github.com/framefilter/afterparty-flasher/issues/new/choose), run `./report` and paste what it prints: the
useful lines, without addresses, names and passwords. Don't pass on the files themselves. `guide.log` contains the name of your
Wi-Fi and addresses, `install.log` can contain the password of the speaker's web page, and other logs contain its chip number.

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

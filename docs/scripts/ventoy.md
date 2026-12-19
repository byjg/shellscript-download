---
# Auto-generated from public/scripts/ventoy.sh — Do not edit.
description: "Download and install Ventoy, to make a bootable USB drive that boots ISO files copied to it"
---

# ventoy

Download and install Ventoy, to make a bootable USB drive that boots ISO files copied to it

```bash
load.sh ventoy
```

## Usage

```text
load.sh ventoy -- [options]

Downloads Ventoy from its GitHub releases, checks it against the release's sha256.txt,
and installs the commands:
  ventoy       Ventoy2Disk.sh: install or update Ventoy on a drive
  ventoy-gui   the graphical installer
  ventoy-web   the installer in the browser (http://127.0.0.1:24680)

Installing Ventoy on a drive ERASES it. Ventoy needs root, and sudo does not look in
~/.shellscript/bin: call the command by its path.
  lsblk -o NAME,SIZE,MODEL,TRAN,MOUNTPOINT        find the USB drive, e.g. /dev/sdX
  sudo umount /dev/sdX?*                          unmount it (do not "Eject" it)
  sudo ~/.shellscript/bin/ventoy -i /dev/sdX      install Ventoy on it
  sudo ~/.shellscript/bin/ventoy -u /dev/sdX      update Ventoy, keeping the ISO files
Then copy .iso files to its "Ventoy" partition. A drive that lsblk shows with size 0B
was ejected: unplug it and plug it again.

Options:
  -h, --help           Show this help and exit
  --version <version>  Ventoy version to install (default: latest)
  --force              Re-download even if already installed
  --dry-run            Print actions without executing them
  --manifest           Print installation manifest and exit

Examples:
  load.sh ventoy
  load.sh ventoy -- --version 1.1.18
  load.sh ventoy -- --dry-run
```

[Script page](https://shellscript.download/scripts/ventoy) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/ventoy.sh) · [Changelog](https://shellscript.download/scripts/ventoy.changelog.txt)

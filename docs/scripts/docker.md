---
# Auto-generated from public/scripts/docker.sh — Do not edit.
description: "Install the Docker Engine on Linux in a safe, idempotent, shell-friendly way"
---

# docker

Install the Docker Engine on Linux in a safe, idempotent, shell-friendly way

```bash
load.sh docker
```

## Usage

```text
load.sh docker -- [options]

Installs the Docker Engine on Linux using the official convenience script.

Options:
  -h, --help        Show this help and exit
  --dry-run         Print actions without executing them
  --no-group        Skip creating 'docker' group and user membership changes
  --user NAME       The user to add to the 'docker' group (default: you; as root,
                    the user who ran sudo)
  --channel CH      Pass a channel to the installer (e.g., 'stable', 'test', 'nightly')
  --force           Run the installer of Docker even when Docker is installed
  --manifest        Print installation manifest and exit

Docker is installed for every user of the machine: 'load.sh remove -- docker' leaves
it in place. Run again, the installer does not run when Docker is installed: the
package manager upgrades it (apt upgrade, dnf upgrade). The 'docker' group is set up
each time.

In WSL 2 (only there), the Docker Engine needs systemd: when it is off, it is turned on
in /etc/wsl.conf, and starts with the distro once WSL starts again (wsl.exe --shutdown).
Docker Desktop is not needed. To reach the published ports from the other machines:
load.sh wsl-publish -- --port <port>

Examples:
  load.sh docker
  load.sh docker -- --dry-run
  sudo ~/.shellscript/bin/load.sh docker -- --user alice
```

[Script page](https://shellscript.download/scripts/docker) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/docker.sh) · [Changelog](https://shellscript.download/scripts/docker.changelog.txt)

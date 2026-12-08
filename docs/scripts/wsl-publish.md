---
# Auto-generated from public/scripts/wsl-publish.sh — Do not edit.
description: "Publish ports of WSL 2 on the IP of Windows, for the other machines of the network"
---

# wsl-publish

Publish ports of WSL 2 on the IP of Windows, for the other machines of the network

```bash
load.sh wsl-publish
```

## Usage

```text
load.sh wsl-publish -- --port <port> [--port <port>...] [options]

For WSL 2 on Windows only: run it inside the distro. Makes the services of WSL
listening on the ports given reachable from the other machines, on the IP of
Windows, as 'docker run -p' does for a container.

It turns on the mirrored networking of WSL (networkingMode=mirrored, in the
[wsl2] section of %USERPROFILE%\.wslconfig; Windows 11 22H2 or later), and lets
the ports in through the Hyper-V firewall of Windows, which asks for
administrator rights (UAC). When that is refused, it prints the PowerShell
commands to run as administrator. Running it again publishes the ports not
published yet.

The service must listen on all addresses (0.0.0.0), not only on 127.0.0.1, and a
port Windows uses already is not available to WSL.

Options:
  -h, --help        Show this help and exit
  --dry-run         Print actions without executing them
  --manifest        Print installation manifest and exit
  --port <port>     TCP port to publish (can be repeated)

Examples:
  load.sh wsl-publish -- --port 2222
  load.sh wsl-publish -- --port 8080 --port 5432
  load.sh remove -- wsl-publish     takes the ports out, and turns the previous
                                    networking mode back on
```

[Script page](https://shellscript.download/scripts/wsl-publish) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/wsl-publish.sh) · [Changelog](https://shellscript.download/scripts/wsl-publish.changelog.txt)

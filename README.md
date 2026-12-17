---
sidebar_key: shellscript-download
tags: [devops, cli, docker]
---

# shellscript.download

[![Sponsor](https://img.shields.io/badge/Sponsor-%23ea4aaa?logo=githubsponsors&logoColor=white&labelColor=0d1117)](https://github.com/sponsors/byjg)
[![Opensource ByJG](https://img.shields.io/badge/opensource-byjg-success.svg)](https://opensource.byjg.com)
[![Install MCP Server](https://img.shields.io/badge/Install-MCP_Server-8A2BE2?logo=modelcontextprotocol&logoColor=white)](https://opensource.byjg.com/docs/ai/mcpserver-byjg-docs/)
[![GitHub source](https://img.shields.io/badge/Github-source-informational?logo=github)](https://github.com/byjg/shellscript-download/)
[![Build Status](https://github.com/byjg/shellscript-download/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/byjg/shellscript-download/actions/workflows/build.yml)

Install development tools on Linux with a single command. A small loader, `load.sh`, downloads a
curated script from [shellscript.download](https://shellscript.download) and runs it: Docker, PHP
and Node.js running in Docker, Java, Maven, NVM, QEMU virtual machines and more.

Everything is installed under `$HOME/.shellscript`, and anything a script installed can be removed
again.

## Install the loader

```bash
/bin/bash -c "$(curl -fsSL https://shellscript.download/install/loader)"
```

Or with `wget`:

```bash
/bin/bash -c "$(wget -qO- https://shellscript.download/install/loader)"
```

The loader needs `gpgv`, to check what it downloads. Ubuntu and Debian have it; on Fedora run
`sudo dnf install gnupg2`, on Alpine `sudo apk add gpgv`. To check the installer itself before
running it, see [Signed downloads](docs/signatures.md#the-first-install).

## Run a script

```bash
# Install the Docker Engine
load.sh docker

# Options of the script go after "--"
load.sh maven -- --version 3.9.6

# Show what a script would do, without doing it
load.sh nvm -- --dry-run

# Show the options of a script
load.sh php-docker -- --help
```

`load.sh --list` shows the scripts available, and so does the [script catalog](docs/scripts/).

## How the loader works

- A script that is not on the machine yet is downloaded from
  `https://shellscript.download/scripts/<script>.shs` (its package) and cached in
  `$HOME/.shellscript/downloads`, which only you can read.
- The cached copy is used on the next runs. `load.sh --update <script>` downloads it again.
- A script that changes the system (Docker, Podman, QEMU, ...) is kept once for every user of
  the machine, owned by root, in `/var/lib/shellscript/scripts`: downloading it asks for sudo.
- `load.sh --update` updates the loader, the blocks in your shell rc file (below) and the
  scripts in your space, and never asks for sudo: a script shared on the system that has a
  newer version is skipped, and says so.
  `load.sh --update-system` updates those too, asking for sudo only for what changed; one you
  downloaded before moves there with it. Run both as yourself, not with sudo.
  `load.sh --outdated` lists what `--update` would download, and downloads nothing.
- What is downloaded from shellscript.download (a script, the loader) is published signed. The
  loader uses it only when that is the signature of the key written in `load.sh`, the one of
  `https://packages.byjg.com/byjg.gpg`; otherwise it stops and keeps what it had. See
  [Signed downloads](docs/signatures.md).
- The script is executed unless `--dont-run` is given, and `load.sh` exits with its status code.
- Commands a script installs go to `$HOME/.shellscript/bin`, which the loader adds to your `PATH`.
  The installer writes two blocks in your shell rc file (`~/.bashrc`, `~/.zshrc` or
  `~/.profile`): one that puts `$HOME/.shellscript/bin` on the `PATH`, and one at the end that
  loads the other `.sh` files of `$HOME/.shellscript/shellrc`, ordered by name. Where that file
  stops early for shells that are not interactive, as the `.bashrc` of Ubuntu and Debian does,
  the `PATH` block goes above that line, so that `ssh host <command>` finds the commands; the
  rest of `shellrc` (ssh-agent, nvm...) stays for interactive shells. Running the installer
  again, or `load.sh --update`, writes both blocks in their place.
- Run it as yourself: a script calls `sudo` for what it changes on the system. Root may run it
  too, and installs for itself, in `/root/.shellscript`. With `sudo`, name the loader by its path
  (`sudo ~/.shellscript/bin/load.sh <script>`), as sudo does not use your `PATH`; it says that it
  installs for root and not for you, and asks to continue. Never with `sudo -E`: as root in
  your HOME, it would leave there files you could not change, and the loader stops.
- What a script installs on the system (packages, a repository) is there for every user of the
  machine, and so is what it records about it, in `/var/lib/shellscript`. Your
  `load.sh remove -- <script>` takes out only what is yours; root takes out the rest, for
  everyone, with `sudo ~/.shellscript/bin/load.sh remove -- <script> --force`.
  `load.sh --installed` says, for each script, whether it is yours alone (`user`) or on the
  system (`system`), and shows what another user installed there as `system (by <user>)`;
  `load.sh --upgrade` leaves that to them.

`shs` is a shortcut for `load.sh`: `shs podman` is `load.sh podman`. The installer creates it,
and `load.sh --update` creates it for a loader installed before it.

All its options are in the [load](docs/scripts/load.md) page.

## The same tools on another machine

```bash
load.sh --export ~/my-tools.sh
# on the other machine:
bash my-tools.sh
```

The file installs what `load.sh` installed here, the same way: each script with the arguments
it was last installed with, and what a script keeps besides them: every PHP, Node and Java
version and the default one, the packages, volumes and environment variables of `php-docker`
and `node-docker`, their post-install scripts and `php.ini`, and the Node versions and aliases
of `nvm`. It installs the loader first when the machine does not have it. A path under your
home is written with `$HOME`. It has the arguments and the files of your installs: it is
written readable by you alone, keep it that way.

## Remove what a script installed

```bash
load.sh remove -- maven

# Also remove the downloaded binaries
load.sh remove -- --purge maven
```

## Documentation

- [Script catalog](docs/scripts/): one page per script, with its options and examples
- [Docker-backed PHP and Node.js](docs/docker-wrappers.md): the version of each project
  (`.php-version`, `.nvmrc`, `.java-version`), packages, volumes, environment variables and
  post-install scripts for `php-docker` and `node-docker`
- [Signed downloads](docs/signatures.md): what is signed, with which key, how to check the
  installer by hand, and what to do when a check fails

## Contributing

To add a script or work on the website, read the
[contributing guide](https://github.com/byjg/shellscript-download/blob/main/CONTRIBUTING.md#contributing-to-shellscriptdownload).

----
[Open source ByJG](https://opensource.byjg.com)

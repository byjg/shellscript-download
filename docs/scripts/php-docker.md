---
# Auto-generated from public/scripts/php-docker.sh — Do not edit.
description: "Create Docker-backed php and composer launchers"
---

# php-docker

Create Docker-backed php and composer launchers

```bash
load.sh php-docker
```

## Usage

```text
php-docker.sh <php_version> [--add package1,package2,...] [--volume /path1,/path2,...] [--env NAME1,NAME2,...] [--postinstall /path/to/script] [--no-postinstall] [--skip packages,postinstall] [--manifest] [--export]

Installs Docker-backed wrappers for php and composer under $HOME/.shellscript/bin
using the byjg/php:<version>-cli image: php<version> and composer<version>, and the
shims php and composer, which run the version of the current folder (see below).

Options:
  --add <packages>      Install additional Alpine packages (comma-separated list).
                        Saved to $HOME/.shellscript/php/packages.conf and
                        re-applied on every install/update, with phpNN- prefixes
                        rewritten to the target version (php83-gd becomes php86-gd
                        on 8.6). A package missing from the image's repositories
                        is taken from Alpine's edge/testing (php86-pecl-imagick).
                        Example: --add php83-gd,php83-intl,git,bash
  --volume <paths>      Extra host directories to mount inside the container as
                        <path>:<path> (comma-separated list). Saved to
                        $HOME/.shellscript/php/volumes.conf so they persist across
                        installs/updates. The wrappers read this file at runtime,
                        so you can also edit it directly without reinstalling.
                        Example: --volume /home/user/projects
  --env <names>         The wrappers forward the host environment to the container,
                        except the variables that describe the host itself (desktop
                        session, systemd, terminal and IDE, host toolchains such as
                        JAVA_HOME or NVM_*, SSH_* and agents). Use --env to forward
                        some of those anyway (comma-separated names or patterns).
                        Saved to $HOME/.shellscript/php/env.conf, which the wrappers
                        read at runtime, so you can also edit it directly.
                        Example: --env JAVA_HOME,XDG_RUNTIME_DIR
  --postinstall <script>
                        Script to run as root inside the image after the packages
                        are installed, for what apk cannot do (PECL builds, vendor
                        clients). Copied to $HOME/.shellscript/php/<version>/postinstall.sh
                        so it belongs to that PHP version only and runs again on
                        every install/update of it. Delete that file to remove it.
                        The script receives PHP_VERSION (8.5) and PHP_VARIANT (php85).
                        A line "# ENV NAME=value" in the script sets that environment
                        variable in the image.
                        Example: --postinstall ./install-oracle.sh
  --no-postinstall      Delete the saved post-install script of this PHP version.
  --skip <steps>        Leave out steps for this run only, without changing what
                        is saved (comma-separated list): "packages" (the Alpine
                        packages) and/or "postinstall" (the post-install script).
                        Example: --skip postinstall
  --manifest            Print installation manifest and exit. Without a version it
                        covers every installed version and the saved configuration,
                        which is what "load.sh remove -- php-docker" uses.
  --export              Print what installs again, on another machine, every version
                        installed here and what is saved with them: what
                        'load.sh --export' writes. Without a version.

The version of the current folder:
  php and composer look for a .php-version (8.3) in the current folder, then in each
  folder above it, and run that version. Without one, they run the default version:
  the one of the last install (what 'load.sh --upgrade' installs again). When the
  version is not installed, they say how to install it and, on a terminal, ask whether
  to install it now: load.sh --keep-args php-docker -- <version>, which keeps the
  default as it is. SHELLSCRIPT_AUTO_VERSION=0 turns the detection off.
  php8.3 and composer8.3 always run that version.

Notes:
  The wrappers mount only the current directory (and the --volume paths), so php and
  composer do not see a file outside it: a SETUP_JSON or an absolute config path, or
  a path repository. Run from a directory that contains it, or add its directory with
  --volume (or to $HOME/.shellscript/php/volumes.conf).

Examples:
  load.sh php-docker -- 8.3
  load.sh php-docker -- 7.4
  load.sh php-docker -- 8.3 --add php83-gd,php83-intl,git
  load.sh php-docker -- 8.3 --volume /home/user/projects
  load.sh php-docker -- 8.5 --postinstall ./install-oracle.sh
  load.sh php-docker -- 8.5 --volume /home/user/projects --skip postinstall
  load.sh php-docker -- 8.5 --no-postinstall
  load.sh php-docker -- 8.3 --manifest

```

[Script page](https://shellscript.download/scripts/php-docker) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/php-docker.sh) · [Changelog](https://shellscript.download/scripts/php-docker.changelog.txt)

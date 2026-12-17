---
# Auto-generated from public/scripts/load.sh — Do not edit.
description: "Fetch a script from https://shellscript.download, cache it locally, and optionally execute it."
---

# load

Fetch a script from https://shellscript.download, cache it locally, and optionally execute it.

## Usage

```text
load.sh [--update] [--update-system] [--upgrade] [--export <file>] [--dont-run] [--keep-args] [--list] [--installed] [--outdated] [--completion] [--developer <path>] <script>[@<version>] [optional args...]
load.sh --changelog <script>
load.sh --version

Options:
  --update           Update the loader, the shell init (the blocks in your rc file) and
                     the local cached copies of the scripts.
                     With a script: update only that script, then run it. Never calls
                     sudo: a script shared on the system that has a newer version is
                     skipped, and says so
  --update-system    The same, and the scripts shared on the system: asks for sudo,
                     only for what changed. Run it as yourself, not with sudo
  --upgrade          Install again what is installed, each script with the arguments it
                     was last installed with, so that a tool follows its latest version
                     and one that was given a version keeps it. With a script: only
                     that one. A script that has nothing newer to install skips it
  --export <file>    Write to the file a bash script that installs, on another machine,
                     what is installed here the same way: what --upgrade installs again,
                     and what a script keeps besides its arguments (every PHP, Node or
                     Java version and the default one, their saved packages, volumes,
                     post-install scripts and php.ini, the Node versions of nvm). With a
                     script: only that one. Run it there with: bash <file>. It has the
                     arguments and files of the installs: it is written for you alone
  --dont-run         Do not execute the script after ensuring it is downloaded
  --keep-args        Do not keep the arguments of this run as the ones --upgrade installs
                     again: the ones of the install before stay. For an install on the
                     side, such as a version a project asks for (php, node, java)
  --list             List all available scripts from shellscript.download, with the
                     version of the ones installed on this machine
  --installed        List only the scripts installed on this machine, and where: the
                     user's alone, or on the system, for every user
  --outdated         List the scripts on this machine that have a newer version published:
                     what --update would download. Downloads nothing else
  --completion       Write the bash completion of load.sh into ~/.shellscript/shellrc/: it
                     completes every script published, and its options after --
  --changelog        Show the changelog of a script: what each of its versions changed
  --version          Show the version of this loader
  --developer <path> Use a local directory instead of downloading (for development)
  -h, --help         Show this help message

Arguments:
  <script>      The script name (without .sh) to fetch from shellscript.download
  @<version>    That version of the script (see --changelog), which stays: --update
                and --upgrade keep it. The script without @ follows the latest again.
                The loader too: 'load.sh --dont-run load@<version>'
  [args...]     Optional arguments to pass through to the downloaded script

Signatures:
  What is downloaded from shellscript.download is used only when it is signed by the
  key of packages.byjg.com/byjg.gpg. Checking that needs gpgv (apt install gpgv,
  dnf install gnupg2, apk add gpgv).

Environment:
  GITHUB_TOKEN  Sent to the GitHub API, where the scripts look up the latest version of
                a tool. Without it GitHub answers 60 requests an hour per address.
```

[Script page](https://shellscript.download/scripts/load) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/load.sh) · [Changelog](https://shellscript.download/scripts/load.changelog.txt)

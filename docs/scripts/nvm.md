---
# Auto-generated from public/scripts/nvm.sh — Do not edit.
description: "Install Node Version Manager (NVM) and set up a shell init snippet"
---

# nvm

Install Node Version Manager (NVM) and set up a shell init snippet

```bash
load.sh nvm
```

## Usage

```text
load.sh nvm -- [options]

Installs NVM and writes a shell init snippet under $HOME/.shellscript/shellrc/nvm-init.sh.

Options:
  -h, --help    Show this help and exit
  --auto-use    In an interactive shell, run "nvm use" on entering a folder whose
                .nvmrc (in it or above it) asks for another Node, and go back to
                the default Node on leaving it. When that version is not installed,
                it shows the "nvm install" command and asks whether to run it.
                Kept while the last install had it: install again without it to
                turn it off. SHELLSCRIPT_AUTO_VERSION=0 turns it off for a shell.
  --dry-run     Print actions without executing them
  --manifest    Print installation manifest and exit
  --export      Print what installs again, on another machine, NVM with the arguments
                of the last install, the Node versions installed with it and its
                aliases (default): what 'load.sh --export' writes

Examples:
  load.sh nvm
  load.sh nvm -- --auto-use
  load.sh nvm -- --dry-run
```

[Script page](https://shellscript.download/scripts/nvm) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/nvm.sh) · [Changelog](https://shellscript.download/scripts/nvm.changelog.txt)

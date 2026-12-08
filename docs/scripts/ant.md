---
# Auto-generated from public/scripts/ant.sh — Do not edit.
description: "Download and install Apache Ant"
---

# ant

Download and install Apache Ant

```bash
load.sh ant
```

## Usage

```text
load.sh ant -- [options]

Downloads and installs Apache Ant binary distribution.

Options:
  -h, --help           Show this help and exit
  --version <version>  Ant version to install (default: latest)
  --force              Re-download even if already installed
  --dry-run            Print actions without executing them
  --manifest           Print installation manifest and exit

Examples:
  load.sh ant
  load.sh ant -- --version 1.10.15
  load.sh ant -- --dry-run
```

[Script page](https://shellscript.download/scripts/ant) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/ant.sh) · [Changelog](https://shellscript.download/scripts/ant.changelog.txt)

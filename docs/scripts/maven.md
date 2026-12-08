---
# Auto-generated from public/scripts/maven.sh — Do not edit.
description: "Download and install Apache Maven"
---

# maven

Download and install Apache Maven

```bash
load.sh maven
```

## Usage

```text
load.sh maven -- [options]

Downloads and installs Apache Maven binary distribution.

Options:
  -h, --help           Show this help and exit
  --version <version>  Maven version to install (default: latest)
  --force              Re-download even if already installed
  --dry-run            Print actions without executing them
  --manifest           Print installation manifest and exit

Examples:
  load.sh maven
  load.sh maven -- --version 3.8.8
  load.sh maven -- --dry-run
```

[Script page](https://shellscript.download/scripts/maven) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/maven.sh) · [Changelog](https://shellscript.download/scripts/maven.changelog.txt)

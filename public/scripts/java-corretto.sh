#!/usr/bin/env bash
# java-corretto.sh: Download and install Amazon Corretto OpenJDK

set -euo pipefail


print_usage() {
  cat <<'USAGE'
load.sh java-corretto -- [options]

Downloads and installs Amazon Corretto OpenJDK binary distribution for x86_64 and aarch64 Linux.

The installed version becomes the active Java, whatever its vendor:
$HOME/.shellscript/java/current points at it and JAVA_HOME follows. Run the installer
again with another --version to switch. To use another installed version in the
current shell only: java-use <vendor> <version>, e.g. java-use temurin 17.

java, javac and the other commands of the JDK pick the Java of the project in the
current folder: they look there, then in each folder above it, for the first of
.java-version (17), pom.xml (maven.compiler.release, maven.compiler.source,
java.version or release) or build.gradle(.kts) (toolchain languageVersion,
jvmToolchain or sourceCompatibility). With that major version installed, of any
vendor, they run it; otherwise they say how to install it and, on a terminal, ask
whether to install it now (without a terminal they only say so, and fail). Outside a
project they run the active Java. java-use, or a JAVA_HOME set to another Java, wins.
SHELLSCRIPT_AUTO_VERSION=0 turns the detection off.

Options:
  -h, --help           Show this help and exit
  --version <version>  Java major version to install (default: 21)
                       LTS versions: 8, 11, 17, 21, 25
                       Non-LTS versions require confirmation (or --yes)
  --yes, -y            Skip confirmation for non-LTS versions
  --force              Re-download even if already installed
  --keep-default       Install without making it the active Java (the shims pass it
                       when they install the Java a project asks for)
  --dry-run            Print actions without executing them
  --manifest [--version <version>]
                       Print installation manifest and exit
                       Without --version: removes all versions (default)
                       With --version: removes only specific version

Examples:
  load.sh java-corretto
  load.sh java-corretto -- --version 17
  load.sh java-corretto -- --version 14 --yes
  load.sh java-corretto -- --dry-run
  load.sh java-corretto -- --manifest --version 21
USAGE
}

# Code shared with the other java-<vendor> installers.
# load.sh downloads it with this script, from the name in the line below; a loader
# older than that leaves it missing.
SHARED_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/java-install.sh"
if [[ ! -f "$SHARED_LIB" ]]; then
  echo "Error: lib/java-install.sh, which this script needs, is missing: run 'load.sh --update'" >&2
  exit 3
fi
# shellcheck source=lib/java-install.sh
source "$SHARED_LIB"

JAVA_VENDOR="corretto"
JAVA_LABEL="Amazon Corretto Java"
JAVA_LTS_VERSIONS="8 11 17 21 25"

java_download_url() {
  echo "https://corretto.aws/downloads/latest/amazon-corretto-${JAVA_VERSION}-${JAVA_ARCH}-linux-jdk.tar.gz"
}

java_install "$@"

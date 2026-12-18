#!/usr/bin/env bash
# java-temurin.sh: Download and install Eclipse Temurin Java (OpenJDK)

set -euo pipefail
# The shims install a version a project asks for with 'load.sh --keep-args'
REQUIRES_LOADER=2


print_usage() {
  cat <<'USAGE'
load.sh java-temurin -- [options]

Downloads and installs Eclipse Temurin (Adoptium) OpenJDK binary distribution for x86_64 and aarch64 Linux.
Uses the Adoptium API to resolve the latest patch release for the requested major version.

The installed version becomes the active Java, whatever its vendor:
$HOME/.shellscript/java/current points at it and JAVA_HOME follows. Run the installer
again with another --version to switch. To use another installed version in the
current shell only: java-use <vendor> <version>, e.g. java-use temurin 17.

java, javac and the other commands of a JDK run the Java of the current folder: the
major version of a .java-version (17) there or in a folder above it, of any installed
vendor. Not installed, they say how to install it and, on a terminal, ask whether to
install it now. SHELLSCRIPT_AUTO_VERSION=0 turns the detection off.

Options:
  -h, --help           Show this help and exit
  --version <version>  Java major version to install (default: 21)
                       LTS versions: 8, 11, 17, 21, 25
                       Non-LTS versions require confirmation (or --yes)
  --yes, -y            Skip confirmation for non-LTS versions
  --force              Re-download even if already installed
  --keep-default       Install without making it the active Java (as the shims do
                       when they install the Java of a folder)
  --dry-run            Print actions without executing them
  --manifest [--version <version>]
                       Print installation manifest and exit
                       Without --version: removes all versions (default)
                       With --version: removes only specific version
  --export             Print what installs again, on another machine, the versions
                       installed here and which one is the active Java: what
                       'load.sh --export' writes

Examples:
  load.sh java-temurin
  load.sh java-temurin -- --version 17
  load.sh java-temurin -- --version 14 --yes
  load.sh java-temurin -- --dry-run
  load.sh java-temurin -- --manifest --version 17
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

# The shims java, javac..., shared with the other tools that have versions
SHARED_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/version-shim.sh"
if [[ ! -f "$SHARED_LIB" ]]; then
  echo "Error: lib/version-shim.sh, which this script needs, is missing: run 'load.sh --update'" >&2
  exit 3
fi
# shellcheck source=lib/version-shim.sh
source "$SHARED_LIB"

JAVA_VENDOR="temurin"
JAVA_LABEL="Eclipse Temurin Java"
JAVA_LTS_VERSIONS="8 11 17 21 25"

# Resolve the latest patch release of the major version through the Adoptium API
java_download_url() {
  local api="https://api.adoptium.net/v3/assets/latest/${JAVA_VERSION}/hotspot?architecture=${JAVA_ARCH}&image_type=jdk&os=linux&vendor=eclipse"
  # A loader older than require_script cannot install jq: it has to be there already
  if declare -F require_script >/dev/null; then require_script jq; else require_cmd jq; fi
  # A dry run does not install jq: without it, say where the link would come from
  if [[ "${DRY_RUN:-0}" == "1" ]] && ! command -v jq >/dev/null 2>&1; then
    echo "the link that ${api} gives"
    return
  fi
  local url
  url=$(fetch "$api" | jq -r '.[0].binary.package.link // empty') || true

  # Hardcoded fallback for EOL versions not available via Adoptium (hosted under AdoptOpenJDK, x64 only)
  if [[ -z "$url" && "$JAVA_ARCH" == "x64" ]]; then
    case "$JAVA_VERSION" in
      14) url="https://github.com/AdoptOpenJDK/openjdk14-binaries/releases/download/jdk-14.0.2%2B12/OpenJDK14U-jdk_x64_linux_hotspot_14.0.2_12.tar.gz" ;;
    esac
  fi

  if [[ -z "$url" ]]; then
    err "This version may not be available on Adoptium. Check https://adoptium.net"
  fi
  echo "$url"
}

java_install "$@"

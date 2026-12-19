#!/usr/bin/env bash
# ventoy.sh: Download and install Ventoy, to make a bootable USB drive that boots ISO files copied to it

set -euo pipefail
IFS=$'\n\t'

print_usage() {
  cat <<'USAGE'
load.sh ventoy -- [options]

Downloads Ventoy from its GitHub releases, checks it against the release's sha256.txt,
and installs the commands:
  ventoy       Ventoy2Disk.sh: install or update Ventoy on a drive
  ventoy-gui   the graphical installer
  ventoy-web   the installer in the browser (http://127.0.0.1:24680)

Installing Ventoy on a drive ERASES it. Ventoy needs root, and sudo does not look in
~/.shellscript/bin: call the command by its path.
  lsblk -o NAME,SIZE,MODEL,TRAN,MOUNTPOINT        find the USB drive, e.g. /dev/sdX
  sudo umount /dev/sdX?*                          unmount it (do not "Eject" it)
  sudo ~/.shellscript/bin/ventoy -i /dev/sdX      install Ventoy on it
  sudo ~/.shellscript/bin/ventoy -u /dev/sdX      update Ventoy, keeping the ISO files
Then copy .iso files to its "Ventoy" partition. A drive that lsblk shows with size 0B
was ejected: unplug it and plug it again.

Options:
  -h, --help           Show this help and exit
  --version <version>  Ventoy version to install (default: latest)
  --force              Re-download even if already installed
  --dry-run            Print actions without executing them
  --manifest           Print installation manifest and exit

Examples:
  load.sh ventoy
  load.sh ventoy -- --version 1.1.18
  load.sh ventoy -- --dry-run
USAGE
}

print_manifest() {
  cat <<'MANIFEST'
BIN_FILES=ventoy ventoy-gui ventoy-web
FOLDERS=$HOME/.shellscript/ventoy
SHELLRC_FILE=
MANIFEST
}

# Parse flags
DRY_RUN=0
VENTOY_VERSION=""
FORCE=0

while [[ ${1-} ]]; do
  case "$1" in
    -h|--help) print_usage; exit 0 ;;
    --manifest) print_manifest; exit 0 ;;
    --dry-run) DRY_RUN=1 ;;
    --force) FORCE=1 ;;
    --version)
      shift || { err "--version requires a value"; exit 2; }
      VENTOY_VERSION="${1#v}"
      ;;
    *) err "Unknown option: $1"; print_usage; exit 2 ;;
  esac
  shift || true
done

# Preconditions
require_downloader
require_cmd tar
require_cmd sha256sum

# The package has the tools of every architecture; only the GUI is one file for each
case "$(uname -m)" in
  x86_64|amd64)  GUI_ARCH="x86_64" ;;
  aarch64|arm64) GUI_ARCH="aarch64" ;;
  i?86)          GUI_ARCH="i386" ;;
  mips64*)       GUI_ARCH="mips64el" ;;
  *) err "Unsupported architecture: $(uname -m) (supported: x86_64, aarch64, i386, mips64el)"; exit 1 ;;
esac

# Resolve latest version if not specified
if [[ -z "$VENTOY_VERSION" ]]; then
  # A loader older than github_latest_tag does not have it: the GitHub API answers
  if declare -F github_latest_tag >/dev/null; then
    VENTOY_VERSION=$(github_latest_tag ventoy/Ventoy) || true
  else
    VENTOY_VERSION=$(fetch https://api.github.com/repos/ventoy/Ventoy/releases/latest | grep '"tag_name"' | sed 's/.*"tag_name": *"\(.*\)".*/\1/') || true
  fi
  VENTOY_VERSION="${VENTOY_VERSION#v}"
  if [[ -z "$VENTOY_VERSION" ]]; then
    err "Could not find the latest Ventoy version. Pass it with --version."
    exit 1
  fi
  log "Latest Ventoy version: ${VENTOY_VERSION}"
fi

# Configuration
VENTOY_HOME="${SHELLSCRIPT_HOME}/ventoy"
INSTALL_DIR="${VENTOY_HOME}/${VENTOY_VERSION}"
ARCHIVE="ventoy-${VENTOY_VERSION}-linux.tar.gz"
RELEASE_URL="https://github.com/ventoy/Ventoy/releases/download/v${VENTOY_VERSION}"

log "Installing Ventoy ${VENTOY_VERSION}"

if [[ -x "${INSTALL_DIR}/Ventoy2Disk.sh" && "$FORCE" != "1" ]]; then
  log "Ventoy ${VENTOY_VERSION} is already installed at ${INSTALL_DIR}. Skipping download (use --force to re-download)."
else
  TEMP_DIR=$(mktemp -d)
  # shellcheck disable=SC2064  # expanded now on purpose
  trap "rm -rf '${TEMP_DIR}'" EXIT

  log "Downloading ${RELEASE_URL}/${ARCHIVE}"
  run "download \"${RELEASE_URL}/${ARCHIVE}\" \"${TEMP_DIR}/${ARCHIVE}\"" \
    && run "download \"${RELEASE_URL}/sha256.txt\" \"${TEMP_DIR}/sha256.txt\"" || {
    err "Could not download Ventoy ${VENTOY_VERSION}: check the version."
    exit 1
  }

  if [[ "$DRY_RUN" == "1" ]]; then
    log "[dry-run] Would check ${ARCHIVE} against sha256.txt and install to ${INSTALL_DIR}"
  else
    expected=$(grep " ${ARCHIVE}\$" "${TEMP_DIR}/sha256.txt" | cut -d' ' -f1) || true
    actual=$(sha256sum "${TEMP_DIR}/${ARCHIVE}" | cut -d' ' -f1)
    if [[ -z "$expected" || "$expected" != "$actual" ]]; then
      err "The SHA-256 of ${ARCHIVE} is not the one in the release's sha256.txt: not installed."
      exit 1
    fi
    log "SHA-256 checked: ${actual}"

    tar -xzf "${TEMP_DIR}/${ARCHIVE}" -C "$TEMP_DIR"
    mkdir -p "$VENTOY_HOME"
    rm -rf "$INSTALL_DIR"
    mv "${TEMP_DIR}/ventoy-${VENTOY_VERSION}" "$INSTALL_DIR"
  fi
fi

# Make it the active version. The link is relative, so it holds whatever the home
# directory is called.
run "mkdir -p \"${VENTOY_HOME}\" \"${SHELLSCRIPT_BIN}\""
run "ln -sfn \"${VENTOY_VERSION}\" \"${VENTOY_HOME}/current\""

# The Ventoy scripts look for their tools in the folder they run in. The path is
# written now, not looked up through $HOME when the wrapper runs: under sudo, HOME
# is root's.
write_wrapper() {
  local name="$1" target="$2"
  if [[ "$DRY_RUN" == "1" ]]; then
    log "[dry-run] Writing ${SHELLSCRIPT_BIN}/${name}"
    return
  fi
  cat >"${SHELLSCRIPT_BIN}/${name}" <<WRAP
#!/usr/bin/env bash
cd "${VENTOY_HOME}/current" && exec "./${target}" "\$@"
WRAP
  chmod +x "${SHELLSCRIPT_BIN}/${name}"
}
write_wrapper ventoy Ventoy2Disk.sh
write_wrapper ventoy-gui "VentoyGUI.${GUI_ARCH}"
write_wrapper ventoy-web VentoyWeb.sh

log "Done. Ventoy ${VENTOY_VERSION} installed to ${INSTALL_DIR}"
log "Run it as root, by its path: sudo ${SHELLSCRIPT_BIN}/ventoy -i /dev/sdX (this ERASES /dev/sdX)"

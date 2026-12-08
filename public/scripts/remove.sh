#!/usr/bin/env bash
# remove.sh: Remove installed tools from shellscript.download

set -euo pipefail


print_usage() {
  cat <<'USAGE'
load.sh remove -- [--purge] [--force] [--dry-run] <script-name>

Removes installed tools from shellscript.download.

What a script installed on the system (packages, repositories, services) is there for
every user of the machine: a user's remove takes out only what is the user's own.
Root takes out the rest, for everyone, with --force.

Options:
  --purge       Also remove tool folders (binaries/downloads)
  --force       As root: also remove what the script installed on the system
  --dry-run     Print actions without executing them
  -h, --help    Show this help and exit

Arguments:
  <script-name> Name of the script/tool to remove (e.g., maven, nvm)

Examples:
  load.sh remove -- maven
  load.sh remove -- --purge maven
  load.sh remove -- --dry-run --purge nvm
  sudo ~/.shellscript/bin/load.sh remove -- podman --force
USAGE
}

# Parse flags
DRY_RUN=0
PURGE=0
FORCE=0
SCRIPT_NAME=""

while [[ ${1-} ]]; do
  case "$1" in
    -h|--help) print_usage; exit 0 ;;
    --dry-run) DRY_RUN=1 ;;
    --purge) PURGE=1 ;;
    --force) FORCE=1 ;;
    -*)
      err "Unknown option: $1"
      print_usage
      exit 2
      ;;
    *)
      if [[ -n "$SCRIPT_NAME" ]]; then
        err "Multiple script names provided: $SCRIPT_NAME and $1"
        print_usage
        exit 2
      fi
      SCRIPT_NAME="$1"
      ;;
  esac
  shift || true
done

if [[ -z "$SCRIPT_NAME" ]]; then
  err "Missing required argument: <script-name>"
  print_usage
  exit 2
fi

if [[ "$FORCE" == "1" && "$(id -u)" != "0" ]]; then
  err "--force removes what ${SCRIPT_NAME} installed on the system, for every user: only root does it."
  err "Run: sudo ${SHELLSCRIPT_LOADER:-load.sh} remove -- ${SCRIPT_NAME} --force"
  exit 2
fi

# Standard directories
BASE_DIR="${SHELLSCRIPT_HOME}"
BIN_DIR="$BASE_DIR/bin"
DOWNLOADS_DIR="$BASE_DIR/downloads"
SCRIPT_PATH="$DOWNLOADS_DIR/${SCRIPT_NAME}.sh"
# A script that changes the system is there once for every user (load.sh)
SYSTEM_SCRIPT_PATH="${SHELLSCRIPT_SYSTEM_HOME:-/var/lib/shellscript}/scripts/${SCRIPT_NAME}.sh"
[[ ! -f "$SYSTEM_SCRIPT_PATH" ]] || SCRIPT_PATH="$SYSTEM_SCRIPT_PATH"

# With 'load.sh --developer <path>' the script is the local one, as it was to install
if [[ -n "${SHELLSCRIPT_DEVELOPER_PATH:-}" ]]; then
  SCRIPT_PATH="${SHELLSCRIPT_DEVELOPER_PATH}/${SCRIPT_NAME}.sh"
  if [[ ! -f "$SCRIPT_PATH" ]]; then
    err "Developer script not found: $SCRIPT_PATH"
    exit 3
  fi
fi

# Ensure the script is downloaded
if [[ ! -f "$SCRIPT_PATH" ]]; then
  log "Script not found in cache, downloading..."
  if [[ "$DRY_RUN" == "1" ]]; then
    log "[dry-run] Would download ${SCRIPT_NAME}.sh"
  else
    # Use load.sh if available, otherwise download directly
    if command -v load.sh >/dev/null 2>&1; then
      load.sh --dont-run "$SCRIPT_NAME" >/dev/null 2>&1 || {
        err "Failed to download script using load.sh"
        exit 3
      }
      [[ ! -f "$SYSTEM_SCRIPT_PATH" ]] || SCRIPT_PATH="$SYSTEM_SCRIPT_PATH"
    else
      # Download directly
      mkdir -p "$DOWNLOADS_DIR"
      URL="https://shellscript.download/scripts/${SCRIPT_NAME}.sh"
      if ! download "$URL" "$SCRIPT_PATH"; then
        err "Failed to download $URL"
        exit 3
      fi
      chmod +x "$SCRIPT_PATH"
    fi
  fi
fi

# Get the manifest from the script
log "Getting installation manifest from ${SCRIPT_NAME}.sh"

if [[ "$DRY_RUN" == "1" ]]; then
  log "[dry-run] Would execute: $SCRIPT_PATH --manifest"
  # For dry-run, create dummy values
  BIN_FILES=""
  FOLDERS=""
  SHELLRC_FILE=""
  UNINSTALL_CMD=""
else
  # Execute the script with --manifest and parse the output
  MANIFEST_OUTPUT=$("$SCRIPT_PATH" --manifest 2>/dev/null || true)

  if [[ -z "$MANIFEST_OUTPUT" ]]; then
    err "Script $SCRIPT_NAME does not support --manifest flag"
    err "Please update the script to include manifest information"
    exit 4
  fi

  # Parse manifest output
  BIN_FILES=$(echo "$MANIFEST_OUTPUT" | grep "^BIN_FILES=" | cut -d= -f2- || true)
  FOLDERS=$(echo "$MANIFEST_OUTPUT" | grep "^FOLDERS=" | cut -d= -f2- || true)
  SHELLRC_FILE=$(echo "$MANIFEST_OUTPUT" | grep "^SHELLRC_FILE=" | cut -d= -f2- || true)
  UNINSTALL_CMD=$(echo "$MANIFEST_OUTPUT" | grep "^UNINSTALL_CMD=" | cut -d= -f2- || true)

  # Expand variables in the manifest
  eval "BIN_FILES=\"$BIN_FILES\""
  eval "FOLDERS=\"$FOLDERS\""
  eval "SHELLRC_FILE=\"$SHELLRC_FILE\""

  # The uninstall hook must be a single subcommand word, e.g. UNINSTALL_CMD=uninstall
  if [[ -n "$UNINSTALL_CMD" && ! "$UNINSTALL_CMD" =~ ^[a-z][a-z-]*$ ]]; then
    err "Ignoring invalid UNINSTALL_CMD in manifest: $UNINSTALL_CMD"
    UNINSTALL_CMD=""
  fi
fi

# Track if anything was removed
REMOVED_SOMETHING=0

# Run the script's own uninstall hook first (e.g. remove system packages it installed)
if [[ -n "$UNINSTALL_CMD" ]]; then
  log "Running uninstall hook: ${SCRIPT_NAME}.sh ${UNINSTALL_CMD}"
  # The hook reads it to take out the system half too (system_release)
  run "SHELLSCRIPT_FORCE=${FORCE} \"$SCRIPT_PATH\" ${UNINSTALL_CMD}"
  REMOVED_SOMETHING=1
fi

# Remove bin files (always)
if [[ -n "$BIN_FILES" ]]; then
  for bin_file in $BIN_FILES; do
    bin_path="$BIN_DIR/$bin_file"
    if [[ -f "$bin_path" ]] || [[ "$DRY_RUN" == "1" ]]; then
      log "Removing binary wrapper: $bin_path"
      run "rm -f \"$bin_path\""
      REMOVED_SOMETHING=1
    fi
  done
else
  log "No binary files to remove"
fi

# Remove shell rc file (always)
if [[ -n "$SHELLRC_FILE" ]]; then
  if [[ -f "$SHELLRC_FILE" ]] || [[ "$DRY_RUN" == "1" ]]; then
    log "Removing shell rc file: $SHELLRC_FILE"
    run "rm -f \"$SHELLRC_FILE\""
    REMOVED_SOMETHING=1
  else
    log "Shell rc file not found: $SHELLRC_FILE (skipping)"
  fi
fi

# Remove folders (only with --purge)
if [[ "$PURGE" == "1" ]]; then
  # What 'load.sh --upgrade' would install it again with: the arguments, and the version
  # it is pinned at (<script>@<version>)
  run "rm -f \"$BASE_DIR/downloads/${SCRIPT_NAME}.args\" \"$BASE_DIR/downloads/${SCRIPT_NAME}.pin\""
  if [[ -n "$FOLDERS" ]]; then
    for folder in $FOLDERS; do
      if [[ -d "$folder" ]] || [[ "$DRY_RUN" == "1" ]]; then
        log "Removing folder: $folder"
        run "rm -rf \"$folder\""
        REMOVED_SOMETHING=1
      else
        log "Folder not found: $folder (skipping)"
      fi
    done
  else
    log "No folders to remove"
  fi
fi

# Final message
if [[ "$REMOVED_SOMETHING" == "1" ]] || [[ "$DRY_RUN" == "1" ]]; then
  log "Done. ${SCRIPT_NAME} has been unloaded."
  if [[ "$PURGE" == "0" ]]; then
    log "Tip: Use --purge to also remove tool folders"
  else
    log "All traces of ${SCRIPT_NAME} have been removed."
  fi
  log "Restart your shell or run: source ~/.bashrc"
else
  log "Nothing to remove for ${SCRIPT_NAME}"
fi
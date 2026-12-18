#!/usr/bin/env bash
# java-install.sh: code shared by the java-<vendor>.sh installers. Sourced, never run.
#
# The installer defines print_usage, sets
#   JAVA_VENDOR        "temurin" installs to $HOME/.shellscript/java-temurin/<version>
#                      and points $HOME/.shellscript/java/current at it
#   JAVA_LABEL         name used in the messages ("Eclipse Temurin Java")
#   JAVA_LTS_VERSIONS  versions installed without asking ("8 11 17 21 25")
#   JAVA_DEFAULT_VERSION  optional: the version installed without --version (21)
#   JAVA_NON_LTS_NOTE  optional extra line of the non-LTS warning
# defines
#   java_download_url  prints the archive URL for JAVA_VERSION and JAVA_ARCH (x64 or
#                      aarch64), or nothing when there is none
# and calls: java_install "$@", after it sourced lib/version-shim.sh too

java_print_manifest() {
  local version="/$1"

  if [[ "$version" == "/all" ]]; then
    version=""
  fi

  local folders="\$HOME/.shellscript/java-${JAVA_VENDOR}${version}"
  local shellrc=""

  # The active Java (java/current and java-init.sh) is shared by every vendor, so it
  # is listed only when it points into what this manifest covers.
  local current
  current="$(readlink "${SHELLSCRIPT_HOME}/java/current" 2>/dev/null || true)"
  if [[ "${current}/" == "../java-${JAVA_VENDOR}${version}/"* ]]; then
    folders+=" \$HOME/.shellscript/java"
    shellrc="\$HOME/.shellscript/shellrc/java-init.sh"
  fi

  cat <<MANIFEST
FOLDERS=${folders}
SHELLRC_FILE=${shellrc}
MANIFEST
}

# java_export: what installs again, on another machine, the versions of this vendor
# installed here (load.sh --export). The active Java (java/current) goes last and without
# --keep-default, so it is the active one there too, whichever vendor goes first; the
# others with --keep-default. The arguments of the last install are kept as they were, with
# --keep-default when that version is not the active Java.
java_export() {
  local name="java-${JAVA_VENDOR}" dir version current saved_version i
  local -a saved=()

  mapfile -t saved < <(saved_args "$name")
  saved_version="${JAVA_DEFAULT_VERSION:-21}"
  for ((i = 0; i < ${#saved[@]}; i++)); do
    if [[ "${saved[i]}" == "--version" ]]; then saved_version="${saved[i + 1]-}"; fi
  done
  current="$(readlink "${SHELLSCRIPT_HOME}/java/current" 2>/dev/null || true)"
  case "$current" in
    "../${name}/"*) current="${current#"../${name}/"}" ;;
    *) current="" ;;
  esac

  for dir in "${SHELLSCRIPT_HOME}/${name}"/*/; do
    version="$(basename "$dir")"
    [[ -x "${dir}bin/java" && "$version" != "$current" ]] || continue
    if [[ "$version" != "$saved_version" ]]; then
      export_load --keep-args -- --version "$version" --keep-default --yes
    elif [[ " ${saved[*]-} " == *" --keep-default "* ]]; then
      export_load -- "${saved[@]}"
    else
      export_load -- ${saved[@]+"${saved[@]}"} --keep-default
    fi
  done

  [[ -n "$current" ]] || return 0
  if [[ "$current" == "$saved_version" ]]; then
    export_load -- ${saved[@]+"${saved[@]}"}
    if [[ " ${saved[*]-} " != *" --keep-default "* ]]; then return 0; fi
  fi
  export_load --keep-args -- --version "$current" --yes
}

java_install() {
  local name="java-${JAVA_VENDOR}"

  # Parse flags
  DRY_RUN=0
  JAVA_VERSION="${JAVA_DEFAULT_VERSION:-21}"
  local manifest_mode=0 manifest_version="all" yes=0 force=0 keep_default=0

  while [[ ${1-} ]]; do
    case "$1" in
      -h|--help) print_usage; exit 0 ;;
      --manifest) manifest_mode=1 ;;
      --export) java_export; exit 0 ;;
      --dry-run) DRY_RUN=1 ;;
      -y|--yes) yes=1 ;;
      --force) force=1 ;;
      --keep-default) keep_default=1 ;;
      --version)
        shift || { err "--version requires a value"; exit 2; }
        JAVA_VERSION="$1"
        if [[ "$manifest_mode" == "1" ]]; then
          manifest_version="$1"
        fi
        ;;
      *) err "Unknown option: $1"; print_usage; exit 2 ;;
    esac
    shift || true
  done

  # Handle manifest mode
  if [[ "$manifest_mode" == "1" ]]; then
    java_print_manifest "$manifest_version"
    exit 0
  fi

  # Warn for non-LTS versions
  if ! echo " $JAVA_LTS_VERSIONS " | grep -q " $JAVA_VERSION "; then
    if [[ "$yes" == "1" ]]; then
      log "WARNING: Java ${JAVA_VERSION} is not an LTS version (--yes passed, skipping confirmation)."
    else
      log "WARNING: Java ${JAVA_VERSION} is not an LTS version and may be EOL or unsupported."
      if [[ -n "${JAVA_NON_LTS_NOTE:-}" ]]; then
        log "$JAVA_NON_LTS_NOTE"
      fi
      printf "[%s.sh] Are you sure you want to install it? [y/N] " "$name"
      local confirm
      read -r confirm
      if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
        log "Aborted."
        exit 0
      fi
    fi
  fi

  # Preconditions
  require_downloader
  require_cmd tar

  # Detect CPU architecture
  case "$(uname -m)" in
    x86_64|amd64)  JAVA_ARCH="x64" ;;
    aarch64|arm64) JAVA_ARCH="aarch64" ;;
    *) err "Unsupported architecture: $(uname -m) (supported: x86_64, aarch64)"; exit 1 ;;
  esac

  # Configuration
  local home_base="${SHELLSCRIPT_HOME}/${name}"
  local install_dir="${home_base}/${JAVA_VERSION}"
  local current_link="${SHELLSCRIPT_HOME}/java/current"
  local shellrc_file="${SHELLSCRIPT_SHELLRC}/java-init.sh"
  # A folder of its own, that goes away: a fixed name in /tmp would be the same for two
  # runs, or two users, at once
  local temp_dir temp_archive
  temp_dir="$(mktemp -d)"
  temp_archive="${temp_dir}/${name}.tar.gz"

  # shellcheck disable=SC2064  # expanded now on purpose: temp_dir is local
  trap "rm -rf '${temp_dir}'" EXIT

  log "Installing ${JAVA_LABEL} ${JAVA_VERSION}"

  if [[ -d "$install_dir" && "$force" != "1" ]]; then
    log "Java ${JAVA_VERSION} is already installed at ${install_dir}. Skipping download (use --force to re-download)."
  else
    local download_url
    download_url="$(java_download_url)" || true
    if [[ -z "$download_url" ]]; then
      err "Could not resolve download URL for ${JAVA_LABEL} ${JAVA_VERSION}."
      exit 1
    fi

    # Download Java
    log "Downloading Java from ${download_url}"
    run "download \"${download_url}\" \"${temp_archive}\""

    # Extract Java
    log "Extracting Java to ${install_dir}"
    run "mkdir -p \"${home_base}\""

    if [[ "$DRY_RUN" != "1" ]]; then
      # The archive holds one directory whose name changes with every release
      local temp_extract_dir extracted_dir
      temp_extract_dir=$(mktemp -d)
      tar -xzf "${temp_archive}" -C "${temp_extract_dir}"
      extracted_dir=$(ls -1 "${temp_extract_dir}" | head -1)

      if [[ -z "$extracted_dir" ]]; then
        err "Failed to find extracted JDK directory"
        rm -rf "${temp_extract_dir}"
        exit 1
      fi

      rm -rf "${install_dir}"
      mv "${temp_extract_dir}/${extracted_dir}" "${install_dir}"
      rm -rf "${temp_extract_dir}"
      log "Extracted to ${install_dir}"
    else
      log "[dry-run] Would extract to ${install_dir}"
    fi
  fi

  # Make it the active Java (not with --keep-default, when there is one). java/current is
  # one link shared by every vendor, and relative, so it holds whatever the home
  # directory is called.
  if [[ "$keep_default" == "1" && -e "${current_link}" ]]; then
    log "Keeping ${current_link} as it is (--keep-default)"
  else
    log "Pointing ${current_link} at ${JAVA_LABEL} ${JAVA_VERSION}"
    run "mkdir -p \"$(dirname "${current_link}")\""
    run "ln -sfn \"../${name}/${JAVA_VERSION}\" \"${current_link}\""
  fi

  # The shims java, javac..., which run the Java of the current folder (.java-version)
  log "Writing the shims to ${SHELLSCRIPT_HOME}/java/shims"
  [[ "$DRY_RUN" == "1" ]] || java_write_shims

  # Write shell init snippet. It names the link, never a version, so switching
  # reaches the shells that are already open.
  log "Writing environment variables to ${shellrc_file}"
  run "mkdir -p \"${SHELLSCRIPT_SHELLRC}\""
  if [[ "$DRY_RUN" != "1" ]]; then
    cat >"${shellrc_file}" <<'WRAP'
export JAVA_HOME="$HOME/.shellscript/java/current"
export JDK_HOME="$HOME/.shellscript/java/current"
# The shims first: they run the Java of the current folder (.java-version)
export PATH="$HOME/.shellscript/java/shims:$HOME/.shellscript/java/current/bin:$PATH"

# java-use <vendor> <version>: use another installed Java in this shell only, whatever
# the folder asks for
java-use() {
  local home="$HOME/.shellscript/java-${1-}/${2-}"
  if [ $# -ne 2 ] || [ ! -x "$home/bin/java" ]; then
    echo "Usage: java-use <vendor> <version>, with one of the installed:" >&2
    (cd "$HOME/.shellscript" && ls -d java-*/*/ 2>/dev/null | sed 's|^java-||; s|/$||; s|/| |') >&2
    return 1
  fi
  export JAVA_HOME="$home" JDK_HOME="$home"
  export PATH="$home/bin:$PATH"
}
WRAP
  else
    log "[dry-run] Would write to ${shellrc_file}"
  fi

  # The snippets written before java/current existed name a version, and would
  # override the link.
  local vendor
  for vendor in temurin corretto oracle; do
    run "rm -f \"${SHELLSCRIPT_SHELLRC}/java-${vendor}-init.sh\""
  done

  log "Done. ${JAVA_LABEL} ${JAVA_VERSION} installed to ${install_dir} and set as the active Java"
  log "Source ${shellrc_file} from your shell rc for JAVA_HOME environment variable"
}

# --- The shims: java, javac... (lib/version-shim.sh) ------------------------------
# Each runs that command of the Java of the major version .java-version names (17, 1.8,
# temurin-17.0.2), of the vendor of java/current first; or else of java/current. The
# commands of every installed JDK have one, in java/shims, ahead of java/current/bin on
# the PATH. java-use puts its Java ahead of them.

# vs_version <text>: the major version: 17.0.2 -> 17, 1.8 -> 8, temurin-17 -> 17
vs_version() {
  local version="${1##*[!0-9.]}"
  [[ "$version" != 1.* ]] || version="${version#1.}"
  printf '%s\n' "${version%%.*}"
}

# vs_java_vendor: the vendor of java/current (java-temurin), or java-temurin
vs_java_vendor() {
  local current
  current="$(readlink "$VS_HOME/java/current" 2>/dev/null || true)"
  current="${current#../}"
  current="${current%%/*}"
  printf '%s\n' "${current:-java-temurin}"
}

# vs_exe <cmd> <major>: <cmd> of an installed Java of that version
vs_exe() {
  local dir
  for dir in "$VS_HOME/$(vs_java_vendor)" "$VS_HOME"/java-*; do
    [[ -x "$dir/$2/bin/$1" ]] || continue
    printf '%s\n' "$dir/$2/bin/$1"
    return 0
  done
  return 1
}

# vs_default_exe <cmd>: <cmd> of java/current
vs_default_exe() {
  [[ -x "$VS_HOME/java/current/bin/$1" ]] || return 1
  printf '%s\n' "$VS_HOME/java/current/bin/$1"
}

# vs_install_args <major>: load.sh java-temurin -- --version 17 --keep-default
vs_install_args() { printf '%s\n' "$(vs_java_vendor)" -- --version "$1" --keep-default; }

# java_write_shims: the shim, java/shims/.shim, and a link to it for each command of the
# installed JDKs
# shellcheck disable=SC2034  # the VS_* variables: the shim has them (version_shim_write)
java_write_shims() {
  local shims="${SHELLSCRIPT_HOME:?}/java/shims" file
  VS_LABEL="Java" VS_FILES=".java-version" VS_BIN="${SHELLSCRIPT_HOME}/bin"
  VS_HOME="$SHELLSCRIPT_HOME" VS_HOME_VARS="JAVA_HOME JDK_HOME"
  mkdir -p "$shims"
  version_shim_write "${shims}/.shim"
  for file in "${SHELLSCRIPT_HOME}"/java-*/*/bin/*; do
    if [[ -x "$file" && ! -e "${shims}/${file##*/}" ]]; then ln -s .shim "${shims}/${file##*/}"; fi
  done
}

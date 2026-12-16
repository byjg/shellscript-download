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
# and calls: java_install "$@"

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

  # Make it the active Java (unless --keep-default and there is one). java/current is
  # one link shared by every vendor, and relative, so it holds whatever the home
  # directory is called.
  if [[ "$keep_default" == "1" && -e "${current_link}" ]]; then
    log "Keeping ${current_link} as it is (--keep-default)"
  else
    log "Pointing ${current_link} at ${JAVA_LABEL} ${JAVA_VERSION}"
    run "mkdir -p \"$(dirname "${current_link}")\""
    run "ln -sfn \"../${name}/${JAVA_VERSION}\" \"${current_link}\""
  fi

  # The shims, which pick the Java of the project in the current folder
  log "Writing the java shims to ${SHELLSCRIPT_HOME}/java/shims"
  if [[ "$DRY_RUN" != "1" ]]; then
    java_write_shims
  fi

  # Write shell init snippet. It names the link, never a version, so switching
  # reaches the shells that are already open.
  log "Writing environment variables to ${shellrc_file}"
  run "mkdir -p \"${SHELLSCRIPT_SHELLRC}\""
  if [[ "$DRY_RUN" != "1" ]]; then
    cat >"${shellrc_file}" <<'WRAP'
export JAVA_HOME="$HOME/.shellscript/java/current"
export JDK_HOME="$HOME/.shellscript/java/current"
# The shims come first: they run the Java of the project in the current folder
export PATH="$HOME/.shellscript/java/shims:$HOME/.shellscript/java/current/bin:$PATH"

# java-use <vendor> <version>: use another installed Java in this shell only, whatever
# the project asks for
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

  if [[ "$keep_default" == "1" ]]; then
    log "Done. ${JAVA_LABEL} ${JAVA_VERSION} installed to ${install_dir}"
  else
    log "Done. ${JAVA_LABEL} ${JAVA_VERSION} installed to ${install_dir} and set as the active Java"
  fi
  log "Source ${shellrc_file} from your shell rc for JAVA_HOME environment variable"
}

# --- The shims: the Java the project asks for -------------------------------------
# java, javac and the other commands of a JDK are shims in $HOME/.shellscript/java/shims,
# ahead of java/current/bin on PATH: each runs the command of the Java the project in
# the current folder (or a folder above it) asks for, or else java/current. A JAVA_HOME
# set to another Java (by hand, or java-use, whose PATH also comes first) wins.
# SHELLSCRIPT_AUTO_VERSION=0 turns the detection off. The jv_* functions are copied
# into the shim (declare -f), which needs nothing else when it runs.

# jv_major <text>: the major version in 17, 1.8, 17.0.2, VERSION_1_8, temurin-21 or
# JavaLanguageVersion.of(21), or nothing
jv_major() {
  local version
  version="$(sed -E 's/VERSION_([0-9]+)_([0-9]+)/\1.\2/; s/VERSION_//' <<<"$1" |
    grep -oE '(^|[^a-zA-Z0-9])[0-9]+(\.[0-9]+)*' | head -n 1 | sed -E 's/^[^0-9]+//')"
  [[ "$version" != 1.* ]] || version="${version#1.}"
  printf '%s\n' "${version%%.*}"
}

# jv_pom <pom.xml> <tag>: the text of the first <tag>, a ${property} in it resolved
jv_pom() {
  local value
  value="$(sed -n "s|.*<$2>[[:space:]]*\([^<[:space:]]*\)[[:space:]]*</$2>.*|\1|p" "$1" | head -n 1)"
  if [[ "$value" =~ ^\$\{(.+)\}$ && "${BASH_REMATCH[1]}" != "$2" ]]; then
    value="$(jv_pom "$1" "${BASH_REMATCH[1]}")"
  fi
  printf '%s\n' "$value"
}

# jv_project <dir>: "<major><tab><file>" of .java-version, pom.xml (maven.compiler.release,
# maven.compiler.source, java.version, release) or build.gradle(.kts) (toolchain
# languageVersion, jvmToolchain, sourceCompatibility)
jv_project() {
  local file="" gradle tag major=""
  if [[ -f "$1/.java-version" ]]; then
    file="$1/.java-version"
    major="$(jv_major "$(sed -n '/[^[:space:]]/{p;q;}' "$file")")"
  fi
  if [[ -z "$major" && -f "$1/pom.xml" ]]; then
    file="$1/pom.xml"
    for tag in maven.compiler.release maven.compiler.source java.version release; do
      major="$(jv_major "$(jv_pom "$file" "$tag")")"
      [[ -z "$major" ]] || break
    done
  fi
  for gradle in "$1/build.gradle.kts" "$1/build.gradle"; do
    [[ -z "$major" && -f "$gradle" ]] || continue
    file="$gradle"
    for tag in languageVersion jvmToolchain sourceCompatibility; do
      major="$(jv_major "$(sed -e 's|//.*||' "$file" | grep -m 1 "$tag" | sed "s/.*${tag}//")")"
      [[ -z "$major" ]] || break
    done
  done
  [[ -n "$major" ]] || return 1
  printf '%s\t%s\n' "$major" "$file"
}

# jv_walk: jv_project of the nearest folder, from the current one up, that has one
jv_walk() {
  local dir="$PWD"
  while :; do
    jv_project "$dir" && return 0
    [[ "$dir" != "/" && -n "$dir" ]] || return 1
    dir="$(dirname "$dir")"
  done
}

# jv_vendor: the vendor of java/current (java-temurin), or nothing
jv_vendor() {
  local current
  # shellcheck disable=SC2153  # JV_HOME is set at the top of the shim
  current="$(readlink "$JV_HOME/java/current" 2>/dev/null || true)"
  current="${current#../}"
  [[ "$current" != java-*/* ]] || printf '%s\n' "${current%%/*}"
}

# jv_select <major>: the home of an installed Java of that major version: the vendor of
# java/current first, the newest of a vendor first
jv_select() {
  local major="$1" dir home best
  for dir in "$JV_HOME/$(jv_vendor)" "$JV_HOME"/java-*/; do
    dir="${dir%/}"
    [[ -d "$dir" && "${dir##*/}" == java-* ]] || continue
    best="$(for home in "$dir"/*/; do
              home="${home%/}"
              if [[ -x "$home/bin/java" && "$(jv_major "${home##*/}")" == "$major" ]]; then echo "${home##*/}"; fi
            done | sort -t. -k1,1nr -k2,2nr -k3,3nr | head -n 1)"
    if [[ -n "$best" ]]; then printf '%s\n' "$dir/$best"; return 0; fi
  done
  return 1
}

# jv_offer_install <major> <file>: says how to install that Java; on a terminal, asks,
# and installs it on yes. Fails when nothing was installed.
jv_offer_install() {
  local vendor answer="" loader="load.sh"
  vendor="$(jv_vendor)"
  vendor="${vendor:-java-temurin}"
  echo "Java: $2 asks for Java $1, which is not installed." >&2
  echo "Install it with: load.sh ${vendor} -- --version $1 --keep-default" >&2
  [[ -t 0 && -t 2 ]] || return 1
  printf 'Install Java %s now? [y/N] ' "$1" >&2
  read -r answer || return 1
  [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]] || return 1
  [[ ! -x "$JV_HOME/bin/load.sh" ]] || loader="$JV_HOME/bin/load.sh"
  "$loader" "$vendor" -- --version "$1" --keep-default >&2
}

# jv_run <command> [arg...]: runs that command of the Java for the current folder
jv_run() {
  local cmd="$1" found major source home="$JV_HOME/java/current"
  shift
  if [[ -n "${JAVA_HOME:-}" && "$JAVA_HOME" != "$home" && -x "$JAVA_HOME/bin/$cmd" ]]; then
    home="$JAVA_HOME"
  elif [[ "${SHELLSCRIPT_AUTO_VERSION:-1}" != 0 ]] && found="$(jv_walk)"; then
    major="${found%%$'\t'*}"
    source="${found#*$'\t'}"
    if ! home="$(jv_select "$major")"; then
      jv_offer_install "$major" "$source" || exit 1
      home="$(jv_select "$major")" || { echo "Java: still no Java ${major} installed." >&2; exit 1; }
    fi
  fi
  if [[ ! -x "$home/bin/$cmd" ]]; then
    echo "Java: ${home} has no ${cmd}." >&2
    exit 127
  fi
  export JAVA_HOME="$home" JDK_HOME="$home"
  exec "$home/bin/$cmd" "$@"
}

# java_write_shims: one shim for every command of the installed JDKs, in java/shims
java_write_shims() {
  local shims="${SHELLSCRIPT_HOME:?}/java/shims" file name
  mkdir -p "$shims"
  {
    cat <<SHIM
#!/usr/bin/env bash
# The java, javac... shims: each runs that command of the Java the project in the
# current folder (or a folder above it) asks for (.java-version, pom.xml,
# build.gradle), or else ${SHELLSCRIPT_HOME}/java/current. Written by the java-<vendor>
# installers: install one again to change it. SHELLSCRIPT_AUTO_VERSION=0 turns the
# detection off.
set -euo pipefail
IFS=\$' \t\n'
SHIM
    printf 'JV_HOME=%q\n' "$SHELLSCRIPT_HOME"
    declare -f jv_major jv_pom jv_project jv_walk jv_vendor jv_select jv_offer_install jv_run
    # shellcheck disable=SC2016  # for the shim
    echo 'jv_run "${0##*/}" "$@"'
  } >"${shims}/.shim"
  chmod +x "${shims}/.shim"
  for file in "${SHELLSCRIPT_HOME}"/java-*/*/bin/*; do
    name="${file##*/}"
    if [[ -x "$file" && ! -e "${shims}/${name}" ]]; then ln -s .shim "${shims}/${name}"; fi
  done
}

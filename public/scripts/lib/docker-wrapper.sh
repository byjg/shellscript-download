# docker-wrapper.sh: code shared by the scripts that create Docker-backed wrappers
# (php-docker, node-docker). It is not a script to run: they source it, after
# load.sh downloaded it next to them.
#
# What is shared: the --add/--volume/--env/--postinstall/--no-postinstall/--skip
# options, the files they are saved to, the steps that apply them to the image,
# the code the wrappers run to mount the volumes and forward the environment, the
# manifest "load.sh remove" uses, and the shims (php, node...) that run the version
# the project in the current folder asks for.

DOCKER_PACKAGES=""
DOCKER_VOLUMES=""
DOCKER_ENV_NAMES=""
DOCKER_POSTINSTALL=""
DOCKER_NO_POSTINSTALL=0
DOCKER_SKIP_PACKAGES=0
DOCKER_SKIP_POSTINSTALL=0
DOCKER_KEEP_DEFAULT=0
DOCKER_OPT_SHIFT=0

# Handles the options every Docker-backed wrapper has. Call it with the arguments
# still to parse: it returns 1 when "$1" is not one of them; otherwise it stores
# the value and sets DOCKER_OPT_SHIFT to how many arguments it consumed.
docker_wrapper_option() {
  local step
  case "$1" in
    --add|--volume|--env|--postinstall|--skip)
      if [[ $# -lt 2 ]]; then
        echo "Error: $1 requires a value" >&2
        exit 1
      fi
      ;;
  esac

  DOCKER_OPT_SHIFT=2
  case "$1" in
    --add) DOCKER_PACKAGES="${DOCKER_PACKAGES:+$DOCKER_PACKAGES,}$2" ;;
    --volume) DOCKER_VOLUMES="${DOCKER_VOLUMES:+$DOCKER_VOLUMES,}$2" ;;
    --env) DOCKER_ENV_NAMES="${DOCKER_ENV_NAMES:+$DOCKER_ENV_NAMES,}$2" ;;
    --postinstall) DOCKER_POSTINSTALL="$2" ;;
    --no-postinstall)
      DOCKER_NO_POSTINSTALL=1
      DOCKER_OPT_SHIFT=1
      ;;
    --keep-default)
      DOCKER_KEEP_DEFAULT=1
      DOCKER_OPT_SHIFT=1
      ;;
    --skip)
      IFS=',' read -ra DOCKER_SKIP_STEPS <<< "$2"
      for step in "${DOCKER_SKIP_STEPS[@]}"; do
        case "$step" in
          packages) DOCKER_SKIP_PACKAGES=1 ;;
          postinstall) DOCKER_SKIP_POSTINSTALL=1 ;;
          *)
            echo "Error: Invalid --skip step '$step'. Supported steps are: packages, postinstall" >&2
            exit 1
            ;;
        esac
      done
      ;;
    *) return 1 ;;
  esac
}

# Appends an entry to a .conf file unless it is already there.
docker_conf_add() {
  local file="$1" label="$2" entry="$3"
  touch "$file"
  if ! grep -qxF -- "$entry" "$file"; then
    echo "$entry" >> "$file"
    echo "Added ${label} to ${file}: ${entry}"
  fi
}

# Prints the entries of a .conf file, without blank lines and comments.
docker_conf_list() {
  [[ -f "$1" ]] || return 0
  grep -v -E '^[[:space:]]*(#|$)' "$1" || true
}

# Saves what the options asked for, so it survives the next install/update.
#   $1 folder of the tool (php, node): packages.conf, volumes.conf and env.conf,
#      shared by every version of it
#   $2 folder of the version being installed: postinstall.sh, tied to that version
docker_wrapper_configure() {
  local tool_dir="$1" version_dir="$2" entry
  local -a entries

  DOCKER_PACKAGES_CONF="$tool_dir/packages.conf"
  DOCKER_VOLUMES_CONF="$tool_dir/volumes.conf"
  DOCKER_ENV_CONF="$tool_dir/env.conf"
  DOCKER_POSTINSTALL_SCRIPT="$version_dir/postinstall.sh"

  if [[ -n "$DOCKER_POSTINSTALL" && $DOCKER_NO_POSTINSTALL -eq 1 ]]; then
    echo "Error: --postinstall and --no-postinstall cannot be used together" >&2
    exit 1
  fi
  if [[ -n "$DOCKER_POSTINSTALL" && ! -f "$DOCKER_POSTINSTALL" ]]; then
    echo "Error: post-install script not found: $DOCKER_POSTINSTALL" >&2
    exit 1
  fi

  mkdir -p "$version_dir"

  IFS=',' read -ra entries <<< "$DOCKER_PACKAGES"
  for entry in ${entries[@]+"${entries[@]}"}; do
    docker_conf_add "$DOCKER_PACKAGES_CONF" "package" "$entry"
  done

  # The wrappers read volumes.conf and env.conf at runtime
  IFS=',' read -ra entries <<< "$DOCKER_VOLUMES"
  for entry in ${entries[@]+"${entries[@]}"}; do
    entry="${entry%/}"
    if [[ ! -d "$entry" ]]; then
      echo "Warning: volume path does not exist: $entry" >&2
    fi
    docker_conf_add "$DOCKER_VOLUMES_CONF" "volume" "$entry"
  done

  IFS=',' read -ra entries <<< "$DOCKER_ENV_NAMES"
  for entry in ${entries[@]+"${entries[@]}"}; do
    docker_conf_add "$DOCKER_ENV_CONF" "variable" "$entry"
  done

  if [[ -n "$DOCKER_POSTINSTALL" ]]; then
    cp "$DOCKER_POSTINSTALL" "$DOCKER_POSTINSTALL_SCRIPT"
    echo "Saved post-install script to ${DOCKER_POSTINSTALL_SCRIPT}"
  fi
  if [[ $DOCKER_NO_POSTINSTALL -eq 1 && -f "$DOCKER_POSTINSTALL_SCRIPT" ]]; then
    rm -f "$DOCKER_POSTINSTALL_SCRIPT"
    echo "Removed post-install script ${DOCKER_POSTINSTALL_SCRIPT}"
  fi
}

# Installs Alpine packages into an image and commits the result to the same tag.
#   $1 image, $2... packages
docker_image_packages() {
  local image="$1"
  shift
  local container="shellscript-setup-$$"

  if [[ $DOCKER_SKIP_PACKAGES -eq 1 ]]; then
    echo "Skipping Alpine packages (--skip packages)"
    return 0
  fi
  [[ $# -gt 0 ]] || return 0

  echo "Installing Alpine packages: $*"
  docker rm -f "$container" >/dev/null 2>&1 || true

  # One package at a time: "apk add pkg1 pkg2" resolves the whole set upfront and
  # installs nothing if a single name is unknown, so one missing package would
  # block all the others. The loop isolates each failure and reports it, and exits
  # 0 when at least one package installed, so what did succeed is still committed.
  # On an image that follows Alpine edge (byjg/php), a package that is not in its
  # repositories is tried once more from edge/testing, for that command only: a PHP
  # version still new (php86-pecl-imagick) is packaged there first. Not on a stable
  # release (node:<v>-alpine): packages built for edge do not belong there.
  # No -it here: apk add is non-interactive, and a TTY breaks piped/CI runs.
  if docker run --user root --name "$container" "$image" sh -c '
      testing=https://dl-cdn.alpinelinux.org/alpine/edge/testing
      installed=0
      failed=""
      for pkg in "$@"; do
        if apk add --no-cache "$pkg" 2>/dev/null; then
          installed=$((installed + 1))
        elif grep -q "/edge/" /etc/apk/repositories \
            && apk add --no-cache --repository "$testing" "$pkg"; then
          echo "Installed $pkg from edge/testing"
          installed=$((installed + 1))
        else
          failed="$failed $pkg"
        fi
      done
      [ -n "$failed" ] && echo "Warning: package not found:$failed" >&2
      [ "$installed" -gt 0 ]
    ' _ "$@"; then
    docker commit "$container" "$image"
  else
    echo "Warning: no package could be installed, continuing without them." >&2
  fi
  docker rm -f "$container" >/dev/null 2>&1 || true
}

# Runs the saved post-install script as root in an image and commits the result
# to the same tag. A "# ENV NAME=value" line in the script sets that environment
# variable in the image. Unlike a missing package, a failing script aborts the
# install: the image would silently lack what the script was meant to add.
#   $1 image, $2... extra "docker run" options (for example -e NAME=value)
docker_image_postinstall() {
  local image="$1"
  shift
  local script="$DOCKER_POSTINSTALL_SCRIPT"
  local container="shellscript-setup-$$"
  local env_line
  local -a commit_args=()

  if [[ $DOCKER_SKIP_POSTINSTALL -eq 1 ]]; then
    echo "Skipping post-install script (--skip postinstall)"
    return 0
  fi
  [[ -f "$script" ]] || return 0

  echo "Running post-install script: ${script}"
  docker rm -f "$container" >/dev/null 2>&1 || true

  while IFS= read -r env_line; do
    commit_args+=(--change "ENV ${env_line}")
  done < <(sed -n -E 's/^#[[:space:]]*ENV[[:space:]]+//p' "$script")

  chmod a+rx "$script"
  if docker run --user root --name "$container" "$@" \
      -v "$script":/tmp/postinstall.sh:ro \
      "$image" /tmp/postinstall.sh; then
    docker commit ${commit_args[@]+"${commit_args[@]}"} "$container" "$image"
  else
    echo "Error: post-install script failed: ${script}" >&2
    docker rm -f "$container" >/dev/null 2>&1 || true
    exit 5
  fi
  docker rm -f "$container" >/dev/null 2>&1 || true
}

# Prints the code a wrapper uses to mount the extra volumes. It fills
# EXTRA_VOLUME_ARGS from volumes.conf, read at runtime.
#   $1 volumes.conf, $2 optional prefix of the path inside the container
docker_volume_args() {
  local code
  read -r -d '' code <<'CODE' || true
# Extra volumes from volumes.conf (one absolute path per line)
EXTRA_VOLUME_ARGS=()
VOLUMES_CONF="__VOLUMES_CONF__"
if [[ -f "$VOLUMES_CONF" ]]; then
  while IFS= read -r vol_path; do
    [[ -z "$vol_path" || "$vol_path" == \#* ]] && continue
    if [[ -d "$vol_path" ]]; then
      EXTRA_VOLUME_ARGS+=(-v "$vol_path":"__PREFIX__$vol_path")
    fi
  done < "$VOLUMES_CONF"
fi
CODE
  code="${code//__VOLUMES_CONF__/$1}"
  printf '%s\n' "${code//__PREFIX__/${2-}}"
}

# Prints the manifest "load.sh remove" uses when no version is given: the wrappers
# of every installed version, found in the bin folder, and the whole folder of the
# tool, so the .conf files and the post-install scripts go with --purge.
#   $1 tool (php, node), $2... commands it creates wrappers for
docker_manifest_all() {
  local tool="$1"
  shift
  local base="${SHELLSCRIPT_HOME:-$HOME/.shellscript}"
  local bin_files="$*"
  local names file name
  names="$(IFS='|'; echo "$*")"
  for file in "$base"/bin/*; do
    name="$(basename "$file")"
    [[ "$name" =~ ^(${names})[0-9]+(\.[0-9]+)?$ ]] || continue
    bin_files+=" $name"
  done
  cat <<MANIFEST
BIN_FILES=${bin_files}
FOLDERS=${base}/${tool}
SHELLRC_FILE=${base}/shellrc/${tool}-init.sh
MANIFEST
}

# Prints the code a wrapper uses to forward the environment to the container. It
# fills ENV_ARGS with "-e NAME=value" pairs, leaving out what only makes sense on
# the host: a desktop session easily exports 70+ such variables, none of which a
# container can use. $1 is the env.conf of the tool: the names or patterns listed
# there (one per line) are forwarded anyway.
docker_env_filter() {
  local filter
  read -r -d '' filter <<'FILTER' || true
# Host variables to forward anyway, from env.conf (one name or pattern per line)
ENV_KEEP=()
ENV_CONF="__ENV_CONF__"
if [[ -f "$ENV_CONF" ]]; then
  while IFS= read -r env_pattern; do
    [[ -z "$env_pattern" || "$env_pattern" == \#* ]] && continue
    ENV_KEEP+=("$env_pattern")
  done < "$ENV_CONF"
fi

# Prepare environment variables (exclude host-specific vars)
ENV_ARGS=()
while IFS='=' read -r -d '' name value; do
  # Never forwarded: they would break the container
  case "$name" in
    PATH|HOME|USER|LOGNAME|HOSTNAME|PWD|OLDPWD|SHELL|TERM|SHLVL|_)
      continue
      ;;
  esac

  env_keep=0
  for env_pattern in ${ENV_KEEP[@]+"${ENV_KEEP[@]}"}; do
    # shellcheck disable=SC2053  # the right side is a pattern on purpose
    if [[ "$name" == $env_pattern ]]; then
      env_keep=1
      break
    fi
  done

  if [[ $env_keep -eq 0 ]]; then
    case "$name" in
      # Desktop session (X11/Wayland, GNOME, KDE, GTK, Qt, D-Bus)
      XDG_*|DBUS_*|DISPLAY|WAYLAND_DISPLAY|XAUTHORITY|SESSION_MANAGER|DESKTOP_*|GDMSESSION|GDM_*|\
      GNOME_*|GTK*|QT_*|QTWEBENGINE_*|GIO_*|GJS_*|KDE_*|XMODIFIERS|WINDOWPATH|WINDOWID|UBUNTU_*|\
      CLUTTER_*|GSM_*|GPG_*|XCURSOR_*|*_IM_MODULE)
        continue
        ;;
      # systemd
      INVOCATION_ID|JOURNAL_STREAM|MANAGERPID|SYSTEMD_*|MEMORY_PRESSURE_*|NOTIFY_SOCKET)
        continue
        ;;
      # Terminal, prompt and IDE
      TERM_*|TERMINAL_*|COLORTERM|LS_COLORS|LESSOPEN|LESSCLOSE|STARSHIP_*|FIG_*|TMUX*|VTE_*|\
      KONSOLE_*|INTELLIJ_*|VSCODE_*|PROCESS_LAUNCHED_BY_*|BASH_FUNC_*)
        continue
        ;;
      # Host toolchains whose paths do not exist in the container
      JAVA_HOME|JDK_HOME|M2_HOME|MAVEN_*|NVM_*|BUN_*|COREPACK_*|SDKMAN_*|PYENV_*|VIRTUAL_ENV|\
      CONDA_*|GOPATH|GOROOT|CARGO_HOME|RUSTUP_HOME|DEBUGINFOD_URLS)
        continue
        ;;
      # Host session and agents (composer forwards SSH_AUTH_SOCK with its socket)
      CLAUDE*|AI_AGENT|SSH_*|USERNAME|MAIL)
        continue
        ;;
    esac
  fi

  ENV_ARGS+=(-e "${name}=${value}")
done < <(env -0)
FILTER
  printf '%s\n' "${filter//__ENV_CONF__/$1}"
}

# --- The shims: the version the project asks for ----------------------------------
# php, composer, node, npm, npx and yarn are shims, not links to one version: each
# runs <command><version>, with the version the project in the current folder (or a
# folder above it) asks for, or else the default one. They are plain bash, so they
# work in cron, over ssh and in scripts. SHELLSCRIPT_AUTO_VERSION=0 turns the
# detection off: the default version runs. The vd_* functions below are copied into
# each shim (declare -f), which needs nothing else when it runs.

# vd_json <file> <path>: the string at a dotted path of a JSON file (require.php), or
# nothing. As much of JSON as composer.json and package.json need, in awk: no jq.
vd_json() {
  awk -v want="$2" '
    { s = s $0 "\n" }
    END {
      n = length(s); d = 0; i = 1
      while (i <= n) {
        c = substr(s, i, 1)
        if (c == "\"") {
          str = ""; i++
          while (i <= n) {
            c = substr(s, i, 1)
            if (c == "\\") { str = str substr(s, i + 1, 1); i += 2; continue }
            if (c == "\"") break
            str = str c; i++
          }
          i++
          if (type[d] == "o" && !has[d]) { key[d] = str; has[d] = 1; continue }
          path = ""
          for (k = 1; k <= d; k++) path = path (k > 1 ? "." : "") (type[k] == "o" ? key[k] : "#")
          if (path == want) { print str; exit }
          continue
        }
        if (c == "{" || c == "[") { d++; type[d] = (c == "{") ? "o" : "a"; has[d] = 0 }
        else if (c == "}" || c == "]") d--
        else if (c == ",") has[d] = 0
        i++
      }
    }' "$1"
}

# vd_file_value <file>: the first word of a .php-version or .nvmrc, comments left out
vd_file_value() {
  sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]].*//' "$1" | sed -n '/./{p;q;}'
}

# vd_cmp <a> <b>: VD_CMP is -1, 0 or 1 as version a is older, the same or newer
# (the first three numbers; a missing one is 0)
vd_cmp() {
  local -a a b
  local i x y
  IFS=. read -ra a <<<"${1#v}"
  IFS=. read -ra b <<<"${2#v}"
  VD_CMP=0
  for i in 0 1 2; do
    x="${a[i]:-0}"; x="${x//[^0-9]/}"; x=$((10#${x:-0}))
    y="${b[i]:-0}"; y="${y//[^0-9]/}"; y=$((10#${y:-0}))
    if ((x < y)); then VD_CMP=-1; return 0; fi
    if ((x > y)); then VD_CMP=1; return 0; fi
  done
}

# vd_token_fits <candidate> <token>: some release of the installed candidate (8.3, 22)
# fits one comparison of a constraint (^8.2, >=18, 8.2.*, 20.11.0)
vd_token_fits() {
  local cand="$1" t="${2%%@*}" op ver major minor upper
  case "$t" in ''|'*'|x|X) return 0 ;; esac
  op="${t%%[0-9]*}"
  ver="${t#"$op"}"
  op="${op%[vV]}"
  while [[ "$ver" == *.[xX*] ]]; do ver="${ver%.?}"; done
  IFS=. read -r major minor _ <<<"$ver"
  major="${major//[^0-9]/}"
  minor="${minor//[^0-9]/}"
  case "$op" in
    ''|=|==)
      # A version alone: the same release line (8.2.10 and 8.2, 20 and 20.11)
      [[ "$ver" == "$cand" || "$ver" == "$cand".* || "$cand" == "$ver".* ]] ;;
    '>=') vd_cmp "${cand}.99999.99999" "$ver"; ((VD_CMP >= 0)) ;;
    '>') vd_cmp "${cand}.99999.99999" "$ver"; ((VD_CMP > 0)) ;;
    '<=') vd_cmp "$cand" "$ver"; ((VD_CMP <= 0)) ;;
    '<') vd_cmp "$cand" "$ver"; ((VD_CMP < 0)) ;;
    '!='|'<>') return 0 ;;
    '^')
      if [[ "${major:-0}" != 0 ]]; then upper="$((major + 1))"; else upper="0.$((${minor:-0} + 1))"; fi
      vd_token_fits "$cand" ">=$ver" && vd_token_fits "$cand" "<$upper" ;;
    '~'|'~>')
      # Composer reads ~8.1 as >=8.1 <9; npm as >=8.1 <8.2
      if [[ "$ver" != *.* || ( "$VD_FLAVOR" == composer && "$ver" != *.*.* ) ]]; then
        upper="$((${major:-0} + 1))"
      else
        upper="${major:-0}.$((${minor:-0} + 1))"
      fi
      vd_token_fits "$cand" ">=$ver" && vd_token_fits "$cand" "<$upper" ;;
    *) return 1 ;;
  esac
}

# vd_fits <constraint> <candidate>: the candidate fits the constraint of composer.json
# or package.json (alternatives with || or |, comparisons apart with spaces or commas)
vd_fits() {
  local constraint alt token ok
  local -a alts tokens
  constraint="$(sed -E 's/([0-9][0-9a-zA-Z.*]*)[[:space:]]+-[[:space:]]+([0-9])/>=\1 <=\2/g; s/([<>=~^!]+)[[:space:]]+/\1/g; s/\|\|/|/g; s/,/ /g' <<<"$1")"
  IFS='|' read -ra alts <<<"$constraint"
  [[ ${#alts[@]} -gt 0 ]] || alts=("")
  for alt in "${alts[@]}"; do
    IFS=$' \t' read -ra tokens <<<"$alt"
    ok=1
    for token in ${tokens[@]+"${tokens[@]}"}; do
      vd_token_fits "$2" "$token" || { ok=0; break; }
    done
    [[ "$ok" == 0 ]] || return 0
  done
  return 1
}

# vd_newest <constraint> <version>...: the newest of the versions that fits
vd_newest() {
  local constraint="$1" version
  shift
  while read -r version; do
    [[ -n "$version" ]] || continue
    if vd_fits "$constraint" "$version"; then printf '%s\n' "$version"; return 0; fi
  done < <(printf '%s\n' "$@" | sort -t. -k1,1nr -k2,2nr -k3,3nr)
  return 1
}

# vd_installed: the versions installed, from the <tool><version> wrappers
vd_installed() {
  local file version
  for file in "$VD_BIN/$VD_TOOL"*; do
    version="${file##*/}"
    version="${version#"$VD_TOOL"}"
    if [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ && -x "$file" ]]; then printf '%s\n' "$version"; fi
  done
}

# vd_walk: "<constraint><tab><file>" of the nearest folder, from the current one up,
# where the reader of the project files ($VD_READER) finds one
vd_walk() {
  local dir="$PWD"
  while :; do
    "$VD_READER" "$dir" && return 0
    [[ "$dir" != "/" && -n "$dir" ]] || return 1
    dir="$(dirname "$dir")"
  done
}

# vd_php_project <dir>: .php-version, else composer.json (config.platform.php, else
# require.php)
vd_php_project() {
  local value=""
  if [[ -f "$1/.php-version" ]]; then
    value="$(vd_file_value "$1/.php-version")"
    [[ -z "$value" ]] || { printf '%s\t%s\n' "$value" "$1/.php-version"; return 0; }
  fi
  if [[ -f "$1/composer.json" ]]; then
    value="$(vd_json "$1/composer.json" config.platform.php)"
    [[ -n "$value" ]] || value="$(vd_json "$1/composer.json" require.php)"
    [[ -z "$value" ]] || { printf '%s\t%s\n' "$value" "$1/composer.json"; return 0; }
  fi
  return 1
}

# vd_node_project <dir>: .node-version or .nvmrc (a version, not an alias such as
# lts/iron), else package.json engines.node
vd_node_project() {
  local file value
  for file in .node-version .nvmrc; do
    [[ -f "$1/$file" ]] || continue
    value="$(vd_file_value "$1/$file")"
    value="${value#[vV]}"
    if [[ "$value" =~ ^[0-9] ]]; then printf '%s\t%s\n' "$value" "$1/$file"; return 0; fi
  done
  if [[ -f "$1/package.json" ]]; then
    value="$(vd_json "$1/package.json" engines.node)"
    [[ -z "$value" ]] || { printf '%s\t%s\n' "$value" "$1/package.json"; return 0; }
  fi
  return 1
}

# vd_default: the default version (the last one installed without --keep-default),
# or the newest installed when that one is gone
vd_default() {
  local version=""
  [[ ! -f "$VD_DEFAULT_FILE" ]] || version="$(vd_file_value "$VD_DEFAULT_FILE")"
  if [[ -n "$version" && -x "$VD_BIN/$VD_TOOL$version" ]]; then printf '%s\n' "$version"; return 0; fi
  vd_installed | sort -t. -k1,1nr -k2,2nr -k3,3nr | head -n 1
}

# vd_offer_install <constraint> <file>: says how to install a version that fits; on a
# terminal, asks, and installs it on yes. Fails when nothing was installed.
vd_offer_install() {
  local target answer="" loader="load.sh"
  local -a known=()
  read -ra known <<<"$VD_INSTALLABLE"
  # npm: also the major versions the constraint names (^25, an .nvmrc with 20.11.0)
  if [[ "$VD_FLAVOR" != composer ]]; then
    read -ra known <<<"${VD_INSTALLABLE} $(grep -oE '(^|[^0-9.])[0-9]+' <<<"$1" | tr -dc '0-9\n' | tr '\n' ' ')"
  fi
  if ! target="$(vd_newest "$1" ${known[@]+"${known[@]}"})"; then
    echo "${VD_LABEL}: $2 asks for $1, which no version of ${VD_SCRIPT} fits." >&2
    return 1
  fi
  echo "${VD_LABEL}: $2 asks for $1, and no installed version fits." >&2
  echo "Install it with: load.sh ${VD_SCRIPT} -- ${target} --keep-default" >&2
  [[ -t 0 && -t 2 ]] || return 1
  printf 'Install %s %s now? [y/N] ' "$VD_LABEL" "$target" >&2
  read -r answer || return 1
  [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]] || return 1
  [[ ! -x "$VD_BIN/load.sh" ]] || loader="$VD_BIN/load.sh"
  "$loader" "$VD_SCRIPT" -- "$target" --keep-default >&2
}

# vd_run <command> [arg...]: runs <command><version> for the current folder
vd_run() {
  local cmd="$1" found constraint source version=""
  shift
  if [[ "${SHELLSCRIPT_AUTO_VERSION:-1}" != 0 ]] && found="$(vd_walk)"; then
    constraint="${found%%$'\t'*}"
    source="${found#*$'\t'}"
    # shellcheck disable=SC2046  # one version per word
    if ! version="$(vd_newest "$constraint" $(vd_installed))"; then
      vd_offer_install "$constraint" "$source" || exit 1
      # shellcheck disable=SC2046
      version="$(vd_newest "$constraint" $(vd_installed))" || {
        echo "${VD_LABEL}: still no installed version fits ${constraint}." >&2
        exit 1
      }
    fi
  else
    version="$(vd_default)"
  fi
  if [[ -z "$version" || ! -x "$VD_BIN/$cmd$version" ]]; then
    echo "${VD_LABEL}: no ${cmd}${version} installed. Install one with: load.sh ${VD_SCRIPT} -- <version>" >&2
    exit 127
  fi
  exec "$VD_BIN/$cmd$version" "$@"
}

# docker_default <tool> <version>: the version the shims run outside a project. The
# one just installed, unless --keep-default; then the one already there, or, the first
# time, the one the link of an older install (php -> php8.3) pointed at.
docker_default() {
  local file="${SHELLSCRIPT_HOME}/$1/default" link="${SHELLSCRIPT_HOME}/bin/$1" target
  mkdir -p "${SHELLSCRIPT_HOME}/$1"
  if [[ "$DOCKER_KEEP_DEFAULT" == 1 ]]; then
    if [[ ! -s "$file" && -L "$link" ]]; then
      target="$(readlink "$link")"
      target="${target##*/}"
      printf '%s\n' "${target#"$1"}" >"$file"
    fi
    if [[ -s "$file" ]]; then return 0; fi
  fi
  printf '%s\n' "$2" >"$file"
}

# docker_write_shims <tool> <label> <flavor> <reader> <script> "<installable>" <cmd>...
# Writes the shims <cmd> in $SHELLSCRIPT_HOME/bin, in place of the links to one version
# that older installs made. <installable>: the versions the script offers to install.
docker_write_shims() {
  local tool="$1" label="$2" flavor="$3" reader="$4" script="$5" installable="$6" cmd
  local bin="${SHELLSCRIPT_HOME:?}/bin"
  shift 6
  for cmd in "$@"; do
    # A link to one version, from before: writing through it would change that version
    rm -f "${bin:?}/${cmd:?}"
    {
      cat <<SHIM
#!/usr/bin/env bash
# ${cmd}: runs ${cmd}<version>, the version the project in the current folder (or a
# folder above it) asks for, or else the default one (${SHELLSCRIPT_HOME}/${tool}/default).
# Written by ${script}.sh: install it again to change it. SHELLSCRIPT_AUTO_VERSION=0
# turns the detection off.
set -euo pipefail
IFS=\$' \t\n'
SHIM
      printf 'VD_TOOL=%q\nVD_LABEL=%q\nVD_FLAVOR=%q\nVD_READER=%q\nVD_SCRIPT=%q\nVD_INSTALLABLE=%q\nVD_BIN=%q\nVD_DEFAULT_FILE=%q\n' \
        "$tool" "$label" "$flavor" "$reader" "$script" "$installable" "$bin" "${SHELLSCRIPT_HOME}/${tool}/default"
      declare -f vd_json vd_file_value vd_cmp vd_token_fits vd_fits vd_newest vd_installed vd_walk \
        "$reader" vd_default vd_offer_install vd_run
      # shellcheck disable=SC2016  # "$@" is for the shim
      printf 'vd_run %q "$@"\n' "$cmd"
    } >"${bin}/${cmd}"
    chmod +x "${bin}/${cmd}"
  done
}

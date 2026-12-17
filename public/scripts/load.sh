#!/usr/bin/env bash
# load.sh: Fetch a script from https://shellscript.download, cache it locally,
#          and optionally execute it.
#
# Cache location used by this script:
#   $HOME/.shellscript/downloads/<script>.sh
#   /var/lib/shellscript/scripts/<script>.sh for a script that changes the system
#   (SYSTEM_SCRIPT=yes): one copy for every user, owned by root
#
# Usage and options: load.sh --help
#
# To update the loader, its completion and the scripts this machine has downloaded:
#   load.sh --update
#
# Notes about environment setup:
#   The installer (install/loader) may create and manage additional directories such as
#   $HOME/.shellscript/shellrc (for auto-loading during shell init) and
#   $HOME/.shellscript/bin (added to PATH). This load.sh script itself only ensures
#   the cache directory $HOME/.shellscript/downloads and uses it to store scripts.
#
# Behavior:
#   - If the cached file is missing at "$HOME/.shellscript/downloads/<script>.sh" OR
#     if --update is passed, the script is downloaded from the remote URL.
#   - What is downloaded from shellscript.download (a script, the files the scripts share,
#     this loader and its completion) is used only when its signature (<url>.sig) is the
#     one of the key written in this file. It needs gpgv. Not with --developer.
#   - After ensuring the cached script exists, it is executed with remaining arguments
#     unless --dont-run is provided.
#   - Exits with the same code as the executed script when run.

set -euo pipefail

# The version of this loader: the build (scripts/build-shs.sh) writes it in what is
# published; "dev" is the working copy.
LOADER_VERSION="dev"
# What a package (.shs) needs of the loader, its line '# shs-requires-loader: N': raised
# only when a change of the loader is one a package written for it cannot do without.
LOADER_API=2

# Root installs for itself, in its own HOME. Never in the HOME of another user, as with
# 'sudo -E': what it wrote there would belong to root, and that user could not change it.
if [[ "${EUID:-$(id -u)}" -eq 0 && ! -O "${HOME:-}" ]]; then
  echo "Error: HOME is ${HOME:-unset}, which is not owned by root." >&2
  echo "Run as that user (the scripts call sudo when they need it), or as root with its own HOME (sudo without -E, or sudo -i)." >&2
  exit 1
fi

# 'sudo load.sh': root installs for itself, in its own HOME, and not for the user who ran
# sudo, who most likely did not mean that. Said, and asked when there is someone to
# answer. Not asked of root itself: a root login, a container, a 'sudo -i' shell.
if [[ "${EUID:-$(id -u)}" -eq 0 && -n "${SUDO_USER:-}" && "${SUDO_USER}" != root \
    && "${SUDO_COMMAND:-}" == *load.sh* ]]; then
  echo "Warning: load.sh runs as root, through sudo: it installs for root, in ${HOME}/.shellscript, not for ${SUDO_USER}." >&2
  echo "Run it as ${SUDO_USER}, without sudo: the scripts call sudo for what they change on the system." >&2
  if [[ -t 0 ]]; then
    read -r -p "Continue as root? [Y/n] " answer
    case "$answer" in [nN]*) exit 1 ;; esac
  fi
fi

# The banner goes to stderr: stdout is the script's own output, which a caller
# may capture, e.g. ip=$(load.sh qemu -- address vm1)
echo ">_ load.sh" >&2
echo >&2

print_usage() {
  cat <<'USAGE'
load.sh [--update] [--update-system] [--upgrade] [--export <file>] [--dont-run] [--keep-args] [--list] [--installed] [--outdated] [--completion] [--developer <path>] <script>[@<version>] [optional args...]
load.sh --changelog <script>
load.sh --version

Options:
  --update           Update the loader, the shell init (the blocks in your rc file) and
                     the local cached copies of the scripts.
                     With a script: update only that script, then run it. Never calls
                     sudo: a script shared on the system that has a newer version is
                     skipped, and says so
  --update-system    The same, and the scripts shared on the system: asks for sudo,
                     only for what changed. Run it as yourself, not with sudo
  --upgrade          Install again what is installed, each script with the arguments it
                     was last installed with, so that a tool follows its latest version
                     and one that was given a version keeps it. With a script: only
                     that one. A script that has nothing newer to install skips it
  --export <file>    Write to the file a bash script that installs, on another machine,
                     what is installed here the same way: what --upgrade installs again,
                     and what a script keeps besides its arguments (every PHP, Node or
                     Java version and the default one, their saved packages, volumes,
                     post-install scripts and php.ini, the Node versions of nvm). With a
                     script: only that one. Run it there with: bash <file>. It has the
                     arguments and files of the installs: it is written for you alone
  --dont-run         Do not execute the script after ensuring it is downloaded
  --keep-args        Do not keep the arguments of this run as the ones --upgrade installs
                     again: the ones of the install before stay. For an install on the
                     side, such as a version a project asks for (php, node, java)
  --list             List all available scripts from shellscript.download, with the
                     version of the ones installed on this machine
  --installed        List only the scripts installed on this machine, and where: the
                     user's alone, or on the system, for every user
  --outdated         List the scripts on this machine that have a newer version published:
                     what --update would download. Downloads nothing else
  --completion       Write the bash completion of load.sh into ~/.shellscript/shellrc/: it
                     completes every script published, and its options after --
  --changelog        Show the changelog of a script: what each of its versions changed
  --version          Show the version of this loader
  --developer <path> Use a local directory instead of downloading (for development)
  -h, --help         Show this help message

Arguments:
  <script>      The script name (without .sh) to fetch from shellscript.download
  @<version>    That version of the script (see --changelog), which stays: --update
                and --upgrade keep it. The script without @ follows the latest again.
                The loader too: 'load.sh --dont-run load@<version>'
  [args...]     Optional arguments to pass through to the downloaded script

Signatures:
  What is downloaded from shellscript.download is used only when it is signed by the
  key of packages.byjg.com/byjg.gpg. Checking that needs gpgv (apt install gpgv,
  dnf install gnupg2, apk add gpgv).

Environment:
  GITHUB_TOKEN  Sent to the GitHub API, where the scripts look up the latest version of
                a tool. Without it GitHub answers 60 requests an hour per address.
USAGE
}

UPDATE=false
UPDATE_SYSTEM=false
DONT_RUN=false
KEEP_ARGS=false
LIST=false
INSTALLED=false
OUTDATED=false
UPGRADE=false
EXPORT_FILE=""
COMPLETION=false
CHANGELOG=false
DEVELOPER_PATH=""
SCRIPT_NAME=""
ARGS=()

# Parse arguments
while [[ $# -gt 0 ]]; do
  case "${1}" in
    --update)
      UPDATE=true
      shift
      ;;
    --update-system)
      UPDATE=true
      UPDATE_SYSTEM=true
      shift
      ;;
    --dont-run)
      DONT_RUN=true
      shift
      ;;
    --keep-args)
      KEEP_ARGS=true
      shift
      ;;
    --list)
      LIST=true
      shift
      ;;
    --installed)
      INSTALLED=true
      shift
      ;;
    --outdated)
      OUTDATED=true
      shift
      ;;
    --upgrade)
      UPGRADE=true
      shift
      ;;
    --export)
      shift
      if [[ $# -eq 0 ]]; then
        echo "Error: --export requires a file" >&2
        exit 2
      fi
      EXPORT_FILE="$1"
      shift
      ;;
    --completion)
      COMPLETION=true
      shift
      ;;
    --changelog)
      CHANGELOG=true
      shift
      ;;
    --version)
      echo "load.sh ${LOADER_VERSION} (packages: shs-requires-loader ${LOADER_API})"
      exit 0
      ;;
    --developer)
      shift
      if [[ $# -eq 0 ]]; then
        echo "Error: --developer requires a path argument" >&2
        exit 2
      fi
      DEVELOPER_PATH="$1"
      shift
      ;;
    -h|--help)
      print_usage
      exit 0
      ;;
    --)
      shift
      # everything else goes to ARGS
      ARGS+=("$@")
      break
      ;;
    -*)
      echo "Error: Unknown option: $1" >&2
      echo >&2
      print_usage >&2
      exit 2
      ;;
    *)
      if [[ -z "${SCRIPT_NAME}" ]]; then
        SCRIPT_NAME="$1"
        shift
      else
        ARGS+=("$1")
        shift
      fi
      ;;
  esac
done

# <script>@<version>: that version of the script, pinned: --update and --upgrade keep it
PIN=""
if [[ "$SCRIPT_NAME" == *@* ]]; then
  PIN="${SCRIPT_NAME#*@}"
  SCRIPT_NAME="${SCRIPT_NAME%%@*}"
  if [[ ! "$PIN" =~ ^[0-9]+\.[0-9]+$ ]]; then
    echo "Error: not a version: ${PIN} (the versions are in 'load.sh --changelog ${SCRIPT_NAME}')" >&2
    exit 2
  fi
  if [[ -n "$DEVELOPER_PATH" || "$UPGRADE" == true || -n "$EXPORT_FILE" || "$CHANGELOG" == true ]]; then
    echo "Error: @${PIN}: a version is only for running a script, not with --developer, --upgrade, --export or --changelog" >&2
    exit 2
  fi
fi

# This loader, by its path: to ask a script for its manifest
LOADER_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

# Inject standard paths and helpers into child script environment
SHELLSCRIPT_HOME="${HOME}/.shellscript"
SHELLSCRIPT_BIN="${SHELLSCRIPT_HOME}/bin"
SHELLSCRIPT_SHELLRC="${SHELLSCRIPT_HOME}/shellrc"
SHELLSCRIPT_DOWNLOADS="${SHELLSCRIPT_HOME}/downloads"
export SHELLSCRIPT_HOME SHELLSCRIPT_BIN SHELLSCRIPT_SHELLRC SHELLSCRIPT_DOWNLOADS

# Ensure standard directories exist
mkdir -p "${SHELLSCRIPT_BIN}" "${SHELLSCRIPT_SHELLRC}" "${SHELLSCRIPT_DOWNLOADS}"

# Inject helpers — exported functions resolve $0 to the child script's name
log()         { printf "[%s] %s\n"        "$(basename "$0")" "$*"; }
err()         { printf "[%s][ERROR] %s\n" "$(basename "$0")" "$*" >&2; }
run()         { if [[ "${DRY_RUN:-0}" == "1" ]]; then printf "[dry-run] %s\n" "$*"; else bash -c "$@"; fi; }
require_cmd() { command -v "$1" >/dev/null 2>&1 || { err "Required command '$1' not found"; exit 1; }; }
# Network helpers with curl -> wget fallback.
# The GitHub API answers 60 requests an hour to who does not identify itself, which a
# shared address (a CI runner, an office) uses up fast. With GITHUB_TOKEN set, fetch and
# download send it to api.github.com, and to no other host.
github_auth_header() {
  if [[ -n "${GITHUB_TOKEN:-}" && "$1" == https://api.github.com/* ]]; then
    printf 'Authorization: Bearer %s' "$GITHUB_TOKEN"
  fi
}
# A download that fails is tried again, 3 times in all, 2 seconds apart: a network that
# drops a connection now and then (a CI runner, a hotel Wi-Fi) does not stop an install.
# It ends with the exit code of the last attempt, as curl or wget gave it. fetch goes
# through a file, so that an attempt that fails halfway prints nothing.
fetch() {
  local file status=0
  file="$(mktemp)"
  download "$1" "$file" && cat "$file" || status=$?
  rm -f "$file"
  return "$status"
}
download() {
  local auth try status=0
  auth="$(github_auth_header "$1")"
  for try in 1 2 3; do
    [[ "$try" == 1 ]] || sleep 2
    status=0
    if command -v curl >/dev/null 2>&1; then
      curl -fsSL ${auth:+-H "$auth"} -o "$2" "$1" || status=$?
    else
      wget -qO "$2" ${auth:+--header="$auth"} "$1" || status=$?
    fi
    [[ "$status" != 0 ]] || return 0
  done
  return "$status"
}
require_downloader() { command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || { err "Required command 'curl' or 'wget' not found"; exit 1; }; }
# final_url <url>: where a URL leads after its redirects, without downloading it. With
# curl, an answer that may pass (a timeout, 429, 5xx) is asked again, 3 times in all, 2
# seconds apart, as download does; a 404 is not.
final_url() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSIL --retry 2 --retry-delay 2 -o /dev/null -w '%{url_effective}\n' "$1"
  else
    # wget shows every answer of the chain, and the last one is where it ends: as a
    # Location header (GNU Wget, BusyBox), or as "HTTP response 200 [<url>]" (Wget2)
    local answers location
    answers="$(wget -S --spider "$1" 2>&1)" || true
    # GNU Wget also reports each redirect as "Location: <url> [following]"
    location="$(printf '%s\n' "$answers" | sed -n 's/^ *[Ll]ocation: *//p' | tail -n 1 | tr -d '\r' | sed 's/ \[following\]$//')"
    [[ -n "$location" ]] || location="$(printf '%s\n' "$answers" | sed -n 's/^HTTP response [0-9]* *\[\(.*\)\]$/\1/p' | tail -n 1)"
    printf '%s\n' "${location:-$1}"
  fi
}
# remote_stamp <url>: what tells one file a URL serves from the next one, without
# downloading it: the URL with the ETag of the server, or with the date the file changed.
# Nothing when the server gives neither, or with Wget2, which does not show the headers:
# a script then has no way to know, and installs.
remote_stamp() {
  local headers stamp
  if command -v curl >/dev/null 2>&1; then
    headers="$(curl -fsSIL "$1" 2>/dev/null)" || return 0
  else
    headers="$(wget -S --spider "$1" 2>&1)" || return 0
  fi
  headers="$(printf '%s\n' "$headers" | tr -d '\r')"
  stamp="$(sed -n 's/^ *[Ee][Tt][Aa][Gg]: *//p' <<<"$headers" | tail -n 1)"
  [[ -n "$stamp" ]] || stamp="$(sed -n 's/^ *[Ll]ast-[Mm]odified: *//p' <<<"$headers" | tail -n 1)"
  [[ -z "$stamp" ]] || printf '%s %s\n' "$1" "$stamp"
}
# already_installed <url> <stamp file>: true when the file the URL serves now is the one
# the script installed, which it wrote down with record_installed. For a script that has
# to download to know the version: it can skip the download when nothing is newer.
already_installed() {
  local stamp
  stamp="$(remote_stamp "$1")"
  [[ -n "$stamp" && -f "$2" && "$stamp" == "$(cat "$2")" ]]
}
record_installed() {
  mkdir -p "$(dirname "$2")"
  remote_stamp "$1" > "$2"
}
# github_latest_tag <owner/repo>: the tag of the latest release of a repository. Read from
# where github.com/<owner>/<repo>/releases/latest redirects to, which costs no request of
# the GitHub API and its hourly quota.
# Says so on stderr when there is none, or GitHub does not answer.
github_latest_tag() {
  local url
  url="$(final_url "https://github.com/$1/releases/latest")" || url=""
  if [[ "$url" != */releases/tag/* ]]; then
    err "Could not find the latest release of $1 on GitHub"
    return 1
  fi
  printf '%s\n' "${url##*/releases/tag/}"
}
# require_script <script> [command]: for a script that needs a tool another script of
# the catalog installs. Runs 'load.sh <script>' unless <command> (the script name when
# omitted) is already available, at the version <script> is pinned at, if it is.
# Everything goes to stderr, so it is safe to call where the output of the script is
# being captured.
SHELLSCRIPT_LOADER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
SHELLSCRIPT_DEVELOPER_PATH="${DEVELOPER_PATH}"
export SHELLSCRIPT_LOADER SHELLSCRIPT_DEVELOPER_PATH
require_script() {
  local script="$1" cmd="${2:-$1}"
  command -v "$cmd" >/dev/null 2>&1 && return 0
  local loader=("$SHELLSCRIPT_LOADER") pin
  if [[ -n "$SHELLSCRIPT_DEVELOPER_PATH" ]]; then
    loader+=(--developer "$SHELLSCRIPT_DEVELOPER_PATH")
  else
    # Run without @, a pinned script would follow the latest again (pin_of, script_path)
    pin="$(cat "${SHELLSCRIPT_SYSTEM_HOME}/scripts/${script}.pin" "${SHELLSCRIPT_DOWNLOADS}/${script}.pin" 2>/dev/null | head -n 1)" || true
    script="${script}${pin:+@${pin}}"
  fi
  log "'${cmd}' is required: installing it with 'load.sh ${script}'" >&2
  if [[ "${DRY_RUN:-0}" == "1" ]]; then printf "[dry-run] load.sh %s\n" "$script" >&2; return 0; fi
  "${loader[@]}" "$script" >&2 || { err "'load.sh ${script}' failed"; exit 1; }
  command -v "$cmd" >/dev/null 2>&1 || { err "'${cmd}' is still not available after 'load.sh ${script}'"; exit 1; }
}
# The system half of a script: what it changes on the system, through sudo, is there for
# every user of the machine, and so is what it records about it, in
# ${SHELLSCRIPT_SYSTEM_HOME}/<script>, owned by root:
#   installed-by   the users who installed the script, one per line
#   <file>         what the script recorded, e.g. installed-packages.conf
# A user's 'load.sh remove' takes out only what is the user's own: the system half stays
# until root removes it with --force (system_release). Nothing is written with --dry-run.
SHELLSCRIPT_SYSTEM_HOME="/var/lib/shellscript"
export SHELLSCRIPT_SYSTEM_HOME
# sudo_cmd: what goes before a command to run it as root: nothing for root, sudo for
# anyone else. A script sets SUDO="$(sudo_cmd)" once, and checks that sudo is there only
# before what needs it ([[ -z "$SUDO" ]] || require_cmd sudo): a run that needs no sudo
# works where it is not installed.
sudo_cmd() { [[ "$(id -u)" == "0" ]] || printf 'sudo'; }
# system_state <script>: the folder of its system state
system_state() { printf '%s/%s\n' "$SHELLSCRIPT_SYSTEM_HOME" "$1"; }
# system_state_add <file> [line...]: adds the lines to a file of the system state; with
# none, the file only has to be there. Nothing is written (no sudo) when it has them.
system_state_add() {
  local file="$1" line missing=""; shift
  [[ "${DRY_RUN:-0}" != "1" ]] || return 0
  [[ -f "$file" ]] || missing=yes
  for line in "$@"; do grep -qxF -- "$line" "$file" 2>/dev/null || missing=yes; done
  [[ -n "$missing" ]] || return 0
  $(sudo_cmd) mkdir -p "$(dirname "$file")"
  { cat "$file" 2>/dev/null || true; [[ $# -eq 0 ]] || printf '%s\n' "$@"; } \
    | sed '/^$/d' | sort -u | $(sudo_cmd) tee "${file}.new" >/dev/null
  $(sudo_cmd) mv "${file}.new" "$file"
}
# system_state_write <file>: the file of the system state holds what comes on stdin, in
# place of what it held. Nothing is written (no sudo) when it holds that already.
system_state_write() {
  local content
  content="$(cat)"
  [[ "${DRY_RUN:-0}" != "1" ]] || return 0
  if [[ -f "$1" && "$(cat "$1")" == "$content" ]]; then return 0; fi
  $(sudo_cmd) mkdir -p "$(dirname "$1")"
  printf '%s\n' "$content" | $(sudo_cmd) tee "$1" >/dev/null
}
# system_state_del <file> <line>: takes the line out of a file of the system state
system_state_del() {
  [[ "${DRY_RUN:-0}" != "1" && -f "$1" ]] || return 0
  { grep -vxF -- "$2" "$1" || true; } | $(sudo_cmd) tee "${1}.new" >/dev/null
  $(sudo_cmd) mv "${1}.new" "$1"
}
# system_user_add <script>: the caller is one of the users of the script
system_user_add() { system_state_add "$(system_state "$1")/installed-by" "$(id -un)"; }
# system_state_migrate <script> <file>...: the files the caller recorded in
# ~/.shellscript/<script>, before the system state was shared, go into it
system_state_migrate() {
  local name="$1" file old
  local -a lines
  shift
  [[ "${DRY_RUN:-0}" != "1" ]] || return 0
  for file in "$@"; do
    old="${SHELLSCRIPT_HOME}/${name}/${file}"
    [[ -f "$old" ]] || continue
    log "Moving ${old} to $(system_state "$name"), shared by the users of this machine"
    mapfile -t lines < "$old"
    system_state_add "$(system_state "$name")/${file}" ${lines[@]+"${lines[@]}"}
    system_user_add "$name"
    rm -f "$old"
  done
}
# system_release <script>: for the uninstall hook of a script. The caller leaves its
# users; true when the system half is to be taken out too, which only root does, with
# 'load.sh remove -- <script> --force'
system_release() {
  local users="" state
  state="$(system_state "$1")"
  system_state_del "${state}/installed-by" "$(id -un)"
  if [[ "$(id -u)" == "0" && "${SHELLSCRIPT_FORCE:-0}" == "1" ]]; then return 0; fi
  [[ ! -f "${state}/installed-by" ]] || users="$(tr '\n' ' ' < "${state}/installed-by")"
  log "What ${1} installed on the system stays${users:+, used by ${users% }}. Root removes it with 'load.sh remove -- ${1} --force'."
  return 1
}
# system_forget <script>: once its system half is taken out, what it recorded goes too
system_forget() { [[ "${DRY_RUN:-0}" == "1" ]] || $(sudo_cmd) rm -rf "$(system_state "$1")"; }
# The key everything published on shellscript.download is signed with, base64 of the
# binary key (gpgv does not read an armored one). It is the key of the ByJG APT and RPM
# repositories, https://packages.byjg.com/byjg.gpg: ByJG Opensource <info@byjg.com.br>,
# fingerprint DB84 6CC3 C109 29D3 43B6 B6DC 4BCC 9780 596C 4BCF. Written here, and not
# downloaded, so that whoever changes the site cannot change the key with it.
SHELLSCRIPT_SIGNING_KEY="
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
"
# download_signed <url> <dest>: for a file of shellscript.download, which is published with
# <url>.sig, its signature. The file goes to <dest> only when the signature is the one of
# the key above: otherwise, or when a download fails, <dest> stays as it was.
download_signed() {
  local tmp status=0
  # Not ending in .sh: the shell init sources every .sh of shellrc, even a hidden one
  tmp="$(dirname "$2")/.$(basename "$2").download"
  if ! command -v gpgv >/dev/null 2>&1; then
    err "gpgv is needed to check the signature of what comes from shellscript.download: install it (apt install gpgv, dnf install gnupg2, apk add gpgv)"
    return 1
  fi
  mkdir -p "$(dirname "$2")"
  if ! download "$1" "$tmp" 2>/dev/null || ! download "$1.sig" "$tmp.sig" 2>/dev/null; then
    err "Failed to download $1"
    status=1
  else
    base64 -d <<<"$SHELLSCRIPT_SIGNING_KEY" > "$tmp.key"
    if gpgv --keyring "$tmp.key" "$tmp.sig" "$tmp" >/dev/null 2>&1; then
      mv "$tmp" "$2"
    else
      err "$1 is not signed by the key of shellscript.download: not used"
      status=1
    fi
  fi
  rm -f "$tmp" "$tmp.sig" "$tmp.key"
  return "$status"
}
# For 'load.sh --export', which writes what installs on another machine what is installed
# here. A script that keeps more than its arguments answers --export itself, with lines of
# bash made of these: the file they go to names the script in $SCRIPT. A path under the
# home is written with $HOME: the other machine may have it elsewhere.
# saved_arguments_file <script>: where the loader keeps the arguments it was last installed with
saved_arguments_file() { echo "${SHELLSCRIPT_DOWNLOADS}/$1.args"; }
# saved_args <script>: those arguments, one per line
saved_args() { cat "$(saved_arguments_file "$1")" 2>/dev/null || true; }
# export_quote <text>: the text quoted for bash, a path under the home with $HOME
export_quote() {
  if [[ "$1" == "$HOME" || "$1" == "$HOME/"* ]]; then
    printf '"$HOME"%q' "${1#"$HOME"}"
  else
    printf '%q' "$1"
  fi
}
# export_load [option...] -- [argument...]: the line that runs load.sh with those options,
# and the script with those arguments
export_load() {
  local line="load.sh" argument
  while [[ $# -gt 0 && "$1" != "--" ]]; do line+=" $1"; shift; done
  [[ $# -eq 0 ]] || shift
  line+=' "$SCRIPT" --'
  for argument in "$@"; do line+=" $(export_quote "$argument")"; done
  printf '%s\n' "$line"
}
# export_file <file>: the lines that write the file again, as it is, with its mode
export_file() {
  printf "shs_file %s %s <<'SHS_FILE'\n" "$(export_quote "$1")" "$(stat -c %a "$1")"
  base64 < "$1"
  printf 'SHS_FILE\n'
}
export -f log err run require_cmd github_auth_header fetch download require_downloader final_url remote_stamp already_installed record_installed github_latest_tag require_script \
  sudo_cmd system_state system_state_add system_state_write system_state_del system_user_add system_state_migrate system_release system_forget \
  saved_arguments_file saved_args export_quote export_load export_file

# Where the scripts this machine has are: in the cache of the user, except a script that
# changes the system (a line SYSTEM_SCRIPT=yes), which is there once for every user,
# owned by root, next to its system state. With --developer, in that folder.
USER_SCRIPTS_DIR="$HOME/.shellscript/downloads"
SYSTEM_SCRIPTS_DIR="${SHELLSCRIPT_SYSTEM_HOME}/scripts"
# The loader is a package too (load.shs), in a folder of its own, out of the cache: what
# clears the cache leaves it. ~/.shellscript/bin/load.sh is a link to it.
LOADER_DIR="$HOME/.shellscript/loader"

# What runs as the user is changed by the user alone: no folder of the loader is writable by
# the group or others (a umask of 002 makes them so; others still read and run what is in
# bin). The cache is the user's alone: it keeps the arguments each script was installed
# with (<script>.args), which may say what others should not see.
chmod go-w "$SHELLSCRIPT_HOME" "$SHELLSCRIPT_BIN" "$SHELLSCRIPT_SHELLRC"
[[ ! -d "$LOADER_DIR" ]] || chmod go-w "$LOADER_DIR"
chmod 700 "$USER_SCRIPTS_DIR"

# script_path <script>: the file of a script, where it is or where it would be
script_path() {
  if [[ -n "$DEVELOPER_PATH" ]]; then printf '%s/%s.sh\n' "$DEVELOPER_PATH" "$1"
  elif [[ "$1" == "load" ]]; then printf '%s/load.sh\n' "$LOADER_DIR"
  elif [[ -f "${SYSTEM_SCRIPTS_DIR}/$1.sh" ]]; then printf '%s/%s.sh\n' "$SYSTEM_SCRIPTS_DIR" "$1"
  else printf '%s/%s.sh\n' "$USER_SCRIPTS_DIR" "$1"; fi
}

# shs_version <file>: the version of a script this machine has, its line '# shs-version:'
# (line 3 of a package); nothing for one an older loader downloaded, with its lib next to it
shs_version() { sed -n '3s/^# shs-version: //p' "$1" 2>/dev/null || true; }
# pin_of <file>: the version a script is pinned at (<script>@<version>), or nothing
pin_of() { cat "${1%.sh}.pin" 2>/dev/null || true; }

# download_package <url> <dir>: the package of a script (.shs), checked: what it unpacks to
# is <dir>/script.sh and <dir>/changelog. It is signed inside (clearsigned): gpgv gives back
# what was signed, and only that. Fails, writing nothing, when it cannot be downloaded,
# is not signed by the key above, or needs a newer loader.
download_package() {
  local url="$1" dir="$2" requires
  if ! command -v gpgv >/dev/null 2>&1; then
    err "gpgv is needed to check the signature of what comes from shellscript.download: install it (apt install gpgv, dnf install gnupg2, apk add gpgv)"
    return 1
  fi
  if ! download "$url" "${dir}/package" 2>/dev/null; then
    err "Failed to download ${url}"
    return 1
  fi
  base64 -d <<<"$SHELLSCRIPT_SIGNING_KEY" > "${dir}/key"
  if ! gpgv --keyring "${dir}/key" --output "${dir}/checked" "${dir}/package" >/dev/null 2>&1 \
      || ! grep -qx '#==> CHANGELOG' "${dir}/checked"; then
    err "${url} is not signed by the key of shellscript.download: not used"
    rm -f "${dir}/package" "${dir}/key" "${dir}/checked"
    return 1
  fi
  requires="$(sed -n '4s/^# shs-requires-loader: //p' "${dir}/checked")"
  if [[ ! "$requires" =~ ^[0-9]+$ ]] || (( requires > LOADER_API )); then
    err "$(basename "$url" .shs) needs a newer load.sh: run 'load.sh --update'"
    rm -f "${dir}/package" "${dir}/key" "${dir}/checked"
    return 1
  fi
  sed '/^#==> CHANGELOG$/,$d' "${dir}/checked" > "${dir}/script.sh"
  sed '1,/^#==> CHANGELOG$/d' "${dir}/checked" > "${dir}/changelog"
  chmod +x "${dir}/script.sh"
  rm -f "${dir}/package" "${dir}/key" "${dir}/checked"
}

# script_names: the scripts this machine has, each once. Not the loader: it is not
# installed, upgraded or listed as they are.
script_names() {
  local dir file
  local -a dirs=("$USER_SCRIPTS_DIR" "$SYSTEM_SCRIPTS_DIR")
  [[ -z "$DEVELOPER_PATH" ]] || dirs=("$DEVELOPER_PATH")
  for dir in "${dirs[@]}"; do
    for file in "$dir"/*.sh; do
      if [[ -f "$file" && "$file" != */load.sh ]]; then basename "$file" .sh; fi
    done
  done | sort -u
}

# link_loader: ~/.shellscript/bin/load.sh, a link to the loader of LOADER_DIR. Put in
# place in one step, so the loader that runs is not disturbed.
link_loader() {
  ln -sfn ../loader/load.sh "${SHELLSCRIPT_BIN}/.load.sh.link"
  mv -f "${SHELLSCRIPT_BIN}/.load.sh.link" "${SHELLSCRIPT_BIN}/load.sh"
}

# published_versions <file>: versions.txt, signed: the version of each script published.
# A copy stays in the cache, where the completion finds the scripts this machine has not.
published_versions() {
  download_signed "https://shellscript.download/scripts/versions.txt" "$1" || return 1
  cp "$1" "${USER_SCRIPTS_DIR}/versions.txt"
}

# installed_state <script>: prints the installed version of what a script installs, or
# "yes" when it has no version to show, and nothing when it is not on this machine.
# It reads the manifest of the script, the one 'load.sh remove' uses, so it knows only
# the scripts that were downloaded (or, with --developer, that are in that folder):
#   - a command of BIN_FILES is in ~/.shellscript/bin, or SHELLRC_FILE exists
#   - else a folder of FOLDERS has something in it, for a script that declares neither,
#     or that records there what it installed on the system (UNINSTALL_CMD)
# The version is where <folder>/current points, for a folder under ~/.shellscript: in a
# folder of the tool itself, such a link is not ours to read (~/.nvm/current is a Node).
# script_manifest <script>: prints the manifest of a script this machine has, or nothing
script_manifest() {
  local name="$1" file manifest pin
  file="$(script_path "$name")"
  [[ -f "$file" ]] || return 0
  # Asking for the manifest runs the script: one that does not know --manifest would do
  # what it does by default, which is to install
  grep -q -- '--manifest' "$file" || return 0
  # At the version it is pinned at: without @, the loader would follow the latest again
  pin="$(pin_of "$file")"
  manifest="$("$LOADER_SELF" ${DEVELOPER_PATH:+--developer "$DEVELOPER_PATH"} "${name}${pin:+@${pin}}" -- --manifest 2>/dev/null)" || return 0
  [[ "$manifest" == *"FOLDERS="* ]] || return 0
  printf '%s\n' "$manifest"
}

installed_state() {
  local name="$1"
  local manifest bins shellrc folders hook item found="" version=""
  manifest="$(script_manifest "$name")"
  [[ -n "$manifest" ]] || return 0

  bins="$(sed -n 's/^BIN_FILES=//p' <<<"$manifest")"
  shellrc="$(sed -n 's/^SHELLRC_FILE=//p' <<<"$manifest")"
  folders="$(sed -n 's/^FOLDERS=//p' <<<"$manifest")"
  hook="$(sed -n 's/^UNINSTALL_CMD=//p' <<<"$manifest")"
  shellrc="${shellrc//\$HOME/$HOME}"
  folders="${folders//\$HOME/$HOME}"

  for item in $bins; do
    if [[ -e "$HOME/.shellscript/bin/${item}" ]]; then found=yes; fi
  done
  if [[ -n "$shellrc" && -e "$shellrc" ]]; then found=yes; fi
  # A script whose system half this user installed: it keeps nothing in the home
  if grep -qsxF "$(id -un)" "$(system_state "$name")/installed-by"; then found=yes; fi
  if [[ -z "$found" && ( -n "$hook" || ( -z "$bins" && -z "$shellrc" ) ) ]]; then
    for item in $folders; do
      if [[ -d "$item" && -n "$(ls -A "$item" 2>/dev/null)" ]]; then found=yes; fi
    done
  fi
  [[ -n "$found" ]] || return 0

  for item in $folders; do
    if [[ "$item" == "$HOME/.shellscript/"* && -L "${item}/current" ]]; then
      version="$(basename "$(readlink "${item}/current")")"
    fi
  done
  printf '%s\n' "${version:-yes}"
}

LIST_FORMAT="%-16s %-10s %s\n"

list_scripts() {
  local url="https://shellscript.download/list.json"
  local json name desc
  if command -v curl >/dev/null 2>&1; then
    json=$(curl -fsSL "${url}") || { echo "Error: Failed to download list.json" >&2; exit 3; }
  elif command -v wget >/dev/null 2>&1; then
    json=$(wget -qO- "${url}") || { echo "Error: Failed to download list.json" >&2; exit 3; }
  else
    echo "Error: Neither curl nor wget is installed." >&2
    exit 3
  fi

  # list.json has one "name" and one "description" per line, in that order
  # shellcheck disable=SC2059  # the format is a constant
  printf "$LIST_FORMAT" "SCRIPT" "INSTALLED" "DESCRIPTION"
  printf "$LIST_FORMAT" "----------------" "----------" "-----------"
  while IFS= read -r line; do
    case "$line" in
      *'"name":'*)
        name="$(sed 's/^ *"name": *"\(.*\)",\{0,1\}$/\1/' <<<"$line")"
        ;;
      *'"description":'*)
        desc="$(sed 's/^ *"description": *"\(.*\)",\{0,1\}$/\1/; s/\\"/"/g' <<<"$line")"
        printf "$LIST_FORMAT" "$name" "$(installed_state "$name")" "${desc#"${name}.sh: "}"
        ;;
    esac
  done <<<"$json"
}

# system_users <script>: who installed the system half of a script, "jg,alice", or nothing
system_users() {
  local file
  file="$(system_state "$1")/installed-by"
  [[ ! -s "$file" ]] || paste -sd, - < "$file"
}

# What is installed, from the scripts this machine has: it needs no network. WHERE says
# whether it is the user's alone, or on the system, for every user (a script with
# SYSTEM_SCRIPT=yes); what another user installed there is listed too: "system (by jg)".
# SCRIPT VERSION is the version of the script itself, @<version> when it is pinned, and
# "-" for one an older loader downloaded.
INSTALLED_FORMAT="%-16s %-10s %-8s %-14s %s\n"
list_installed() {
  local file name state where users desc version pin any=""
  while IFS= read -r name <&3; do
    file="$(script_path "$name")"
    where="user"
    grep -qx 'SYSTEM_SCRIPT=yes' "$file" && where="system"
    state="$(installed_state "$name")"
    if [[ -z "$state" ]]; then
      users="$(system_users "$name")"
      [[ -z "$users" ]] || { state="yes"; where="system (by ${users})"; }
    fi
    [[ -n "$state" ]] || continue
    if [[ -z "$any" ]]; then
      # shellcheck disable=SC2059  # the format is a constant
      printf "$INSTALLED_FORMAT" "SCRIPT" "INSTALLED" "WHERE" "SCRIPT VERSION" "DESCRIPTION"
      printf "$INSTALLED_FORMAT" "----------------" "----------" "--------" "--------------" "-----------"
      any=yes
    fi
    desc="$(sed -n '2s/^# *//p' "$file")"
    version="$(shs_version "$file")"
    pin="$(pin_of "$file")"
    [[ -z "$pin" ]] || version="@${pin}"
    printf "$INSTALLED_FORMAT" "$name" "$state" "$where" "${version:--}" "${desc#"${name}.sh: "}"
  done 3< <(script_names)
  [[ -n "$any" ]] || echo "Nothing installed with load.sh on this machine." >&2
}

# 'load.sh --completion': the bash completion of load.sh, written by this loader; nothing
# is downloaded. It lists nothing: at each Tab it reads what this machine has. Before --,
# the options of the loader and the scripts: those in the cache, on the system, and the
# ones published when the loader last looked (versions.txt in the cache). After --, the
# options of the script: the lines of its usage that start with "-", read from its file,
# which is not run, or, for a script this machine does not have, from completion.txt in
# the cache (the same lines of each script published, which --update downloads). So it
# changes only with the options of the loader, and completes the version of each script
# this machine has.
install_completion() {
  local dest="$HOME/.shellscript/shellrc/01-load-completion.sh"
  mkdir -p "$(dirname "$dest")"
  cat > "${dest}.new" <<'COMPLETION'
#!/usr/bin/env bash
# load-completion.sh: Bash completion for load.sh, written by 'load.sh --completion'. It
# lists nothing: at each Tab it reads the scripts, and after -- their options.

# Bash-only: skip silently when sourced from other shells (zsh, dash, ...)
[ -n "${BASH_VERSION:-}" ] || return 0 2>/dev/null || exit 0

# _load_sh_options <file>: the options of a script, the lines of its usage (print_usage)
# that start with "-"
_load_sh_options() {
  awk '
    /^[[:space:]]*print_usage\(\)[[:space:]]*\{/ { in_usage = 1; next }
    in_usage && /cat[[:space:]]*<<'"'"'?USAGE'"'"'?/ { in_text = 1; next }
    in_text && /^[[:space:]]*USAGE[[:space:]]*$/ { exit }
    in_text && /^[[:space:]]+-/ {
      line = " " $0
      while (match(line, /[^[:alnum:]_]--?[[:alnum:]_-]+/)) {
        print substr(line, RSTART + 1, RLENGTH - 1)
        line = substr(line, RSTART + RLENGTH)
      }
    }' "$1" 2>/dev/null | LC_ALL=C sort -u
}

_load_sh_completion() {
  local cur="${COMP_WORDS[COMP_CWORD]}" home="$HOME/.shellscript"
  local system="${SHELLSCRIPT_SYSTEM_HOME:-/var/lib/shellscript}/scripts" script="" args="" words file i
  # The script: the first word that is not an option, nor the path of --developer. What
  # follows -- is for the script.
  for ((i = 1; i < COMP_CWORD; i++)); do
    case "${COMP_WORDS[i]}" in
      --) args=yes; break ;;
      --developer) i=$((i + 1)) ;;
      -*) ;;
      *) [[ -n "$script" ]] || script="${COMP_WORDS[i]%%@*}" ;;
    esac
  done
  if [[ -z "$args" ]]; then
    words="$(_load_sh_options "${home}/bin/load.sh")"
    if [[ -n "$script" ]]; then
      words+=" --"
    else
      for file in "${home}"/downloads/*.sh "${system}"/*.sh; do
        [[ ! -f "$file" ]] || words+=" $(basename "$file" .sh)"
      done
      words+=" $(awk '{ print $1 }' "${home}/downloads/versions.txt" 2>/dev/null)"
    fi
  elif [[ -n "$script" ]]; then
    file="${system}/${script}.sh"
    [[ -f "$file" ]] || file="${home}/downloads/${script}.sh"
    [[ "$script" != "load" ]] || file="${home}/bin/load.sh"
    if [[ -f "$file" ]]; then
      words="$(_load_sh_options "$file")"
    else
      words="$(awk -v name="$script" '$1 == name { $1 = ""; print }' "${home}/downloads/completion.txt" 2>/dev/null)"
    fi
  fi
  mapfile -t COMPREPLY < <(compgen -W "$(tr ' ' '\n' <<<"$words" | sort -u)" -- "$cur")
}

complete -F _load_sh_completion load.sh shs
COMPLETION
  mv -f "${dest}.new" "$dest"
  echo "Installed: ${dest}"
}

# latest_of <script> <versions.txt>: the version of a script published, or nothing
latest_of() { awk -v name="$1" '$1 == name { print $2 }' "$2"; }

# 'load.sh --outdated': the loader and the scripts this machine has with a newer version
# published, which is what --update downloads. Only versions.txt is downloaded. A pinned script is listed,
# and --update keeps it; one an older loader downloaded has no version ("-").
OUTDATED_FORMAT="%-16s %-14s %-14s %s\n"
list_outdated() {
  local versions name file have latest note any=""
  versions="$(mktemp -d)"
  published_versions "${versions}/versions.txt" || { rm -rf "$versions"; exit 3; }
  while IFS= read -r name <&3; do
    file="$(script_path "$name")"
    have="$(shs_version "$file")"
    latest="$(latest_of "$name" "${versions}/versions.txt")"
    # Not published (any more): there is nothing newer to have
    [[ -n "$latest" && "$have" != "$latest" ]] || continue
    note=""
    [[ -z "$(pin_of "$file")" ]] || note="pinned, kept by --update"
    if [[ -z "$any" ]]; then
      # shellcheck disable=SC2059  # the format is a constant
      printf "$OUTDATED_FORMAT" "SCRIPT" "HAVE" "LATEST" "NOTE"
      # shellcheck disable=SC2059
      printf "$OUTDATED_FORMAT" "----------------" "--------------" "--------------" "----"
      any=yes
    fi
    # shellcheck disable=SC2059
    printf "$OUTDATED_FORMAT" "$name" "${have:--}" "$latest" "$note"
  done 3< <(echo load; script_names)
  rm -rf "$versions"
  [[ -n "$any" ]] || echo "Every script on this machine is up to date." >&2
}

if [[ "${LIST}" == true ]]; then
  list_scripts
  exit 0
fi

if [[ "${INSTALLED}" == true ]]; then
  list_installed
  exit 0
fi

if [[ "${OUTDATED}" == true ]]; then
  [[ -z "$DEVELOPER_PATH" ]] || { echo "Error: --outdated compares with what is published, not with --developer" >&2; exit 2; }
  list_outdated
  exit 0
fi

# 'load.sh --update' without a script: the loader, its completion and every script this
# machine has downloaded. Nothing is run: a tool is brought to a newer version by running
# its script, which this does not do. Which scripts have a newer version is in one file,
# versions.txt: only those are downloaded, and a pinned one (<script>@<version>) is not.
# shellcheck disable=SC2059  # the format is a constant
update_all() {
  local home="$HOME/.shellscript"
  local loader="${home}/bin/load.sh" file name before have latest pin state code update="--update"
  local format="%-22s %s\n"
  [[ "$UPDATE_SYSTEM" != true ]] || update="--update-system"

  # A loader installed before its folder: what it downloaded as a script goes, and its
  # file is the loader of that folder (the first update below brings the package)
  rm -f "${USER_SCRIPTS_DIR}/load.sh" "${USER_SCRIPTS_DIR}/load.changelog" "${USER_SCRIPTS_DIR}/load.pin"
  if [[ ! -L "$loader" && -f "${LOADER_DIR}/load.sh" ]]; then link_loader; fi
  # shs, the shortcut for load.sh, for a loader installed before it: a link, by its name.
  # A command already named shs is left alone.
  if [[ ! -e "${home}/bin/shs" && ! -L "${home}/bin/shs" ]]; then
    ln -s load.sh "${home}/bin/shs"
    printf "$format" "shs" "created, a shortcut for load.sh"
  fi

  local versions
  versions="$(mktemp -d)"
  published_versions "${versions}/versions.txt" 2>/dev/null || : >"${versions}/versions.txt"
  # The options of each script published, for the completion of the ones this machine
  # does not have; the one there stays when it cannot be downloaded
  download_signed "https://shellscript.download/scripts/completion.txt" "${USER_SCRIPTS_DIR}/completion.txt" 2>/dev/null || true

  # The loader first, then each script, through the loader just updated: one with a newer
  # version, or none (an older loader downloaded it); "updated" is a file that changed.
  # One shared on the system may move, with --update-system: it is read wherever it is.
  while IFS= read -r name <&3; do
    file="$(script_path "$name")"
    # Not there: the loader of a machine installed before its folder
    before="$(cksum 2>/dev/null < "$file" || true)"
    have="$(shs_version "$file")"
    pin="$(pin_of "$file")"
    latest="$(latest_of "$name" "${versions}/versions.txt")"
    if [[ -n "$pin" ]]; then
      printf "$format" "${name}.sh" "pinned at ${pin}, kept"
      continue
    fi
    if [[ -z "$latest" ]]; then
      # A script that left the catalog, or a download that failed: the same answer
      printf "$format" "${name}.sh" "could not be downloaded, kept as it is"
      continue
    fi
    if [[ "$have" == "$latest" ]]; then
      printf "$format" "${name}.sh" "up to date"
      continue
    fi
    code=0
    "$loader" "$update" --dont-run "$name" >/dev/null 2>&1 || code=$?
    if [[ "$code" == 0 ]]; then
      file="$(script_path "$name")"
      if [[ "$(cksum < "$file")" == "$before" ]]; then
        printf "$format" "${name}.sh" "up to date"
        continue
      fi
      latest="$(shs_version "$file")"
      printf "$format" "${name}.sh" "updated${have:+ from ${have}}${latest:+ to ${latest}}"
      # What changed since the version it had: the lines of the changelog before it
      if [[ -n "$have" ]]; then
        sed "/^${have//./\\.}:/,\$d; s/^/    /" "${file%.sh}.changelog" 2>/dev/null || true
      fi
    elif [[ "$code" == 4 ]]; then
      printf "$format" "${name}.sh" "skipped, use 'load.sh --update-system' to update: requires admin"
    else
      printf "$format" "${name}.sh" "could not be downloaded, kept as it is"
    fi
  done 3< <(echo load; script_names)
  rm -rf "$versions"

  # The shell init: 00-setup.sh and the blocks of the rc file, written by the installer
  # as when the loader was installed. Only that part of it: the loader is updated above.
  local installer output
  installer="$(mktemp -d)"
  if download_signed "https://shellscript.download/install/loader" "${installer}/loader" 2>/dev/null \
      && output="$(sh "${installer}/loader" --shell-init 2>/dev/null)"; then
    # Its last line: updated, or up to date
    printf "$format" "shell init" "${output##*$'\n'}"
  else
    printf "$format" "shell init" "could not be written, kept as it is"
  fi
  rm -rf "$installer"

  # The completion, written by the loader it completes, now the latest
  before="$(cksum < "${home}/shellrc/01-load-completion.sh" 2>/dev/null || true)"
  if "$loader" --completion >/dev/null 2>&1; then
    state="updated"
    [[ "$(cksum < "${home}/shellrc/01-load-completion.sh")" != "$before" ]] || state="up to date"
    printf "$format" "completion" "$state"
  else
    printf "$format" "completion" "could not be written, kept as it is"
  fi

  remove_unused_lib "$USER_SCRIPTS_DIR" ""
  if [[ "$UPDATE_SYSTEM" == true ]]; then remove_unused_lib "$SYSTEM_SCRIPTS_DIR" "$(sudo_cmd)"; fi
}

# remove_unused_lib <folder> <root_cmd>: the lib folder an older loader kept next to its
# scripts, once none of them sources a file there any more: a package has its lib in it
remove_unused_lib() {
  local dir="$1" root_cmd="$2" file
  [[ -d "${dir}/lib" ]] || return 0
  for file in "$dir"/*.sh; do
    # shellcheck disable=SC2016  # the line itself, $ included
    if [[ -f "$file" ]] && grep -qx 'source "\$SHARED_LIB"' "$file"; then return 0; fi
  done
  $root_cmd rm -rf "${dir}/lib"
}

# upgrade_state <script>: what --upgrade and --export do with it. "installed"; "no" when its
# manifest says UPGRADE=no; "by <users>" when it is installed on the system by other users
# alone; nothing when it is not installed.
upgrade_state() {
  local users
  if grep -qx 'UPGRADE=no' <<<"$(script_manifest "$1")"; then echo no; return 0; fi
  if [[ -n "$(installed_state "$1")" ]]; then echo installed; return 0; fi
  users="$(system_users "$1")"
  [[ -z "$users" ]] || echo "by ${users}"
}

# 'load.sh --upgrade [script]': installs again what is installed, each script with the
# arguments it was last installed with. A script says in its manifest when that is not
# something to do to it (UPGRADE=no): its arguments are commands, not what to install.
upgrade_installed() {
  local only="$1"
  local name state saved users pin upgraded="" failed="" left="" any=""
  local -a arguments

  while IFS= read -r name <&3; do
    [[ -z "$only" || "$only" == "$name" ]] || continue
    state="$(upgrade_state "$name")"
    case "$state" in
      no)
        [[ -z "$only" ]] || { echo "${name} cannot be upgraded this way: run it with what you want it to do." >&2; return 1; }
        continue
        ;;
      "by "*)
        # What another user installed on the system is that user's to upgrade
        users="${state#by }"
        [[ -z "$only" ]] || { echo "${name} is installed system-wide by ${users}: upgraded by them, or install it yourself with 'load.sh ${name}'." >&2; return 1; }
        left+=" ${name} (by ${users})"
        continue
        ;;
      "")
        [[ -z "$only" ]] || { echo "${name} is not installed: install it with 'load.sh ${name}'." >&2; return 1; }
        continue
        ;;
    esac

    any=yes
    arguments=()
    saved="$(saved_arguments_file "$name")"
    if [[ -f "$saved" ]]; then
      mapfile -t arguments < "$saved"
      echo "== ${name}: ${arguments[*]:-(no arguments)}"
    else
      echo "== ${name}: installed before the arguments were kept, with the defaults"
    fi
    # A pinned script is installed again at its version: without @ it would follow the latest
    pin="$(pin_of "$(script_path "$name")")"
    if "$LOADER_SELF" ${DEVELOPER_PATH:+--developer "$DEVELOPER_PATH"} "${name}${pin:+@${pin}}" -- ${arguments[@]+"${arguments[@]}"}; then
      upgraded+=" ${name}"
    else
      failed+=" ${name}"
    fi
  done 3< <(script_names)

  [[ -z "$left" ]] || echo "Installed system-wide by another user, left to them:${left}"
  if [[ -z "$any" ]]; then
    [[ -z "$only" ]] || { echo "No such script on this machine: ${only}" >&2; return 1; }
    [[ -n "$left" ]] || echo "Nothing installed with load.sh on this machine." >&2
    return 0
  fi
  echo
  echo "Upgraded:${upgraded:- none}"
  [[ -z "$failed" ]] || { echo "Failed:${failed}" >&2; return 1; }
}

if [[ "${UPGRADE}" == true ]]; then
  upgrade_installed "${SCRIPT_NAME}"
  exit $?
fi

# 'load.sh --export <file> [script]': writes to the file what installs, on another machine,
# what --upgrade installs again here, the same way: each script with its arguments, at the
# version it is pinned at. A script that keeps more than its arguments (more versions of a
# tool, files of its own) writes its part itself, answering --export. The file stops at the
# first install that fails: run it again once that is fixed.
export_installed() {
  local file="$1" only="$2" name state pin script errors failed="" any=""
  local -a arguments
  : > "$file" && chmod 600 "$file" || return 1
  errors="$(mktemp)"
  {
    cat <<HEADER
#!/usr/bin/env bash
# Made by 'load.sh --export' on $(date +%Y-%m-%d): installs what that machine had installed
# with load.sh, the same way. Run it on another machine: bash <this file>
# It has the arguments and the files of those installs: keep it to yourself.
set -euo pipefail
export PATH="\$HOME/.shellscript/bin:\$PATH"
if ! command -v load.sh >/dev/null 2>&1; then
  if command -v curl >/dev/null 2>&1; then
    /bin/bash -c "\$(curl -fsSL https://shellscript.download/install/loader)"
  else
    /bin/bash -c "\$(wget -qO- https://shellscript.download/install/loader)"
  fi
fi
# shs_file <file> <mode>: writes the file from the base64 that follows
shs_file() { mkdir -p "\$(dirname "\$1")"; base64 -d > "\$1"; chmod "\$2" "\$1"; }
HEADER
    while IFS= read -r name <&3; do
      [[ -z "$only" || "$only" == "$name" ]] || continue
      state="$(upgrade_state "$name")"
      if [[ "$state" == no ]]; then
        [[ -n "$(installed_state "$name")" ]] || continue
        [[ -z "$only" ]] || { echo "${name} cannot be exported: its arguments are commands, not what to install." >&2; rm -f "$errors"; return 1; }
        printf '\n# %s: left out, its arguments are commands and not what to install\n' "$name"
        continue
      fi
      [[ "$state" == installed ]] || continue
      any=yes
      echo "== ${name}" >&2
      pin="$(pin_of "$(script_path "$name")")"
      script="${name}${pin:+@${pin}}"
      printf '\n# %s\nSCRIPT=%s\n' "$name" "$script"
      if grep -q -- '--export' "$(script_path "$name")"; then
        if ! "$LOADER_SELF" ${DEVELOPER_PATH:+--developer "$DEVELOPER_PATH"} "$script" -- --export 2>"$errors"; then
          failed+=" ${name}"
          sed 's/^/    /' "$errors" >&2
        fi
      else
        mapfile -t arguments < <(saved_args "$name")
        export_load -- ${arguments[@]+"${arguments[@]}"}
      fi
    done 3< <(script_names)
  } > "$file" || { rm -f "$errors"; return 1; }
  rm -f "$errors"
  if [[ -z "$any" ]]; then
    [[ -z "$only" ]] || { echo "${only} is not installed: nothing to export." >&2; return 1; }
    echo "Nothing installed with load.sh on this machine." >&2
  fi
  [[ -z "$failed" ]] || { echo "Could not export:${failed}" >&2; return 1; }
  echo "Written to ${file}: copy it to the other machine and run it there with bash." >&2
}

if [[ -n "${EXPORT_FILE}" ]]; then
  export_installed "${EXPORT_FILE}" "${SCRIPT_NAME}"
  exit $?
fi

if [[ "${UPDATE}" == true && -z "${SCRIPT_NAME}" ]]; then
  if [[ -n "${DEVELOPER_PATH}" ]]; then
    echo "Error: --update or --update-system without a script downloads what is published: not with --developer." >&2
    exit 2
  fi
  update_all
  exit 0
fi

if [[ "${COMPLETION}" == true ]]; then
  install_completion
  exit 0
fi

# 'load.sh --changelog <script>': the changelog of the version this machine has, or of the
# one published when it has none
if [[ "${CHANGELOG}" == true ]]; then
  if [[ -z "${SCRIPT_NAME}" ]]; then
    echo "Error: --changelog needs a script: load.sh --changelog <script>" >&2
    exit 2
  fi
  file="$(script_path "$SCRIPT_NAME")"
  if [[ -f "${file%.sh}.changelog" ]]; then
    cat "${file%.sh}.changelog"
    exit 0
  fi
  if [[ -n "${DEVELOPER_PATH}" ]]; then
    echo "Error: a script of --developer has no changelog: the build makes it, from git" >&2
    exit 1
  fi
  CHANGELOG_DIR="$(mktemp -d)"
  trap 'rm -rf "$CHANGELOG_DIR"' EXIT
  download_signed "https://shellscript.download/scripts/${SCRIPT_NAME}.changelog.txt" "${CHANGELOG_DIR}/changelog" || exit 3
  cat "${CHANGELOG_DIR}/changelog"
  exit 0
fi

if [[ -z "${SCRIPT_NAME}" ]]; then
  echo "Error: <script> is required." >&2
  echo >&2
  print_usage >&2
  exit 2
fi
if [[ -n "${DEVELOPER_PATH}" ]]; then
  DEST_PATH="${DEVELOPER_PATH}/${SCRIPT_NAME}.sh"
  if [[ ! -f "${DEST_PATH}" ]]; then
    echo "Error: Developer script not found: ${DEST_PATH}" >&2
    exit 3
  fi
else
  # A script that changes the system (SYSTEM_SCRIPT=yes) is there once for every user,
  # owned by root (script_path); any other one is in the cache of the user. Next to it,
  # <script>.changelog, and <script>.pin when it is pinned. The loader, in its folder.
  DEST_DIR="$USER_SCRIPTS_DIR"
  [[ "$SCRIPT_NAME" != "load" ]] || DEST_DIR="$LOADER_DIR"
  DEST_PATH="$(script_path "$SCRIPT_NAME")"
  USER_PATH="${DEST_DIR}/${SCRIPT_NAME}.sh"
  SYSTEM_PATH="${SYSTEM_SCRIPTS_DIR}/${SCRIPT_NAME}.sh"

  # shared_lib_of <script>: the file a script of an older loader shares with other
  # scripts (public/scripts/lib), named by its SHARED_LIB line, or nothing. A package has
  # it inside.
  shared_lib_of() { sed -n 's|^SHARED_LIB=.*/\(lib/[a-z0-9-]*\.sh\)"$|\1|p' "$1"; }
  # same_file <a> <b>: both there, with the same content (cksum: no diffutils needed)
  same_file() { [[ -f "$1" && -f "$2" && "$(cksum < "$1")" == "$(cksum < "$2")" ]]; }

  # set_pin <script file> [version]: the version it is pinned at, or none. With sudo for
  # a script shared on the system.
  set_pin() {
    local pin_file="${1%.sh}.pin" root_cmd=""
    if [[ "$1" == "$SYSTEM_PATH" ]]; then
      root_cmd="$(sudo_cmd)"
      [[ -z "$root_cmd" ]] || require_cmd sudo
    fi
    if [[ -n "${2:-}" ]]; then
      [[ "$(pin_of "$1")" == "$2" ]] || printf '%s\n' "$2" | $root_cmd tee "$pin_file" >/dev/null
    elif [[ -f "$pin_file" ]]; then
      $root_cmd rm -f "$pin_file"
    fi
  }

  # A system script just downloaded, and checked, in NEW_DIR. Nothing is written when it
  # is the one this machine has. Otherwise it goes where every user has it, with sudo:
  # on its first install, and with --update-system; --update never calls sudo, and says
  # what it skipped (exit 4 with --dont-run, for update_all).
  share_downloaded() {
    local current="$SYSTEM_PATH" root_cmd
    root_cmd="$(sudo_cmd)"
    # One in the cache of the user, from before, until it is shared
    [[ -f "$current" ]] || current="$USER_PATH"
    if same_file "${NEW_DIR}/script.sh" "$current"; then
      if [[ "$current" == "$SYSTEM_PATH" ]]; then
        rm -f "$USER_PATH" "${USER_PATH%.sh}.changelog" "${USER_PATH%.sh}.pin"
        DEST_PATH="$SYSTEM_PATH"
        return 0
      fi
      if [[ -n "$root_cmd" && "$UPDATE_SYSTEM" != true ]]; then
        DEST_PATH="$USER_PATH"
        return 0
      fi
    elif [[ -n "$root_cmd" && "$UPDATE" == true && "$UPDATE_SYSTEM" != true && -f "$current" ]]; then
      echo "${SCRIPT_NAME}.sh has a newer version, for every user of this machine: 'load.sh --update-system' updates it (requires admin)." >&2
      [[ "$DONT_RUN" != true ]] || exit 4
      DEST_PATH="$current"
      return 0
    fi
    [[ -z "$root_cmd" ]] || require_cmd sudo
    echo "Sharing ${SCRIPT_NAME}.sh with every user of this machine: ${SYSTEM_SCRIPTS_DIR}" >&2
    $root_cmd install -D -m 755 "${NEW_DIR}/script.sh" "$SYSTEM_PATH" || exit 3
    $root_cmd install -D -m 644 "${NEW_DIR}/changelog" "${SYSTEM_PATH%.sh}.changelog" || exit 3
    rm -f "$USER_PATH" "${USER_PATH%.sh}.changelog" "${USER_PATH%.sh}.pin"
    DEST_PATH="$SYSTEM_PATH"
  }

  # The version to have: the one given (@); with --update, the one it is pinned at;
  # otherwise the latest
  pinned="$(pin_of "$DEST_PATH")"
  want="$PIN"
  [[ -n "$want" || "$UPDATE" != true ]] || want="$pinned"
  have="$(shs_version "$DEST_PATH")"
  URL="https://shellscript.download/scripts/${SCRIPT_NAME}${want:+@${want}}.shs"

  fetch=""
  if [[ "${UPDATE}" == true || ! -f "${DEST_PATH}" ]]; then
    fetch=yes
  elif [[ -n "$PIN" && "$PIN" != "$have" ]]; then
    fetch=yes
  elif [[ -z "$PIN" && -n "$pinned" ]]; then
    # Pinned, and asked for without a version: it follows the latest again
    fetch=yes
  elif [[ -z "$have" ]]; then
    # Downloaded by an older loader, the file it shares next to it: missing, it is the
    # package that brings it now
    shared_lib="$(shared_lib_of "${DEST_PATH}")"
    [[ -z "${shared_lib}" || -f "$(dirname "${DEST_PATH}")/${shared_lib}" ]] || fetch=yes
  fi

  if [[ -n "$fetch" ]]; then
    # Downloaded and checked before anything is replaced
    echo "Fetching: ${URL}" >&2
    NEW_DIR="$(mktemp -d)"
    trap 'rm -rf "$NEW_DIR"' EXIT
    download_package "${URL}" "${NEW_DIR}" || exit 3
    # A loader older than its folder (LOADER_DIR) knows nothing of its pin: its --update
    # would replace it by the latest, and the link by a file
    if [[ "$SCRIPT_NAME" == "load" && -n "$PIN" ]] && ! grep -q '^LOADER_DIR=' "${NEW_DIR}/script.sh"; then
      echo "Error: load@${PIN} cannot be pinned: only a loader that keeps itself in ${LOADER_DIR} keeps its pin" >&2
      exit 3
    fi
    if grep -qx 'SYSTEM_SCRIPT=yes' "${NEW_DIR}/script.sh"; then
      share_downloaded
    else
      mkdir -p "${DEST_DIR}"
      mv "${NEW_DIR}/script.sh" "$USER_PATH"
      mv "${NEW_DIR}/changelog" "${USER_PATH%.sh}.changelog"
      DEST_PATH="$USER_PATH"
      [[ "$SCRIPT_NAME" != "load" ]] || link_loader
    fi
  fi

  # Pinned with @, kept by --update, and no longer without @
  if [[ -n "$PIN" ]]; then
    set_pin "$DEST_PATH" "$PIN"
  elif [[ "${UPDATE}" != true ]]; then
    set_pin "$DEST_PATH"
  fi
fi
# What the scripts install to ${SHELLSCRIPT_BIN} must be found by the ones that run next
case ":${PATH}:" in
  *":${SHELLSCRIPT_BIN}:"*) ;;
  *) PATH="${SHELLSCRIPT_BIN}:${PATH}" ;;
esac
export PATH

if [[ "${DONT_RUN}" == true ]]; then
  echo "Script ensured at: ${DEST_PATH}" >&2
  exit 0
fi

echo ">_ ${SCRIPT_NAME}.sh" >&2
echo >&2

# Execute the script with passed arguments
status=0
"${DEST_PATH}" ${ARGS[@]+"${ARGS[@]}"} || status=$?

# Keep the arguments of an install that worked, for 'load.sh --upgrade' to install again
# the same way. Not what only asks or tries (--help, --manifest, --export, --dry-run), not
# 'remove', not a working copy run with --developer, and not with --keep-args.
if [[ "$status" == "0" && -z "${DEVELOPER_PATH}" && "${SCRIPT_NAME}" != "remove" && "$KEEP_ARGS" != true ]]; then
  keep=yes
  for argument in ${ARGS[@]+"${ARGS[@]}"}; do
    case "$argument" in -h|--help|--manifest|--export|--dry-run) keep="" ;; esac
  done
  if [[ -n "$keep" ]]; then
    printf '%s\n' ${ARGS[@]+"${ARGS[@]}"} > "$(saved_arguments_file "${SCRIPT_NAME}")"
    # printf with no argument still writes an empty line
    [[ ${#ARGS[@]} -gt 0 ]] || : > "$(saved_arguments_file "${SCRIPT_NAME}")"
  fi
fi
exit "$status"


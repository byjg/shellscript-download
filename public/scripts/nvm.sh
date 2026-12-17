#!/usr/bin/env bash
# nvm.sh: Install Node Version Manager (NVM) and set up a shell init snippet

set -euo pipefail


print_usage() {
  cat <<'USAGE'
load.sh nvm -- [options]

Installs NVM and writes a shell init snippet under $HOME/.shellscript/shellrc/nvm-init.sh.

Options:
  -h, --help    Show this help and exit
  --auto-use    In an interactive shell, run "nvm use" on entering a folder whose
                .nvmrc (in it or above it) asks for another Node, and go back to
                the default Node on leaving it. When that version is not installed,
                it shows the "nvm install" command and asks whether to run it.
                Kept while the last install had it: install again without it to
                turn it off. SHELLSCRIPT_AUTO_VERSION=0 turns it off for a shell.
  --dry-run     Print actions without executing them
  --manifest    Print installation manifest and exit
  --export      Print what installs again, on another machine, NVM with the arguments
                of the last install, the Node versions installed with it and its
                aliases (default): what 'load.sh --export' writes

Examples:
  load.sh nvm
  load.sh nvm -- --auto-use
  load.sh nvm -- --dry-run
USAGE
}

print_manifest() {
  cat <<'MANIFEST'
BIN_FILES=
FOLDERS=$HOME/.nvm
SHELLRC_FILE=$HOME/.shellscript/shellrc/nvm-init.sh
MANIFEST
}

# export_nvm: NVM as it was last installed, then, through it, its Node versions and aliases
export_nvm() {
  local -a saved=()
  local dir file
  mapfile -t saved < <(saved_args nvm)
  export_load -- ${saved[@]+"${saved[@]}"}
  for dir in "$HOME/.nvm/versions/node"/v*/; do
    [[ -d "$dir" ]] || continue
    printf "bash -c '. \"\$HOME/.nvm/nvm.sh\" && nvm install %s'\n" "$(basename "$dir")"
  done
  for file in "$HOME/.nvm/alias"/*; do
    [[ -f "$file" ]] || continue
    printf "bash -c '. \"\$HOME/.nvm/nvm.sh\" && nvm alias %q %q'\n" "$(basename "$file")" "$(cat "$file")"
  done
}

# Parse flags
DRY_RUN=0
AUTO_USE=0
while [[ ${1-} ]]; do
  case "$1" in
    -h|--help) print_usage; exit 0 ;;
    --manifest) print_manifest; exit 0 ;;
    --export) export_nvm; exit 0 ;;
    --dry-run) DRY_RUN=1 ;;
    --auto-use) AUTO_USE=1 ;;
    *) err "Unknown option: $1"; print_usage; exit 2 ;;
  esac
  shift || true
done

# Preconditions
require_downloader

remove_nvm_lines() {
  local files=(~/.bashrc ~/.bash_profile ~/.profile ~/.zshrc ~/.zprofile)
  for file in "${files[@]}"; do
    if [[ -f "$file" ]]; then
      # Only remove the last up-to-3 lines if they contain NVM_DIR marker
      if tail -n 3 "$file" 2>/dev/null | grep -q "NVM_DIR"; then
        log "Cleaning trailing NVM lines from $file"
        run "sed -i -e :a -e '\$d;N;2,3ba' -e 'P;D' \"$file\""
      fi
    fi
  done
}

# Install NVM
# Using the official installer; see https://github.com/nvm-sh/nvm
# A loader older than github_latest_tag does not have it: the GitHub API answers
if declare -F github_latest_tag >/dev/null; then
  NVM_VERSION=$(github_latest_tag nvm-sh/nvm)
else
  NVM_VERSION=$(fetch https://api.github.com/repos/nvm-sh/nvm/releases/latest | grep '"tag_name"' | sed 's/.*"tag_name": *"\(.*\)".*/\1/')
fi
log "Installing NVM ${NVM_VERSION}"
run "fetch https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh | bash"

# Remove noisy trailing additions from rc files (idempotent)
remove_nvm_lines

# Write our shell init snippet
DEST_FOLDER="${SHELLSCRIPT_SHELLRC}"
run "mkdir -p \"$DEST_FOLDER\""

if [[ "$DRY_RUN" == "1" ]]; then
  log "[dry-run] Writing ${DEST_FOLDER}/nvm-init.sh"
else
  cat >"${DEST_FOLDER}/nvm-init.sh" <<'WRAP'
export NVM_DIR="$HOME/.nvm"
export NVM_SYMLINK_CURRENT=true
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"  # This loads nvm
[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"  # This loads nvm bash_completion
WRAP
  if [[ "$AUTO_USE" == "1" ]]; then
    cat >>"${DEST_FOLDER}/nvm-init.sh" <<'WRAP'

# --auto-use: "nvm use" on entering a folder whose .nvmrc asks for another Node, and
# the default Node again on leaving it. Interactive shells only (bash and zsh).
_shellscript_nvm_auto() {
  [ "${SHELLSCRIPT_AUTO_VERSION:-1}" != "0" ] || return 0
  [ "$PWD" != "${_SHELLSCRIPT_NVM_PWD-}" ] || return 0
  _SHELLSCRIPT_NVM_PWD="$PWD"
  command -v nvm_find_nvmrc >/dev/null 2>&1 || return 0
  local nvmrc wanted answer
  nvmrc="$(nvm_find_nvmrc)"
  if [ -z "$nvmrc" ]; then
    if [ -n "${_SHELLSCRIPT_NVM_RC-}" ]; then
      _SHELLSCRIPT_NVM_RC=""
      nvm use default --silent >/dev/null 2>&1 || true
    fi
    return 0
  fi
  [ "$nvmrc" != "${_SHELLSCRIPT_NVM_RC-}" ] || return 0
  _SHELLSCRIPT_NVM_RC="$nvmrc"
  wanted="$(nvm version "$(sed -n '/[^[:space:]]/{p;q;}' "$nvmrc" | tr -d '[:space:]')" 2>/dev/null)"
  if [ "$wanted" = "N/A" ]; then
    echo "nvm: ${nvmrc} asks for a Node that is not installed." >&2
    echo "Install it with: nvm install" >&2
    printf 'Install it now? [y/N] ' >&2
    read -r answer
    case "$answer" in [yY]|[yY][eE][sS]) nvm install ;; esac
    return 0
  fi
  [ "$wanted" = "$(nvm current)" ] || nvm use --silent
}
case $- in
  *i*)
    if [ -n "${ZSH_VERSION-}" ]; then
      autoload -U add-zsh-hook
      add-zsh-hook chpwd _shellscript_nvm_auto
      _shellscript_nvm_auto
    elif [ -n "${BASH_VERSION-}" ]; then
      case ";${PROMPT_COMMAND-};" in
        *";_shellscript_nvm_auto;"*) ;;
        *) PROMPT_COMMAND="_shellscript_nvm_auto${PROMPT_COMMAND:+;$PROMPT_COMMAND}" ;;
      esac
    fi
    ;;
esac
WRAP
  fi
fi

# The Node that NVM downloads needs libatomic, which a minimal system does not have. A
# system package: this script, which installs for the user alone, only says how.
if ! compgen -G '/usr/lib*/libatomic.so.1' >/dev/null && ! compgen -G '/usr/lib/*/libatomic.so.1' >/dev/null \
    && ! compgen -G '/lib*/libatomic.so.1' >/dev/null && ! compgen -G '/lib/*/libatomic.so.1' >/dev/null; then
  case "$(command -v apt-get || command -v dnf || command -v apk || command -v pacman || command -v zypper || true)" in
    */apt-get) libatomic_install="sudo apt-get install -y libatomic1" ;;
    */dnf)     libatomic_install="sudo dnf install -y libatomic" ;;
    */apk)     libatomic_install="sudo apk add libatomic" ;;
    */pacman)  libatomic_install="sudo pacman -S gcc-libs" ;;
    */zypper)  libatomic_install="sudo zypper install -y libatomic1" ;;
    *)         libatomic_install="your package manager (the library libatomic.so.1)" ;;
  esac
  log "Node needs libatomic, which this system does not have: 'node' does not start without it."
  log "Install it with: ${libatomic_install}"
fi

log "Done. Source ${DEST_FOLDER}/nvm-init.sh from your shell rc. Close the terminal and open it again)"

# version-shim.sh: the shims (php, node, java...) that run the version of a tool the
# project in the current folder asks for, in a version file.
#
# A shim looks for the first of $VS_FILES (.php-version...) in the current folder, then in
# each folder above it, and runs the version its first word names. Without one, or with
# SHELLSCRIPT_AUTO_VERSION=0, it runs the default version. When the version asked for is
# not installed, it says how to install it and, on a terminal, asks whether to install it
# now (with 'load.sh --keep-args', so the default stays what --upgrade installs).
#
# The script that writes shims sets the VS_* variables and defines, in its own lib:
#   vs_version <text>          the version in the text of the file (8.3.12 -> 8.3)
#   vs_exe <cmd> <version>     the path of <cmd> of that version, or fails
#   vs_default_exe <cmd>       the path of <cmd> of the default version, or fails
#   vs_install_args <version>  the arguments of load.sh that install it, one per line
# Every vs_* function and VS_* variable is copied into the shim (declare), which needs
# nothing else when it runs: it works in cron, over ssh and in scripts.
#   VS_LABEL      what the messages call the tool (PHP)
#   VS_FILES      the version files, the first one found wins (.node-version .nvmrc)
#   VS_BIN        the bin folder of the loader ($HOME/.shellscript/bin)
#   VS_HOME_VARS  variables set to the home of the version run (JAVA_HOME), or nothing

# vs_wanted: "<version><tab><file>" of the nearest version file, from the current folder
# up. A file whose first word is not a version (lts/iron) is left out.
vs_wanted() {
  local dir="$PWD" name value
  while :; do
    for name in $VS_FILES; do
      [[ -f "$dir/$name" ]] || continue
      value="$(sed -e 's/#.*//' "$dir/$name" | tr -s ' \t\r' '\n\n\n' | sed -n '/./{p;q;}')"
      value="${value#[vV]}"
      if [[ "$value" =~ ^[a-z-]*[0-9] ]]; then printf '%s\t%s\n' "$value" "$dir/$name"; return 0; fi
    done
    [[ "$dir" != "/" && -n "$dir" ]] || return 1
    dir="$(dirname "$dir")"
  done
}

# vs_run <cmd> [arg...]: runs <cmd> of the version for the current folder
vs_run() {
  local cmd="$1" found version file exe answer var loader="load.sh"
  local -a install
  shift
  if [[ "${SHELLSCRIPT_AUTO_VERSION:-1}" != 0 ]] && found="$(vs_wanted)"; then
    version="$(vs_version "${found%%$'\t'*}")"
    file="${found#*$'\t'}"
    if ! exe="$(vs_exe "$cmd" "$version")"; then
      mapfile -t install < <(vs_install_args "$version")
      echo "${VS_LABEL}: ${file} asks for ${version}, which is not installed." >&2
      echo "Install it with: load.sh --keep-args ${install[*]}" >&2
      [[ -t 0 && -t 2 ]] || exit 1
      printf 'Install %s %s now? [y/N] ' "$VS_LABEL" "$version" >&2
      read -r answer || exit 1
      [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]] || exit 1
      [[ ! -x "$VS_BIN/load.sh" ]] || loader="$VS_BIN/load.sh"
      "$loader" --keep-args "${install[@]}" >&2 || exit 1
      exe="$(vs_exe "$cmd" "$version")" || { echo "${VS_LABEL}: still no ${cmd} ${version}." >&2; exit 1; }
    fi
  elif ! exe="$(vs_default_exe "$cmd")"; then
    echo "${VS_LABEL}: no ${cmd} installed." >&2
    exit 127
  fi
  for var in ${VS_HOME_VARS-}; do export "${var}=${exe%/bin/*}"; done
  exec "$exe" "$@"
}

# version_shim_write <file>...: writes the shim in each file, in place of what is there (a
# link to one version, from an older install: writing through it would change that one).
# The shim runs the command its file is named after.
version_shim_write() {
  local file
  for file in "$@"; do
    rm -f "$file"
    {
      echo '#!/usr/bin/env bash'
      echo "# Runs the command it is named after, of the ${VS_LABEL} version the project in the"
      echo "# current folder (or a folder above it) asks for in ${VS_FILES// / or }, or else of"
      echo "# the default one."
      echo '# Written by the installer: install again to change it. SHELLSCRIPT_AUTO_VERSION=0'
      echo '# turns the detection off.'
      echo 'set -euo pipefail'
      declare -p "${!VS_@}"
      # shellcheck disable=SC2046  # one function name per word
      declare -f $(declare -F | sed -n 's/^declare -f \(vs_[a-z_]*\)$/\1/p')
      # shellcheck disable=SC2016  # for the shim
      echo 'vs_run "${0##*/}" "$@"'
    } >"$file"
    chmod +x "$file"
  done
}

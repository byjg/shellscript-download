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

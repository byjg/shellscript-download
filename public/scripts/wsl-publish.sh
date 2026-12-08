#!/usr/bin/env bash
# wsl-publish.sh: Publish ports of WSL 2 on the IP of Windows, for the other machines of the network

set -euo pipefail

print_usage() {
  cat <<'USAGE'
load.sh wsl-publish -- --port <port> [--port <port>...] [options]

For WSL 2 on Windows only: run it inside the distro. Makes the services of WSL
listening on the ports given reachable from the other machines, on the IP of
Windows, as 'docker run -p' does for a container.

It turns on the mirrored networking of WSL (networkingMode=mirrored, in the
[wsl2] section of %USERPROFILE%\.wslconfig; Windows 11 22H2 or later), and lets
the ports in through the Hyper-V firewall of Windows, which asks for
administrator rights (UAC). When that is refused, it prints the PowerShell
commands to run as administrator. Running it again publishes the ports not
published yet.

The service must listen on all addresses (0.0.0.0), not only on 127.0.0.1, and a
port Windows uses already is not available to WSL.

Options:
  -h, --help        Show this help and exit
  --dry-run         Print actions without executing them
  --manifest        Print installation manifest and exit
  --port <port>     TCP port to publish (can be repeated)

Examples:
  load.sh wsl-publish -- --port 2222
  load.sh wsl-publish -- --port 8080 --port 5432
  load.sh remove -- wsl-publish     takes the ports out, and turns the previous
                                    networking mode back on
USAGE
}

print_manifest() {
  cat <<'MANIFEST'
BIN_FILES=
FOLDERS=$HOME/.shellscript/wsl-publish
SHELLRC_FILE=
UNINSTALL_CMD=uninstall
MANIFEST
}

# What the scripts do in WSL (is_wsl2), shared with them.
# load.sh downloads it with this script, from the name in the line below; a loader
# older than that leaves it missing.
SHARED_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/system-packages.sh"
if [[ ! -f "$SHARED_LIB" ]]; then
  echo "Error: lib/system-packages.sh, which this script needs, is missing: run 'load.sh --update'" >&2
  exit 3
fi
# shellcheck source=lib/system-packages.sh
source "$SHARED_LIB"

# Parse flags
DRY_RUN=0
UNINSTALL=0
PORTS=()
while [[ ${1-} ]]; do
  case "$1" in
    -h|--help) print_usage; exit 0 ;;
    --manifest) print_manifest; exit 0 ;;
    --dry-run) DRY_RUN=1 ;;
    --port) shift || { err "--port requires a value"; exit 2; }; PORTS+=("$1") ;;
    uninstall) UNINSTALL=1 ;;
    *) err "Unknown option: $1"; print_usage; exit 2 ;;
  esac
  shift || true
done

STATE_DIR="${SHELLSCRIPT_HOME}/wsl-publish"
# The ports with a firewall rule, and the networking mode .wslconfig had before
PORTS_STATE="${STATE_DIR}/ports.conf"
MODE_STATE="${STATE_DIR}/previous-networking-mode"
# The VM creator id of WSL, which its Hyper-V firewall rules are given
WSL_VM_CREATOR='{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}'

# win_cmd "<command>": a command of cmd.exe, run from a Windows folder (cmd.exe does not
# start in a folder of Linux), without the carriage returns of Windows
win_cmd() { (cd /mnt/c && cmd.exe /c "$1" 2>/dev/null) | tr -d '\r'; }

rule_name() { echo "shellscript-wsl-$1"; }

# wslconfig_get: the networkingMode of the [wsl2] section, or nothing
wslconfig_get() {
  [[ -f "$WSLCONFIG" ]] || return 0
  awk -F= '
    { sub(/\r$/, "") }
    /^[[:space:]]*\[/ { s = (tolower($0) ~ /^[[:space:]]*\[wsl2\][[:space:]]*$/); next }
    s && tolower($1) ~ /^[[:space:]]*networkingmode[[:space:]]*$/ { v = $2; gsub(/^[[:space:]]+|[[:space:]]+$/, "", v); print v; exit }
  ' "$WSLCONFIG"
}

# wslconfig_set <value>: the networkingMode of the [wsl2] section is <value>; with an
# empty value the line goes. The rest of the file is kept.
wslconfig_set() {
  local value="$1" tmp
  if [[ "$DRY_RUN" == "1" ]]; then
    log "[dry-run] ${WSLCONFIG}: [wsl2] networkingMode=${value:-(taken out)}"
    return 0
  fi
  tmp="$(mktemp)"
  { [[ ! -f "$WSLCONFIG" ]] || cat "$WSLCONFIG"; } | awk -v v="$value" '
    { sub(/\r$/, "") }
    /^[[:space:]]*\[/ {
      if (s && !done && v != "") { print "networkingMode=" v; done = 1 }
      s = (tolower($0) ~ /^[[:space:]]*\[wsl2\][[:space:]]*$/); if (s) seen = 1
      print; next
    }
    s && tolower($0) ~ /^[[:space:]]*networkingmode[[:space:]]*=/ {
      if (v != "" && !done) { print "networkingMode=" v; done = 1 }
      next
    }
    { print }
    END { if (v != "" && !done) { if (!seen) print "[wsl2]"; print "networkingMode=" v } }
  ' >"$tmp"
  cp "$tmp" "$WSLCONFIG"
  rm -f "$tmp"
}

# run_elevated: runs the PowerShell script of stdin as administrator, through UAC.
# Fails when it is refused or fails; the script is printed, to run by hand.
run_elevated() {
  local script encoded code=0
  script="$(cat)"
  if [[ "$DRY_RUN" == "1" ]]; then
    log "[dry-run] As administrator (UAC), in PowerShell:"
    printf '%s\n' "$script" | sed 's/^/    /'
    return 0
  fi
  require_cmd iconv
  require_cmd base64
  # -EncodedCommand (base64 of UTF-16LE): no file to share with Windows, nothing to quote
  encoded="$(printf '%s' "$script" | iconv -f UTF-8 -t UTF-16LE | base64 -w0)"
  log "Windows asks for administrator rights (UAC) to change its firewall: answer it on Windows"
  (cd /mnt/c && powershell.exe -NoProfile -Command \
    "\$p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -WindowStyle Hidden -ArgumentList '-NoProfile','-EncodedCommand','${encoded}'; exit \$p.ExitCode" \
    >/dev/null 2>&1) || code=$?
  if [[ "$code" != "0" ]]; then
    err "Administrator rights were refused, or the firewall was not changed. Run in PowerShell, as administrator:"
    printf '%s\n' "$script" | sed 's/^/    /' >&2
    return 1
  fi
}

restart_hint() {
  log "The networking mode changes when WSL starts again: run 'wsl.exe --shutdown' in Windows, then open the distro again."
}

# Internal hook, not part of the user interface: executed by 'load.sh remove -- wsl-publish'
# through the UNINSTALL_CMD manifest key.
if [[ "$UNINSTALL" == "1" ]]; then
  if ! is_wsl2 || [[ ! -d "$STATE_DIR" ]]; then exit 0; fi
  WSLCONFIG="$(wslpath -u "$(win_cmd 'echo %USERPROFILE%')")/.wslconfig"
  if [[ -s "$PORTS_STATE" ]]; then
    # shellcheck disable=SC2016  # PowerShell code, not bash
    script='$ErrorActionPreference = "Stop"'
    while read -r port; do
      script+=$'\n'"Remove-NetFirewallHyperVRule -Name '$(rule_name "$port")' -ErrorAction SilentlyContinue"
    done <"$PORTS_STATE"
    log "Taking out the firewall rules of the ports: $(tr '\n' ' ' <"$PORTS_STATE")"
    run_elevated <<<"$script" || exit 1
  fi
  if [[ -f "$MODE_STATE" ]]; then
    previous="$(cat "$MODE_STATE")"
    log "Turning the networking mode of WSL back to: ${previous}"
    if [[ "$previous" == "none" ]]; then wslconfig_set ""; else wslconfig_set "$previous"; fi
    restart_hint
  fi
  [[ "$DRY_RUN" == "1" ]] || rm -rf "$STATE_DIR"
  exit 0
fi

if [[ ${#PORTS[@]} -eq 0 ]]; then
  err "Give the ports to publish: --port <port> (can be repeated)"
  exit 2
fi
for port in "${PORTS[@]}"; do
  if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then
    err "--port must be a number from 1 to 65535: ${port}"
    exit 2
  fi
done

if ! is_wsl2; then
  err "wsl-publish is only for WSL 2 on Windows: run it inside the distro."
  exit 1
fi
if ! command -v cmd.exe >/dev/null 2>&1 || ! command -v powershell.exe >/dev/null 2>&1; then
  err "Windows commands cannot be run from this distro (interop is off in /etc/wsl.conf)."
  exit 3
fi

# Mirrored networking needs Windows 11 22H2, build 22621
build="$(win_cmd ver | sed -n 's/.*Version [0-9]*\.[0-9]*\.\([0-9]*\).*/\1/p')"
if [[ -z "$build" || "$build" -lt 22621 ]]; then
  err "Mirrored networking needs Windows 11 22H2 or later (build 22621); this is build ${build:-unknown}."
  exit 3
fi

WSLCONFIG="$(wslpath -u "$(win_cmd 'echo %USERPROFILE%')")/.wslconfig"

# --- Mirrored networking ---------------------------------------------------
restart=0
current="$(wslconfig_get)"
if [[ "${current,,}" != "mirrored" ]]; then
  log "Turning on mirrored networking in ${WSLCONFIG}"
  if [[ ! -f "$MODE_STATE" && "$DRY_RUN" != "1" ]]; then
    mkdir -p "$STATE_DIR"
    echo "${current:-none}" >"$MODE_STATE"
  fi
  wslconfig_set mirrored
  restart=1
elif command -v wslinfo >/dev/null 2>&1 && [[ "$(wslinfo --networking-mode 2>/dev/null)" != "mirrored" ]]; then
  restart=1
fi

# --- The firewall: only the ports without a rule yet, so that a run again asks nothing ---
new_ports=()
for port in "${PORTS[@]}"; do
  grep -qx "$port" "$PORTS_STATE" 2>/dev/null || new_ports+=("$port")
done
if [[ ${#new_ports[@]} -gt 0 ]]; then
  # shellcheck disable=SC2016  # PowerShell code, not bash
  script='$ErrorActionPreference = "Stop"'
  for port in "${new_ports[@]}"; do
    name="$(rule_name "$port")"
    script+=$'\n'"if (-not (Get-NetFirewallHyperVRule -Name '${name}' -ErrorAction SilentlyContinue)) { New-NetFirewallHyperVRule -Name '${name}' -DisplayName 'WSL port ${port} (shellscript.download)' -Direction Inbound -VMCreatorId '${WSL_VM_CREATOR}' -Protocol TCP -LocalPorts ${port} | Out-Null }"
  done
  log "Letting in the ports through the Hyper-V firewall: ${new_ports[*]}"
  run_elevated <<<"$script" || exit 1
  if [[ "$DRY_RUN" != "1" ]]; then
    mkdir -p "$STATE_DIR"
    printf '%s\n' "${new_ports[@]}" >>"$PORTS_STATE"
  fi
else
  log "The ports are published already: ${PORTS[*]}"
fi

host="$(win_cmd hostname)"
log "Done. The other machines reach the ports ${PORTS[*]} on ${host:-the IP of Windows}."
[[ "$restart" != "1" ]] || restart_hint

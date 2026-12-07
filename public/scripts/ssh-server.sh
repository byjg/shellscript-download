#!/usr/bin/env bash
# ssh-server.sh: Install the OpenSSH server, authorize your keys and turn off password login

set -euo pipefail

# It changes the system: load.sh keeps one copy of it for every user, owned by root
SYSTEM_SCRIPT=yes

print_usage() {
  cat <<'USAGE'
load.sh ssh-server -- [options]

Installs the OpenSSH server from the system package manager (uses sudo), starts it now
and at boot, and lets you in with your SSH keys.

The keys given are added to your ~/.ssh/authorized_keys. Once it has one, password
login is turned off, unless --allow-password: with no key there, it stays on, so that
you are never locked out. The settings go in /etc/ssh/sshd_config.d/10-shellscript.conf,
checked by sshd before it is reloaded; the rest of the configuration is not touched.
A port other than 22 is opened in ufw or firewalld when one is running, and allowed
by SELinux when it is enforcing.

Options:
  -h, --help          Show this help and exit
  --dry-run           Print actions without executing them
  --manifest          Print installation manifest and exit
  --port <port>       Port sshd listens on (default: 22; 2222 in WSL)
  --key <key>         Authorize this public key: a file, or the key itself
                      (can be repeated)
  --github <user>     Authorize the public keys of this GitHub user
                      (https://github.com/<user>.keys; can be repeated)
  --from-agent        Authorize the keys loaded in your ssh-agent
  --allow-password    Keep password login on

WSL 2:
  Port 22 is the one of the OpenSSH server of Windows, so sshd listens on 2222 by
  default, and systemd is turned on in /etc/wsl.conf when it is off. The other
  machines reach the distro through the OpenSSH server of Windows, as a jump host:
  the script prints what to set up on Windows, and the ~/.ssh/config of the other
  machine.

Examples:
  load.sh ssh-server -- --github octocat
  load.sh ssh-server -- --from-agent --port 2222
  load.sh ssh-server -- --key ~/.ssh/id_ed25519.pub --allow-password
  load.sh ssh-server -- --dry-run
  load.sh remove -- ssh-server
USAGE
}

print_manifest() {
  cat <<'MANIFEST'
BIN_FILES=
FOLDERS=
SHELLRC_FILE=
UNINSTALL_CMD=uninstall
MANIFEST
}

# Code shared with the other scripts that install distro packages.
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
PORT=""
KEY_ARGS=()
GITHUB_USERS=()
FROM_AGENT=0
ALLOW_PASSWORD=0
while [[ ${1-} ]]; do
  case "$1" in
    -h|--help) print_usage; exit 0 ;;
    --manifest) print_manifest; exit 0 ;;
    --dry-run) DRY_RUN=1 ;;
    --port)   shift || { err "--port requires a value"; exit 2; }; PORT="$1" ;;
    --key)    shift || { err "--key requires a value"; exit 2; }; KEY_ARGS+=("$1") ;;
    --github) shift || { err "--github requires a user"; exit 2; }; GITHUB_USERS+=("$1") ;;
    --from-agent) FROM_AGENT=1 ;;
    --allow-password) ALLOW_PASSWORD=1 ;;
    uninstall) UNINSTALL=1 ;;
    *) err "Unknown option: $1"; print_usage; exit 2 ;;
  esac
  shift || true
done

STATE="$(system_state ssh-server)"
PACKAGES_STATE="${STATE}/installed-packages.conf"
PORTS_STATE="${STATE}/opened-ports.conf"
DROPIN="/etc/ssh/sshd_config.d/10-shellscript.conf"

is_wsl() { grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; }

sshd_path() { command -v sshd 2>/dev/null || { [[ -x /usr/sbin/sshd ]] && echo /usr/sbin/sshd; }; }

# The systemd unit: 'ssh' on Debian and Ubuntu, 'sshd' on the others. Read from the unit
# files, not asked to systemd: WSL runs the script before systemd is turned on.
ssh_unit() {
  if [[ -f /usr/lib/systemd/system/ssh.service || -f /lib/systemd/system/ssh.service ]]; then echo ssh; else echo sshd; fi
}

# reload_sshd [start]: makes sshd read its configuration again. With 'start',
# also starts it now and at boot.
reload_sshd() {
  local unit listen
  if [[ -d /run/systemd/system ]]; then
    unit="$(ssh_unit)"
    if [[ "$(systemctl is-enabled "${unit}.socket" 2>/dev/null)" == "enabled" ]]; then
      # Socket activation (Ubuntu 22.10 and later): the port is the socket's, which
      # systemd takes from the sshd configuration when it reloads its own. The socket is
      # restarted only when its port changes: systemd refuses a unit restarted too often.
      listen="$(systemctl show -p Listen "${unit}.socket")"
      run "${SUDO} systemctl daemon-reload"
      [[ "$(systemctl show -p Listen "${unit}.socket")" == "$listen" ]] || run "${SUDO} systemctl restart ${unit}.socket"
      run "${SUDO} systemctl try-reload-or-restart ${unit}.service"
    elif [[ "${1-}" == "start" ]]; then
      run "${SUDO} systemctl enable ${unit}"
      run "${SUDO} systemctl reload-or-restart ${unit}"
    else
      run "${SUDO} systemctl try-reload-or-restart ${unit}"
    fi
  elif command -v rc-service >/dev/null 2>&1; then
    [[ "${1-}" != "start" ]] || run "${SUDO} rc-update add sshd default"
    if ${SUDO} rc-service sshd status >/dev/null 2>&1; then
      run "${SUDO} rc-service sshd reload"
    elif [[ "${1-}" == "start" ]]; then
      run "${SUDO} rc-service sshd start"
    fi
  elif [[ "${1-}" == "start" ]] && ! is_wsl; then
    log "No service manager is running here: start it with 'sudo $(sshd_path)'"
  fi
}

# open_port <port>: lets it in through the firewall and SELinux, recording what it did
open_port() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1 && [[ "$(${SUDO} ufw status 2>/dev/null)" == *"Status: active"* ]]; then
    run "${SUDO} ufw allow ${port}/tcp"
    system_state_add "$PORTS_STATE" "ufw ${port}"
  fi
  if command -v firewall-cmd >/dev/null 2>&1 && ${SUDO} firewall-cmd --state >/dev/null 2>&1; then
    run "${SUDO} firewall-cmd --permanent --add-port=${port}/tcp"
    run "${SUDO} firewall-cmd --reload"
    system_state_add "$PORTS_STATE" "firewalld ${port}"
  fi
  if command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce)" == "Enforcing" ]]; then
    if ! command -v semanage >/dev/null 2>&1; then
      install_packages "$(detect_pm)" policycoreutils-python-utils "$PACKAGES_STATE"
    fi
    # A port another type already has is modified (-m) instead of added (-a)
    run "${SUDO} semanage port -a -t ssh_port_t -p tcp ${port} 2>/dev/null || ${SUDO} semanage port -m -t ssh_port_t -p tcp ${port}"
    system_state_add "$PORTS_STATE" "selinux ${port}"
  fi
}

# close_ports: takes out what open_port recorded
close_ports() {
  local kind port
  [[ -s "$PORTS_STATE" ]] || return 0
  while read -r kind port; do
    case "$kind" in
      ufw)       run "${SUDO} ufw delete allow ${port}/tcp" ;;
      firewalld) run "${SUDO} firewall-cmd --permanent --remove-port=${port}/tcp && ${SUDO} firewall-cmd --reload" ;;
      selinux)   run "${SUDO} semanage port -d -t ssh_port_t -p tcp ${port}" ;;
    esac
  done < "$PORTS_STATE"
  [[ "$DRY_RUN" == "1" ]] || ${SUDO} rm -f "$PORTS_STATE"
}

# Internal hook, not part of the user interface: executed by 'load.sh remove -- ssh-server'
# through the UNINSTALL_CMD manifest key. The server is there for every user: only root
# takes it out, with --force. The keys in authorized_keys stay: they are the user's.
if [[ "$UNINSTALL" == "1" ]]; then
  if system_release ssh-server; then
    if [[ -f "$DROPIN" ]]; then
      log "Removing ${DROPIN}: sshd goes back to the configuration of the system"
      run "${SUDO} rm -f ${DROPIN}"
      [[ -z "$(sshd_path)" ]] || reload_sshd
    fi
    close_ports
    remove_recorded_packages "The OpenSSH server" "$PACKAGES_STATE"
    system_forget ssh-server
  fi
  exit 0
fi

if [[ "${OSTYPE:-}" != linux* ]]; then
  err "This installer supports Linux only. Detected OSTYPE='${OSTYPE:-unknown}'."
  exit 1
fi

if [[ -z "$PORT" ]]; then
  if is_wsl; then PORT=2222; else PORT=22; fi
fi
if [[ ! "$PORT" =~ ^[0-9]+$ ]] || (( PORT < 1 || PORT > 65535 )); then
  err "--port must be a number from 1 to 65535: ${PORT}"
  exit 2
fi
for user in "${GITHUB_USERS[@]}"; do
  [[ "$user" =~ ^[A-Za-z0-9-]+$ ]] || { err "Not a GitHub user name: ${user}"; exit 2; }
done

# --- Install ---------------------------------------------------------------
if [[ -n "$(sshd_path)" ]]; then
  log "The OpenSSH server is already installed: $(sshd_path)"
else
  pm=$(detect_pm) || {
    err "No supported package manager found (apt, dnf, pacman, zypper, apk)."
    err "Install the OpenSSH server manually and re-run your command."
    exit 3
  }
  [[ -z "$SUDO" ]] || require_cmd sudo
  case "$pm" in
    pacman) install_packages "$pm" openssh "$PACKAGES_STATE" ;;
    *)      install_packages "$pm" openssh-server "$PACKAGES_STATE" ;;
  esac
fi
SSHD="$(sshd_path || echo /usr/sbin/sshd)"

# --- Keys ------------------------------------------------------------------
# add_keys "<source>" < keys: adds to authorized_keys the valid keys it is not there yet
AUTHORIZED_KEYS="${HOME}/.ssh/authorized_keys"
KEYS_ADDED=0
add_keys() {
  local source="$1" line added=0
  while IFS= read -r line; do
    [[ -n "$line" && "$line" != \#* ]] || continue
    if ! ssh-keygen -l -f /dev/stdin <<<"$line" >/dev/null 2>&1; then
      err "Not a public key, from ${source}: ${line:0:40}..."
      exit 2
    fi
    # The same key with another comment is the same key
    if [[ -f "$AUTHORIZED_KEYS" ]] && grep -qF "$(awk '{print $1" "$2}' <<<"$line")" "$AUTHORIZED_KEYS"; then
      continue
    fi
    if [[ "$DRY_RUN" == "1" ]]; then
      log "[dry-run] Adding to ${AUTHORIZED_KEYS}: ${line:0:40}..."
    else
      mkdir -p "${HOME}/.ssh"
      chmod 700 "${HOME}/.ssh"
      printf '%s\n' "$line" >>"$AUTHORIZED_KEYS"
      chmod 600 "$AUTHORIZED_KEYS"
    fi
    added=$((added + 1))
  done
  KEYS_ADDED=$((KEYS_ADDED + added))
  log "Authorized ${added} new key(s) from ${source}"
}

if [[ ${#KEY_ARGS[@]} -gt 0 || ${#GITHUB_USERS[@]} -gt 0 || "$FROM_AGENT" == "1" ]]; then
  require_cmd ssh-keygen
fi
for key in "${KEY_ARGS[@]}"; do
  if [[ -f "$key" ]]; then
    add_keys "$key" <"$key"
  elif [[ "$key" == *" "* ]]; then
    add_keys "--key" <<<"$key"
  else
    err "--key is neither a file nor a public key: ${key}"
    exit 2
  fi
done
for user in "${GITHUB_USERS[@]}"; do
  keys="$(fetch "https://github.com/${user}.keys")" || { err "Could not read the keys of the GitHub user ${user}"; exit 3; }
  [[ -n "$keys" ]] || { err "The GitHub user ${user} has no public keys"; exit 3; }
  add_keys "github.com/${user}" <<<"$keys"
done
if [[ "$FROM_AGENT" == "1" ]]; then
  require_cmd ssh-add
  keys="$(ssh-add -L 2>/dev/null)" || { err "--from-agent: no ssh-agent, or it has no keys (ssh-add -L)"; exit 3; }
  add_keys "ssh-agent" <<<"$keys"
fi

# --- Configuration ---------------------------------------------------------
config="# Written by shellscript.download: load.sh ssh-server. Root takes it out with
# 'load.sh remove -- ssh-server --force'.
"
[[ "$PORT" == "22" ]] || config+="Port ${PORT}
"
if [[ "$ALLOW_PASSWORD" == "1" ]]; then
  config+="PasswordAuthentication yes
"
elif [[ -s "$AUTHORIZED_KEYS" || "$KEYS_ADDED" -gt 0 ]]; then
  config+="PasswordAuthentication no
KbdInteractiveAuthentication no
"
else
  log "No key in ${AUTHORIZED_KEYS}: password login stays on, so you are not locked out."
  log "Add one with --key, --github or --from-agent and run again to turn it off."
fi

# The host keys, made by the service on some systems when it first starts: sshd -t needs them
run "${SUDO} ssh-keygen -A"
run "${SUDO} mkdir -p /etc/ssh/sshd_config.d"
# Debian and Ubuntu: sshd -t needs the privilege separation folder, which systemd takes
# out while the service is stopped (socket activation); their init script makes it too
[[ ! -f /etc/debian_version || -d /run/sshd ]] || run "${SUDO} mkdir -p -m 0755 /run/sshd"
if [[ "$DRY_RUN" == "1" ]]; then
  log "[dry-run] Writing ${DROPIN}:"
  printf '%s' "$config" | sed 's/^/    /'
else
  previous="$(${SUDO} cat "$DROPIN" 2>/dev/null || true)"
  printf '%s' "$config" | ${SUDO} tee "$DROPIN" >/dev/null
  # Never reload a configuration sshd refuses, nor one that sshd does not read
  if ! check="$(${SUDO} "$SSHD" -T 2>&1)"; then
    err "sshd refuses the configuration: ${check}"
    if [[ -n "$previous" ]]; then printf '%s\n' "$previous" | ${SUDO} tee "$DROPIN" >/dev/null; else ${SUDO} rm -f "$DROPIN"; fi
    exit 3
  fi
  if ! grep -qx "port ${PORT}" <<<"$check"; then
    err "sshd does not read ${DROPIN}, or another file sets its port first: $(grep '^port ' <<<"$check" | tr '\n' ' ')"
    if [[ -n "$previous" ]]; then printf '%s\n' "$previous" | ${SUDO} tee "$DROPIN" >/dev/null; else ${SUDO} rm -f "$DROPIN"; fi
    exit 3
  fi
fi

[[ "$PORT" == "22" ]] || open_port "$PORT"

# --- WSL: systemd starts sshd ----------------------------------------------
wsl_restart=0
if is_wsl && [[ ! -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
  log "Turning on systemd in /etc/wsl.conf, which starts sshd with the distro"
  if grep -qE '^[[:space:]]*systemd[[:space:]]*=' /etc/wsl.conf 2>/dev/null; then
    run "${SUDO} sed -i -E 's/^[[:space:]]*systemd[[:space:]]*=.*/systemd=true/' /etc/wsl.conf"
  elif grep -q '^\[boot\]' /etc/wsl.conf 2>/dev/null; then
    run "${SUDO} sed -i '/^\[boot\]/a systemd=true' /etc/wsl.conf"
  else
    run "printf '\n[boot]\nsystemd=true\n' | ${SUDO} tee -a /etc/wsl.conf >/dev/null"
  fi
  run "${SUDO} systemctl enable $(ssh_unit)"
  wsl_restart=1
else
  reload_sshd start
fi

system_user_add ssh-server

log "Done. sshd listens on port ${PORT}: ssh -p ${PORT} $(id -un)@$(hostname)"

if is_wsl; then
  win_user="$(cmd.exe /c 'echo %USERNAME%' 2>/dev/null | tr -d '\r' || true)"
  win_host="$(cmd.exe /c hostname 2>/dev/null | tr -d '\r' || true)"
  cat <<WSL_STEPS

WSL: Windows forwards its localhost:${PORT} to this distro. The other machines reach it
through the OpenSSH server of Windows, as a jump host. On Windows, in PowerShell as
administrator:

  Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
  Set-Service sshd -StartupType Automatic; Start-Service sshd

and your public key in C:\\Users\\${win_user:-<windows-user>}\\.ssh\\authorized_keys
(C:\\ProgramData\\ssh\\administrators_authorized_keys when you are an administrator).

On the other machine, in ~/.ssh/config, then 'ssh ${win_host:-<windows-host>}-wsl':

  Host ${win_host:-<windows-host>}-wsl
    HostName 127.0.0.1
    Port ${PORT}
    User $(id -un)
    ProxyJump ${win_user:-<windows-user>}@${win_host:-<windows-host>}

WSL stops a few seconds after its last terminal closes, and Windows does not start it
again by itself: the distro answers while it is open in a terminal.
WSL_STEPS
  if [[ "$wsl_restart" == "1" ]]; then
    printf '\nTo start systemd, and sshd with it: run "wsl.exe --shutdown" in Windows, then open\nthe distro again.\n'
  fi
fi

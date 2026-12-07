#!/usr/bin/env bash
# ssh-server.sh: install, keys from a file and the agent, password login, the port, remove
# vm: yes
source "$(dirname "${BASH_SOURCE[0]}")/../shared/lib.sh"

# The test itself runs over SSH, on port 22: the sessions sshd has open stay when it
# reloads, or when it is removed. The script is tried on port 2222.
dropin="/etc/ssh/sshd_config.d/10-shellscript.conf"
state="${SYSTEM_STATE}/ssh-server"
key_dir="$(mktemp -d)"
ssh-keygen -q -t ed25519 -N '' -C e2e-ssh-server -f "${key_dir}/key"
pub="$(cat "${key_dir}/key.pub")"
export key_dir

sshd_config() { echo "sudo /usr/sbin/sshd -T 2>/dev/null"; }
# /etc/ssh/sshd_config.d is root's alone on Fedora: the drop-in is looked at through sudo
dropin_exists()  { assert_exit 0 "sudo test -e ${dropin}"; }
dropin_missing() { assert_exit 1 "sudo test -e ${dropin}"; }
# logs_in <port>: the key of the test lets it in, and nothing else does
logs_in() {
  assert_output "ssh -p $1 -i '${key_dir}/key' -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null $(id -un)@127.0.0.1 echo logged-in" "logged-in"
}

# The cloud images come with the OpenSSH server: the test starts without it. Alpine has it
# through the 'openssh' package, which keeps openssh-server while it is there.
step "ssh-server: the OpenSSH server of the image is removed, its open sessions stay"
if on_image alpine; then image_package=openssh; else image_package=openssh-server; fi
if sys_remove "$image_package"; then pass "removed the OpenSSH server of the image"; else fail "could not remove the OpenSSH server of the image"; sed 's/^/        /' "$LOG_FILE"; fi
assert_missing /usr/sbin/sshd
# ... and removing 'openssh' takes the client too, which the test logs in with
if on_image alpine; then
  if sys_install openssh-client; then pass "installed the OpenSSH client"; else fail "could not install the OpenSSH client"; fi
fi

step "ssh-server: a --key that is not a key is refused"
load_fails ssh-server -- --key not-a-key
assert_log "neither a file nor a public key"

step "ssh-server: install with a key and a port"
load ssh-server -- --port 2222 --key "${key_dir}/key.pub"
assert_exists /usr/sbin/sshd
assert_output "cat '${state}/installed-packages.conf'" "openssh"
assert_output "cat '${state}/installed-by'" "$(id -un)"
dropin_exists
assert_output "cat ~/.ssh/authorized_keys" "$pub"
assert_output "$(sshd_config)" "port 2222"
assert_output "$(sshd_config)" "passwordauthentication no"
logs_in 2222

step "ssh-server: install again does not add the key twice"
load ssh-server -- --port 2222 --key "$pub"
assert_log "already installed"
assert_log "Authorized 0 new key(s)"
assert_output "grep -c e2e-ssh-server ~/.ssh/authorized_keys" "1"

step "ssh-server: a setting another file sets first is refused, and the previous configuration kept"
printf 'PasswordAuthentication yes\n' | sudo tee /etc/ssh/sshd_config.d/05-e2e.conf >/dev/null
load_fails ssh-server -- --port 2222
assert_log "another file sets it first"
assert_output "sudo cat '${dropin}'" "PasswordAuthentication no"
sudo rm -f /etc/ssh/sshd_config.d/05-e2e.conf
assert_output "$(sshd_config)" "passwordauthentication no"

step "ssh-server: --from-agent takes the keys of ssh-agent"
ssh-keygen -q -t ed25519 -N '' -C e2e-agent-key -f "${key_dir}/agent_key"
eval "$(ssh-agent -s)" >/dev/null
ssh-add -q "${key_dir}/agent_key"
load ssh-server -- --port 2222 --from-agent
assert_output "cat ~/.ssh/authorized_keys" "e2e-agent-key"
ssh-agent -k >/dev/null

step "ssh-server: --allow-password keeps password login"
load ssh-server -- --port 2222 --allow-password
assert_output "$(sshd_config)" "passwordauthentication yes"

step "ssh-server: with no key authorized, password login stays on"
mv ~/.ssh/authorized_keys "${key_dir}/authorized_keys"
load ssh-server -- --port 2222
assert_log "password login stays on"
dropin_exists
assert_no_output "sudo cat '${dropin}'" "PasswordAuthentication"
mv "${key_dir}/authorized_keys" ~/.ssh/authorized_keys

step "ssh-server: a user's remove keeps the server, there for every user"
load ssh-server -- --port 2222
load remove -- ssh-server
dropin_exists
assert_exists /usr/sbin/sshd

step "ssh-server: root's remove --force takes out the server and its configuration, not the keys"
assert_exit 0 "${ROOT_LOADER} remove -- ssh-server --force"
dropin_missing
assert_missing /usr/sbin/sshd
assert_missing "$state"
assert_output "cat ~/.ssh/authorized_keys" "$pub"
load remove -- ssh-server --purge

step "ssh-server: a server that was already installed is left alone"
# systemd refuses a unit started 5 times in 10 seconds, which this test does and a user
# does not: its count starts again
if command -v systemctl >/dev/null 2>&1; then sudo systemctl reset-failed; fi
if sys_install openssh-server; then pass "installed openssh-server with the package manager"; else fail "could not install openssh-server"; fi
load ssh-server -- --port 2222 --key "${key_dir}/key.pub"
# Fedora records semanage, which it installs for SELinux to allow the port
assert_no_output "cat '${state}/installed-packages.conf'" "openssh"
logs_in 2222
assert_exit 0 "${ROOT_LOADER} remove -- ssh-server --force"
dropin_missing
assert_exists /usr/sbin/sshd
assert_output "$(sshd_config)" "port 22"
load remove -- ssh-server --purge

rm -rf "$key_dir"
finish

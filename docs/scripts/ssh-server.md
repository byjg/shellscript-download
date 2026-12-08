---
# Auto-generated from public/scripts/ssh-server.sh — Do not edit.
description: "Install the OpenSSH server, authorize your keys and turn off password login"
---

# ssh-server

Install the OpenSSH server, authorize your keys and turn off password login

```bash
load.sh ssh-server
```

## Usage

```text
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

WSL 2 (only there):
  sshd listens on 2222 by default, as port 22 may be the one of the OpenSSH server
  of Windows, and systemd, which starts sshd, is turned on in /etc/wsl.conf when it
  is off. To reach it from the other machines, on the IP of Windows:
  load.sh wsl-publish -- --port 2222

Examples:
  load.sh ssh-server -- --github octocat
  load.sh ssh-server -- --from-agent --port 2222
  load.sh ssh-server -- --key ~/.ssh/id_ed25519.pub --allow-password
  load.sh ssh-server -- --dry-run
  load.sh remove -- ssh-server
```

[Script page](https://shellscript.download/scripts/ssh-server) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/ssh-server.sh) · [Changelog](https://shellscript.download/scripts/ssh-server.changelog.txt)

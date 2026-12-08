---
name: shellscript-add
description: >
  Use this skill whenever the user wants to add a new installer script to the shellscript.download
  project. Trigger when the user says things like "add a script for X", "create a new script to
  install Y", "write a .sh for Z", "add <tool> to the catalog", or any request to create or write
  a new public/scripts/*.sh file. Also trigger when the user asks how to contribute a new script
  or what the pattern for a new script looks like.
---

# Adding a New Script to shellscript.download

## Understand the request first

Before writing anything, identify:
- **What tool** is being installed (name, official website, GitHub repo)
- **Which pattern fits** (see "Choosing the right pattern" — choose before writing)
- **What binaries/commands** it provides (e.g., `mvn`, `node`, `java`)
- **Does it need a shell init snippet?** (e.g., `JAVA_HOME`, `NVM_DIR`, etc.)
- **Does it need a version parameter?** (most binary installs do; installer scripts usually just use latest)

If anything is unclear, ask before writing.

### Choosing the right pattern

| Pattern | Use when | Reference |
|---|---|---|
| **Single binary** | Tool is released as one binary, or a .tar.gz that holds it (jq, kubectl, helm, gh, …). The most common case | `jq.sh`, `gh.sh` + `lib/binary-install.sh` |
| **System package** | Tool comes from the distro package manager, with sudo (podman, buildah, …) | `buildah.sh`, `podman.sh` + `lib/system-packages.sh` |
| **Binary download** | Tool ships a tarball/zip with a whole directory tree (maven, ant, gcloud, …) | `maven.sh`, `gcloud.sh` |
| **Official installer** | Tool ships its own installer (nvm, aws-cli, docker, …) | `nvm.sh`, `aws-cli.sh` |
| **Docker-backed wrapper** | Tool should run inside Docker — nothing installed on host (php-docker, node-docker, …) | `node-docker.sh` + `lib/docker-wrapper.sh` |

Check the first two before writing anything by hand: with them a script is its usage text
plus a few lines.

When Docker is the right fit (e.g., user wants multiple versions side-by-side without polluting the host, or tool is complex to install natively), use the Docker-backed pattern.

## Script file location

```
public/scripts/<name>.sh
```

The name must be lowercase, hyphenated, no spaces.

## Required structure — copy this skeleton

```bash
#!/usr/bin/env bash
# <name>.sh: One-line description shown in the scripts list table.

set -euo pipefail

print_usage() {
  cat <<'USAGE'
load.sh <name> -- [options]

Short description of what this script installs.

Options:
  -h, --help           Show this help and exit
  --dry-run            Print actions without executing them
  --manifest           Print installation manifest and exit
  --version <version>  Version to install (default: latest)   # omit if no versioning

Examples:
  load.sh <name>
  load.sh <name> -- --dry-run
  load.sh <name> -- --version 1.2.3
USAGE
}

print_manifest() {
  cat <<'MANIFEST'
BIN_FILES=<cmd1> <cmd2>          # space-separated wrapper names, or empty
FOLDERS=$HOME/.shellscript/<name>
SHELLRC_FILE=$HOME/.shellscript/shellrc/<name>-init.sh   # or empty if no init file
MANIFEST
}
```

The bash completion of `load.sh <name> -- --<TAB>` reads the options from `print_usage`, without
running the script (for a script the machine does not have, the build reads them into
`completion.txt`, which the loader downloads): each line of the `cat <<'USAGE'` text that starts with spaces and then `-`
gives its `-x`/`--word` options. Keep that layout (one option per line, indented, the heredoc
named `USAGE`), and the options complete with no other change.

Optional manifest key for scripts that change the **system** (via sudo: packages, a
repository, services): add `UNINSTALL_CMD=<subcommand>`. `remove.sh` runs `<name>.sh
<subcommand>` before its normal file cleanup. What the script changed on the system is there
for every user of the machine: the subcommand takes it out only for root with `--force`
(`system_release`), and only what the script itself installed (pre-existing packages stay).
See "The system half of a script" below.

```bash

# Parse flags
DRY_RUN=0
VERSION=""

while [[ ${1-} ]]; do
  case "$1" in
    -h|--help)    print_usage; exit 0 ;;
    --manifest)   print_manifest; exit 0 ;;
    --dry-run)    DRY_RUN=1 ;;
    --version)
      shift || { err "--version requires a value"; exit 2; }
      VERSION="$1"
      ;;
    *) err "Unknown option: $1"; print_usage; exit 2 ;;
  esac
  shift || true
done

# ... body ...
```

## Critical rules

**DO NOT define these — they are injected by load.sh at runtime:**
- `log()`, `err()`, `run()`, `require_cmd()`
- `fetch()` (URL → stdout), `download()` (URL → file), `require_downloader()`. With
  `GITHUB_TOKEN` set they send it to `api.github.com`, and to no other host.
- `github_latest_tag <owner/repo>` — the tag of the latest release, read from where
  `github.com/<owner>/<repo>/releases/latest` redirects to (`final_url "<url>"`), so it
  costs no request of the GitHub API and its quota of 60 an hour. Use it, not the API,
  whenever "latest" is the latest release of the repository. Loaders older than it do
  not have it: `lib/binary-install.sh` falls back to the API by itself; a script that
  does not use that file does it as `maven.sh` does.
- `require_script <script> [cmd]` — runs `load.sh <script>` unless `<cmd>` (default: the script
  name) is already available. For a tool another script of the catalog installs (e.g. jq).
  Loaders older than it do not have it: `if declare -F require_script >/dev/null; then
  require_script jq; else require_cmd jq; fi`
- `sudo_cmd` — what goes before a command to run it as root: nothing for root, `sudo` for
  anyone else. Set `SUDO="$(sudo_cmd)"` once and run `${SUDO} <cmd>`; check
  `[[ -z "$SUDO" ]] || require_cmd sudo` only before what needs it. `lib/system-packages.sh`
  and `lib/dokku.sh` set `SUDO` already.
- `system_state`, `system_state_add`, `system_state_write`, `system_state_del`,
  `system_user_add`, `system_state_migrate`, `system_release`, `system_forget` — the state of
  what a script changes on the system, for every user: see "The system half of a script".

**DO NOT call `sudo` directly.** Use `${SUDO}` (above): root, a container or CI, may have no
sudo installed.

**DO NOT call `curl` or `wget` directly.** Use `fetch "<url>"` to read a URL to stdout and
`download "<url>" "<dest>"` to save it to a file — both fall back from curl to wget
automatically. Use `require_downloader` (not `require_cmd curl`) as the precondition check.

**DO NOT hardcode `$HOME/.shellscript/...` paths.** Use the injected env vars:
| Variable | Value |
|---|---|
| `$SHELLSCRIPT_HOME` | `$HOME/.shellscript` |
| `$SHELLSCRIPT_BIN` | `$HOME/.shellscript/bin` |
| `$SHELLSCRIPT_SHELLRC` | `$HOME/.shellscript/shellrc` |
| `$SHELLSCRIPT_DOWNLOADS` | `$HOME/.shellscript/downloads` |

**`run "..."` handles dry-run automatically.** Wrap every side-effecting command with `run`. For heredoc writes that can't use `run`, guard them with `if [[ "$DRY_RUN" == "1" ]]; then log "[dry-run] Writing ..."; else ... fi`.

**Wrappers hold the absolute path, written at install time.** Use an unquoted heredoc so
that `${SHELLSCRIPT_HOME}` is expanded and `\$@` is not. A wrapper that looks up `$HOME`
when it runs breaks for another user or another HOME, which is how CI systems run it.

**DO NOT add tool-specific code to `load.sh`.**

**Installing again is how a tool is upgraded.** `load.sh --upgrade` runs each installed
script again with the arguments it was last installed with, which the loader keeps. So a
script that runs a second time must:
- install the newer version when there is one, and keep a version it was given;
- skip the download when nothing is newer, say so, and take `--force` to install anyway.
  `lib/binary-install.sh` does it. A script that only knows the version by downloading
  (an archive named "latest") uses the helpers of the loader, as `aws-cli.sh` does:
  `already_installed "$URL" "$STAMP_FILE"` before the download, and
  `record_installed "$URL" "$STAMP_FILE"` after the install, each behind
  `declare -F <helper> >/dev/null`, since a loader older than them does not have them;
- add `UPGRADE=no` to its manifest when installing it again is not an upgrade: its
  arguments are commands (`qemu.sh`), or it installs nothing on the machine (`byjg-gluo.sh`).

## Shared code: `public/scripts/lib/`

Code used by more than one script lives in `public/scripts/lib/` (not listed on the site).
Before writing install logic, check whether one of these already does it:

| File | What it gives |
|---|---|
| `lib/binary-install.sh` | The whole install of a single-binary tool: flags, architecture, download, versions, `current` link, wrapper, completion, manifest |
| `lib/system-packages.sh` | `detect_pm`, `ensure_package`, `install_packages`, `remove_recorded_packages`, `$SUDO` |
| `lib/java-install.sh` | The install shared by the `java-<vendor>.sh` scripts |
| `lib/docker-wrapper.sh` | The `--add/--volume/--env/--postinstall` options of the Docker-backed wrappers |

A script that uses one carries this block, right after `print_usage`/`print_manifest` and
before it parses its flags (replace the file name in the four places):

```bash
# Code shared with the other <kind of> scripts.
# load.sh downloads it with this script, from the name in the line below; a loader
# older than that leaves it missing.
SHARED_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/<file>.sh"
if [[ ! -f "$SHARED_LIB" ]]; then
  echo "Error: lib/<file>.sh, which this script needs, is missing: run 'load.sh --update'" >&2
  exit 3
fi
# shellcheck source=lib/<file>.sh
source "$SHARED_LIB"
```

The `SHARED_LIB=` line must start at the beginning of a line and be written as above: that is
how `load.sh` finds the file to download, and checks its signature. When a second script needs
what one script has, move it to `lib/` instead of copying it.

## Installation patterns

### Single binary (see jq.sh and gh.sh for reference)

The script is `print_usage`, the shared-code block for `lib/binary-install.sh`, and this:

```bash
BINARY_NAME="<name>"            # the command, and its folder under $SHELLSCRIPT_HOME
BINARY_LABEL="<Label>"          # name used in the messages
BINARY_COMPLETION="completion"  # optional, see below

# Prints the latest version, as --version takes it (no leading "v")
binary_latest_version() {
  github_latest_tag <owner>/<repo> | sed 's/^v//'
}

# Prints the URL for BINARY_VERSION and BINARY_ARCH (amd64 or arm64): the binary itself,
# or a .tar.gz that holds a file named BINARY_NAME
binary_download_url() {
  echo "https://github.com/<owner>/<repo>/releases/download/v${BINARY_VERSION}/<name>_linux_${BINARY_ARCH}.tar.gz"
}

binary_install "$@"
```

No `print_manifest` and no flag parsing: the shared code has `-h`, `--version`, `--force`,
`--dry-run` and `--manifest`. Copy the usage text from `jq.sh`.

- **Latest version**: `github_latest_tag` reads the latest release of a repository. When
  that is not the tool's (kustomize: the repository also releases its libraries) or the
  project publishes it elsewhere (kubectl: `dl.k8s.io/release/stable.txt`), write the lookup
  in `binary_latest_version`.
- **Completion**: set `BINARY_COMPLETION` to the arguments that make the tool print its
  completion script, without the shell name: `"completion"` for most, `"completion -s"` for
  gh, `"shell-completion"` for yq. Leave it out when the tool has none (jq). It is generated
  at install time, for bash only when the bash-completion package is installed and for zsh
  only when zsh is; with neither, no shell init file is written.
- Check that the download exists for both architectures before you finish.

### The system half of a script

What a script changes on the system through sudo (packages, a repository, services, a
kernel module) is there for every user of the machine, and so is what it records about it:
in `$(system_state <name>)` = `/var/lib/shellscript/<name>`, owned by root, **never in
`$SHELLSCRIPT_HOME`**. Such a script:

- says so near the top, right after `set -euo pipefail`, so that `load.sh` keeps one copy of
  its code for every user, in `/var/lib/shellscript/scripts`:

  ```bash
  # It changes the system: load.sh keeps one copy of it for every user, owned by root
  SYSTEM_SCRIPT=yes
  ```
- records its state with `system_state_add` (lines), `system_state_write` (a whole file,
  from stdin) and `system_state_del`: they ask sudo only when something changes;
- calls `system_user_add <name>` once the install worked (`installed-by`: `--installed` and
  `--upgrade` read it);
- in its uninstall hook, takes out what is the user's own, and the system half only when
  `system_release <name>` says so (root, with `load.sh remove -- <name> --force`), then
  `system_forget <name>`;
- never records anything on a command a user runs every day (`qemu start`): only the install
  and the removal do, so that it never asks for sudo for nothing.

### System package (see buildah.sh and podman.sh for reference)

The script is `print_usage`, a manifest with `UNINSTALL_CMD=uninstall`, `SYSTEM_SCRIPT=yes`,
the shared-code block for `lib/system-packages.sh`, flag parsing that accepts the `uninstall`
word, and:

```bash
PACKAGES_STATE="$(system_state <name>)/installed-packages.conf"

# Internal hook, not part of the user interface: executed by 'load.sh remove -- <name>'
# through the UNINSTALL_CMD manifest key. The package is there for every user: only
# root takes it out, with --force.
if [[ "$UNINSTALL" == "1" ]]; then
  if system_release <name>; then
    remove_recorded_packages "<Label>" "$PACKAGES_STATE"
    system_forget <name>
  fi
  exit 0
fi

# <command> <label> <package> <state file>: installs unless the command is there
ensure_package <cmd> "<Label>" <package> "$PACKAGES_STATE"
system_user_add <name>
```

`ensure_package` records what it installs, and `remove_recorded_packages` removes only
that. Use `install_packages "$pm" "<pkg> <pkg>" "$PACKAGES_STATE"` when the package names
change with the package manager (`pm=$(detect_pm)`). A file the script writes outside the
home (a repository, a key) needs its own marker in the system state, so that the removal
takes out only what the script added: see `byjg-repo.sh`.

### Binary download (see maven.sh for reference)

```bash
require_downloader
require_cmd tar   # or unzip

# Latest version from GitHub if none given. A loader older than github_latest_tag
# does not have it: the GitHub API answers
if [[ -z "$VERSION" ]]; then
  if declare -F github_latest_tag >/dev/null; then
    VERSION=$(github_latest_tag <owner>/<repo> | sed 's/^v//')
  else
    VERSION=$(fetch https://api.github.com/repos/<owner>/<repo>/releases/latest \
      | grep '"tag_name"' | sed 's/.*"tag_name": *"v\?\(.*\)".*/\1/')
  fi
  log "Latest version: ${VERSION}"
fi

TOOL_HOME="${SHELLSCRIPT_HOME}/<name>"
ARCHIVE="<name>-${VERSION}-linux-x64.tar.gz"
URL="https://..."
TEMP_DIR=$(mktemp -d)
trap 'rm -rf "$TEMP_DIR"' EXIT

log "Downloading ${URL}"
run "download \"${URL}\" \"${TEMP_DIR}/${ARCHIVE}\""
run "mkdir -p \"${TOOL_HOME}\""
run "tar -xzf \"${TEMP_DIR}/${ARCHIVE}\" -C \"${TEMP_DIR}\""
run "rm -rf \"${TOOL_HOME}/current\""
run "mv \"${TEMP_DIR}/<extracted-dir>\" \"${TOOL_HOME}/current\""

# Wrapper script
run "mkdir -p \"${SHELLSCRIPT_BIN}\""
if [[ "$DRY_RUN" == "1" ]]; then
  log "[dry-run] Writing ${SHELLSCRIPT_BIN}/<cmd>"
else
  # Unquoted heredoc: the path is written now, not looked up through $HOME at run time
  cat >"${SHELLSCRIPT_BIN}/<cmd>" <<WRAP
#!/usr/bin/env bash
exec "${SHELLSCRIPT_HOME}/<name>/current/bin/<cmd>" "\$@"
WRAP
  chmod +x "${SHELLSCRIPT_BIN}/<cmd>"
fi

# Shell init snippet — write one whenever the tool needs any shell-level setup
# to be ready in a new terminal session. Examples:
#   - export env vars (JAVA_HOME, MAVEN_HOME, …)
#   - add a secondary bin dir to PATH (composer vendor/bin, npm global bin, …)
#   - source the tool's own init script (like nvm.sh does: \. "$NVM_DIR/nvm.sh")
#   - load shell completions
# If the wrappers in $SHELLSCRIPT_BIN are sufficient and no shell state is needed,
# you can omit this block and leave SHELLRC_FILE empty in print_manifest.
run "mkdir -p \"${SHELLSCRIPT_SHELLRC}\""
if [[ "$DRY_RUN" == "1" ]]; then
  log "[dry-run] Writing ${SHELLSCRIPT_SHELLRC}/<name>-init.sh"
else
  cat >"${SHELLSCRIPT_SHELLRC}/<name>-init.sh" <<'WRAP'
export TOOL_HOME="$HOME/.shellscript/<name>/current"
# source "$TOOL_HOME/init.sh"   # if the tool ships its own init script
WRAP
fi

log "Done. <name> ${VERSION} installed."
```

### Official installer script (see nvm.sh for reference)

```bash
require_downloader

VERSION=$(fetch https://api.github.com/repos/<owner>/<repo>/releases/latest \
  | grep '"tag_name"' | sed 's/.*"tag_name": *"\(.*\)".*/\1/')
log "Installing <name> ${VERSION}"
run "fetch https://...install.sh | bash"

# Write init snippet
if [[ "$DRY_RUN" == "1" ]]; then
  log "[dry-run] Writing ${SHELLSCRIPT_SHELLRC}/<name>-init.sh"
else
  cat >"${SHELLSCRIPT_SHELLRC}/<name>-init.sh" <<'WRAP'
# init content here
WRAP
fi
```

### Docker-backed wrapper (see php-docker.sh and node-docker.sh for reference)

This pattern installs **nothing on the host** — it creates thin wrapper scripts that run the tool inside a Docker container, mounting the current working directory. Great for tools that benefit from version isolation (e.g., PHP, Node) or that are complex to install natively.

**Key structural differences from the other patterns:**
- Version is a **required positional argument**, not `--version` (because it's the primary parameter)
- Creates both **versioned wrappers** (`php8.3`, `node22`) and **unversioned symlinks** (`php`, `node`)
- `print_manifest` must accept the version as an argument since it's dynamic
- Validates Docker is present before doing anything
- Does **not** use `run()` for most operations — the wrappers themselves are written with heredocs and `chmod`; Docker pulls happen directly (they're interactive by nature)

The skeleton below is the minimum. `php-docker.sh` and `node-docker.sh` also take
`--add`, `--volume`, `--env` and `--postinstall`, all from `lib/docker-wrapper.sh`
(`docker_wrapper_option`, `docker_wrapper_configure`, `docker_image_packages`,
`docker_volume_args`, `docker_env_filter`, `docker_manifest_all`): a new Docker-backed
wrapper should use it too. Read `node-docker.sh` and `docs/docker-wrappers.md` first.

**Skeleton:**

```bash
#!/usr/bin/env bash
# <name>-docker.sh: Create Docker-backed <name> launchers

set -euo pipefail

print_usage() {
  cat <<'USAGE'
load.sh <name>-docker -- <version> [--manifest]

Installs Docker-backed wrappers for <name> under $HOME/.shellscript/bin
using the <image>:<version> Docker image.

Options:
  --manifest    Print installation manifest and exit

Examples:
  load.sh <name>-docker -- <version>
  load.sh <name>-docker -- <version> --manifest
USAGE
}

print_manifest() {
  local version="${1:-VERSION}"
  cat <<MANIFEST
BIN_FILES=<cmd>${version} <cmd>
FOLDERS=\$HOME/.shellscript/<name>/${version}
SHELLRC_FILE=\$HOME/.shellscript/shellrc/<name>-init.sh
MANIFEST
}

# Help flag
if [[ "${1-}" == "-h" || "${1-}" == "--help" ]]; then
  print_usage; exit 0
fi

# Parse flags (manifest may appear before or after version)
SHOW_MANIFEST=0
VERSION=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)   print_usage; exit 0 ;;
    --manifest)  SHOW_MANIFEST=1; shift ;;
    *)           VERSION="$1"; shift ;;
  esac
done

if [[ -z "$VERSION" ]]; then
  err "<version> is required"; print_usage; exit 2
fi

if [[ "$SHOW_MANIFEST" -eq 1 ]]; then
  print_manifest "$VERSION"; exit 0
fi

# Pre-flight
if ! command -v docker >/dev/null 2>&1; then
  err "Docker is required but was not found on PATH."; exit 3
fi

# Pull image
DOCKER_IMAGE="<image>:${VERSION}"
log "Pulling ${DOCKER_IMAGE}"
docker pull "$DOCKER_IMAGE" || { err "Failed to pull ${DOCKER_IMAGE}"; exit 4; }

# Directories
TOOL_HOME="${SHELLSCRIPT_HOME}/<name>/${VERSION}"
mkdir -p "${SHELLSCRIPT_BIN}" "${SHELLSCRIPT_SHELLRC}" "${TOOL_HOME}"

# Wrapper — handles TTY detection, mounts CWD, forwards env vars
cat >"${SHELLSCRIPT_BIN}/<cmd>${VERSION}" <<WRAP
#!/usr/bin/env bash
set -euo pipefail
TTY_ARG=""
[ -t 0 ] && TTY_ARG="-i"
[ -t 1 ] && TTY_ARG="\${TTY_ARG} -t"
exec docker run \${TTY_ARG} --rm \\
  -v "\${PWD}:\${PWD}" -w "\${PWD}" \\
  --network host \\
  $DOCKER_IMAGE <cmd> "\$@"
WRAP
chmod +x "${SHELLSCRIPT_BIN}/<cmd>${VERSION}"

# Unversioned symlink (points to this version, overwritten on reinstall)
ln -sf "${SHELLSCRIPT_BIN}/<cmd>${VERSION}" "${SHELLSCRIPT_BIN}/<cmd>"

# Shell init snippet — write one whenever the shell needs initialization for
# the tool to be fully usable in a new terminal session. Examples:
#   - add a secondary bin dir to PATH (e.g. npm global bin, composer vendor/bin)
#   - export env vars the tool expects
#   - source the tool's own init script
# Omit entirely (and leave SHELLRC_FILE empty in print_manifest) if the
# wrappers in $SHELLSCRIPT_BIN are all the user needs.
cat >"${SHELLSCRIPT_SHELLRC}/<name>-init.sh" <<WRAP
export PATH="\$PATH:${TOOL_HOME}/bin"
WRAP

log "Done. <name> ${VERSION} wrappers created in ${SHELLSCRIPT_BIN}."
```

**Tips for Docker wrappers:**
- **TTY detection** (`[ -t 0 ]`, `[ -t 1 ]`) is important — without it interactive commands won't work properly
- **`--network host`** avoids most networking surprises inside the container
- **Volume mounts** — at minimum mount CWD; add more (cache dirs, config files, SSH socket) as the tool needs
- **Env forwarding** — for tools that need the host environment, loop over `env -0` and pass vars with `-e`, but skip host-specific ones like `PATH`, `HOME`, `USER`, `PWD`, `SHELL`
- **`ln -sf`** for unversioned symlinks makes reinstall idempotent
- **`--user $(id -u):$(id -g)`** — run as the host user so generated files aren't owned by root

## After writing the script

Run these steps in order:

```bash
# 1. Make executable (both steps required)
chmod +x public/scripts/<name>.sh
git update-index --chmod=+x public/scripts/<name>.sh

# 2. Syntax check
bash -n public/scripts/<name>.sh

# 3. Quick smoke test with dry-run. Run the loader of the repository, not the installed
#    one: it is the one that has what this change may depend on.
bash public/scripts/load.sh --developer ./public/scripts <name> -- --dry-run
bash public/scripts/load.sh --developer ./public/scripts <name> -- --help
bash public/scripts/load.sh --developer ./public/scripts <name> -- --manifest

# 4. The options the completion offers for it ('load.sh <name> --<TAB>'): each one of
#    print_usage, read from the file
bash -c 'source public/install/load-completion.sh; _load_sh_options public/scripts/<name>.sh'

# 5. Regenerate website pages
npm run build
```

## Write its test

Every script has an end-to-end test, `tests_e2e/testcases/<name>.sh`. `tests_e2e/run.sh`
runs it in a fresh container of each standard image (Ubuntu, Fedora, Alpine), as a regular
user, on a machine where the loader is installed from the working copy. The test calls
`load.sh <script> -- <options>`, as a user does. Nothing runs on the machine of the user.

```bash
tests_e2e/run.sh <name>                  # this test, on every image
tests_e2e/run.sh --image alpine <name>   # on one image
tests_e2e/run.sh --verbose <name>        # also show the output of every load.sh
tests_e2e/run.sh                         # every test: about 40 minutes
tests_e2e/run.sh --changed main          # the tests of what the branch changed since main
```

The images can run side by side, one run each, in about a third of the time (see
`docs/development.md`).

A pull request runs that last one by itself (`.github/workflows/build.yml`): the test of each
script it changes, the tests of the scripts that use a `lib/` file it changes, and
`all-scripts`. A change to `tests_e2e/shared/lib.sh` selects the tests that use the
function or the variable that changed; a change to `tests_e2e/run.sh` alone, `all-scripts`
as a smoke test.

A test is short when a shared test of `tests_e2e/shared/lib.sh` fits the script:

| Script | Shared test | Example |
|---|---|---|
| Single binary | `test_single_binary <name> <older version> "<version command>" [check]` | `testcases/jq.sh` |
| System package | `test_system_package <name> <command> [check]` | `testcases/buildah.sh` |
| Java vendor | `test_java_vendor <vendor>` | `testcases/java-temurin.sh` |
| Needs Java to run | `test_java_build_tool ...` | `testcases/maven.sh` |
| Docker-backed wrapper | `test_docker_wrapper ...` | `testcases/php-docker.sh` |

`[check]` is a function of the test that proves the tool really works (it processes a
sample, builds something), not only that it prints its version. This is the whole of
`testcases/jq.sh`:

```bash
#!/usr/bin/env bash
# jq.sh: the latest jq by default, one older version, remove and purge
source "$(dirname "${BASH_SOURCE[0]}")/../shared/lib.sh"

jq_works() {
  assert_output "echo '{\"a\":[1,2]}' | jq -c '.a | add'" "3"
}

test_single_binary jq 1.7.1 "jq --version" jq_works

finish
```

When no shared test fits, write the steps with the helpers of `lib.sh` (`step`, `load`,
`load_fails`, `assert_output`, `assert_exit`, `assert_log`, `assert_exists`,
`assert_missing`, `assert_command`, `assert_removed`): see `testcases/aws-cli.sh`. The
sequence is always: install with the defaults, install one other version when there is
one, prove the tool works, `load remove -- <name>`, `load remove -- <name> --purge`, and
check what is left after each.

Header lines change where a test runs:

- `# images: ubuntu fedora`, when the tool does not apply to every image (a binary built
  for glibc does not run on Alpine).
- `# vm: yes`, when the script needs what a container does not have: systemd and its
  services, user namespaces, AppArmor, a login (docker, podman, buildah, nerdctl). The test
  then runs in a QEMU VM of each image, in an SSH login of its user.
- `# needs: docker`, with `# vm: yes`, when the test needs a running Docker its user may
  use (php-docker, node-docker, byjg-gluo).
- `# privileged: yes`, when the test runs a VM inside its container (qemu).

A test that fails on one image has found something: a tool that behaves differently there
(BusyBox, Wget2), or a bug of the script. Fix the script, or say why the image is left
out. Do not weaken the check.

`all-scripts` checks every script, the new one included, without anything to write:
`--help`, `--manifest`, an unknown option refused, and `--dry-run` changing nothing.

If `npm run build` fails, check:
- The second line of the script must be `# <name>.sh: description text`
- The `print_usage` heredoc must use exactly `<<'USAGE'` ... `USAGE` markers

## Checklist before committing

- [ ] `bash -n` passes (no syntax errors)
- [ ] `-h/--help`, `--dry-run`, `--manifest` all work
- [ ] `--manifest` lists exactly what gets installed (for `remove.sh` compatibility)
- [ ] `--dry-run` prints all actions without side effects
- [ ] Run a second time, it skips what is already there (or has `UPGRADE=no` in its manifest)
- [ ] Paths use `$SHELLSCRIPT_*` variables, not hardcoded `$HOME/.shellscript/…`
- [ ] Root through `${SUDO}` (`SUDO="$(sudo_cmd)"`), never `sudo` directly
- [ ] A script that changes the system: `SYSTEM_SCRIPT=yes`, its state in `system_state`
      (never in the home), `system_user_add` after the install, and an uninstall hook that
      takes out the system half only through `system_release` (root, `--force`)
- [ ] No `log`, `err`, `run`, `require_cmd`, `fetch`, `download` or `require_script` defined locally
- [ ] Nothing copied from another script: shared code is in `public/scripts/lib/`
- [ ] Wrappers hold the absolute path, not `$HOME`
- [ ] `tests_e2e/testcases/<name>.sh` exists and passes: `tests_e2e/run.sh <name> all-scripts`
- [ ] What the test does not cover is stated
- [ ] No direct `curl`/`wget` calls — uses injected `fetch`/`download` helpers
- [ ] File is executable in git (`git update-index --chmod=+x`)
- [ ] `npm run build` completes without errors
- [ ] Generated files are staged: `docs/scripts/` (`src/generated/` is not committed)

## Commit

Work on a branch, never on `main`, and show the diff before committing. Stage the script,
its test, any `lib/` file it touched and the generated files together:

```bash
git add public/scripts/<name>.sh tests_e2e/testcases/<name>.sh public/scripts/lib \
  docs/scripts
git commit -m "Add <name>.sh: <one-line description>"
```
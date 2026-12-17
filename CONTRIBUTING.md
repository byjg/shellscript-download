# Contributing to shellscript.download

## How it works (big picture)

Users install a single loader (`load.sh`) once. From then on they run:

```bash
load.sh <script-name>
```

`load.sh` downloads `<script-name>.sh` from the site, caches it locally, injects helpers and
standard environment variables, and then `exec`s the script. Scripts never need to define those
helpers themselves — they just use them.

---

## Adding a new script

### 1. Create the file

```
public/scripts/<name>.sh
```

### 2. Make it executable

```bash
chmod +x public/scripts/<name>.sh
git update-index --chmod=+x public/scripts/<name>.sh
```

Both steps are required: `chmod` sets the bit on disk, `git update-index` records it in the repository so it survives a fresh clone.

### 3. Required structure

```bash
#!/usr/bin/env bash
# <name>.sh: One-line description shown in the scripts list on the website.
#
# (optional additional header comments — shown on the script's detail page
#  when print_usage is absent)

set -euo pipefail

print_usage() {
  cat <<'USAGE'
load.sh <name> -- [options]

Short description of what this script does.

Options:
  -h, --help    Show this help and exit
  --dry-run     Print actions without executing them
  --manifest    Print installation manifest and exit

Examples:
  load.sh <name>
  load.sh <name> -- --dry-run
USAGE
}

print_manifest() {
  cat <<'MANIFEST'
BIN_FILES=<space-separated wrapper names, or empty>
FOLDERS=$HOME/.shellscript/<name>
SHELLRC_FILE=$HOME/.shellscript/shellrc/<name>-init.sh
MANIFEST
}

# Parse flags
DRY_RUN=0
while [[ ${1-} ]]; do
  case "$1" in
    -h|--help)   print_usage; exit 0 ;;
    --manifest)  print_manifest; exit 0 ;;
    --dry-run)   DRY_RUN=1 ;;
    *) err "Unknown option: $1"; print_usage; exit 2 ;;
  esac
  shift || true
done

# ... script body ...
```

#### What the generator reads from your file

| Part | Used for |
|---|---|
| Second line (`# <name>.sh: …`) | One-line description in the scripts list table |
| Consecutive `#` comment block at the top | Fallback detail page content (when `print_usage` is absent) |
| `print_usage` heredoc (`USAGE`…`USAGE`) | Content shown on the script's detail page |

---

## What `load.sh` injects

Every script is launched by `load.sh` via `exec`. Before handing off, `load.sh` exports the
following so scripts can use them without redeclaring:

### Helper functions

| Function | Behaviour |
|---|---|
| `log "message"` | Prints `[<script>.sh] message` to stdout |
| `err "message"` | Prints `[<script>.sh][ERROR] message` to stderr |
| `run "command"` | Runs the command normally, or prints `[dry-run] command` when `DRY_RUN=1` |
| `require_cmd curl` | Exits with an error if the command is not on `PATH` |
| `fetch "<url>"`, `download "<url>" "<file>"` | Read a URL to stdout, or save it to a file, with curl or wget. One that fails is tried again, 3 times in all, 2 seconds apart, and ends with the exit code of the last attempt. With `GITHUB_TOKEN` set they send it to `api.github.com`, and to no other host |
| `github_latest_tag jqlang/jq` | Prints the tag of the latest release of a GitHub repository (`jq-1.8.2`). It reads where `github.com/<owner>/<repo>/releases/latest` redirects to, with `final_url "<url>"`, so it costs no request of the GitHub API, which allows 60 an hour. Loaders older than it do not have it: fall back to the API, as `maven.sh` does |
| `already_installed "<url>" <file>`, `record_installed "<url>" <file>` | For a script that only knows the version by downloading: `record_installed` writes down what the URL served when it was installed, and `already_installed` is true while the URL still serves that, so the script can skip the download. See `aws-cli.sh` |
| `require_script jq` | Runs `load.sh jq` (at its pinned version, if it is pinned) unless the `jq` command is already on `PATH`. A second argument names the command when it differs from the script |
| `SUDO="$(sudo_cmd)"` | What goes before a command to run it as root: nothing for root, `sudo` for anyone else. Set once; then `run "${SUDO} apt-get …"`. Check that sudo is there only before what needs it, `[[ -z "$SUDO" ]] \|\| require_cmd sudo`: a run that needs no sudo works where it is not installed |

`log` and `err` use `basename "$0"` so the script name in the output is always correct.

### The system half of a script

What a script changes on the system through sudo (packages, a repository, a kernel module)
is there for every user of the machine, and so is what it records about it: in
`/var/lib/shellscript/<script>` (`SHELLSCRIPT_SYSTEM_HOME`), owned by root, never in a home.
A user's `load.sh remove` takes out only what is the user's own; the system half stays until
root removes it with `load.sh remove -- <script> --force`.

Such a script says so in a line of its own, near the top, which `load.sh` reads without
running it:

```bash
# It changes the system: load.sh keeps one copy of it for every user, owned by root
SYSTEM_SCRIPT=yes
```

`load.sh` then keeps its code, and the lib it shares, in `/var/lib/shellscript/scripts`, once
for every user, instead of in each user's cache: every user runs the same version of it.

| Function | Behaviour |
|---|---|
| `system_state podman` | The folder of the system state of a script: `/var/lib/shellscript/podman` |
| `system_state_add <file> [line...]` | Adds lines to a file of the system state (with none, the file only has to be there). Writes nothing, and asks no sudo, when the file has them |
| `printf '%s\n' "$CONFIG" \| system_state_write <file>` | The file of the system state holds what comes on stdin, in place of what it held (a configuration). Writes nothing when it holds that already |
| `system_state_del <file> <line>` | Takes a line out of a file of the system state |
| `system_user_add podman` | After an install: the caller is one of the users of the script (`installed-by`) |
| `system_state_migrate podman <file>...` | Moves what an older version recorded in `~/.shellscript/podman/<file>` into the system state |
| `system_release podman` | In the uninstall hook: the caller leaves the users; true only for root with `--force`, when the system half is to be taken out |
| `system_forget podman` | After the system half is taken out: its state goes too |

None of them writes with `--dry-run`. The uninstall hook of such a script:

```bash
if [[ "$UNINSTALL" == "1" ]]; then
  if system_release podman; then
    remove_recorded_packages "Podman" "$PACKAGES_STATE"
    system_forget podman
  fi
  exit 0
fi
```

A command a user runs every day (`qemu start`) does not record anything: only the install and
the removal do, so that it never asks for sudo. `lib/system-packages.sh` stops with "run
`load.sh --update`" under a loader older than these functions.

`run` reads `DRY_RUN` at call-time — scripts set it in their own flag parsing with no conflict.

### Environment variables

| Variable | Default value | Purpose |
|---|---|---|
| `SHELLSCRIPT_HOME` | `$HOME/.shellscript` | Base directory for all installations |
| `SHELLSCRIPT_BIN` | `$HOME/.shellscript/bin` | Wrapper scripts (on `PATH` via the loader) |
| `SHELLSCRIPT_SHELLRC` | `$HOME/.shellscript/shellrc` | Shell init snippets sourced at login |
| `SHELLSCRIPT_DOWNLOADS` | `$HOME/.shellscript/downloads` | Cached script downloads (mode 700: the user's alone) |
| `SHELLSCRIPT_SYSTEM_HOME` | `/var/lib/shellscript` | State of what the scripts installed on the system, for every user (see above) |

All four directories are created by `load.sh` before `exec`, so scripts don't need to
`mkdir -p` them (though doing so is harmless).

`load.sh` keeps its folders (`~/.shellscript`, `bin`, `loader`, `shellrc`) writable by the user
alone, whatever the umask, and the cache (`downloads`) the user's alone (700).

**Use these variables for paths instead of hardcoding `$HOME/.shellscript/…`:**

```bash
# Good
TOOL_HOME="${SHELLSCRIPT_HOME}/mytool"
BIN_DIR="${SHELLSCRIPT_BIN}"
SHELLRC_DIR="${SHELLSCRIPT_SHELLRC}"

# Bad — fragile and defeats the abstraction
TOOL_HOME="$HOME/.shellscript/mytool"
```

---

## Standard flags every script must support

| Flag | Behaviour |
|---|---|
| `-h, --help` | Print usage and exit 0 |
| `--dry-run` | Set `DRY_RUN=1`; all `run "…"` calls print instead of execute |
| `--manifest` | Print install manifest and exit 0 (required for `remove.sh`) |
| `--export` | Optional: print what installs it again on another machine, for `load.sh --export` (see below) |

### The `--manifest` format

`remove.sh` calls `<script>.sh --manifest` to know what to clean up. The output must be:

```
BIN_FILES=<space-separated names in $SHELLSCRIPT_BIN, or empty>
FOLDERS=<space-separated absolute paths, or empty>
SHELLRC_FILE=<absolute path to the shellrc snippet, or empty>
```

Paths may use `$HOME` — `remove.sh` expands them via `eval`.

### `--export`

`load.sh --export <file>` writes, for each installed script, the line that installs it again
with the arguments it was last installed with. A script that keeps more than that (more
versions of a tool, a default one, files of its own) answers `--export` instead, printing lines
of bash made with the helpers the loader gives it: `saved_args <script>`, `export_load
[option...] -- [argument...]` (a `load.sh` line for the script, `$SCRIPT` in the file) and
`export_file <file>`. See `docker_export` in `lib/docker-wrapper.sh` and `java_export` in
`lib/java-install.sh`. The loader asks a script whose file mentions `--export`.

---

## Installation conventions

| What | Where | Example |
|---|---|---|
| Tool binaries / extracted archives | `$SHELLSCRIPT_HOME/<tool>/<version>` | `$SHELLSCRIPT_HOME/maven/current` |
| Wrapper scripts | `$SHELLSCRIPT_BIN/<cmd>` | `$SHELLSCRIPT_BIN/mvn` |
| Shell init snippet | `$SHELLSCRIPT_SHELLRC/<tool>-init.sh` | `$SHELLSCRIPT_SHELLRC/maven-init.sh` |

Wrappers should be minimal. The path is written at install time, not looked up through `$HOME`
when the wrapper runs, so it keeps working for another user or with another `HOME`, as CI
systems run it. Write it with an unquoted heredoc, so that `${SHELLSCRIPT_HOME}` is expanded
and `\$@` is not:

```bash
cat >"${SHELLSCRIPT_BIN}/<cmd>" <<WRAP
#!/usr/bin/env bash
exec "${SHELLSCRIPT_HOME}/<tool>/current/bin/<cmd>" "\$@"
WRAP
```

---

## Local development

### Test your script without deploying

`load.sh --developer ./public/scripts <name>` runs your working copy instead of downloading it,
with the same helpers a published script gets. How to use it, how to test a change to `load.sh`
itself, and how to run the end-to-end tests are in
[Testing scripts before publishing](docs/development.md), which is also published with the
documentation.

### Syntax-check your script

```bash
bash -n public/scripts/<name>.sh
```

### Regenerate the website pages

After creating or editing a script, regenerate the React pages and routes:

```bash
npm run build
```

This runs the generator automatically (`prebuild` hook) and produces:
- `src/generated/` — detail pages, route registry and list (not committed)
- `docs/scripts/<name>.md` — documentation page (do not edit manually, committed)
- `public/install/load-completion.sh` — bash completion, for loaders older than the one that
  writes it (`load.sh --completion`): the same file, written from `load.sh` (do not edit manually,
  committed). It lists no script, so a new script does not change it
- `dist/scripts/<name>.html` — static HTML

### Preview the site locally

```bash
npm run dev      # hot-reload dev server
npm run preview  # production build preview
```

---

## Scripts that depend on another file

A script that uses a file it shares with other scripts (`public/scripts/lib/`) names it in its
`SHARED_LIB` line:

```bash
SHARED_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/docker-wrapper.sh"
```

The build pastes that file into the package of the script (see below), which is what the loader
downloads: the script always runs with the version of the file it was built with. With
`--developer`, the file is read from the local folder. The script itself only stops, saying to run
`load.sh --update`, when the file is not there: a loader older than the packages downloads it next
to the script, and the scripts stay published as they are for those loaders.

A script may use more than one: each has its own `SHARED_LIB` line, check and
`source "$SHARED_LIB"`, one after the other (see `php-docker.sh`, which uses
`lib/docker-wrapper.sh` and `lib/version-shim.sh`). The build pastes each where it is sourced.

## Packages, versions and changelogs

`npm run build` also publishes each script as a package, `scripts/<name>.shs`
(`scripts/build-shs.sh`, which packs with `scripts/pack-shs.sh`): one file with the script, its lib
pasted in where the script sources it, its version and its changelog. On the site it is signed
inside the file (`gpg --clearsign`). The loader downloads the package, and keeps the script in
`$HOME/.shellscript/downloads/<name>.sh` with its changelog next to it (`<name>.changelog`); the
scripts and their `.sig` stay published for the loaders older than the packages.

- `load.sh <script>@<version>` runs that version, and pins it: `--update` and `--upgrade` keep
  it (`<name>.pin`, which `remove --purge` forgets). `load.sh <script>` follows the latest again.
- `load.sh --update` downloads `versions.txt`, then only the scripts with a newer version, and
  shows the lines of their changelog since the version they had.
- `load.sh --outdated` lists the scripts with a newer version published, what `--update` would
  download, and downloads nothing but `versions.txt`.
- `load.sh --changelog <script>` and `load.sh --version`.
- The loader is a package too: `load.shs`, kept in `$HOME/.shellscript/loader/` (out of the
  cache), with `$HOME/.shellscript/bin/load.sh` a link to it. The installer and `--update`
  install it like a script; `load.sh --dont-run load@<version>` pins it (a loader older than
  that folder cannot be pinned: it would not keep its pin), and `load.sh --dont-run load`
  follows the latest again.
- The completion lists nothing: at each Tab it reads what this machine has. Before `--`, the
  options of the loader and the scripts (the cache, the system, and `versions.txt`, kept in the
  cache by `--update` and `--outdated`); after `--`, the options of the script, from the usage
  of its file, which is not run, or from `completion.txt` (the same options of every script
  published, kept in the cache by the installer and `--update`) for one the machine does not
  have. `load.sh --completion` writes it from the loader, and `--update` writes it again.

Nothing is written by hand, and nothing is committed: both come from git.

- **Version:** `YYYYMMDD.n`, the UTC date of the last merge into `main` (its first-parent line)
  that changed the script or its lib, and `n` the merges before it that day. A change of a lib is
  a new version of every script that has it. With changes not committed, `.dirty` is added.
- **Changelog:** a line `<version>: <description>` for each of those merges, the newest first,
  described by the title of the pull request (a commit made on `main`: its subject). Give a pull
  request a title that says what changed for the user of the script.
- **Loader:** a script that needs something a loader added later declares it in a line
  `REQUIRES_LOADER=<N>` (the `LOADER_API` of that `load.sh`: 2 added `load.sh --keep-args`); the default is 1.

Each version stays published, as `scripts/<name>@<version>.shs`. A deploy replaces the whole
site, so the build makes them all again, each from the merge that made it, with the changelog up
to it: the same history gives the same files. A version merged before the packages existed (no
`scripts/pack-shs.sh` in its merge) is not published.

The build also writes `scripts/versions.txt` (`<name> <version>` of each script),
`scripts/completion.txt` (`<name> <option>...` of each script, read from its usage as the
completion reads it) and `scripts/<name>.changelog.txt`, and the version of the loader in its `LOADER_VERSION` line. So
that the package is the script, the build refuses a script or lib with spaces at the end of a
line (which a clearsigned file does not keep) or with a line starting with `#==> ` (which the
package uses).
`tests_build/build-shs.sh` tests all of that.

## Scripts that depend on another script

A script that needs a tool installed by another script of the catalog calls `require_script`:

```bash
# A loader older than require_script cannot install jq: it has to be there already
if declare -F require_script >/dev/null; then require_script jq; else require_cmd jq; fi
```

`require_script jq` does nothing when `jq` is already available, and runs `load.sh jq` otherwise
(`load.sh jq@<version>` when jq is pinned at a version, so the pin stays).
It writes to stderr only, so it can be called where the output of the script is being captured.
With `--dry-run` it prints what it would install and installs nothing.

---

## Documentation

The documentation is published on [opensource.byjg.com](https://opensource.byjg.com) from
`README.md` and the `docs/` folder, on every push to `main`.

- `docs/scripts/` is generated from `public/scripts/*.sh` by `npm run build`. Do not edit it: the
  folder is erased and written again on every build.
- Guides written by hand, such as `docs/docker-wrappers.md`, go directly in `docs/`.
- Pages are parsed as MDX there. Outside a code block, write `&lt;` instead of `<` and avoid `{`.

---

## Deployment

The website is a static Vite build (`npm run build` writes `dist/`), hosted on Cloudflare Pages
(`wrangler.toml`). It is deployed by the `deploy` job of `.github/workflows/build.yml`, on every
push to `main`, and not by Cloudflare from git:

1. `npm run build`, with the whole history of git (`fetch-depth: 0`): the versions come from it
2. `scripts/sign-dist.sh dist` writes `<file>.sig` next to each script, `lib/` file,
   `versions.txt`, `completion.txt`, `<name>.changelog.txt`, `install/loader` and `install/load-completion.sh`, and
   clearsigns each package (`<name>.shs`): GPG signatures by the key that also signs the
   [APT and RPM repositories](https://opensource.byjg.com/docs/opensource/guidelines/linux-packages),
   checked against `https://packages.byjg.com/byjg.gpg` before anything is deployed
3. `wrangler pages deploy dist`

The signatures are made in the job and exist only on the site, never in the repository. How the
loader checks them is in [Signed downloads](docs/signatures.md). The
secrets (`GPG_PRIVATE_KEY`, `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`) are declared in
`inhouse/infra-automation` (`config.yml`), like the other secrets of the ByJG repositories.

---

## Testing

Every script has an end-to-end test in `tests_e2e/testcases/`, and a new script comes with
its own. `tests_e2e/run.sh <name>` runs it in a fresh container of each standard image, with
nothing installed on your machine: see
[Run the end-to-end tests](docs/development.md#run-the-end-to-end-tests).

A pull request runs, by itself, the test of each script it changes, and `all-scripts`.
`tests_e2e/run.sh --changed main` runs the same tests on your machine.

### Checklist before opening a PR

- [ ] File is executable: `chmod +x` and `git update-index --chmod=+x`
- [ ] `bash -n public/scripts/<name>.sh` passes
- [ ] Script supports `-h/--help`, `--dry-run`, `--manifest`
- [ ] `--manifest` output is correct (verified with `load.sh remove -- --dry-run <name>`)
- [ ] `--dry-run` prints all actions without side-effects
- [ ] Paths use `$SHELLSCRIPT_*` variables, not hardcoded `$HOME/.shellscript/…`
- [ ] No injected helper (`log`, `err`, `run`, `require_cmd`, `fetch`, `download`, ...) defined locally
- [ ] `tests_e2e/testcases/<name>.sh` exists and passes: `tests_e2e/run.sh <name> all-scripts`
- [ ] `npm run build` completes without errors
- [ ] Generated files (`docs/scripts/`) are included in the commit

---

## Opening a pull request

1. Fork the repository and create a branch from `main`.
2. Make your changes — one script per PR is preferred.
3. Run through the checklist above.
4. Open a PR with a clear title and a short description of what the script installs and why
   it belongs in the catalog.

Keep PRs focused. If you are adding a script, the PR should contain only:
- `public/scripts/<name>.sh`
- The auto-generated files produced by `npm run build`

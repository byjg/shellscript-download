- When coding following some principles: Eliminate All Stupid Yields (EASY) Code should be EASY. It it's hard, It is wrong. ; KISS – Keep It Stupidly Simple ; DRY – Don't Repeat Yourself

## Adding New Scripts to shellscript.download

When adding a new script to the project, follow these patterns:

### 1. Script Location and Structure
- Create the script in `public/scripts/<name>.sh`
- Use bash shebang: `#!/usr/bin/env bash`
- Include header comments with: usage, examples, and description
- Use strict mode: `set -euo pipefail` and `IFS=$'\n\t'`

### 2. Standard Helper Functions
Do NOT define these in scripts — load.sh injects them at runtime (`export -f`):
```bash
log "message"                  # prefixed stdout logging
err "message"                  # prefixed stderr logging
run "command"                  # honors --dry-run
require_cmd <cmd>              # exit 1 if command missing
fetch "<url>"                  # URL to stdout (curl, falls back to wget; 3 attempts)
download "<url>" "<dest>"      # URL to file (curl, falls back to wget; 3 attempts)
require_downloader             # exit 1 unless curl or wget is available
final_url "<url>"              # where a URL leads after its redirects, without downloading it
github_latest_tag <owner/repo> # tag of the latest release, without the GitHub API and its quota
already_installed "<url>" <file>  # true when what the URL serves is what record_installed wrote down
record_installed "<url>" <file>   # after an install: remember what the URL served
require_script <script> [cmd]  # run 'load.sh <script>' (@<pin> if pinned) unless <cmd> (default: <script>) exists
sudo_cmd                       # SUDO="$(sudo_cmd)": nothing for root, sudo otherwise; then ${SUDO} <cmd>
system_state <script>          # /var/lib/shellscript/<script>: state of the system half, for every user
system_state_add <file> [line...]  # add lines to a file of the system state (no sudo when it has them)
system_state_write <file>      # stdin replaces the file of the system state (no sudo when the same)
system_state_del <file> <line>     # take a line out of it
system_user_add <script>       # after an install: the caller is one of its users
system_state_migrate <script> <file>...  # move what an older version kept in ~/.shellscript/<script>
system_release <script>        # uninstall hook: true only for root with --force
system_forget <script>         # after the system half is taken out
saved_args <script>            # the arguments it was last installed with, one per line
export_load [opt...] -- [arg...]  # --export: a load.sh line for the script ($SCRIPT), $HOME in paths
export_file <file>             # --export: the lines that write the file again, with its mode
```
What a script changes on the system (through sudo) is recorded in `system_state`, never in
`$HOME`: a user's `remove` keeps it, root's `remove --force` takes it out. Such a script has a
line `SYSTEM_SCRIPT=yes` near the top: load.sh keeps its code once for every user, in
/var/lib/shellscript/scripts. See CONTRIBUTING.
Run as root with `${SUDO} <cmd>` (`SUDO="$(sudo_cmd)"`), never `sudo` directly, and check
`[[ -z "$SUDO" ]] || require_cmd sudo` only before what needs it.
Never call `curl` or `wget` directly in scripts — use `fetch`/`download` so both tools work.
Each script defines only its own `print_usage() { cat <<'USAGE' ... USAGE }` (and `print_manifest`).

### Shared code
- Code used by more than one script lives in `public/scripts/lib/` (not listed on the site, since
  only files directly in `public/scripts/` are). Do NOT add tool-specific code to `load.sh`.
- A script that needs such a file names it in a line that starts with
  `SHARED_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/<file>.sh"`. The build pastes the
  file into the package of the script (`scripts/build-shs.sh`), which is what `load.sh` downloads.
  A script may use several: one `SHARED_LIB` line, check and `source` for each (see `php-docker.sh`).
  The script only stops when the file is not there (an older loader). See `jq.sh` and CONTRIBUTING.
- Everything published is signed by the deploy job (`scripts/sign-dist.sh`), never in the
  repository: a file that is not under `public/scripts/` or `public/install/` is not signed.
- A tool released as one binary (or a .tar.gz that holds it) is installed through
  `lib/binary-install.sh`: the script only says where the latest version and the download are.
  See `jq.sh`.
- A script that needs a tool another script installs calls `require_script <script>`. Loaders
  older than that helper do not have it: fall back to `require_cmd`. See `java-temurin.sh`.

### Installing again is how a tool is upgraded
`load.sh --upgrade` runs each installed script again, with the arguments it was last installed
with (the loader keeps them). So a script, run again:
- installs the newer version when there is one, and keeps a version it was given;
- skips the download when nothing is newer, and says so (`--force` installs anyway). When the
  version is only known by downloading, use `already_installed`/`record_installed`: see
  `aws-cli.sh`;
- says `UPGRADE=no` in its manifest when its arguments are commands and not what to install
  (`qemu.sh`), or when it installs nothing on the machine (`byjg-gluo.sh`).

`load.sh --export <file>` writes what installs the same on another machine: the saved arguments
of each script. A script that keeps more than its arguments (more versions, a default one, its
own files) answers `--export` itself, with `saved_args`, `export_load` and `export_file`: see
`docker_export` (`lib/docker-wrapper.sh`) and `java_export` (`lib/java-install.sh`).

### 3. Standard Flags Support
All scripts should support:
- `-h, --help` - Show usage and exit
- `--dry-run` - Print actions without executing them
- Additional custom flags as needed (e.g., `--version <ver>`)

### 4. Installation Patterns
- **Binary installations**: Extract to `$HOME/.shellscript/<tool-name>/<version>` (if the tool can have different versions)
- **Wrapper scripts**: Create in `$HOME/.shellscript/bin/` (automatically in PATH via load.sh framework)
- **Environment variables**: Write to `$HOME/.shellscript/shellrc/<tool-name>-init.sh`
- Wrappers should be simple: `exec "/home/<user>/.shellscript/<tool>/current/bin/<cmd>" "$@"`.
  The path is written at install time (`${SHELLSCRIPT_HOME}` expanded in the heredoc), not
  looked up through `$HOME` when the wrapper runs, so it keeps working for another user or
  another HOME (CI systems).

### 5. After Creating the Script
- Run `npm run build` to auto-generate:
  - React page in `src/generated/scripts/<name>.tsx`, routes and list in `src/generated/` (not committed)
  - Documentation page in `docs/scripts/<name>.md` (published on opensource.byjg.com, committed)
  - `public/install/load-completion.sh`, the completion for older loaders (committed; it lists no
    script, so a new script does not change it)
  - Static HTML in `dist/scripts/<name>.html`
- The generated files should NOT be edited manually

### 6. Example Reference
See `public/scripts/maven.sh` for a complete example of:
- Binary download and extraction
- Simple wrapper creation
- Shell rc file generation
- Proper flag parsing and error handling
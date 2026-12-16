#!/usr/bin/env bash
# load.sh: the loader itself: how it is installed, its options, what it gives a script,
# require_script, and downloading a published script
source "$(dirname "${BASH_SOURCE[0]}")/../shared/lib.sh"


step "load: the installer puts it on the PATH of a new shell, with its completion"
assert_output "bash -ic 'command -v load.sh' 2>/dev/null" "$LOADER_PATH"
assert_exists "${SHELLSCRIPT_HOME}/shellrc/00-setup.sh"
assert_exists "${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh"

step "load: the installer puts ~/.shellscript/bin on the PATH above the interactive guard of the rc file"
# As the .bashrc of Ubuntu and Debian starts. Installed twice: each block once, in its place.
rc_home="$(mktemp -d)"
printf '# If not running interactively, do nothing\ncase $- in\n    *i*) ;;\n      *) return;;\nesac\nalias e2e=true\n' > "${rc_home}/.bashrc"
assert_exit 0 "HOME=${rc_home} SHELL=/bin/bash sh /repo/install/loader --developer"
assert_exit 0 "HOME=${rc_home} SHELL=/bin/bash sh /repo/install/loader --developer"
assert_output "grep -c '^# >>> loader-path >>>\$' '${rc_home}/.bashrc'" "1"
assert_output "grep -c '^# >>> loader-shellrc >>>\$' '${rc_home}/.bashrc'" "1"
assert_output "sed -n 1p '${rc_home}/.bashrc'" "# >>> loader-path >>>"
assert_output "tail -n 1 '${rc_home}/.bashrc'" "# <<< loader-shellrc <<<"
# As sshd runs 'ssh host <command>': bash, not interactive, sources ~/.bashrc. It gets the
# PATH, and not the rest of shellrc (ssh-agent, nvm...), which is for interactive shells
echo 'echo shellrc-loaded' > "${rc_home}/.shellscript/shellrc/50-e2e.sh"
assert_output "env -i HOME=${rc_home} PATH=/usr/bin:/bin bash -c '. ~/.bashrc; echo \$PATH'" "${rc_home}/.shellscript/bin:/usr/bin:/bin"
assert_output "env -i HOME=${rc_home} PATH=/usr/bin:/bin bash -ic 'true' 2>/dev/null" "shellrc-loaded"
# An interactive shell reads both blocks: 00-setup.sh once, and no file in a subfolder
echo 'echo setup-loaded' >> "${rc_home}/.shellscript/shellrc/00-setup.sh"
mkdir -p "${rc_home}/.shellscript/shellrc/sub"
echo 'echo sub-loaded' > "${rc_home}/.shellscript/shellrc/sub/e2e.sh"
assert_output "env -i HOME=${rc_home} PATH=/usr/bin:/bin bash -ic 'true' 2>/dev/null | grep -c setup-loaded" "1"
assert_no_output "env -i HOME=${rc_home} PATH=/usr/bin:/bin bash -ic 'true' 2>/dev/null" "sub-loaded"

step "load: without an interactive guard, both blocks go at the end of the rc file"
rc_home="$(mktemp -d)"
printf 'alias e2e=true\n' > "${rc_home}/.bashrc"
assert_exit 0 "HOME=${rc_home} SHELL=/bin/bash sh /repo/install/loader --developer"
assert_exit 0 "HOME=${rc_home} SHELL=/bin/bash sh /repo/install/loader --developer"
assert_output "sed -n 1p '${rc_home}/.bashrc'" "alias e2e=true"
assert_output "sed -n 2p '${rc_home}/.bashrc'" "# >>> loader-path >>>"
assert_output "grep -c '^# >>> loader-path >>>\$' '${rc_home}/.bashrc'" "1"
assert_output "grep -c '^# >>> loader-shellrc >>>\$' '${rc_home}/.bashrc'" "1"
assert_output "tail -n 1 '${rc_home}/.bashrc'" "# <<< loader-shellrc <<<"
echo 'echo setup-loaded' >> "${rc_home}/.shellscript/shellrc/00-setup.sh"
echo 'echo shellrc-loaded' > "${rc_home}/.shellscript/shellrc/50-e2e.sh"
assert_output "env -i HOME=${rc_home} PATH=/usr/bin:/bin bash -c '. ~/.bashrc; echo \$PATH' | tail -n 1" "${rc_home}/.shellscript/bin:/usr/bin:/bin"
assert_output "env -i HOME=${rc_home} PATH=/usr/bin:/bin bash -ic 'true' 2>/dev/null | grep -c setup-loaded" "1"
assert_output "env -i HOME=${rc_home} PATH=/usr/bin:/bin bash -ic 'true' 2>/dev/null" "shellrc-loaded"

step "load: shs is a shortcut for it, on the PATH of a new shell, with its completion"
assert_output "readlink '${SHELLSCRIPT_HOME}/bin/shs'" "load.sh"
assert_output "bash -ic 'command -v shs' 2>/dev/null" "${SHELLSCRIPT_HOME}/bin/shs"
assert_output "bash -ic 'complete -p shs' 2>/dev/null" "_load_sh_completion"
assert_output "shs --help 2>/dev/null" "--update-system"

step "load: as root, installs for root, and never in the HOME of another user"
assert_exit 0 "sudo ${LOADER_PATH} --developer ${SCRIPTS_DIR} jq"
assert_exit 0 "sudo test -x /root/.shellscript/bin/jq"
assert_missing "${SHELLSCRIPT_HOME}/bin/jq"
# As 'sudo -E' does, where the sudoers keep HOME: written out, not to depend on them
assert_exit 1 "sudo env HOME=${HOME} ${LOADER_PATH} --developer ${SCRIPTS_DIR} jq"
assert_log "is not owned by root"
assert_missing "${SHELLSCRIPT_HOME}/bin/jq"

step "load: 'sudo load.sh' says it installs for root, and asks when there is a terminal"
# Without a terminal (a script, CI): said, not asked
assert_exit 0 "sudo ${LOADER_PATH} --developer ${SCRIPTS_DIR} --dont-run jq < /dev/null"
assert_log "it installs for root, in /root/.shellscript, not for $(id -un)"
assert_no_output "cat '${LOG_FILE}'" "Continue as root?"
# As root itself, with no sudo in between: nothing to say
assert_exit 0 "sudo env -u SUDO_USER -u SUDO_COMMAND ${LOADER_PATH} --developer ${SCRIPTS_DIR} --dont-run jq"
assert_no_output "cat '${LOG_FILE}'" "Warning"
# in_terminal <answer> <command...>: runs it in a terminal, answers the question, and
# exits as it did
sys_install python3
in_terminal() {
  python3 -c '
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[2], sys.argv[2:])
out, sent = b"", False
while True:
    try:
        data = os.read(fd, 1024)
    except OSError:
        break
    if not data:
        break
    out += data
    if not sent and b"[Y/n]" in out:
        os.write(fd, sys.argv[1].encode() + b"\n")
        sent = True
sys.stdout.write(out.decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
' "$@"
}
export -f in_terminal
assert_exit 1 "in_terminal n sudo ${LOADER_PATH} --developer ${SCRIPTS_DIR} --dont-run jq"
assert_log "Continue as root? [Y/n]"
assert_no_output "cat '${LOG_FILE}'" "Script ensured at"
assert_exit 0 "in_terminal '' sudo ${LOADER_PATH} --developer ${SCRIPTS_DIR} --dont-run jq"
assert_log "Script ensured at"

step "load: usage and wrong calls"
assert_exit 0 "${LOADER} --help"
assert_exit 2 "${LOADER}"
assert_exit 2 "${LOADER} --no-such-option jq"

step "load: what a script receives"
fixture probe <<'PROBE'
#!/usr/bin/env bash
set -euo pipefail
log "to stdout"
err "to stderr"
run "echo ran"
DRY_RUN=1 run "echo not-run"
require_cmd bash
require_downloader
echo "home=${SHELLSCRIPT_HOME} bin=${SHELLSCRIPT_BIN} shellrc=${SHELLSCRIPT_SHELLRC} downloads=${SHELLSCRIPT_DOWNLOADS}"
case ":${PATH}:" in *":${SHELLSCRIPT_BIN}:"*) echo "bin-on-path" ;; esac
echo "args=$*"
fetch https://shellscript.download/list.json | grep -c '"name"' | sed 's/^/fetched-lines=/'
download https://shellscript.download/list.json /tmp/e2e-download.json && echo "downloaded=$(wc -c < /tmp/e2e-download.json | tr -d ' ')"
PROBE
assert_exit 0 "${LOADER} probe -- one two --three 2>/dev/null"
assert_log "[probe.sh] to stdout"
assert_log "ran"
assert_log "[dry-run] echo not-run"
assert_log "home=${SHELLSCRIPT_HOME} bin=${SHELLSCRIPT_HOME}/bin shellrc=${SHELLSCRIPT_HOME}/shellrc downloads=${SHELLSCRIPT_HOME}/downloads"
assert_log "bin-on-path"
assert_log "args=one two --three"
assert_log "fetched-lines="
assert_log "downloaded="

step "load: its own messages go to stderr, the output of the script stays clean"
assert_no_output "${LOADER} probe 2>/dev/null" ">_"
assert_no_output "${LOADER} probe 2>/dev/null" "to stderr"
assert_output "${LOADER} probe 2>&1 >/dev/null" "[probe.sh][ERROR] to stderr"

step "load: a missing command stops the script"
fixture needs-nothing <<'PROBE'
#!/usr/bin/env bash
set -euo pipefail
require_cmd no-such-command-e2e
echo "should not get here"
PROBE
assert_exit 1 "${LOADER} needs-nothing"
assert_log "Required command 'no-such-command-e2e' not found"

step "load: --dont-run does not run the script"
assert_exit 0 "${LOADER} --dont-run probe"
assert_log "Script ensured at"
assert_no_output "${LOADER} --dont-run probe" "to stdout"

step "load: require_script installs what a script needs"
fixture needs-jq <<'PROBE'
#!/usr/bin/env bash
set -euo pipefail
[[ "${1-}" != "--dry-run" ]] || DRY_RUN=1
require_script jq
[[ "${DRY_RUN:-0}" == "1" ]] || jq --version
PROBE
assert_exit 0 "${LOADER} needs-jq -- --dry-run"
assert_log "[dry-run] load.sh jq"
assert_missing "${SHELLSCRIPT_HOME}/bin/jq"
assert_exit 0 "${LOADER} needs-jq"
assert_log "'jq' is required: installing it"
assert_exists "${SHELLSCRIPT_HOME}/bin/jq"
assert_output "${LOADER} needs-jq 2>/dev/null" "jq-"
assert_no_output "${LOADER} needs-jq" "is required"
load remove -- jq --purge

step "load: without gpgv, it downloads nothing"
# Ubuntu has gpgv, as apt needs it; Fedora and Alpine images do not
gpgv_path="$(command -v gpgv || true)"
[[ -z "$gpgv_path" ]] || sudo mv "$gpgv_path" "${gpgv_path}.e2e-off"
hash -r
before="$(cksum < "${SHELLSCRIPT_HOME}/downloads/jq.sh")"
assert_exit 3 "${LOADER} --update --dont-run jq"
assert_log "gpgv is needed"
assert_output "cksum < '${SHELLSCRIPT_HOME}/downloads/jq.sh'" "$before"
if [[ -n "$gpgv_path" ]]; then
  sudo mv "${gpgv_path}.e2e-off" "$gpgv_path"
elif on_image fedora; then
  sys_install gnupg2
else
  sys_install gpgv
fi
assert_command gpgv

step "load: downloads a published script, its package, with what it depends on in it"
# Out of the cache, the loader has to fetch it: one package, the file it shares inside
rm -f "${SHELLSCRIPT_HOME}/downloads/jq.sh" "${SHELLSCRIPT_HOME}/downloads/jq.changelog"
assert_exit 0 "${LOADER} --dont-run jq"
assert_log "Fetching: https://shellscript.download/scripts/jq.shs"
assert_exists "${SHELLSCRIPT_HOME}/downloads/jq.sh"
assert_exists "${SHELLSCRIPT_HOME}/downloads/jq.changelog"
assert_output "sed -n 3p '${SHELLSCRIPT_HOME}/downloads/jq.sh'" "# shs-version: "
assert_missing "${SHELLSCRIPT_HOME}/downloads/lib"
assert_no_output "${LOADER} --dont-run jq" "Fetching"
assert_output "${LOADER} --update --dont-run jq" "Fetching"
# Back to the working copy: the steps that follow test it, not what is published
cp "${PACKED_DIR}/jq.sh" "${PACKED_DIR}/jq.changelog" "${SHELLSCRIPT_HOME}/downloads/"

step "load: a script that is not published"
assert_exit 3 "${LOADER} --dont-run no-such-script-e2e"
assert_missing "${SHELLSCRIPT_HOME}/downloads/no-such-script-e2e.sh"

step "load: the latest release of a repository, without the GitHub API"
fixture latest-probe <<'PROBE'
#!/usr/bin/env bash
set -euo pipefail
echo "final=$(final_url https://github.com/jqlang/jq/releases/latest)"
echo "same=$(final_url https://shellscript.download/list.json)"
echo "tag=$(github_latest_tag jqlang/jq)"
github_latest_tag byjg/no-such-repository-e2e || echo "no-release"
PROBE
assert_exit 0 "${LOADER} latest-probe 2>/dev/null"
assert_log "final=https://github.com/jqlang/jq/releases/tag/jq-"
assert_log "same=https://shellscript.download/list.json"
assert_log "tag=jq-"
# The tag and nothing else: what follows it would end up in the version
assert_output "grep -Ec '^tag=jq-[0-9.]+\$' '$LOG_FILE'" "1"
assert_log "no-release"
assert_output "${LOADER} latest-probe 2>&1 >/dev/null" "Could not find the latest release of byjg/no-such-repository-e2e on GitHub"
# An unknown token would make the API refuse: the lookup does not go through it
assert_output "GITHUB_TOKEN=e2e-not-a-token ${LOADER} latest-probe 2>/dev/null" "tag=jq-"

step "load: GITHUB_TOKEN goes to the GitHub API, and nowhere else"
fixture token-probe <<'PROBE'
#!/usr/bin/env bash
set -euo pipefail
echo "api=[$(github_auth_header https://api.github.com/rate_limit)]"
echo "other=[$(github_auth_header https://shellscript.download/list.json)]"
echo "lookalike=[$(github_auth_header https://api.github.com.example.org/x)]"
PROBE
assert_output "GITHUB_TOKEN=e2e-fake ${LOADER} token-probe 2>/dev/null" "api=[Authorization: Bearer e2e-fake]"
assert_output "GITHUB_TOKEN=e2e-fake ${LOADER} token-probe 2>/dev/null" "other=[]"
assert_output "GITHUB_TOKEN=e2e-fake ${LOADER} token-probe 2>/dev/null" "lookalike=[]"
assert_output "env -u GITHUB_TOKEN ${LOADER} token-probe 2>/dev/null" "api=[]"

# GitHub refuses a token it does not know: that the call fails shows the token was sent
fixture token-fetch <<'PROBE'
#!/usr/bin/env bash
set -euo pipefail
fetch "$1" >/dev/null && echo "fetched"
PROBE
assert_exit 22 "GITHUB_TOKEN=e2e-not-a-token ${LOADER} token-fetch -- https://api.github.com/rate_limit"
assert_output "GITHUB_TOKEN=e2e-not-a-token ${LOADER} token-fetch -- https://shellscript.download/list.json 2>/dev/null" "fetched"

step "load: a download that fails is tried again, and one that keeps failing stops"
# A server that fails the first time a path is asked for (503), and answers after; a path
# that starts with /never fails every time. A 503, and not a dropped connection, which
# GNU wget would try again by itself: each attempt the log counts is one of the loader.
sys_install python3
flaky_log="/tmp/e2e-flaky.log"
: > "$flaky_log"
cat > /tmp/e2e-flaky.py <<'PY'
import http.server, sys
seen = set()
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(sys.argv[1], "a") as log:
            log.write(self.path + "\n")
        if self.path.startswith("/never") or self.path not in seen:
            seen.add(self.path)
            self.send_error(503)
            return
        body = b"served-e2e\n"
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass
http.server.HTTPServer(("127.0.0.1", 8766), Handler).serve_forever()
PY
python3 /tmp/e2e-flaky.py "$flaky_log" &
flaky_server=$!
for _ in $(seq 50); do curl -fs http://127.0.0.1:8766/up >/dev/null 2>&1 && break; sleep 0.2; done
flaky="http://127.0.0.1:8766"
fixture flaky-probe <<'PROBE'
#!/usr/bin/env bash
set -euo pipefail
fetch "$1"
download "$2" /tmp/e2e-flaky-download
cat /tmp/e2e-flaky-download
PROBE
assert_exit 0 "${LOADER} flaky-probe -- ${flaky}/fetch-curl ${flaky}/download-curl 2>/dev/null"
assert_output "grep -c served-e2e '$LOG_FILE'" "2"
assert_output "grep -c '^/fetch-curl\$' '$flaky_log'" "2"
load_fails flaky-probe -- "${flaky}/never-curl" "${flaky}/download-unused"
assert_output "grep -c '^/never-curl\$' '$flaky_log'" "3"

step "load: everything works with wget, where there is no curl"
if sys_install wget; then pass "installed wget"; else fail "could not install wget"; fi
curl_path="$(command -v curl)"
sudo mv "$curl_path" "${curl_path}.e2e-off"
hash -r
assert_no_command curl
assert_exit 0 "${LOADER} latest-probe 2>/dev/null"
assert_log "final=https://github.com/jqlang/jq/releases/tag/jq-"
assert_log "same=https://shellscript.download/list.json"
assert_log "tag=jq-"
# The tag and nothing else: what follows it would end up in the version
assert_output "grep -Ec '^tag=jq-[0-9.]+\$' '$LOG_FILE'" "1"
assert_log "no-release"
assert_output "${LOADER} latest-probe 2>&1 >/dev/null" "Could not find the latest release of byjg/no-such-repository-e2e on GitHub"
assert_output "${LOADER} token-fetch -- https://shellscript.download/list.json 2>/dev/null" "fetched"
assert_output "GITHUB_TOKEN=e2e-not-a-token ${LOADER} token-fetch -- https://shellscript.download/list.json 2>/dev/null" "fetched"
code=0
GITHUB_TOKEN=e2e-not-a-token $LOADER token-fetch -- https://api.github.com/rate_limit >"$LOG_FILE" 2>&1 || code=$?
if [[ "$code" != "0" ]]; then pass "the API refuses an unknown token sent by wget (exit ${code})"; else fail "wget did not send the token"; fi
assert_output "${LOADER} --update --dont-run yq" "Fetching"
cp "${PACKED_DIR}/yq.sh" "${PACKED_DIR}/yq.changelog" "${SHELLSCRIPT_HOME}/downloads/"
load jq
assert_output "jq --version" "jq-"
load remove -- jq --purge
# A download that fails is tried again with wget too
assert_exit 0 "${LOADER} flaky-probe -- ${flaky}/fetch-wget ${flaky}/download-wget 2>/dev/null"
assert_output "grep -c served-e2e '$LOG_FILE'" "2"
load_fails flaky-probe -- "${flaky}/never-wget" "${flaky}/download-unused"
assert_output "grep -c '^/never-wget\$' '$flaky_log'" "3"
kill "$flaky_server"
sudo mv "${curl_path}.e2e-off" "$curl_path"
hash -r

fixture ssh-agent-e2e <<'PROBE'
#!/usr/bin/env bash
# ssh-agent-e2e.sh: a script that only writes a shell init file
case "${1-}" in
  --manifest) printf 'BIN_FILES=\nFOLDERS=\nSHELLRC_FILE=$HOME/.shellscript/shellrc/ssh-agent-e2e-init.sh\n' ;;
  *) echo "# init" > "${SHELLSCRIPT_SHELLRC}/ssh-agent-e2e-init.sh" ;;
esac
PROBE

step "load: --list shows the catalog, --installed nothing yet"
assert_output "${LOADER} --list 2>/dev/null" "kubectl"
assert_output "${LOADER} --list 2>/dev/null | sed -n 1p" "INSTALLED"
assert_output "${LOADER} --list 2>/dev/null | grep '^jq ' | awk '{print \$2}'" "Download"
assert_exit 0 "${LOADER} --installed"
assert_log "Nothing installed with load.sh on this machine."

step "load: --list and --installed show the version of what is installed"
load jq -- --version 1.7.1
load ssh-agent-e2e
assert_output "${LOADER} --list 2>/dev/null | grep '^jq ' | awk '{print \$2}'" "1.7.1"
assert_output "${LOADER} --installed 2>/dev/null | grep '^jq '" "1.7.1"
assert_output "${LOADER} --installed 2>/dev/null | grep '^jq ' | awk '{print \$3}'" "user"
assert_output "${LOADER} --installed 2>/dev/null | grep '^ssh-agent-e2e ' | awk '{print \$2}'" "yes"
assert_no_output "${LOADER} --installed 2>/dev/null" "yq"
assert_output "${LOADER} --installed 2>/dev/null | grep -c ." "4"

step "load: listing does not run a script that has no manifest"
fixture no-manifest-e2e <<'PROBE'
#!/usr/bin/env bash
# no-manifest-e2e.sh: a script that takes any option as a reason to run
touch "$HOME/e2e-listing-ran-a-script"
PROBE
assert_exit 0 "${LOADER} --installed"
assert_exit 0 "${LOADER} --list"
assert_missing "${HOME}/e2e-listing-ran-a-script"

step "load: what was removed is not listed, even with its folder kept"
load remove -- jq
assert_exists "${SHELLSCRIPT_HOME}/jq"
assert_no_output "${LOADER} --installed 2>/dev/null" "jq"
load remove -- jq --purge

step "load: a script that installs on the system is listed by what it recorded"
fixture system-e2e <<'PROBE'
#!/usr/bin/env bash
# system-e2e.sh: a script that records what it installed on the system
case "${1-}" in
  --manifest) printf 'BIN_FILES=never-created-e2e\nFOLDERS=$HOME/.shellscript/system-e2e\nSHELLRC_FILE=\nUNINSTALL_CMD=uninstall\n' ;;
esac
PROBE
mkdir -p "${SHELLSCRIPT_HOME}/system-e2e"
assert_no_output "${LOADER} --installed 2>/dev/null" "system-e2e"
echo "a-package" > "${SHELLSCRIPT_HOME}/system-e2e/installed-packages.conf"
assert_output "${LOADER} --installed 2>/dev/null | grep '^system-e2e ' | awk '{print \$2}'" "yes"
rm -rf "${SHELLSCRIPT_HOME}/system-e2e" "${SHELLSCRIPT_HOME}/shellrc/ssh-agent-e2e-init.sh"

step "load: keeps the arguments of an install that worked, and only of that"
saved="${SHELLSCRIPT_HOME}/downloads"
load jq -- --version 1.7.1
assert_output "tr '\n' ' ' < '${saved}/jq.args'" "--version 1.7.1"
load yq
assert_exists "${saved}/yq.args"
assert_output "wc -c < '${saved}/yq.args' | tr -d ' '" "0"
load_fails jq -- --version 0.0.0
assert_exit 0 "${LOADER} jq -- --dry-run --version 1.8.0"
assert_exit 0 "${LOADER} jq -- --manifest"
assert_output "tr '\n' ' ' < '${saved}/jq.args'" "--version 1.7.1"

step "load: --upgrade installs again with those arguments: a given version stays"
assert_exit 0 "${LOADER} --upgrade"
assert_log "== jq: --version 1.7.1"
assert_log "== yq: (no arguments)"
assert_log "Upgraded: jq yq"
assert_output "jq --version" "jq-1.7.1"

step "load: --upgrade brings what follows the latest to it"
# As a yq installed with the defaults some time ago: an older one, and no version asked
load yq -- --version 4.44.1
: > "${saved}/yq.args"
assert_output "yq --version" "4.44.1"
assert_exit 0 "${LOADER} --upgrade yq"
assert_log "Upgraded: yq"
assert_no_output "yq --version" "4.44.1"
assert_output "jq --version" "jq-1.7.1"

step "load: --upgrade of what was installed before the arguments were kept"
rm -f "${saved}/yq.args"
assert_exit 0 "${LOADER} --upgrade yq"
assert_log "installed before the arguments were kept, with the defaults"

step "load: --upgrade leaves out what is not installed, and what cannot be upgraded"
fixture commands-e2e <<'PROBE'
#!/usr/bin/env bash
# commands-e2e.sh: a script whose arguments are commands
case "${1-}" in
  --manifest) printf 'BIN_FILES=\nFOLDERS=\nSHELLRC_FILE=$HOME/.shellscript/shellrc/commands-e2e-init.sh\nUPGRADE=no\n' ;;
  *) echo "# init" > "${SHELLSCRIPT_SHELLRC}/commands-e2e-init.sh"; touch "$HOME/e2e-commands-ran-$#" ;;
esac
PROBE
load commands-e2e -- start something
rm -f "${HOME}"/e2e-commands-ran-*
assert_exit 1 "${LOADER} --upgrade commands-e2e"
assert_log "cannot be upgraded this way"
assert_exit 1 "${LOADER} --upgrade kubectl"
assert_log "kubectl is not installed"
assert_exit 1 "${LOADER} --upgrade no-such-script-e2e"
assert_exit 0 "${LOADER} --upgrade"
assert_log "Upgraded: jq yq"
assert_output "ls ${HOME} | grep -c e2e-commands-ran || true" "0"

step "load: --upgrade says what failed, and fails"
fixture broken-e2e <<'PROBE'
#!/usr/bin/env bash
# broken-e2e.sh: a script that installed once, and fails since
case "${1-}" in
  --manifest) printf 'BIN_FILES=\nFOLDERS=\nSHELLRC_FILE=$HOME/.shellscript/shellrc/broken-e2e-init.sh\n' ;;
  *) [[ ! -e "${SHELLSCRIPT_SHELLRC}/broken-e2e-init.sh" ]] || exit 1
     echo "# init" > "${SHELLSCRIPT_SHELLRC}/broken-e2e-init.sh" ;;
esac
PROBE
load broken-e2e
assert_exit 1 "${LOADER} --upgrade"
assert_log "Upgraded: jq yq"
assert_log "Failed: broken-e2e"

step "load: purge forgets the arguments"
load remove -- jq --purge
assert_missing "${saved}/jq.args"
load remove -- yq --purge
rm -f "${SHELLSCRIPT_HOME}"/shellrc/*-e2e-init.sh

step "load: --completion"
rm -f "${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh"
assert_exit 0 "${LOADER} --completion"
assert_exists "${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh"

step "load: its folders are written by the user alone, and the cache is the user's alone, also where they were not"
# The permissions of each folder, without the setgid bit some homes have (Alpine)
modes="for d in ${SHELLSCRIPT_HOME} ${SHELLSCRIPT_HOME}/bin ${SHELLSCRIPT_HOME}/loader ${SHELLSCRIPT_HOME}/shellrc ${SHELLSCRIPT_HOME}/downloads; do stat -c %a \"\$d\" | grep -o '...\$'; done | tr '\n' ' '"
assert_output "$modes" "755 755 755 755 700 "
chmod 775 "${SHELLSCRIPT_HOME}" "${SHELLSCRIPT_HOME}"/{bin,loader,shellrc,downloads}
assert_output "$modes" "775 775 775 775 775 "
assert_exit 0 "${LOADER} --dont-run jq"
assert_output "$modes" "755 755 755 755 700 "

step "load: uses only what is signed by the key it has"
# A site of the test: packages of the working copy, signed by a key of the test, served
# from here. The loader and the installer are the working copy too, with that site and
# that key.
if on_image fedora; then sys_install gnupg2; else sys_install gnupg; fi
sys_install python3
site="$(mktemp -d)"
url="http://127.0.0.1:8765"
GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
gpg --batch --quiet --passphrase '' --quick-gen-key "e2e <e2e@example.org>" ed25519 sign never 2>/dev/null
test_key="$(gpg --export | base64 | tr -d '\n')"
to_site() { sed -e "s#https://shellscript.download#${url}#g" -e "s#https://packages.byjg.com/byjg.gpg#${url}/byjg.gpg#g" "$1"; }
sign() { gpg --batch --yes --quiet --detach-sign -o "$1.sig" "$1"; }
# publish <script file> <name> <version>: its packages, <name>.shs and <name>@<version>.shs,
# as the build makes them (the script with its version, a line of changelog) and the
# deploy signs them (inside: clearsigned)
publish() {
  { sed "3s/^# shs-version: .*/# shs-version: $3/" "$1"; echo '#==> CHANGELOG'; echo "$3: e2e $3"; } > "${site}/scripts/$2.shs"
  gpg --batch --yes --quiet --clearsign -o "${site}/scripts/$2.shs.asc" "${site}/scripts/$2.shs"
  mv "${site}/scripts/$2.shs.asc" "${site}/scripts/$2.shs"
  cp "${site}/scripts/$2.shs" "${site}/scripts/$2@$3.shs"
}
# versions <name> <version>...: the versions.txt of the site, signed
versions() {
  printf '%s %s\n' "$@" > "${site}/scripts/versions.txt"
  sign "${site}/scripts/versions.txt"
}
mkdir -p "${site}/scripts" "${site}/install"
publish "${PACKED_DIR}/jq.sh" jq 20260101.0
# Not signed, and signed by another key
{ cat "${PACKED_DIR}/yq.sh"; echo '#==> CHANGELOG'; } > "${site}/scripts/unsigned-e2e.shs"
{ cat "${PACKED_DIR}/yq.sh"; echo '#==> CHANGELOG'; } > "${site}/scripts/other-key-e2e.shs"
GNUPGHOME="$(mktemp -d)" bash -c 'gpg --batch --quiet --passphrase "" --quick-gen-key "other <other@example.org>" ed25519 sign never 2>/dev/null
  gpg --batch --quiet --clearsign -o "$1.asc" "$1" && mv "$1.asc" "$1"' _ "${site}/scripts/other-key-e2e.shs"
cp /repo/install/load-completion.sh "${site}/install/"
to_site /repo/install/loader > "${site}/install/loader"
# The key of the loader, in place of the one of shellscript.download
to_site "${PACKED_DIR}/load.sh" | awk -v key="$test_key" '
  /^SHELLSCRIPT_SIGNING_KEY="$/ { print "SHELLSCRIPT_SIGNING_KEY=\"" key "\""; skip = 1; next }
  skip && /^"$/ { skip = 0; next }
  !skip' > "${site}/scripts/load.sh"
gpg --export > "${site}/byjg.gpg"
for file in "${site}"/scripts/load.sh "${site}"/install/*; do sign "$file"; done
# The loader, as a package too: what the installer and --update download
publish "${site}/scripts/load.sh" load 20260101.0
# The options of the scripts published, for the completion
printf 'jq --version\nonly-published-e2e --only-option-e2e\n' > "${site}/scripts/completion.txt"
sign "${site}/scripts/completion.txt"
python3 -m http.server 8765 --bind 127.0.0.1 --directory "$site" >/dev/null 2>&1 &
server=$!
for _ in $(seq 50); do curl -fs "${url}/byjg.gpg" >/dev/null && break; sleep 0.2; done
signed_loader="/tmp/e2e-signed-load.sh"
cp "${site}/scripts/load.sh" "$signed_loader"
chmod +x "$signed_loader"
cached="${SHELLSCRIPT_HOME}/downloads"

rm -f "${cached}/jq.sh" "${cached}/jq.changelog"
assert_exit 0 "${signed_loader} --dont-run jq"
assert_log "Fetching: ${url}/scripts/jq.shs"
assert_output "sed -n 3p '${cached}/jq.sh'" "# shs-version: 20260101.0"
assert_output "cat '${cached}/jq.changelog'" "20260101.0: e2e 20260101.0"
assert_output "cmp <(sed 3d '${PACKED_DIR}/jq.sh') <(sed 3d '${cached}/jq.sh') && echo same" "same"
assert_missing "${cached}/lib"

# Changed after it was signed: refused, and what was there stays
sed -i 's/^set -euo pipefail$/set -euo pipefail # tampered-e2e/' "${site}/scripts/jq.shs"
assert_exit 3 "${signed_loader} --update --dont-run jq"
assert_log "is not signed by the key of shellscript.download"
assert_no_output "cat '${cached}/jq.sh'" "tampered-e2e"
publish "${PACKED_DIR}/jq.sh" jq 20260101.0

assert_exit 3 "${signed_loader} --dont-run unsigned-e2e"
assert_log "${url}/scripts/unsigned-e2e.shs is not signed by the key of shellscript.download"
assert_missing "${cached}/unsigned-e2e.sh"
assert_exit 3 "${signed_loader} --dont-run other-key-e2e"
assert_log "is not signed by the key of shellscript.download"
assert_missing "${cached}/other-key-e2e.sh"
assert_exit 3 "${signed_loader} --dont-run not-published-e2e"
assert_log "Failed to download ${url}/scripts/not-published-e2e.shs"

# A package for a newer loader: refused, and nothing is written
publish "${PACKED_DIR}/yq.sh" newer-loader-e2e 20260101.0
sed -i 's/^# shs-requires-loader: 1$/# shs-requires-loader: 999/' "${site}/scripts/newer-loader-e2e.shs"
gpg --batch --yes --quiet --clearsign -o "${site}/scripts/newer-loader-e2e.shs.asc" "${site}/scripts/newer-loader-e2e.shs"
mv "${site}/scripts/newer-loader-e2e.shs.asc" "${site}/scripts/newer-loader-e2e.shs"
assert_exit 3 "${signed_loader} newer-loader-e2e"
assert_log "newer-loader-e2e needs a newer load.sh: run 'load.sh --update'"
assert_missing "${cached}/newer-loader-e2e.sh"

# What an older loader downloaded: the script, the file it shares next to it. It runs
# while that file is there; once it is not, the package takes its place.
cp "${SCRIPTS_DIR}/jq.sh" "${cached}/jq.sh"
mkdir -p "${cached}/lib"
cp "${SCRIPTS_DIR}/lib/binary-install.sh" "${cached}/lib/"
assert_exit 0 "${signed_loader} --dont-run jq"
assert_no_output "cat '${LOG_FILE}'" "Fetching"
rm -f "${cached}/lib/binary-install.sh"
assert_exit 0 "${signed_loader} --dont-run jq"
assert_log "Fetching: ${url}/scripts/jq.shs"
assert_output "sed -n 3p '${cached}/jq.sh'" "# shs-version: 20260101.0"
# The script itself says so when its file is missing, under a loader older than that
older="$(mktemp -d)"
cp "${SCRIPTS_DIR}/jq.sh" "${older}/jq.sh"
assert_exit 3 "bash ${older}/jq.sh --help"
assert_log "lib/binary-install.sh, which this script needs, is missing: run 'load.sh --update'"

# A version, pinned: <script>@<version>. --update, --upgrade and the listing keep it; the
# script without @ follows the latest again.
cat > /tmp/e2e-pinned.sh <<'PROBE'
#!/usr/bin/env bash
# pinned-e2e.sh: a script with versions
# shs-version: none
# shs-requires-loader: 1
case "${1-}" in
  --manifest) printf 'BIN_FILES=\nFOLDERS=\nSHELLRC_FILE=$HOME/.shellscript/shellrc/pinned-e2e-init.sh\n' ;;
  *) echo "# $(sed -n 3p "${BASH_SOURCE[0]}")" > "${SHELLSCRIPT_SHELLRC}/pinned-e2e-init.sh" ;;
esac
PROBE
publish /tmp/e2e-pinned.sh pinned-e2e 20260101.0
publish /tmp/e2e-pinned.sh pinned-e2e 20260102.0
init="${SHELLSCRIPT_HOME}/shellrc/pinned-e2e-init.sh"
assert_exit 0 "${signed_loader} pinned-e2e@20260101.0"
assert_log "Fetching: ${url}/scripts/pinned-e2e@20260101.0.shs"
assert_output "cat '${init}'" "shs-version: 20260101.0"
assert_output "cat '${cached}/pinned-e2e.pin'" "20260101.0"
assert_output "${signed_loader} --installed 2>/dev/null | grep '^pinned-e2e '" "@20260101.0"
assert_output "${signed_loader} --changelog pinned-e2e 2>/dev/null" "20260101.0: e2e 20260101.0"
assert_exit 0 "${signed_loader} --upgrade pinned-e2e"
assert_output "cat '${init}'" "shs-version: 20260101.0"
assert_exit 0 "${signed_loader} --update --dont-run pinned-e2e"
assert_output "sed -n 3p '${cached}/pinned-e2e.sh'" "shs-version: 20260101.0"
assert_exit 3 "${signed_loader} --dont-run pinned-e2e@20250101.0"
assert_output "cat '${cached}/pinned-e2e.pin'" "20260101.0"
assert_exit 2 "${signed_loader} --dont-run pinned-e2e@latest"
assert_log "not a version: latest"
assert_exit 0 "${signed_loader} pinned-e2e"
assert_output "cat '${init}'" "shs-version: 20260102.0"
assert_missing "${cached}/pinned-e2e.pin"
# Purge forgets it, as it forgets the arguments
assert_exit 0 "${signed_loader} --dont-run pinned-e2e@20260101.0"
assert_exit 0 "${signed_loader} remove -- pinned-e2e --purge"
assert_missing "${cached}/pinned-e2e.pin"
# A script that needs a pinned one: require_script installs it at that version, and the
# pin stays
cat > /tmp/e2e-dep.sh <<'PROBE'
#!/usr/bin/env bash
# dep-e2e.sh: a script another one needs
# shs-version: none
# shs-requires-loader: 1
case "${1-}" in
  --manifest) printf 'BIN_FILES=dep-e2e\nFOLDERS=\nSHELLRC_FILE=\n' ;;
  *) printf '#!/bin/sh\necho "%s"\n' "$(sed -n 3p "${BASH_SOURCE[0]}")" > "${SHELLSCRIPT_BIN}/dep-e2e"
     chmod +x "${SHELLSCRIPT_BIN}/dep-e2e" ;;
esac
PROBE
publish /tmp/e2e-dep.sh dep-e2e 20260101.0
publish /tmp/e2e-dep.sh dep-e2e 20260102.0
fixture needs-dep-e2e <<'PROBE'
#!/usr/bin/env bash
set -euo pipefail
require_script dep-e2e
dep-e2e
PROBE
assert_exit 0 "${signed_loader} dep-e2e@20260101.0"
assert_exit 0 "${signed_loader} remove -- dep-e2e"
assert_missing "${SHELLSCRIPT_HOME}/bin/dep-e2e"
assert_output "${signed_loader} needs-dep-e2e 2>/dev/null" "shs-version: 20260101.0"
assert_output "cat '${cached}/dep-e2e.pin'" "20260101.0"
# remove downloads a script it does not have through the loader that runs it: from its
# site, checked against its key
rm -f "${cached}/dep-e2e.sh" "${cached}/dep-e2e.changelog"
assert_exit 0 "${signed_loader} remove -- dep-e2e --purge"
assert_output "sed -n 3p '${cached}/dep-e2e.sh'" "shs-version: 2026010"
assert_missing "${SHELLSCRIPT_HOME}/bin/dep-e2e"
assert_missing "${cached}/dep-e2e.pin"
rm -f "${cached}/dep-e2e.sh" "${cached}/dep-e2e.changelog" "${cached}/needs-dep-e2e.sh"

# The changelog of a script this machine does not have: the one published
printf '20260101.0: e2e not cached\n' > "${site}/scripts/not-cached-e2e.changelog.txt"
sign "${site}/scripts/not-cached-e2e.changelog.txt"
assert_output "${signed_loader} --changelog not-cached-e2e 2>/dev/null" "20260101.0: e2e not cached"
assert_missing "${cached}/not-cached-e2e.changelog"
assert_output "${signed_loader} --version 2>/dev/null" "shs-requires-loader 2"

# A script that changes the system: one copy for every user, owned by root, with its
# changelog
shared="/var/lib/shellscript/scripts"
cat > /tmp/e2e-shared.sh <<'PROBE'
#!/usr/bin/env bash
# shared-e2e.sh: a script that changes the system
# shs-version: none
# shs-requires-loader: 1
SYSTEM_SCRIPT=yes
echo "ran from $(dirname "${BASH_SOURCE[0]}")"
PROBE
publish /tmp/e2e-shared.sh shared-e2e 20260101.0
versions jq 20260101.0 shared-e2e 20260101.0 pinned-e2e 20260102.0
assert_exit 0 "${signed_loader} shared-e2e"
assert_log "Sharing shared-e2e.sh with every user of this machine"
assert_log "ran from ${shared}"
assert_output "stat -c '%U %a' ${shared}/shared-e2e.sh" "root 755"
assert_output "stat -c '%U %a' ${shared}/shared-e2e.changelog" "root 644"
assert_missing "${cached}/shared-e2e.sh"
# Run again: from there, with nothing downloaded
assert_exit 0 "${signed_loader} shared-e2e"
assert_log "ran from ${shared}"
assert_no_output "cat '${LOG_FILE}'" "Fetching"
# --update never calls sudo: a sudo first on the PATH says if it is called
nosudo="$(mktemp -d)"
printf '#!/bin/sh\ntouch /tmp/e2e-sudo-called\nexit 1\n' > "${nosudo}/sudo"
chmod +x "${nosudo}/sudo"
rm -f /tmp/e2e-sudo-called
# Nothing newer: nothing is written
shared_date="$(stat -c %Y "${shared}/shared-e2e.sh")"
sleep 1
assert_exit 0 "PATH=${nosudo}:\$PATH ${signed_loader} --update --dont-run shared-e2e"
assert_output "stat -c %Y '${shared}/shared-e2e.sh'" "$shared_date"
assert_missing /tmp/e2e-sudo-called
# Changed after it was signed: refused, and the shared copy stays
sed -i 's/^SYSTEM_SCRIPT=yes$/SYSTEM_SCRIPT=yes # tampered-e2e/' "${site}/scripts/shared-e2e.shs"
assert_exit 3 "${signed_loader} --update --dont-run shared-e2e"
assert_no_output "cat '${shared}/shared-e2e.sh'" "tampered-e2e"
# Newer, and signed: --update leaves the shared copy, says how to update it, and runs
# the one it has
publish /tmp/e2e-shared.sh shared-e2e 20260102.0
versions jq 20260101.0 shared-e2e 20260102.0 pinned-e2e 20260102.0
assert_exit 4 "PATH=${nosudo}:\$PATH ${signed_loader} --update --dont-run shared-e2e"
assert_log "'load.sh --update-system' updates it (requires admin)"
assert_output "sed -n 3p '${shared}/shared-e2e.sh'" "shs-version: 20260101.0"
assert_exit 0 "PATH=${nosudo}:\$PATH ${signed_loader} --update shared-e2e"
assert_log "ran from ${shared}"
assert_missing /tmp/e2e-sudo-called
# --update alone says it too, on the line of the script. In a HOME of its own, with
# what that one checks: a script one version behind, and one of an older loader with its
# lib, which the update replaces by the package and then the lib is not needed.
update_home="$(mktemp -d)"
mkdir -p "${update_home}/.shellscript/bin" "${update_home}/.shellscript/downloads/lib"
cp "$signed_loader" "${update_home}/.shellscript/bin/load.sh"
gpgv --keyring "${site}/byjg.gpg" --output - "${site}/scripts/pinned-e2e@20260101.0.shs" 2>/dev/null \
  | sed '/^#==> CHANGELOG$/,$d' > "${update_home}/.shellscript/downloads/pinned-e2e.sh"
cp "${SCRIPTS_DIR}/jq.sh" "${update_home}/.shellscript/downloads/jq.sh"
cp "${SCRIPTS_DIR}/lib/binary-install.sh" "${update_home}/.shellscript/downloads/lib/"
# The rc file of a loader installed before the loader-path block: one block, at the end
printf 'alias e2e=true\n\n# >>> loader-shellrc >>>\necho e2e-old-block\n# <<< loader-shellrc <<<\n' > "${update_home}/.bashrc"
outdated="HOME=${update_home} bash ${update_home}/.shellscript/bin/load.sh --outdated"
# --outdated lists what --update downloads: version had, version published. It downloads
# nothing, and only what is signed says what is published.
cksum "${update_home}"/.shellscript/downloads/*.sh > /tmp/e2e-cache-before
assert_exit 0 "${outdated} 2>/dev/null"
cp "$LOG_FILE" /tmp/e2e-outdated.log
assert_output "awk '\$1 == \"pinned-e2e\" { print \$2, \$3 }' /tmp/e2e-outdated.log" "20260101.0 20260102.0"
assert_output "awk '\$1 == \"jq\" { print \$2, \$3 }' /tmp/e2e-outdated.log" "- 20260101.0"
assert_output "awk '\$1 == \"shared-e2e\" { print \$2, \$3 }' /tmp/e2e-outdated.log" "20260101.0 20260102.0"
assert_output "cksum ${update_home}/.shellscript/downloads/*.sh | cmp - /tmp/e2e-cache-before && echo same" "same"
cp "${site}/scripts/versions.txt" /tmp/e2e-versions.txt
echo "jq 20990101.0" >> "${site}/scripts/versions.txt"
assert_exit 3 "${outdated}"
assert_log "versions.txt is not signed by the key of shellscript.download"
cp /tmp/e2e-versions.txt "${site}/scripts/versions.txt"
assert_exit 0 "HOME=${update_home} PATH=${nosudo}:\$PATH bash ${update_home}/.shellscript/bin/load.sh --update 2>/dev/null"
cp "$LOG_FILE" /tmp/e2e-update.log
assert_output "grep '^shared-e2e.sh ' /tmp/e2e-update.log" "skipped, use 'load.sh --update-system' to update: requires admin"
assert_output "grep '^pinned-e2e.sh ' /tmp/e2e-update.log" "updated from 20260101.0 to 20260102.0"
assert_output "grep -A1 '^pinned-e2e.sh ' /tmp/e2e-update.log" "    20260102.0: e2e 20260102.0"
assert_output "grep '^jq.sh ' /tmp/e2e-update.log" "updated to 20260101.0"
assert_missing "${update_home}/.shellscript/downloads/lib"
assert_missing /tmp/e2e-sudo-called
# The shell init too, by the installer of the site: both blocks, in place of the old one
assert_output "grep '^shell init ' /tmp/e2e-update.log" "updated"
assert_output "sed -n 1p '${update_home}/.bashrc'" "alias e2e=true"
assert_output "grep -c '^# >>> loader-path >>>\$' '${update_home}/.bashrc'" "1"
assert_output "grep -c '^# >>> loader-shellrc >>>\$' '${update_home}/.bashrc'" "1"
assert_no_output "cat '${update_home}/.bashrc'" "e2e-old-block"
assert_exists "${update_home}/.shellscript/shellrc/00-setup.sh"
# Again: what has the version published is not downloaded
mv "${site}/scripts/pinned-e2e.shs" "${site}/scripts/pinned-e2e.shs.e2e-off"
assert_exit 0 "HOME=${update_home} PATH=${nosudo}:\$PATH bash ${update_home}/.shellscript/bin/load.sh --update 2>/dev/null"
assert_output "grep '^pinned-e2e.sh ' '${LOG_FILE}'" "up to date"
mv "${site}/scripts/pinned-e2e.shs.e2e-off" "${site}/scripts/pinned-e2e.shs"
# --update-system updates it, with sudo
assert_exit 0 "${signed_loader} --update-system --dont-run shared-e2e"
assert_output "sed -n 3p '${shared}/shared-e2e.sh'" "shs-version: 20260102.0"
# Now everything has the version published; a pinned script behind it is listed, kept
assert_output "${outdated} 2>&1" "Every script on this machine is up to date."
assert_no_output "${outdated} 2>/dev/null" "SCRIPT"
sed -i '3s/.*/# shs-version: 20260101.0/' "${update_home}/.shellscript/downloads/pinned-e2e.sh"
echo 20260101.0 > "${update_home}/.shellscript/downloads/pinned-e2e.pin"
assert_output "${outdated} 2>/dev/null | grep '^pinned-e2e '" "pinned, kept by --update"
assert_exit 2 "${signed_loader} --developer /tmp --outdated"
# One in the cache of the user, from an older loader: runs from there. --update leaves
# it there; --update-system moves it where every user has it.
sudo rm -f "${shared}/shared-e2e.sh" "${shared}/shared-e2e.changelog"
gpgv --keyring "${site}/byjg.gpg" --output - "${site}/scripts/shared-e2e.shs" 2>/dev/null \
  | sed '/^#==> CHANGELOG$/,$d' > "${cached}/shared-e2e.sh"
chmod +x "${cached}/shared-e2e.sh"
assert_exit 0 "${signed_loader} shared-e2e"
assert_log "ran from ${cached}"
assert_exit 0 "PATH=${nosudo}:\$PATH ${signed_loader} --update --dont-run shared-e2e"
assert_missing "${shared}/shared-e2e.sh"
assert_exists "${cached}/shared-e2e.sh"
assert_missing /tmp/e2e-sudo-called
assert_exit 0 "${signed_loader} --update-system --dont-run shared-e2e"
assert_exists "${shared}/shared-e2e.sh"
assert_exists "${shared}/shared-e2e.changelog"
assert_missing "${cached}/shared-e2e.sh"
sudo rm -rf "$shared"

# The completion: the loader writes it, and takes nothing from the site for it (an older
# loader downloads install/load-completion.sh: one changed there, even signed, is not used)
echo "# tampered-e2e" >> "${site}/install/load-completion.sh"
sign "${site}/install/load-completion.sh"
rm -f "${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh"
assert_exit 0 "${signed_loader} --completion"
assert_output "cat '${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh'" "_load_sh_completion"
assert_no_output "cat '${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh'" "tampered-e2e"

# The installer, with the key of its site: load.shs, checked, in a folder of its own, and
# bin/load.sh a link to it
installed="${SHELLSCRIPT_HOME}/bin/load.sh"
loader_file="${SHELLSCRIPT_HOME}/loader/load.sh"
cp "$loader_file" /tmp/e2e-installed-load.sh
sed -i 's/^set -euo pipefail$/set -euo pipefail # tampered-e2e/' "${site}/scripts/load.shs"
assert_exit 3 "sh ${site}/install/loader"
assert_log "is not signed by ${url}/byjg.gpg"
assert_output "cmp '${loader_file}' /tmp/e2e-installed-load.sh && echo kept" "kept"
publish "${site}/scripts/load.sh" load 20260101.0
assert_exit 0 "sh ${site}/install/loader"
assert_output "readlink '${installed}'" "../loader/load.sh"
assert_output "readlink '${SHELLSCRIPT_HOME}/bin/shs'" "load.sh"
assert_output "cmp <(gpgv --keyring '${site}/byjg.gpg' --output - '${site}/scripts/load.shs' 2>/dev/null | sed '/^#==> CHANGELOG\$/,\$d') '${loader_file}' && echo installed" "installed"
assert_output "cat '${SHELLSCRIPT_HOME}/loader/load.changelog'" "20260101.0: e2e 20260101.0"
assert_output "cat '${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh'" "_load_sh_completion"
assert_missing "${SHELLSCRIPT_HOME}/loader/load.shs"
assert_missing "${SHELLSCRIPT_HOME}/loader/load.checked"
assert_missing "${installed}.sig"

# The loader, a package as any script: --update updates it when a newer one is published,
# and only when it is signed. In a HOME of its own, installed from the site.
loader_home="$(mktemp -d)"
lh_loader="HOME=${loader_home} PATH=${nosudo}:\$PATH ${loader_home}/.shellscript/bin/load.sh"
assert_exit 0 "HOME=${loader_home} sh ${site}/install/loader"
assert_output "cat '${loader_home}/.shellscript/downloads/completion.txt'" "only-published-e2e --only-option-e2e"
publish "${site}/scripts/load.sh" load 20260102.0
versions load 20260102.0 jq 20260101.0
sed -i 's/^set -euo pipefail$/set -euo pipefail # tampered-e2e/' "${site}/scripts/load.shs"
assert_exit 0 "${lh_loader} --update 2>/dev/null"
assert_output "grep '^load.sh ' '${LOG_FILE}'" "could not be downloaded, kept as it is"
assert_output "sed -n 3p '${loader_home}/.shellscript/loader/load.sh'" "shs-version: 20260101.0"
publish "${site}/scripts/load.sh" load 20260102.0
assert_exit 0 "${lh_loader} --update 2>/dev/null"
assert_output "grep '^load.sh ' '${LOG_FILE}'" "updated from 20260101.0 to 20260102.0"
assert_output "sed -n 3p '${loader_home}/.shellscript/loader/load.sh'" "shs-version: 20260102.0"
assert_output "readlink '${loader_home}/.shellscript/bin/load.sh'" "../loader/load.sh"
assert_exit 0 "${lh_loader} --update 2>/dev/null"
assert_output "grep '^load.sh ' '${LOG_FILE}'" "up to date"
# load@<version> pins it: --update keeps it, load without @ follows the latest again
assert_exit 0 "${lh_loader} --dont-run load@20260101.0"
assert_output "sed -n 3p '${loader_home}/.shellscript/loader/load.sh'" "shs-version: 20260101.0"
assert_output "cat '${loader_home}/.shellscript/loader/load.pin'" "20260101.0"
assert_exit 0 "${lh_loader} --update 2>/dev/null"
assert_output "grep '^load.sh ' '${LOG_FILE}'" "pinned at 20260101.0, kept"
assert_output "sed -n 3p '${loader_home}/.shellscript/loader/load.sh'" "shs-version: 20260101.0"
assert_exit 0 "${lh_loader} --dont-run load"
assert_output "sed -n 3p '${loader_home}/.shellscript/loader/load.sh'" "shs-version: 20260102.0"
assert_missing "${loader_home}/.shellscript/loader/load.pin"
# A loader older than its folder cannot be pinned: its --update would not keep the pin
grep -v '^LOADER_DIR=' "${site}/scripts/load.sh" > /tmp/e2e-old-loader.sh
publish /tmp/e2e-old-loader.sh load 20250101.0
publish "${site}/scripts/load.sh" load 20260102.0
assert_exit 3 "${lh_loader} --dont-run load@20250101.0"
assert_log "load@20250101.0 cannot be pinned"
assert_output "sed -n 3p '${loader_home}/.shellscript/loader/load.sh'" "shs-version: 20260102.0"
assert_missing "${loader_home}/.shellscript/loader/load.pin"
# The scripts are not where the loader is: without them, it still works
rm -rf "${loader_home}/.shellscript/downloads"
assert_exit 0 "${lh_loader} --dont-run jq"
assert_exists "${loader_home}/.shellscript/downloads/jq.sh"
# A loader installed before its folder: bin/load.sh a file, its copy in downloads, and no
# folder. --update makes the folder and bin/load.sh the link, the copy goes, and nothing
# says a file is missing.
cp "${loader_home}/.shellscript/loader/load.sh" /tmp/e2e-file-load.sh
rm -rf "${loader_home}/.shellscript/bin/load.sh" "${loader_home}/.shellscript/loader"
cp /tmp/e2e-file-load.sh "${loader_home}/.shellscript/bin/load.sh"
cp /tmp/e2e-file-load.sh "${loader_home}/.shellscript/downloads/load.sh"
assert_exit 0 "${lh_loader} --update"
assert_no_output "cat '${LOG_FILE}'" "No such file"
assert_output "grep '^load.sh ' '${LOG_FILE}'" "updated to 20260102.0"
assert_output "readlink '${loader_home}/.shellscript/bin/load.sh'" "../loader/load.sh"
assert_missing "${loader_home}/.shellscript/downloads/load.sh"

# The completion: before --, the options of load.sh and the names of the scripts this
# machine has or can download (versions.txt); after --, the options of the script, read
# from it, which it does not run, or from completion.txt for one the machine does not have
cat > /tmp/e2e-complete.sh <<'COMPLETE'
source "$HOME/.shellscript/shellrc/01-load-completion.sh"
COMP_WORDS=("$@")
COMP_CWORD=$(($# - 1))
_load_sh_completion
printf '%s\n' "${COMPREPLY[@]}"
COMPLETE
cat > "${loader_home}/.shellscript/downloads/probe-e2e.sh" <<'PROBE'
#!/usr/bin/env bash
touch /tmp/e2e-probe-ran
print_usage() {
  cat <<'USAGE'
Usage: probe-e2e [options]
  --probe-option-e2e   An option
USAGE
}
PROBE
rm -f /tmp/e2e-probe-ran
complete_words="HOME=${loader_home} bash /tmp/e2e-complete.sh"
assert_output "${complete_words} load.sh --out" "--outdated"
assert_output "${complete_words} load.sh '' | grep -x jq" "jq"
assert_output "${complete_words} load.sh '' | grep -x probe-e2e" "probe-e2e"
assert_output "${complete_words} load.sh '' | grep -x load" "load"
versions load 20260102.0 jq 20260101.0 only-published-e2e 20260101.0
assert_exit 0 "${lh_loader} --update 2>/dev/null"
assert_output "${complete_words} load.sh only-pub" "only-published-e2e"
assert_output "${complete_words} load.sh probe-e2e -- --probe" "--probe-option-e2e"
assert_output "${complete_words} load.sh --developer /tmp probe-e2e@1 -- --probe" "--probe-option-e2e"
assert_output "${complete_words} load.sh --update jq -- --v" "--version"
assert_output "${complete_words} load.sh load -- --update-s" "--update-system"
assert_output "${complete_words} load.sh only-published-e2e -- --only" "--only-option-e2e"
assert_missing /tmp/e2e-probe-ran
# Before --, after the script: the options of load.sh, and --; not those of the script
assert_output "${complete_words} load.sh probe-e2e --dont" "--dont-run"
assert_output "${complete_words} load.sh probe-e2e - | grep -x -- --" "--"
assert_no_output "${complete_words} load.sh probe-e2e --probe" "--probe-option-e2e"
# completion.txt changed after it was signed: not used, the one there stays
echo "only-published-e2e --tampered-e2e" >> "${site}/scripts/completion.txt"
assert_exit 0 "${lh_loader} --update 2>/dev/null"
assert_no_output "${complete_words} load.sh only-published-e2e -- --tamp" "--tampered-e2e"
assert_output "${complete_words} load.sh only-published-e2e -- --only" "--only-option-e2e"

kill "$server"
unset GNUPGHOME
cp /tmp/e2e-installed-load.sh "$loader_file"
rm -f "${cached}/versions.txt" "${cached}/completion.txt"
rm -rf "${cached}/pinned-e2e.sh" "${cached}/pinned-e2e.changelog" "${init}" "${cached:?}/lib"
cp "${PACKED_DIR}/jq.sh" "${PACKED_DIR}/jq.changelog" "${cached}/"
cp /repo/install/load-completion.sh "${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh"

# The last step: it downloads what is published, and after it this machine no longer has
# the working copy of the loader and of the scripts
step "load: --update alone updates the loader, its completion and the scripts, and runs nothing"
installed="${SHELLSCRIPT_HOME}/bin/load.sh"
cached="${SHELLSCRIPT_HOME}/downloads"
working_copy="/tmp/e2e-load.sh"
cp "$installed" "$working_copy"
# Only what these steps check: jq, and a script that is not published. Every other script would be one more download of the same kind, through
# the same download() (its retries have a step of their own).
find "$cached" -maxdepth 1 -name '*.sh' ! -name jq.sh -delete
echo "# stale-e2e" >> "$installed"
echo "# stale-e2e" >> "${cached}/jq.sh"
rm -f "${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh"
# As a loader installed before shs: --update creates it
rm -f "${SHELLSCRIPT_HOME}/bin/shs"
fixture only-here-e2e <<'PROBE'
#!/usr/bin/env bash
touch "$HOME/e2e-update-ran-a-script"
PROBE
# The installed loader replaces itself while it runs
assert_exit 0 "${LOADER} --update 2>/dev/null"
cp "$LOG_FILE" /tmp/e2e-update.log
assert_output "grep '^load.sh ' /tmp/e2e-update.log" "updated"
assert_output "grep '^completion ' /tmp/e2e-update.log" "updated"
assert_output "grep '^shs ' /tmp/e2e-update.log" "created, a shortcut for load.sh"
assert_output "readlink '${SHELLSCRIPT_HOME}/bin/shs'" "load.sh"
assert_output "grep '^jq.sh ' /tmp/e2e-update.log" "updated"
assert_output "grep '^only-here-e2e.sh ' /tmp/e2e-update.log" "could not be downloaded, kept as it is"
assert_no_output "cat '${installed}' '${cached}/jq.sh'" "stale-e2e"
assert_output "head -c 2 '${installed}'; test -x '${installed}' && echo ' executable'" "#! executable"
assert_exists "${SHELLSCRIPT_HOME}/shellrc/01-load-completion.sh"
assert_exists "${cached}/only-here-e2e.sh"
assert_missing "${SHELLSCRIPT_HOME}/bin/jq"
assert_missing "${HOME}/e2e-update-ran-a-script"

step "load: --update again finds everything up to date, and leaves a command of its own named shs"
rm -f "${SHELLSCRIPT_HOME}/bin/shs"
printf '#!/bin/sh\necho mine-e2e\n' > "${SHELLSCRIPT_HOME}/bin/shs"
assert_exit 0 "bash ${working_copy} --update 2>/dev/null"
assert_output "cat '${SHELLSCRIPT_HOME}/bin/shs'" "mine-e2e"
assert_no_output "cat '${LOG_FILE}'" "a shortcut for load.sh"
cp "$LOG_FILE" /tmp/e2e-update.log
assert_output "grep '^load.sh ' /tmp/e2e-update.log" "up to date"
assert_output "grep '^completion ' /tmp/e2e-update.log" "up to date"
assert_output "grep '^jq.sh ' /tmp/e2e-update.log" "up to date"
assert_no_output "grep -v 'only-here-e2e' /tmp/e2e-update.log" "updated"

step "load: a download that fails leaves what was there"
echo "# kept-on-failure-e2e" >> "$installed"
assert_exit 0 "https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 bash ${working_copy} --update 2>/dev/null"
cp "$LOG_FILE" /tmp/e2e-update.log
assert_output "grep '^load.sh ' /tmp/e2e-update.log" "could not be downloaded, kept as it is"
assert_output "grep '^jq.sh ' /tmp/e2e-update.log" "could not be downloaded, kept as it is"
assert_output "cat '${installed}'" "kept-on-failure-e2e"
assert_missing "${SHELLSCRIPT_HOME}/bin/.load.sh.download"

step "load: --update alone is refused with --developer"
assert_exit 2 "bash ${working_copy} --developer ${SCRIPTS_DIR} --update"
assert_log "not with --developer"

finish

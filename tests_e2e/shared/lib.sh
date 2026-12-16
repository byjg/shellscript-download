#!/usr/bin/env bash
# lib.sh: what the tests share. Sourced by each test, never run.
#
# A test runs inside a container started by run.sh, as a regular user, on a machine
# where the loader is installed (see container.sh): it calls 'load.sh <script>', which
# runs the working copy of the scripts and not what is published.

set -euo pipefail

SCRIPTS_DIR="/repo/scripts"
# The scripts packed, as the loader keeps them: what the cache has when a test starts
PACKED_DIR="/packed"
TESTCASES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../testcases" && pwd)"
SHELLSCRIPT_HOME="${HOME}/.shellscript"
export PATH="${SHELLSCRIPT_HOME}/bin:${PATH}"

FAILURES=0
LOG_FILE="$(mktemp)"

step() { printf '\n== %s\n' "$*"; }
pass() { printf '  ok    %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; FAILURES=$((FAILURES + 1)); }

# The installed loader. Named by its path where the PATH of the test does not reach,
# such as under sudo.
LOADER="load.sh"
LOADER_PATH="${SHELLSCRIPT_HOME}/bin/load.sh"
# The loader as root, with the working copy of the scripts: root has none in its cache
ROOT_LOADER="sudo ${LOADER_PATH} --developer ${SCRIPTS_DIR}"

# Where a script keeps the state of what it installed on the system, for every user
SYSTEM_STATE="/var/lib/shellscript"

# Another user of the machine, for what is shared between users, and the loader as that
# user: the working copy, which every user can read (the home of the test may not be)
OTHER_USER="e2e-other-user"
OTHER_LOADER="sudo -u ${OTHER_USER} -H bash ${SCRIPTS_DIR}/load.sh --developer ${SCRIPTS_DIR}"
other_user() {
  id "$OTHER_USER" >/dev/null 2>&1 && return 0
  if command -v useradd >/dev/null 2>&1; then sudo useradd -m "$OTHER_USER"; else sudo adduser -D "$OTHER_USER"; fi
}

# load <script> [-- options]: runs the loader. Its output is shown only when it fails,
# or always with 'run.sh --verbose'.
load() {
  if $LOADER "$@" >"$LOG_FILE" 2>&1; then
    pass "load.sh $*"
    [[ -z "${E2E_VERBOSE:-}" ]] || sed 's/^/        /' "$LOG_FILE"
  else
    fail "load.sh $* (exit $?)"
    sed 's/^/        /' "$LOG_FILE"
  fi
}

# load_fails <script> [-- options]: the loader must stop with an error
load_fails() {
  if $LOADER "$@" >"$LOG_FILE" 2>&1; then
    fail "load.sh $* should have failed"
  else
    pass "load.sh $* fails"
  fi
}

# assert_exit <code> "<command>": the command ends with that exit code. What it printed
# is left in $LOG_FILE.
assert_exit() {
  local code=0
  bash -c "$2" >"$LOG_FILE" 2>&1 || code=$?
  if [[ "$code" == "$1" ]]; then pass "exit $1: $2"; else fail "$2: expected exit $1, got ${code}"; fi
}

# assert_log "<text>": what the last load, load_fails or assert_exit printed has the text
assert_log() {
  if grep -qF -- "$1" "$LOG_FILE"; then pass "printed: $1"; else fail "did not print: $1"; sed 's/^/        /' "$LOG_FILE"; fi
}

# assert_no_output "<command>" "<text>": the command does not print the text
assert_no_output() {
  local output
  output="$(bash -c "$1" 2>&1)" || true
  if [[ "$output" == *"$2"* ]]; then fail "$1: printed '$2'"; else pass "$1 does not print: $2"; fi
}

# fixture <name>: a script of the test itself, read from stdin, put in the cache of the
# loader as if it had been downloaded. Run it with: load.sh <name>
fixture() {
  cat > "${SHELLSCRIPT_HOME}/downloads/$1.sh"
  chmod +x "${SHELLSCRIPT_HOME}/downloads/$1.sh"
}

# home_snapshot: what is in the home, apart from the folders the loader always creates
home_snapshot() {
  # grep ends with 1 when it prints nothing: an empty home is not an error
  find "$HOME" -mindepth 1 2>/dev/null \
    | { grep -vx -e "${SHELLSCRIPT_HOME}" -e "${SHELLSCRIPT_HOME}/bin" -e "${SHELLSCRIPT_HOME}/shellrc" -e "${SHELLSCRIPT_HOME}/downloads" || true; } \
    | sort
}

# assert_output "<command>" "<text>": the command succeeds and prints the text
assert_output() {
  local output
  if output="$(bash -c "$1" 2>&1)" && [[ "$output" == *"$2"* ]]; then
    pass "$1 -> $2"
  else
    fail "$1: expected '$2', got '${output}'"
  fi
}

# hash -r: the shell remembers where it found a command, even after it is uninstalled
assert_command()    { hash -r; if command -v "$1" >/dev/null 2>&1; then pass "command: $1"; else fail "no command: $1"; fi; }
assert_no_command() { hash -r; if command -v "$1" >/dev/null 2>&1; then fail "command still there: $1"; else pass "no command: $1"; fi; }
assert_exists()  { if [[ -e "$1" ]]; then pass "exists: $1"; else fail "missing: $1"; fi; }
assert_missing() { if [[ -e "$1" || -L "$1" ]]; then fail "still there: $1"; else pass "gone: $1"; fi; }

# The version the 'current' link of a tool points at
current_version() { readlink "${SHELLSCRIPT_HOME}/$1/current"; }

# on_image <name>: true in a container of that image (ubuntu, fedora, alpine)
on_image() { [[ "$(. /etc/os-release && echo "$ID")" == "$1" ]]; }
skip() { printf '  skip  %s\n' "$*"; }

# sys_install <package>: installs with the package manager of the image, as a user
# would have done before running the script
sys_install() {
  if command -v apt-get >/dev/null 2>&1; then
    sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$1" >"$LOG_FILE" 2>&1
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y -q "$1" >"$LOG_FILE" 2>&1
  else
    sudo apk add -q "$1" >"$LOG_FILE" 2>&1
  fi
}

# sys_remove <package>: removes it with the package manager of the image, for a package
# the image comes with and a test must start without
sys_remove() {
  if command -v apt-get >/dev/null 2>&1; then
    sudo env DEBIAN_FRONTEND=noninteractive apt-get remove -y -qq "$1" >"$LOG_FILE" 2>&1
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf remove -y -q "$1" >"$LOG_FILE" 2>&1
  else
    sudo apk del -q "$1" >"$LOG_FILE" 2>&1
  fi
}

# in_new_session "<command>": as the user does after logging in again, which is when a
# new group membership takes effect
in_new_session() { printf 'sudo -u %s -H bash -lc %q' "$(id -un)" "$1"; }

# manifest_value <script> <KEY> [arguments]: what the manifest of a script declares, with
# $HOME expanded. The arguments go before --manifest, for the scripts that take a version.
manifest_value() {
  local script="$1" key="$2" value
  shift 2
  value="$($LOADER "$script" -- "$@" --manifest 2>/dev/null | sed -n "s/^${key}=//p")"
  eval "printf '%s' \"${value}\""
}

# assert_subuid_hint: a user without subordinate ids got the hint to add them
# (subuid_hint of lib/system-packages.sh), from the last load; then does what it says,
# as the user would
assert_subuid_hint() {
  grep -q "^$(id -un):" /etc/subuid 2>/dev/null && return 0
  assert_log "sudo tee -a /etc/subuid /etc/subgid"
  echo "$(id -un):100000:65536" | sudo tee -a /etc/subuid /etc/subgid >/dev/null
  pass "added the subordinate ids of the hint"
}

# finish: the last line of every test
finish() {
  rm -f "$LOG_FILE"
  if [[ "$FAILURES" -gt 0 ]]; then
    printf '\n%s check(s) failed\n' "$FAILURES"
    exit 1
  fi
  printf '\nAll checks passed\n'
}

# What the manifest of a script says 'load.sh remove' takes out, checked against the disk
assert_removed() {
  local name="$1" bin shellrc
  for bin in $(manifest_value "$name" BIN_FILES); do
    assert_missing "${SHELLSCRIPT_HOME}/bin/${bin}"
  done
  shellrc="$(manifest_value "$name" SHELLRC_FILE)"
  [[ -z "$shellrc" ]] || assert_missing "$shellrc"
}

# What 'load.sh remove --purge' takes out too. Read the folders before the purge: the
# manifest of some scripts depends on what is installed.
assert_purged() {
  local folder
  for folder in "$@"; do assert_missing "$folder"; done
}

# ---------------------------------------------------------------------------
# Shared tests
# ---------------------------------------------------------------------------

# test_single_binary <name> <old_version> "<version command>" [check]
# For the tools installed by lib/binary-install.sh: the latest version by default, one
# older version, remove and purge. <version command> prints the installed version.
# <check> is a function of the test that proves the tool works; it runs after each
# install. The containers have bash-completion: a tool whose manifest declares a shell
# init file must have its completion registered.
test_single_binary() {
  local name="$1" old_version="$2" version_cmd="$3" check="${4:-}"
  local tool_home="${SHELLSCRIPT_HOME}/${name}" wrapper="${SHELLSCRIPT_HOME}/bin/${name}"
  local latest shellrc
  shellrc="$(manifest_value "$name" SHELLRC_FILE)"

  step "${name}: install with the defaults (latest version)"
  load "$name"
  assert_exists "$wrapper"
  latest="$(current_version "$name")"
  assert_exists "${tool_home}/${latest}/${name}"
  assert_output "$version_cmd" "$latest"
  [[ -z "$check" ]] || "$check"

  if [[ -n "$shellrc" ]]; then
    step "${name}: command completion"
    assert_exists "$shellrc"
    assert_output ". /usr/share/bash-completion/bash_completion; . '${shellrc}'; complete -p ${name}" "${name}"
  fi

  step "${name}: install again changes nothing"
  load "$name"
  assert_output "cat '$LOG_FILE'" "already installed"

  step "${name}: install an older version (--version ${old_version})"
  if [[ "$latest" == "$old_version" ]]; then
    fail "the older version of the test is the latest one: pick another"
  fi
  load "$name" -- --version "$old_version"
  assert_output "$version_cmd" "$old_version"
  assert_exists "${tool_home}/${latest}/${name}"
  [[ -z "$check" ]] || "$check"

  step "${name}: a version that does not exist stops and changes nothing"
  load_fails "$name" -- --version 0.0.0
  assert_output "$version_cmd" "$old_version"
  assert_missing "${tool_home}/0.0.0"

  step "${name}: the wrapper does not depend on HOME"
  assert_output "HOME=/tmp/another-home ${version_cmd}" "$old_version"

  step "${name}: remove keeps the folder"
  load remove -- "$name"
  assert_missing "$wrapper"
  [[ -z "$shellrc" ]] || assert_missing "$shellrc"
  assert_exists "$tool_home"

  step "${name}: purge removes the folder"
  load "$name" -- --version "$old_version"
  load remove -- "$name" --purge
  assert_missing "$wrapper"
  assert_missing "$tool_home"
}

# test_system_package <name> <command> [check]
# For the scripts that install one package with lib/system-packages.sh: install, remove
# and purge, and a package that was already there is left alone. <check> is a function
# of the test that proves the tool works; it runs after the install.
test_system_package() {
  local name="$1" cmd="$2" check="${3:-}"
  local tool_home="${SHELLSCRIPT_HOME}/${name}"
  local state="${SYSTEM_STATE}/${name}"

  step "${name}: install with the defaults records it in the system state"
  load "$name"
  assert_command "$cmd"
  assert_output "cat '${state}/installed-packages.conf'" "$name"
  assert_output "cat '${state}/installed-by'" "$(id -un)"
  assert_output "${LOADER} --installed 2>/dev/null | grep '^${name} ' | awk '{print \$2}'" "yes"
  assert_output "${LOADER} --installed 2>/dev/null | grep '^${name} ' | awk '{print \$3}'" "system"
  [[ -z "$check" ]] || "$check"

  step "${name}: another user sees it installed system-wide, and leaves its upgrade to who installed it"
  other_user
  assert_output "${OTHER_LOADER} --installed 2>/dev/null | grep '^${name} '" "system (by $(id -un))"
  assert_exit 1 "${OTHER_LOADER} --upgrade ${name}"
  assert_log "is installed system-wide by $(id -un)"
  assert_exit 0 "${OTHER_LOADER} --upgrade"
  assert_log "left to them: ${name} (by $(id -un))"

  step "${name}: install again changes nothing"
  load "$name"
  assert_output "cat '$LOG_FILE'" "already installed"

  step "${name}: a user's remove keeps the package, there for every user"
  load remove -- "$name"
  assert_log "Root removes it with 'load.sh remove -- ${name} --force'"
  assert_command "$cmd"
  assert_exists "${state}/installed-packages.conf"
  assert_no_output "cat '${state}/installed-by'" "$(id -un)"
  assert_no_output "${LOADER} --installed 2>/dev/null" "${name} "

  step "${name}: --force is for root"
  load_fails remove -- "$name" --force
  assert_log "only root does it"
  assert_command "$cmd"

  step "${name}: root's remove keeps the package too, without --force"
  assert_exit 0 "${ROOT_LOADER} remove -- ${name}"
  assert_log "Root removes it with"
  assert_command "$cmd"

  step "${name}: root's remove --force uninstalls the package"
  assert_exit 0 "${ROOT_LOADER} remove -- ${name} --force"
  assert_no_command "$cmd"
  assert_missing "$state"

  step "${name}: purge removes the folder"
  load remove -- "$name" --purge
  assert_missing "$tool_home"

  step "${name}: what an older version recorded in the user's folder moves to the system state"
  if sys_install "$name"; then pass "installed ${name} with the package manager"; else fail "could not install ${name}"; fi
  mkdir -p "$tool_home"
  echo "$name" > "${tool_home}/installed-packages.conf"
  load "$name"
  assert_missing "${tool_home}/installed-packages.conf"
  assert_output "cat '${state}/installed-packages.conf'" "$name"
  assert_output "cat '${state}/installed-by'" "$(id -un)"
  assert_exit 0 "${ROOT_LOADER} remove -- ${name} --force"
  assert_no_command "$cmd"
  load remove -- "$name" --purge

  step "${name}: a package that was already installed is left alone"
  if sys_install "$name"; then pass "installed ${name} with the package manager"; else fail "could not install ${name}"; fi
  load "$name"
  assert_missing "${state}/installed-packages.conf"
  assert_exit 0 "${ROOT_LOADER} remove -- ${name} --force"
  assert_log "was not installed by this script"
  assert_command "$cmd"
  load remove -- "$name" --purge
}

# test_java_vendor <vendor> [<default> <other>]
# For the java-<vendor> installers of lib/java-install.sh: the Java installed by
# default (21), then another one (25), the active Java and java-use, remove and purge.
test_java_vendor() {
  # The version installed by default, and another one (21 and 25 when left out)
  local vendor="$1" name="java-$1" default="${2:-21}" other="${3:-25}"
  local vendor_home="${SHELLSCRIPT_HOME}/java-$1" java_home="${SHELLSCRIPT_HOME}/java"
  local shellrc="${SHELLSCRIPT_HOME}/shellrc/java-init.sh"
  local java="${java_home}/current/bin/java"

  step "${name}: install with the defaults (Java ${default}), downloaded to a folder of its own"
  # Where an older version downloaded it, a fixed name in /tmp: another user's file there
  # stopped the download
  sudo sh -c "echo e2e > '/tmp/${name}.tar.gz'; chmod 600 '/tmp/${name}.tar.gz'"
  load "$name"
  sudo rm -f "/tmp/${name}.tar.gz"
  assert_exists "${vendor_home}/${default}/bin/java"
  assert_output "${java} -version" "version \"${default}."
  assert_output ". '${shellrc}'; echo \$JAVA_HOME; java -version" "version \"${default}."
  assert_output ". '${shellrc}'; echo \$JAVA_HOME" "${java_home}/current"

  step "${name}: install again changes nothing"
  load "$name"
  assert_output "cat '$LOG_FILE'" "already installed"

  step "${name}: install another version (--version ${other}), which becomes the active Java"
  load "$name" -- --version "${other}"
  assert_output "${java} -version" "version \"${other}."
  assert_exists "${vendor_home}/${default}/bin/java"

  step "${name}: java-use picks another installed Java in one shell"
  assert_output ". '${shellrc}'; java-use ${vendor} ${default}; java -version" "version \"${default}."
  assert_output "${java} -version" "version \"${other}."

  step "${name}: a project file picks the Java, in its folder and below it"
  local asks="/tmp/e2e-java-asks"
  mkdir -p "${asks}/src"
  printf '<project>\n  <properties>\n    <maven.compiler.release>%s</maven.compiler.release>\n  </properties>\n</project>\n' \
    "$default" > "${asks}/pom.xml"
  assert_output "unset JAVA_HOME; . '${shellrc}'; cd ${asks}/src && java -version" "version \"${default}."
  assert_output "unset JAVA_HOME; . '${shellrc}'; cd /tmp && java -version" "version \"${other}."
  assert_output "unset JAVA_HOME; . '${shellrc}'; cd ${asks} && SHELLSCRIPT_AUTO_VERSION=0 java -version" "version \"${other}."
  assert_output "unset JAVA_HOME; . '${shellrc}'; cd ${asks} && java-use ${vendor} ${other}; java -version" "version \"${other}."

  step "${name}: a Java that is not installed shows the command, and asks only in a terminal"
  echo 17 > "${asks}/.java-version"
  assert_exit 1 "unset JAVA_HOME; . '${shellrc}'; cd ${asks} && java -version </dev/null"
  assert_log "load.sh ${name} -- --version 17 --keep-default"
  rm -rf "${asks:?}"

  step "${name}: --keep-default installs a Java and keeps the active one"
  load "$name" -- --version "${default}" --keep-default
  assert_output "${java} -version" "version \"${other}."

  step "${name}: a version that is not LTS asks first, and installs nothing on 'n'"
  assert_output "echo n | ${LOADER} ${name} -- --version 22" "Aborted."
  assert_missing "${vendor_home}/22"

  step "${name}: remove keeps the folders"
  load remove -- "$name"
  assert_missing "$shellrc"
  assert_exists "${vendor_home}/${default}/bin/java"

  step "${name}: purge removes the versions and the active Java"
  load "$name" -- --version "${other}"
  load remove -- "$name" --purge
  assert_purged "$vendor_home" "$java_home"
  assert_missing "$shellrc"
}

# test_java_build_tool <name> <old_version> "<version command>" "<latest text>" "<old text>"
# For the tools that need Java to run (maven, ant): the latest version by default, one
# older version, remove and purge. Java comes from java-temurin.
test_java_build_tool() {
  local name="$1" old_version="$2" version_cmd="$3" latest_text="$4" old_text="$5"
  local tool_home="${SHELLSCRIPT_HOME}/${name}" java_rc="${SHELLSCRIPT_HOME}/shellrc/java-init.sh"
  local shellrc bin
  shellrc="$(manifest_value "$name" SHELLRC_FILE)"

  step "${name}: needs Java"
  load java-temurin

  step "${name}: install with the defaults (latest version)"
  load "$name"
  for bin in $(manifest_value "$name" BIN_FILES); do
    assert_exists "${SHELLSCRIPT_HOME}/bin/${bin}"
  done
  assert_exists "$shellrc"
  assert_output ". '${java_rc}'; ${version_cmd}" "$latest_text"

  step "${name}: install again downloads nothing, --force does"
  load "$name"
  assert_log "is already installed. Skipping download"
  load "$name" -- --force
  assert_log "Downloading"
  assert_output ". '${java_rc}'; ${version_cmd}" "$latest_text"

  step "${name}: install an older version (--version ${old_version})"
  load "$name" -- --version "$old_version"
  assert_output ". '${java_rc}'; ${version_cmd}" "$old_text"

  step "${name}: a version that does not exist stops and changes nothing"
  load_fails "$name" -- --version 0.0.0
  assert_output ". '${java_rc}'; ${version_cmd}" "$old_text"

  step "${name}: the wrapper does not depend on HOME"
  assert_output ". '${java_rc}'; HOME=/tmp/another-home ${version_cmd}" "$old_text"

  step "${name}: remove keeps the folder"
  load remove -- "$name"
  assert_removed "$name"
  assert_exists "$tool_home"

  step "${name}: purge removes the folder"
  load "$name" -- --version "$old_version"
  load remove -- "$name" --purge
  assert_removed "$name"
  assert_purged "$tool_home"
}

# test_docker_wrapper <script> <tool> <command> <version> <older_version> "<version text>"
# For the Docker-backed wrappers of lib/docker-wrapper.sh (php-docker, node-docker): a
# version, an older one, the options they share, remove and purge. <tool> is the folder
# under ~/.shellscript, <command> the main wrapper, and <version text> what
# '<command> --version' prints, with %s where the version goes.
# The test defines in_container <command> "<shell command>": it prints the command line
# that runs a shell command inside the container of the wrapper. It may define
# extra_checks, which runs after the first install, and container_path <path>, which
# prints where a folder of the host is inside the container when it is not the same path.
# It may define project_asks <folder> <version>, which writes in <folder> the project
# file that asks for that version (composer.json, package.json), and <missing>, a version
# the script can install that the test does not install.
test_docker_wrapper() {
  local script="$1" tool="$2" cmd="$3" version="$4" older="$5" version_text="$6" missing="${7:-}"
  local tool_home="${SHELLSCRIPT_HOME}/${tool}" shellrc="${SHELLSCRIPT_HOME}/shellrc/${tool}-init.sh"
  local project="/tmp/e2e-project" extra="${HOME}/e2e-extra" postinstall="/tmp/e2e-postinstall.sh"
  local user bin extra_inside
  user="$(id -un)"
  extra_inside="$extra"
  if declare -F container_path >/dev/null; then extra_inside="$(container_path "$extra")"; fi
  # shellcheck disable=SC2059  # the format comes from the test
  local text_version text_older
  text_version="$(printf "$version_text" "$version")"
  text_older="$(printf "$version_text" "$older")"
  mkdir -p "$project" "$extra"
  echo "from the extra volume" > "${extra}/file.txt"
  printf '#!/bin/sh\necho "post-install ran" > /e2e-postinstall\n' > "$postinstall"
  # The wrappers mount the current folder: work from a project, as a user does
  cd "$project"

  step "${script}: a version is required"
  load_fails "$script"

  step "${script}: install version ${version}"
  load "$script" -- "$version"
  for bin in $(manifest_value "$script" BIN_FILES "$version"); do
    assert_exists "${SHELLSCRIPT_HOME}/bin/${bin}"
  done
  assert_output "${cmd} --version" "$text_version"
  assert_output "${cmd}${version} --version" "$text_version"
  if declare -F extra_checks >/dev/null; then extra_checks; fi

  step "${script}: runs in the current folder, as the user"
  assert_output "cd ${project} && $(in_container "$cmd" 'pwd')" "$project"
  assert_output "cd ${project} && $(in_container "$cmd" 'id -u')" "$(id -u)"
  assert_output "cd ${project} && $(in_container "$cmd" 'touch made-inside') && stat -c %U made-inside" "$user"

  step "${script}: forwards the environment"
  assert_output "E2E_FORWARDED=hello $(in_container "$cmd" 'printenv E2E_FORWARDED')" "hello"

  step "${script}: install an older version (${older}), which becomes the default"
  load "$script" -- "$older"
  assert_output "${cmd} --version" "$text_older"
  assert_output "${cmd}${older} --version" "$text_older"
  assert_output "${cmd}${version} --version" "$text_version"

  if declare -F project_asks >/dev/null; then
    local asks="/tmp/e2e-asks"
    mkdir -p "${asks}/sub"

    step "${script}: a project file picks the version, in its folder and below it"
    project_asks "$asks" "$version"
    assert_output "cd ${asks}/sub && ${cmd} --version" "$text_version"
    assert_output "cd ${project} && ${cmd} --version" "$text_older"
    assert_output "cd ${asks} && SHELLSCRIPT_AUTO_VERSION=0 ${cmd} --version" "$text_older"

    step "${script}: a version that is not installed shows the command, and asks only in a terminal"
    project_asks "$asks" "$missing"
    assert_exit 1 "cd ${asks} && ${cmd} --version </dev/null"
    assert_log "Install it with: load.sh ${script} -- ${missing} --keep-default"
    rm -rf "${asks:?}"

    step "${script}: --keep-default installs a version and keeps the default"
    load "$script" -- "$version" --keep-default
    assert_output "${cmd} --version" "$text_older"
    assert_output "${cmd}${version} --version" "$text_version"
  fi

  step "${script}: --add installs a package in the image, and keeps it for the next installs"
  assert_exit 127 "$(in_container "$cmd" 'jq --version')"
  load "$script" -- "$older" --add jq
  assert_output "cat '${tool_home}/packages.conf'" "jq"
  assert_output "$(in_container "$cmd" 'jq --version')" "jq-"
  load "$script" -- "$older"
  assert_output "$(in_container "$cmd" 'jq --version')" "jq-"

  step "${script}: --skip packages leaves them out of this install only"
  load "$script" -- "$older" --skip packages
  assert_exit 127 "$(in_container "$cmd" 'jq --version')"
  assert_output "cat '${tool_home}/packages.conf'" "jq"

  step "${script}: --volume mounts another folder"
  assert_no_output "cd ${project} && $(in_container "$cmd" "cat ${extra_inside}/file.txt")" "from the extra volume"
  load "$script" -- "$older" --volume "$extra"
  assert_output "cat '${tool_home}/volumes.conf'" "$extra"
  assert_output "cd ${project} && $(in_container "$cmd" "cat ${extra_inside}/file.txt")" "from the extra volume"

  step "${script}: --postinstall runs a script in the image, --no-postinstall forgets it"
  load "$script" -- "$older" --postinstall "$postinstall"
  assert_exists "${tool_home}/${older}/postinstall.sh"
  assert_output "$(in_container "$cmd" 'cat /e2e-postinstall')" "post-install ran"
  load "$script" -- "$older" --no-postinstall
  assert_missing "${tool_home}/${older}/postinstall.sh"
  assert_no_output "$(in_container "$cmd" 'cat /e2e-postinstall')" "post-install ran"

  step "${script}: the manifest of one version, and of everything"
  assert_output "${LOADER} ${script} -- ${older} --manifest 2>/dev/null" "FOLDERS=\$HOME/.shellscript/${tool}/${older}"
  assert_output "${LOADER} ${script} -- --manifest 2>/dev/null" "${cmd}${version}"
  assert_output "${LOADER} ${script} -- --manifest 2>/dev/null" "${cmd}${older}"

  step "${script}: remove takes out the wrappers of every version, keeps the folder"
  load remove -- "$script"
  assert_missing "${SHELLSCRIPT_HOME}/bin/${cmd}"
  assert_missing "${SHELLSCRIPT_HOME}/bin/${cmd}${version}"
  assert_missing "${SHELLSCRIPT_HOME}/bin/${cmd}${older}"
  assert_missing "$shellrc"
  assert_exists "$tool_home"

  step "${script}: purge removes the folder"
  load "$script" -- "$older"
  load remove -- "$script" --purge
  assert_missing "${SHELLSCRIPT_HOME}/bin/${cmd}"
  assert_missing "$tool_home"
}

#!/usr/bin/env bash
# export.sh: load.sh --export writes what installs again what is installed, the same way:
# every version of php-docker, java and the Node of nvm, the default one, what they keep
# besides their arguments, and the scripts that only have arguments. Removed, the file
# puts it all back, and exports the same again.
# images: ubuntu fedora
# vm: yes
# needs: docker
source "$(dirname "${BASH_SOURCE[0]}")/../shared/lib.sh"

export_file="/tmp/e2e-export.sh"
again_file="/tmp/e2e-export-again.sh"
php_home="${SHELLSCRIPT_HOME}/php"
postinstall="/tmp/e2e-postinstall.sh"
extra="${HOME}/e2e-extra"
nvm_shellrc="${SHELLSCRIPT_HOME}/shellrc/nvm-init.sh"
java="${SHELLSCRIPT_HOME}/java/current/bin/java"
mkdir -p "$extra"
printf '#!/bin/sh\necho "post-install ran" > /e2e-postinstall\n' > "$postinstall"
# The wrappers mount the current folder
cd "$extra"

step "export: what is installed"
load php-docker -- 8.3
load php-docker -- 8.4 --add jq --volume "$extra" --env E2E_EXPORT --postinstall "$postinstall"
echo "memory_limit=321M" >> "${php_home}/8.4/php.ini"
load --keep-args php-docker -- 8.2
load java-temurin -- --version 17
load java-temurin -- --version 21
load --keep-args java-temurin -- --version 25 --keep-default
load nvm
if on_image fedora; then sys_install libatomic; else sys_install libatomic1; fi
assert_output ". '${nvm_shellrc}'; nvm install 22 >/dev/null 2>&1; nvm alias e2e-node 22 >/dev/null; node --version" "v22."
load jq

step "export: --export writes the file, for the user alone"
assert_exit 0 "${LOADER} --export ${export_file}"
assert_output "stat -c %a ${export_file}" "600"
assert_output "bash -n ${export_file} && echo valid" "valid"
assert_output "cat ${export_file}" 'load.sh --keep-args "$SCRIPT" -- 8.2 --add jq --volume "$HOME"/e2e-extra --env E2E_EXPORT'
assert_output "cat ${export_file}" 'load.sh "$SCRIPT" -- 8.4 --add jq --volume "$HOME"/e2e-extra --env E2E_EXPORT'
assert_no_output "cat ${export_file}" "--postinstall"
assert_output "cat ${export_file}" 'load.sh "$SCRIPT" -- --version 21'
assert_output "cat ${export_file}" "nvm install v22."
assert_output "cat ${export_file}" "nvm alias e2e-node 22"

step "export: with a script, only that one"
assert_exit 0 "${LOADER} --export /tmp/e2e-export-jq.sh jq"
assert_output "grep -c '^SCRIPT=' /tmp/e2e-export-jq.sh" "1"
assert_exit 1 "${LOADER} --export /tmp/e2e-export-none.sh yq"
assert_log "yq is not installed"

step "export: removed, the file installs it all again"
load remove -- php-docker --purge
load remove -- java-temurin --purge
load remove -- nvm --purge
load remove -- jq
assert_exit 0 "bash ${export_file}"
assert_output "php --version" "PHP 8.4"
assert_output "php8.3 --version" "PHP 8.3"
assert_output "php8.2 --version" "PHP 8.2"
assert_output "php8.4 -r 'echo ini_get(\"memory_limit\");'" "321M"
assert_output "php8.4 -r 'echo file_exists(\"/e2e-postinstall\") ? \"ran\" : \"missing\";'" "ran"
assert_output "php8.4 -r 'passthru(\"jq --version\");'" "jq-"
assert_output "cat ${php_home}/volumes.conf" "$extra"
assert_output "cat ${php_home}/env.conf" "E2E_EXPORT"
assert_output "head -n 1 ${HOME}/.shellscript/downloads/php-docker.args" "8.4"
assert_output "${java} -version" "version \"21."
assert_exists "${SHELLSCRIPT_HOME}/java-temurin/17/bin/java"
assert_exists "${SHELLSCRIPT_HOME}/java-temurin/25/bin/java"
assert_output ". '${nvm_shellrc}'; node --version" "v22."
assert_output ". '${nvm_shellrc}'; nvm alias e2e-node" "22"
assert_command jq

step "export: exported again, it is the same"
assert_exit 0 "${LOADER} --export ${again_file}"
assert_exit 0 "diff <(sed 2d ${export_file}) <(sed 2d ${again_file})"

load remove -- php-docker --purge
load remove -- java-temurin --purge
load remove -- nvm --purge
load remove -- jq
finish

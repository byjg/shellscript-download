#!/usr/bin/env bash
# wsl-publish.sh: what it does outside WSL, the only place the tests run: it checks the
# ports, refuses to run, and its remove changes nothing. What it changes on Windows is
# not tested here.
source "$(dirname "${BASH_SOURCE[0]}")/../shared/lib.sh"

step "wsl-publish: asks for the ports"
load_fails wsl-publish
assert_log "--port <port>"

step "wsl-publish: a port is a number from 1 to 65535"
load_fails wsl-publish -- --port http
assert_log "--port must be a number"
load_fails wsl-publish -- --port 70000
assert_log "--port must be a number"

step "wsl-publish: is only for WSL 2, and changes nothing elsewhere"
before="$(home_snapshot)"
load_fails wsl-publish -- --port 2222
assert_log "only for WSL 2 on Windows"
load_fails wsl-publish -- --port 2222 --dry-run
assert_log "only for WSL 2 on Windows"
if [[ "$(home_snapshot)" == "$before" ]]; then pass "the home is unchanged"; else fail "the home changed"; fi

step "wsl-publish: remove outside WSL has nothing to take out"
load remove -- wsl-publish
assert_missing "${SHELLSCRIPT_HOME}/wsl-publish"

finish

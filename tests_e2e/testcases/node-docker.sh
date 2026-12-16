#!/usr/bin/env bash
# node-docker.sh: the node, npm, npx and yarn wrappers: a version, an older one, the
# options, remove and purge
# vm: yes
# needs: docker
source "$(dirname "${BASH_SOURCE[0]}")/../shared/lib.sh"

# in_container <command> "<shell command>": runs it inside the container of the wrapper
in_container() {
  printf "%s -e 'try { require(\"child_process\").execSync(\"%s\", {stdio: \"inherit\"}) } catch (e) { process.exit(e.status || 1) }'" "$1" "$2"
}

# The node wrappers mount the folders of the host under /c
container_path() {
  echo "/c$1"
}

extra_checks() {
  assert_exit 0 "npm --version"
  assert_exit 0 "npx --version"
  assert_exit 0 "yarn --version"
}

# project_asks <folder> <version>: a package.json that asks for that Node
project_asks() {
  printf '{\n  "engines": {\n    "node": "^%s"\n  }\n}\n' "$2" > "$1/package.json"
}

test_docker_wrapper node-docker node node 22 20 "v%s." 18

finish

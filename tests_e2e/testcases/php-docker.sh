#!/usr/bin/env bash
# php-docker.sh: the php and composer wrappers: a version, an older one, the options,
# remove and purge
# vm: yes
# needs: docker
source "$(dirname "${BASH_SOURCE[0]}")/../shared/lib.sh"

# in_container <command> "<shell command>": runs it inside the container of the wrapper
in_container() {
  printf "%s -r 'passthru(\"%s\", \$code); exit(\$code);'" "$1" "$2"
}

extra_checks() {
  assert_output "composer --version" "Composer version"
}

# project_asks <folder> <version>: a composer.json that asks for that PHP
project_asks() {
  printf '{\n  "require": {\n    "php": "~%s.0"\n  }\n}\n' "$2" > "$1/composer.json"
}

test_docker_wrapper php-docker php php 8.4 8.3 "PHP %s" 8.2

# A saved php85- package becomes php86- on 8.6; php86-pecl-imagick is only in edge/testing
step "php-docker: --add takes from edge/testing a package only it has"
load php-docker -- 8.6 --add php85-pecl-imagick
assert_log "Installed php86-pecl-imagick from edge/testing"
assert_output "php8.6 -m" "imagick"
load remove -- php-docker --purge

finish

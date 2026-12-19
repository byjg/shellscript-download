#!/usr/bin/env bash
# ventoy.sh: the latest Ventoy by default, one older version, remove and purge
source "$(dirname "${BASH_SOURCE[0]}")/../shared/lib.sh"

# The wrappers run the Ventoy scripts in their folder, where they find their tools.
# Writing to a drive needs root and a drive, which a container has not: the web
# installer refusing a user proves its wrapper reached it.
ventoy_works() {
  assert_output "ventoy -h" "update Ventoy in sdX"
  assert_exit 1 "ventoy-web"
  assert_log "Please use sudo"
  assert_exists "${SHELLSCRIPT_HOME}/ventoy/current/VentoyGUI.$(uname -m)"
}

test_single_binary ventoy 1.1.18 "ventoy -h" ventoy_works

finish

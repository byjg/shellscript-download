#!/usr/bin/env bash
# generate-completion.sh: public/install/load-completion.sh, the bash completion of load.sh
# for the loaders older than the one that writes it ('load.sh --completion'): the same
# file. It lists nothing, so it is the same for every version. Runs in npm prebuild.
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
home="$(mktemp -d)"
trap 'rm -rf "$home"' EXIT
HOME="$home" bash "${repo}/public/scripts/load.sh" --completion >/dev/null 2>&1
cp "${home}/.shellscript/shellrc/01-load-completion.sh" "${repo}/public/install/load-completion.sh"

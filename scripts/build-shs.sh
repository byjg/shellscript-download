#!/usr/bin/env bash
# build-shs.sh: after 'vite build', the packages (.shs) of the scripts in <dist>/scripts,
# with their version and changelog, computed from git. Run by 'npm run build' (postbuild),
# from the root of the repository.
#
# Usage: scripts/build-shs.sh [dist]
#
# Writes, in <dist>/scripts:
#   <name>.shs            the package of each script (scripts/pack-shs.sh), load.sh included
#   <name>@<version>.shs  the same, by its version, and one for each version before it
#                         that was merged with this script there (scripts/pack-shs.sh)
#   <name>.changelog.txt  the changelog of each script, load.sh included (.txt: a browser
#                         shows it)
#   versions.txt          "<name> <version>" of each script, load.sh included
#   completion.txt        "<name> <option>..." of each script: the options the completion
#                         of load.sh offers for a script the machine does not have
# and stamps the version of load.sh in its LOADER_VERSION line, in dist/scripts/load.sh and
# in its packages.
#
# A deploy replaces the whole site: the versions before are not kept from the one before,
# they are made again, each from the merge that made it, with the changelog up to it. The
# same history gives the same files. A version merged before the packages were (no
# scripts/pack-shs.sh in its merge) is not published: it may not pack.
#
# The version of a script is YYYYMMDD.n: the UTC date of the last commit on the first-parent
# line of HEAD (the merges into main) that changed the script or the lib it shares, and n
# how many of those were before it that day. A change of the lib changes the version of
# every script that has it. Nothing is committed: the same history gives the same versions.
# A script with changes not committed gets ".dirty" (a build on a developer's machine).
#
# The changelog has a line "<version>: <description>" for each of those commits, the newest
# first. A merge of a pull request is described by the first line of its message body, the
# title of the pull request; any other commit by its subject.
set -euo pipefail

dist="${1:-dist}"
scripts_dir="public/scripts"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[[ -d "${dist}/scripts" ]] || { echo "Error: no ${dist}/scripts: run 'npm run build'" >&2; exit 1; }
if ! git rev-parse --git-dir >/dev/null 2>&1; then
  echo "Error: the versions of the scripts come from git: run it in the repository" >&2
  exit 1
fi
if [[ "$(git rev-parse --is-shallow-repository)" == "true" ]]; then
  echo "Error: the versions of the scripts need the whole history of git (a checkout with fetch-depth: 0)" >&2
  exit 1
fi

# history <file>...: a line "<commit> <version>: <description>" for each commit that
# changed these files, newest first
history() {
  # One line per commit: hash, date, its parents (two for a merge), subject. The body is
  # read only for a merge.
  TZ=UTC git log --first-parent --date=format-local:%Y%m%d --format='%H %cd %p|%s' -- "$@" |
    while IFS='|' read -r head subject; do
      read -r hash date parents <<<"$head"
      description="$subject"
      if [[ "$parents" == *" "* ]]; then
        body="$(git log -1 --format=%b "$hash" | sed -n '/[^[:space:]]/{p;q;}')"
        [[ -z "$body" ]] || description="$body"
      fi
      printf '%s %s %s\n' "$hash" "$date" "$description"
    done |
    # n: how many commits of the same day are older; the list is newest first
    tac | awk '{ hash = $1; date = $2; n = (date == last) ? n + 1 : 0; last = date; sub(/^[^ ]+ [^ ]+ /, ""); print hash " " date "." n ": " $0 }' | tac |
    # The changelog is clearsigned in the package, which does not keep spaces at the end
    sed 's/[[:space:]]*$//'
}

# version <changelog-file> <file>...: the version of the newest line, ".dirty" when the
# files have changes not committed
version() {
  local version
  version="$(sed -n '1s/:.*//p' "$1")"
  shift
  [[ -n "$version" ]] || version="0"
  if [[ -n "$(git status --porcelain -- "$@")" ]]; then version+=".dirty"; fi
  echo "$version"
}

# stamp_loader <load.sh> <version>: its line LOADER_VERSION="dev" says the version
stamp_loader() {
  grep -q '^LOADER_VERSION="dev"$' "$1" || { echo "Error: load.sh has no line LOADER_VERSION=\"dev\"" >&2; exit 1; }
  sed -i "s/^LOADER_VERSION=\"dev\"$/LOADER_VERSION=\"$2\"/" "$1"
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
versions="${dist}/scripts/versions.txt"
: >"$versions"
# The options, read as the completion reads them from a script the machine has
# shellcheck source=public/install/load-completion.sh
source "${here}/../public/install/load-completion.sh"
completion="${dist}/scripts/completion.txt"
: >"$completion"
count=0
older_count=0
for source in "${scripts_dir}"/*.sh; do
  name="$(basename "$source" .sh)"
  deps=("$source")
  while read -r lib; do
    [[ -z "$lib" ]] || deps+=("${scripts_dir}/${lib}")
  done < <(sed -n 's|^SHARED_LIB=.*/\(lib/[a-z0-9-]*\.sh\)"$|\1|p' "$source")

  history "${deps[@]}" >"$work/history"
  log="${dist}/scripts/${name}.changelog.txt"
  cut -d' ' -f2- "$work/history" >"$log"
  ver="$(version "$log" "${deps[@]}")"
  echo "${name} ${ver}" >>"$versions"
  options="$(_load_sh_options "$source" | paste -sd ' ')"
  echo "${name}${options:+ ${options}}" >>"$completion"

  if [[ "$name" == "load" ]]; then
    # The loader is published with its version, and packed with it
    stamp_loader "${dist}/scripts/load.sh" "$ver"
    source="${dist}/scripts/load.sh"
  fi
  "${here}/pack-shs.sh" "$source" "$ver" "$log" >"${dist}/scripts/${name}.shs"
  cp "${dist}/scripts/${name}.shs" "${dist}/scripts/${name}@${ver}.shs"
  count=$((count + 1))

  # The versions before, each as it was merged: the script, its libs then, the changelog
  # up to it
  line=1
  while read -r commit older _; do
    line=$((line + 1))
    older="${older%:}"
    git cat-file -e "${commit}:scripts/pack-shs.sh" 2>/dev/null || break
    rm -rf "${work}/old" && mkdir -p "${work}/old/lib"
    git show "${commit}:${scripts_dir}/${name}.sh" >"${work}/old/${name}.sh"
    [[ "$name" != "load" ]] || stamp_loader "${work}/old/load.sh" "$older"
    while read -r old_lib; do
      [[ -z "$old_lib" ]] || git show "${commit}:${scripts_dir}/${old_lib}" >"${work}/old/${old_lib}"
    done < <(sed -n 's|^SHARED_LIB=.*/\(lib/[a-z0-9-]*\.sh\)"$|\1|p' "${work}/old/${name}.sh")
    tail -n "+${line}" "$log" >"${work}/old/changelog"
    "${here}/pack-shs.sh" "${work}/old/${name}.sh" "$older" "${work}/old/changelog" >"${dist}/scripts/${name}@${older}.shs"
    older_count=$((older_count + 1))
  done < <(tail -n +2 "$work/history")
done

echo "[build-shs] Packed ${count} script(s) and ${older_count} version(s) before theirs, versions in ${versions}"

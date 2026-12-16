#!/usr/bin/env bash
# pack-shs.sh: writes to stdout the package (.shs) of a script of public/scripts: the
# script, with the files it shares with other scripts (lib/) pasted in, its version, and its
# changelog. Unsigned: scripts/sign-dist.sh signs it (gpg --clearsign) when it is deployed.
#
# Usage: scripts/pack-shs.sh <script.sh> <version> [changelog-file]
#
# Needs no git: the build (scripts/build-shs.sh) gives the version and the changelog it
# computes from git, and the end-to-end tests give their own.
#
# The package:
#   #!/usr/bin/env bash
#   # <name>.sh: <description>
#   # shs-version: <version>
#   # shs-requires-loader: <the REQUIRES_LOADER=N line of the script, or 1>
#   ...the script; each lib is pasted in place of its line 'source "$SHARED_LIB"', and the
#      check that the lib is there, which has nothing to check any more, is taken out...
#   #==> CHANGELOG
#   <version>: <description>
#   ...
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "Usage: $0 <script.sh> <version> [changelog-file]" >&2
  exit 2
fi
script="$1"
version="$2"
changelog="${3:-}"
name="$(basename "$script")"
SEPARATOR='#==> CHANGELOG'

fail() { echo "Error: ${name}: $*" >&2; exit 1; }

[[ -f "$script" ]] || fail "no such file: ${script}"
[[ -z "$changelog" || -f "$changelog" ]] || fail "no such changelog: ${changelog}"
[[ "$version" =~ ^[0-9A-Za-z.]+$ ]] || fail "not a version: ${version}"

# The libs the script names in its SHARED_LIB lines, in order, or none. Each line is
# followed by its check and its 'source "$SHARED_LIB"'.
libs=()
while read -r lib_name; do
  [[ -n "$lib_name" ]] || continue
  [[ -f "$(dirname "$script")/${lib_name}" ]] || fail "its ${lib_name} is missing"
  libs+=("$(dirname "$script")/${lib_name}")
done < <(sed -n 's|^SHARED_LIB=.*/\(lib/[a-z0-9-]*\.sh\)"$|\1|p' "$script")

# A line that starts as the separator would end the script there, when it is unpacked.
# Spaces at the end of a line are not in what a clearsigned file gives back (gpgv
# --output takes them out, which is why adding some changes nothing): the package would
# not be the script.
for file in "$script" ${libs[@]+"${libs[@]}"}; do
  if grep -q '^#==> ' "$file"; then fail "$(basename "$file") has a line starting with '#==> ', which the package uses"; fi
  if grep -q '[[:space:]]$' "$file"; then fail "$(basename "$file") has spaces at the end of a line, which the signature does not keep"; fi
done

requires="$(sed -n 's/^REQUIRES_LOADER=\([0-9][0-9]*\)$/\1/p' "$script")"

packed="$(mktemp)"
trap 'rm -f "$packed"' EXIT

# Each lib goes where the script sources it, not at the top: a lib runs code when it is
# sourced (SUDO="$(sudo_cmd)", the helpers of old loaders), in the order the script
# expects. Each piece must be there once per lib, or the package would not be what the
# script is.
awk -v libs="$(printf '%s\n' ${libs[@]+"${libs[@]}"})" -v version="$version" -v requires="${requires:-1}" '
  BEGIN { n = split(libs, lib, "\n"); if (libs == "") n = 0 }
  NR == 3 { print "# shs-version: " version; print "# shs-requires-loader: " requires }
  n && $0 == "if [[ ! -f \"$SHARED_LIB\" ]]; then" { skip = 1; checks++; next }
  skip { if ($0 == "fi") skip = 0; next }
  n && $0 == "source \"$SHARED_LIB\"" {
    if (++sources > n) exit 4
    while ((getline line < lib[sources]) > 0) print line
    close(lib[sources]); next
  }
  { print }
  END {
    if (NR < 2) exit 3
    if (checks != n || sources != n) exit 4
  }
' "$script" >"$packed" || {
  case $? in
    3) fail "has no description line (line 2)" ;;
    4) fail "needs, for each SHARED_LIB line, exactly one 'if [[ ! -f \"\$SHARED_LIB\" ]]; then ... fi' and one 'source \"\$SHARED_LIB\"' line" ;;
    *) fail "could not be packed" ;;
  esac
}

bash -n "$packed" || fail "the packed script is not valid bash"

cat "$packed"
echo "$SEPARATOR"
[[ -z "$changelog" ]] || cat "$changelog"

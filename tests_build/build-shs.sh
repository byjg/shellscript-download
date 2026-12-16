#!/usr/bin/env bash
# build-shs.sh: tests of the packages (.shs) the build makes (scripts/build-shs.sh,
# scripts/pack-shs.sh). Runs on the machine that builds, not in a container: it needs
# bash, git and the repository.
#
#   1. every script of public/scripts, packed, says the same as the script with its lib
#      (--help, --manifest), run through the loader as a user runs it
#   2. what the packer refuses
#   3. the versions and the changelogs, from a git history made here
#
# Usage: tests_build/build-shs.sh
# shellcheck disable=SC2016  # scripts written as text here: their $ is not to expand
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PACK="${ROOT}/scripts/pack-shs.sh"
BUILD="${ROOT}/scripts/build-shs.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
failures=0

pass() { echo "  ok   $*"; }
fail() { echo "  FAIL $*"; failures=$((failures + 1)); }
step() { echo; echo "== $*"; }
# expect <what> <expected> <actual>
expect() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1"; diff <(echo "$2") <(echo "$3") | sed 's/^/       /'; fi; }

# script_of <package>: the script of a package, what the loader keeps of it
script_of() { sed '/^#==> CHANGELOG$/,$d' "$1"; }
# changelog_of <package>
changelog_of() { sed '1,/^#==> CHANGELOG$/d' "$1"; }

# ---------------------------------------------------------------------------------------
step "every script, packed, says the same as the script with its lib"
# Through the loader, with a HOME of the test: --developer runs the script of a folder
packed_dir="${WORK}/packed"
mkdir -p "$packed_dir"
packed=0
for source in "${ROOT}"/public/scripts/*.sh; do
  name="$(basename "$source" .sh)"
  if ! "$PACK" "$source" 0.test >"${WORK}/${name}.shs"; then fail "${name}: could not be packed"; continue; fi
  script_of "${WORK}/${name}.shs" >"${packed_dir}/${name}.sh"
  chmod +x "${packed_dir}/${name}.sh"
  packed=$((packed + 1))
  if grep -q 'SHARED_LIB' "$source" && grep -q '^source "\$SHARED_LIB"$' "${packed_dir}/${name}.sh"; then
    fail "${name}: its lib is still sourced, not in the package"
  fi
  for option in --help --manifest; do
    expected="$(HOME="${WORK}/home" bash "${ROOT}/public/scripts/load.sh" --developer "${ROOT}/public/scripts" "$name" -- "$option" 2>&1)"
    actual="$(HOME="${WORK}/home" bash "${ROOT}/public/scripts/load.sh" --developer "$packed_dir" "$name" -- "$option" 2>&1)"
    [[ "$expected" == "$actual" ]] || { fail "${name} ${option}"; diff <(echo "$expected") <(echo "$actual") | head -5 | sed 's/^/       /'; }
  done
done
[[ "$failures" -gt 0 ]] || pass "${packed} scripts, --help and --manifest"

expect "the header follows the description line" \
  "$(printf '#!/usr/bin/env bash\n%s\n# shs-version: 0.test\n# shs-requires-loader: 1' "$(sed -n 2p "${ROOT}/public/scripts/jq.sh")")" \
  "$(head -4 "${WORK}/jq.shs")"
expect "the lib is in the package of a script that has one" \
  "1" "$(grep -c '^# binary-install.sh: ' "${WORK}/jq.shs")"

# ---------------------------------------------------------------------------------------
step "what the packer refuses"
mkdir -p "${WORK}/bad/lib"
# refused <what> <message>: the packer fails on ${WORK}/bad/s.sh, saying <message>
refused() {
  local out
  if out="$("$PACK" "${WORK}/bad/s.sh" 1 2>&1 >/dev/null)"; then fail "$1: packed"
  elif [[ "$out" == *"$2"* ]]; then pass "$1"
  else fail "$1: said '${out}'"; fi
}
lib_block='SHARED_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/x.sh"
if [[ ! -f "$SHARED_LIB" ]]; then
  echo "missing" >&2
  exit 3
fi
source "$SHARED_LIB"'
printf '# x.sh: a lib\nx() { :; }\n' >"${WORK}/bad/lib/x.sh"

printf '#!/usr/bin/env bash\n# s.sh: a script\n#==> CHANGELOG\n' >"${WORK}/bad/s.sh"
refused "a line that starts as the separator" "starting with '#==> '"
printf '#!/usr/bin/env bash\n# s.sh: a script\necho hi \n' >"${WORK}/bad/s.sh"
refused "spaces at the end of a line" "spaces at the end of a line"
printf '#!/usr/bin/env bash\n# s.sh: a script\n%s\n' "${lib_block%source*}" >"${WORK}/bad/s.sh"
refused "a lib that is not sourced" "exactly one"
printf '#!/usr/bin/env bash\n# s.sh: a script\n%s\nsource "$SHARED_LIB"\n' "$lib_block" >"${WORK}/bad/s.sh"
refused "a lib sourced twice" "exactly one"
printf '#!/usr/bin/env bash\n# s.sh: a script\n%s\nif then\n' "$lib_block" >"${WORK}/bad/s.sh"
refused "a script that is not valid bash" "not valid bash"
printf '#!/usr/bin/env bash\n# s.sh: a script\n%s\n' "$lib_block" >"${WORK}/bad/s.sh"
printf '# x.sh: a lib\n#==> CHANGELOG\n' >"${WORK}/bad/lib/x.sh"
refused "a lib with a line that starts as the separator" "starting with '#==> '"
printf '# x.sh: a lib\nx() { :; }\n' >"${WORK}/bad/lib/x.sh"
printf '# y.sh: a lib\ny() { :; }\n' >"${WORK}/bad/lib/y.sh"
printf '#!/usr/bin/env bash\n# s.sh: a script\n%s\n%s\n' "$lib_block" "${lib_block//x.sh/y.sh}" | sed '$d' >"${WORK}/bad/s.sh"
refused "a second lib that is not sourced" "exactly one"
printf '#!/usr/bin/env bash\n# s.sh: a script\n%s\n%s\nx; y\n' "$lib_block" "${lib_block//x.sh/y.sh}" >"${WORK}/bad/s.sh"
expect "two libs, each pasted where it is sourced, in order" "# x.sh: a lib|# y.sh: a lib" \
  "$("$PACK" "${WORK}/bad/s.sh" 1 | grep -E '^# [xy]\.sh: a lib$' | paste -sd '|')"
printf '#!/usr/bin/env bash\n# s.sh: a script\nREQUIRES_LOADER=3\n' >"${WORK}/bad/s.sh"
expect "REQUIRES_LOADER goes in the header" "# shs-requires-loader: 3" "$("$PACK" "${WORK}/bad/s.sh" 1 | sed -n 4p)"

# ---------------------------------------------------------------------------------------
step "versions and changelogs, from the merges into main"
repo="${WORK}/repo"
mkdir -p "${repo}/public/scripts/lib"
cd "$repo" || exit 1
git init -q -b main
git config user.name e2e
git config user.email e2e@example.org
git config commit.gpgsign false
# at <date> <git command...>: the command, as made on that date (UTC)
at() { local d="$1"; shift; GIT_AUTHOR_DATE="$d" GIT_COMMITTER_DATE="$d" git "$@" -q; }
# merge <date> <branch> <title>: merged as GitHub does, the title in the body
merge() { at "$1" merge --no-ff --no-edit "$2" -m "Merge pull request from e2e/$2" -m "$3"; }
uses_x() { printf '#!/usr/bin/env bash\n# %s.sh: uses x\n%s\necho %s\n' "$1" "$lib_block" "$1"; }

printf '#!/usr/bin/env bash\n# load.sh: the loader\nLOADER_VERSION="dev"\n' >public/scripts/load.sh
uses_x a >public/scripts/a.sh
uses_x b >public/scripts/b.sh
printf '#!/usr/bin/env bash\n# c.sh: no lib\necho c\n' >public/scripts/c.sh
printf '# x.sh: a lib\nx() { :; }\n' >public/scripts/lib/x.sh
git add -A
at 2026-01-01T10:00:00Z commit -m "Add the scripts"

# Day 2: the lib changes
git checkout -q -b lib-change
echo '# a change' >>public/scripts/lib/x.sh
at 2026-01-02T09:00:00Z commit -am "x: a change"
git checkout -q main
merge 2026-01-02T10:00:00Z lib-change "x: change the lib"

# Day 3: the packages start (the merge has scripts/pack-shs.sh): the versions from here
# on are published, the ones before are not
mkdir -p scripts && echo '# the packer' >scripts/pack-shs.sh
git add scripts
at 2026-01-03T08:00:00Z commit -m "The packages start"

# A branch committed on day 3, merged after another one, on day 4
git checkout -q -b late
echo 'echo late' >>public/scripts/a.sh
echo 'echo late' >>public/scripts/c.sh
at 2026-01-03T10:00:00Z commit -am "late branch commit"
git checkout -q main
git checkout -q -b early
sed -i '3i echo early' public/scripts/a.sh
at 2026-01-04T09:00:00Z commit -am "early branch commit"
git checkout -q main
merge 2026-01-04T10:00:00Z early "a: the early change"
merge 2026-01-04T11:00:00Z late "a and c: the late change" >/dev/null

build() { rm -rf dist; mkdir dist; cp -R public/scripts dist/scripts; "$BUILD" dist >/dev/null; }
build
expect "versions.txt" "a 20260104.1
b 20260102.0
c 20260104.0
load 20260101.0" "$(cat dist/scripts/versions.txt)"
expect "a change of the lib is a new version of each script that has it, with its title" "20260104.1: a and c: the late change
20260104.0: a: the early change
20260102.0: x: change the lib
20260101.0: Add the scripts" "$(cat dist/scripts/a.changelog.txt)"
expect "a change of the lib is not one of a script without it" "20260104.0: a and c: the late change
20260101.0: Add the scripts" "$(cat dist/scripts/c.changelog.txt)"
expect "the package has the version and the changelog" "# shs-version: 20260104.1
$(cat dist/scripts/a.changelog.txt)" "$(sed -n 3p dist/scripts/a.shs; changelog_of dist/scripts/a.shs)"
expect "the version of the loader is written in it" 'LOADER_VERSION="20260101.0"' "$(grep '^LOADER_VERSION=' dist/scripts/load.sh)"
expect "the loader is packed, with its version written in it" '# shs-version: 20260101.0
LOADER_VERSION="20260101.0"' "$(grep -e '^# shs-version:' -e '^LOADER_VERSION=' dist/scripts/load.shs)"

step "each version, as it was merged, from when the packages started"
expect "the versions published: each current one, and the ones before merged with the packer" "a@20260104.0.shs
a@20260104.1.shs
b@20260102.0.shs
c@20260104.0.shs
load@20260101.0.shs" "$(cd dist/scripts && printf '%s\n' ./*@*.shs | sed 's|^\./||')"
expect "the current version is the package" "" "$(cmp dist/scripts/a.shs dist/scripts/a@20260104.1.shs)"
expect "a version before is the script as that merge had it" "#!/usr/bin/env bash
# a.sh: uses x
echo early
x() { :; }
# a change
echo a" "$(script_of dist/scripts/a@20260104.0.shs | grep -v '^# shs-\|^# shellcheck\|^SHARED_LIB=\|^# x.sh')"
expect "... with the changelog up to it" "20260104.0: a: the early change
20260102.0: x: change the lib
20260101.0: Add the scripts" "$(changelog_of dist/scripts/a@20260104.0.shs)"
expect "... and its version" "# shs-version: 20260104.0" "$(sed -n 3p dist/scripts/a@20260104.0.shs)"
cp dist/scripts/a@20260104.0.shs "${WORK}/a-before.shs"
build
expect "built again, a version before is the same file" "" "$(cmp "${WORK}/a-before.shs" dist/scripts/a@20260104.0.shs)"

echo 'echo not committed' >>public/scripts/c.sh
build
expect "changes not committed: .dirty, on that script only" "a 20260104.1
c 20260104.0.dirty" "$(grep -E '^(a|c) ' dist/scripts/versions.txt)"
git checkout -q -- public/scripts/c.sh

# The options of each script, read from its usage, for the completion of load.sh
printf '#!/usr/bin/env bash\n# d.sh: has options\nprint_usage() {\n  cat <<%s\nUsage: d [options]\n  -h, --help   Help\n  --dry-run    Do nothing\nUSAGE\n}\n' "'USAGE'" >public/scripts/d.sh
git add public/scripts/d.sh
at 2026-01-05T10:00:00Z commit -m "Add d"
build
expect "completion.txt: the options of each script, a script without any by its name alone" "a
b
c
d --dry-run --help -h
load" "$(cat dist/scripts/completion.txt)"

git clone -q --depth 1 "file://${repo}" "${WORK}/shallow"
cd "${WORK}/shallow" || exit 1
mkdir -p dist && cp -R public/scripts dist/scripts
if out="$("$BUILD" dist 2>&1)"; then fail "a shallow clone: built"; elif [[ "$out" == *"fetch-depth: 0"* ]]; then pass "a shallow clone is refused"; else fail "a shallow clone: said '${out}'"; fi

echo
if [[ "$failures" -gt 0 ]]; then echo "${failures} failure(s)"; exit 1; fi
echo "All passed"

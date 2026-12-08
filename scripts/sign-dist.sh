#!/usr/bin/env bash
# sign-dist.sh: signs, in the build, every file the loader downloads from the site, before
# it is deployed. Run by the deploy job of .github/workflows/build.yml.
#
# Usage: GPG_PRIVATE_KEY=<key> scripts/sign-dist.sh [dist]
#
# GPG_PRIVATE_KEY is the key that also signs the APT and RPM repositories (add-pkg of
# byjg.github.io), base64 of the armored private key. Each file gets <file>.sig next to
# it, a detached signature, except the packages (<name>.shs), which are clearsigned.
# Each signature is then checked against the public key users trust,
# https://packages.byjg.com/byjg.gpg: a secret that is not that key fails here, not on
# every machine that downloads.
#
# The signatures are in dist/ only, never in the repository.
set -euo pipefail

dist="${1:-dist}"
: "${GPG_PRIVATE_KEY:?GPG_PRIVATE_KEY is not set}"
[[ -f "${dist}/scripts/load.sh" ]] || { echo "Error: no ${dist}/scripts/load.sh: run 'npm run build' first" >&2; exit 1; }

# A keyring of its own, gone at the end: the key is never left on the machine
GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
trap 'rm -rf "$GNUPGHOME"' EXIT

printf '%s' "$GPG_PRIVATE_KEY" | base64 -d | gpg --batch --quiet --import
curl -fsSL https://packages.byjg.com/byjg.gpg -o "${GNUPGHOME}/published.gpg"

shopt -s nullglob
# The packages (scripts/build-shs.sh) are signed in place, the signature in the file
# (clearsigned): gpgv --output gives back what was packed, once it is checked.
for file in "${dist}"/scripts/*.shs; do
  gpg --batch --yes --quiet --clearsign -o "${file}.asc" "$file"
  if ! gpgv --keyring "${GNUPGHOME}/published.gpg" --output - "${file}.asc" 2>/dev/null | cmp -s - "$file"; then
    echo "Error: the signature of ${file} does not match https://packages.byjg.com/byjg.gpg" >&2
    exit 1
  fi
  mv "${file}.asc" "$file"
  echo "signed: ${file#"${dist}/"}"
done

for file in "${dist}"/scripts/*.sh "${dist}"/scripts/lib/*.sh "${dist}/scripts/versions.txt" "${dist}/scripts/completion.txt" "${dist}"/scripts/*.changelog.txt \
    "${dist}/install/loader" "${dist}/install/load-completion.sh"; do
  gpg --batch --yes --quiet --detach-sign -o "${file}.sig" "$file"
  if ! gpgv --keyring "${GNUPGHOME}/published.gpg" "${file}.sig" "$file" 2>/dev/null; then
    echo "Error: the signature of ${file} does not match https://packages.byjg.com/byjg.gpg" >&2
    exit 1
  fi
  echo "signed: ${file#"${dist}/"}"
done

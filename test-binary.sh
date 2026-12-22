#!/usr/bin/env bash
#
# Basic sanity test of ONE built curl archive: it runs, reports the expected
# version, and completes a TLS 1.3 handshake — the reason this repository exists.
#
# Takes the leg (the SAME token the build/CI matrix uses) rather than
# auto-detecting: a binary can only be executed on its matching os/arch, and
# windows/arm64 in particular cannot be detected from git-bash — its userland
# reports x86_64 under emulation, which would silently test the amd64 binary
# and leave arm64 unexercised. CI runs this on the leg's own runner right
# after building it, so the archive is native and executable there.
#
#   test-binary.sh <leg> [<directory>]
# The archive is read from the directory given, build/dist by default, where
# the build scripts write it. A relative one is the caller's.

set -euo pipefail

# The directory given is the caller's, so it is resolved before the script
# moves to its own; whatever an absolute path looks like on the host (D:/ on
# windows), cd knows.
given="${2:-}"
[ -z "${given}" ] || given="$(cd "${given}" && pwd)"

cd "$(dirname "$0")"
dist="${given:-build/dist}"
# shellcheck source=versions.env
. ./versions.env
curl_version="${CFW_PACKAGE%_*}"
# The archive carries the release's version (PACKAGE_VERSION, the tag's), by
# default the pinned curl's, as the build scripts name it.
package_version="${PACKAGE_VERSION:-${curl_version}}"

case "${1:-}" in
  linux-amd64)   goos='linux'   goarch='amd64' exe='curl' ;;
  linux-arm64)   goos='linux'   goarch='arm64' exe='curl' ;;
  mac-arm64)     goos='darwin'  goarch='arm64' exe='curl' ;;
  windows-amd64) goos='windows' goarch='amd64' exe='curl.exe' ;;
  windows-arm64) goos='windows' goarch='arm64' exe='curl.exe' ;;
  *) echo "usage: test-binary.sh {linux-amd64|linux-arm64|mac-arm64|windows-amd64|windows-arm64} [<directory>]" >&2; exit 2 ;;
esac

name="curl_${package_version}_${goos}_${goarch}"
archive="${dist}/${name}.tar.gz"
[ -f "$archive" ] || { echo "no archive to test: ${archive} (build it first)" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
tar -xzf "$archive" -C "$work"
bin="${work}/${name}/${exe}"
chmod +x "$bin" 2>/dev/null || true

reported="$("$bin" --version)"
banner="${reported%%$'\n'*}"
echo "› ${banner}"

# 1. Right tool, right version (trailing space pins the exact version, not a prefix).
grep -qF "curl ${curl_version} " <<< "${banner}" \
  || { echo "version mismatch (want ${curl_version})" >&2; exit 1; }

# 2. TLS 1.3 — this repository's whole reason for existing. --tlsv1.3 sets the FLOOR,
# so a completed, verified request proves 1.3 was negotiated, against the
# roots this platform's curl trusts (2b).
# The fetches below are live, and a runner's way out is not always there: one
# connect left to the system's limit (75 s on macOS) failed a release build
# that was sound. Each attempt is bounded, and one that must succeed is tried
# again on any failure. One that must fail is tried once: a failure to connect
# passes it as a refusal of the certificate does, which the fetch before it,
# of the same host with the same binary, makes unlikely and cannot rule out.
bounded=(--connect-timeout 20 --max-time 60)
again=(--retry 4 --retry-delay 5 --retry-all-errors)
"$bin" --tlsv1.3 --silent --show-error --fail "${bounded[@]}" "${again[@]}" --output /dev/null https://github.com

# 2b. What the curl trusts is what the README says of its platform: roots
# inside the linux binary, with the file they came from on the manifest's
# certdata line, used when nothing names others and set aside when the
# environment does; the system's on macOS and the store's on windows, nothing
# embedded and no such line.
embedded="$("$bin" --dump-ca-embed | grep -c 'BEGIN CERTIFICATE' || true)"
case "$goos" in
  linux)
    [ "$embedded" -gt 0 ] || { echo "the linux curl embeds no root certificate" >&2; exit 1; }
    grep -q '^certdata ' "${work}/${name}/BUILD-MANIFEST.txt" || { echo "the manifest has no certdata line for the roots the linux curl embeds" >&2; exit 1; }
    # With none of the three variables, the embedded roots are all there is
    # to verify with; with one naming a file that holds no root, nothing is.
    env -u CURL_CA_BUNDLE -u SSL_CERT_FILE -u SSL_CERT_DIR "$bin" --tlsv1.3 --silent --show-error --fail "${bounded[@]}" "${again[@]}" --output /dev/null https://github.com ||
      { echo "the linux curl does not verify with its embedded roots alone" >&2; exit 1; }
    : > "${work}/no-roots.pem"
    for variable in CURL_CA_BUNDLE SSL_CERT_FILE; do
      if env -u CURL_CA_BUNDLE -u SSL_CERT_FILE -u SSL_CERT_DIR "${variable}=${work}/no-roots.pem" "$bin" --tlsv1.3 --silent "${bounded[@]}" --output /dev/null https://github.com; then
        echo "the linux curl verified with ${variable} naming a file that holds no root: the README says the variable replaces the embedded roots" >&2
        exit 1
      fi
    done
    ;;
  *)
    feature='NativeCA'
    [ "$goos" != darwin ] || feature='AppleSecTrust'
    grep -q "^Features:.* ${feature}" <<< "${reported}" || { echo "curl does not report ${feature}: revisit the README's account of what it trusts" >&2; exit 1; }
    [ "$embedded" -eq 0 ] || { echo "the ${goos} curl embeds ${embedded} root certificates, the README says none" >&2; exit 1; }
    ! grep -q '^certdata ' "${work}/${name}/BUILD-MANIFEST.txt" || { echo "the ${goos} manifest has a certdata line, the README says no roots are embedded" >&2; exit 1; }
    ;;
esac

# 3. The archive says what its curl links, and carries each library's terms:
# the manifest curl-for-win wrote, and for every library it names a licence
# under licenses/<library>/. The list is the manifest's, so a library a later
# package links cannot ship without its file.
manifest="${work}/${name}/BUILD-MANIFEST.txt"
[ -s "${manifest}" ] || { echo "no BUILD-MANIFEST.txt in the archive" >&2; exit 1; }
[ -s "${work}/${name}/COPYING.txt" ] || { echo "no COPYING.txt in the archive" >&2; exit 1; }
libraries=0
# Listed first, read after: a process substitution hides its command's
# status, and on a cold windows-arm64 runner handed this loop nothing at
# all, one time in twenty, with no error.
listed=$(./licences.sh --libraries "${manifest}")
while read -r library; do
  [ -n "${library}" ] || continue
  found=''
  for file in "${work}/${name}/licenses/${library}"/*; do
    [ -s "${file}" ] && found=1
  done
  [ -n "${found}" ] || { echo "the archive links ${library} and carries no licence for it" >&2; exit 1; }
  libraries=$((libraries + 1))
done <<< "${listed}"
[ "${libraries}" -gt 0 ] || { echo "the archive's manifest names no library" >&2; exit 1; }
# musl, which a static linux curl holds whole and the manifest names as a
# tool: its own COPYRIGHT is in the archive wherever the manifest has it, and
# a linux archive's manifest has it.
if grep -q '^\.musl ' "${manifest}"; then
  grep -q '^musl as a whole is licensed' "${work}/${name}/licenses/musl/COPYRIGHT" 2> /dev/null || { echo "the archive links musl and carries no licenses/musl/COPYRIGHT" >&2; exit 1; }
elif [ "$goos" = linux ]; then
  echo "the linux manifest no longer names musl: revisit what C library the curl links, and its terms" >&2
  exit 1
fi
# The MinGW-w64 runtime of a windows curl, the same way.
if grep -q '^\.llvm-mingw ' "${manifest}"; then
  grep -q '^MinGW-w64 runtime licensing' "${work}/${name}/licenses/mingw-w64/COPYING.MinGW-w64-runtime.txt" 2> /dev/null || { echo "the archive links the MinGW-w64 runtime and carries no licenses/mingw-w64/COPYING.MinGW-w64-runtime.txt" >&2; exit 1; }
elif [ "$goos" = windows ]; then
  echo "the windows manifest no longer names llvm-mingw: revisit what runtime the curl links, and its terms" >&2
  exit 1
fi
# And the notices of their sources: a part for every directory of every
# library the manifest names, by the list the build itself works from.
notices="${work}/${name}/licenses/NOTICES"
[ -s "${notices}" ] || { echo "no licenses/NOTICES in the archive" >&2; exit 1; }
parts=0
listed2=$(./archive-notices.sh --parts "${manifest}")
while read -r part; do
  [ -n "${part}" ] || continue
  grep -qxF -- "${part}" "${notices}" || { echo "NOTICES has no part for ${part}" >&2; exit 1; }
  parts=$((parts + 1))
done <<< "${listed2}"
[ "${parts}" -gt 0 ] || { echo "the manifest names no library with a source to read" >&2; exit 1; }
# And what the binary itself reports linking is in that manifest: its TLS
# library, by the name curl prints.
grep -q 'LibreSSL/' <<< "${banner}" || { echo "curl no longer reports LibreSSL: revisit this check" >&2; exit 1; }
grep -q '^libressl ' "${manifest}" || { echo "the manifest does not name libressl, which curl reports linking" >&2; exit 1; }

echo "✓ smoke ${1}: curl ${curl_version} runs · version OK · TLS 1.3 OK · ${libraries} libraries, each with its licence"

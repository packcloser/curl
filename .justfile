# This file is the project's own — add recipes below. Keep the import: it
# mounts every shared limen task under `just do ...`.
import '.limen/just/main.just'

# The FIRST recipe defined here becomes `just`'s default (until then, the
# shared default lists everything).
lint: do::lint::default package-version-test archive-test notices-test build-tools-test
fix: do::fix::default

# The rule that holds a tag to the pinned curl, over its edges.
package-version-test:
    ./package-version.sh --test

# One tree archived two ways is one archive.
archive-test:
    ./archive.sh --test

# What has to stop the notices' build, and what must not.
notices-test:
    ./notices.sh --test

# The mac leg's build drivers are pinned tools: each answers on the recipes'
# PATH, at the version .hermetic/hermetic.yaml pins.
build-tools-test:
    #!/usr/bin/env bash
    set -euo pipefail
    for pin in Kitware/CMake:cmake ninja-build/ninja:ninja; do
        tool="${pin#*:}"
        want="$(sed -n "s|^  - name: ${pin%:*}@v||p" .hermetic/hermetic.yaml)"
        [ -n "$want" ] || { echo "build-tools-test: ${pin%:*} is not pinned in .hermetic/hermetic.yaml" >&2; exit 1; }
        got="$("$tool" --version | head -n 1 | grep -oE '[0-9]+(\.[0-9]+)+')"
        [ "$got" = "$want" ] || { echo "build-tools-test: ${tool} is ${got}, the pin is ${want}" >&2; exit 1; }
    done
    echo "ok"

# Basic sanity test of ONE built binary (build it first): it runs, reports the
# expected version, and does a TLS 1.3 handshake. Takes the leg (linux-amd64,
# linux-arm64, mac-arm64, windows-amd64, windows-arm64) — it can only be run on
# a matching runner, so CI executes it on each leg's own runner after building.
# The archive is read from build/dist, where the build recipes write it, or
# from the directory given.
test leg dir='build/dist':
    ./test-binary.sh {{ leg }} {{ dir }}

# Import + sigstore-verify the windows packages from curl-for-win, and
# repackage them into this repo's release layout (see README).
build-windows:
    ./import-windows.sh

# Build a posix leg (linux-amd64, linux-arm64, mac-arm64) with curl-for-win's
# machinery at the audited pin. Linux legs run in their digest-pinned debian
# container under docker; mac-arm64 needs a macOS host. PACKAGE_VERSION names
# the archive (the tag's version, 8.22.0.1 for a rebuild); the default is the
# pinned curl's.
build-posix target:
    ./build-posix.sh {{ target }}

# The release lane is limen's (limen-release-matrix.yaml, book/releasing.md):
# it asks the four recipes below what to build, where, and how to try it, and
# goreleaser (.release-go.yaml) checksums, signs and publishes what they made.

# What a release builds and on which runner, and what it then runs and where.
# Given a version (the tag's, without its v), it first refuses one that does
# not name the pinned curl. The windows leg imports both windows packages on
# linux; each is run on a windows runner of its own architecture.
[positional-arguments]
release-plan *version:
    #!/usr/bin/env bash
    set -euo pipefail
    . ./versions.env
    [ $# -eq 0 ] || ./package-version.sh "${CFW_PACKAGE%_*}" "$1" >&2
    cat <<'PLAN'
    {
      "build": [
        {"leg": "linux-amd64", "runner": "ubuntu-24.04"},
        {"leg": "linux-arm64", "runner": "ubuntu-24.04-arm"},
        {"leg": "mac-arm64", "runner": "macos-15"},
        {"leg": "windows", "runner": "ubuntu-24.04"}
      ],
      "smoke": [
        {"leg": "linux-amd64", "runner": "ubuntu-24.04"},
        {"leg": "linux-arm64", "runner": "ubuntu-24.04-arm"},
        {"leg": "mac-arm64", "runner": "macos-15"},
        {"leg": "windows-amd64", "runner": "windows-2025"},
        {"leg": "windows-arm64", "runner": "windows-11-arm"}
      ]
    }
    PLAN

# Build one leg of a release and write its archives under .build/assets/,
# each with its SBOM beside it: an SPDX JSON document by syft from the
# toolset, as limen's signing and provenance policy asks. The archives carry
# the version given, the pinned curl's when none is (a dry run).
[positional-arguments]
release-build leg *version:
    #!/usr/bin/env bash
    set -euo pipefail
    leg="$1"
    [ -z "${2:-}" ] || export PACKAGE_VERSION="$2"
    rm -rf build/dist
    case "${leg}" in
        windows) just build-windows ;;
        linux-amd64 | linux-arm64 | mac-arm64) just build-posix "${leg}" ;;
        *) echo "release-build: no such leg: ${leg}" >&2; exit 2 ;;
    esac
    mkdir -p "${LIMEN_BUILD}/assets"
    for archive in build/dist/*.tar.gz; do
        name=${archive##*/}
        mv "${archive}" "${LIMEN_BUILD}/assets/${name}"
        SYFT_CHECK_FOR_APP_UPDATE=false SYFT_FILE_METADATA_CATALOGER_ENABLED=true \
            syft scan "file:${LIMEN_BUILD}/assets/${name}" --source-name "${name}" -o "spdx-json=${LIMEN_BUILD}/assets/${name}.sbom.json"
    done

# Run what a release's build legs made, gathered under .build/assets/, on
# this runner: the leg names the platform whose archive `test` unpacks and
# runs.
[positional-arguments]
release-smoke leg *version:
    #!/usr/bin/env bash
    set -euo pipefail
    [ -z "${2:-}" ] || export PACKAGE_VERSION="$2"
    ./test-binary.sh "$1" "${LIMEN_BUILD}/assets"

# goreleaser's before hook: what it is handed is the whole release and
# nothing else, an archive for every platform, each with an SBOM that names
# it. A dry run's version is goreleaser's snapshot one, and its archives carry
# the pinned curl's.
[positional-arguments]
verify-assets version:
    #!/usr/bin/env bash
    set -euo pipefail
    fail() { echo "verify-assets: $*" >&2; exit 1; }
    . ./versions.env
    version="$1"
    [ "${version}" != 0.0.0-dev ] || version="${CFW_PACKAGE%_*}"
    ./package-version.sh "${CFW_PACKAGE%_*}" "${version}"
    want=0
    for platform in linux_amd64 linux_arm64 darwin_arm64 windows_amd64 windows_arm64; do
        archive="${LIMEN_BUILD}/assets/curl_${version}_${platform}.tar.gz"
        [ -s "${archive}" ] || fail "${archive##*/} is missing"
        [ -s "${archive}.sbom.json" ] || fail "${archive##*/}.sbom.json is missing"
        [ "$(jq -r .name "${archive}.sbom.json")" = "${archive##*/}" ] ||
            fail "${archive##*/}.sbom.json is not an SBOM of ${archive##*/}"
        want=$((want + 2))
    done
    count=$(find "${LIMEN_BUILD}/assets" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')
    [ "${count}" = "${want}" ] || fail ".build/assets holds ${count} entries, want ${want}: the archives and their SBOMs"
    echo "verify-assets: ${want} assets, the whole release"

# --- added by limen fix: the recipe the security workflow runs ---
security: do::security::default

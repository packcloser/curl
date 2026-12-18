#!/usr/bin/env bash
#
# Build the linux (static, musl) and macOS (arm64) curl using curl-for-win's
# own build system at an audited pin (CFW_COMMIT) — the same machinery that
# produces the windows packages we import, so every platform shares one build
# lineage. macOS is arm64-only (a64), not universal: farcloser dropped Intel
# Mac support, so we don't ship an x86_64 slice.
#
# The linux legs run inside the debian image versions.env pins by digest, with
# apt from snapshot.debian.org at the pinned timestamp and the compiler from
# the LLVM release pins.yaml pins: this script fetches and verifies that
# release on the host, unpacks the tools the build invokes, and mounts them
# read-only at /opt/llvm; build-posix-container.sh provisions inside the
# image and runs their _build.sh. Every deviation from curl-for-win's own
# scripts is listed in UPSTREAM.md. The mac leg runs their _build.sh directly
# on a macOS machine, with cmake and ninja from the pinned tools.
#
# The container runtime is `docker`, from the hermetic PATH like every other
# tool, on every host. The amd64 leg on an arm64 mac runs under Rosetta
# (--platform linux/amd64).
#
# Usage: build-posix.sh {linux-amd64|linux-arm64|mac-arm64}

set -euo pipefail

cd "$(dirname "$0")"
root="$(pwd -P)"
# shellcheck source=versions.env
. ./versions.env
CURL_VERSION="${CFW_PACKAGE%_*}"
# The archives carry the release's version: the tag's (PACKAGE_VERSION,
# e.g. 8.22.0 or 8.22.0.1 for a rebuild of the same curl) or, by default, the
# pinned curl's. A tag that names another curl than the pin is refused.
package_version="${PACKAGE_VERSION:-${CURL_VERSION}}"
./package-version.sh "${CURL_VERSION}" "${package_version}"
# The package build-revision (the _N in CFW_PACKAGE) — curl-for-win's
# CW_REVISION. Feeding it here makes the posix packages carry the SAME rev
# token as the imported windows ones (one lineage, consistent naming); it is a
# filename component only, never embedded in the binary. NOT the commit: the
# git checkout already pins the code.
CFW_REV="${CFW_PACKAGE##*_}"

# Not `${1:?...}`: a literal `}` in the message terminates the expansion early
# and the trailing brace leaks into the value.
target="${1:-}"
if [ -z "$target" ]; then
    echo "usage: build-posix.sh {linux-amd64|linux-arm64|mac-arm64}" >&2
    exit 2
fi

case "$target" in
  # The leading 'main' token is the branch marker curl-for-win's config
  # parser expects; the arch token (x64/a64) scopes the build to the job's
  # native arch — a bare 'linux-musl' config means ALL arches, cross-built
  # through qemu.
  linux-amd64) config='main-linux-musl-x64' kind='linux' pkgos='linux' platform='linux/amd64' ;;
  linux-arm64) config='main-linux-musl-a64' kind='linux' pkgos='linux' platform='linux/arm64' ;;
  mac-arm64)   config='main-mac-a64'        kind='mac'   pkgos='macos' platform='' ;;
  *)           echo "unknown target: $target" >&2; exit 1 ;;
esac

# llvm_toolchain <target>: the pinned LLVM release for the target, fetched
# and verified against pins.yaml, unpacked once per digest under build/llvm
# to the tools curl-for-win invokes (clang, lld, and the llvm- binutils it
# names: _build.sh's _BINUTILS_PREFIX, _BINCORE_PREFIX and _STRINGS_BIN sites,
# _info-bin.sh)
# and clang's resource directory (its headers and compiler-rt). Prints the
# directory. The tarball is ~1.9 GB and unpacks to ~12 GB, almost all of it
# tools and static libraries no build here runs, so the members are selected
# from a listing first and the archive is read twice; what remains is ~750 MB,
# and CI caches it on the pin.
llvm_toolchain() {
  local name="llvm-$1" url sum version file dir list
  url="$(limen pins get "$name" url)"
  sum="$(limen pins get "$name" sha256)"
  version="$(limen pins get "$name" version)"
  # This function runs inside a $(…), where bash drops -e, so a lookup that
  # failed leaves an empty string rather than ending the script.
  if [ -z "$url" ] || [ -z "$sum" ] || [ -z "$version" ]; then
    echo "${name}: limen pins get failed; see the errors above" >&2
    exit 1
  fi
  dir="${root}/build/llvm/${name}-${sum}"
  # A directory unpacked before llvm-strings was selected is redone.
  if [ -f "${dir}/.unpacked" ] && [ -x "${dir}/bin/llvm-strings" ]; then
    echo "$dir"
    return
  fi
  mkdir -p "${root}/build/llvm"
  file="${root}/build/llvm/${name}-${version}.tar.xz"
  if [ ! -f "$file" ]; then
    echo "fetching ${name} ${version}" >&2
    curl --proto '=https' --tlsv1.2 -fsSL --retry 5 --retry-delay 3 -o "${file}.part" "$url"
    mv "${file}.part" "$file"
  fi
  echo "${sum}  ${file}" | sha256sum -c - > /dev/null || {
    echo "${name}: sha256 mismatch against pins.yaml" >&2
    rm -f "$file"
    exit 1
  }
  rm -rf "$dir"
  mkdir -p "$dir"
  list="${dir}.members"
  # Files and symlinks only, never a directory member: tar extracts a named
  # directory with everything under it, which would bring the 12 GB back.
  tar -tvJf "$file" | grep -v '^d' | sed -E 's/^.* (LLVM-[^ /]+\/)/\1/; s/ -> .*$//' |
    grep -E '^[^/]+/(bin/(clang|clang-[0-9]+|clang\+\+|lld|ld\.lld|llvm-(ar|ranlib|nm|objcopy|strip|objdump|readobj|readelf|strings))|lib/clang/.+)$' > "$list"
  tar -xJf "$file" -C "$dir" --strip-components=1 -T "$list"
  [ -x "${dir}/bin/clang" ] && [ -e "${dir}/bin/ld.lld" ] && [ -x "${dir}/bin/llvm-strings" ] || {
    echo "${name}: no bin/clang, bin/ld.lld and bin/llvm-strings among the unpacked tools" >&2
    exit 1
  }
  rm -f "$list" "$file"
  touch "${dir}/.unpacked"
  echo "$dir"
}

work="build/cfw"
if [ ! -d "$work" ]; then
  git clone --quiet https://github.com/curl/curl-for-win "$work"
fi
git -C "$work" checkout --quiet "$CFW_COMMIT"

# The commit is the one that built CFW_PACKAGE: its _versions.sh carries the
# package's revision as _REV's default. check-dependencies.sh cannot hold
# this, since a revision may move no library the curl links (a new toolchain
# for the windows packages): CFW_PACKAGE moved alone then passes it.
# shellcheck disable=SC2016 # the sed pattern is upstream's line, read as text
cfw_commit_rev=$(git -C "$work" show "${CFW_COMMIT}:_versions.sh" | sed -n 's/^export _REV="\${CW_REVISION:-\([0-9][0-9]*\)}"$/\1/p')
if [ "$cfw_commit_rev" != "$CFW_REV" ]; then
  echo "curl-for-win ${CFW_COMMIT} builds revision '${cfw_commit_rev}' (_REV in its _versions.sh) and CFW_PACKAGE is ${CFW_PACKAGE}: the two pins move together" >&2
  exit 1
fi

# curl-for-win picks stat's flags by uname (BSD `stat -f` on macOS), while the
# hermetic PATH's coreutils are GNU on every platform. Send macOS down the GNU
# branch of its seven `bsd|mac)` stat cases. The files are restored first so a
# rerun patches pristine copies, and any other count stops the build: a
# CFW_COMMIT bump that moves these cases must not leave them half-patched.
# The commit's whole tree is counted beside the files: a case in a file that
# is not listed here would be left on the BSD branch with the count intact.
cfw_stat_files=(curl.sh _pkg.sh _info-bin.sh openssl.sh _sign-code.sh _sign-pkg-minisign.sh)
git -C "$work" checkout --quiet "$CFW_COMMIT" -- "${cfw_stat_files[@]}"
cfw_stat_sites=$(cd "$work" && cat "${cfw_stat_files[@]}" | grep -c 'bsd|mac)' || true)
cfw_stat_tree=$(git -C "$work" grep -h 'bsd|mac)' "$CFW_COMMIT" -- . | grep -c '' || true)
if [ "$cfw_stat_sites" -ne 7 ] || [ "$cfw_stat_tree" -ne 7 ]; then
  echo "curl-for-win ${CFW_COMMIT} has ${cfw_stat_sites} 'bsd|mac)' cases in ${cfw_stat_files[*]} and ${cfw_stat_tree} in its whole tree, not the 7 this patch expects in both" >&2
  exit 1
fi
for f in "${cfw_stat_files[@]}"; do
  sed -i.orig 's/bsd|mac)/bsd)/' "$work/$f"
  rm "$work/$f.orig"
done

# Its five `mac)` branches that delete a signing or deploy key call BSD
# `rm -P`, which uutils rm rejects and which has no effect on macOS anyway;
# the plain `rm -f` after each case deletes the key. The branches go, under
# the same restore-then-count guard.
cfw_rm_files=(_build.sh _ul.sh)
git -C "$work" checkout --quiet "$CFW_COMMIT" -- "${cfw_rm_files[@]}"
cfw_rm_sites=$(cd "$work" && cat "${cfw_rm_files[@]}" | grep -c 'mac) *rm -f -P --' || true)
cfw_rm_tree=$(git -C "$work" grep -h 'mac) *rm -f -P --' "$CFW_COMMIT" -- . | grep -c '' || true)
if [ "$cfw_rm_sites" -ne 5 ] || [ "$cfw_rm_tree" -ne 5 ]; then
  echo "curl-for-win ${CFW_COMMIT} has ${cfw_rm_sites} 'mac) rm -f -P' cases in ${cfw_rm_files[*]} and ${cfw_rm_tree} in its whole tree, not the 5 this patch expects in both" >&2
  exit 1
fi
for f in "${cfw_rm_files[@]}"; do
  sed -i.orig '/mac) *rm -f -P --/d' "$work/$f"
  rm "$work/$f.orig"
done

if [ "$kind" = 'linux' ]; then
  case "$BUILD_IMAGE" in
    *@sha256:*) ;;
    *) echo "refusing to build from an image that is not digest-pinned: ${BUILD_IMAGE}" >&2; exit 1 ;;
  esac
  llvm="$(llvm_toolchain "$target")"
  # The container script rides in a read-only mount of its own, apart from
  # the curl-for-win tree, which stays theirs.
  mkdir -p build/container
  cp build-posix-container.sh build/container/
  (
    cd "$work"
    export CW_CONFIG="$config"
    export CW_REVISION="$CFW_REV"
    export DEBIAN_SUITE APT_SNAPSHOT

    # Unsized, the build gets the whole machine; BUILD_CPUS and BUILD_MEMORY
    # (docker's units) are overrides only.
    runtime=(docker run --rm --platform "$platform")
    [ -z "${BUILD_CPUS:-}" ] || runtime+=(--cpus "$BUILD_CPUS")
    [ -z "${BUILD_MEMORY:-}" ] || runtime+=(--memory "$BUILD_MEMORY")

    # The tree mounted at its own path, CW_* env passed through, as in their
    # own workflow; the toolchain and the script read-only beside it.
    "${runtime[@]}" --volume "$(pwd):$(pwd)" --workdir "$(pwd)" \
      --volume "${llvm}:/opt/llvm:ro" \
      --volume "${root}/build/container:/opt/packcloser:ro" \
      --env-file <(env | grep -aE '^(CW_|DO_NOT_TRACK|DEBIAN_SUITE=|APT_SNAPSHOT=)') \
      "$BUILD_IMAGE" \
      bash /opt/packcloser/build-posix-container.sh
  )
else
  # Their _ci-mac-homebrew.sh is not run: for this config it installs gnu-tar
  # and jq with Homebrew and then runs ./_build.sh, and the pinned gtar and jq
  # are on the PATH already. _build.sh takes ninja when it finds one and falls
  # back to make without a word, so both drivers are required here, by name,
  # from the pinned tools.
  for tool in cmake ninja; do
    command -v "$tool" >/dev/null || { echo "no ${tool} on the PATH: it is a pinned tool (.hermetic/hermetic.yaml)" >&2; exit 1; }
  done
  # Two tools are the machine's, taken by name: gpg, which checks the
  # signatures of the sources _dl.sh fetches and which nothing pins, and brew,
  # which _build.sh asks for Homebrew's prefix on a mac host (`brew --prefix`,
  # to keep cmake out of it). The .justfile exports GPG_BIN and BREW_BIN,
  # captured from the ambient PATH. Each goes on the PATH as one launcher in
  # a directory of its own, so nothing else of the directory it lives in is
  # reachable by bare name; a launcher and not a link, because brew takes its
  # prefix from the path it is run by.
  rm -rf build/host-tools
  mkdir -p build/host-tools
  for tool in gpg brew; do
    case "$tool" in
      gpg) path="${GPG_BIN:-}" ;;
      brew) path="${BREW_BIN:-}" ;;
    esac
    [ -n "$path" ] || { echo "no ${tool} on this machine: the mac leg runs the machine's ${tool}" >&2; exit 1; }
    printf '#!/bin/sh\nexec %q "$@"\n' "$path" > "build/host-tools/${tool}"
    chmod +x "build/host-tools/${tool}"
  done
  (cd "$work" && PATH="$PATH:${root}/build/host-tools" CW_CONFIG="$config" CW_REVISION="$CFW_REV" ./_build.sh)
fi

# Collect: their packages are curl-<version>[_rev]-<cpu>-<os>.tar.xz in the
# work tree. Glob rather than hardcode the exact names; each package becomes
# one of our per-arch archives.
out="build/dist"
mkdir -p "$out"

found=0
for pkg in "$work"/curl-"${CURL_VERSION}"*-"$pkgos".tar.xz; do
  [ -e "$pkg" ] || continue
  found=1

  extract="build/extract-$target-$(basename "$pkg" .tar.xz)"
  rm -rf "$extract"
  mkdir -p "$extract"
  tar -xJf "$pkg" -C "$extract"

  bin="$(find "$extract" -type f -name curl -path '*/bin/*' | head -n 1)"
  [ -n "$bin" ] || { echo "no curl binary inside $(basename "$pkg")" >&2; exit 1; }
  pkgroot="$(dirname "$(dirname "$bin")")"
  # One release, one set of libraries: what CFW_COMMIT built here against
  # what CFW_PACKAGE is on windows.
  [ -f "${pkgroot}/BUILD-MANIFEST.txt" ] || { echo "no BUILD-MANIFEST.txt inside $(basename "$pkg")" >&2; exit 1; }
  ./check-dependencies.sh "${root}/${pkgroot}/BUILD-MANIFEST.txt"

  # Map their package cpu token to our arch name. No universal case: mac is
  # built a64-only (see the config above), so every package is single-arch.
  arch=''
  case "$pkg" in
    *-x86_64-*)              arch='amd64' ;;
    *-aarch64-* | *-arm64-*) arch='arm64' ;;
    *) echo "unrecognized cpu token in $(basename "$pkg")" >&2; exit 1 ;;
  esac

  goos='linux'
  [ "$pkgos" = 'macos' ] && goos='darwin'

  name="curl_${package_version}_${goos}_${arch}"
  # Cleared first: what an earlier build left here is not this one's to ship.
  rm -rf "build/${name:?}"
  mkdir -p "build/${name}"
  cp "$bin" "${pkgroot}/COPYING.txt" "build/${name}/"
  # The libraries the binary links travel with it, each with its terms, and
  # with the notices its sources ask to be reproduced.
  ./licences.sh "${pkgroot}" "build/${name}"
  ./archive-notices.sh "build/${name}"
  ./archive.sh build "$name" "${out}/${name}.tar.gz"
  echo "✓ ${out}/${name}.tar.gz"
done

[ "$found" = 1 ] || { echo "no curl-${CURL_VERSION}*-${pkgos}.tar.xz produced under ${work}" >&2; exit 1; }

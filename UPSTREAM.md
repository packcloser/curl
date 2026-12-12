# Upstream

Repackaging of <https://github.com/curl/curl-for-win> (`main`), the curl project's own
reproducible-build system. The windows legs import its official packages; the posix legs
run its build system at the commit below.

- Built from: [`a9cbd15`](https://github.com/curl/curl-for-win/commit/a9cbd15622483415975c44449838260bb8e6a84b), curl-for-win 8.24.0_1, committed 2026-12-09 (`CFW_COMMIT` in `versions.env`); its `_versions.sh` has `_REV` 1
- Reviewed through: the same commit, audited 2026-12-12. The 30 commits since `3f269f9`:
  - `_versions.sh`: curl from 8.23.0 to 8.24.0, with its hash, and `_REV` back to 1. The
    public suffix list moves from 2026-10-16 to 2026-12-08; no other library the curl
    links moves, and llvm-mingw stays 20261202. Their Alpine image moves to 3.25.0: the
    linux legs here build in this repository's own image. cosign 3.1.6 and minisign 2.0.1
    are pinned, with hashes, for the signing below.
  - `curl.patch` and `curl.test.patch` are gone: the patch was to `scripts/mk-ca-bundle.pl`
    and `lib/vtls/openssl.c`, and curl 8.24.0 is built as released.
  - `_build.sh`: on linux, a cosign and a minisign are downloaded, by pinned hash, when the
    one installed cannot sign as upstream now signs. Both are under a test for upstream's
    signing secrets (`COSIGN_AGE_PASS`, `MINISIGN_AGE_PASS`), which no build here has:
    nothing is downloaded here. The minisign key read is `minisign2.key`.
  - `_sign-pkg-cosign.sh`: `ecdsa-sha2-512-nistp521` is passed always, where it was passed
    when the cosign that signs supported it. The key is the same, and both 8.24.0_1
    packages verify against the vendored one.
  - `_sign-pkg-minisign.sh`, `minisign2.pub`, `minisign2.key.asc`, `gen-keys/`: the minisign
    signature is made with a new key and a new minisign (SLH-DSA), and is published as
    `.minisig2`. `deploy.key.asc`, `sign-pkg.gpg.asc` and `sign-pkg-public.asc`: the deploy
    key and the GPG key that signs packages are new. Nothing here reads a minisign or a GPG
    signature: the packages are verified by cosign.
  - `_dl.sh`: LibreSSL is fetched from `cdn.openbsd.org`, where it was `ftp.openbsd.org`,
    held to the same keys; the list of what upstream watches gains the cosign and minisign
    above.
  - `openssl.sh`: a flag for windows is gone. OpenSSL is not built here.
  - Across `_build.sh`, `_dl.sh`, `curl.sh` and `libssh2.sh`: `grep -q` and `grep -m1` are
    written as a redirection and a `head`, for a shellcheck warning. What each test decides
    is what it decided.
  - The rest is their README, their workflows and `appveyor.yml`.

  The seven `bsd|mac)` stat sites and the five `mac) rm -f -P` sites below are where they
  were, and `cosign.pub.asc` is unchanged. Earlier audits: 2026-12-03 at `3f269f9`,
  2026-11-24 at `55ebdc0`, 2026-11-14 at `f21b050`, 2026-10-18 at `f478a7c`, 2026-10-05
  ([#41](https://github.com/packcloser/curl/pull/41)).

A bump of `CFW_COMMIT` re-audits curl-for-win's scripts and every entry below; nothing
else about them is changed, in silence or otherwise. Each entry names where the change
is made and why; the scripts guard the mechanical ones with a count of the sites they
expect, so a bump that moves a site stops the build instead of half-patching it.

## Changes upstream does not have

| Change | Where | Here |
| --- | --- | --- |
| The linux legs are provisioned by pinned inputs, never by `_ci-linux-debian.sh` | `build-posix.sh`, `build-posix-container.sh` | https://github.com/packcloser/curl/pull/64 |
| macOS takes the GNU `stat` branch | seven `bsd\|mac)` sites in `curl.sh`, `_pkg.sh`, `_info-bin.sh`, `openssl.sh`, `_sign-code.sh`, `_sign-pkg-minisign.sh` | [`8b648d1`](https://github.com/packcloser/curl/commit/8b648d1) |
| The `rm -P` branches for macOS are removed | five `mac) rm -f -P --` sites in `_build.sh`, `_ul.sh` | [`8b648d1`](https://github.com/packcloser/curl/commit/8b648d1) |

### The linux legs are provisioned here, not by `_ci-linux-debian.sh`

curl-for-win's `_ci-linux-debian.sh` installs the build's dependencies, the
toolchain included, from Debian testing's live archive: the `clang-23` that
builds a release is whichever one the archive carries that day. This
repository never runs that script. `build-posix.sh` starts the debian image
`versions.env` pins by digest (`BUILD_IMAGE`) and, inside it,
`build-posix-container.sh` points apt at snapshot.debian.org at the pinned
timestamp (`APT_SNAPSHOT`, signed by the image's own
`debian-archive-keyring`), installs `_ci-linux-debian.sh`'s package set for a
native `linux-musl` config minus `llvm-23 clang-23 lld-23 libclang-rt-23-dev`,
plus `libxml2` (the release `lld` links it), and runs `./_build.sh` as the
upstream script does last. The compiler is the LLVM release `pins.yaml` pins,
fetched and verified on the host and mounted read-only at `/opt/llvm`, with
`CW_CCSUFFIX` empty because the release tarball's tools are unsuffixed where
Debian's are `clang-23`. Nothing in `_build.sh` changes.

The suite differs too. The pinned image is Debian trixie, so the static linux
curl links trixie's musl, 1.2.5, where a build from Debian testing links
1.2.6. curl-for-win builds the same pairing, trixie and musl 1.2.5, in its own
`linux-musl-debian-stable-llvm` job.

### The mac leg runs `_build.sh`, not `_ci-mac-homebrew.sh`

curl-for-win's `_ci-mac-homebrew.sh` installs `gnu-tar` and `jq` with Homebrew
for this config and runs `./_build.sh`, with Homebrew's directory on the PATH:
the `cmake`, `ninja` and `gpg` of a build are whichever ones Homebrew has
there. This repository never runs that script. `build-posix.sh` runs
`./_build.sh` with `cmake` and `ninja` from the pinned tools
(`.hermetic/hermetic.yaml`), the pinned `gtar` and `jq`, and two of the
machine's tools reachable by name, `gpg` and `brew` (`_build.sh` calls
`brew --prefix` on a mac host). Under that prefix `_build.sh` takes
Homebrew's `llvm-strip` by its full path for the static libraries when
Homebrew holds `llvm`, and leaves them unstripped when it does not (CI's
runner has none), as it does under upstream's script. Nothing in `_build.sh`
changes.

### `stat` flags on macOS

curl-for-win picks `stat`'s flags by uname (BSD `stat -f` on macOS), while
the hermetic PATH's coreutils are GNU on every platform. The macOS case is
sent down the GNU branch.

### `rm -P` on macOS

The branches that delete a signing or deploy key with BSD `rm -P`, which
uutils `rm` rejects and which has no effect on macOS anyway, are removed; the
plain `rm -f` after each case deletes the key.

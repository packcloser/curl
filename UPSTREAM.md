# Upstream

Repackaging of <https://github.com/curl/curl-for-win> (`main`), the curl project's own
reproducible-build system. The windows legs import its official packages; the posix legs
run its build system at the commit below.

- Built from: [`3f269f9`](https://github.com/curl/curl-for-win/commit/3f269f969767211dc3d14ec5b9bfc23b0e81f687), curl-for-win 8.23.0_11, committed 2026-12-03 (`CFW_COMMIT` in `versions.env`); its `_versions.sh` has `_REV` 11
- Reviewed through: the same commit, audited 2026-12-03. The 16 commits since `55ebdc0`:
  - `_versions.sh`: llvm-mingw, which builds the windows packages, from 20261117 to 20261202
    (LLVM 23.1.7), with its hashes: its MinGW-w64 runtime is mingw-w64 at `44440ea`, where it
    was `41eb042`, and the runtime's notice is byte for byte the same at both (`notices/`,
    under the release's name). curl stays 8.23.0, and so does every library the curl links:
    this revision changes the windows packages by their compiler and runtime, and nothing in
    what the linux and mac legs build. OpenSSL 4.1.0 to 4.1.1, a security release, and age
    1.3.2 to 1.4.0: the curl here links LibreSSL, and age decrypts upstream's signing keys.
  - `_sign-pkg-cosign.sh`: the packages are signed with `ecdsa-sha2-512-nistp521` where the
    cosign that signs supports it, and `--new-bundle-format=true` is no longer passed. The
    key is the same, and both 8.23.0_11 packages verify against the vendored one.
  - `openssl.sh`, `openssl.patch` and its two links: the patch is gone, OpenSSL 4.1.1 having
    what it carried, and the build flags handling for 4.1.0 covers 4.1.x. The `bsd|mac)` stat
    site in `openssl.sh` is where it was. OpenSSL is not built here.
  - `id-curl-for-win-sign.id`, `id-curl-for-win-sign.key.asc`, `gen-keys/`, their README:
    the OpenSSH signature of a package is made with a new key, `mldsa44-ed25519` where it was
    `ed25519`. Nothing here reads that signature: the packages are verified by cosign.
  - The rest is `gen-keys/mk-cert-code.sh` (the code signing certificate's generation),
    their workflows and `appveyor.yml`.

  The seven `bsd|mac)` stat sites and the five `mac) rm -f -P` sites below are where they
  were, and `cosign.pub.asc` is unchanged. Earlier audits: 2026-11-24 at `55ebdc0`,
  2026-11-14 at `f21b050`, 2026-10-18 at `f478a7c`, 2026-10-05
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

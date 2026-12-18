# Upstream

Repackaging of <https://github.com/curl/curl-for-win> (`main`), the curl project's own
reproducible-build system. The windows legs import its official packages; the posix legs
run its build system at the commit below.

- Built from: [`38aaf3f`](https://github.com/curl/curl-for-win/commit/38aaf3f9fb4235793e4ab5810b080ea58bc58f23), curl-for-win 8.24.0_2, committed 2026-12-18 (`CFW_COMMIT` in `versions.env`); its `_versions.sh` has `_REV` 2
- Reviewed through: the same commit, audited 2026-12-18. The 57 commits since `a9cbd15`:
  - `_versions.sh`: `_REV` 2. trurl from 0.16.1 to 0.16.2, a tool the packages here do
    not carry. Mozilla's roots (`certdata`) from 2026-11-13 to 2026-12-16: the linux curl
    embeds them, so the linux archives change by their roots. llvm-mingw, which builds the
    windows packages, from 20261202 to 20261215: its MinGW-w64 runtime is mingw-w64 at
    `6bbf64c`, where it was `44440ea`, and the runtime's notice is byte for byte the same
    at both (`notices/`, under the release's name). BoringSSL and AWS-LC move: the curl
    here links LibreSSL. curl stays 8.24.0, and so does every library it links.
  - `_build.sh`, `curl.sh`, `libressl.sh`: a binary's strings are read with `llvm-strings`
    where the compiler is LLVM and not Apple's, and with `strings` elsewhere. `curl.sh`
    reads them to stop a build whose binary carries the build's own path, in an `if` under
    `pipefail`: a build with no `llvm-strings` passes that check without having read
    anything, and so does one whose `llvm-strings` cannot start. The linux legs here
    unpack a selection of the pinned LLVM release: `build-posix.sh` now selects
    `llvm-strings`, and `build-posix-container.sh` runs it before `_build.sh`, so a
    toolchain whose tool is missing or does not run in the image stops the build. The mac
    leg keeps `strings`.
  - `_build.sh`, `curl.sh`: `CW_PDB`, off unless set, builds a `libcurl.pdb` for windows.
    A workaround for riscv64 with glibc is rewritten, a windows binary is run under wine on
    an aarch64 host, and the warning for a missing osslsigncode, a windows tool, tests
    `SIGN_CODE_AGE_PASS`: none is a config built here. `curl.sh` copies its two `.map`
    files, written with `CW_MAP`, which is off for a `main` config, in the other order.
  - `curl.sh`: `CURL_DISABLE_LDAPS` is no longer passed with `CURL_DISABLE_LDAP` in the
    configs that disable LDAP, which are not the one built here. The test call of a windows
    curl on a linux host is given the host's CA bundle.
  - `trurl.sh`, `trurl-gnumake.sh`: trurl 0.16.2 is built with CMake as its other releases
    were, and the GNU make build 0.16.1 needed is gone.
  - `_sign-pkg-pgp4.sh` (was `_sign-pkg.sh`), `_sign-pkg-pgp6.sh`, `sign-pkg-key.pgp4.asc`
    (was `sign-pkg.gpg.asc`), `sign-pkg-key.pgp6.asc`, `sign-pkg-public.pgp6.asc`,
    `_pkg.sh`, `_ul.sh`, `_build.sh`, `_build-runner.sh`, `gen-keys/`: a package gets a
    second PGP signature, made with `sq` and a new key that `_build.sh` decrypts, where
    `sq` and upstream's secret for it (`SIGN_PGP6_AGE_PASS`) are. Nothing here reads a
    PGP signature: the packages are verified by cosign, whose script is untouched.
  - `_dl.sh`: a variable is renamed. `openssl.sh`: its options are reordered and none is
    added or removed. OpenSSL is not built here.
  - `_ci-linux-debian.sh`: wine is installed again for windows configs, apt can be pointed
    at HTTPS with the host's CA bundle, and its commands are timed. The package set of the
    `linux-musl` config, which `build-posix-container.sh` installs from, is the same.
    `_ci-mac-homebrew.sh`, never run here, runs `brew update`.
  - The rest is their README, their other CI scripts, their workflows and `appveyor.yml`.

  The seven `bsd|mac)` stat sites and the five `mac) rm -f -P` sites below are where they
  were, and `cosign.pub.asc` is unchanged. Earlier audits: 2026-12-12 at `a9cbd15`,
  2026-12-03 at `3f269f9`, 2026-11-24 at `55ebdc0`, 2026-11-14 at `f21b050`, 2026-10-18 at
  `f478a7c`, 2026-10-05 ([#41](https://github.com/packcloser/curl/pull/41)).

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

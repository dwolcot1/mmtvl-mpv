# mmtvl-mpv

libmpv for macOS on Apple silicon, built for [MMTVL](https://github.com/dwolcot1/mmtvl): mpv master
with the render API's `gpu-next`, FFmpeg n9.1 and libplacebo with merge request 962, as 29 static
xcframeworks in a Swift package. **LGPL only.** macOS 12 or later, arm64 only.

It is a rebuild of [MPVKit](https://github.com/mpvkit/MPVKit)'s LGPL `MPVKit` product with newer mpv,
FFmpeg and libplacebo, using MPVKit's own build scripts with the changes in `patches/`. The product,
target and module names are MPVKit's, so an app that links the `MPVKit` product keeps `import Libmpv`.

## Using it

**v0.43.0-dev.1 doesn't link and is superseded by v0.43.0-dev.2.** Its `Libdovi` was damaged by
`strip -S` (9 symbols defined in two members each: `ld: 9 duplicate symbols` in any app that pulls in
those members). dev.2 ships Libdovi unstripped, `check.sh` refuses any archive that defines a symbol in
two members, and `test/link-test.sh` links every member of every archive.

```swift
.package(url: "https://github.com/dwolcot1/mmtvl-mpv.git", exact: "0.43.0-dev.2")
// …
.product(name: "MPVKit", package: "mmtvl-mpv")
```

Each xcframework is an asset of the GitHub release named in `Package.swift`; SwiftPM checks every
download against the checksum there.

## What is in a release

- 29 `<Name>.xcframework.zip` (static libraries, one `macos-arm64` slice each).
  - Built here from source: `Libmpv`, `Libavcodec`, `Libavdevice`, `Libavfilter`, `Libavformat`,
    `Libavutil`, `Libswresample`, `Libswscale`, `Libplacebo`.
  - The other 20 are **prebuilt by MPVKit's CI, pinned by checksum, not rebuilt or verified here.**
    That includes the TLS stack: GnuTLS, Nettle, GMP and OpenSSL (`Libcrypto`, `Libssl`). Each is the
    binary MPVKit's CI published, checked against the SHA-256 in MPVKit's `Package.swift`, then thinned
    to arm64 and stripped of debug symbols here (their code is unchanged), except Libdovi, which ships
    unstripped (below). The sources published for
    them are the tags MPVKit's CI scripts name; that those tags are what built the binaries is not
    verified. GMP's source comes from the GitHub mirror MPVKit's CI used (`alisw/GMP`); `build.sh`
    compares it with the official `gmp-6.2.1.tar.xz` (from gmplib.org, pinned by its SHA-256, which ftp.gnu.org's copy also has) and stops if
    they differ beyond one known line (a trailing blank line in `.gdbinit`, a debugger settings file
    that isn't built).
- The **source** of every LGPL component as built (mpv, FFmpeg, libplacebo, GnuTLS, Nettle, GMP,
  libbluray with its submodule libudfread, FriBidi) and of uchardet (MPL), as `.tar.xz`, plus
  `build-scripts.tar.xz` (the build scripts as used, including MPVKit's CI scripts for the prebuilt
  parts). Four are **modified** (see `source-info/changes.diff`): mpv (MPVKit's patches 0001, the
  MoltenVK context, and 0002, the Swift build, plus the version string), libplacebo (merge request
  962), libbluray (MPVKit's libbluray-build patches 0001 and 0002) and FFmpeg (MPVKit's `videotoolbox.c`
  edit). Their tarballs hold the source as patched. The GnuTLS tarball holds symbolic links
  `devel/perlasm/*.pl` into GnuTLS's `devel/openssl` submodule, which isn't packed, so they dangle:
  they only regenerate GnuTLS's assembly, which ships pre-generated, and no build here uses them.
- `SHA256SUMS` of all of the above.

In this repository:

- `BUILD-INFO.md`: every pin, every host tool with its version, the licence of each component (FFmpeg's
  as it reports it; the modified ones marked "modified, see source-info/changes.diff"), known issues in
  pinned components, whether the build was clean, the release's SHA-256s.
- `source-info/changes.diff`: every change to upstream source, as applied. `source-info/configure-lines.txt`:
  FFmpeg's configure line and the meson setup lines of mpv and libplacebo.
- `LICENSES/`: the licence texts.
- `patches/`: the changes to the build scripts, mpv's version string, and the libplacebo MR 962
  commits for reference.

## Licence

The libraries keep their own licences (`LICENSES/`, `BUILD-INFO.md`). Together they are distributed
under the **GNU LGPL, version 3 or later** (FFmpeg is configured with `--enable-version3`; GnuTLS,
GMP and Nettle are used under the LGPL). Nothing GPL-only or non-free is built or linked: mpv has
`-Dgpl=false`, FFmpeg has no `--enable-gpl` or `--enable-nonfree`, and there is no libsmbclient, x264
or x265 (`check.sh` proves it for every release).

**Source offer.** The complete corresponding source of each LGPL library in a release, including the
changes made to it, is attached to that same release, and the recipe that turns it into the binaries
is this repository at the release's tag. Static linking: an application that links these libraries
must let its users relink it with modified versions of them (MMTVL is open source, which does that).

The scripts in this repository (`build.sh`, `check.sh`, `pins.sh`, `tools/`, `test/`) are MIT licensed.

## Building

On an Apple silicon Mac with Xcode 27, and Homebrew's `uv`, `ninja`, `pkgconf` and `python@3.12`
(nothing is installed system-wide; the build's Python tools are hash-pinned wheels in a venv):

**Host tools.** Pinned: the build scripts, glslang (built here from a pinned commit), and meson, cmake,
jinja2 and markupsafe (`--require-hashes --only-binary :all:`, so no package's build code runs). Not
pinned, and recorded with their versions in `BUILD-INFO.md`: Xcode (clang, swift, ld, libtool, lipo,
strip, xcodebuild) and macOS's `git`, `make`, `curl`, `tar`, `unzip`, `gzip`, `bash`, `awk`, `sed`; and
Homebrew's `uv`, `ninja`, `pkgconf` (behind a stand-in that hides Homebrew's own `.pc` folders) and
Python 3.12 (the venv's interpreter, which glslang's CMake and the meson builds are also given). The
build scripts see `PATH=<work>/tools/bin:/usr/bin:/bin:/usr/sbin:/sbin` with `git` pointing at Xcode's,
so no other `git` or Python is picked up.

```sh
./build.sh                 # about 6 minutes on an M-series Mac; work folder /private/tmp/mmtvl-mpv-build (fixed, so paths match)
./check.sh                 # a clean build, hashes, paths, licence, architecture, sources, addresses, duplicate symbols, stripping
test/render-test.sh        # links the product and creates render contexts with gpu-next and gpu
test/link-test.sh          # the same with every member of all 29 archives force-loaded (three links)
test/check-selftest.sh     # plants known-bad inputs in a copy of dist/ and expects check.sh to fail
```

- `build.sh --resume` continues a stopped build, only with the same `build.sh`, `pins.sh`, `patches/`
  and `tools/` (their SHA-256 is stamped in the work folder) and only in a work folder the user owns.
  What it makes is marked "resumed" in `BUILD-INFO.md` and `check.sh` refuses it: publish only a clean
  build.
- mpv's global config folder and FFmpeg's data folder are compiled in as `/nonexistent/mmtvl-mpv/…`,
  not as paths in the world-writable `/private/tmp` (libmpv reads its config folder only with
  `config=yes`; FFmpeg's data folder is read only by the `ffmpeg` program, which isn't built).
- `build.sh` fetches every input by commit sha or SHA-256 (`pins.sh`) and checks it before any of its
  code runs. The build scripts' own downloads go through a `wget` stand-in that serves only those
  checked files; `brew` is a stand-in that refuses.
- Two builds of the same inputs give the same `SHA256SUMS`: no timestamps (`ZERO_AR_DATE`, mpv
  `-Dbuild-date=false`, fixed zip and tar metadata), the work folder mapped to `.` in debug and
  `__FILE__` paths (`-ffile-prefix-map`), and debug symbols stripped (`strip -S`). An archive whose
  linker-visible names `strip -S` would change ships unstripped: Xcode 27's strip cuts the
  `.llvm.<hash>` suffix off Rust's private-external symbols, which turned distinct functions in
  MPVKit's prebuilt Libdovi into duplicates (`tools/symcheck.py` compares the names; `BUILD-INFO.md`
  lists any archive left unstripped). `check.sh` section 8 holds that list to the archives: every
  archive not on it must have no debug info and nothing `strip -S` would remove, every archive on it
  must be one whose names `strip -S` would change, and the list must match the build's own log.
  One known exception: `Libavcodec.xcframework.zip` differs between builds, because glslang 16.7.0
  emits different SPIR-V for FFmpeg's four FFV1 Vulkan decode shaders (`ffv1_dec*.comp`) on each run.
  Every other asset is identical.
- **`test/link-test.sh` is the test that proves every member of every archive links.** The plain
  render test links only the members RenderTest needs, so it passed even on v0.43.0-dev.1, whose
  Libdovi can't link once its damaged members are pulled in; the link test force-loads all 29 archives
  (in three links, keeping apart the upstream copies of the same code that a normal link takes once)
  and draws frames each time.
- To make a new release:
  1. Change the pins and `RELEASE_TAG` in `pins.sh`.
  2. Two clean `./build.sh && ./check.sh` runs, one at a time (`SHA256SUMS` may differ only in
     `Libavcodec.xcframework.zip`); publish the second run's output.
  3. `test/render-test.sh`, `test/link-test.sh` and `test/check-selftest.sh` on that build: all must pass.
  4. Publish `dist/` and `SHA256SUMS` as the release's assets, with `Package.swift` committed at the tag.

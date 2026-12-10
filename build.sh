#!/bin/bash
# build.sh: builds mmtvl-mpv's 29 macOS arm64 xcframeworks (LGPL only) and everything published with
# them. See README.md. Usage:
#
#   ./build.sh            a clean build: deletes the work folder first
#   ./build.sh --resume   keeps the work folder and skips the stages already done (for development)
#
# The work folder is the fixed path /private/tmp/mmtvl-mpv-build, so no user name or home folder ends
# up in a binary, and two builds compile the same paths. Every input is fetched by commit sha or
# SHA-256 (pins.sh) and checked before any of its code runs; the build scripts' own downloads go
# through a wget stand-in that serves only those checked files.
#
# Writes (in this repository):
#   dist/                29 <Name>.xcframework.zip and the source tarballs: release assets, not in git
#   SHA256SUMS           of everything in dist/
#   Package.swift        29 binaryTarget(url:checksum:) for the release RELEASE_TAG in pins.sh
#   BUILD-INFO.md        pins, tool versions, licences, configure lines
#   LICENSES/            licence texts of every component
#   source-info/            changes.diff and the configure lines (the tarballs are in dist/)

set -euo pipefail
umask 022
export LC_ALL=C LANG=C

REPO="$(cd "$(dirname "$0")" && pwd -P)"
W=/private/tmp/mmtvl-mpv-build
DIST="$REPO/dist"
. "$REPO/pins.sh"

RESUME=0
case "${1:-}" in
  --resume) RESUME=1 ;;
  "") ;;
  *) echo "usage: $0 [--resume]" >&2; exit 2 ;;
esac

die() { echo "build.sh: STOP: $*" >&2; exit 1; }
log() { echo "[$(date -u +%H:%M:%S)] $*"; }

# ---- the inputs' stamp, and --resume's guard ------------------------------------------------------------
# A resumed run reuses stages built from whatever inputs the work folder saw, so it may only resume from
# the same pins, patches, tools and build.sh, in a folder that is this user's own; and what it makes is
# never publishable (BUILD-INFO.md says "Build: resumed", and check.sh refuses it).
inputs_stamp() {
  (cd "$REPO" && { echo build.sh; echo pins.sh; find patches tools -type f; } | LC_ALL=C sort \
     | while IFS= read -r f; do printf '%s  %s\n' "$(shasum -a 256 "$f" | cut -d' ' -f1)" "$f"; done) \
    | shasum -a 256 | cut -d' ' -f1
}
STAMP="$(inputs_stamp)"
if [ "$RESUME" = 1 ]; then
  [ -d "$W" ] && [ ! -L "$W" ] || die "--resume: no work folder at $W"
  [ "$(stat -f %u "$W")" = "$(id -u)" ] || die "--resume: $W is not owned by this user"
  [ -f "$W/.inputs-stamp" ] && [ "$(cat "$W/.inputs-stamp")" = "$STAMP" ] \
    || die "--resume: pins.sh, patches/, tools/ or build.sh changed since the work folder was made; run a clean build"
  echo resumed > "$W/.build-mode"
  rm -f "$W/.done-publish"   # the publish stage always runs again, so BUILD-INFO.md says "resumed"
else
  rm -rf "$W"
  [ -e "$W" ] && die "could not remove $W"
  mkdir -m 700 "$W"
  echo "$STAMP" > "$W/.inputs-stamp"
  echo clean > "$W/.build-mode"
fi
mkdir -p "$W"/{home,tmp,logs,git,downloads,tools/bin,stage,out,srcs,licence}
export HOME="$W/home"            # the scripts pass HOME on; nothing of the builder's home is used
export TMPDIR="$W/tmp"
export MPVKB_WORK="$W"
export ZERO_AR_DATE=1             # Apple's ar/libtool/ranlib: no member timestamps
export SOURCE_DATE_EPOCH=0
export MPVKB_EXTRA_CFLAGS="-ffile-prefix-map=$W=. -ffile-prefix-map=/tmp/mmtvl-mpv-build=. -g0"
export MPVKB_EXTRA_SWIFTFLAGS="-file-prefix-map $W=."
export MPVKB_NO_FFPLAY=1 MPVKB_NO_CURL=1 MPVKB_NO_BUILD_DATE=1
# Compiled-in folders that must not point into the world-creatable build folder: mpv's global config
# folder (MPV_CONFDIR) and FFmpeg's data folder (FFMPEG_DATADIR, read only by the ffmpeg programs). Neither
# path exists, and only root can create /nonexistent. FFmpeg's `make install` puts its examples elsewhere.
NOWHERE=/nonexistent/mmtvl-mpv
export MPVKB_MPV_SYSCONFDIR="$NOWHERE/etc"
export MPVKB_FFMPEG_DATADIR="$NOWHERE/share/ffmpeg"
export MPVKB_MAKE_INSTALL_ARGS="DATADIR=$W/tmp/ffmpeg-data"
unset PKG_CONFIG_PATH PKG_CONFIG_LIBDIR CFLAGS CXXFLAGS LDFLAGS CPPFLAGS OBJCFLAGS
cd "$W"

stage_done() { [ -f "$W/.done-$1" ]; }
mark_done() { : > "$W/.done-$1"; }
run_stage() {  # name
  if [ "$RESUME" = 1 ] && stage_done "$1"; then log "skip $1 (done)"; return; fi
  log "stage $1"
  local t0=$SECONDS
  "stage_$1"
  mark_done "$1"
  echo "$1 $((SECONDS - t0))" >> "$W/logs/stage-seconds.txt"
}

# ---- fetch helpers -----------------------------------------------------------------------------------
# fetch_git <id> <url> <commit> <dest>: fetches exactly <commit> into a bare repository, checks that the
# fetched object is that commit, then writes its tree to <dest> with `git archive` (no .git in <dest>).
# In-tree export-ignore / export-subst attributes are overridden, so <dest> is the commit's tree as is.
fetch_git() {
  local id="$1" url="$2" sha="$3" dest="$4"
  local gd="$W/git/$id.git"
  [ -e "$dest" ] && die "$dest exists"
  rm -rf "$gd"
  git init -q --bare "$gd"
  printf '* -export-ignore -export-subst\n' > "$gd/info/attributes"
  git -C "$gd" fetch -q --depth 1 --no-tags "$url" "$sha" || die "fetch $id $sha from $url"
  local got
  got="$(git -C "$gd" rev-parse --verify --quiet "FETCH_HEAD^{commit}")" || die "no commit fetched for $id"
  [ "$got" = "$sha" ] || die "$id: fetched $got, expected $sha"
  mkdir -p "$dest"
  git -C "$gd" archive --format=tar "$sha" | tar -x -f - -C "$dest"
  echo "$id $sha $url" >> "$W/logs/fetched-git.txt"
}

# gitlinks <id> <commit>: "path commit" for each submodule recorded in the fetched tree, sorted
gitlinks() { git -C "$W/git/$1.git" ls-tree -r "$2" | awk '$1 == "160000" { print $4, $3 }' | LC_ALL=C sort; }
# submodule_url <id> <commit> <path>
submodule_url() {
  local name
  name="$(git -C "$W/git/$1.git" config --blob "$2:.gitmodules" --get-regexp '^submodule\..*\.path$' \
    | awk -v p="$3" '$2 == p { sub(/^submodule\./, "", $1); sub(/\.path$/, "", $1); print $1 }')"
  [ -n "$name" ] || die "$1: no .gitmodules entry for $3"
  git -C "$W/git/$1.git" config --blob "$2:.gitmodules" --get "submodule.$name.url"
}

# fetch_file <url> <sha256> <dest>: download to <dest>.part, check the SHA-256, then rename.
fetch_file() {
  local url="$1" want="$2" dest="$3"
  rm -f "$dest.part"
  /usr/bin/curl -fsSL --proto '=https' --retry 3 -o "$dest.part" "$url" || die "download $url"
  local got
  got="$(shasum -a 256 "$dest.part" | cut -d' ' -f1)"
  [ "$got" = "$want" ] || { rm -f "$dest.part"; die "SHA-256 mismatch for $url: got $got"; }
  mv "$dest.part" "$dest"
  echo "$want $url" >> "$W/logs/fetched-files.txt"
}

lines() { printf '%s\n' "$1" | sed '/^[[:space:]]*$/d'; }
pin_field() {  # <list> <name> <field#>
  lines "$1" | awk -F'|' -v n="$2" -v f="$3" '$1 == n { print $f }'
}

# ---- stage: preflight --------------------------------------------------------------------------------
PY312=/opt/homebrew/bin/python3.12
stage_preflight() {
  for t in /usr/bin/xcodebuild /usr/bin/xcrun /usr/bin/git /usr/bin/curl /usr/bin/lipo /usr/bin/strip \
           /opt/homebrew/bin/uv /opt/homebrew/bin/ninja /opt/homebrew/bin/pkg-config "$PY312"; do
    [ -x "$t" ] || die "missing tool $t"
  done
  [ "$(uname -m)" = arm64 ] || die "build on Apple silicon"
  {
    echo "xcode: $(/usr/bin/xcodebuild -version | tr '\n' ' ')"
    echo "sdk: $(/usr/bin/xcrun --sdk macosx --show-sdk-version)"
    echo "clang: $(/usr/bin/xcrun clang --version | head -1)"
    echo "swift: $(/usr/bin/xcrun swift --version 2>&1 | head -1)"
    echo "macos: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
    echo "ninja: $(/opt/homebrew/bin/ninja --version)"
    echo "pkgconf: $(/opt/homebrew/bin/pkg-config --version)"
    echo "uv: $(/opt/homebrew/bin/uv --version)"
    echo "python: $($PY312 --version)"
    echo "git: $(/usr/bin/git --version) (/usr/bin/git, also first on the build scripts' PATH)"
    echo "make: $(/usr/bin/make --version | head -1) (/usr/bin/make, FFmpeg)"
    echo "gzip: $(/usr/bin/gzip --version 2>&1 | head -1) (/usr/bin/gzip, FFmpeg's shader compression)"
    echo "curl: $(/usr/bin/curl --version | head -1 | cut -d' ' -f1-2) (/usr/bin/curl, downloads; every file checked by SHA-256)"
    echo "unzip: $(/usr/bin/unzip -v | head -1 | cut -d' ' -f1-2)"
    echo "tar: $(/usr/bin/tar --version | head -1)"
    echo "shells and text tools: /bin/bash $BASH_VERSION, /bin/sh, /usr/bin/awk, /usr/bin/sed (macOS $(sw_vers -productVersion))"
  } > "$W/logs/tools.txt"
}

# ---- stage: fetch (everything, before any of it runs) -------------------------------------------------
stage_fetch() {
  local name url sha what
  # build scripts and host tools
  fetch_git MPVKit "$(pin_field "$GIT_TOOLS" MPVKit 2)" "$(pin_field "$GIT_TOOLS" MPVKit 3)" "$W/src"
  fetch_git BuildShared "$(pin_field "$GIT_TOOLS" BuildShared 2)" "$(pin_field "$GIT_TOOLS" BuildShared 3)" "$W/BuildShared"
  fetch_git libplacebo-build "$(pin_field "$GIT_TOOLS" libplacebo-build 2)" "$(pin_field "$GIT_TOOLS" libplacebo-build 3)" "$W/libplacebo-build"
  fetch_git glslang "$(pin_field "$GIT_TOOLS" glslang 2)" "$(pin_field "$GIT_TOOLS" glslang 3)" "$W/tools/glslang-src"
  # SPIRV-Cross in the folder libplacebo-build reuses instead of cloning (BaseBuild.beforeBuild returns early)
  fetch_git SPIRV-Cross "$(pin_field "$GIT_TOOLS" SPIRV-Cross 2)" "$(pin_field "$GIT_TOOLS" SPIRV-Cross 3)" \
    "$W/libplacebo-build/dist/spirvcross-vulkan-sdk-1.4.309.0"
  [ -z "$(gitlinks SPIRV-Cross "$(pin_field "$GIT_TOOLS" SPIRV-Cross 3)")" ] || die "SPIRV-Cross has submodules"

  # libplacebo (MR 962 head) and its submodules, in the folder libplacebo-build reuses
  local lp_sha lp="$W/libplacebo-build/dist/libplacebo-rect_samplers_fix"
  lp_sha="$(pin_field "$GIT_BUILT" libplacebo 3)"
  fetch_git libplacebo "$(pin_field "$GIT_BUILT" libplacebo 2)" "$lp_sha" "$lp"
  gitlinks libplacebo "$lp_sha" > "$W/logs/libplacebo-gitlinks.txt"
  lines "$LIBPLACEBO_SUBMODULES" | awk -F'|' '{ print $1, $3 }' | LC_ALL=C sort > "$W/logs/libplacebo-gitlinks-want.txt"
  cmp -s "$W/logs/libplacebo-gitlinks.txt" "$W/logs/libplacebo-gitlinks-want.txt" || die "libplacebo submodules differ from pins.sh"
  while IFS='|' read -r path url sha; do
    rmdir "$lp/$path" 2>/dev/null || true
    fetch_git "libplacebo-sub-${path//\//-}" "$url" "$sha" "$lp/$path"
  done < <(lines "$LIBPLACEBO_SUBMODULES")

  # mpv and FFmpeg in the folders MPVKit's script reuses (base.swift beforeBuild returns early)
  fetch_git mpv "$(pin_field "$GIT_BUILT" mpv 2)" "$(pin_field "$GIT_BUILT" mpv 3)" "$W/src/dist/libmpv-master"
  [ -z "$(gitlinks mpv "$(pin_field "$GIT_BUILT" mpv 3)")" ] || die "mpv has submodules"
  fetch_git FFmpeg "$(pin_field "$GIT_BUILT" FFmpeg 2)" "$(pin_field "$GIT_BUILT" FFmpeg 3)" "$W/src/dist/FFmpeg-n9.1"
  [ -z "$(gitlinks FFmpeg "$(pin_field "$GIT_BUILT" FFmpeg 3)")" ] || die "FFmpeg has submodules"

  # prebuilt xcframeworks and the *-all.zip build inputs
  mkdir -p "$W/downloads/xcf"
  while IFS='|' read -r name url sha; do
    fetch_file "$url" "$sha" "$W/downloads/xcf/$name.xcframework.zip"
  done < <(lines "$PREBUILT_XCF")
  : > "$W/downloads/index.txt"
  local i=0 f
  while IFS='|' read -r url sha; do
    i=$((i + 1)); f="all-$i-$(basename "$url")"
    fetch_file "$url" "$sha" "$W/downloads/$f"
    echo "$url $f" >> "$W/downloads/index.txt"
  done < <(lines "$PREBUILT_ALL")

  # sources of the prebuilt LGPL/MPL components (packed, never run)
  while IFS='|' read -r name url sha what; do
    fetch_git "src-$name" "$url" "$sha" "$W/srcs/$name"
  done < <(lines "$GIT_SOURCE_ONLY")
  local gsha path
  gsha="$(pin_field "$GIT_SOURCE_ONLY" gnutls 3)"
  for path in $GNUTLS_SUBMODULES; do
    sha="$(gitlinks src-gnutls "$gsha" | awk -v p="$path" '$1 == p { print $2 }')"
    [ -n "$sha" ] || die "gnutls: no submodule $path"
    url="$(submodule_url src-gnutls "$gsha" "$path")"
    rmdir "$W/srcs/gnutls/$path" 2>/dev/null || true
    fetch_git "src-gnutls-${path//\//-}" "$url" "$sha" "$W/srcs/gnutls/$path"
    echo "gnutls $path $sha $url" >> "$W/logs/source-submodules.txt"
  done
  local bsha
  bsha="$(pin_field "$GIT_SOURCE_ONLY" libbluray 3)"
  while read -r path sha; do
    url="$(submodule_url src-libbluray "$bsha" "$path")"
    rmdir "$W/srcs/libbluray/$path" 2>/dev/null || true
    fetch_git "src-libbluray-${path//\//-}" "$url" "$sha" "$W/srcs/libbluray/$path"
    echo "libbluray $path $sha $url" >> "$W/logs/source-submodules.txt"
  done < <(gitlinks src-libbluray "$bsha")

  # GMP's official release, to compare with the mirror's tree (data only)
  fetch_file "${UPSTREAM_GMP%%|*}" "${UPSTREAM_GMP##*|}" "$W/downloads/upstream-gmp-6.2.1.tar.xz"

  # licence texts of the permissive components: blob-less fetch, then only the named files
  local files lic gd
  while IFS='|' read -r name url sha files lic; do
    gd="$W/git/lic-$name.git"
    rm -rf "$gd"; git init -q --bare "$gd"
    git -C "$gd" remote add origin "$url"
    git -C "$gd" fetch -q --depth 1 --no-tags --filter=blob:none origin "$sha" || die "fetch licence $name"
    [ "$(git -C "$gd" rev-parse --verify --quiet "FETCH_HEAD^{commit}")" = "$sha" ] || die "licence $name: wrong commit"
    mkdir -p "$W/licence/$name"
    for f in $files; do git -C "$gd" show "$sha:$f" > "$W/licence/$name/$(basename "$f")"; done
  done < <(lines "$GIT_LICENCE_ONLY")
}

# ---- stage: tools (host build tools, inside the work folder) --------------------------------------------
stage_tools() {
  /opt/homebrew/bin/uv venv -q --python "$PY312" "$W/tools/venv"
  # wheels only (uv: --only-binary :all:, which is its --no-build): no sdist's build backend runs (every pin has a hashed wheel for macOS arm64 or any platform)
  /opt/homebrew/bin/uv pip install -q --python "$W/tools/venv/bin/python" --require-hashes \
    --only-binary :all: -r "$REPO/patches/requirements-build-tools.txt"
  "$W/tools/venv/bin/cmake" -S "$W/tools/glslang-src" -B "$W/tools/glslang-build" -G Ninja \
    -DCMAKE_MAKE_PROGRAM=/opt/homebrew/bin/ninja -DCMAKE_BUILD_TYPE=Release -DENABLE_OPT=OFF \
    -DGLSLANG_TESTS=OFF -DBUILD_SHARED_LIBS=OFF -DCMAKE_INSTALL_PREFIX="$W/tools/glslang" \
    -DPython3_EXECUTABLE="$W/tools/venv/bin/python3" > "$W/logs/glslang.log" 2>&1
  grep -q "Found Python3: $W/tools/venv/bin/python3" "$W/logs/glslang.log" || die "glslang's CMake didn't use the venv's Python"
  "$W/tools/venv/bin/cmake" --build "$W/tools/glslang-build" >> "$W/logs/glslang.log" 2>&1
  "$W/tools/venv/bin/cmake" --install "$W/tools/glslang-build" >> "$W/logs/glslang.log" 2>&1
  local b="$W/tools/bin"
  ln -sf ../venv/bin/meson ../venv/bin/cmake "$b/"
  ln -sf ../venv/bin/python3 "$b/python3"; ln -sf ../venv/bin/python3 "$b/python"
  ln -sf ../glslang/bin/glslang ../glslang/bin/glslangValidator "$b/"
  ln -sf /usr/bin/git "$b/git"   # Xcode's git, ahead of any other git on the scripts' PATH
  cp "$REPO/patches/tools/brew" "$REPO/patches/tools/wget" "$REPO/patches/tools/pkg-config" "$b/"
  chmod +x "$b/brew" "$b/wget" "$b/pkg-config"
}

# ---- stage: patch (the build scripts, mpv, FFmpeg) ------------------------------------------------------
stage_patch() {
  (cd "$W/src" && git apply -p1 "$REPO/patches/MPVKit-buildscripts.diff")
  (cd "$W/BuildShared" && git apply -p1 "$REPO/patches/BuildShared.diff")
  (cd "$W/libplacebo-build" && git apply -p1 "$REPO/patches/libplacebo-build.diff")
  # mpv: MPVKit's patches 0001 (MoltenVK context) and 0002 (Swift build), then our version string
  local m="$W/src/dist/libmpv-master" p="$W/src/Sources/BuildScripts/patch/libmpv"
  (cd "$m" && git apply -p1 "$p/0001-player-add-moltenvk-context.patch" \
           && git apply -p1 "$p/0002-revert-build-static.patch" \
           && git apply -p1 "$REPO/patches/mpv-version.diff")
  # FFmpeg: the one source edit MPVKit's script makes before building (main.swift, BuildFFMPEG),
  # done here first so the source tarball is the source as built (the script's own edit is then a no-op)
  local vt="$W/src/dist/FFmpeg-n9.1/libavcodec/videotoolbox.c"
  cp "$vt" "$W/tmp/videotoolbox.c.orig"
  sed -i '' -e 's/kCVPixelBufferOpenGLESCompatibilityKey/kCVPixelBufferMetalCompatibilityKey/g' \
            -e 's/kCVPixelBufferIOSurfaceOpenGLTextureCompatibilityKey/kCVPixelBufferMetalCompatibilityKey/g' "$vt"
  (cd "$W/src/dist" && diff -u "../../tmp/videotoolbox.c.orig" "FFmpeg-n9.1/libavcodec/videotoolbox.c" \
     | sed -e '1s#^--- .*#--- a/libavcodec/videotoolbox.c#' -e '2s#^+++ .*#+++ b/libavcodec/videotoolbox.c#' \
     > "$W/tmp/ffmpeg-videotoolbox.diff") || true
  # the edit must have happened and be recorded (source-info/changes.diff shows this diff)
  [ "$(grep -c '^+.*kCVPixelBufferMetalCompatibilityKey' "$W/tmp/ffmpeg-videotoolbox.diff" || true)" = 2 ] \
    || die "FFmpeg's videotoolbox.c edit didn't apply as expected (see $W/tmp/ffmpeg-videotoolbox.diff)"
  # libbluray: MPVKit's libbluray-build patches, as its CI applied them
  local bp="$W/srcs/libbluray-build/Sources/BuildScripts/patch/libbluray" f
  for f in $(ls "$bp" | LC_ALL=C sort); do
    case "$f" in *.patch) (cd "$W/srcs/libbluray" && git apply -p1 "$bp/$f") ;; esac
  done
}

# ---- stage: source tarballs (before the build, so they are the sources exactly as built) ------------------
PYI() { "$W/tools/venv/bin/python3" -I "$@"; }
MPV_TAR=mpv-0.42.0-dev-gfada47d15-mmtvl
FFMPEG_TAR=ffmpeg-n9.1-mmtvl
LP_TAR=libplacebo-7.401.0-mr962
tar_jobs=()
tar_bg() {  # <dir> <prefix> <name>: packs in the background (xz is single-threaded; the tarballs are independent)
  PYI "$REPO/tools/mktar.py" "$1" "$2" "$DIST/$3.tar.xz" > "$W/logs/tar-$3.log" 2>&1 &
  tar_jobs+=("$!:$3")
}
tar_wait() {
  local j ok=1
  for j in "${tar_jobs[@]}"; do wait "${j%%:*}" || { echo "tarball ${j#*:} failed"; cat "$W/logs/tar-${j#*:}.log"; ok=0; }; done
  tar_jobs=()
  [ "$ok" = 1 ] || die "source tarballs failed"
}
stage_sources() {
  rm -rf "$DIST"; mkdir -p "$DIST"
  # GMP: the mirror's tree against the official release. The one known difference is a trailing blank
  # line in .gdbinit (a debugger settings file, not built); anything else stops the build.
  rm -rf "$W/tmp/gmp-upstream"; mkdir -p "$W/tmp/gmp-upstream"
  tar -x -f "$W/downloads/upstream-gmp-6.2.1.tar.xz" -C "$W/tmp/gmp-upstream"
  diff -rq "$W/tmp/gmp-upstream/gmp-6.2.1" "$W/srcs/gmp" | sed "s#$W/##g" > "$W/logs/gmp-vs-upstream.txt" || true
  if grep -v '^Files tmp/gmp-upstream/gmp-6.2.1/.gdbinit and srcs/gmp/.gdbinit differ$' "$W/logs/gmp-vs-upstream.txt" | grep -q .; then
    cat "$W/logs/gmp-vs-upstream.txt"; die "GMP's mirror differs from the official gmp-6.2.1 release"
  fi
  rm -rf "$W/tmp/gmp-upstream"
  # the build scripts as used (patched), and MPVKit's CI scripts that made the prebuilt LGPL parts
  local bs="$W/tmp/build-scripts" f
  rm -rf "$bs"; mkdir -p "$bs"
  cp -R "$W/src" "$bs/MPVKit"; rm -rf "$bs/MPVKit/dist"
  cp -R "$W/BuildShared" "$bs/BuildShared"
  cp -R "$W/libplacebo-build" "$bs/libplacebo-build"; rm -rf "$bs/libplacebo-build/dist"
  for f in gnutls-build libbluray-build libass-build libuchardet-build; do cp -R "$W/srcs/$f" "$bs/$f"; done
  tar_bg "$W/src/dist/libmpv-master" "$MPV_TAR" "$MPV_TAR"
  tar_bg "$W/src/dist/FFmpeg-n9.1" "$FFMPEG_TAR" "$FFMPEG_TAR"
  tar_bg "$W/libplacebo-build/dist/libplacebo-rect_samplers_fix" "$LP_TAR" "$LP_TAR"
  tar_bg "$W/srcs/gnutls" gnutls-3.8.11 gnutls-3.8.11
  tar_bg "$W/srcs/nettle" nettle-3.10 nettle-3.10
  tar_bg "$W/srcs/gmp" gmp-6.2.1 gmp-6.2.1
  tar_bg "$W/srcs/libbluray" libbluray-1.4.0-mpvkit libbluray-1.4.0-mpvkit
  tar_bg "$W/srcs/fribidi" fribidi-1.0.16 fribidi-1.0.16
  tar_bg "$W/srcs/uchardet" uchardet-0.0.8 uchardet-0.0.8
  tar_bg "$bs" build-scripts build-scripts
  tar_wait
  rm -rf "$bs"
}

# ---- stage: libplacebo ------------------------------------------------------------------------------------
export MPVKB_TOOLS_BIN="$W/tools/bin"
export PATH="$W/tools/bin:/usr/bin:/bin:/usr/sbin:/sbin"
stage_libplacebo() {
  [ "$(command -v pkg-config)" = "$W/tools/bin/pkg-config" ] || die "pkg-config stand-in not first on PATH"
  (cd "$W/libplacebo-build" && swift run --build-path ./.build --package-path Sources/BuildScripts build \
     platform=macos version=7.401.0-mr962) > "$W/logs/libplacebo-build.log" 2>&1 \
     || { tail -40 "$W/logs/libplacebo-build.log"; die "libplacebo build failed (logs/libplacebo-build.log)"; }
  grep -q 'clone --recursive' "$W/logs/libplacebo-build.log" && die "libplacebo-build cloned something"
  grep -q "Found pkg-config: YES ($W/tools/bin/pkg-config)" "$W/libplacebo-build/dist/libplacebo-rect_samplers_fix.log" \
    || die "libplacebo's meson didn't use the pkg-config stand-in"
  # hand the result to MPVKit's script (its ZipBaseBuild finds the folder and skips the download)
  local d="$W/src/dist/libplacebo-7.401.0-mr962"
  mkdir -p "$d"
  cp "$W/libplacebo-build/dist/release/libplacebo-all.zip" "$d/libplacebo.zip"
  (cd "$d" && /usr/bin/unzip -q -o libplacebo.zip)
}

# ---- stage: FFmpeg and mpv -------------------------------------------------------------------------------
stage_mpv() {
  (cd "$W/src" && swift run --build-path ./.build --package-path Sources/BuildScripts build \
     platform=macos "version=$RELEASE_TAG") > "$W/logs/mpvkit-build.log" 2>&1 \
     || { tail -40 "$W/logs/mpvkit-build.log"; die "FFmpeg/mpv build failed (logs/mpvkit-build.log)"; }
  grep -q 'clone --recursive' "$W/logs/mpvkit-build.log" && die "MPVKit's script cloned something"
  grep -q "^Program git found: YES ($W/tools/bin/git)" "$W/src/dist/libmpv/macos/scratch/arm64/meson-logs/meson-log.txt" \
    || die "mpv's meson didn't use the pinned git stand-in"
  if grep -q REFUSED "$W/logs/wget-requests.log" 2>/dev/null; then die "a download outside pins.sh was asked for"; fi
  if [ -s "$W/logs/brew-blocked.log" ]; then echo "note: brew was asked for: $(sort -u "$W/logs/brew-blocked.log" | tr '\n' ';')"; fi
}

# ---- stage: frameworks (thin, strip, one canonical xcframework each, deterministic zips) -----------------
BUILT_XCF="Libmpv Libavcodec Libavdevice Libavfilter Libavformat Libavutil Libswresample Libswscale"
ALL_XCF=""
make_xcf() {  # <name> <source xcframework dir>
  local name="$1" src="$2" slice fw bin
  slice="$(cd "$src" && ls -d macos-* | head -1)"
  [ -n "$slice" ] || die "$name: no macOS slice"
  [ "$(cd "$src" && ls -d macos-* | wc -l | tr -d ' ')" = 1 ] || die "$name: more than one macOS slice"
  rm -rf "$W/stage/$name"; mkdir -p "$W/stage/$name"
  local create
  if [ -d "$src/$slice/$name.framework" ]; then
    fw="$W/stage/$name/$name.framework"
    cp -RP "$src/$slice/$name.framework" "$fw"
    find "$fw" -name '.DS_Store' -delete
    bin="$fw/$name"
    [ -L "$bin" ] && bin="$fw/$(readlink "$bin")"
    [ -L "$bin" ] && die "$name: binary is a link to a link"
    create=(-framework "$fw")
  else
    # a library xcframework (MoltenVK): one static library, headers if the slice has them
    local libs
    libs="$(cd "$src/$slice" && ls *.a 2>/dev/null)"
    [ "$(printf '%s\n' "$libs" | grep -c .)" = 1 ] || die "$name: expected one framework or one .a in $slice"
    cp -RP "$src/$slice/." "$W/stage/$name/"
    find "$W/stage/$name" -name '.DS_Store' -delete
    bin="$W/stage/$name/$libs"
    create=(-library "$bin")
    [ -d "$W/stage/$name/Headers" ] && create+=(-headers "$W/stage/$name/Headers")
  fi
  case "$(lipo -archs "$bin")" in
    arm64) ;;
    *arm64*) lipo -thin arm64 "$bin" -output "$bin.thin" && mv "$bin.thin" "$bin" ;;
    *) die "$name: no arm64 code" ;;
  esac
  # strip -S, unless it changes a linker-visible name: Xcode 27's strip cuts the ".llvm.<hash>" suffix off
  # Rust's private-external symbols (MPVKit's prebuilt Libdovi), so distinct functions end up with one
  # name and the archive no longer links (v0.43.0-dev.1). Such an archive ships thinned but not stripped.
  PYI "$REPO/tools/symcheck.py" names "$bin" > "$W/logs/names-$name-before.txt"
  cp "$bin" "$W/tmp/strip-$name"
  strip -S "$W/tmp/strip-$name" 2>"$W/logs/strip-$name.log" || { cat "$W/logs/strip-$name.log"; die "strip $name"; }
  PYI "$REPO/tools/symcheck.py" names "$W/tmp/strip-$name" > "$W/logs/names-$name-after.txt"
  if cmp -s "$W/logs/names-$name-before.txt" "$W/logs/names-$name-after.txt"; then
    mv "$W/tmp/strip-$name" "$bin"
  else
    rm -f "$W/tmp/strip-$name"
    echo "$name $(comm -3 "$W/logs/names-$name-before.txt" "$W/logs/names-$name-after.txt" | wc -l | tr -d ' ')" >> "$W/logs/not-stripped.txt"
    log "$name: not stripped (strip -S would change its linker-visible symbol names)"
  fi
  # no archive may define one non-weak external or private-external name in two members
  PYI "$REPO/tools/symcheck.py" dups "$bin" > "$W/logs/dups-$name.txt" \
    || { head -5 "$W/logs/dups-$name.txt"; die "$name defines the same symbol in two members"; }
  [ "$(lipo -archs "$bin")" = arm64 ] || die "$name: not arm64 only after thinning"
  rm -rf "$W/out/$name.xcframework"
  xcodebuild -create-xcframework "${create[@]}" -output "$W/out/$name.xcframework" > "$W/logs/xcf-$name.log" 2>&1 \
    || { cat "$W/logs/xcf-$name.log"; die "create-xcframework $name"; }
  ALL_XCF="$ALL_XCF $name"
}
unzip_make_xcf() {  # <name> <zip>
  rm -rf "$W/tmp/unzip/$1"; mkdir -p "$W/tmp/unzip/$1"
  (cd "$W/tmp/unzip/$1" && /usr/bin/unzip -q "$2")
  [ -d "$W/tmp/unzip/$1/$1.xcframework" ] || die "$2 holds no $1.xcframework"
  make_xcf "$1" "$W/tmp/unzip/$1/$1.xcframework"
}
stage_frameworks() {
  rm -rf "$W/stage" "$W/out"; mkdir -p "$W/stage" "$W/out" "$W/tmp/unzip"
  : > "$W/logs/not-stripped.txt"
  local name url sha
  # The scripts keep only their last xcframework unzipped (createXCFramework clears the folder), so
  # each one is taken from the zip the script made of it.
  for name in $BUILT_XCF; do unzip_make_xcf "$name" "$W/src/dist/release/$name.xcframework.zip"; done
  unzip_make_xcf Libplacebo "$W/libplacebo-build/dist/release/Libplacebo.xcframework.zip"
  while IFS='|' read -r name url sha; do
    unzip_make_xcf "$name" "$W/downloads/xcf/$name.xcframework.zip"
  done < <(lines "$PREBUILT_XCF")
  local n
  n="$(ls -d "$W"/out/*.xcframework | wc -l | tr -d ' ')"
  [ "$n" = 29 ] || die "expected 29 xcframeworks, have $n"
  mkdir -p "$DIST"
  rm -f "$DIST"/*.xcframework.zip
  for x in "$W"/out/*.xcframework; do
    PYI "$REPO/tools/mkzip.py" "$x" "$DIST/$(basename "$x").zip"
  done
}

# ---- stage: publish (Package.swift, SHA256SUMS, source-info/, LICENSES/, BUILD-INFO.md) -----------------------
sha_of() { shasum -a 256 "$1" | cut -d' ' -f1; }
stage_publish() {
  # SHA256SUMS: every release asset
  (cd "$DIST" && ls | LC_ALL=C sort | while read -r f; do printf '%s  %s\n' "$(sha_of "$f")" "$f"; done) > "$REPO/SHA256SUMS"

  # Package.swift
  local targets="" name
  for name in $(cd "$W/out" && ls -d *.xcframework | sed 's/\.xcframework$//' | LC_ALL=C sort); do
    targets="$targets        .binaryTarget(
            name: \"$name\",
            url: \"$RELEASE_URL_BASE/$name.xcframework.zip\",
            checksum: \"$(sha_of "$DIST/$name.xcframework.zip")\"
        ),
"
  done
  printf '%s' "$targets" > "$W/tmp/binary-targets.txt"
  sed -e "s#@RELEASE_TAG@#$RELEASE_TAG#" "$REPO/tools/Package.swift.in" | awk -v f="$W/tmp/binary-targets.txt" '
    $0 == "        // @BINARY_TARGETS@" { while ((getline l < f) > 0) print l; next } { print }' > "$REPO/Package.swift"

  # source-info/: the changes to each built component and the configure lines
  mkdir -p "$REPO/source-info"
  local p="$W/src/Sources/BuildScripts/patch/libmpv"
  {
    echo "# changes.diff: every change to upstream source in the $RELEASE_TAG binaries of mmtvl-mpv."
    echo "# Each section names the component, its upstream commit, and the patch as applied (git apply -p1)."
    echo
    echo "#### mpv $(pin_field "$GIT_BUILT" mpv 3): MPVKit patch 0001-player-add-moltenvk-context.patch"
    cat "$p/0001-player-add-moltenvk-context.patch"
    echo; echo "#### mpv: MPVKit patch 0002-revert-build-static.patch"
    cat "$p/0002-revert-build-static.patch"
    echo; echo "#### mpv: mmtvl-mpv version string (patches/mpv-version.diff)"
    cat "$REPO/patches/mpv-version.diff"
    echo; echo "#### FFmpeg n9.1 $(pin_field "$GIT_BUILT" FFmpeg 3): the edit MPVKit's build script makes (BuildFFMPEG, main.swift)"
    cat "$W/tmp/ffmpeg-videotoolbox.diff"
    echo; echo "#### libplacebo: master bfdb8dec5 plus merge request 962 (commit 40abacda59419ceeb237e37e12806c1f441ec16f)"
    cat "$REPO/patches/libplacebo-MR962-1-40abacda.patch"
    echo; echo "#### libplacebo: merge request 962 (commit 172aff8282f33867aeceb49ba7c68945566210b4, the source built)"
    cat "$REPO/patches/libplacebo-MR962-2-172aff82.patch"
    local bp="$W/srcs/libbluray-build/Sources/BuildScripts/patch/libbluray" f
    for f in $(ls "$bp" | LC_ALL=C sort); do
      echo; echo "#### libbluray 1.4.0 (prebuilt by MPVKit's CI): libbluray-build patch $f"
      cat "$bp/$f"
    done
  } > "$REPO/source-info/changes.diff"

  local cfg="$W/src/dist/FFmpeg/macos/scratch/arm64/config.h"
  [ -f "$cfg" ] || die "no FFmpeg config.h at $cfg"
  local ff_conf ff_lic
  ff_conf="$(sed -n 's/^#define FFMPEG_CONFIGURATION "\(.*\)"$/\1/p' "$cfg")"
  ff_lic="$(sed -n 's/^#define FFMPEG_LICENSE "\(.*\)"$/\1/p' "$cfg")"
  [ -n "$ff_conf" ] && [ -n "$ff_lic" ] || die "FFmpeg configuration not found"
  {
    echo "# The configure lines of the components built here (work folder: $W, shown as is)."
    echo
    echo "## FFmpeg n9.1 (FFMPEG_CONFIGURATION; licence: $ff_lic)"
    echo "./configure $ff_conf"
    echo
    echo "## mpv (meson setup, from the build log)"
    grep -m1 '/meson setup ' "$W/src/dist/libmpv-master.log" | sed 's/ environment: \[.*$//'
    echo
    echo "## libplacebo (meson setup, from the build log)"
    grep -m1 '/meson setup ' "$W/libplacebo-build/dist/libplacebo-rect_samplers_fix.log" | sed 's/ environment: \[.*$//'
    echo
    echo "## mpv's meson cross file"
    cat "$W/src/dist/libmpv/macos/scratch/arm64/crossFile.meson"
    echo
    echo
    echo "## Environment build.sh sets"
    echo "MPVKB_EXTRA_CFLAGS=$MPVKB_EXTRA_CFLAGS"
    echo "MPVKB_EXTRA_SWIFTFLAGS=$MPVKB_EXTRA_SWIFTFLAGS"
    echo "MPVKB_NO_FFPLAY=1 MPVKB_NO_CURL=1 MPVKB_NO_BUILD_DATE=1 ZERO_AR_DATE=1"
  } > "$REPO/source-info/configure-lines.txt"

  # LICENSES/
  rm -rf "$REPO/LICENSES"; mkdir -p "$REPO/LICENSES"
  local L="$REPO/LICENSES"
  cp "$W/src/dist/libmpv-master/LICENSE.LGPL" "$L/mpv-LICENSE.LGPL"
  cp "$W/src/dist/libmpv-master/Copyright" "$L/mpv-Copyright"
  cp "$W/src/dist/FFmpeg-n9.1/LICENSE.md" "$L/FFmpeg-LICENSE.md"
  cp "$W/src/dist/FFmpeg-n9.1/COPYING.LGPLv3" "$L/FFmpeg-COPYING.LGPLv3"
  cp "$W/src/dist/FFmpeg-n9.1/COPYING.GPLv3" "$L/FFmpeg-COPYING.GPLv3"   # LGPLv3 incorporates GPLv3's terms
  cp "$W/libplacebo-build/dist/libplacebo-rect_samplers_fix/LICENSE" "$L/libplacebo-LICENSE"
  cp "$W/srcs/gnutls/COPYING.LESSERv2" "$L/gnutls-COPYING.LESSERv2"
  cp "$W/srcs/nettle/COPYING.LESSERv3" "$L/nettle-COPYING.LESSERv3"
  cp "$W/srcs/nettle/COPYINGv3" "$L/nettle-COPYINGv3"
  cp "$W/srcs/gmp/COPYING.LESSERv3" "$L/gmp-COPYING.LESSERv3"
  cp "$W/srcs/gmp/COPYINGv3" "$L/gmp-COPYINGv3"
  cp "$W/srcs/libbluray/COPYING" "$L/libbluray-COPYING"
  cp "$W/srcs/libbluray/contrib/libudfread/COPYING" "$L/libudfread-COPYING"
  cp "$W/srcs/fribidi/COPYING" "$L/fribidi-COPYING"
  cp "$W/srcs/uchardet/COPYING" "$L/uchardet-COPYING"
  cp "$W/src/LICENSE" "$L/MPVKit-LICENSE"
  cp "$W/libplacebo-build/dist/spirvcross-vulkan-sdk-1.4.309.0/LICENSE" "$L/SPIRV-Cross-LICENSE"
  cp "$W/tools/glslang-src/LICENSE.txt" "$L/glslang-LICENSE.txt"
  local d f
  for d in "$W"/licence/*; do
    for f in "$d"/*; do cp "$f" "$L/$(basename "$d")-$(basename "$f")"; done
  done

  write_build_info "$ff_lic"
}

write_build_info() {
  local ff_lic="$1" B="$REPO/BUILD-INFO.md" name url sha what files lic
  {
    echo "# BUILD-INFO: mmtvl-mpv $RELEASE_TAG"
    echo
    echo "Generated by build.sh; do not edit. macOS arm64 only, static libraries, LGPL only."
    echo
    echo "**v0.43.0-dev.1 is superseded and doesn't link:** its Libdovi, stripped with \`strip -S\`,"
    echo "defines 9 symbols in two members each (\`ld: 9 duplicate symbols\`). Don't use dev.1."
    echo
    echo "Build: $(cat "$W/.build-mode") (inputs stamp \`$(cat "$W/.inputs-stamp")\`). Only a clean build is publishable; check.sh refuses any other."
    echo
    echo "Modified components (every change is in \`source-info/changes.diff\`): **mpv** (MPVKit patches 0001"
    echo "MoltenVK context and 0002 Swift build, and the version string), **FFmpeg** (MPVKit's videotoolbox.c"
    echo "edit), **libplacebo** (master plus merge request 962), **libbluray** (MPVKit's libbluray-build patches"
    echo "0001 and 0002, applied by MPVKit's CI). Every other component is its upstream tag as named below."
    echo
    echo "## Built from source here"
    echo
    echo "| Component | Commit | Source | What |"
    echo "|---|---|---|---|"
    while IFS='|' read -r name url sha what; do echo "| $name | \`$sha\` | $url | $what |"; done < <(lines "$GIT_BUILT")
    echo
    echo "libplacebo's submodules (as its tree records them):"
    echo
    while IFS='|' read -r name url sha; do echo "- \`$name\` $url \`$sha\`"; done < <(lines "$LIBPLACEBO_SUBMODULES")
    echo
    echo "## Build scripts and host tools (run, never shipped)"
    echo
    echo "| Name | Commit | Source | What |"
    echo "|---|---|---|---|"
    while IFS='|' read -r name url sha what; do echo "| $name | \`$sha\` | $url | $what |"; done < <(lines "$GIT_TOOLS")
    echo
    echo "PyPI tools, hash-pinned: \`patches/requirements-build-tools.txt\`."
    echo
    echo "## Prebuilt by MPVKit's CI, shipped here thinned to macOS arm64 and \`strip -S\`'d (but see below)"
    echo
    if [ -s "$W/logs/not-stripped.txt" ]; then
      echo "**Not stripped:** $(awk '{ printf "%s%s (strip -S would change %s linker-visible names)", (NR > 1 ? ", " : ""), $1, $2 }' "$W/logs/not-stripped.txt")."
      echo "Xcode's \`strip -S\` cuts the \`.llvm.<hash>\` suffix off Rust's private-external symbols, so distinct"
      echo "functions end up with one name and the archive no longer links (v0.43.0-dev.1 shipped Libdovi that"
      echo "way). build.sh compares every archive's defined external and private-external names before and after"
      echo "the strip and keeps the unstripped archive when any changes; no archive defines a name in two members."
      echo
    fi
    echo "**Not rebuilt or verified here.** These 20 binaries, the TLS stack (GnuTLS, Nettle, GMP, OpenSSL)"
    echo "among them, are MPVKit's CI builds, pinned by the SHA-256 in MPVKit's own Package.swift at d919424."
    echo "The \`*-all.zip\` build inputs below are pinned by the hash of the copy first downloaded (trust on"
    echo "first use; on 2026-12-05 each matched GitHub's own asset digest). The sources published for them are"
    echo "the tags MPVKit's CI scripts name; that those tags are what built the binaries is not verified."
    echo "GMP's source comes from the GitHub mirror MPVKit's CI used; build.sh compares it with the official"
    echo "gmp-6.2.1 release (gmplib.org, pinned by its SHA-256; the same file on ftp.gnu.org has the same hash): $(grep -c . "$W/logs/gmp-vs-upstream.txt") file differs"
    echo "(\`.gdbinit\`, a debugger settings file that isn't built: one trailing blank line); everything else is identical."
    echo
    echo "| xcframework | Downloaded from | SHA-256 of the download |"
    echo "|---|---|---|"
    while IFS='|' read -r name url sha; do echo "| $name | $url | \`$sha\` |"; done < <(lines "$PREBUILT_XCF")
    echo
    echo "Build inputs (headers and static libraries the build links against), checked by SHA-256:"
    echo
    while IFS='|' read -r url sha; do echo "- $url \`$sha\`"; done < <(lines "$PREBUILT_ALL")
    echo
    echo "## Sources published for the prebuilt LGPL and MPL components"
    echo
    echo "| Name | Commit | Source | What |"
    echo "|---|---|---|---|"
    while IFS='|' read -r name url sha what; do echo "| $name | \`$sha\` | $url | $what |"; done < <(lines "$GIT_SOURCE_ONLY")
    echo
    echo "Submodules packed with them (the commits their trees record):"
    echo
    sed 's/^/- /' "$W/logs/source-submodules.txt"
    echo
    echo "## Known issues in pinned components"
    echo
    echo "- GMP 6.2.1 has CVE-2021-43618 (\`mpz_inp_raw\` overflow on crafted input, fixed in GMP 6.2.1's later"
    echo "  patch and 6.3.0). Whether Nettle or GnuTLS reach \`mpz_inp_raw\` in this build is unverified."
    echo "- The GnuTLS source tarball holds symbolic links \`devel/perlasm/*.pl\` into the \`devel/openssl\`"
    echo "  submodule, which is not packed (they dangle). They only regenerate GnuTLS's assembly files,"
    echo "  which ship pre-generated in \`lib/accelerated/\`; no build of this library uses them."
    echo
    echo "## Licences"
    echo
    echo "| Component | Licence | Text in LICENSES/ |"
    echo "|---|---|---|"
    echo "| mpv (modified, see source-info/changes.diff) | LGPL-2.1-or-later (built with \`-Dgpl=false\`) | mpv-LICENSE.LGPL, mpv-Copyright |"
    echo "| FFmpeg (modified, see source-info/changes.diff) | $ff_lic (FFMPEG_LICENSE; \`--enable-version3\`, no \`--enable-gpl\`, no \`--enable-nonfree\`) | FFmpeg-* |"
    echo "| libplacebo (modified, see source-info/changes.diff) | LGPL-2.1-or-later | libplacebo-LICENSE |"
    echo "| GnuTLS | LGPL-2.1-or-later | gnutls-COPYING.LESSERv2 |"
    echo "| Nettle (nettle, hogweed) | LGPL-3.0-or-later (or GPL-2.0-or-later) | nettle-* |"
    echo "| GMP | LGPL-3.0-or-later (or GPL-2.0-or-later) | gmp-* |"
    echo "| libbluray (modified, see source-info/changes.diff) | LGPL-2.1-or-later | libbluray-COPYING |"
    echo "| libudfread (libbluray's submodule, in Libbluray) | LGPL-2.1-or-later | libudfread-COPYING |"
    echo "| GNU FriBidi | LGPL-2.1-or-later | fribidi-COPYING |"
    echo "| uchardet | MPL-1.1 (or GPL-2.0-or-later or LGPL-2.1-or-later) | uchardet-COPYING |"
    while IFS='|' read -r name url sha files lic; do echo "| $name | $lic | $name-* |"; done < <(lines "$GIT_LICENCE_ONLY")
    echo "| SPIRV-Cross (in MoltenVK and the libplacebo build) | Apache-2.0 | SPIRV-Cross-LICENSE |"
    echo "| glslang (in shaderc; host tool) | BSD-3-Clause and others | glslang-LICENSE.txt |"
    echo "| MPVKit build scripts | see file | MPVKit-LICENSE |"
    echo
    echo "## Host tools (every program the build ran, with its version)"
    echo
    echo "Pinned: the build scripts and glslang (commits above), meson, cmake, jinja2 and markupsafe (hash-pinned"
    echo "wheels in a venv). Not pinned, recorded here: Xcode and the macOS tools, and Homebrew's uv, ninja,"
    echo "pkgconf (behind \`patches/tools/pkg-config\`, which drops Homebrew's own .pc folders) and Python 3.12"
    echo "(the venv's interpreter, also the Python glslang's CMake and the meson builds use)."
    echo
    echo '```'
    cat "$W/logs/tools.txt"
    echo "meson: $("$W/tools/venv/bin/meson" --version) (venv)"
    echo "cmake: $("$W/tools/venv/bin/cmake" --version | head -1) (venv)"
    echo "glslang: $("$W/tools/bin/glslang" --version | head -1) (built here)"
    echo "venv python: $("$W/tools/venv/bin/python3" --version)"
    echo '```'
    echo
    echo "Programs meson found (mpv, libplacebo) and glslang's CMake found:"
    echo
    echo '```'
    { grep -h -E '^Program .* found: YES' "$W/src/dist/libmpv/macos/scratch/arm64/meson-logs/meson-log.txt" \
        "$W"/libplacebo-build/dist/libplacebo/macos/scratch/arm64/meson-logs/meson-log.txt 2>/dev/null \
        | grep -v '/TOOLS/' | sed -E 's/ \(overridden\)//' ; grep -h -E '^-- Found (Python3|Git)' "$W/logs/glslang.log"; } | LC_ALL=C sort -u
    echo '```'
    echo
    echo "## Release assets (dist/)"
    echo
    echo '```'
    cat "$REPO/SHA256SUMS"
    echo '```'
  } > "$B"
}

main() {
  run_stage preflight
  run_stage fetch
  run_stage tools
  run_stage patch
  run_stage sources
  run_stage libplacebo
  run_stage mpv
  run_stage frameworks
  run_stage publish
  log "build.sh: done. $(ls "$DIST"/*.xcframework.zip | wc -l | tr -d ' ') xcframework zips in dist/"
}
main; exit $?

#!/bin/bash
# render-test.sh: links the MPVKit product from dist/'s zips (before they are published) and runs
# RenderTest, which creates an OpenGL render context with "gpu-next" and with "gpu".
#
# It copies this repository's Package.swift with each binaryTarget(url:checksum:) turned into
# binaryTarget(path:) pointing at the zip in dist/, so the manifest's targets, products and linker
# settings are the ones published. Needs a logged-in session (OpenGL). Work folder:
# /private/tmp/mmtvl-mpv-build/render-test (render-test-force-<group> with --force-load).
#
#   --force-load <a|b|c>  link with -force_load for a group of archives, so every member of each is
#                linked in (duplicate symbols, a member's missing dependency), as an app that pulls
#                more of the library than RenderTest would. test/link-test.sh runs all three groups,
#                which together force-load all 29: "b" is Libavcodec and gnutls, "c" is Libavfilter,
#                "a" is the other 26. One link can't force-load all 29 (-all_load): upstream, some
#                archives carry the same code under the same names, and a normal link takes one copy:
#                Libavcodec's and Libavfilter's vulkan.o are libavutil/vulkan.c compiled again (FFmpeg's
#                libavcodec/vulkan.c and libavfilter/vulkan.c include it), and gnutls carries OpenSSL's
#                CRYPTOGAMS AArch64 assembly (aes_v8_*, gcm_*_v8, sha*_block_data_order) that
#                Libcrypto also has. The groups keep each copy apart from its twin.
#   --dist <dir> test another dist/ folder (default: this repository's), e.g. a published release's
#                assets; --package <file> its Package.swift.
set -euo pipefail
export LC_ALL=C
REPO="$(cd "$(dirname "$0")/.." && pwd -P)"
GROUP=""; DISTDIR="$REPO/dist"; PKG="$REPO/Package.swift"
while [ $# -gt 0 ]; do
  case "$1" in
    --force-load) GROUP="$2"; shift; case "$GROUP" in a|b|c) ;; *) echo "--force-load a, b or c" >&2; exit 2 ;; esac ;;
    --dist) DISTDIR="$2"; shift ;;
    --package) PKG="$2"; shift ;;
    *) echo "usage: $0 [--force-load a|b|c] [--dist <dir>] [--package <Package.swift>]" >&2; exit 2 ;;
  esac
  shift
done
T=/private/tmp/mmtvl-mpv-build/render-test
GROUP_B="Libavcodec gnutls"; GROUP_C="Libavfilter"
[ -n "$GROUP" ] && T="$T-force-$GROUP"
TAG=render-test; [ -n "$GROUP" ] && TAG="render-test (-force_load group $GROUP)"
rm -rf "$T"; mkdir -p "$T/mmtvl-mpv/zips" "$T/app/Sources/RenderTest"
cp -R "$REPO/Sources" "$T/mmtvl-mpv/Sources"
for z in "$DISTDIR"/*.xcframework.zip; do cp -c "$z" "$T/mmtvl-mpv/zips/" 2>/dev/null || cp "$z" "$T/mmtvl-mpv/zips/"; done
python3 -I - "$PKG" "$T/mmtvl-mpv/Package.swift" <<'EOF'
import re, sys
s = open(sys.argv[1]).read()
s, n = re.subn(r'\.binaryTarget\(\s*name:\s*"([^"]+)",\s*url:\s*"[^"]+",\s*checksum:\s*"[0-9a-f]{64}"\s*\)',
               lambda m: f'.binaryTarget(name: "{m.group(1)}", path: "zips/{m.group(1)}.xcframework.zip")', s)
if n != 29:
    sys.exit(f"render-test: expected 29 binary targets, rewrote {n}")
open(sys.argv[2], "w").write(s)
EOF
cp "$REPO/test/RenderTest/main.swift" "$T/app/Sources/RenderTest/main.swift"
write_app() {  # <extra linker flags, as Swift string literals separated by ", "; may be empty>
  local LINK='linkerSettings: [.linkedFramework("OpenGL")]'
  [ -n "$1" ] && LINK="linkerSettings: [.linkedFramework(\"OpenGL\"), .unsafeFlags([$1])]"
  cat > "$T/app/Package.swift" <<EOF
// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "RenderTest",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../mmtvl-mpv")],
    targets: [
        .executableTarget(
            name: "RenderTest",
            dependencies: [.product(name: "MPVKit", package: "mmtvl-mpv")],
            swiftSettings: [.unsafeFlags(["-Xcc", "-DGL_SILENCE_DEPRECATION"])],
            $LINK
        ),
    ]
)
EOF
}
write_app ""
cd "$T/app"
st=0
swift build -c release --arch arm64 > "$T/build.log" 2>&1 || st=$?
if [ "$st" = 0 ] && [ -n "$GROUP" ]; then
  # the archives SwiftPM unpacked, force-loaded by path
  flags="" n=0
  for z in "$T"/mmtvl-mpv/zips/*.xcframework.zip; do
    name="$(basename "$z" .xcframework.zip)"
    g=a
    case " $GROUP_B " in *" $name "*) g=b ;; esac
    case " $GROUP_C " in *" $name "*) g=c ;; esac
    [ "$g" = "$GROUP" ] || continue
    a="$(find "$T/app/.build/artifacts" -path "*/$name.xcframework/macos-arm64/*" \( -path "*/$name.framework/Versions/A/$name" -o -name "lib*.a" \) -type f | head -1)"
    [ -n "$a" ] || { echo "$TAG: FAIL: no unpacked archive for $name"; exit 1; }
    flags="$flags${flags:+, }\"-Xlinker\", \"-force_load\", \"-Xlinker\", \"$a\""
    n=$((n + 1))
  done
  echo "$TAG: force-loading $n archives"
  write_app "$flags"
  swift build -c release --arch arm64 > "$T/build.log" 2>&1 || st=$?
fi
if [ "$st" != 0 ]; then
  echo "$TAG: FAIL: the link failed (exit $st); the linker's errors:"
  grep -E 'error|duplicate symbol|Undefined symbols|^ld: |^ +_' "$T/build.log" | head -40 | sed 's/^/  /'
  exit 1
fi
tail -2 "$T/build.log"
bin="$(swift build -c release --arch arm64 --show-bin-path)/RenderTest"
echo "$TAG: linked $(basename "$bin"); dynamic libraries:"
otool -L "$bin" | tail -n +2 | awk '{ print "  " $1 }'
if otool -L "$bin" | tail -n +2 | awk '{ print $1 }' | grep -vE '^(/System/Library/|/usr/lib/)' | grep -q .; then
  echo "render-test: FAIL: links a library outside /System/Library and /usr/lib"; exit 1
fi
"$bin"

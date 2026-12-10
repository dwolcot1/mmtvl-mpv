#!/bin/bash
# render-test.sh: links the MPVKit product from dist/'s zips (before they are published) and runs
# RenderTest, which creates an OpenGL render context with "gpu-next" and with "gpu".
#
# It copies this repository's Package.swift with each binaryTarget(url:checksum:) turned into
# binaryTarget(path:) pointing at the zip in dist/, so the manifest's targets, products and linker
# settings are the ones published. Needs a logged-in session (OpenGL). Work folder:
# /private/tmp/mmtvl-mpv-build/render-test.
set -euo pipefail
export LC_ALL=C
REPO="$(cd "$(dirname "$0")/.." && pwd -P)"
T=/private/tmp/mmtvl-mpv-build/render-test
rm -rf "$T"; mkdir -p "$T/mmtvl-mpv/zips" "$T/app/Sources/RenderTest"
cp -R "$REPO/Sources" "$T/mmtvl-mpv/Sources"
for z in "$REPO"/dist/*.xcframework.zip; do cp -c "$z" "$T/mmtvl-mpv/zips/" 2>/dev/null || cp "$z" "$T/mmtvl-mpv/zips/"; done
python3 -I - "$REPO/Package.swift" "$T/mmtvl-mpv/Package.swift" <<'EOF'
import re, sys
s = open(sys.argv[1]).read()
s, n = re.subn(r'\.binaryTarget\(\s*name:\s*"([^"]+)",\s*url:\s*"[^"]+",\s*checksum:\s*"[0-9a-f]{64}"\s*\)',
               lambda m: f'.binaryTarget(name: "{m.group(1)}", path: "zips/{m.group(1)}.xcframework.zip")', s)
if n != 29:
    sys.exit(f"render-test: expected 29 binary targets, rewrote {n}")
open(sys.argv[2], "w").write(s)
EOF
cp "$REPO/test/RenderTest/main.swift" "$T/app/Sources/RenderTest/main.swift"
cat > "$T/app/Package.swift" <<'EOF'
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
            linkerSettings: [.linkedFramework("OpenGL")]
        ),
    ]
)
EOF
cd "$T/app"
swift build -c release --arch arm64 2>&1 | tail -5
bin="$(swift build -c release --arch arm64 --show-bin-path)/RenderTest"
echo "render-test: linked $(basename "$bin"); dynamic libraries:"
otool -L "$bin" | tail -n +2 | awk '{ print "  " $1 }'
if otool -L "$bin" | tail -n +2 | awk '{ print $1 }' | grep -vE '^(/System/Library/|/usr/lib/)' | grep -q .; then
  echo "render-test: FAIL: links a library outside /System/Library and /usr/lib"; exit 1
fi
"$bin"

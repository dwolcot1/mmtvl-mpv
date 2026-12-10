#!/bin/bash
# check.sh: checks what build.sh wrote before anything is published. Exits 1 on the first kind of
# failure it finds (it reports every instance of that kind). Checks:
#
#  1. Every file in dist/ matches SHA256SUMS, SHA256SUMS lists nothing else, and every binaryTarget
#     checksum in Package.swift is the SHA-256 of that zip (29 of them).
#  2. No archive, header, module map, plist or text file inside any zip, nor Package.swift,
#     SHA256SUMS, BUILD-INFO.md, source-info/ or LICENSES/, contains "/Users/", "/home/", the builder's
#     login name, full name or host name (all read at run time; this file names none of them).
#     One documented exception: 5 frameworks MPVKit's CI prebuilt (gmp, gnutls, Libcrypto, Libdovi,
#     Libluajit) keep paths of GitHub's macOS runners ("/Users/runner/work/<lib>-build/",
#     "/Users/runner/.rustup/", "/Users/runner/.cargo/registry/") in assert and panic strings; those
#     are listed, counted and allowed only in those 5 and only with those prefixes.
#  3. No archive defines or needs a symbol of a GPL-only or non-free library (libsmbclient, x264,
#     x265, libpostproc, rubberband, vid.stab, xvid, frei0r, fdk-aac, avisynth); FFmpeg's licence
#     string is LGPL v3 and its config says CONFIG_GPL 0 and CONFIG_NONFREE 0; mpv was configured
#     with -Dgpl=false.
#  4. Every binary is a static arm64 archive with no other architecture.
#  5. The source tarballs contain no file name or text with the builder's login name.
#  6. The repository's own files (everything meant for git, generated ones included) hold no email
#     address and no private (RFC 1918) or link-local IPv4 address. Scope: LICENSES/ is left out (verbatim
#     upstream licence texts name their authors' addresses), and so are the zips and tarballs (upstream
#     sources and headers do too); this Mac's own addresses are checked everywhere, with section 2's names.
#  7. No archive defines the same non-weak external or private-external symbol in two members (the
#     linker refuses such an archive once both members are pulled in; v0.43.0-dev.1's Libdovi after
#     `strip -S`). tools/symcheck.py reads `nm -m`. Duplicates across archives aren't this check's
#     concern: some are upstream's (see test/render-test.sh) and a normal link takes one copy.
#  8. Stripped as declared. BUILD-INFO.md's "Not stripped" list is the declaration (and, when the work
#     folder exists, must equal build.sh's logs/not-stripped.txt). (a) An archive not on the list carries
#     no debug info (no __DWARF section, no stabs) and `strip -S` on a copy removes no symbol entry (it was
#     stripped). (b) An archive on the list is one whose linker-visible names `strip -S` would change
#     (tools/symcheck.py on a copy), so nothing that could be stripped is left unstripped. (c) A listed
#     archive holds no path of this build's work folder (section 2 covers this Mac's identity).
#  0 (first). The build was clean: BUILD-INFO.md says "Build: clean", and so does the work folder's
#     record when there is one (build.sh --resume builds are never publishable).
#  2 also: mpv's global config folder and FFmpeg's data folder are compiled in as /nonexistent/…, never
#     a path in the world-creatable build folder.
#
# Binaries are scanned whole (every byte, `tr` into printable runs), not per architecture slice, so
# nothing hides outside a fat wrapper's arm64 slice. Pipes never end in `grep -q`: under pipefail its
# early exit kills the writer (SIGPIPE) and the pipe "fails", which would hide a hit; counts are used.
#
# Usage: ./check.sh        (after ./build.sh)
# Test hooks (test/check-selftest.sh only): CHECK_REPO (a copy of the repository with its dist/),
# CHECK_WORK (its own scratch folder), CHECK_SECTIONS (e.g. "0 2 5"; default all).

set -uo pipefail
export LC_ALL=C
REPO="${CHECK_REPO:-$(cd "$(dirname "$0")" && pwd -P)}"
DIST="$REPO/dist"
W=/private/tmp/mmtvl-mpv-build
CW="${CHECK_WORK:-$W}"
X="$CW/check"
SECTIONS=" ${CHECK_SECTIONS:-0 1 2 3 4 5 6 7 8} "
want() { case "$SECTIONS" in *" $1 "*) return 0 ;; esac; return 1; }
# count <fixed string> <file|->: how many lines hold it (0 when none); reads all its input
count() { grep -a -c -F -- "$1" "$2" || true; }
# printable runs of every byte of a file, one per line (binary or text alike)
runs() { tr -c '[:print:]' '\n' < "$1" | grep -a -v '^$' || true; }
fail=0
bad() { echo "FAIL: $*"; fail=1; }
stop_if_failed() { if [ "$fail" -ne 0 ]; then echo "check.sh: FAILED ($1)"; exit 1; fi; }

# Identity strings of the builder, read now. Short or empty values are skipped (too common to mean anything).
login="$(id -un)"
full="$(id -F 2>/dev/null || true)"
host1="$(scutil --get LocalHostName 2>/dev/null || true)"
host2="$(scutil --get ComputerName 2>/dev/null || true)"
host3="$(hostname -s 2>/dev/null || true)"
ids=()
for v in "$login" "$full" "$host1" "$host2" "$host3"; do
  [ "${#v}" -ge 4 ] && ids+=("$v")
done
# and this Mac's own IPv4 addresses (not loopback)
while read -r a; do
  case "$a" in 127.*|"") ;; *) ids+=("$a") ;; esac
done < <(ifconfig 2>/dev/null | awk '$1 == "inet" { print $2 }')
[ "${#ids[@]}" -ge 1 ] || { echo "check.sh: could not read the login name"; exit 1; }
pattern='/Users/|/home/'
for v in "${ids[@]}"; do
  pattern="$pattern|$(printf '%s' "$v" | sed 's/[][\.*^$|?+(){}]/\\&/g')"
done
PREBUILT_WITH_CI_PATHS="gmp gnutls Libcrypto Libdovi Libluajit"
ALLOWED_CI_PREFIX='^/Users/runner/(work/[A-Za-z0-9_.-]+-build/|\.rustup/|\.cargo/registry/)'

[ -d "$DIST" ] || { echo "check.sh: no dist/ (run ./build.sh)"; exit 1; }
mkdir -p "$CW"

# ---- 0. a clean build ---------------------------------------------------------------------------------------
if want 0; then
echo "== 0. a clean build"
mode="$(sed -n -E 's/^Build: ([a-z]+) .*/\1/p' "$REPO/BUILD-INFO.md" | head -1)"
[ "$mode" = clean ] || bad "BUILD-INFO.md says the build was '${mode:-unknown}', not clean (resumed builds are never published)"
if [ -z "${CHECK_REPO:-}" ] && [ -f "$W/.build-mode" ]; then
  [ "$(cat "$W/.build-mode")" = clean ] || bad "the work folder records a $(cat "$W/.build-mode") build"
fi
stop_if_failed build-mode
echo "ok: a clean build"
fi

# ---- 1. hashes -------------------------------------------------------------------------------------------
if want 1; then
echo "== 1. SHA256SUMS and Package.swift"
listed="$(awk '{ print $2 }' "$REPO/SHA256SUMS" | sort)"
present="$(cd "$DIST" && ls | sort)"
[ "$listed" = "$present" ] || bad "SHA256SUMS and dist/ list different files"
(cd "$DIST" && shasum -a 256 -c --quiet "$REPO/SHA256SUMS") || bad "a file in dist/ differs from SHA256SUMS"
n=0
while read -r name sum; do
  n=$((n + 1))
  f="$DIST/$name.xcframework.zip"
  [ -f "$f" ] || { bad "Package.swift names $name, not in dist/"; continue; }
  got="$(shasum -a 256 "$f" | cut -d' ' -f1)"
  [ "$got" = "$sum" ] || bad "Package.swift checksum of $name is $sum, the zip is $got"
done < <(python3 -I -c '
import re, sys
s = open(sys.argv[1]).read()
for m in re.finditer(r"\.binaryTarget\(\s*name:\s*\"([^\"]+)\",\s*url:\s*\"([^\"]+)\",\s*checksum:\s*\"([0-9a-f]{64})\"", s):
    print(m.group(1), m.group(3))
' "$REPO/Package.swift")
[ "$n" = 29 ] || bad "Package.swift has $n binary targets, expected 29"
[ "$(ls "$DIST"/*.xcframework.zip | wc -l | tr -d ' ')" = 29 ] || bad "dist/ has not 29 xcframework zips"
grep -q 'path:' <(grep binaryTarget -A3 "$REPO/Package.swift") && bad "Package.swift has a local binary target"
stop_if_failed hashes
echo "ok: 29 zips match SHA256SUMS and Package.swift"
fi

# ---- unpack ------------------------------------------------------------------------------------------------
rm -rf "$X"; mkdir -p "$X"
if want 2 || want 3 || want 4 || want 7 || want 8; then
  for z in "$DIST"/*.xcframework.zip; do
    (cd "$X" && /usr/bin/unzip -q "$z") || bad "unzip $z"
  done
fi
stop_if_failed unzip

# ---- 2. paths and identity -----------------------------------------------------------------------------------
if want 2; then
echo "== 2. paths and the builder's identity"
ci_report="$CW/check-ci-paths.txt"; : > "$ci_report"
hitf="$CW/check-hits.txt"
while IFS= read -r -d '' f; do
  rel="${f#"$X"/}"; xcf="${rel%%.xcframework/*}"
  # every byte of the file, whatever its kind (a fat wrapper's bytes outside its arm64 slice included)
  runs "$f" | grep -a -E "$pattern" | sort | uniq -c > "$hitf" || true
  [ -s "$hitf" ] || continue
  # identity strings are never allowed, anywhere
  for v in "${ids[@]}"; do
    [ "$(count "$v" "$hitf")" = 0 ] || bad "$rel contains the builder's identity"
  done
  rest="$(sed -E 's/^ *[0-9]+ //' "$hitf" | grep -a -E '/Users/|/home/' || true)"
  [ -z "$rest" ] && continue
  if case " $PREBUILT_WITH_CI_PATHS " in *" $xcf "*) true ;; *) false ;; esac; then
    # every path-like occurrence in the string must start with an allowed CI prefix
    other="$(printf '%s\n' "$rest" | grep -oE '/(Users|home)/[^;: ]*' | grep -vE "$ALLOWED_CI_PREFIX")"
    if [ -n "$other" ]; then bad "$rel: path outside the allowed CI prefixes: $(printf '%s' "$other" | head -3 | tr '\n' ' ')"; fi
    printf '%s %s\n' "$xcf" "$(printf '%s\n' "$rest" | wc -l | tr -d ' ')" >> "$ci_report"
  else
    bad "$rel: $(printf '%s' "$rest" | head -3 | tr '\n' ' ')"
  fi
done < <(find "$X" -type f -print0)
for f in "$REPO/Package.swift" "$REPO/SHA256SUMS" "$REPO/BUILD-INFO.md" "$REPO"/source-info/* "$REPO"/LICENSES/*; do
  n="$(grep -a -c -E "$pattern" "$f" || true)"
  [ "$n" = 0 ] || bad "${f#"$REPO"/}: $(grep -a -m2 -E "$pattern" "$f" | cut -c1-160 | tr '\n' ' ')"
done
# the repository's own files may mention /Users/ (this script does) but never the builder
while IFS= read -r -d '' f; do
  for v in "${ids[@]}"; do
    [ "$(count "$v" "$f")" = 0 ] || bad "${f#"$REPO"/} contains the builder's identity"
  done
done < <(find "$REPO" -path "$REPO/.git" -prune -o -path "$DIST" -prune -o -type f -print0)
# compiled-in folders: mpv's MPV_CONFDIR and FFmpeg's FFMPEG_DATADIR / AVCONV_DATADIR, outside the build folder
mpvb="$(find "$X/Libmpv.xcframework" -type f -name Libmpv | head -1)"
runs "$mpvb" > "$CW/check-mpv-runs.txt"
[ "$(grep -a -c -E '/tmp/.*/etc/mpv' "$CW/check-mpv-runs.txt" || true)" = 0 ] || bad "Libmpv: mpv's config folder is in a /tmp path"
[ "$(count /nonexistent/mmtvl-mpv/etc/mpv "$CW/check-mpv-runs.txt")" != 0 ] || bad "Libmpv: mpv's config folder isn't /nonexistent/mmtvl-mpv/etc/mpv"
for lib in Libavcodec Libavdevice Libavfilter Libavformat Libavutil Libswresample Libswscale; do
  for f in $(find "$X/$lib.xcframework" -type f \( -name "$lib" -o -name config.h \)); do
    [ "$(runs "$f" | grep -a -c -E '/tmp/[^ "]*share/ffmpeg' || true)" = 0 ] || bad "${f#"$X"/}: FFmpeg's data folder is in a /tmp path"
  done
done
cfgh="$(find "$X/Libavutil.xcframework" -name config.h | head -1)"
[ "$(count '#define FFMPEG_DATADIR "/nonexistent/mmtvl-mpv/share/ffmpeg"' "$cfgh")" = 1 ] || bad "FFmpeg's FFMPEG_DATADIR isn't /nonexistent/mmtvl-mpv/share/ffmpeg"
rm -f "$CW/check-mpv-runs.txt" "$hitf"
stop_if_failed paths
if [ -s "$ci_report" ]; then
  echo "allowed (MPVKit CI runner paths, distinct strings per binary): $(sort "$ci_report" | awk '{ printf "%s=%s ", $1, $2 }')"
fi
echo "ok: no /Users/ or /home/ path from this Mac, no login, full or host name or own address in any zip or generated file; mpv's config and FFmpeg's data folders under /nonexistent"
fi

# ---- 3. licence --------------------------------------------------------------------------------------------
if want 3; then
echo "== 3. LGPL only"
# libxvidcore's API (xvid_global/encore/decore/plugin_*), not FFmpeg's own LGPL xvid_idct_* code
gpl_re='^_?(smbc_|x264_|x265_|pp_postprocess|pp_get_context|rubberband_|vs_motiondetect|vsMotionDetect|xvid_(global|encore|decore|plugin_)|f0r_|aacEncOpen|aacDecoder_|avs_create_script_environment)'
while IFS= read -r -d '' f; do
  case "$(file -b "$f")" in *"ar archive"*|*Mach-O*) ;; *) continue ;; esac
  syms="$(nm -A "$f" 2>/dev/null | awk '{ print $NF }' | grep -E "$gpl_re" | sort -u | head -5)"
  [ -z "$syms" ] || bad "${f#"$X"/}: GPL-only or non-free symbols: $(printf '%s' "$syms" | tr '\n' ' ')"
done < <(find "$X" -type f -print0)
avu="$(find "$X/Libavutil.xcframework" -type f -name Libavutil | head -1)"
# (strings go to a file first: `strings | grep -q` fails under pipefail when grep stops early)
runs "$avu" > "$CW/check-avutil-strings.txt"
grep -qx 'libavutil license: LGPL version 3 or later' "$CW/check-avutil-strings.txt" \
  || bad "Libavutil doesn't report 'libavutil license: LGPL version 3 or later'"
grep -qE 'license: (GPL version|nonfree)' "$CW/check-avutil-strings.txt" && bad "Libavutil carries a GPL or nonfree licence string"
cfg="$(find "$X/Libavutil.xcframework" -name config.h | head -1)"
grep -q '^#define CONFIG_GPL 0$' "$cfg" || bad "FFmpeg config.h: CONFIG_GPL is not 0"
grep -q '^#define CONFIG_NONFREE 0$' "$cfg" || bad "FFmpeg config.h: CONFIG_NONFREE is not 0"
grep -q '^#define CONFIG_VERSION3 1$' "$cfg" || bad "FFmpeg config.h: CONFIG_VERSION3 is not 1"
mpvbin="$(find "$X/Libmpv.xcframework" -type f -name Libmpv | head -1)"
runs "$mpvbin" > "$CW/check-mpv-strings.txt"
grep -q -- '-Dgpl=false' "$CW/check-mpv-strings.txt" || bad "Libmpv's configuration doesn't say -Dgpl=false"
grep -q -- '-Dgpl=true' "$CW/check-mpv-strings.txt" && bad "Libmpv's configuration says -Dgpl=true"
rm -f "$CW/check-avutil-strings.txt" "$CW/check-mpv-strings.txt"
# no product, target or dependency named like a GPL part (comments may say they are left out)
[ "$(grep -v '^ *//' "$REPO/Package.swift" | grep -ciE '"[^"]*(-GPL|smbclient|x264|x265)[^"]*"' || true)" = 0 ] || bad "Package.swift names a GPL product or smbclient"
stop_if_failed licence
echo "ok: no GPL-only or non-free symbols in 29 archives; FFmpeg 'LGPL version 3 or later', CONFIG_GPL 0, CONFIG_NONFREE 0; mpv -Dgpl=false"
fi

# ---- 4. architecture -------------------------------------------------------------------------------------------
if want 4; then
echo "== 4. static arm64 only"
bins=0
for x in "$X"/*.xcframework; do
  name="$(basename "$x" .xcframework)"
  slices="$(cd "$x" && ls -d */ | tr -d / | tr '\n' ' ')"
  [ "$slices" = "macos-arm64 " ] || bad "$name: slices are '$slices', expected only macos-arm64"
  b="$x/macos-arm64/$name.framework/$name"
  # a library xcframework (MoltenVK) holds one lib<name>.a instead of a framework
  [ -e "$b" ] || b="$(ls "$x"/macos-arm64/*.a 2>/dev/null | head -1)"
  [ -n "$b" ] && [ -e "$b" ] || { bad "$name: no framework binary or static library in macos-arm64"; continue; }
  bins=$((bins + 1))
  [ "$(lipo -archs "$b")" = arm64 ] || bad "$name: architectures $(lipo -archs "$b")"
  case "$(file -bL "$b")" in *"ar archive"*) ;; *) false ;; esac || bad "$name: not a static archive ($(file -bL "$b"))"
done
[ "$bins" = 29 ] || bad "found $bins binaries, expected 29"
stop_if_failed arch
echo "ok: 29 static archives, arm64 only, one macos-arm64 slice each"
fi

# ---- 5. source tarballs --------------------------------------------------------------------------------------------
if want 5; then
echo "== 5. source tarballs"
nt=0
idargs=(); for v in "${ids[@]}"; do idargs+=(-e "$v"); done
for t in "$DIST"/*.tar.xz; do
  nt=$((nt + 1))
  # file names (tar headers) and contents alike; grep -c reads the whole stream, so xz never sees SIGPIPE
  n="$(xz -dc "$t" | grep -a -c -F "${idargs[@]}" || true)"
  [ "$n" = 0 ] || bad "$(basename "$t") contains the builder's identity ($n lines)"
done
[ "$nt" -ge 10 ] || bad "expected at least 10 source tarballs, found $nt"
# each modified component's section of changes.diff holds a change (an added line)
for c in "mpv: MPVKit patch" "FFmpeg n9.1" "libplacebo: master" "libbluray"; do
  n="$(awk -v h="#### $c" 'index($0, h) == 1 { on = 1; next } /^#### / { on = 0 } on && /^\+[^+]/ { n++ } END { print n + 0 }' "$REPO/source-info/changes.diff")"
  [ "$n" -gt 0 ] || bad "source-info/changes.diff: no change recorded under '#### $c'"
done
stop_if_failed sources
echo "ok: $nt source tarballs, none names the builder"
fi

# ---- 6. email and LAN addresses in the repository's own files ------------------------------------------------
if want 6; then
echo "== 6. email and LAN addresses"
email_re='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
lan_re='(^|[^0-9.])(10\.[0-9]{1,3}|192\.168|172\.(1[6-9]|2[0-9]|3[01])|169\.254)\.[0-9]{1,3}\.[0-9]{1,3}([^0-9.]|$)'
nf=0
while IFS= read -r -d '' f; do
  nf=$((nf + 1))
  for re in "$email_re" "$lan_re"; do
    n="$(grep -a -c -E "$re" "$f" || true)"
    [ "$n" = 0 ] || bad "${f#"$REPO"/}: $(grep -a -o -m1 -E "$re" "$f" | head -1 | cut -c1-80)"
  done
done < <(find "$REPO" \( -path "$REPO/.git" -o -path "$DIST" -o -path "$REPO/LICENSES" -o -path "$REPO/.build" -o -path "$REPO/.swiftpm" \) -prune -o -type f -print0)
stop_if_failed addresses
echo "ok: $nf files meant for git (LICENSES/ aside) hold no email or private IPv4 address"
fi

# ---- 7. one definition per name in each archive ---------------------------------------------------------
if want 7; then
echo "== 7. no symbol defined twice in an archive"
na=0
for x in "$X"/*.xcframework; do
  name="$(basename "$x" .xcframework)"
  b="$x/macos-arm64/$name.framework/$name"
  [ -e "$b" ] || b="$(ls "$x"/macos-arm64/*.a 2>/dev/null | head -1)"
  [ -n "$b" ] && [ -e "$b" ] || { bad "$name: no archive"; continue; }
  na=$((na + 1))
  st=0; python3 -I "$REPO/tools/symcheck.py" dups "$b" > "$CW/check-dups.txt" 2>&1 || st=$?
  if [ "$st" != 0 ]; then
    bad "$name: $(grep -c . "$CW/check-dups.txt" || true) symbols defined in two or more members, e.g. $(head -3 "$CW/check-dups.txt" | cut -f1 | cut -c1-90 | tr '\n' ' ')"
  fi
done
rm -f "$CW/check-dups.txt"
[ "$na" = 29 ] || bad "checked $na archives, expected 29"
stop_if_failed duplicates
echo "ok: 29 archives, none defines a symbol in two members"
fi

# ---- 8. stripped as declared -------------------------------------------------------------------------------
if want 8; then
echo "== 8. stripped as declared"
# the declaration: "**Not stripped:** A (strip -S would change N linker-visible names), B (…)."
declared="$(sed -n 's/^\*\*Not stripped:\*\* //p' "$REPO/BUILD-INFO.md" | head -1 \
  | grep -oE '(^|, )[A-Za-z0-9_]+ \(strip -S' | sed -E 's/^, //; s/ \(strip -S$//' | LC_ALL=C sort | tr '\n' ' ' || true)"
if [ -z "${CHECK_REPO:-}" ] && [ -f "$W/logs/not-stripped.txt" ]; then
  logged="$(awk '{ print $1 }' "$W/logs/not-stripped.txt" | LC_ALL=C sort | tr '\n' ' ')"
  [ "$declared" = "$logged" ] || bad "BUILD-INFO.md declares not stripped: '${declared% }', build.sh logged: '${logged% }'"
fi
S8="$CW/check-strip"; rm -rf "$S8"; mkdir -p "$S8"
n_stripped=0
for x in "$X"/*.xcframework; do
  name="$(basename "$x" .xcframework)"
  b="$x/macos-arm64/$name.framework/$name"
  [ -e "$b" ] || b="$(ls "$x"/macos-arm64/*.a 2>/dev/null | head -1)"
  [ -n "$b" ] && [ -e "$b" ] || { bad "$name: no archive"; continue; }
  # the same file name for both nm runs, so their output differs only where the strip changed something
  cp -L "$b" "$S8/a"
  ( cd "$S8" && nm -a -m a > before.txt 2>/dev/null; python3 -I "$REPO/tools/symcheck.py" names a > names-before.txt
    strip -S a 2>/dev/null; nm -a -m a > after.txt 2>/dev/null; python3 -I "$REPO/tools/symcheck.py" names a > names-after.txt ) \
    || { bad "$name: couldn't strip a copy"; continue; }
  case " $declared " in
    *" $name "*)
      cmp -s "$S8/names-before.txt" "$S8/names-after.txt" \
        && bad "$name is declared not stripped, but strip -S leaves its linker-visible names alone: it should be stripped"
      [ "$(runs "$b" | grep -a -c -E '/(private/)?tmp/mmtvl-mpv-build' || true)" = 0 ] \
        || bad "$name (not stripped) holds a path of the build's work folder"
      ;;
    *)
      n_stripped=$((n_stripped + 1))
      dw="$(otool -l "$b" 2>/dev/null | grep -c 'segname __DWARF' || true)"
      [ "$dw" = 0 ] || bad "$name: debug info ($dw __DWARF sections), and it isn't declared not stripped"
      stabs="$(nm -a "$b" 2>/dev/null | grep -cE '^[0-9a-f]* +- [0-9a-f]+ [0-9a-f]+ +[A-Z]' || true)"
      [ "$stabs" = 0 ] || bad "$name: debug info ($stabs stabs), and it isn't declared not stripped"
      nb="$(grep -c . "$S8/before.txt" || true)"; na="$(grep -c . "$S8/after.txt" || true)"
      [ "$nb" = "$na" ] || bad "$name: strip -S would remove $((nb - na)) symbol entries, and it isn't declared not stripped"
      ;;
  esac
done
for d in $declared; do [ -d "$X/$d.xcframework" ] || bad "BUILD-INFO.md declares $d not stripped; there is no such archive"; done
rm -rf "$S8"
stop_if_failed stripping
echo "ok: $n_stripped archives stripped, not stripped as declared: $(printf "%s" "${declared:-none}" | sed "s/ *$//")"
fi

rm -rf "$X"
echo "check.sh: OK (sections${SECTIONS% })"

#!/bin/bash
# check-selftest.sh: proves check.sh catches what it claims to, by planting known-bad inputs into a COPY
# of the repository and its dist/ under the work folder (never the real dist/), and expecting FAIL.
#
#   baseline   the untouched copy passes sections 0, 2, 5 and 6 (so every failure below is the plant's)
#   S-M1 (5)   a source tarball whose stream names the builder early, with ~1 MB after it: the old
#              `xz -dc | grep -q` hid this (grep's early exit, SIGPIPE, pipefail)
#   S-M1 (2)   a zip holding a text file with 5,000 lines naming the builder (a hit list far over the
#              64 KB pipe buffer): the old `printf "$hits" | grep -qF` hid this
#   Q-m1 (2)   a path naming the builder appended after the arm64 slice of a fat ("universal, 1 arch")
#              framework binary: `strings -a` reads only the slice
#   S-L1 (2)   a /tmp …/etc/mpv path appended to Libmpv
#   S-L4 (0)   BUILD-INFO.md saying "Build: resumed"
#   dups (7)   Libunibreak's archive replaced by one whose two members both define planted_dup()
#              (what strip -S did to v0.43.0-dev.1's Libdovi), and Libfribidi's replaced by one whose two
#              members share the file name x.o (a/x.o, b/x.o) and both define planted_same(); the
#              untouched copy passes section 7
#   strip (8)  Libmpv replaced by its unstripped archive (as the MPVKit scripts made it, before build.sh's
#              strip -S: what a broken strip guard ships), Libfribidi by an archive of a `-g` object
#              (DWARF debug info), and BUILD-INFO.md's "Not stripped" list given a stripped archive
#              (Libass); none is declared, so each must FAIL; the untouched copy passes section 8
#   S-L5 (6)   an email and a private IPv4 address in a repository file (and the same in LICENSES/,
#              which is out of scope and must not trip)
#
# The builder's login name is read at run time; this file never contains it. The planted email and LAN
# address are put together at run time too, so check.sh's own section 6 doesn't flag this file.
# Usage: test/check-selftest.sh   (after build.sh; takes a few minutes)

set -euo pipefail
export LC_ALL=C
REPO="$(cd "$(dirname "$0")/.." && pwd -P)"
W=/private/tmp/mmtvl-mpv-build
T="$W/selftest"
login="$(id -un)"
[ -d "$REPO/dist" ] || { echo "check-selftest: no dist/ (run ./build.sh)"; exit 1; }
[ -d "$W" ] || { echo "check-selftest: no work folder $W"; exit 1; }

at='@'
email="someone.planted${at}example.org"; upstream_email="upstream-author${at}example.org"
lanip="192.168.$((70 + 7)).20"
failures=0
pass() { echo "  ok: $*"; }
nope() { echo "  SELFTEST FAILED: $*"; failures=$((failures + 1)); }

# fresh_copy <name>: a copy of the repository (no .git) with dist/ cloned (copy-on-write) into it
fresh_copy() {
  local c="$T/$1"
  rm -rf "$c"; mkdir -p "$c/repo"
  (cd "$REPO" && find . -path ./.git -prune -o -path ./dist -prune -o -path ./.build -prune -o -path ./.swiftpm -prune \
     -o -type f -print0 | cpio -0 -pdm --quiet "$c/repo")
  cp -c -R "$REPO/dist" "$c/repo/dist"
  mkdir -p "$c/work"
  echo "$c"
}
# run_check <copy> <sections> <output file>: check.sh on the copy; prints its exit status
run_check() {
  local st=0
  CHECK_REPO="$1/repo" CHECK_WORK="$1/work" CHECK_SECTIONS="$2" bash "$REPO/check.sh" > "$3" 2>&1 || st=$?
  echo "$st"
}
# expect_fail <output> <exit status> <message part>...
expect_fail() {
  local out="$1" st="$2"; shift 2
  [ "$st" != 0 ] || { nope "check.sh passed; expected FAIL"; return; }
  for m in "$@"; do
    if [ "$(grep -c -F -- "$m" "$out" || true)" != 0 ]; then pass "FAIL reported: $m"; else nope "no FAIL line with '$m'"; sed 's/^/    | /' "$out" | tail -8; fi
  done
}
# rezip <zip> <folder>: replaces <zip> with <folder>'s contents
rezip() { rm -f "$1"; (cd "$2" && /usr/bin/zip -q -r -X "$1" .); }

rm -rf "$T"; mkdir -p "$T"

echo "== baseline: an untouched copy passes sections 0 2 5 6 7 8"
c="$(fresh_copy baseline)"
st="$(run_check "$c" "0 2 5 6 7 8" "$T/baseline.out")"
if [ "$st" = 0 ]; then pass "$(tail -1 "$T/baseline.out")"; else nope "baseline failed:"; sed 's/^/    | /' "$T/baseline.out" | tail -15; fi

echo "== S-M1, section 5: a planted source tarball"
c="$(fresh_copy tarball)"
mkdir -p "$c/plant/src"
{ printf 'built by %s\n' "$login"; head -c 1000000 /dev/zero | tr '\0' 'x'; echo; } > "$c/plant/src/notes.txt"
(cd "$c/plant" && tar -c -f - src | xz -6 > "$c/repo/dist/planted-source.tar.xz")
# how the old line behaved, for the record
old=hidden; (xz -dc "$c/repo/dist/planted-source.tar.xz" | grep -a -q -F -- "$login") && old=caught
echo "  (the old \`xz -dc | grep -q\` on this tarball: $old)"
st="$(run_check "$c" "5" "$T/tarball.out")"
expect_fail "$T/tarball.out" "$st" "planted-source.tar.xz contains the builder's identity"

echo "== S-M1, Q-m1, S-L1, section 2: a large hit list, bytes after a fat slice, a /tmp config folder"
c="$(fresh_copy section2)"
D="$c/repo/dist"; U="$c/unz"
# (a) a text file with 5,000 lines naming the builder, in Libuchardet's zip
mkdir -p "$U/a"; (cd "$U/a" && unzip -q "$D/Libuchardet.xcframework.zip")
for i in $(seq 1 5000); do printf '/Users/%s/planted/file-%05d.c\n' "$login" "$i"; done \
  > "$U/a/Libuchardet.xcframework/macos-arm64/planted-hits.txt"
echo "  (hit list: $(wc -c < "$U/a/Libuchardet.xcframework/macos-arm64/planted-hits.txt" | tr -d ' ') bytes)"
rezip "$D/Libuchardet.xcframework.zip" "$U/a"
# (b) a path naming the builder after the arm64 slice of Libswresample's fat wrapper
mkdir -p "$U/b"; (cd "$U/b" && unzip -q "$D/Libswresample.xcframework.zip")
sb="$U/b/Libswresample.xcframework/macos-arm64/Libswresample.framework/Versions/A/Libswresample"
case "$(file -b "$sb")" in *universal*) ;; *) nope "Libswresample is no longer a fat wrapper; pick another for this case" ;; esac
printf '\n/Users/%s/after-the-slice\n' "$login" >> "$sb"
seen=no; [ "$(strings -a "$sb" | grep -c -F "$login/after-the-slice" || true)" = 0 ] || seen=yes
echo "  (\`strings -a\` sees the planted bytes: $seen)"
rezip "$D/Libswresample.xcframework.zip" "$U/b"
# (c) a /tmp …/etc/mpv path in Libmpv
mkdir -p "$U/c"; (cd "$U/c" && unzip -q "$D/Libmpv.xcframework.zip")
printf '\n/private/tmp/planted-build/etc/mpv\n' >> "$U/c/Libmpv.xcframework/macos-arm64/Libmpv.framework/Versions/A/Libmpv"
rezip "$D/Libmpv.xcframework.zip" "$U/c"
st="$(run_check "$c" "2" "$T/section2.out")"
expect_fail "$T/section2.out" "$st" \
  "Libuchardet.xcframework/macos-arm64/planted-hits.txt contains the builder's identity" \
  "Libswresample.xcframework/macos-arm64/Libswresample.framework/Versions/A/Libswresample contains the builder's identity" \
  "Libmpv: mpv's config folder is in a /tmp path"

echo "== section 7: an archive with one symbol defined in two members"
c="$(fresh_copy dups)"
D="$c/repo/dist"; U="$c/unz"; mkdir -p "$U/d" "$c/obj"
(cd "$U/d" && unzip -q "$D/Libunibreak.xcframework.zip")
ub="$U/d/Libunibreak.xcframework/macos-arm64/Libunibreak.framework/Versions/A/Libunibreak"
printf 'int planted_dup(void) { return 1; }\nint planted_one(void) { return 1; }\n' > "$c/obj/one.c"
printf 'int planted_dup(void) { return 2; }\nint planted_two(void) { return 2; }\n' > "$c/obj/two.c"
xcrun clang -arch arm64 -c "$c/obj/one.c" -o "$c/obj/one.o"
xcrun clang -arch arm64 -c "$c/obj/two.c" -o "$c/obj/two.o"
rm -f "$ub"; xcrun libtool -static -o "$ub" "$c/obj/one.o" "$c/obj/two.o" 2>/dev/null
rezip "$D/Libunibreak.xcframework.zip" "$U/d"
# two members with one file name: real archives repeat member names (Libdav1d, Libavcodec, …)
mkdir -p "$U/f" "$c/obj/a" "$c/obj/b"
(cd "$U/f" && unzip -q "$D/Libfribidi.xcframework.zip")
fb="$U/f/Libfribidi.xcframework/macos-arm64/Libfribidi.framework/Versions/A/Libfribidi"
printf 'int planted_same(void) { return 1; }\n' > "$c/obj/a/x.c"
printf 'int planted_same(void) { return 2; }\nint planted_other(void) { return 2; }\n' > "$c/obj/b/x.c"
xcrun clang -arch arm64 -c "$c/obj/a/x.c" -o "$c/obj/a/x.o"
xcrun clang -arch arm64 -c "$c/obj/b/x.c" -o "$c/obj/b/x.o"
rm -f "$fb"; xcrun libtool -static -o "$fb" "$c/obj/a/x.o" "$c/obj/b/x.o" 2>/dev/null
[ "$(ar -t "$fb" | grep -c '^x\.o$')" = 2 ] || nope "the planted Libfribidi doesn't hold two members named x.o"
rezip "$D/Libfribidi.xcframework.zip" "$U/f"
st="$(run_check "$c" "7" "$T/dups.out")"
expect_fail "$T/dups.out" "$st" "Libunibreak: 1 symbols defined in two or more members, e.g. _planted_dup" \
  "Libfribidi: 1 symbols defined in two or more members, e.g. _planted_same"

echo "== section 8: an unstripped archive, debug info, a false declaration"
c="$(fresh_copy strip)"
D="$c/repo/dist"; U="$c/unz"; mkdir -p "$U/m" "$U/f" "$c/obj" "$c/pre"
pre="$W/src/dist/release/Libmpv.xcframework.zip"
if [ -f "$pre" ]; then
  (cd "$c/pre" && unzip -q "$pre")
  pb="$(find "$c/pre/Libmpv.xcframework" -type f -path '*macos*' -name Libmpv | head -1)"
  (cd "$U/m" && unzip -q "$D/Libmpv.xcframework.zip")
  mb="$U/m/Libmpv.xcframework/macos-arm64/Libmpv.framework/Versions/A/Libmpv"
  rm -f "$mb"; lipo -thin arm64 "$pb" -output "$mb" 2>/dev/null || cp "$pb" "$mb"
  rezip "$D/Libmpv.xcframework.zip" "$U/m"
  want_mpv="Libmpv: strip -S would remove"
else
  echo "  (no unstripped Libmpv in the work folder; that plant is skipped)"; want_mpv=""
fi
(cd "$U/f" && unzip -q "$D/Libfribidi.xcframework.zip")
fb="$U/f/Libfribidi.xcframework/macos-arm64/Libfribidi.framework/Versions/A/Libfribidi"
printf 'int planted_debug(int x) { return x + 1; }\n' > "$c/obj/g.c"
xcrun clang -arch arm64 -g -c "$c/obj/g.c" -o "$c/obj/g.o"
rm -f "$fb"; xcrun libtool -static -o "$fb" "$c/obj/g.o" 2>/dev/null
rezip "$D/Libfribidi.xcframework.zip" "$U/f"
sed -i '' -E 's/^(\*\*Not stripped:\*\* .*)\.$/\1, Libass (strip -S would change 0 linker-visible names)./' "$c/repo/BUILD-INFO.md"
st="$(run_check "$c" "8" "$T/strip.out")"
expect_fail "$T/strip.out" "$st" ${want_mpv:+"$want_mpv"} \
  "Libfribidi: debug info (" \
  "Libass is declared not stripped, but strip -S leaves its linker-visible names alone"

echo "== S-L4, section 0: a resumed build"
c="$(fresh_copy resumed)"
sed -i '' -E 's/^Build: clean /Build: resumed /' "$c/repo/BUILD-INFO.md"
st="$(run_check "$c" "0" "$T/resumed.out")"
expect_fail "$T/resumed.out" "$st" "BUILD-INFO.md says the build was 'resumed', not clean"

echo "== S-L5, section 6: an email and a LAN address in a repository file; the same in LICENSES/ is out of scope"
c="$(fresh_copy addresses)"
printf 'Contact: %s\nTuner at %s here\n' "$email" "$lanip" > "$c/repo/source-info/planted.txt"
printf 'Copyright %s\n' "$upstream_email" >> "$c/repo/LICENSES/mpv-Copyright"
st="$(run_check "$c" "6" "$T/addresses.out")"
expect_fail "$T/addresses.out" "$st" "source-info/planted.txt: $email" "source-info/planted.txt:  $lanip"
if [ "$(grep -c -F 'LICENSES/' "$T/addresses.out" || true)" = 0 ]; then pass "LICENSES/ not reported"; else nope "LICENSES/ was reported"; fi

rm -rf "$T"
if [ "$failures" = 0 ]; then echo "check-selftest: OK (every plant caught, baseline clean)"; else echo "check-selftest: $failures FAILED"; exit 1; fi

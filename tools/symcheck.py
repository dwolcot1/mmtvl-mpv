#!/usr/bin/env python3
"""symcheck.py: the linker-visible names a static archive defines, from `nm -m`.

  symcheck.py names <archive>   one "member#n<TAB>name" line per defined, non-weak external or private
                                external symbol (the names that clash at link time), sorted; n counts the
                                members nm lists (in archive order), since archives may hold
                                several members with one file name
  symcheck.py dups <archive>    the names two or more members define; exit 1 if there are any

Weak definitions are left out (the linker merges them). Names may contain spaces (Objective-C and
Swift symbols do), so the name is everything after nm's attribute words.
"""
import re
import subprocess
import sys
from collections import defaultdict

LINE = re.compile(
    r"^[0-9a-f]+ \((?P<sect>[^)]*)\) "
    r"(?P<attrs>(?:weak |private )*(?:non-)?external)(?:(?: \[[^\]]*\])*) (?P<name>.*)$"
)


def defined(archive):
    # `nm -m` prints each member as a block headed "<member>:" (after a blank line), in archive order;
    # counting the headers tells apart members that share a file name (nm -A can't)
    out = subprocess.run(["/usr/bin/nm", "-m", archive], capture_output=True, check=True).stdout
    rows = []
    member, index, prev_blank = None, 0, True
    for raw in out.decode("utf-8", "surrogateescape").splitlines():
        m = LINE.match(raw)
        if not m:
            if raw.endswith(":") and prev_blank and not raw.startswith(" "):
                head = raw[:-1]
                if head.endswith(")") and " (for architecture " in head:
                    prev_blank = False  # a fat file's slice header, not a member
                    continue
                # "<archive>(<member>)" or "<member>": keep only the member's name, so two copies of an
                # archive at different paths give the same lines
                if head.startswith(archive + "(") and head.endswith(")"):
                    head = head[len(archive) + 1:-1]
                index += 1
                member = f"{head}#{index}"
            prev_blank = raw == ""
            continue
        prev_blank = False
        if m["sect"] in ("undefined", "indirect") or m["sect"].startswith("prebound"):
            continue
        attrs = m["attrs"]
        if attrs.startswith("non-external") or attrs.split()[0] == "weak":
            continue
        if member is None:
            sys.exit(f"symcheck: a symbol before any member header in {archive}")
        rows.append((member, m["name"]))
    return sorted(rows)


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("names", "dups"):
        sys.exit(__doc__)
    rows = defined(sys.argv[2])
    if sys.argv[1] == "names":
        for member, name in rows:
            sys.stdout.write(f"{member}\t{name}\n")
        return
    where = defaultdict(set)
    for member, name in rows:
        where[name].add(member)
    dups = sorted(n for n, ms in where.items() if len(ms) > 1)
    for n in dups:
        sys.stdout.write(f"{n}\t{len(where[n])} members\n")
    sys.exit(1 if dups else 0)


if __name__ == "__main__":
    main()

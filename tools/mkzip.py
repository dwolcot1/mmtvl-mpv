"""mkzip.py <dir> <out.zip>: a byte-for-byte reproducible zip of <dir>, rooted at its name.

Entries are sorted; every entry has the same timestamp (1980-01-01, the zip epoch), no extra fields,
and fixed permissions (0755 for directories and executables, 0644 for other files). Symbolic links are
stored as links (as `zip -y` does), so the framework bundles keep their Versions/Current links.
Run with `python3 -I`.
"""
import os
import stat
import sys
import zipfile

EPOCH = (1980, 1, 1, 0, 0, 0)


def info(name, mode):
    zi = zipfile.ZipInfo(name, date_time=EPOCH)
    zi.create_system = 3  # Unix, so external_attr carries the mode
    zi.external_attr = (mode & 0xFFFF) << 16
    return zi


def main():
    src, out = sys.argv[1], sys.argv[2]
    src = os.path.abspath(src)
    base = os.path.dirname(src)
    paths = []
    for root, dirs, files in os.walk(src, followlinks=False):
        dirs.sort()
        for d in list(dirs):
            full = os.path.join(root, d)
            if os.path.islink(full):
                dirs.remove(d)  # a link to a directory is stored as a link, not walked
                paths.append(full)
            else:
                paths.append(full)
        for f in sorted(files):
            paths.append(os.path.join(root, f))
    paths.append(src)
    paths.sort(key=lambda p: os.path.relpath(p, base))
    tmp = out + ".part"
    with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for p in paths:
            rel = os.path.relpath(p, base)
            st = os.lstat(p)
            if stat.S_ISLNK(st.st_mode):
                zi = info(rel, stat.S_IFLNK | 0o755)
                zi.compress_type = zipfile.ZIP_STORED
                z.writestr(zi, os.readlink(p))
            elif stat.S_ISDIR(st.st_mode):
                zi = info(rel + "/", stat.S_IFDIR | 0o755)
                zi.compress_type = zipfile.ZIP_STORED
                z.writestr(zi, b"")
            elif stat.S_ISREG(st.st_mode):
                mode = 0o755 if st.st_mode & 0o111 else 0o644
                zi = info(rel, stat.S_IFREG | mode)
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(p, "rb") as fh:
                    z.writestr(zi, fh.read(), compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
            else:
                sys.exit(f"mkzip: not a file, directory or link: {rel}")
    os.replace(tmp, out)


if __name__ == "__main__":
    main()

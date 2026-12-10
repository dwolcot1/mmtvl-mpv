"""mktar.py <dir> <prefix> <out.tar.xz>: a byte-for-byte reproducible .tar.xz of <dir>.

Members are sorted and stored under <prefix>/, with mtime 0, owner 0:0 and no user or group names,
and fixed modes (0755 for directories and executables, 0644 for other files). Symbolic links stay
links. Python bytecode caches (__pycache__, *.pyc), which a build's generators can leave in a source
tree, are left out; nothing else is. Run with `python3 -I`.
"""
import lzma
import os
import stat
import sys
import tarfile

SKIP_DIRS = {"__pycache__"}


def main():
    src, prefix, out = sys.argv[1], sys.argv[2], sys.argv[3]
    src = os.path.abspath(src)
    entries = []
    for root, dirs, files in os.walk(src, followlinks=False):
        keep = []
        for d in sorted(dirs):
            full = os.path.join(root, d)
            if d in SKIP_DIRS and not os.path.islink(full):
                continue
            entries.append(full)
            if not os.path.islink(full):
                keep.append(d)
        dirs[:] = keep
        for f in sorted(files):
            if f.endswith(".pyc"):
                continue
            entries.append(os.path.join(root, f))
    entries.sort(key=lambda p: os.path.relpath(p, src))
    tmp = out + ".part"
    with open(tmp, "wb") as raw:
        with lzma.open(raw, "wb", preset=6, check=lzma.CHECK_CRC64) as xz:
            with tarfile.open(fileobj=xz, mode="w", format=tarfile.PAX_FORMAT) as tar:
                def add(ti, data=None):
                    ti.mtime = 0
                    ti.uid = ti.gid = 0
                    ti.uname = ti.gname = ""
                    ti.pax_headers = {}
                    tar.addfile(ti, data)

                top = tarfile.TarInfo(prefix)
                top.type = tarfile.DIRTYPE
                top.mode = 0o755
                add(top)
                for p in entries:
                    rel = os.path.relpath(p, src)
                    name = prefix + "/" + rel
                    st = os.lstat(p)
                    ti = tarfile.TarInfo(name)
                    if stat.S_ISLNK(st.st_mode):
                        ti.type = tarfile.SYMTYPE
                        ti.linkname = os.readlink(p)
                        ti.mode = 0o755
                        add(ti)
                    elif stat.S_ISDIR(st.st_mode):
                        ti.type = tarfile.DIRTYPE
                        ti.mode = 0o755
                        add(ti)
                    elif stat.S_ISREG(st.st_mode):
                        ti.mode = 0o755 if st.st_mode & 0o111 else 0o644
                        ti.size = st.st_size
                        with open(p, "rb") as fh:
                            add(ti, fh)
                    else:
                        sys.exit(f"mktar: not a file, directory or link: {rel}")
    os.replace(tmp, out)


if __name__ == "__main__":
    main()

import hashlib
import shutil

from pjdios.common import NX, ROOT

source = (NX / "dm/host/hle_fs.c").read_text()


def cut(a, b):
    if source.count(a) != 1 or source.count(b) != 1:
        raise RuntimeError(f"upstream markers changed: {a}")
    return source[source.index(a) : source.index(b)]


out = ROOT / "private/vfs/upstream.inc"
out.parent.mkdir(exist_ok=True, parents=True)
out.write_text(
    cut("static int64_t img_find(", "// Horizon's file system accessor")
    + cut("static struct dirent *dir_next(", "// The path after the mount name is normalized lexically")
    + cut("typedef struct {\n    DIR *d; char path[1024];", 'HLE_FORCE("_ZN2nn2fs13OpenDirectory')
    + "static int64_t upstream_read(dirh_t *h, DirectoryEntry *ents, int64_t max) { int64_t n = 0;\n"
    + cut("        while (n < max && h->psnap < h->nsnap)", "        *count = n; return RES_OK;")
    + "return n; }\n",
    encoding="utf-8",
)
shutil.copyfile(NX / "LICENSE", ROOT / "private/vfs/LICENSE-NXNative")
print("extracted upstream snippets sha256", hashlib.sha256(out.read_bytes()).hexdigest())

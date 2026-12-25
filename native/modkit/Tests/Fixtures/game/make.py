#!/usr/bin/env python3.14
"""造内核用例的小包：密钥、标题号、内容全是编的。用法 make.py <输出目录>
写出 standard.pkg（多合一 XCI，标准加密）、ticket.pkg（多合一 NSP，更新和 DLC 带票据）、plain.pkg（同一份内容，NCA 已经解密，不用密钥）、keys.txt、expected.json。
expected.json 的 records 是登记表，files 是每个文件的摘要，都由这份脚本自己算，不经过被测的代码。"""
import hashlib, json, random, struct, sys
from pathlib import Path
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

R = random.Random(39)
NODE, BLOCK = 0x4000, 9            # 桶树的节点大小是格式定死的；完整性树的块取 512 字节，包才小
B = 1 << BLOCK
APP, VERSION = 0x0100ABCDEF010000, 0x90000
KEYS = {"header_key": R.randbytes(32)}
for g in (0, 10):
    KEYS[f"key_area_key_application_{g:02x}"] = R.randbytes(16)
    KEYS[f"titlekek_{g:02x}"] = R.randbytes(16)

sha = lambda b: hashlib.sha256(b).digest()
pad = lambda b, n: b + bytes(-len(b) % n)


def aes(mode, key, data, encrypt=True):
    c = Cipher(algorithms.AES(key), mode)
    c = c.encryptor() if encrypt else c.decryptor()
    return c.update(data) + c.finalize()


def ctr(key, upper, offset, data):
    return aes(modes.CTR(upper + (offset >> 4).to_bytes(8, "big")), key, data)


def romfs(files):
    dirs = {""}
    for path in files:
        parts = path.split("/")[:-1]
        dirs |= {"/".join(parts[:i + 1]) for i in range(len(parts))}
    dirs = sorted(dirs)
    parent = lambda p: p.rpartition("/")[0]
    name = lambda p: p.rpartition("/")[2].encode()
    size = lambda p, fixed: fixed + (len(name(p)) + 3 & ~3)
    offsets, at = {}, 0
    for d in dirs: offsets[d] = at; at += size(d, 24)
    entries, at = {}, 0
    for f in sorted(files): entries[f] = at; at += size(f, 32)
    data, where = bytearray(), {}
    order = sorted(files); R.shuffle(order)          # 数据次序与文件表次序无关
    for f in order:
        data += bytes(-len(data) % 16); where[f] = len(data); data += files[f]

    def buckets(n):
        if n < 3: return 3
        if n < 19: return n | 1
        while any(n % d == 0 for d in (2, 3, 5, 7, 11, 13, 17)): n += 1
        return n

    def hashed(up, label):
        h = up ^ 123456789
        for c in label: h = ((h >> 5 | h << 27) & 0xFFFFFFFF) ^ c
        return h

    none = 0xFFFFFFFF
    def table(rows, offs, pack):
        heads = [none] * buckets(len(rows)); out = bytearray()
        for p in rows:
            slot = hashed(offsets[parent(p)] if p else 0, name(p)) % len(heads)
            out += pack(p, heads[slot]) + pad(name(p), 4)
            heads[slot] = offs[p]
        return struct.pack(f"<{len(heads)}I", *heads), bytes(out)

    def after(p, rows, offs):
        same = [q for q in rows if q and parent(q) == parent(p)]
        i = same.index(p) + 1 if p else len(same)
        return offs[same[i]] if i < len(same) else none

    first = lambda d, rows, offs: next((offs[q] for q in rows if q and parent(q) == d), none)
    dh, dm = table(dirs, offsets, lambda d, nxt: struct.pack("<6I", offsets[parent(d)], after(d, dirs, offsets),
                   first(d, dirs, offsets), first(d, sorted(files), entries), nxt, len(name(d))))
    fh, fm = table(sorted(files), entries, lambda f, nxt: struct.pack("<IIQQII", offsets[parent(f)],
                   after(f, sorted(files), entries), where[f], len(files[f]), nxt, len(name(f))))
    data = pad(bytes(data), 16)
    at, head = 0x200 + len(data), [0x50]
    for t in (dh, dm, fh, fm): head += [at, len(t)]; at += len(t)
    return struct.pack("<10Q", *head, 0x200).ljust(0x200, b"\0") + data + dh + dm + fh + fm


def ivfc(image):
    levels = [image]
    for _ in range(5):
        d = levels[0]
        levels.insert(0, b"".join(sha(d[i:i + B].ljust(B, b"\0")) for i in range(0, len(d), B)))
    head, body = struct.pack("<4sIII", b"IVFC", 0x20000, 0x20, 7), bytearray()
    for d in levels:
        body += bytes(-len(body) % B)
        head += struct.pack("<QQII", len(body), len(d), BLOCK, 0); body += d
    return head + bytes(0x20) + sha(levels[0].ljust(B, b"\0")), pad(bytes(body), 0x200)


def part(magic, files):
    names, rows, at = b"", b"", 0
    for n, d in files:
        rows += struct.pack("<QQI", at, len(d), len(names))
        nested = d[:4] == b"HFS0"            # 根分区里的条目：哈希盖住整个子分区头；NCA 只盖前 0x200 字节
        cover = 16 + 64 * int.from_bytes(d[4:8], "little") + int.from_bytes(d[8:12], "little") if nested else min(len(d), 0x200)
        rows += bytes(4) if magic == b"PFS0" else struct.pack("<IQ", cover, 0) + sha(d[:cover])
        names += n.encode() + b"\0"; at += len(d)
    names = pad(names, 0x20)
    return struct.pack("<4sIII", magic, len(files), len(names), 0) + rows + names + b"".join(d for _, d in files)


def fs(kind, encryption, hashes, patch=b"", counter=None):
    row = struct.pack("<HBBB3x", 2, *((1, 2) if kind == "pfs" else (0, 3)), encryption) + hashes.ljust(0xF8, b"\0")
    return row + patch.ljust(0x40, b"\0") + (counter or R.randbytes(8)) + bytes(0xB8)


def pfs_section(files):
    p = part(b"PFS0", files); size = 0x1000
    table = b"".join(sha(p[i:i + size]) for i in range(0, len(p), size))
    start = len(pad(table, 0x200))
    head = sha(table) + struct.pack("<IIQQQQ", size, 2, 0, len(table), start, len(p))
    return dict(fs=fs("pfs", 3, head), data=pad(pad(table, 0x200) + p, 0x200))


def rom_section(files):
    head, body = ivfc(romfs(files))
    return dict(fs=fs("rom", 3, head), data=body)


def tree(entries, end, stride, pack):
    per = 0x3FF0 // stride
    sets = [entries[i:i + per] for i in range(0, len(entries), per)]
    ends = [s[0][0] for s in sets[1:]] + [end]
    out = struct.pack("<IIQ", 0, len(sets), end) + b"".join(struct.pack("<Q", s[0][0]) for s in sets)
    out = out.ljust(NODE, b"\0")
    for i, s in enumerate(sets):
        out += (struct.pack("<IIQ", i, len(s), ends[i]) + b"".join(pack(e) for e in s)).ljust(NODE, b"\0")
    return out


def patch_section(files, base):          # base：本体 RomFS 分区的明文
    head, body = ivfc(romfs(files))
    known, step = {base[i:i + B]: i for i in range(0, len(base) - B + 1, B)}, B
    rows, own = [], bytearray()
    for v in range(0, len(body), step):
        block = body[v:v + step]
        src = known.get(block)
        row = (v, src, 0) if src is not None else (v, len(own), 1)
        if src is None: own += block
        if not (rows and rows[-1][2] == row[2] and row[1] - rows[-1][1] == v - rows[-1][0]): rows.append(row)
    own = pad(bytes(own), B)
    counter = R.randbytes(8); generation = struct.unpack("<I", counter[:4])[0]
    cuts = sorted({0, *(R.randrange(0, len(own), 16) for _ in range(5))}) if own else [0]
    subs = [(o, 0, R.getrandbits(31)) for o in cuts]
    reloc = tree(rows, len(body), 20, lambda e: struct.pack("<QQI", *e))
    sub = tree(subs, len(own) + len(reloc), 16, lambda e: struct.pack("<QII", *e))
    info = struct.pack("<QQ4sIII", len(own), len(reloc), b"BKTR", 1, len(rows), 0) \
        + struct.pack("<QQ4sIII", len(own) + len(reloc), len(sub), b"BKTR", 1, len(subs), 0)
    return dict(fs=fs("rom", 4, head, info, counter), data=own + reloc + sub,
                subs=subs + [(len(own), 0, generation)])


def nca(kind, title, sections, generation=0, ticket=False):
    """返回 (加密的 NCA, 明文 NCA, 票据或 None, NCZ 用的分段)"""
    index = max(generation - 1, 0)
    areas, key, tik = [R.randbytes(16) for _ in range(4)], None, None
    rights = bytes(16)
    key = areas[2]
    if ticket:
        rights = title.to_bytes(8, "big") + bytes(7) + bytes([generation]); key = R.randbytes(16)
        sealed = aes(modes.ECB(), KEYS[f"titlekek_{index:02x}"], key)
        t = bytearray(0x2C0); struct.pack_into("<I", t, 0, 0x10004); t[0x180:0x190] = sealed
        t[0x140:0x140 + 26] = b"Root-CA00000003-XS00000020"; t[0x285] = generation; t[0x2A0:0x2B0] = rights; tik = bytes(t)
    entries, hashes, heads, at, plain, sealed, cuts = b"", b"", b"", 0xC00, bytearray(0xC00), bytearray(0xC00), []
    for s in sections:
        upper = s["fs"][0x140:0x148][::-1]
        entries += struct.pack("<IIQ", at // 0x200, (at + len(s["data"])) // 0x200, 0)
        hashes += sha(s["fs"]); heads += s["fs"]
        subs = s.get("subs") or [(0, 0, None)]
        for i, (off, _, value) in enumerate(subs):
            end = subs[i + 1][0] if i + 1 < len(subs) else len(s["data"])
            up = upper if value is None else upper[:4] + struct.pack(">I", value)
            sealed += ctr(key, up, at + off, s["data"][off:end])
            cuts.append((at + off, end - off, s["fs"][4], key, up + bytes(8)))
        plain += s["data"]; at += len(s["data"])
    old = min(generation, 2)
    head = struct.pack("<4sBBBBQQIIB", b"NCA3", 0, kind, old, 0, at, title, 0, 0x000B0000, generation).ljust(0x30, b"\0")
    head += rights + entries.ljust(0x40, b"\0") + hashes.ljust(0x80, b"\0")
    area = b"".join(areas) if not ticket else bytes(64)
    head += aes(modes.ECB(), KEYS[f"key_area_key_application_{index:02x}"], area)
    head = bytes(0x200) + head.ljust(0x200, b"\0") + heads.ljust(0x800, b"\0")
    hk = KEYS["header_key"]
    sealed[:0xC00] = b"".join(aes(modes.XTS(i.to_bytes(16, "big")), hk, head[i * 0x200:i * 0x200 + 0x200]) for i in range(6))
    plain[:0xC00] = head
    return bytes(sealed), bytes(plain), tik, cuts


def cnmt(kind, title, version, contents):
    ext = {0x80: struct.pack("<QII", APP + 0x800, 0, 0), 0x81: struct.pack("<QII8x", APP, 0, 0),
           0x82: struct.pack("<QII", APP, 0, 0)}[kind]
    out = struct.pack("<QIBBHHHBBBBII", title, version, kind, 0, len(ext), len(contents), 0, 0, 0, 0, 0, 0, 0) + ext
    for data, t in contents: out += sha(data) + sha(data)[:16] + len(data).to_bytes(6, "little") + bytes([t, 0])
    label = {0x80: "Application", 0x81: "Patch", 0x82: "AddOnContent"}[kind]
    return pfs_section([(f"{label}_{title:016x}.cnmt", out + bytes(32))])


def xci(files):
    secure = part(b"HFS0", files)
    root = part(b"HFS0", [("update", part(b"HFS0", [])), ("normal", part(b"HFS0", [])), ("secure", secure)])
    head = bytearray(0x400); head[0x100:0x104] = b"HEAD"
    size = 16 + 3 * 64 + 0x20
    struct.pack_into("<QQ", head, 0x130, 0x400, size); head[0x140:0x160] = sha(root[:size])
    return bytes(head) + root


def image(files):
    """native/runtime/dm/tools/romfs_image.py 的布局。"""
    root = {}
    for path, data in files.items():
        node = root
        for step in path.split("/")[:-1]: node = node.setdefault(step.encode(), {})
        node[path.rpartition("/")[2].encode()] = data
    nodes, body, index, names, i = [(b"", root)], bytearray(), b"", b"", 0
    while i < len(nodes):
        name, node = nodes[i]
        if isinstance(node, dict): row = (len(nodes), len(node), len(names), len(name), 0, 0); nodes += sorted(node.items())
        else: row = (32 + len(body), len(node), len(names), len(name), 1, 0); body += node
        index += struct.pack("<QQIHBB", *row); names += name; i += 1
    index += names
    head = struct.pack("<8sQQQ", b"DMROMFS1", 32 + len(body), len(index), len(nodes))
    return head + body + index, sha(head + index).hex()


def main():
    out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
    text = lambda n: R.randbytes(n // 2) + bytes(n - n // 2)
    base = {f"rom_switch/rom/{d}/{i:02}.farc": text(R.randrange(0, 2500)) for d in ("2d", "sound") for i in range(6)}
    base |= {"rom_switch/rom/pv_db.txt": text(9000), "rom/z.bin": R.randbytes(3000), "rom_switch/empty.bin": b""}
    new = dict(base) | {"rom_switch_dlc/dlc_patch/a.csv": text(1591), "rom_switch/rom/2d/03.farc": text(3000)}
    del new["rom_switch/rom/sound/04.farc"]
    dlcs = {1: {f"rom_switch_dlc/dlc1/{i}.farc": text(R.randrange(1, 900)) for i in range(5)},
            0x1A: {"rom_switch_dlc/dlc26/a.farc": text(777)}, 0x17: {"key.txt": b"14 bytes here."}, 0x18: {"key.txt": b"14 bytes here."}}
    versions = {1: 0x20000, 0x1A: 0, 0x17: 0, 0x18: 0}
    old, exe = rom_section(base), lambda v: pfs_section([("main", text(300)), ("main.npdm", v)])
    odd = dict(fs=bytearray(rom_section({"x": b"delta"})["fs"]), data=bytes(0x200)); odd["fs"][4] = 6   # 用不到的差分包，碰了就会报错
    odd["fs"] = bytes(odd["fs"])
    for mixed in (False, True):
        contents, opened = [], []

        def add(kind, title, version, ncas, ticket):
            made = [(nca(ctype, title & ~0x800 if ctype == 0 else title, sections, 11 if ticket else 0, ticket), ntype)
                    for ctype, ntype, sections in ncas]
            meta = nca(1, title, [cnmt(kind, title, version, [(m[0][0], m[1]) for m in made])], 0)
            contents.extend((sha(m[0][0])[:16].hex() + ".nca", m[0][0]) for m in made)
            contents.extend((m[0][2][0x2A0:0x2B0].hex() + ".tik", m[0][2]) for m in made if m[0][2])
            contents.append((sha(meta[0])[:16].hex() + ".cnmt.nca", meta[0]))
            opened.extend((sha(m[0][0])[:16].hex() + ".nca", m[0][1]) for m in made)
            opened.append((sha(meta[0])[:16].hex() + ".cnmt.nca", meta[1]))

        add(0x80, APP, 0, [(0, 1, [exe(b"1.0.0"), old])], False)
        add(0x81, APP + 0x800, VERSION, [(0, 1, [exe(b"1.0.9"), patch_section(new, old["data"])]), (4, 6, [odd])], mixed)
        for n, files in dlcs.items(): add(0x82, APP + 0x1000 + n, versions[n], [(5, 2, [rom_section(files)])], mixed)
        # 票据按标题号查重：同一个标题的几个 NCA 共用一张
        (out / ("ticket.pkg" if mixed else "standard.pkg")).write_bytes(part(b"PFS0", contents) if mixed else xci(contents))
        if not mixed: (out / "plain.pkg").write_bytes(part(b"PFS0", opened))
    (out / "keys.txt").write_text("".join(f"{k} = {v.hex()}\n" for k, v in KEYS.items()))
    rows = [("romfs", APP + 0x800, VERSION, new)] + [(str(n), APP + 0x1000 + n, versions[n], dlcs[n]) for n in sorted(dlcs)]
    (out / "expected.json").write_text(json.dumps({
        "records": [dict(name=n, title=f"{t:016X}", version=v, bytes=len(image(f)[0]), sha256=sha(image(f)[0]).hex(),
                         index=image(f)[1]) for n, t, v, f in rows],
        "files": {n: {p: sha(d).hex() for p, d in f.items()} for n, _, _, f in rows}}, indent=1, sort_keys=True) + "\n")


main()

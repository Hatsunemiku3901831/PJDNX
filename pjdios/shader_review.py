"""Read-only evidence review of texture query fallbacks."""

import hashlib
import json
import re
import struct
from collections import Counter, defaultdict

from .common import INDEX, INDEX_HASH, NS, MAC_PIN, PIN, PRIVATE, save
from .shader_probe import INPUTS, SPLIT

RESULT = PRIVATE / "shader-probe/result"
NOTE = re.compile(
    r"texture handle ([0-9A-F]+) \(constant buffer (-?\d+), slot (\d+)\) has no type in the answer table, using 2D"
)
PAIR = re.compile(
    rb"LDC\.U64\s+(D\d+\.[xyzw]),\s*buf14\[(\d+)\];\s*\n\s*([A-Z]+(?:\.[A-Za-z0-9]+)?)[^\n]*?handle\(\1\),\s*([A-Za-z0-9_]+);"
)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def spirv_images(data):
    """Minimal SPIR-V reflection for image variable, pointer, descriptor and image types."""
    if len(data) < 20 or len(data) % 4:
        raise ValueError("invalid SPIR-V length")
    words = struct.unpack(f"<{len(data) // 4}I", data)
    if words[0] != 0x07230203:
        raise ValueError("invalid SPIR-V magic")
    names = {}
    types = {}
    variables = {}
    decor = defaultdict(dict)
    i = 5
    while i < len(words):
        size, op = words[i] >> 16, words[i] & 0xFFFF
        if size < 1 or i + size > len(words):
            raise ValueError("malformed SPIR-V instruction")
        x = words[i + 1 : i + size]
        if op == 5 and len(x) >= 2:
            names[x[0]] = struct.pack(f"<{len(x) - 1}I", *x[1:]).split(b"\0", 1)[0].decode("utf-8")
        elif op == 25 and len(x) >= 8:
            types[x[0]] = (
                "image",
                {
                    "dim": x[2],
                    "depth": x[3],
                    "arrayed": x[4],
                    "multisampled": x[5],
                    "sampled": x[6],
                    "format": x[7],
                },
            )
        elif op in (27, 28, 29, 32):
            minimum = {27: 2, 28: 3, 29: 2, 32: 3}[op]
            if len(x) < minimum:
                raise ValueError("truncated SPIR-V type")
            types[x[0]] = ("alias", x[2] if op == 32 else x[1])
        elif op == 59 and len(x) >= 3:
            variables[x[1]] = x[0]
        elif op == 71 and len(x) >= 3 and x[1] in (33, 34):
            decor[x[0]][x[1]] = x[2]
        i += size
    out = []
    for var, tid in variables.items():
        visited = set()
        while tid in types and types[tid][0] == "alias":
            if tid in visited:
                raise ValueError("cyclic SPIR-V type")
            visited.add(tid)
            tid = types[tid][1]
        if tid in types and types[tid][0] == "image":
            out.append(
                {
                    "name": names.get(var),
                    "binding": decor[var].get(33),
                    "set": decor[var].get(34),
                    "image": types[tid][1],
                }
            )
    return out


def _asm_pairs(text, absolute):
    matches = []
    for m in PAIR.finditer(text):
        matches.append(
            {
                "buf14_byte_offset": int(m[2]),
                "operation": m[3].decode(),
                "dimension": m[4].decode(),
                "load_offset": absolute + m.start(),
                "op_offset": absolute + m.start(3),
            }
        )
    return matches


def _bnsh_source(data, key, job_code):
    if data[:8] != b"BNSH\0\0\0\0" or data[0x60:0x64] != b"grsc":
        raise ValueError("unsupported BNSH")
    n, pvar = struct.unpack_from("<IQ", data, 0x7C)
    if n != 1:
        raise ValueError("unexpected variation count")
    program = struct.unpack_from("<Q", data, pvar + 0x10)[0]
    stage = struct.unpack_from("<Q", data, program + 8 + 8 * 4)[0]
    ctl_at, code_at, code_len, ctl_len = struct.unpack_from("<QQII", data, stage + 8)
    if (
        ctl_at + ctl_len > len(data)
        or code_at + code_len > len(data)
        or ctl_len < 0x880
        or code_len < 0x30
    ):
        raise ValueError("BNSH stage exceeds file")
    ctl = data[ctl_at : ctl_at + ctl_len]
    code = data[code_at : code_at + code_len]
    if ctl[:4] != b"\x34\x12\x76\x98":
        raise ValueError("invalid stage control")
    n = struct.unpack_from("<I", ctl, 0x20)[0]
    n = n if 0x760 <= n < 0x880 else 0x880
    if digest(ctl[:n] + code)[:16] != key or code[0x30:] != job_code:
        raise ValueError("BNSH stage does not match job")
    pos = ctl.find(b"!!NVfp5.0")
    end = ctl.find(b"\0", pos)
    if pos < 0 or end < 0:
        raise ValueError("missing embedded fragment assembly")
    return {
        "control_offset": ctl_at,
        "code_offset": code_at,
        "assembly_offset": ctl_at + pos,
        "assembly_sha256": digest(ctl[pos:end]),
        "pairs": _asm_pairs(ctl[pos:end], ctl_at + pos),
    }


def _expected_spirv_type(kind):
    dim = {1: 0, 2: 5, 3: 1, 4: 2, 5: 3}.get(kind & 255)
    if dim is None:
        return None
    return {"dim": dim, "arrayed": int(bool(kind & 256)), "multisampled": int(bool(kind & 512))}


def review():
    report_path = RESULT / "report.json"
    jobs_path = RESULT / "jobs.json"
    rb = report_path.read_bytes()
    jb = jobs_path.read_bytes()
    report = json.loads(rb)
    jobs = json.loads(jb)
    if report.get("nxnative") not in (PIN, MAC_PIN) or len(jobs) != 808 or len(report["entries"]) != 808:
        raise ValueError("unexpected translation report")
    job_map = {j["key"]: j for j in jobs}
    if len(job_map) != 808 or set(job_map) != set(report["entries"]):
        raise ValueError("translation keys differ")
    for path, expected in INPUTS.items():
        if report["inputs"].get(path) != expected or digest((SPLIT / path).read_bytes()) != expected:
            raise ValueError("pinned split inputs differ")
    base_index = INDEX.read_bytes()
    if digest(base_index) != INDEX_HASH:
        raise ValueError("JP index differs")
    index = json.loads(base_index)
    if index.get("titleId") != "0100F3100DA46000" or index.get("gameVersion") != "1.0.8":
        raise ValueError("wrong baseline")
    indexed = {x["path"]: x for x in index["files"]}
    mapping = {}
    for line in (SPLIT / "tables/shader_map.tsv").read_text("utf-8").splitlines():
        if not line or line.startswith("#") or line.startswith("package\t"):
            continue
        parts = line.split("\t")
        if len(parts) != 5 or parts[3] in mapping:
            raise ValueError("bad shader map")
        mapping[parts[3]] = parts
    if set(mapping) != set(job_map):
        raise ValueError("incomplete shader map")
    result = []
    stats = Counter()
    modules = 0
    for key, entry in report["entries"].items():
        job = job_map[key]
        if not re.fullmatch(r"[0-9a-f]{16}", key) or job["code"] != f"code/{key}.bin":
            raise ValueError("invalid shader key or code path")
        spv = (RESULT / "spirv" / f"{key}.spv").read_bytes()
        meta = (RESULT / "spirv" / f"{key}.res.json").read_bytes()
        msl = (RESULT / "msl" / f"{key}.metal").read_bytes()
        if (
            digest(spv) != entry["spirv_sha256"]
            or digest(meta) != entry["resources_sha256"]
            or digest(msl) != entry["msl_sha256"]
        ):
            raise ValueError(f"{key}: translated output hash differs")
        res = json.loads(meta)
        if res["key"] != key or res["stage"] != entry["stage"] or res["notes"] != entry["notes"]:
            raise ValueError(f"{key}: metadata mismatch")
        images = spirv_images(spv)
        by_binding = defaultdict(list)
        for item in images:
            if item["set"] == 0:
                by_binding[item["binding"]].append(item)
        fallback = {}
        for note in entry["notes"]:
            match = NOTE.fullmatch(note)
            if match:
                handle, bank, slot = int(match[1], 16), int(match[2]), int(match[3])
                if handle in fallback:
                    raise ValueError("duplicate fallback")
                fallback[handle] = (bank, slot, note)
        for resource in res["textures"]:
            candidates = by_binding.get(resource["binding"], [])
            predicted = _expected_spirv_type(resource["type"])
            matched = len(candidates) == 1
            compatible = (
                matched
                and predicted is not None
                and all(candidates[0]["image"][k] == v for k, v in predicted.items())
            )
            kind = "fallback" if resource["handle"] in fallback else "nonfallback"
            stats[kind + "_textures"] += 1
            stats[kind + "_matched" if matched else kind + "_unmapped"] += 1
            if matched:
                stats[
                    kind + "_dim_array_ms_match" if compatible else kind + "_dim_array_ms_mismatch"
                ] += 1
        modules += 1
        if not fallback:
            continue
        if job["tex"] or not job["no_facts"] or job["stage"] != "ps":
            raise ValueError("fallback job assumptions changed")
        m = mapping[key]
        src = m[4]
        source = re.fullmatch(r"(/shader/[A-Za-z0-9_./-]+\.bnsh)#BNSH@0x0#var0", src)
        if not source or ".." in source[1].split("/"):
            raise ValueError("unsupported source mapping")
        rel = "game/romfs" + source[1]
        asset = indexed.get(rel)
        if not asset:
            raise ValueError("source BNSH not in baseline index")
        blob = (NS / rel).read_bytes()
        if len(blob) != asset["bytes"] or digest(blob) != asset["sha256"]:
            raise ValueError("source BNSH hash differs")
        jobcode = (RESULT / job["code"]).read_bytes()
        evidence = _bnsh_source(blob, key, jobcode)
        rows = []
        for handle, (bank, slot, note) in sorted(fallback.items()):
            tex = [t for t in res["textures"] if t["handle"] == handle and t["cbuf_slot"] == bank]
            if len(tex) != 1:
                raise ValueError("fallback resource ambiguous")
            t = tex[0]
            im = by_binding.get(t["binding"], [])
            bind = [x for x in entry["bindings"] if x.get("kind") == "tex" and x.get("reg") == slot]
            source_hits = [x for x in evidence["pairs"] if x["buf14_byte_offset"] == slot * 8]
            rows.append(
                {
                    "handle_hex": f"{handle:X}",
                    "cbuf": bank,
                    "slot": slot,
                    "note": note,
                    "translator_resource": t,
                    "spirv": im,
                    "msl_texture_bindings": bind,
                    "source_ordinal_byte_offset": slot * 8,
                    "source_evidence": source_hits,
                    "evidence_scope": "BNSH stage text states dimension; buf14 offset to logical slot uses ordinal correspondence, not a verified runtime binding",
                    "source_dimension_set": sorted({x["dimension"] for x in source_hits}),
                    "translated_spirv_matches_source_2d": bool(
                        source_hits
                        and all(x["dimension"] == "2D" for x in source_hits)
                        and len(im) == 1
                        and im[0]["image"]["dim"] == 1
                        and im[0]["image"]["arrayed"] == 0
                        and im[0]["image"]["multisampled"] == 0
                    ),
                    "actual_runtime_texture_type": "unknown",
                }
            )
        result.append(
            {
                "key": key,
                "stage": entry["stage"],
                "package_index": int(m[1]),
                "bnsh_path": rel,
                "bnsh_sha256": asset["sha256"],
                "stage_identity": "control/code key and probe code match",
                "bnsh": evidence,
                "gaps": rows,
            }
        )
    if modules != 808 or len(result) != 7 or sum(len(x["gaps"]) for x in result) != 23:
        raise ValueError("fallback census changed")
    return {
        "format": "shader-review/1",
        "scope": "offline evidence, no shader retranslation",
        "input_report_sha256": digest(rb),
        "input_jobs_sha256": digest(jb),
        "jp_index_sha256": INDEX_HASH,
        "all_modules": modules,
        "reflection_comparison": dict(stats),
        "fallback_shaders": len(result),
        "fallback_gaps": sum(len(x["gaps"]) for x in result),
        "shaders": result,
    }


def main():
    data = review()
    out = PRIVATE / "shader-review/report.json"
    save(out, data)
    print(json.dumps({k: v for k, v in data.items() if k != "shaders"}, indent=2))


if __name__ == "__main__":
    main()

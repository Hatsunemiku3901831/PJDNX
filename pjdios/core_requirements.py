"""144-song static scope audit. Only read fixed declarations and pre-existing plaintext."""

import re
import tomllib
from collections import Counter, defaultdict
from hashlib import sha256

from pjdios.common import NS, PRIVATE, STEAM, canonical, digest, read, require, save
from pjdios.module_probe import farc, properties

HERE = PRIVATE / "core-review"
CORE = STEAM / "EdenProject_Core"
JP = NS / "assets/game/romfs/rom"
FINAL = PRIVATE / "products/ensemble/MOD"
BASE = PRIVATE / "products/modules/MOD"
NAMES = (
    "se_name",
    "slide_name",
    "slidertouch_name",
    "chainslide_failure_name",
    "chainslide_first_name",
    "chainslide_sub_name",
    "chainslide_success_name",
)


def run():
    selection = read(PRIVATE / "MOD/experiments/modules.json")["packs"]
    parent = read(BASE / "manifest.json")
    final = read(FINAL / "manifest.json")
    fid = digest(FINAL / "manifest.json")
    mid = digest(BASE / "manifest.json")
    require(
        len(selection) == 144
        and selection == parent["packs"] == final["packs"]
        and final["coreAudio"]["parent"] == mid,
        "not the reviewed 144-song selection",
    )
    data = read(PRIVATE / "MOD/reports/modules-readback.json")
    voices = read(PRIVATE / "MOD/reports/ensemble-readback.json")
    parity = read(PRIVATE / "probe/source-parity.json")
    require(
        data["manifest"] == mid and voices["manifest"] == parity["manifest"] == fid,
        "product reports need matching manifests",
    )
    for f in ("catalog/songs.json", "romfs/rom_switch/rom/pv_db.txt"):
        require(digest(FINAL / f) == final["files"][f]["sha256"], f)
    rea = read(HERE / "rea.json")
    conf = tomllib.loads((CORE / "config.toml").read_text("utf8"))
    require(set(conf["dll"]) == rea.keys(), "Core version changed")
    for dll, item in rea.items():
        require(digest(CORE / dll) == item["sha256"], dll)
    source_ids = {}
    for name in ("EdenProject_Core", "EdenProject_Module"):
        b = (STEAM / name / "rom/mod_pv_db.txt").read_bytes()
        source_ids[name] = {int(x) for x in re.findall(rb"(?m)^pv_(\d+)\.", b)}
    items = {x["slot"]: x for x in read(FINAL / "catalog/songs.json")}
    db = defaultdict(dict)
    for x in (FINAL / "romfs/rom_switch/rom/pv_db.txt").read_text("utf8").splitlines():
        m = re.fullmatch(r"pv_(\d+)\.([^=]+)=(.*)", x)
        if m and int(m[1]) in items:
            db[int(m[1])][m[2]] = m[3]
    lyrics = {
        (s["pack"].lower(), s["pv"]): s for s in read(PRIVATE / "lyric-sources/report.json")["songs"]
    }
    backing = {p.name.lower(): p for p in STEAM.glob("Eden*") if p.is_dir()}
    refs = defaultdict(dict)
    for key in {ch["id"].rsplit("-", 1)[0] for ch in selection}:
        path = backing[key] / "rom/mod_pv_db.txt"
        src = digest(path)
        for line in path.read_text("utf-8-sig").splitlines():
            m = re.fullmatch(r"pv_(\d+)\.([^=]+)=(.*)", line)
            if m and m[2] in (*NAMES, "sabi.start_time", "sabi.play_time"):
                refs[key, int(m[1])][m[2]] = m[3]
        require(src == next(v["db_sha256"] for k, v in lyrics.items() if k[0] == key), key)
    original, requirements, fx, motions = set(), Counter(), Counter(), Counter()
    external = {}
    high = []
    extra = []
    markers = defaultdict(list)
    total_ogg = 0
    for ch in selection:
        slot = ch["slot"]
        n = ch["id"]
        key, pv = n.rsplit("-", 1)
        pv = int(pv)
        original.add(pv)
        folder = PRIVATE / "MOD/ready/songs" / n
        docs = {k: read(folder / k) for k in ("pack.json", "songs.json", "files.json")}
        require(sha256(canonical(docs)).hexdigest() == ch["lock"], n)
        p = docs["pack.json"]
        s = items[slot]
        require(s["key"] == f"{n}/pv-{pv}" and s["background"] == "static-cover-test", n)
        info = lyrics[key, pv]
        require(info["db_sha256"] == p["sourceSha256"], n)
        retained = {
            k: v for k, v in db[slot].items() if k in (*NAMES, "sabi.start_time", "sabi.play_time")
        }
        require(
            retained == refs[key, pv] and all(f"sabi.{k}_time" in retained for k in ("start", "play")),
            "sound or preview metadata mismatch " + n,
        )
        if info["referenced_external_jp_different_or_only"]:
            require(digest(backing[key] / "rom/lyrics.txt") == info["external_sha256"], n)
            external[n] = info["referenced_external_jp_different_or_only"]
        requirements.update(p["requires"])
        for k, v in db[slot].items():
            if k in NAMES:
                fx[v] += 1
            elif k.startswith("motion"):
                motions[v] += 1
            elif k in ("pre_play_script", "mdata.flag"):
                markers[k].append([pv, slot, v])
            elif k.endswith("pv_costume") and int(v) > 400:
                actor = k.rsplit(".", 1)[0]
                high.append(
                    [pv, slot, db[slot].get(actor + ".chara"), int(v), actor + ".costume" in db[slot]]
                )
        if "movie_pv_type" not in db[slot]:
            markers["movie_pv_type_absent"].append([pv, slot])
        for name, desc in s["charts"].items():
            if desc["edition"]:
                extra.append([pv, slot, name, desc["edition"]])
        for src, target in s["resources"].items():
            if src.endswith(".ogg"):
                require(digest(backing[key] / src) == final["files"]["romfs/" + target]["sha256"], src)
                total_ogg += 1
    require(len(original) == 144 and len(items) == 144, "unexpected duplicate")
    for voice in voices["voices"]:
        f = "rom/sound/song/" + voice["file"]
        require(
            digest(CORE / f) == voice["sha256"] == final["files"]["romfs/rom_switch/" + f]["sha256"], f
        )
    jp_lines = (NS / "game/romfs/rom_switch/rom/pv_db.txt").read_bytes().splitlines()
    jp_motion = {k: sum(x.endswith(b"=" + k.encode()) for x in jp_lines) for k in motions}
    poses = tomllib.loads((CORE / "rom/gm_module_pose_tbl.toml").read_text("utf8"))
    require(
        not any(ids & original for ids in source_ids.values()), "unexpected Core or Module collision"
    )
    report = {
        "scope": "data correspondence only; no PC or guest execution",
        "ensemble": fid,
        "modules": mid,
        "songs": len(items),
        "gm": data["gmAfter"],
        "stats": data["stats"],
        "core_version": conf["version"],
        "config_sha": digest(CORE / "config.toml"),
        "core_audio": voices["voices"],
        "additional_ogg": total_ogg,
        "source_parity": parity["counts"],
        "requires": dict(requirements),
        "new_song_intersections": {k: sorted(ids & original) for k, ids in source_ids.items()},
        "extra_editions": extra,
        "external_different_by_pv": external,
        "markers": dict(markers),
        "motions": dict(motions),
        "base_motion_refs": jp_motion,
        "costumes_high": high,
        "sabi_and_effect_groups_retained": len(original),
        "core_pose_entries": {str(k): poses.get(str(k)) for k in (2149, 2004, 342)},
        "sound_keys": dict(fx),
        "audio_data": compare_effects(fx),
    }
    save(HERE / "audit.json", report)
    print(fid, len(items), total_ogg, len(external), sum(map(len, external.values())), len(extra))


def compare_effects(selected):
    checks = {}
    for kind, which in (
        ("button", ("01_button1", "05_button5", "41_button9", "43_button11")),
        ("slide_long", ("slide_long02a", "slide_button08", "slide_ng03", "slide_ok03")),
    ):
        data = farc((CORE / f"rom/sound/{kind}.farc").read_bytes())
        jp = JP / f"sound/{kind}.farc.unpacked"
        a = properties(data["property.txt"])
        b = properties((jp / "property.txt").read_bytes())
        for name in which:
            (prefix,) = [k[:-4] for k, v in a.items() if k.endswith(".name") and v == name]
            row = {k: v for k, v in a.items() if k.startswith(prefix)}
            require(row == {k: v for k, v in b.items() if k.startswith(prefix)}, name)
            f = row[prefix + "file_name"]
            sha = sha256(data[f]).hexdigest()
            require(sha == digest(jp / f), f)
            checks[name] = dict(sha256=sha, properties=row)
    for table, keys in (("btn", ("1", "4", "6", "8")), ("chainslide", ("0",))):
        name = f"gm_{table}_se_tbl.farc"
        src = CORE / "rom" / name
        (member,) = farc(src.read_bytes()).items()
        path = JP.parent / "rom_ps4/rom" if table == "btn" else JP
        a = properties(member[1])
        b = properties((path / (name + ".unpacked") / member[0]).read_bytes())
        rows = [f"{table}_se.{k}." for k in keys]
        left = {k: v for k, v in a.items() if k.startswith(tuple(rows))}
        require(left and left == {k: v for k, v in b.items() if k.startswith(tuple(rows))}, name)
        checks[name] = dict(
            rows=rows, matched_fields=len(left), fingerprint=sha256(canonical(left)).hexdigest()
        )
    require(set(selected) - checks.keys() == {"slide_se13", "slide_windchime"}, "new sound names")
    se = JP / "sound/slide_se.farc.unpacked"
    wind = JP / "sound/slide_windchime.farc.unpacked"
    require(
        b"=slide_windchime"
        in (JP / "gm_slidertouch_se_tbl.farc.unpacked/gm_slidertouch_se_id.bin").read_bytes(),
        "missing JP windchime table",
    )
    checks["slide_se13"] = dict(jp_only_sha256=digest(se / "slide_se13.diva"))
    checks["slide_windchime"] = dict(jp_set={p.name: digest(p) for p in wind.glob("*.diva")})
    return checks


if __name__ == "__main__":
    run()

"""Create one offline, searchable view of the exact EDAN audit and Windows candidate."""

import csv
from collections import Counter
from html import escape

from .common import PRIVATE, PROFILE, ROOT, digest, read, require, save, stage
from .fixed import BUILD, MOD, validate_output
from .timeline import render

DEST = PRIVATE / "windows-report"
MESSAGES = {
    "USM needs independently validated video or static cover": "原始 USM 待适配",
    "active charts rejected": "活动谱面需复核",
    "active resource missing": "本包未找到引用资源",
    "alternate audio or declaration needs review": "另唱声明或音轨需核对",
    "catalog extraction rejected": "目录字段需适配",
    "duplicate or unparsed catalog records": "重复或未解析记录",
    "identity or title conflict review": "编号或标题冲突",
    "individual cover missing": "本包缺独立封面",
    "package code dependency review": "含未移植的 PC 代码依赖",
}


def line_status(source, lyric, test):
    if test:
        hints = ["封面背景"]
        if source["pv"] in (1277, 1598):
            hints.append("RIN 10451 缺 UNA 模型与菜单，未实现指定衣装")
        if source["pv"] == 1308:
            hints.append("LUK 10454 未找到同号衣装，未实现指定衣装")
        if source["pv"] == 827:
            hints.append("保留预播放和特殊模式顺序，未见顺序完全相同的日版谱")
    else:
        hints = [MESSAGES.get(s, s) for s in source["reasons"]]
    if lyric:
        if lyric.get("external_rows"):
            hints.append(
                "使用内嵌日文，另有 lyrics.txt，优先关系未知"
                if test
                else "另有 lyrics.txt，优先关系未知"
            )
        if lyric.get("overlong"):
            hints.append("存在超长歌词，需分语言验证")
        if lyric.get("issues") and not lyric.get("external_rows") and not test:
            hints.append("歌词解析需复核")
    return " · ".join(hints) or "尚未选用"


def hold_table():
    with (PROFILE / "held-songs.tsv").open(encoding="utf8", newline="") as f:
        data = list(csv.DictReader(f, delimiter="\t"))
    result = {(row["pack"], int(row["pv"])): row for row in data}
    require(len(result) == len(data), "duplicate suspended song")
    return result


def collect():
    held = hold_table()
    audit = read(PRIVATE / "eligibility/report.json")
    inventory = PRIVATE / "eden/inventory.json"
    core = read(PRIVATE / "core/audit.json")
    require(
        audit["inventory_sha256"] == core["inventory_sha256"] == digest(inventory), "stale EDAN scan"
    )
    control = read(MOD / "reports/expanded-readback.json")
    validate_output(BUILD / "expanded/MOD", control["manifest"])
    tracks = read(MOD / "reports/modules-readback.json")
    validate_output(BUILD / "modules/MOD", tracks["manifest"])
    specials = {c["slot"]: c.get("requires", []) for c in read(BUILD / "modules/MOD/catalog/songs.json")}
    voices = read(MOD / "reports/ensemble-readback.json")
    require(voices["parent"] == tracks["manifest"], "Core trial does not match cover test")
    validate_output(BUILD / "ensemble/MOD", voices["manifest"])
    alternates = {}
    for r in voices["voices"]:
        alternates.setdefault(r["pv"], []).append(r["file"])
    lyrics = {(r["pack"], r["pv"]): r for r in read(PRIVATE / "lyrics/probe.json")["catalogs"]}
    tests = {r["key"]: r for r in tracks["entries"]}
    groups = Counter()
    records = []
    for item in audit["records"]:
        group, pv = item["package"], item["pv"]
        key = f"{group.lower()}-{pv}/pv-{pv}"
        experiment = tests.pop(key, None)
        extra = specials[experiment["slot"]] if experiment else []
        labels = {
            "jp-long-lyric-observer-17": "日文长行缓冲",
            "eden-selected-costumes": "Module 服装试验，模型显示未验证",
            "eden-movie-costume": "沿用原电影曲的服装建议，映射到同角色的 GUMI 或 IA",
            "inline-jp-long-lyrics": "仅核对日文路径",
            "reviewed-empty-time": "原谱保留空段 TIME 回退，重试未在游戏验证",
            "retained-mode-select": "保留原 Normal 模式切换",
            "retained-header-16030121": "保留原 Hard 头与声明差异",
            "sprite-background-to-jacket": "背景精灵换成本曲封面，仅加入画面启动指令",
            "edit-scene-to-jacket": "Edit 画面替换，保留谱面玩法指令",
            "x-scene-to-jacket": "X 场景替换，保留原谱模式、节拍、歌词和淡出指令",
            "equivalent-lyric-indices": "歌词等值重编号",
            "conflicting-easy-zero-test": "Easy 声明冲突，因无文件沿用原表 0，仅 Hard 与 Extreme",
            "original-target-geometry": "原始曲线参数复核",
        }
        voice = alternates.pop(pv, None) if group == "EdenProject_Core" else None
        name = item["names"].get("song_name", "") or item["names"].get("song_name_en", "")
        groups[group] += 1
        lyric = lyrics.get((group, pv))
        reason = held.pop((group, pv)) if group.endswith("Pack") and experiment is None else None
        hold = reason["reason"] if reason else ""
        active = item["active_difficulties"]
        counts = [
            f"{short}×{active[long]}"
            for long, short in (("easy", "E"), ("normal", "N"), ("hard", "H"), ("extreme", "EX"))
            if active.get(long, "0").isdigit() and int(active[long])
        ]
        records.append(
            {
                "pack": group,
                "pv": pv,
                "title": name or "未声明曲名",
                "names": sorted(set(item["names"].values())),
                "slot": experiment["slot"] if experiment else None,
                "active": "  ".join(counts) or "—",
                "coreVoice": voice,
                "hold": hold,
                "evidence": reason["evidence"] if reason else "",
                "extra": extra,
                "note": (
                    f"增加 {len(voice)} 条另唱，原主音轨保留。其余 Core 修改待核对"
                    if voice
                    else " · ".join(
                        x
                        for x in [
                            hold,
                            *(labels[c] for c in extra),
                            line_status(item, lyric, experiment),
                        ]
                        if x
                    )
                ),
                "hints": [
                    s.split("=", 1)[0][:170]
                    for s in (item["catalog_error"], item["charts"].get("error"))
                    if s
                ],
                "alternate": experiment["alternates"] if experiment else None,
            }
        )
    require(
        not held and not tests and not alternates and len(records) == audit["declarations"],
        "missing readback record",
    )
    return tracks, groups, records, voices["manifest"]


def table_row(row):
    def esc(value):
        return escape(str(value), quote=True)

    selected = row["slot"] is not None
    state = 2 if row.get("coreVoice") else 3 if row.get("extra") else int(selected)
    status = (
        "<span>待处理</span>",
        '<span class="ok">封面测试</span>',
        '<span class="ok">另唱测试</span>',
        '<span class="ok">扩展测试</span>',
    )[state]
    details = "<br>".join(esc(r) for r in row["hints"])
    if row.get("evidence"):
        details = "<small>核对位置　" + esc(row["evidence"]) + "</small>" + details
    note = esc(row["note"])
    if details:
        note = f"<details><summary>{note}</summary>{details}</details>"
    listen = (
        f'<a class="listen" href="listen.html#{int(row["slot"])}">试听与时序 ↗</a>' if selected else ""
    )
    if state == 2:
        listen = "".join(
            f'<small>{esc(name)}</small><audio controls preload="none" aria-label="Core 另唱 {esc(name)}" '
            'src="../products/ensemble/MOD/romfs/rom_switch/rom/sound/song/' + esc(name) + '"></audio>'
            for name in row["coreVoice"]
        )
    return (
        f'<tr data-pack="{esc(row["pack"])}" data-state="{state}" '
        f'data-alias="{esc(" ".join(row["names"]))}"><td>{status}</td>'
        f"<td>{row['pv']}</td><td>{row['slot'] or '—'}</td><td><b>{esc(row['title'])}</b>"
        f"<small>{esc(row['pack'])}</small>{listen}</td><td>{esc(row['active'])}</td><td>{note}</td></tr>"
    )


def main():
    tracks, groups, records, manifest = collect()
    template = (ROOT / "tools/catalog.html").read_text("utf8")
    cells = {
        "COUNT": len(records),
        "PACKS": len(groups),
        "ORIGINAL": tracks["gmBefore"],
        "AFTER": tracks["gmAfter"],
        "HASH": manifest[:16],
        "SONGS": tracks["stats"]["songs"],
        "CHARTS": tracks["stats"]["charts"],
        "ALTS": tracks["stats"]["alternateTracks"],
        "CORE": sum(bool(r["coreVoice"]) for r in records),
        "HOLD": sum(bool(r["hold"]) for r in records),
        "ALLNEW": sum(n for name, n in groups.items() if name.endswith("Pack")),
        "VOICES": sum(len(r["coreVoice"] or []) for r in records),
        "MORE": sum(bool(r["extra"]) for r in records),
        "MAIN": sum(bool(r["slot"]) and not r["extra"] for r in records),
    }
    require(
        cells["MAIN"] + cells["MORE"] == cells["SONGS"] == cells["ALLNEW"] - cells["HOLD"],
        "song subtotals differ",
    )
    for key, val in cells.items():
        template = template.replace("@" + key + "@", escape(str(val)))
    options = "".join(
        f'<option value="{escape(k)}">{escape(k)} · {v}</option>' for k, v in sorted(groups.items())
    )
    rows = "".join(
        table_row(r) for r in sorted(records, key=lambda r: (r["slot"] or 10000, r["pack"], r["pv"]))
    )
    with stage(DEST) as output:
        render(output, records)
        with (output / "remaining.tsv").open("w", encoding="utf-8-sig", newline="") as fp:
            writer = csv.writer(fp, delimiter="\t")
            writer.writerow(["来源包", "原 PV", "曲名", "优先核查", "核对位置", "原始审计"])
            for r in records:
                if r["hold"]:
                    title = r["title"]
                    writer.writerow(
                        [
                            r["pack"],
                            r["pv"],
                            "'" + title if title.startswith(("=", "+", "-", "@")) else title,
                            r["hold"],
                            r["evidence"],
                            " | ".join(r["hints"]),
                        ]
                    )
        (output / "index.html").write_text(
            template.replace("@OPTIONS@", options).replace("@ROWS@", rows), encoding="utf8", newline="\n"
        )
        save(
            output / "records.json",
            {"manifest": manifest, "songsManifest": tracks["manifest"], "records": records},
        )
    print(
        f"{len(records)} source records / {tracks['stats']['songs']} in cover test: {DEST / 'index.html'}"
    )


if __name__ == "__main__":
    main()

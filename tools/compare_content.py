#!/usr/bin/env python3
"""构建、逐文件核对或删除一次设备 MOD 对照运行。"""

import argparse
from datetime import UTC, datetime
from fractions import Fraction
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pjdios import cn_art, cn_font, cover, device, eden_preset, ios, modkit, song_import
from pjdios.common import PRIVATE, WORK, canonical, digest, inventory, read, require
from pjdios.media import FFMPEG, FFPROBE
from tools import build_edan

INPUTS = PRIVATE / "devmods/inputs"
RUNS = WORK / "devmods/runs"
ROOTS = {"eden144": "preset/MOD", **{key: f"{key}/content" for key in ("dingzhen", "doatz", "both", "jp")}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("build", "check", "drop", "device", "library"):
        sub = commands.add_parser(command)
        sub.add_argument("name", type=run_path)
        if command == "build":
            sub.add_argument("--fresh-movies", action="store_true")
        if command == "check":
            sub.add_argument("--allow", choices=["movies", "source-pv"])
            sub.add_argument("reference", type=run_path, nargs="?", default="base")
    sub = commands.add_parser("layer")
    sub.add_argument("layer", type=Path)
    sub.add_argument("reference", type=Path)
    args = parser.parse_args()
    if args.command == "build":
        build(args.name, fresh_movies=args.fresh_movies)
    elif args.command == "check":
        return check(args.name, args.reference, allow=args.allow)
    elif args.command == "device":
        return check_device(args.name)
    elif args.command == "library":
        return check_library(args.name)
    elif args.command == "layer":
        return check_layer(args.layer, args.reference)
    else:
        if args.name.name.casefold() == "base":
            parser.error("不能删除基准 base")
        shutil.rmtree(args.name)
        cache = movie_cache(args.name)
        if cache.is_dir():
            shutil.rmtree(cache)


def run_path(name):
    if name in ("", ".", "..") or "/" in name:
        raise argparse.ArgumentTypeError("请指定单个运行目录名")
    return RUNS / name


def files(root):
    return {path: ((root / path).stat().st_size, digest(root / path))
            for path in sorted(inventory(root), key=str.encode)}


def movie_cache(run):
    return PRIVATE / "media" / ("devmods-" + run.name)


def check_device(run):
    run.mkdir()
    eden_preset.OUTPUT = RUNS / "base" / ROOTS["eden144"]
    base, mod = run / "base", run / "diva/MOD"
    device.base(base, INPUTS / "ledger.json")
    manifest = device.preset(mod.parent)
    ledger = read(base / "base.json")["ledger"]
    for key in ("both", "dingzhen"):
        root = run / key
        root.mkdir()
        with TemporaryDirectory(dir=root) as scratch:
            pending = modkit.call("edan-mods-discover", dict(mods=str(INPUTS / key), scratch=scratch))["pending"]
            songs = [dict(id=row["pid"], original=row["pv"]) for row in pending]
            plan = modkit.call("device-allocate", dict(base=str(base), ledger=ledger, songs=songs))
            converted = modkit.call("device-convert", dict(scratch=scratch, pending=pending, songs=plan["songs"],
                                                           media=str(song_import.MEDIA), movies=str(Path(scratch) / "movies")))
            modkit.call("device-compose", dict(base=str(base), mod=str(mod), out=str(root / "layer"),
                                                scratch=scratch, **converted))
        subprocess.run(["/bin/cp", "-cpR", mod / "romfs", root / "overlay"], check=True)
        shutil.copytree(root / "layer/romfs", root / "overlay", dirs_exist_ok=True)

    diva = files(mod)
    cn = Path("romfs/rom_switch_cn/rom/2d")
    copies = {"romfs/" + path for path in cover.SPRITES["copies"]}
    extra = {str(cn / cn_art.DB), str(cn / cn_art.TMB), str(cn_font.FONTMAP)} | copies
    sprite = cn_art.JP / cn_art.DB
    expected = files(eden_preset.OUTPUT) | dict.fromkeys(extra)
    errors = device_diffs(diva, expected, ignore=extra | {str(sprite), "rules/active.json", "manifest.json"})
    failed = device_result("diva", errors, f"{len(diva)} files {manifest}")
    for key in ("both", "dingzhen"):
        root = run / key
        overlay = files(root / "overlay")
        reference = files(RUNS / "base" / ROOTS[key] / "MOD/romfs")
        if key == "both":
            failed |= device_result("both overlay", device_diffs(overlay, reference), f"{len(overlay)} files")
            layer = files(root / "layer/romfs")
            errors = {p: "same as diva" for p, value in layer.items() if diva.get("romfs/" + p) == value}
            failed |= device_result("both minimal", errors, f"{len(layer)} files")
        else:
            differ = {str(p.relative_to("romfs")) for p in (sprite, cn / cn_art.DB, *map(Path, copies))}
            errors = device_diffs(overlay, reference, differ=differ)
            try:
                rows = (root / "layer/tables/roster.tsv").read_text().splitlines()
                slots = [int(row.split("\t")[0]) for row in rows]
                cover.check_extension(root / "overlay", slots, wide=True, from_jp=False, previews=0)
            except (OSError, ValueError) as exc:
                errors["overlay"] = str(exc)
            failed |= device_result("dingzhen overlay", errors, f"{len(differ)} differ")
    failed |= device_tables(run / "both/layer/tables")
    return int(failed)


def device_diffs(here, there, *, ignore=(), differ=()):
    errors = {}
    for name in sorted(here.keys() | there.keys(), key=str.encode):
        if name not in here:
            errors[name] = "missing"
        elif name not in there:
            errors[name] = "extra"
        elif name in differ and here[name] == there[name]:
            errors[name] = "expected different bytes"
        elif name not in ignore and name not in differ and here[name] != there[name]:
            errors[name] = "bytes differ"
    return errors


def device_tables(folder):
    src = PRIVATE / "mac/ios/edan-1085/src/dm"
    header = (src / "host/pjd_eden_catalog.h").read_text()
    font = (src / "gfx/nvn/PJDFont.inc").read_text()
    catalog = header.split("pjd_eden_extra[] = {")[1].split("};")[0]
    rows = re.findall(r'\{ (\d+), "([^"]+)", "([^"]+)" \}', catalog)[144:255]
    masks = re.search(r"pjd_extra_masks\[\] = \{([^}]+)\}", header)[1].split(", ")[-111:]
    cells = re.findall(r"\{(\d+,\d+,\d+,\d+)\}", font.split("cells[][4] = {")[1].split("};")[0])
    points = re.search(r"points\[\] = \{([^}]+)\}", font)[1].strip().split(", ")
    roster = "".join("\t".join((*row, mask)) + "\n" for row, mask in zip(rows, masks, strict=True))
    text = "".join("cell\t" + cell.replace(",", "\t") + "\n" for cell in cells)
    text += "".join(f"extra\t{int(point, 16):x}\n" for point in points)
    errors = {}
    for name, expected in (("roster.tsv", roster), ("font.tsv", text)):
        if not (folder / name).is_file():
            errors[name] = "missing"
        elif (folder / name).read_bytes() != expected.encode():
            errors[name] = "bytes differ"
    return device_result("tables", errors, f"roster {len(rows)} font {len(cells)}+{len(points)}")


def device_result(item, errors, summary):
    for path, reason in errors.items():
        print(f"DIFF {item} {path} {reason}", flush=True)
    if not errors:
        print(f"PASS {item} {summary}", flush=True)
    return bool(errors)


def check_library(run):
    def call(lib, op, **args):
        return modkit.call("device-" + op, dict(mods=str(lib), base=str(run / "base"),
                                               mod=str(run / "diva/MOD"), **args))

    def insert(lib, source, media=song_import.MEDIA):
        return call(lib, "import", source=str(source), available=shutil.disk_usage(lib).free,
                    media=str(media), imported=datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ"))

    dingzip = INPUTS / "dingzhen/Dingzhen+Song+Pack.zip"
    doatzip = INPUTS / "doatz/Doatz+Song+Pack.zip"
    try:
        both = files(run / "both/layer")
        dingzhen = files(run / "dingzhen/layer")
    except (OSError, ValueError) as exc:
        return device_result("library a1", {run: str(exc)}, "")
    for step in ("a1", "b1", "a2", "a3", "a4", "c1"):
        lib = run / f"lib-{step[0]}"
        layers = lib / "Layers"
        layer = layers / step[1]
        try:
            if step.endswith("1"):
                lib.mkdir()
            if step == "a1":
                ding_id = imported_pack(insert(lib, dingzip), 8)
                doatz_id = imported_pack(insert(lib, doatzip), 103)
            elif step == "b1":
                insert(lib, doatzip)
                insert(lib, dingzip)
            elif step == "a2":
                call(lib, "disable", id=ding_id)
            elif step == "a3":
                call(lib, "enable", id=ding_id)
                call(lib, "delete", id=doatz_id)
            elif step == "a4":
                insert(lib, doatzip)
            else:
                media = run / "movies"
                media.mkdir()
                insert(lib, dingzip, media)
                insert(lib, doatzip, media)
            call(lib, "apply", mounted=["1"] if step in ("a2", "a3") else [])
            if step == "c1":
                return check_layer(layer, run / "both/layer", "library c1")
            if step == "a2":
                here = list(inventory(layer))
                errors = {}
                rows = (layer / "tables/roster.tsv").read_text().splitlines()
                if len(rows) != 103:
                    errors["tables/roster.tsv"] = f"{len(rows)} rows, expected 103"
            else:
                here = files(layer)
                errors = device_diffs(here, dingzhen if step == "a3" else both)
            if step == "a1":
                ledger = (lib / "ledger.json").read_bytes()
            if step in ("a2", "a3") and not (layers / "1").is_dir():
                errors["Layers/1"] = "missing"
            if step == "a3" and (layers / "2").exists():
                errors["Layers/2"] = "not removed"
            if step == "a4":
                if set(layers.iterdir()) != {layer}:
                    errors["Layers"] = "expected only 4"
                if (lib / "ledger.json").read_bytes() != ledger:
                    errors["ledger.json"] = "bytes differ from a1"
        except (OSError, ValueError) as exc:
            return device_result("library " + step, {lib: str(exc)}, "")
        if device_result("library " + step, errors, f"{len(here)} files"):
            return 1


def imported_pack(report, expected):
    require(report["rejected"] is None, f"{report['source']} {report['rejected']}")
    pack, = report["packs"]
    require(pack["result"] != "rejected", f"{pack['id']} {pack.get('reason')}")
    songs = pack["songs"]
    require(len(songs) == expected, f"{pack['id']} {len(songs)} songs, expected {expected}")
    for song in songs:
        require(song["status"] == "ok", f"{song['id']} {song.get('reason')}")
    return pack["id"]


def layer_manifest(path):
    doc = read(path)
    doc["files"] = {name: row for name, row in doc["files"].items() if not name.endswith(".mp4")}
    return canonical(doc)


def check_layer(root, reference, item="layer"):
    try:
        here, there = dict.fromkeys(inventory(root)), dict.fromkeys(inventory(reference))
        rows = (reference / "tables/roster.tsv").read_text().splitlines()
        packages = {int(slot): key.split("/")[0] for slot, key, *_ in (row.split("\t") for row in rows)}
    except (OSError, ValueError) as exc:
        return device_result(item, {root: str(exc)}, "")
    errors = device_diffs(here, there)
    movies = 0
    for path in sorted(here.keys() & there.keys(), key=str.encode):
        left, right = root / path, reference / path
        try:
            if path.startswith("romfs/rom_switch/rom/movie/") and path.endswith(".mp4"):
                slot = int(left.stem.removeprefix("pv_"))
                check_movie(left, right, packages[slot], [])
                movies += 1
            elif path == "layer.json":
                if layer_manifest(left) != layer_manifest(right):
                    errors[path] = "manifest differs"
            elif digest(left) != digest(right):
                errors[path] = "bytes differ"
        except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
            errors[path] = str(exc)
    summary = f"{len(here)} files"
    if item == "layer":
        summary += f" {movies} movies"
    return device_result(item, errors, summary)


def build(run, *, fresh_movies=False):
    run.mkdir()
    if fresh_movies:
        movie_cache(run).mkdir()
    ios.OUT = run
    eden_preset.OUTPUT = run / ROOTS["eden144"]
    for key, folder in ROOTS.items():
        root = run / folder
        if key == "eden144":
            eden_preset.prepare()
            mod = root
        else:
            if fresh_movies:
                # Do not reuse a movie from an earlier combination in this run.
                song_import.MEDIA = movie_cache(run) / key
                song_import.MEDIA.mkdir()
            preset = "jp" if key == "jp" else "eden144"
            if preset == "eden144":
                release = run / key / "release"
                release.mkdir(parents=True)
                shutil.copyfile(INPUTS / "ledger.json", release / "plan.json")
            build_edan.WORKSPACES[preset] = key
            sys.argv = ["build_edan.py", "--preset", preset, "--mods", str(INPUTS / key), "--content-only"]
            build_edan.main()
            mod = root / "MOD"
        records = files(root)
        with (run / f"{key}.tsv").open("w", encoding="utf-8", newline="\n") as out:
            for path, (size, sha) in records.items():
                print(path, size, sha, sep="\t", file=out)
        print(key, len(records), digest(mod / "manifest.json"), flush=True)


def check(run, reference, *, allow=None):
    failed = False
    errors = []
    for key, folder in ROOTS.items():
        root, base = run / folder, reference / folder
        here, there = files(root), files(base)
        movies = {}
        if allow == "movies" and key != "eden144" and "MOD/catalog/songs.json" in here:
            for song in read(root / "MOD/catalog/songs.json"):
                package = song["key"].split("/")[0]
                if package.startswith("mods-"):
                    movies[f"MOD/romfs/rom_switch/rom/movie/pv_{song['slot']:03d}.mp4"] = package
        different = False
        for path in sorted(here.keys() | there.keys(), key=str.encode):
            if path not in here:
                reason = "missing"
            elif path not in there:
                reason = "extra"
            elif path in movies:
                try:
                    check_movie(root / path, base / path, movies[path], errors)
                except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
                    reason = f"movie {exc}"
                else:
                    continue
            elif here[path] != there[path]:
                if allow == "movies" and path.endswith(".json"):
                    if movie_independent(root / path) == movie_independent(base / path):
                        continue
                if allow == "source-pv" and path.endswith(".json"):
                    if source_pv_independent(root / path) == source_pv_independent(base / path):
                        continue
                offset = first_difference(root / path, base / path)
                reason = f"bytes {here[path][0]}/{there[path][0]} first difference at {offset}"
            else:
                continue
            print(f"DIFF {key} {path} {reason}", flush=True)
            different = failed = True
        if not different:
            print(f"PASS {key} {len(here)} files", flush=True)
    if errors:
        for value, channel, path, index in sorted(errors, reverse=True)[:3]:
            print(f"{path} frame {index} {channel} MAE {value:.8f}", file=sys.stderr)
    return int(failed)


def source_pv_independent(path):
    def normalize(item):
        if isinstance(item, dict):
            return {key: normalize(value) for key, value in item.items() if key != "maxSourcePV"}
        if isinstance(item, list):
            return [normalize(value) for value in item]
        return item

    data = read(path)
    if path.name == "manifest.json":
        data.pop("rules", None)
        data.get("apple", {}).pop("parent", None)
        data.get("files", {}).pop("rules/active.json", None)
    elif path.name == "selection.json":
        data.pop("features", None)
    elif path.name == "verified.json":
        data.pop("manifest", None)
    return canonical(normalize(data))


def movie_independent(path):
    def normalize(item, parent=None):
        if isinstance(item, list):
            return [normalize(value) for value in item]
        if not isinstance(item, dict):
            return item
        clean = {}
        for key, value in item.items():
            if key in ("movie_sha256", "lock") or (parent == "video" and key == "profile"):
                continue
            if path.name == "manifest.json" and (parent, key) in (("extension", "selection"), ("apple", "parent")):
                continue
            if parent == "files" and (key.endswith(".mp4") or key == "catalog/songs.json"):
                continue
            clean[key] = normalize(value, key)
        return clean

    data = read(path)
    if path.name == "verified.json":
        data.pop("manifest", None)
    return canonical(normalize(data))


def check_movie(path, reference, package, errors):
    from PIL import Image, ImageChops, ImageStat

    probe = [FFPROBE, "-v", "error", "-of", "json", "-show_entries"]
    fields = "stream=codec_type,codec_name,pix_fmt,width,height,avg_frame_rate,time_base,nb_frames:frame=pts"
    info = json.loads(subprocess.check_output([*probe, fields, path]))
    require(len(info["streams"]) == 1, "stream count")
    video = info["streams"][0]
    for name, expected in (("codec_type", "video"), ("codec_name", "h264"), ("pix_fmt", "yuv420p"),
                           ("width", 1280), ("height", 720), ("avg_frame_rate", "30/1")):
        require(video.get(name) == expected, f"{name} {video.get(name)}")
    old = json.loads(subprocess.check_output([*probe, "stream=nb_frames", reference]))
    count = int(old["streams"][0]["nb_frames"])
    require(int(video["nb_frames"]) == len(info["frames"]) == count, "frame count")
    scale = Fraction(video["time_base"])
    for i, frame in enumerate(info["frames"]):
        delta = abs(30 * frame["pts"] * scale.numerator - i * scale.denominator)
        require(delta * 1_000_000 <= 30 * scale.denominator, f"frame {i} PTS")
    with Image.open(PRIVATE / "media/mods" / package / "preview.png") as png:
        preview = png.convert("RGB")
    samples = []
    for index in (0, count // 2, count - 1):
        # Seek halfway between frames to avoid rounding past the target PTS.
        seek = f"{max(0, index - 0.5) / 30:.9f}"
        raw = subprocess.check_output([FFMPEG, "-v", "error", "-nostdin", "-xerror", "-ss", seek, "-i", path,
                                       "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])
        frame = Image.frombytes("RGB", (1280, 720), raw)
        means = ImageStat.Stat(ImageChops.difference(preview, frame)).mean
        samples.extend((value, channel, path, index) for channel, value in zip("RGB", means, strict=True))
    errors.extend(samples)
    maximum, channel, _, index = max(samples)
    require(maximum <= 2.0, f"frame {index} {channel} MAE {maximum:.8f}")


def first_difference(left, right):
    offset = 0
    with left.open("rb") as a, right.open("rb") as b:
        while True:
            x, y = a.read(65536), b.read(65536)
            if x != y:
                return offset + next((i for i, (s, t) in enumerate(zip(x, y)) if s != t), min(len(x), len(y)))
            offset += len(x)


if __name__ == "__main__":
    sys.exit(main())

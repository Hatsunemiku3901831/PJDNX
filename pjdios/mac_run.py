"""Offline macOS runs of the control, two-song and combined fixed JP builds."""
import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from . import cn_font, features
from .mac_inputs import images, prepare_images, export_nx, ROM
from .metal import CHAIN
from .mac_product import PRODUCTS, prepare, expected
from .mac_session import check_rewrite, measured_build, rewrite, session_sources
from .common import (LANGUAGE, MAC_PIN, MODULES, PRIVATE, PROFILE, TITLE, digest, read,
                     require, runtime_id, save, stage, validate_mac_nx)

RUN = PRIVATE / "mac/run"
DATABASE = "JP108-user1-records.sqlite3"
GFX = PRIVATE / "mac/graphics/result"
LIB = f"mac/b-{CHAIN}.img"


def environment(folder, graphics, language=LANGUAGE):
    return dict(PATH="/usr/bin:/bin", HOME=str(folder), TMPDIR=str(folder / "temp"),
                DM_SAVE=str(folder / "save"), DM_TEMP=str(folder / "temp"),
                DM_ROMFS=str(RUN / "images" / ROM), DM_AOC_DIR=str(RUN / "images/aoc"),
                DM_NETWORK="off", DM_SAVED_CHOICES="0", DM_LANG=language,
                DM_MSL_DIR=str(graphics / "mac"), DM_NVN_SHMAP=str(graphics / TITLE / "shader_map.tsv"),
                DM_NVN_MISSING_KEYS=str(folder / "missing.txt"), DM_CTL=str(folder / "ctl"),
                DM_NVN_SHOT="90,300,900,1800:frame_%d.png", DM_FS="1")


def run(host, graphics, seconds, resume=None, profile_memory=False, variant="baseline", language=LANGUAGE):
    arm = rewrite(variant)
    profile, shader = verified_inputs(graphics, arm, variant)
    folder = Path(tempfile.mkdtemp(prefix="boot-", dir=RUN))
    for name in ("temp", "save"):
        (folder / name).mkdir()
    (folder / "ctl").touch()
    env = environment(folder, graphics, language)
    mod = prepare(variant)
    manifest = digest(mod / "manifest.json")
    require(manifest == expected(variant), "different deployment manifest")
    if variant != "baseline":
        env["DM_ROMFS_OVERLAY"] = str(mod / "romfs")
    if variant == "ensemble":
        env.update({key: str(value) for key, value in features.PRESENTATION.items()})
        env.update(PJD_EXTENSION_DB=str(folder / DATABASE), PJD_MANIFEST=manifest,
                   PJD_MAIN_BUILD=measured_build().hex(), PJD_OBJECT=digest(arm / "modules.o"))
    if resume:
        copy_save(resume, manifest, folder, variant)
    if profile_memory:
        sizes = dict(line.split() for line in profile.splitlines() if line.startswith(("mem_stack", "mem_alias")))
        env.update(DM_ALIAS_SIZE=sizes["mem_alias"], DM_STACK_SIZE=sizes["mem_stack"])
    save(folder / "env.json", env)
    save(folder / "inputs.json", dict(resume=resume, manifest=manifest, host=digest(host), shader=shader,
         variant=variant, arm=digest(arm / "report.json"), saves={p.name: digest(p) for p in (folder / "save").iterdir()}))
    print(folder, flush=True)
    args = ["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", host, arm]
    with (folder / "run.log").open("wb") as log, subprocess.Popen(
        args, cwd=folder, env=env, stdout=log, stderr=subprocess.STDOUT
    ) as proc:
        (folder / "pid").write_text(str(proc.pid))
        try:
            return proc.wait(seconds)
        except (subprocess.TimeoutExpired, KeyboardInterrupt):
            proc.terminate()
            return proc.wait()


def verified_inputs(graphics, arm, variant):
    check_rewrite(arm, variant)
    gfx = read(graphics / "report.json")
    require(gfx["upstream"] == MAC_PIN and not gfx["sources_only"] and gfx["chain"] == CHAIN,
            "wrong Metal build")
    for name in (LIB, f"{TITLE}/shader_map.tsv", f"{TITLE}/c1_full.tsv", f"{TITLE}/cb_extent.tsv"):
        require(digest(graphics / name) == gfx["sha256"][name], f"changed Metal input: {name}")
    profile = (PROFILE / "game.tsv").read_text()
    require(profile == (graphics / TITLE / "game.tsv").read_text(), "different graphics profile")
    for mod in MODULES:
        build_id = (arm / f"{mod}.fixups.tsv").read_text().split("# BUILD_ID\t")[1].splitlines()[0]
        require(f"{mod}={build_id}" in profile.split(), f"{mod}: wrong build ID")
    for name, row in images().items():
        require((RUN / "images" / name).stat().st_size == row["bytes"], f"wrong image size: {name}")
    return profile, gfx["sha256"][LIB]


def copy_save(resume, manifest, folder, variant="baseline"):
    require(resume.startswith("boot-") and Path(resume).name == resume, "expected boot directory name")
    source = RUN / resume
    require(read(source / "inputs.json")["manifest"] == manifest, "different save variant")
    if variant == "ensemble":
        import sqlite3

        with sqlite3.connect((source / DATABASE).as_uri() + "?mode=ro", uri=True) as previous:
            with sqlite3.connect(folder / DATABASE) as dest:
                previous.backup(dest)
    for name in ("pl.dat", "sys.dat"):
        shutil.copyfile(source / "save" / name, folder / "save" / name)


def host_root(variant):
    return RUN / ("host" if variant == "baseline" else f"host-{variant}")


def build(variant):
    validate_mac_nx()
    with stage(host_root(variant)) as folder:
        export_nx(folder)
        if variant != "baseline":
            mod = prepare(variant)
            files = session_sources(mod, ios=False) if variant == "ensemble" else cn_font.host_sources(mod)
            for rel, text in files.items():
                (folder / rel).write_text(text)
        host = folder / "dm/host"
        env = dict(PATH="/usr/bin:/bin", PYTHON=sys.executable, PYTHONDONTWRITEBYTECODE="1",
                   DM_GAMES_DIR=str(PROFILE.parent), DM_GAMES_FIRST="1", TMPDIR=str(folder))
        with (RUN / f"make-{variant}.log").open("wb") as log:
            subprocess.run(["make", "-j6", f"GAME={TITLE}", "dmhost"], cwd=host, env=env,
                           stdout=log, stderr=subprocess.STDOUT, check=True)
        header = host / "gen/msl-macosx/host_msl_gen.h"
        require('#define HOST_MSL_COMPILER "none"' not in header.read_text(), "missing Metal toolchain")
        save(folder / "build.json", host_identity(variant, host / "dmhost"))


def host_identity(variant, host):
    return dict(upstream=MAC_PIN, runtime=runtime_id(), host=digest(host), profile=digest(PROFILE / "game.tsv"),
                manifest=expected(variant), object=digest(rewrite(variant) / "modules.o"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("build", "images", "run"))
    parser.add_argument("--seconds", type=int, default=120)
    parser.add_argument("--resume", help="copy a previous boot-*/save pair into a fresh session")
    parser.add_argument("--profile-memory", action="store_true", help="use profile alias and stack sizes")
    parser.add_argument("--variant", choices=PRODUCTS, default="baseline")
    parser.add_argument("--language", choices=(LANGUAGE, "ja"), default=LANGUAGE)
    args = parser.parse_args()
    if args.action == "images":
        prepare_images(RUN / "images")
    elif args.action == "build":
        build(args.variant)
    else:
        root = host_root(args.variant)
        host = root / "dm/host/dmhost"
        info = read(root / "build.json")
        require(info == host_identity(args.variant, host), "rebuild the host")
        return run(host, GFX, args.seconds, args.resume, args.profile_memory, args.variant, args.language)


if __name__ == "__main__":
    sys.exit(main())

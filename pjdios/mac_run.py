"""从固定处启动离线 Mac 应用。"""
import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

from . import apple, mac_arm, metal
from .mac_inputs import export_nx
from .mac_session import check_rewrite, session_sources
from .common import (GAME, LOCK, MAC_PIN, MODULES, TITLE, WORK, digest, read,
                     require, runtime_id, save, stage, validate_mac_nx)

HOST = WORK / "devmods/mac/host"
RUNS = WORK / "devmods/mac/run"
GFX = metal.ROOT / "result"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    actions.add_parser("build")
    launch = actions.add_parser("run")
    launch.add_argument("--home", required=True, type=Path)
    launch.add_argument("--seconds", type=int, default=120)
    args = parser.parse_args()
    if args.action == "build":
        build()
    else:
        return run(args.home, args.seconds)


def build(destination=HOST):
    from . import mac_app
    validate_mac_nx()
    with stage(destination) as folder:
        export_nx(folder)
        for rel, text in session_sources(ios=False).items():
            (folder / rel).write_text(text)
        host = folder / "dm/host"
        (host / "PJDMacEnvironment.h").write_text(mac_app.environment_header())
        makefile = host / "Makefile"
        makefile.write_text(apple.once(makefile.read_text(), "SRC=main.c ", "SRC=main.c PJDMain.m PJDSession.m PJDOverlay.m "))
        main = host / "main.c"
        main.write_text(apple.once(main.read_text(), "int main(", "int dm_main("))
        env = dict(PATH="/usr/bin:/bin", PYTHON=sys.executable, PYTHONDONTWRITEBYTECODE="1",
                   DM_GAMES_DIR=str(GAME.parent), DM_GAMES_FIRST="1", TMPDIR=str(folder))
        build_log = destination.parent / "make.log"
        with build_log.open("wb") as log:
            subprocess.run(["make", "-j6", f"GAME={TITLE}", "dmhost"], cwd=host, env=env,
                           stdout=log, stderr=subprocess.STDOUT, check=True)
        header = host / "gen/msl-macosx/host_msl_gen.h"
        require('#define HOST_MSL_COMPILER "none"' not in header.read_text(), "missing Metal toolchain")
        save(folder / "build.json", host_identity(host / "dmhost"))


def run(home, seconds):
    from . import mac_app
    mac_app.check_current()
    host = mac_app.APP / "Contents" / mac_app.HOST
    home = home.absolute()
    shader = verified_inputs()
    RUNS.mkdir(parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix="boot-", dir=RUNS))
    (folder / "temp").mkdir()
    (folder / "ctl").touch()
    env = dict(PATH="/usr/bin:/bin", HOME=str(folder), TMPDIR=str(folder / "temp"), PJD_HOME=str(home),
               DM_NVN_MISSING_KEYS=str(folder / "missing.txt"), DM_CTL=str(folder / "ctl"),
               DM_NVN_SHOT="90,300,900,1800:frame_%d.png", DM_FS="1", DM_AUDIO_MUTE="1")
    save(folder / "env.json", env)
    save(folder / "inputs.json", dict(home=str(home), host=digest(host), shader=shader))
    print(folder, flush=True)
    args = ["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", host]
    with (folder / "run.log").open("wb") as log, subprocess.Popen(
        args, cwd=folder, env=env, stdout=log, stderr=subprocess.STDOUT
    ) as proc:
        (folder / "pid").write_text(str(proc.pid))
        try:
            return proc.wait(seconds)
        except (subprocess.TimeoutExpired, KeyboardInterrupt):
            proc.terminate()
            return proc.wait()


def verified_inputs():
    check_rewrite(mac_arm.DEVICE)
    library = f"mac/b-{metal.CHAIN}.img"
    gfx = read(GFX / "report.json")
    require(gfx["upstream"] == MAC_PIN and not gfx["sources_only"] and gfx["chain"] == metal.CHAIN,
            "wrong Metal build")
    for name in (library, f"{TITLE}/shader_map.tsv", f"{TITLE}/c1_full.tsv", f"{TITLE}/cb_extent.tsv"):
        require(digest(GFX / name) == gfx["sha256"][name], f"changed Metal input: {name}")
    profile = (GAME / "game.tsv").read_text()
    require(profile == (GFX / TITLE / "game.tsv").read_text(), "different graphics profile")
    for mod in MODULES:
        build_id = (mac_arm.DEVICE / f"{mod}.fixups.tsv").read_text().split("# BUILD_ID\t")[1].splitlines()[0]
        require(f"{mod}={build_id}" in profile.split(), f"{mod}: wrong build ID")
    return gfx["sha256"][library]


def host_identity(host):
    return dict(upstream=MAC_PIN, runtime=runtime_id(), host=digest(host), profile=digest(GAME / "game.tsv"),
                manifest=LOCK["products"]["device"], object=digest(mac_arm.DEVICE / "modules.o"))


if __name__ == "__main__":
    sys.exit(main())

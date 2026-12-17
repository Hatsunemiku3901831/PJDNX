"""Private Windows translation experiment, separate from NXNative's Apple tool lock."""

import os
import re
import shutil
import struct
import subprocess
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path

from .common import (
    NX,
    MAC_PIN,
    PRIVATE,
    ROOT,
    digest,
    read,
    require,
    save,
    stage,
    tool_env,
    validate_nx,
)

PROBE = PRIVATE / "shader-probe"
SPLIT = PRIVATE / "nx/split"
TOOLS = PRIVATE / "toolchains"
DOTNET = TOOLS / "dotnet-10.0.402/dotnet.exe"
VAL = TOOLS / "android-ndk-r30/shader-tools/windows-x86_64/spirv-val.exe"
CPP = ROOT / "tools/shader_probe/cross.cpp"
CROSS = NX / "dm/third_party/spirv-cross"
INPUTS = {
    "pkg/ps_shader.bin": "24884ab87336680177f9956aad25b478fc42b700627e3464f77cf110cbb5cfdf",
    "pkg/vs_shader.bin": "b5b4fa6e29cb67ce6e7d827352894fb9ff204bc61abbd6b471c97eeb5823daf2",
    "tables/shader_map.tsv": "fe95f1ce407ec738ef7c3f7d1d7eac87ab3f0f0908e3ee7cb10f9dccf02b8db9",
    "tables/shader_facts.tsv": "ac50e302bec693d63dff93495805764852109994aa76783bd5de2bd46b0f7a59",
}


def checked_inputs(split=SPLIT):
    inputs = {}
    for name, expected in INPUTS.items():
        data = (split / name).read_bytes()
        require(sha256(data).hexdigest() == expected, f"unexpected JP shader input: {name}")
        inputs[name] = data
    require(
        all(not row or row.startswith(b"#") for row in inputs["tables/shader_facts.tsv"].splitlines()),
        "non-empty shader query table requires new handling",
    )
    return inputs


def records(package, stage):
    """Only the single-program Maxwell graphics layout present in this JP split."""
    offsets = [m.start() for m in re.finditer(b"BTCDBTCD", package)]
    require(offsets and offsets[0] == 0, "bad package start")
    for index, (start, stop) in enumerate(zip(offsets, offsets[1:] + [len(package)])):
        raw = package[start:stop]
        key = raw[8:16].hex()
        where = f"{stage}[{index}] {key}"
        marker = raw.find(b"\x34\x12\x76\x98", 0x38)
        require(marker >= 0x38 + 0x80 and len(raw) - marker >= 0x719, f"{where}: missing control")
        code, ctl = raw[0x38:marker], raw[marker:]
        require(code[:4] == b"\x78\x56\x34\x12", f"{where}: invalid Maxwell header")
        sph = struct.unpack_from("<I", code, 0x30)[0]
        require(
            (sph & 31, (sph >> 10) & 15) == {"vs": (1, 1), "ps": (2, 5)}[stage],
            f"{where}: unsupported program or stage",
        )
        require(not any(ctl[0x6DC:0x6E4]), f"{where}: unsupported transform feedback")
        fixed, total = struct.unpack_from("<II", ctl, 0x700)
        require(
            0x80 <= fixed <= total == len(code) and total - fixed in (0, 256), f"{where}: bad c1 bounds"
        )
        job = {
            "key": key,
            "stage": stage,
            "c1": code[fixed:total].hex(),
            "tex": {},
            "img": {},
            "attr": {},
            "fout": {},
            "debug": True,
            "reduced": True,
            "no_facts": True,
        }
        if stage == "ps" and ctl[0x718] and not (struct.unpack_from("<I", code, 0x7C)[0] & 2):
            job["early_fragment_tests"] = True
        yield job, code[0x30:]


def jobs_for(inputs, out):
    directory = out / "code"
    directory.mkdir()
    slots = {}
    for line in inputs["tables/shader_map.tsv"].decode().splitlines():
        if line.startswith(("#", "package\t")):
            continue
        name, index, stage_name, key, _ = line.split("\t")
        slot = name, int(index)
        require(slot not in slots, f"duplicate slot {slot}")
        slots[slot] = stage_name, key
    jobs = {}
    for kind, stage_name in (("vs", "vertex"), ("ps", "pixel")):
        name = f"{kind}_shader.bin"
        for index, (job, code) in enumerate(records(inputs[f"pkg/{name}"], kind)):
            key = job["key"]
            require(
                key not in jobs and slots.pop((name, index), None) == (stage_name, key),
                f"duplicate key or wrong map entry: {name}[{index}] {key}",
            )
            job["code"] = f"code/{key}.bin"
            jobs[key] = job
            (out / job["code"]).write_bytes(code)
    require(
        not slots and Counter(j["stage"] for j in jobs.values()) == {"vs": 404, "ps": 404},
        "expected all 404 vertex and 404 pixel stages",
    )
    save(out / "jobs.json", list(jobs.values()))
    return jobs


def environment():
    for sub in ("tmp", "home", "packages"):
        (PROBE / sub).mkdir(exist_ok=True, parents=True)
    env = tool_env()
    env.update(
        DOTNET_CLI_HOME=str(PROBE / "home"),
        DOTNET_NOLOGO="1",
        DOTNET_CLI_TELEMETRY_OPTOUT="1",
        NUGET_PACKAGES=str(PROBE / "packages"),
        NUGET_HTTP_CACHE_PATH=str(PROBE / "home/http"),
        TEMP=str(PROBE / "tmp"),
        TMP=str(PROBE / "tmp"),
        DOTNET_SKIP_FIRST_TIME_EXPERIENCE="1",
    )
    return env


def execute(args, cwd, env):
    proc = subprocess.run(args, cwd=cwd, capture_output=True, env=env)
    text = (proc.stdout + proc.stderr).decode("utf-8", "replace")
    if proc.returncode:
        raise ValueError(f"{args[0]} failed ({proc.returncode}): {text[-1800:]}")
    return text.strip()


def translator(env):
    require(
        digest(DOTNET) == "abce6623a6729059cf39bb0f728c4a7804f625895099c88c17e6e704661e09eb",
        "unexpected dotnet.exe",
    )
    require(
        digest(VAL) == "40a57caa615f1674a00bb25f4002e1c526ff9f77ec36c3262ae47043305bdcd9",
        "unexpected spirv-val.exe",
    )
    require(execute([DOTNET, "--version"], PROBE, env) == "10.0.402", "wrong .NET SDK")
    with stage(PROBE / "managed") as work:
        shutil.copytree(NX / "dm/gfx/tools/dmsh_xlate", work / "dmsh_xlate")
        shutil.copytree(NX / "dm/third_party/ryujinx", work / "ryujinx")
        log = execute(
            [
                DOTNET,
                "build",
                "dmsh_xlate/dmsh_xlate.csproj",
                "-p:PublishAot=false",
                f"-p:RyuSrc={work / 'ryujinx'}",
                "-p:NuGetAudit=false",
                "-p:GeneratePackageOnBuild=false",
                "-c",
                "Release",
            ],
            work,
            env,
        )
        (work / "build.log").write_text(log, encoding="utf-8")
    return PROBE / "managed/dmsh_xlate/bin/Release/net10.0/dmsh_xlate.dll"


def translate(out, jobs, dll, env):
    log = execute([DOTNET, dll, "jobs.json", "spirv"], out, env)
    require("808 ok, 0 failed" in log, log)
    folder = out / "spirv"
    require({p.stem for p in folder.glob("*.spv")} == jobs.keys(), "incomplete SPIR-V set")

    def verify(item):
        key, job = item
        spv = folder / f"{key}.spv"
        resource = folder / f"{key}.res.json"
        info = read(resource)
        require(info["key"] == key and info["stage"] == job["stage"], f"{key}: wrong resource table")
        message = execute([VAL, spv], out, env)
        return key, {
            "stage": job["stage"],
            "early_fragment_tests": job.get("early_fragment_tests", False),
            "spirv_sha256": digest(spv),
            "resources_sha256": digest(resource),
            "validator": message,
            "notes": info["notes"],
        }

    with ThreadPoolExecutor(max_workers=6) as pool:
        return dict(pool.map(verify, jobs.items()))


def wsl(args, env):
    return execute(["wsl.exe", "-d", "Ubuntu", "--exec", *args], ROOT, env)


def cross_backend(env):
    """Build only the diagnostic binary. The Mac tool lock stays intact."""
    source = wsl(["wslpath", "-a", str(CROSS)], env)
    gpp = wsl(["g++", "--version"], env).splitlines()[0]
    with stage(PROBE / "backend") as work:
        target = work.relative_to(ROOT).as_posix()
        script = """
            export TMPDIR="$PWD/private/shader-probe/tmp"
            cd "$1"
            printf '%s\\0' "$2"/*.cpp | xargs -0 -P 3 -n 1 g++ -std=c++17 -O1 -c
            g++ -std=c++17 -O1 -I "$2" "$3" ./*.o -o probe-cross
        """
        wsl(["sh", "-ec", script, "build", target, source, wsl(["wslpath", "-a", str(CPP)], env)], env)
    return PROBE / "backend/probe-cross", gpp


def check_entry(key, entry, src):
    kind = {"vs": "vertex", "ps": "fragment"}[entry["stage"]]
    early = r"\[\[\s*early_fragment_tests\s*\]\]\s+" if entry["early_fragment_tests"] else ""
    require(re.search(rf"(?m)^{early}{kind} .*?\bmain0\(", src), f"{key}: unexpected MSL entry")


def reflect_sources(out, entries):
    tools = str(NX / "dm/gfx/tools")
    sys.path.insert(0, tools)
    try:
        import dmsh_reflect
    finally:
        sys.path.pop(0)
    require(Path(dmsh_reflect.__file__).resolve().parent == Path(tools), "unexpected reflection helper")
    require({p.stem for p in (out / "msl").glob("*.metal")} == entries.keys(), "incomplete MSL set")
    for key, entry in entries.items():
        metal = out / "msl" / f"{key}.metal"
        src = metal.read_text("utf-8")
        res = read(out / "spirv" / f"{key}.res.json")
        check_entry(key, entry, src)
        bindings = dmsh_reflect.reflect(key, entry["stage"], src, res)
        require(len(bindings) == src.count("[[id("), f"{key}: missing argument buffer bindings")
        reads = dmsh_reflect.drv_reads(src)
        entry.update(
            msl_sha256=digest(metal),
            bindings=bindings,
            drv_reads=reads,
            drv_unfillable=dmsh_reflect.unfillable(reads, entry["stage"]),
        )


def run():
    require(os.name == "nt", "Windows Python + Ubuntu WSL required")
    validate_nx()
    inputs = checked_inputs()
    env = environment()
    dll = translator(env)
    print("Built local .NET translator", flush=True)
    backend, compiler = cross_backend(env)
    print("Built local SPIRV-Cross MSL backend", flush=True)
    with stage(PROBE / "result") as out:
        jobs = jobs_for(inputs, out)
        entries = translate(out, jobs, dll, env)
        print(f"Validated {len(entries)} SPIR-V modules", flush=True)
        result = wsl(
            [
                backend.relative_to(ROOT).as_posix(),
                (out / "spirv").relative_to(ROOT).as_posix(),
                (out / "msl").relative_to(ROOT).as_posix(),
            ],
            env,
        )
        require(result == f"{len(jobs)} sources", f"unexpected MSL batch: {result}")
        reflect_sources(out, entries)
        summary = {
            "stages": Counter(j["stage"] for j in jobs.values()),
            "spirv_validated": len(entries),
            "msl_reflected": len(entries),
            "early_fragment_tests": sum(bool(j.get("early_fragment_tests")) for j in jobs.values()),
            "bindings": sum(len(e["bindings"]) for e in entries.values()),
            "no_bindings": sum(not e["bindings"] for e in entries.values()),
            "unfillable": sum(bool(e["drv_unfillable"]) for e in entries.values()),
            "stages_with_notes": sum(bool(e["notes"]) for e in entries.values()),
            "notes": Counter(n for e in entries.values() for n in e["notes"]),
        }
        save(
            out / "report.json",
            {
                "status": "windows-source-probe-only",
                "nxnative": MAC_PIN,
                "inputs": INPUTS,
                "tools": {
                    "dotnet": "10.0.402",
                    "xlate_sha256": digest(dll),
                    "spirv_val": execute([VAL, "--version"], PROBE, env).splitlines()[0],
                    "spirv_val_sha256": digest(VAL),
                    "g++": compiler,
                    "cross_sha256": digest(backend),
                    "cross_wrapper_sha256": digest(CPP),
                },
                "summary": summary,
                "entries": entries,
            },
        )
    print(summary)


if __name__ == "__main__":
    run()

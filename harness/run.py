"""Run a harness scenario headless in an isolated Factorio instance.

    python harness/run.py <build> <scenario> [--arg NAME] [--ticks N]

build:
    base      base game + harness only (engine facts)
    baseline  unmodified upstream zip from upstream/ + its companion mods + harness
    dist      the built zip from dist/, with the upstream zip beside it but switched off
    fork      this repo's vehicle-_-rts-control-separation-fixed/ folder + companion mods + harness

Nothing under %APPDATA%/Factorio is written. Each build gets its own write-data
folder under .instance/, with its own mods folder and mod list. Companion mod
zips are copied (read-only use) from the user's mods folder.
"""
import argparse
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FACTORIO = r"C:\Program Files (x86)\Steam\steamapps\common\Factorio\bin\x64\factorio.exe"
USER_MODS = os.path.join(os.environ.get("APPDATA", ""), "Factorio", "mods")
COMPANIONS = [
    "vehicle-_-auto-repair",
    "vehicle-_-auto-shooting",
    "vehicle-_-auto-supply",
    "vehicle-_-tree-cleaver",
]
BUILTIN_OFF = ["elevated-rails", "quality", "space-age"]
UPSTREAM = "vehicle-_-rts-control"                     # the original mod
FORK = "vehicle-_-rts-control-separation-fixed"        # this repo's mod


def version_key(path):
    m = re.search(r"_(\d+)\.(\d+)\.(\d+)\.zip$", path)
    return tuple(int(x) for x in m.groups()) if m else (0, 0, 0)


def newest_zip(folder, name):
    found = glob.glob(os.path.join(glob.escape(folder), name + "_*.zip"))
    if not found:
        raise SystemExit(f"missing mod zip for {name} in {folder}")
    return max(found, key=version_key)


def prepare(build):
    inst = os.path.join(REPO, ".instance", build)
    mods = os.path.join(inst, "mods")
    if os.path.isdir(mods):
        shutil.rmtree(mods)
    os.makedirs(mods)
    out = os.path.join(inst, "script-output")
    if os.path.isdir(out):
        shutil.rmtree(out)
    os.makedirs(os.path.join(inst, "config"), exist_ok=True)

    enabled = ["sep-harness"]
    disabled = list(BUILTIN_OFF)
    shutil.copytree(os.path.join(REPO, "harness", "sep-harness"), os.path.join(mods, "sep-harness"))
    if build in ("baseline", "fork", "dist"):
        for name in COMPANIONS:
            shutil.copy2(newest_zip(USER_MODS, name), mods)
            enabled.append(name)
        if build == "baseline":
            shutil.copy2(newest_zip(os.path.join(REPO, "upstream"), UPSTREAM), mods)
            enabled.append(UPSTREAM)
        elif build == "dist":
            # the packaged zip, with the original beside it but switched off, as in the mods
            # folder of someone who has moved over from it (the two cannot both be on)
            shutil.copy2(newest_zip(os.path.join(REPO, "upstream"), UPSTREAM), mods)
            shutil.copy2(newest_zip(os.path.join(REPO, "dist"), FORK), mods)
            enabled.append(FORK)
            disabled.append(UPSTREAM)
        else:
            shutil.copytree(os.path.join(REPO, FORK), os.path.join(mods, FORK))
            enabled.append(FORK)

    mod_list = {"mods": [{"name": "base", "enabled": True}]}
    mod_list["mods"] += [{"name": n, "enabled": False} for n in disabled]
    mod_list["mods"] += [{"name": n, "enabled": True} for n in enabled]
    with open(os.path.join(mods, "mod-list.json"), "w", encoding="utf-8", newline="\n") as fh:
        json.dump(mod_list, fh, indent=2)

    cfg = os.path.join(inst, "config", "config.ini")
    with open(cfg, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("; version=12\n[path]\n")
        fh.write("read-data=__PATH__executable__/../../data\n")
        fh.write("write-data=" + inst.replace("\\", "/") + "\n")
        fh.write("[other]\ncheck-updates=false\n")
    return inst, mods, cfg


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("build", choices=["base", "baseline", "fork", "dist"])
    ap.add_argument("scenario")
    ap.add_argument("--arg", default="")
    ap.add_argument("--ticks", type=int, default=7200)
    ap.add_argument("--timeout", type=int, default=600)
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    inst, mods, cfg = prepare(args.build)
    cmd = [
        FACTORIO,
        "--config", cfg,
        "--mod-directory", mods,
        "--test-scenario", "sep-harness/" + args.scenario,
        "--test-ticks", str(args.ticks),
    ]
    if args.arg:
        cmd += ["--test-arg", args.arg]
    started = time.time()
    with open(os.path.join(inst, "stdout.txt"), "w", encoding="utf-8") as fh:
        try:
            code = subprocess.run(cmd, stdout=fh, stderr=subprocess.STDOUT, timeout=args.timeout).returncode
        except subprocess.TimeoutExpired:
            code = "timeout"
    took = time.time() - started
    print(f"[{args.build}/{args.scenario}{':' + args.arg if args.arg else ''}] exit={code} in {took:.1f}s")

    out = os.path.join(inst, "script-output")
    if os.path.isdir(out) and not args.quiet:
        for name in sorted(os.listdir(out)):
            path = os.path.join(out, name)
            if os.path.isfile(path) and name.endswith(".txt"):
                print(f"--- {name}")
                with open(path, encoding="utf-8") as fh:
                    print(fh.read().rstrip())
    if code != 0:
        log = os.path.join(inst, "factorio-current.log")
        if os.path.isfile(log):
            with open(log, encoding="utf-8", errors="replace") as fh:
                tail = fh.readlines()[-40:]
            print("--- factorio-current.log (tail)")
            print("".join(tail).rstrip())
    return 0 if code == 0 else 1


if __name__ == "__main__":
    sys.exit(main())

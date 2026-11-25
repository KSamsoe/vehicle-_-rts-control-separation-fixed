"""Build dist/<mod>_<version>.zip from the mod folder (vehicle-_-rts-control-separation-fixed/).

    python harness/build.py

The zip has one top-level folder named <mod>_<version>, as Factorio expects.
"""
import json
import os
import sys
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MOD = "vehicle-_-rts-control-separation-fixed"


def main():
    root = os.path.join(REPO, MOD)
    with open(os.path.join(root, "info.json"), encoding="utf-8") as fh:
        version = json.load(fh)["version"]
    top = f"{MOD}_{version}"
    os.makedirs(os.path.join(REPO, "dist"), exist_ok=True)
    out = os.path.join(REPO, "dist", top + ".zip")
    count = 0
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for folder, _, files in os.walk(root):
            for name in sorted(files):
                path = os.path.join(folder, name)
                rel = os.path.relpath(path, root).replace(os.sep, "/")
                archive.write(path, f"{top}/{rel}")
                count += 1
    print(f"{out}: {count} files, {os.path.getsize(out) // 1024} KB")
    return 0


if __name__ == "__main__":
    sys.exit(main())

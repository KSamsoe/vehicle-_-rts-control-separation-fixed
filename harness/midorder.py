"""Does a game saved under the original mod, with vehicles in mid-order, carry on under the fork?

    python harness/midorder.py

1. Runs the circle case on a local headless server with the unmodified upstream mod. The
   scenario saves the game while all five tanks are driving, and the server is then stopped.
2. Loads that save with the built fork zip (the original present but switched off), sends
   every tank somewhere new through the fork, and prints what happened.

The server listens on 127.0.0.1 only, for the few seconds it runs.
"""
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run  # noqa: E402


def main():
    inst, mods, cfg = run.prepare("baseline")
    save = os.path.join(inst, "saves", "midorder.zip")
    if os.path.isfile(save):
        os.remove(save)
    settings = os.path.join(inst, "config", "server-settings.json")
    with open(settings, "w", encoding="utf-8", newline="\n") as fh:
        json.dump({
            "name": "sep-harness", "description": "", "tags": [],
            "visibility": {"public": False, "lan": False},
            "require_user_verification": False,
            "auto_pause": False, "autosave_interval": 0, "non_blocking_saving": False,
        }, fh)
    server = subprocess.Popen(
        [run.FACTORIO, "--config", cfg, "--mod-directory", mods,
         "--start-server-load-scenario", "sep-harness/midorder",
         "--server-settings", settings, "--bind", "127.0.0.1", "--port", "34299"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    try:
        deadline = time.time() + 90
        while time.time() < deadline and not os.path.isfile(save) and server.poll() is None:
            time.sleep(0.5)
        time.sleep(1.5)              # let the save finish writing
    finally:
        server.terminate()
        try:
            server.wait(timeout=20)
        except subprocess.TimeoutExpired:
            server.kill()
    if not os.path.isfile(save):
        log = os.path.join(inst, "factorio-current.log")
        tail = open(log, encoding="utf-8", errors="replace").readlines()[-25:] if os.path.isfile(log) else []
        print("no save was written by the server\n" + "".join(tail))
        return 1
    print(f"saved mid-order under upstream: {os.path.relpath(save, run.REPO)} ({os.path.getsize(save) // 1024} KB)")

    inst2, mods2, cfg2 = run.prepare("dist")
    code = subprocess.run(
        [run.FACTORIO, "--config", cfg2, "--mod-directory", mods2, "--test-save", save,
         "--test-arg", "circle:resume", "--test-ticks", "6000"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=600,
    ).returncode
    print(f"loaded under the fork: exit={code}")
    result = os.path.join(inst2, "script-output", "sep_circle.txt")
    if os.path.isfile(result):
        print(open(result, encoding="utf-8").read().rstrip())
    else:
        log = os.path.join(inst2, "factorio-current.log")
        print("".join(open(log, encoding="utf-8", errors="replace").readlines()[-30:]))
    return 0 if code == 0 else 1


if __name__ == "__main__":
    sys.exit(main())

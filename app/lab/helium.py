import argparse
import base64
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LAB = ROOT / ".local/helium-lab"
BROWSER = Path("/Applications/Helium.app/Contents/MacOS/Helium")
EXTENSION = ROOT / "app/helium"
HOST = "cc.helwig.plico"


def origin():
    key = json.loads((EXTENSION / "manifest.json").read_text())["key"]
    digest = hashlib.sha256(base64.b64decode(key)).hexdigest()
    return (
        "chrome-extension://" + "".join(chr(97 + int(c, 16)) for c in digest[:32]) + "/"
    )


def idle_sample(browser, host, profile):
    sampler = LAB / "idle"
    subprocess.run(
        [
            "xcrun",
            "clang++",
            "-std=c++17",
            "-O2",
            str(ROOT / "app/lab/idle.cc"),
            "-o",
            str(sampler),
        ],
        check=True,
    )
    time.sleep(1)
    child = subprocess.check_output(
        ["pgrep", "-P", str(browser.pid), "-x", "Plico"], text=True
    ).strip()
    if not child.isdecimal() or browser.poll() is not None:
        raise SystemExit("Ambiguous Helium host")
    command = subprocess.check_output(
        ["ps", "-ww", "-p", child, "-o", "command="], text=True
    )
    if not command.startswith(str(host) + " " + origin()):
        raise SystemExit("Host identity changed")
    data = subprocess.check_output([str(sampler), child, "10"], text=True)
    (profile / "idle.json").write_text(data)
    print(data)


def launch(test, smoke, measure):
    if LAB.resolve() != LAB:
        raise SystemExit("Refusing redirected lab directory")
    LAB.mkdir(parents=True, exist_ok=True)
    if (
        subprocess.check_output(
            ["sysctl", "-n", "kern.memorystatus_vm_pressure_level"]
        ).strip()
        != b"1"
    ):
        raise SystemExit("Memory pressure is not Normal")
    profile = Path(tempfile.mkdtemp(prefix="probe-" if test else "demo-", dir=LAB))
    (profile / ".plico-isolated").touch()
    host = ROOT / "build/Lab/Plico.app/Contents/MacOS/Plico"
    if test:
        host = profile / "peer.py"
        shutil.copyfile(ROOT / "app/lab/helium-peer.py", host)
        host.chmod(0o700)
    if not host.is_file() or not os.access(host, os.X_OK):
        raise SystemExit(f"Build Plico first: {host}")
    hosts = profile / "NativeMessagingHosts"
    hosts.mkdir()
    (hosts / f"{HOST}.json").write_text(
        json.dumps(
            {
                "name": HOST,
                "description": "Plico lab host",
                "path": str(host),
                "type": "stdio",
                "allowed_origins": [origin()],
            }
        )
    )
    args = [
        f"--user-data-dir={profile}",
        f"--load-extension={EXTENSION}",
        "--no-first-run",
        "--no-default-browser-check",
        "--use-mock-keychain",
        "--disable-background-networking",
    ]
    if not (test or smoke):
        subprocess.run(
            [
                "open",
                "-g",
                "-n",
                "-a",
                str(BROWSER.parents[2]),
                "--args",
                *args,
                "about:blank",
            ],
            check=True,
        )
        print("Launched isolated Helium", profile)
        return
    with (profile / "browser.log").open("w") as log:
        proc = subprocess.Popen(
            [str(BROWSER), *args, "--headless=new", "about:blank"],
            stdout=log,
            stderr=log,
            start_new_session=True,
        )
        try:
            limit = time.monotonic() + 24
            result = profile / ("Plico/locations.json" if smoke else "result.json")
            while (
                not result.exists() and proc.poll() is None and time.monotonic() < limit
            ):
                time.sleep(0.1)
            if not result.exists():
                raise SystemExit(f"No reply from isolated Helium, see {profile}")
            report = json.loads(result.read_text())
            if smoke:
                current = report[0]
                assert any(
                    tab["id"] == current["active"]
                    for lane in current["lanes"]
                    for tab in lane["tabs"]
                )
                print("Verified headless Helium → Plico checkpoint in", profile)
                if measure:
                    idle_sample(proc, host, profile)
                return
            print(report)
            if not report.get("passed"):
                raise SystemExit(1)
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=10)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--test", action="store_true", help="run disposable headless native-peer tests"
    )
    mode.add_argument(
        "--smoke",
        action="store_true",
        help="verify actual Swift app with disposable headless Helium",
    )
    mode.add_argument(
        "--idle",
        action="store_true",
        help="smoke test and sample the real host for ten seconds",
    )
    flags = parser.parse_args()
    launch(flags.test, flags.smoke or flags.idle, flags.idle)

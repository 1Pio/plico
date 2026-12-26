import argparse
import json
import os
import secrets
import select
import socket
import subprocess
import tempfile
import time
from functools import partial
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from queue import Empty, Queue
from statistics import median
from threading import Thread
from urllib.parse import parse_qs, urlsplit

ROOT = Path(__file__).resolve().parents[2]
LAB = ROOT / ".local/ardia-lab"
APP = "/Applications/Ardia.app/Contents/MacOS/Ardia"
CLI = Path.home() / ".local/bin/ardia"
QUERY = "IANA example domains"


def arguments(profile, demo=False):
    options = (
        ["--disable-features=MediaRouter", "--no-default-browser-check"]
        if demo
        else ["--background"]
    )
    return [APP, "--data-dir", str(profile), *options, "--no-onboarding"]


def check_location(directory):
    if directory != LAB and directory.parent != LAB:
        raise SystemExit("Not a Plico lab directory")
    if directory.resolve() != directory or not (directory / ".plico-lab").is_file():
        raise SystemExit("Refusing unmarked or redirected Ardia lab")
    for name in (".plico-lab", "profile", "pid", "profile/ArdiaControl.sock"):
        path = directory / name
        if path.is_symlink():
            raise SystemExit("Refusing redirected Ardia lab file")


def checked_profile(directory, allow_demo=False):
    check_location(directory)
    profile = directory / "profile"
    pid = int((directory / "pid").read_text())
    command = subprocess.check_output(
        ["ps", "-ww", "-p", str(pid), "-o", "command="], text=True
    )
    allowed = [" ".join(arguments(profile))]
    if allow_demo:
        allowed.append(" ".join(arguments(profile, demo=True)))
    if command.strip() not in allowed:
        raise SystemExit("Not the isolated Ardia process")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as peer:
        peer.settimeout(2)
        peer.connect(str(profile / "ArdiaControl.sock"))
        if peer.getsockopt(0, 2) != pid:
            raise SystemExit("Control socket belongs to another process")
    return profile


def call(directory, method, **params):
    profile = checked_profile(directory, allow_demo=method == "status")
    result = subprocess.check_output(
        [
            CLI,
            "--data-dir",
            str(profile),
            "call",
            method,
            "--params",
            json.dumps(params),
            "--json",
        ],
        env=dict(os.environ, ARDIA_DATA_DIR=str(profile)),
        timeout=15,
    )
    return json.loads(result)


def start(directory, demo=False):
    pressure = subprocess.check_output(
        ["sysctl", "-n", "kern.memorystatus_vm_pressure_level"]
    )
    if pressure.strip() != b"1":
        raise SystemExit("Memory pressure is not Normal")
    check_location(directory)
    profile = directory / "profile"
    if len(os.fsencode(profile / "ArdiaControl.sock")) > 100:
        raise SystemExit("Ardia needs a shorter path for its control socket")
    profile.mkdir(mode=0o700, exist_ok=True)
    if (profile / "ArdiaControl.sock").exists():
        raise SystemExit("Existing Ardia lab socket. Check the running instance first.")
    env = {
        key: value for key, value in os.environ.items() if not key.startswith("ARDIA_")
    }
    env.update(ARDIA_DATA_DIR=str(profile), ARDIA_TELEMETRY="0")
    if not demo:
        env.update(ARDIA_BACKGROUND="1", ARDIA_TEST_INPUT="1")
    process = subprocess.Popen(
        arguments(profile, demo),
        env=env,
        start_new_session=True,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    (directory / "pid").write_text(f"{process.pid}\n")
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline and process.poll() is None:
        if (profile / "ArdiaControl.sock").is_socket():
            return process
        time.sleep(0.1)
    if process.poll() is None:
        process.terminate()
    raise SystemExit("Isolated Ardia did not open its control socket")


def conflict(directory):
    send = partial(call, directory)

    window = send("status")["focusedWindow"]
    ops = [
        {
            "op": "group.create",
            "name": "Lab A",
            "pinned": False,
            "urls": ["https://example.com/#a", "https://example.org/#b"],
        },
        {
            "op": "group.create",
            "name": "Lab B",
            "pinned": False,
            "urls": ["https://example.net/#c"],
        },
        {"op": "open", "urls": ["https://example.com/#d"], "activate": True},
    ]
    result = send("apply", ops=ops)
    if not result["ok"]:
        raise SystemExit("Could not create test groups")
    target = result["results"][0]["tabs"][1]
    if not send("apply", ops=[{"op": "tab.activate", "tab": target}])["ok"]:
        raise SystemExit("Could not activate grouped tab")

    def state():
        tabs = send("tabs.list")
        groups = {t["group"] for t in tabs if t["group"]}
        return {
            "tabs": len(tabs),
            "groups": len(groups),
            "active": [t["id"] for t in tabs if t["active"]],
        }

    before = state()
    if before["groups"] != 2 or before["active"] != [target]:
        raise SystemExit("Unexpected test layout")
    queued = send("input", window=window, type="key", key="cmd-shift-k", native=True)
    if queued["window"] != window or queued["queued"] != 2:
        raise SystemExit("Cmd+Shift+K was not delivered")
    time.sleep(1)
    after = state()
    print(
        {
            "before": before,
            "after": after,
            "recentlyClosed": [t["kind"] for t in send("closed.list")],
        }
    )
    if after != {"tabs": 1, "groups": 1, "active": [target]}:
        raise SystemExit("Native Cmd+Shift+K behavior changed")


def bang(directory):
    send = partial(call, directory)

    send(
        "settings.set",
        values={
            "searchEngine": "brave",
            "newTabOpens": "commandBar",
            "newTabCommandBar": "compact",
        },
    )
    if [e["id"] for e in send("search.engines") if e["default"]] != ["brave"]:
        raise SystemExit("Brave is not the selected search engine")
    window = send("status")["focusedWindow"]
    opened = send(
        "apply",
        ops=[
            {
                "op": "open",
                "urls": ["https://example.org/"],
                "activate": True,
                "window": window,
            }
        ],
    )
    if (
        not opened["ok"]
        or opened["windows"][0]["activeTab"] != opened["results"][0]["tabs"][0]
    ):
        raise SystemExit("Could not open the test page")
    baseline = {tab["id"] for tab in send("tabs.list")}
    for action in [
        {"type": "key", "key": "cmd-t", "native": True},
        {"type": "insert_text", "text": "!yt " + QUERY},
        {"type": "key", "key": "enter", "native": True},
    ]:
        queued = send("input", window=window, **action)
        if not queued["queued"] or queued["window"] != window:
            raise SystemExit("Input was not queued on the test window")
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        for tab in send("tabs.list"):
            if tab["id"] in baseline or not tab["active"] or tab["window"] != window:
                continue
            url = urlsplit(tab["url"])
            if (
                url.scheme == "https"
                and url.hostname == "www.youtube.com"
                and url.path == "/results"
                and parse_qs(url.query).get("search_query") == [QUERY]
                and QUERY in tab["title"]
                and "YouTube" in tab["title"]
            ):
                print(f"Brave · Cmd+T · !yt {QUERY} → {tab['url']} · {tab['title']}")
                return
        time.sleep(0.25)
    raise SystemExit("No new YouTube result tab with the expected query and title")


class Witness(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        seen = time.monotonic_ns()
        if not self.path.startswith(self.server.prefix):
            self.send_error(404)
            return
        path = self.path[len(self.server.prefix) :]
        if path in ("a", "b"):
            body = f"""<!doctype html><title>Plico {path}</title><style>
                html {{background:black}} html.visible {{background:{"red" if path == "a" else "green"}}}
                </style><script>
                let revision = 0
                function changed() {{
                    const current = ++revision
                    document.documentElement.classList.toggle("visible", !document.hidden)
                    if (document.hidden) return
                    fetch("{path}/visible")
                    requestAnimationFrame(() => requestAnimationFrame(() => {{
                        if (!document.hidden && revision === current) fetch("{path}/frame")
                    }}))
                }}
                document.addEventListener("visibilitychange", changed)
                changed()
                </script>""".encode()
        elif path in ("a/visible", "b/visible", "a/frame", "b/frame"):
            self.server.samples.put((path, seen))
            body = b""
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)


def witnessed(samples, page, start):
    times = {}
    deadline = time.monotonic() + 5
    while len(times) < 2:
        try:
            key, seen = samples.get(timeout=max(0, deadline - time.monotonic()))
        except Empty:
            raise SystemExit(f"No visibility/frame signal for fixture {page}") from None
        if key.startswith(page + "/") and seen >= start:
            times[key.split("/")[1]] = seen
    return times["visible"], times["frame"]


def activate(tab):
    profile = checked_profile(LAB)
    params = {"ops": [{"op": "tab.activate", "tab": tab}]}
    cmd = [
        CLI,
        "--data-dir",
        str(profile),
        "call",
        "apply",
        "--json",
        "--params",
        json.dumps(params),
    ]
    start = time.monotonic_ns()
    result = json.loads(subprocess.check_output(cmd, timeout=10))
    if not result["ok"] or result["windows"][0]["activeTab"] != tab:
        raise SystemExit("Wrong active tab")
    return start, time.monotonic_ns()


def read_line(process, prefix):
    if not select.select([process.stdout], [], [], 12)[0]:
        raise SystemExit(f"Timed out waiting for Plico {prefix}")
    line = process.stdout.readline().decode().strip()
    if line.split()[:1] != [prefix]:
        raise SystemExit(f"Expected {prefix} from Plico, got {line!r}")
    return line


def measure(plico, rapid=False):
    checked_profile(LAB)
    app = ROOT / "build/Lab/Plico.app/Contents/MacOS/Plico"
    if plico and not app.is_file():
        raise SystemExit("Build Plico before measuring")
    previous = call(LAB, "status")
    if previous["windows"] != 1:
        raise SystemExit("Timing needs one isolated Ardia window")
    process = None
    ids = []
    server = ThreadingHTTPServer(("127.0.0.1", 0), Witness)
    server.samples = Queue()
    server.prefix = "/" + secrets.token_hex(12) + "/"
    base = f"http://127.0.0.1:{server.server_port}{server.prefix}"
    Thread(target=server.serve_forever, daemon=True).start()
    try:
        hashes = []
        for page in "ab":
            start = time.monotonic_ns()
            result = call(
                LAB,
                "apply",
                ops=[
                    {
                        "op": "open",
                        "urls": [base + page],
                        "activate": True,
                        "window": previous["focusedWindow"],
                    }
                ],
            )
            if not result["ok"]:
                raise SystemExit("Cannot open timing fixture")
            ids.append(result["results"][0]["tabs"][0])
            witnessed(server.samples, page, start)
            hashes.append(bitmap(ids[-1]))
        if hashes[0] == hashes[1]:
            raise SystemExit("Compositor did not distinguish the pages")
        start, _ = activate(ids[0])
        witnessed(server.samples, "a", start)
        tabs = call(LAB, "tabs.list")
        loose = [t["id"] for t in tabs if not t["group"] and not t["pinned"]]
        if loose[-2:] != ids or [t["id"] for t in tabs if t["active"]] != ids[:1]:
            raise SystemExit("Expected two adjacent loose tabs")
        if plico:
            process = subprocess.Popen(
                [app, "--measure-ardia"],
                cwd=ROOT,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                bufsize=0,
            )
            read_line(process, "READY")
        samples = []
        for i in [1, 0] * 6:
            if not rapid:
                checked_profile(LAB)
            if process:
                step = b"l\n" if i else b"h\n"
                process.stdin.write(step.upper() if rapid else step)
                start = int(read_line(process, "START").split()[1])
                ack = int(read_line(process, "ACK").split()[1])
            else:
                start, ack = activate(ids[i])
            visible, frame = witnessed(server.samples, "ab"[i], start)
            if (not rapid or len(samples) == 11) and (
                bitmap(ids[i]) != hashes[i]
                or call(LAB, "status")["activeTab"] != ids[i]
            ):
                raise SystemExit(
                    "Active tab or visible compositor pixels did not match"
                )
            samples.append([round((n - start) / 1e6, 2) for n in (visible, frame, ack)])
        print(
            json.dumps(
                {
                    "driver": "Plico" if plico else "CLI",
                    "fields_ms": ["visibility", "doubleRAF", "ack"],
                    "samples": samples,
                    "median": [round(median(v), 2) for v in zip(*samples)],
                }
            )
        )
    finally:
        if process and process.poll() is None:
            try:
                process.stdin.write(b"quit\n")
                process.wait(timeout=10)
            except (BrokenPipeError, subprocess.TimeoutExpired):
                process.terminate()
                process.wait(timeout=5)
        server.shutdown()
        server.server_close()
        if ids:
            current = {t["id"]: t for t in call(LAB, "tabs.list")}
            for i, tab in enumerate(ids):
                if tab not in current or current[tab]["url"] != base + "ab"[i]:
                    raise SystemExit(
                        "Fixture changed. Refusing to close unrelated tabs"
                    )
            if previous["activeTab"] in current:
                activate(previous["activeTab"])
            if not call(LAB, "apply", ops=[{"op": "tab.close", "tabs": ids}])["ok"]:
                raise SystemExit("Cannot close test tabs")


def bitmap(tab):
    shot = call(
        LAB, "tabs.screenshot", tab=tab, format="png", maxEdge=64, freshFrame=False
    )
    if shot["tab"] != tab or not shot["bitmapHash"]:
        raise SystemExit("No compositor bitmap")
    return shot["bitmapHash"]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "command",
        choices=[
            "launch",
            "demo",
            "board",
            "status",
            "quit",
            "bang",
            "conflict",
            "timing",
            "rapid",
            "baseline",
        ],
    )
    command = parser.parse_args().command
    if LAB.resolve() != LAB:
        raise SystemExit("Refusing redirected lab")
    if command in ("launch", "demo", "board", "bang", "conflict") and not LAB.exists():
        LAB.mkdir(mode=0o700, parents=True)
        (LAB / ".plico-lab").touch()
    check_location(LAB)
    if command in ("timing", "rapid", "baseline"):
        measure(command != "baseline", command == "rapid")
    elif command in ("bang", "conflict"):
        directory = Path(tempfile.mkdtemp(dir=LAB, prefix=""))
        (directory / ".plico-lab").touch()
        process = start(directory)
        try:
            {"bang": bang, "conflict": conflict}[command](directory)
        finally:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=15)
    elif command == "board":
        app = ROOT / "build/Lab/Plico.app/Contents/MacOS/Plico"
        if not app.is_file():
            raise SystemExit("Build Plico first")
        if not (LAB / "profile/ArdiaControl.sock").exists():
            start(LAB, demo=True)
        checked_profile(LAB, allow_demo=True)
        os.execv(app, [str(app), "--panel"])
    elif command in ("launch", "demo"):
        print("Isolated Ardia", start(LAB, demo=command == "demo").pid, LAB / "profile")
    elif command == "quit":
        call(LAB, "quit")
    else:
        print(call(LAB, "status"))


if __name__ == "__main__":
    main()

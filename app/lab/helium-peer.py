#!/usr/bin/python3
import base64
import json
import secrets
import statistics
import struct
import sys
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from queue import Empty, Queue

PROFILE = Path(__file__).resolve().parent
PREFIX = "/" + secrets.token_hex(16)
events = Queue()
frames = Queue()
report = {}


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if not self.path.startswith(PREFIX + "/"):
            self.send_error(404)
            return
        page = self.path.split("/")[-1]
        if self.path.startswith((PREFIX + "/seen/", PREFIX + "/frame/")):
            sink = frames if "/frame/" in self.path else events
            sink.put((page, time.monotonic_ns()))
            self.send_response(204)
            self.end_headers()
            return
        if page == "favicon.png":
            report["icon_served"] = True
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.end_headers()
            self.wfile.write(
                base64.b64decode(
                    "iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAAKUlEQVR4nO3NQQkAAAgEsKthc9tqCh/CYP+lek5FIBAIBAKBQCAQfAkW2dbAW7cinU4AAAAASUVORK5CYII="
                )
            )
            return
        if page not in ("A", "B", "C", "D"):
            self.send_error(404)
            return
        body = f"""<!doctype html><title>Fixture {page}</title><link rel="icon" href="favicon.png">
        <script>
        let generation = 0;
        function signal() {{
          const ticket = ++generation;
          if (document.hidden) return;
          fetch('seen/{page}', {{cache:'no-store'}});
          requestAnimationFrame(() => requestAnimationFrame(() => {{
            if (!document.hidden && ticket === generation) fetch('frame/{page}', {{cache:'no-store'}});
          }}));
        }}
        document.addEventListener('visibilitychange', signal);
        signal();
        </script>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def receive():
    (size,) = struct.unpack("=I", sys.stdin.buffer.read(4))
    assert size <= 1000000
    msg = json.loads(sys.stdin.buffer.read(size))
    while msg["type"] == "icon":
        assert msg["protocol"] == 1 and len(msg["data"]) <= 44000
        assert base64.b64decode(msg["data"]).startswith(b"\x89PNG")
        report["icon"] = True
        (size,) = struct.unpack("=I", sys.stdin.buffer.read(4))
        assert size <= 1000000
        msg = json.loads(sys.stdin.buffer.read(size))
    assert msg["type"] == "snapshot" and msg["protocol"] == 1
    return msg


def command(state, kind, reject=False, **fields):
    request = secrets.token_hex(12)
    msg = {**state, "query": "", **fields, "request": request, "type": kind}
    data = json.dumps(msg).encode()
    sys.stdout.buffer.write(struct.pack("=I", len(data)) + data)
    sys.stdout.buffer.flush()
    while True:
        reply = receive()
        if reply.get("request") == request:
            assert bool(reply.get("error")) == reject, (kind, reply.get("error"))
            return reply


def visible(page, queue=events, since=0):
    while True:
        name, when = queue.get(timeout=2)
        if name == page and when >= since:
            return when


def group(slot, tabs, title):
    return {
        "id": f"new:{slot}",
        "slot": slot,
        "tabs": tabs,
        "name": title,
        "color": "blue",
    }


def order(state):
    return [
        (l["slot"], l["name"], "".join(t["url"][-1] for t in l["tabs"]))
        for l in state["lanes"]
    ]


def timings(values):
    return {
        "median_ms": round(statistics.median(values), 2),
        "p95_ms": round(sorted(values)[18], 2),
    }


def exercise(base):
    state = receive()
    assert state["epoch"] and state["window"]
    time.sleep(0.6)
    state = command(state, "refresh")
    for page in "ABCD":
        state = command(state, "edit" if page == "A" else "search", query=base + page)
        visible(page)
        if page == "A":
            time.sleep(0.45)
    while any(
        not t["title"].startswith("Fixture ")
        for lane in state["lanes"]
        for t in lane["tabs"]
    ):
        state = receive()
    (loose,) = state["lanes"]
    a, b, c, d = loose["tabs"]
    state = command(state, "commit", reject=True, revision=state["revision"] - 1)
    state = command(state, "commit", reject=True, active="0")
    state = command(
        state, "commit", reject=True, lanes=[{**loose, "tabs": [a, a, c, d]}]
    )
    assert order(state) == [(0, "", "ABCD")]
    report["stale_identity_duplicate_rejected"] = True
    layout = [
        {**loose, "tabs": [a]},
        group(5, [c, b], "Research"),
        group(2, [d], "Reading"),
    ]
    state = command(state, "commit", lanes=layout, active=a["id"])
    assert order(state) == [(0, "", "A"), (5, "Research", "CB"), (2, "Reading", "D")], (
        order(state)
    )
    visible("A")
    loose, research, reading = state["lanes"]
    state = command(state, "commit", lanes=[reading, {**research, "tabs": [b, a, c]}])
    assert order(state) == [(2, "Reading", "D"), (5, "Research", "BAC")], order(state)
    assert state["lanes"][0]["id"] == reading["id"]
    report["groups_move_reorder_slots"] = True
    before = state
    state = command(state, "close", active=c["id"])
    assert state["active"] == a["id"]
    state = command(state, "close", active=d["id"])
    assert state["active"] == a["id"]
    report["background_closes_preserved_page"] = True
    assert order(state) == [(5, "Research", "BA")]
    state = command(state, "restore", lanes=before["lanes"])
    assert order(state) == order(before), order(state)
    report["recovered_last_and_partial_group"] = True
    while any(
        not t["title"].startswith("Fixture ")
        for lane in state["lanes"]
        for t in lane["tabs"]
    ):
        state = receive()
    ack, shown, rendered = [], [], []
    for tab in [b, a] * 10:
        start = time.monotonic_ns()
        state = command(state, "commit", active=tab["id"])
        ack.append((time.monotonic_ns() - start) / 1e6)
        assert state["active"] == tab["id"]
        shown.append((visible(tab["url"][-1], events, start) - start) / 1e6)
        rendered.append((visible(tab["url"][-1], frames, start) - start) / 1e6)
    report["switch_ack_20"] = timings(ack)
    report["page_visibility_loopback_20"] = timings(shown)
    report["second_raf_loopback_20"] = timings(rendered)
    assert report.get("icon_served") and report.get("icon")
    state = command(state, "close", active=a["id"])
    assert state["active"] != a["id"]
    assert all(t["id"] != a["id"] for lane in state["lanes"] for t in lane["tabs"])
    report["active_close_selected_survivor"] = True
    report["passed"] = True


if __name__ == "__main__":
    assert (PROFILE / ".plico-isolated").is_file() and PROFILE.name.startswith("probe-")
    assert sys.argv[1] == "chrome-extension://baedceamflgfanjingjiinnhmhfjopbk/"
    try:
        with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            exercise(f"http://127.0.0.1:{server.server_port}{PREFIX}/")
    except (AssertionError, Empty, OSError, ValueError, KeyError, struct.error):
        report["failure"] = traceback.format_exc()
    staged = PROFILE / "result.tmp"
    staged.write_text(json.dumps(report))
    staged.replace(PROFILE / "result.json")

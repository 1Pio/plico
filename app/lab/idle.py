import select
import subprocess as sp
import time

from ardia import LAB, ROOT, checked_profile

checked_profile(LAB)
target = ROOT / "build/Lab"
meter = target / "idle"
app = target / "Plico.app/Contents/MacOS/Plico"
sp.run(
    ["xcrun", "clang++", "-std=c++17", "-O2", ROOT / "app/lab/idle.cc", "-o", meter],
    check=True,
)
for mode in ("--ardia", "--measure-ardia"):
    proc = sp.Popen([app, mode], stdin=sp.PIPE, stdout=sp.PIPE)
    try:
        if mode == "--measure-ardia" and (
            not select.select([proc.stdout], [], [], 8)[0]
            or proc.stdout.readline() != b"READY\n"
        ):
            raise SystemExit("Ardia bridge did not start")
        time.sleep(1.5)
        print("Inactive" if mode == "--ardia" else "Listening", flush=True)
        sp.run([meter, str(proc.pid), "15"], check=True)
    finally:
        if mode == "--ardia":
            proc.terminate()
        proc.communicate(input=b"quit\n", timeout=6)

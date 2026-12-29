import argparse
import base64
import hashlib
import json
import os
import pathlib
import shutil
import signal
import subprocess
import tempfile
import time
import uuid

import legacy as old

ROOT = pathlib.Path(__file__).resolve().parents[2]


IDENTITY = "baedceamflgfanjingjiinnhmhfjopbk"
NAME = "cc.helwig.plico"


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def canonical(value):
    return (
        json.dumps(value, separators=(",", ":"), ensure_ascii=False, sort_keys=True)
        .replace("/", "\\/")
        .encode()
    )


def payload(path):
    old.unlinked(path)
    return (
        old.tree_hash(path)
        if path.is_dir()
        else hashlib.sha256(path.read_bytes()).hexdigest()
    )


def move(source, target, expected):
    require(payload(source) == expected, "Plico files changed during migration.")
    old.unlinked(target)
    old.move_without_replacement(source, target)


def process(pid, expected):
    def read(number, fields):
        result = subprocess.run(
            ["ps", "-ww", "-p", str(number), "-o", fields],
            capture_output=True,
            text=True,
            check=False,
        )
        return result.stdout.strip()

    fields = read(pid, "uid=,ppid=,command=").split(maxsplit=2)
    if not fields:
        return False
    require(
        len(fields) == 3 and fields[0] == str(os.getuid()) and fields[2] == expected,
        "Quit the legacy Plico companion before replacing it.",
    )
    parent = read(int(fields[1]), "comm=")
    require(
        parent.endswith("/Helium.app/Contents/MacOS/Helium"), "Unexpected host parent."
    )
    return True


def stop_legacy():
    binary = old.APP / "Contents/MacOS/plico-companion"
    expected = f"{binary} chrome-extension://{IDENTITY}/"
    result = subprocess.run(
        ["pgrep", "-U", str(os.getuid()), "-x", "plico-companion"],
        capture_output=True,
        text=True,
        check=False,
    )
    require(result.returncode in (0, 1), "Cannot check the legacy process.")
    pids = [int(p) for p in result.stdout.split()]
    for pid in pids:
        if process(pid, expected):
            os.kill(pid, signal.SIGTERM)
    for pid in pids:
        for _ in range(30):
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                break
            time.sleep(0.1)
        else:
            raise ValueError("The old companion did not exit.")
    require(
        subprocess.run(result.args, capture_output=True, check=False).returncode == 1,
        "The original host is still running.",
    )


def paths():
    support = old.SUPPORT.parent / "Plico"
    host = old.HOST.with_name(NAME + ".json")
    app = old.APP.with_name("Plico.app")
    for path in [support, host, app, support / "Rollback"]:
        old.unlinked(path)
    return app, host, support / "Rollback"


def prepare(app, stage):
    source = app / "Contents/Resources/Helium"
    folder = stage / "extension"
    folder.mkdir(mode=0o700)
    digest = {}
    for name in ["manifest.json", "model.mjs", "bridge.mjs"]:
        old.unlinked(source / name)
        data = (source / name).read_bytes()
        (folder / name).write_bytes(data)
        digest[name] = base64.b64encode(hashlib.sha256(data).digest()).decode()
    (folder / ".plico-bridge").write_bytes(canonical(digest))
    key = base64.b64decode(
        json.loads((folder / "manifest.json").read_bytes())["key"], validate=True
    )
    derived = "".join(
        chr(97 + int(n, 16)) for n in hashlib.sha256(key).hexdigest()[:32]
    )
    require(derived == IDENTITY, "The new extension identity is different.")
    (stage / "host.json").write_bytes(
        canonical(
            {
                "name": NAME,
                "type": "stdio",
                "description": "Plico",
                "path": str(app / "Contents/MacOS/Plico"),
                "allowed_origins": [f"chrome-extension://{IDENTITY}/"],
            }
        )
    )


def layout(backup):
    _, host, _ = paths()
    return [
        (old.HOST, backup / "legacy.json"),
        (old.APP, backup / old.APP.name),
        (old.EXTENSION, backup / "legacy-extension"),
        (old.RECEIPT, backup / "installation.json"),
        (backup / "extension", old.EXTENSION),
        (backup / "host.json", host),
    ]


def recover(backup):
    old.unlinked(backup / "migration.json")
    hashes = json.loads((backup / "migration.json").read_bytes())
    steps = layout(backup)
    require(len(hashes) == len(steps), "Incomplete migration record.")
    staged, live = steps[4]
    bridge = staged if staged.exists() else live
    if bridge.exists() and payload(bridge) != hashes[4]:
        app, _, _ = paths()
        old.signature(app)
        with tempfile.TemporaryDirectory(dir=backup) as folder:
            reference = pathlib.Path(folder)
            prepare(app, reference)
            updated = payload(reference / "extension")
            require(
                payload(bridge) == updated and payload(reference / "host.json") == hashes[5],
                "Bridge differs from both the migration record and installed Plico.",
            )
            hashes[4] = updated
    for (src, dest), digest in reversed(list(zip(steps, hashes))):
        if src.exists() and payload(src) == digest:
            continue
        require(
            not src.exists() and dest.exists() and payload(dest) == digest,
            "Files changed since migration. No unverified files will be replaced.",
        )
        move(dest, src, digest)
    old.installed()
    print("Verified original companion, receipt, registration and extension.")


def migrate(stop):
    app, host, root = paths()
    receipt = old.installed()
    require(
        receipt["extension_id"] == IDENTITY
        and receipt["signing_requirement"] == old.signature(old.APP),
        "Unrecognized legacy installation.",
    )
    require(
        not host.exists() and not host.is_symlink(),
        "A Plico registration already exists.",
    )
    require(
        old.tree_hash(app) == old.tree_hash(ROOT / "build/Daily/Plico.app"),
        "Install the verified Plico app from this build first.",
    )
    old.signature(app)
    backup = root / str(uuid.uuid4())
    backup.mkdir(mode=0o700, parents=True)
    prepare(app, backup)
    steps = layout(backup)
    hashes = [payload(src) for src, _ in steps]
    (backup / "migration.json").write_bytes(canonical(hashes))
    print("Rollback folder", backup, flush=True)
    try:
        for i, ((src, dest), digest) in enumerate(zip(steps, hashes)):
            move(src, dest, digest)
            if i == 0:
                stop()
        old.signature(backup / old.APP.name)
        require(
            all(payload(dest) == digest for (_, dest), digest in zip(steps, hashes)),
            "Installation verification failed.",
        )
        if stop is stop_legacy:
            result = subprocess.check_output(
                [app / "Contents/MacOS/Plico", "--diagnose"], text=True
            )
            require(
                "Helium registered: true" in result
                and "legacy active: false" in result
                and "Helium files match: true" in result,
                "The installed app could not verify the registration.",
            )
    except BaseException:
        recover(backup)
        raise
    print("Helium registration migrated. Reload Plico once in helium://extensions.")
    return backup


def test():
    folder = pathlib.Path(tempfile.mkdtemp(dir=ROOT / "build/Daily"))
    old.HOME = folder
    old.SUPPORT = folder / "support/legacy"
    old.APP = folder / "Plico Helium Companion.app"
    old.EXTENSION = old.SUPPORT / "extension"
    old.BROWSER = old.SUPPORT.parent / "browser"
    old.HOST = old.BROWSER / "hosts/legacy.json"
    old.RECEIPT = old.SUPPORT / "installation.json"
    old.EXTENSION.mkdir(parents=True)
    old.HOST.parent.mkdir(parents=True)
    old.HOST.write_bytes(canonical(old.registration(IDENTITY)))
    for app in [old.APP, paths()[0]]:
        shutil.copytree(ROOT / "build/Daily/Plico.app", app)
    old.RECEIPT.write_bytes(
        canonical(
            {
                "extension_id": IDENTITY,
                "app_sha256": payload(old.APP),
                "extension_sha256": payload(old.EXTENSION),
                "signing_requirement": old.signature(old.APP),
            }
        )
    )

    def interrupted():
        raise InterruptedError()

    try:
        migrate(interrupted)
        raise AssertionError("Expected interruption")
    except InterruptedError:
        old.installed()
    backup = migrate(lambda: None)
    require(not old.APP.exists() and paths()[1].exists(), "Incomplete handoff.")
    journal = backup / "migration.json"
    previous = json.loads(journal.read_bytes())
    previous[4] = hashlib.sha256(b"previous bridge").hexdigest()
    journal.write_bytes(canonical(previous))
    bridge = old.EXTENSION / "bridge.mjs"
    original = bridge.read_bytes()
    bridge.write_bytes(b"unrecognized")
    try:
        recover(backup)
        raise AssertionError("Expected changed bridge refusal")
    except ValueError:
        require(paths()[1].exists(), "Registration moved before bridge validation.")
    bridge.write_bytes(original)
    recover(backup)
    recover(backup)
    print("PASS interruption, bridge update, tamper refusal and repeatable rollback")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument("--replace", action="store_true")
    modes.add_argument("--rollback", type=uuid.UUID)
    modes.add_argument("--test", action="store_true")
    args = parser.parse_args()
    if args.test:
        test()
    elif args.rollback:
        recover(paths()[2] / str(args.rollback))
    else:
        migrate(stop_legacy)

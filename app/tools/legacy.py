import ctypes
import hashlib
import json
import os
import pathlib
import subprocess

HOME = pathlib.Path.home()
SUPPORT = HOME / "Library/Application Support/Plico Helium Companion"
APP = HOME / "Applications/Plico Helium Companion.app"
EXTENSION = SUPPORT / "extension"
BROWSER = HOME / "Library/Application Support/net.imput.helium"
HOST = BROWSER / "NativeMessagingHosts/cc.helwig.plico.companion.json"
RECEIPT = SUPPORT / "installation.json"
HOST_NAME = "cc.helwig.plico.companion"


def unlinked(path):
    if path.absolute() != path.resolve():
        raise ValueError("Linked installation paths are not supported: " + str(path))


def move_without_replacement(source, target):
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    if rename(os.fsencode(source), os.fsencode(target), 4):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(target))


def tree_hash(path):
    if not path.is_dir():
        raise ValueError("Missing directory: " + str(path))
    unlinked(path)
    digest = hashlib.sha256()
    for item in sorted(path.rglob("*")):
        if item.is_symlink():
            raise ValueError("Refusing symlink: " + str(item))
        if item.is_file():
            digest.update(str(item.relative_to(path)).encode() + b"\0")
            digest.update(hashlib.sha256(item.read_bytes()).digest())
        elif not item.is_dir():
            raise ValueError("Unexpected file type: " + str(item))
    return digest.hexdigest()


def signature(app):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    output = subprocess.check_output(
        ["codesign", "-d", "-r-", str(app)], stderr=subprocess.STDOUT, text=True
    )
    return output.split("designated => ", 1)[1].strip()


def registration(extension_id):
    return {
        "name": HOST_NAME,
        "description": "Plico Helium Companion",
        "path": str(APP / "Contents/MacOS/plico-companion"),
        "type": "stdio",
        "allowed_origins": ["chrome-extension://" + extension_id + "/"],
    }


def validate_paths():
    for path in [HOME, SUPPORT, APP, EXTENSION, BROWSER, HOST, RECEIPT]:
        unlinked(path)


def installed():
    validate_paths()
    receipt = json.loads(RECEIPT.read_text())
    if (
        tree_hash(APP) != receipt["app_sha256"]
        or tree_hash(EXTENSION) != receipt["extension_sha256"]
    ):
        raise ValueError(
            "Installed files differ from the receipt; nothing was changed."
        )
    if json.loads(HOST.read_text()) != registration(receipt["extension_id"]):
        raise ValueError("Native registration changed; nothing was changed.")
    signature(APP)
    return receipt

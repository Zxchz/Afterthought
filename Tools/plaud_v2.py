"""Private Mac inbox for the official Plaud CLI identity link. No API or token access."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

from plaud_inbox import stage, Unsupported

ROOT = Path.home() / ".local/afterthought-plaud"
CLI = ROOT / "node_modules/.bin/plaud"


def call(*args):
    return subprocess.run([CLI, *args], stdin=subprocess.DEVNULL, capture_output=True,
                          check=True, timeout=600).stdout


def scan(command=call):
    if command("version").splitlines()[0] != b"plaud 0.3.20":
        raise Unsupported
    found = {}
    args = []
    for _ in range(100):
        data = json.loads(command("recordings", "list", "--limit", "100", "--json", *args))
        for item in data["recordings"]:
            identity = item["file_id"]
            key = hashlib.sha256(identity.encode()).hexdigest()[:32]
            if key in found or not identity or identity.startswith("-"):
                raise Unsupported
            found[key] = identity
        cursor = data.get("next_cursor")
        if not cursor:
            return found
        args = ["--cursor", cursor]
    raise Unsupported


def sync(state, folder, mode, command=call):
    with (state / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        pending = {k:v for k,v in scan(command).items() if not (state / k).exists()}
        print("Unseen:", len(pending))
        if mode == "check" or (mode == "one" and len(pending) != 1):
            return
        if mode == "baseline":
            if (state / "ready").exists():
                raise Unsupported
            for key in pending:
                (state / key).touch()
            (state / "ready").touch()
            return
        if not (state / "ready").exists() or not folder.is_dir():
            raise Unsupported
        failed = 0
        for key, identity in pending.items():
            try:
                if not any(folder.glob(f"NotePin-{key}.*")):
                    with tempfile.TemporaryDirectory(dir=state) as tmp:
                        path = Path(tmp) / "original"
                        inventory = json.loads(command("recordings", "get", identity,
                                                       "--download-links", "--json"))
                        audio = [o for o in inventory["contents"]
                                 if o.get("content_type") == "AUDIO_TRANSCODED"
                                 and o.get("download_available") is True]
                        if len(audio) != 1:
                            raise Unsupported
                        result = json.loads(command("recordings", "get", identity,
                                                    "--output", str(path), "--json",
                                                    "--object-id", audio[0]["object_id"]))
                        if (result["content_type"] != "AUDIO_TRANSCODED"
                                or result["object_id"] != audio[0]["object_id"]
                                or result["file_id"] != identity):
                            raise Unsupported
                        with path.open("rb") as stream:
                            stage(stream, folder, key, result["bytes"])
                (state / key).touch()
            except (Unsupported, OSError, subprocess.SubprocessError, ValueError, KeyError):
                failed += 1
        print("Deferred:", failed)
        if failed:
            raise Unsupported


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["check", "baseline", "one", "sync"])
    parser.add_argument("state", type=Path)
    parser.add_argument("folder", type=Path)
    opts = parser.parse_args()
    try:
        opts.state.mkdir(exist_ok=True, mode=0o700)
        sync(opts.state, opts.folder, opts.mode)
    except Exception:
        raise SystemExit("Sync incomplete. Check CLI access, storage and format.") from None

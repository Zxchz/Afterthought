"""One bounded, owner-operated export pass using the public Plaud CLI. No daemon or login."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile
from urllib.parse import urlsplit
import urllib.request

VERSION = "0.3.19"
LIMIT = 512 * 1024 * 1024


class Unsupported(Exception):
    pass


def page_ids(output, page):
    # Only accept the complete plain-text table printed by CLI 0.3.19.
    lines = [s.strip() for s in output.splitlines() if s.strip()]
    if len(lines) < 4 or lines[-1] != f"Page {page}":
        raise Unsupported
    count = re.fullmatch(r"Files on this page: (\d+)", lines[0])
    if (not count or int(count[1]) != len(lines) - 4 or len(lines) > 54
            or lines[1].split() != ["ID", "NAME", "DATE", "DURATION"]
            or set(lines[2]) != {"─"}):
        raise Unsupported
    ids = []
    for row in lines[3:-1]:
        match = re.fullmatch(r"([A-Za-z0-9][A-Za-z0-9_-]{5,127})  .*?(?:\d{4}-\d{2}-\d{2}|-) +(?:\d+h\d{2}m|\d+m\d{2}s|\d+s|-)", row)
        if not match or match[1] in ids:
            raise Unsupported
        ids.append(match[1])
    return ids


def cli(*args):
    result = subprocess.run(["plaud", *args], capture_output=True, text=True, timeout=60,
                            env={**os.environ, "NO_COLOR": "1", "FORCE_COLOR": "0"},
                            stdin=subprocess.DEVNULL, check=True)
    return result.stdout


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        raise Unsupported


def audio_url(output, host):
    links = [s.strip() for s in output.splitlines() if s.strip().startswith("https://")]
    if len(links) != 1 or "Audio Download URL:" not in output:
        raise Unsupported
    u = urlsplit(links[0])
    if (u.hostname != host or u.username is not None or u.password is not None
            or u.port not in (None, 443) or u.fragment or not u.path
            or not re.fullmatch(r"[a-z0-9.-]+\.[a-z]{2,}", host)):
        raise Unsupported
    return links[0]


def stage(response, folder, key, expected):
    if not 0 < expected <= LIMIT:
        raise Unsupported
    with tempfile.TemporaryDirectory(dir=folder, prefix=".incoming-") as work:
        partial = Path(work) / "audio"
        with partial.open("xb") as f:
            while chunk := response.read(256 * 1024):
                if f.tell() + len(chunk) > expected:
                    raise Unsupported
                f.write(chunk)
            if f.tell() != expected:
                raise Unsupported
            f.flush()
            os.fsync(f.fileno())
        with partial.open("rb") as f:
            head = f.read(12)
        if head.startswith(b"RIFF") and head[8:] == b"WAVE":
            ext = "wav"
        elif head[4:8] == b"ftyp":
            ext = "m4a"
        elif head.startswith(b"ID3") or (len(head) >= 2 and head[0] == 255 and head[1] & 224 == 224):
            ext = "mp3"
        else:
            raise Unsupported
        # Verify that macOS can actually decode audio before exposing a file to Files.
        subprocess.run(["/usr/bin/afinfo", str(partial)], capture_output=True, check=True, timeout=30)
        dest = folder / f"NotePin-{key}.{ext}"
        if dest.exists():
            raise Unsupported
        partial.rename(dest)


def run(folder, host, baseline, command=cli, opener=None):
    import fcntl
    if not folder.is_dir() or folder.is_symlink():
        raise Unsupported
    state = folder / ".afterthought-plaud"
    state.mkdir(mode=0o700, exist_ok=True)
    if state.is_symlink():
        raise Unsupported
    with (state / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if command("version").splitlines()[:1] != [f"plaud {VERSION}"]:
            raise Unsupported
        initialized = state / "initialized"
        if baseline == initialized.exists():
            raise Unsupported
        ids = []
        for page in range(1, 21):
            batch = page_ids(command("files", "--page", str(page), "--page-size", "50"), page)
            if set(ids).intersection(batch):
                raise Unsupported
            ids.extend(batch)
            if len(batch) < 50:
                break
        else:
            raise Unsupported  # No silent partial baseline.
        if not ids and not baseline:
            print("No visible files. Check the signed-in personal workspace.")
            return
        added = deferred = 0
        for identity in ids:
            key = hashlib.sha256(identity.encode()).hexdigest()[:32]
            marker = state / key
            if marker.exists():
                continue
            if not baseline and not any(folder.glob(f"NotePin-{key}.*")):
                if added + deferred >= 10:
                    print("Batch limit reached. More files remain.")
                    break
                try:
                    url = audio_url(command("audio", identity), host)
                    client = opener or urllib.request.build_opener(NoRedirect())
                    with client.open(url, timeout=60) as response:
                        if response.status != 200:
                            raise Unsupported
                        stage(response, folder, key, int(response.headers.get("Content-Length", 0)))
                    added += 1
                except (Unsupported, OSError, ValueError, subprocess.SubprocessError):
                    deferred += 1
                    continue
            marker.touch(mode=0o600)
        if baseline:
            initialized.touch(mode=0o600)
            print(f"Baseline recorded. Skipped {len(ids)} existing files.")
        else:
            print(f"Staged {added}. Deferred {deferred}.")
            if deferred:
                raise Unsupported


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--baseline", action="store_true", help="Ignore all existing recordings.")
    parser.add_argument("--audio-host", required=True, help="Exact Plaud-authorized storage hostname.")
    parser.add_argument("--authorized-by-plaud", required=True, action="store_true",
                        help="Only after Plaud authorizes automated personal export.")
    options = parser.parse_args()
    os.umask(0o077)
    try:
        run(options.folder, options.audio_host, options.baseline)
    except (Exception, KeyboardInterrupt):
        # Subprocess and HTTP errors may include identifiers or signed URLs.
        raise SystemExit("Export incomplete. Check authorization, CLI version, folder, host and audio availability.") from None

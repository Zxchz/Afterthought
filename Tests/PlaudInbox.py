"""Offline integration test. No Plaud account, CLI or connection."""
import io
from pathlib import Path
import sys
import tempfile
import wave
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import plaud_inbox as inbox

def table(ids):
    rows = "".join(f"  {i:<34}  {'週末 launch 🧭':<36}  2026-12-12    3s\n" for i in ids)
    return f"\nFiles on this page: {len(ids)}\n\n  ID  NAME  DATE  DURATION\n  ─────\n{rows}\nPage 1\n"

def rejects(f):
    try:
        f()
    except inbox.Unsupported:
        return
    raise AssertionError("invalid input accepted")

host = "audio.example.org"
ids = ["synthetic_first"]
requests = []
def command(*args):
    if args == ("version",):
        return "plaud " + inbox.VERSION
    if args[0] == "files":
        return table(ids)
    requests.append(args[1])
    return f"Audio Download URL:\nhttps://{host}/fixture\n"

class Synthetic:
    incomplete = True
    def open(self, url, timeout):
        buf = io.BytesIO()
        with wave.open(buf, "wb") as f:
            f.setparams((1, 2, 16000, 0, "NONE", ""))
            f.writeframes(bytes(32000))
        buf.status = 200
        buf.headers = {"Content-Length": buf.tell() + int(self.incomplete)}
        buf.seek(0)
        return buf

rejects(lambda: inbox.page_ids(table(ids).replace("page: 1", "page: 2"), 1))
rejects(lambda: inbox.page_ids(table(ids * 2), 1))
rejects(lambda: inbox.audio_url("Audio Download URL:\nhttps://other.example.org/path", host))
with tempfile.TemporaryDirectory() as work:
    folder = Path(work)
    fake = Synthetic()
    def run(baseline=False):
        inbox.run(folder, host, baseline, command, fake)
    rejects(run)
    run(True)
    assert not requests
    ids.append("synthetic_second")
    rejects(run)
    assert not list(folder.glob("*.wav"))
    fake.incomplete = False
    run()
    run()
    assert len(list(folder.glob("*.wav"))) == 1 and requests == ["synthetic_second"] * 2
print("Baseline, Unicode, malformed pages, host pinning, partial transfer, retry and duplicate passed.")

"""Offline CLI double. No account or network."""
import json
from pathlib import Path
import sys
import tempfile
import wave

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
from plaud_v2 import sync, Unsupported

ids = ["existing"]
downloads = []
def command(*args):
    if args == ("version",):
        return b"plaud 0.3.20"
    if args[:2] == ("recordings", "list"):
        second = "--cursor" in args
        page = ids[1:] if second else ids[:1]
        return json.dumps(dict(recordings=[dict(file_id=i) for i in page],
                               next_cursor=None if second else "next"))
    assert args[:2] == ("recordings", "get")
    if "--download-links" in args:
        return json.dumps(dict(contents=[dict(content_type="AUDIO_TRANSCODED",
                                              download_available=True, object_id="mp3")]))
    downloads.append(args[2])
    path = Path(args[4])
    with wave.open(str(path), "wb") as f:
        f.setparams((1, 2, 16000, 0, "NONE", ""))
        f.writeframes(bytes(32000))
    return json.dumps(dict(file_id=args[2], content_type="AUDIO_TRANSCODED", object_id="mp3",
                           bytes=path.stat().st_size + int(len(downloads)==1)))

with tempfile.TemporaryDirectory() as tmp:
    state = Path(tmp)
    folder = state / "inbox"
    folder.mkdir()
    sync(state, folder, "baseline", command)
    ids.extend(["new1","new2"])
    try:
        sync(state, folder, "sync", command)
    except Unsupported:
        pass
    assert len(list(folder.iterdir())) == 1
    sync(state, folder, "sync", command)
    sync(state, folder, "sync", command)
    assert downloads == ["new1", "new2", "new1"]
    assert len(list(folder.iterdir())) == 2
    print("Two pages, delayed batch, interrupted copy, retry and repeat passed")

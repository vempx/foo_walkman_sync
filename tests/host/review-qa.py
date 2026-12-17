"""Exercise the packaged component with private playlists, a local volume and a disposable profile."""
import argparse
from contextlib import contextmanager
import ctypes as c
from ctypes import wintypes as w
import hashlib
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess as sp
import tempfile
import time
import uuid
import wave
import zipfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument("--arch", choices=("x64", "x86"), default="x64")
parser.add_argument("--player", type=Path, help="Portable player folder for the selected architecture")
args = parser.parse_args()
seed = args.player.resolve() if args.player else root / "build/verify" / ("player" if args.arch == "x64" else "player-x86")
assert (seed / "portable_mode_enabled").is_file()
qa = root / "build/walkman"
qa.mkdir(parents=True, exist_ok=True)
base = Path(tempfile.mkdtemp(prefix="review ", dir=qa))
print("Fixture", base, flush=True)
host, source, target = base / "player", base / "source", base / "target"
profile = host / "profile"
state, lists = profile / "walkman-sync", profile / "playlists-v2.0"
component = profile / ("user-components-x64" if args.arch == "x64" else "user-components") / "foo_walkman_sync"
for folder in [source, target, state, lists, component, host / "encoders"]:
    folder.mkdir(parents=True)
for file in seed.iterdir():
    if file.is_file():
        shutil.copy2(file, host)
for folder in ["components", "runtime"]:
    shutil.copytree(seed / folder, host / folder)
flac = seed / "encoders/flac.exe"
if not flac.is_file():
    flac = root / "build/verify/player/encoders/flac.exe"
shutil.copy2(flac, host / "encoders")
with zipfile.ZipFile(root / "build" / args.arch / "foo_walkman_sync.fb2k-component") as z:
    prefix = "x64/" if args.arch == "x64" else ""
    (component / "foo_walkman_sync.dll").write_bytes(z.read(prefix + "foo_walkman_sync.dll"))

def guid():
    return "{" + str(uuid.uuid4()).upper() + "}"

dev = guid()
volume = c.create_unicode_buffer(256)
assert c.windll.kernel32.GetVolumeNameForVolumeMountPointW(base.anchor, volume, 256)
db = sqlite3.connect(state / "records.sqlite", timeout=8)
sql = db.execute
sql("CREATE TABLE device(id TEXT PRIMARY KEY,name TEXT,location TEXT,root TEXT,pattern TEXT,"
    "encoder TEXT,resampler TEXT,quality INTEGER,chain TEXT)")
sql("INSERT INTO device VALUES(?,?,?,?,?,?,?,?,?)",
    (dev, "Review QA", "vol:" + volume.value, str(target.relative_to(base.anchor)),
     r"#artist\%filename%", "copy", "", 127, ""))
db.commit()
si = sp.STARTUPINFO()
si.dwFlags |= sp.STARTF_USESHOWWINDOW
si.wShowWindow = 0
exe = host / "foobar2000.exe"
user = c.windll.user32
enum_proc = c.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)
user.GetDlgItem.restype = w.HWND
user.GetDlgItem.argtypes = [w.HWND, c.c_int]
user.PostMessageW.argtypes = [w.HWND, w.UINT, w.WPARAM, w.LPARAM]

def question(pid, tracks=False):
    # Never send input to another player, a summary popup, or the desktop.
    found = []
    @enum_proc
    def visit(hwnd, _):
        owner = w.DWORD()
        user.GetWindowThreadProcessId(hwnd, c.byref(owner))
        if owner.value == pid:
            title = c.create_unicode_buffer(128)
            user.GetWindowTextW(hwnd, title, len(title))
            if tracks:
                if user.GetDlgItem(hwnd, 214) and user.GetDlgItem(hwnd, 215):
                    found.append(hwnd)
            elif title.value == "Walkman Sync" and user.GetDlgItem(hwnd, 6) and user.GetDlgItem(hwnd, 7):
                found.append(hwnd)
        return True
    user.EnumWindows(visit, 0)
    return found[0] if found else None

def wait(fn, seconds=16):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if result := fn():
            return result
        time.sleep(.05)
    raise AssertionError("Timed out waiting for " + fn.__name__)

def latest():
    return sql("SELECT coalesce(max(rowid),0) FROM report").fetchone()[0]

def result(last):
    row = sql("SELECT summary FROM report WHERE rowid>? ORDER BY rowid DESC LIMIT 1", (last,)).fetchone()
    return row[0] if row else None

ids = {}
def setup(items):
    ids.clear()
    ids.update({name: guid() for name in items})
    (lists / "index.txt").write_text("".join(f"{ids[k][1:-1]}:{k}\n" for k in items), "utf-8-sig")
    for name, tracks in items.items():
        (lists / f"playlist-{ids[name][1:-1]}.fplite").write_text(
            "".join(f"file://{source / track}\n" for track in tracks), "utf-8-sig")

@contextmanager
def player(auto=()):
    if auto:
        sql("DELETE FROM subscription")
        db.executemany("INSERT INTO subscription VALUES(?,?,1)", [(dev, ids[n]) for n in auto])
        db.commit()
    proc = sp.Popen([exe], cwd=host, startupinfo=si)
    def call(arg):
        sp.run([exe, arg], cwd=host, startupinfo=si, check=True, timeout=12)
    def panel(action, names):
        nonce = str(uuid.uuid4())
        indices = ",".join(str(list(ids).index(n)) for n in names)
        request = [action + "2", nonce, indices, "", ",".join(ids[n] for n in names), dev]
        (state / "panel-request.txt").write_text("\n".join(request), "utf-8")
        call("/command:Walkman Sync Panel")
        return nonce
    def send(*names, answer=None, change=None, overwrite_tracks=None):
        last = latest()
        panel("send", names)
        if overwrite_tracks is not None:
            hwnd = wait(lambda: question(proc.pid, tracks=True))
            if overwrite_tracks:
                assert user.PostMessageW(hwnd, 0x111, 215, 0)  # SELECT_ALL
            assert user.PostMessageW(hwnd, 0x111, 1 if overwrite_tracks else 2, 0)
        if answer is not None:
            hwnd = wait(lambda: question(proc.pid))
            if change:
                change()
            assert user.PostMessageW(hwnd, 0x111, 6 if answer else 7, 0)
        return wait(lambda: result(last))
    try:
        wait(lambda: sql("SELECT name FROM sqlite_master WHERE name='exported'").fetchone())
        if not auto:
            nonce = panel("list", list(ids))
            response = state / "panel-response.txt"
            wait(lambda: response.exists() and response.read_text("utf-8-sig").startswith(nonce))
        yield send
    finally:
        if proc.poll() is None:
            if dialog := question(proc.pid):
                user.PostMessageW(dialog, 0x111, 7, 0)
            if dialog := question(proc.pid, tracks=True):
                user.PostMessageW(dialog, 0x111, 2, 0)
            call("/exit")
            proc.wait(12)

def paths(name):
    return [line for line in (target / (name + ".m3u8")).read_text("utf-8-sig").splitlines()
            if line and not line.startswith("#")]

def stamp(name):
    return sql("SELECT stamp FROM exported WHERE list=?", (ids[name],)).fetchone()[0]

def equal_length_edit(path, letter):
    info = path.stat()
    data = path.read_bytes()
    path.write_bytes(letter + data[1:])
    os.utime(path, ns=(info.st_atime_ns, info.st_mtime_ns))
    return path.read_bytes()

def playlists():
    a, b, missing = "a.wav", "b.wav", "missing.wav"
    for name in [a, b]:
        shutil.copy2(root / "build/verify/fixtures/tone-44100.wav", source / name)
    items = {"Alpha": [b, a, b], "Beta": [a, b], "Other": [a], "Partial": [missing, b],
             "Failed": [missing], "Clear": [], "Live": [a], "Claim": [b]}
    setup(items)
    alpha, beta = target / "Alpha.m3u8", target / "Beta.m3u8"
    with player() as send:
        summary = send("Alpha", "Beta", "Other", "Partial", "Failed", "Clear")
        assert "准备失败 1 首" in summary, summary
        assert paths("Alpha") == [r".\#artist\b.wav", r".\#artist\a.wav", r".\#artist\b.wav"], summary
        assert paths("Partial") == [r".\#artist\b.wav"]
        assert not (target / "Failed.m3u8").exists()
        assert (target / "Clear.m3u8").read_bytes() == b"#EXTM3U\r\n"
        assert set(sql("SELECT path FROM track")) == {(r"#artist\a.wav",), (r"#artist\b.wav",)}
        assert stamp("Alpha").split(":md5:")[1].lower() == hashlib.md5(alpha.read_bytes()).hexdigest()
        print("PASS first partial, total failure, intentional empty, hash paths, order and duplicates", flush=True)
        original = alpha.read_bytes()
        saved = stamp("Alpha")
        changed = equal_length_edit(alpha, b"1")
        send("Alpha", answer=False)
        assert alpha.read_bytes() == changed and stamp("Alpha") == saved
        again = lambda: equal_length_edit(alpha, b"2")
        summary = send("Alpha", answer=True, change=again)
        assert alpha.read_bytes() == b"2" + original[1:] and stamp("Alpha") == saved, summary
        summary = send("Alpha", answer=True, change=lambda: alpha.rename(target / "vanished.m3u8"))
        assert not alpha.exists() and stamp("Alpha") == saved, summary
        (target / "vanished.m3u8").rename(alpha)
        send("Alpha", answer=True)
        assert alpha.read_bytes() == original
        alpha.rename(target / "removed.m3u8")
        send("Alpha")
        assert alpha.read_bytes() == original
        print("PASS same length/time edit, decline, edit during confirmation, approve, deleted target", flush=True)

        send("Live")
        live = target / "Live.m3u8"
        live.rename(target / "old-live")
        sql("UPDATE exported SET file='Claim.m3u8' WHERE list=?", (ids["Live"],))
        db.commit()
        assert "另一张播放列表" in send("Claim")
        ghost = guid()
        sql("UPDATE exported SET list=? WHERE list=?", (ghost, ids["Live"]))
        db.commit()
        claim = target / "Claim.m3u8"
        claim.write_bytes(b"external")
        assert "另一张播放列表" in send("Claim") and claim.read_bytes() == b"external"
        claim.rename(target / "old-claim")
        send("Claim")
        assert paths("Claim") == [r".\#artist\b.wav"]
        assert not sql("SELECT 1 FROM exported WHERE list=?", (ghost,)).fetchone()
        print("PASS live GUID reserved, orphan with file protected, orphan without file reclaimed", flush=True)

        # A hashless record must not silently authorize different contents.
        legacy = stamp("Alpha").split(":md5:")[0]
        sql("UPDATE exported SET stamp=? WHERE list=?", (legacy, ids["Alpha"]))
        db.commit()
        changed = equal_length_edit(alpha, b"L")
        send("Alpha", answer=False)
        assert alpha.read_bytes() == changed and stamp("Alpha") == legacy
        equal_length_edit(alpha, b"#")
        send("Alpha")
        assert ":md5:" in stamp("Alpha")
        alpha.rename(target / "Former.m3u8")
        sql("UPDATE exported SET file='Former.m3u8' WHERE list=?", (ids["Alpha"],))
        db.commit()
        send("Alpha")
        assert alpha.read_bytes() == original and not (target / "Former.m3u8").exists()
        print("PASS metadata-only history upgrade, protection, and same-GUID rename", flush=True)

        # A directory occupying the device file makes the shared upload fail, after preparation.
        blocked = target / "#artist/b.wav"
        blocked.rename(target / "old-b")
        blocked.mkdir()
        old = {n: stamp(n) for n in ["Alpha", "Beta", "Other"]}
        prior = beta.read_bytes()
        send("Alpha", answer=False)
        assert alpha.read_bytes() == original and stamp("Alpha") == old["Alpha"]
        send("Beta", answer=True)
        assert paths("Beta") == [r".\#artist\a.wav"] and beta.read_bytes() != prior
        assert "传输失败 1 首" in send("Claim") and paths("Claim") == [r".\#artist\b.wav"]
        print("PASS manual partial decline/approval and no all-failed replacement", flush=True)

    # Simulate a reconnect. Change a clean list and clear an existing list at the source.
    (lists / f"playlist-{ids['Other'][1:-1]}.fplite").write_text(
        f"file://{source / a}\n" * 2, "utf-8-sig")
    (lists / f"playlist-{ids['Partial'][1:-1]}.fplite").write_text("", "utf-8-sig")
    (lists / f"playlist-{ids['Clear'][1:-1]}.fplite").write_text(
        f"file://{source / a}\nfile://{source / missing}\n", "utf-8-sig")
    empty_stamp = stamp("Clear")
    claim.write_bytes(b"preserve manual edits")
    before = latest()
    beta_stamp = stamp("Beta")
    with player(["Alpha", "Beta", "Other", "Partial", "Claim", "Clear"]):
        summary = wait(lambda: result(before))
        assert "写入 2 张歌单" in summary and "传输失败 2 首" in summary, summary
        assert stamp("Clear") == empty_stamp and not paths("Clear") and "准备失败 1 首" in summary
        assert stamp("Alpha") == old["Alpha"] and stamp("Beta") == beta_stamp, summary
        assert alpha.read_bytes() == original and paths("Beta") == [r".\#artist\a.wav"]
        assert paths("Other") == [r".\#artist\a.wav"] * 2 and not paths("Partial")
    print("PASS automatic shared-failure isolation, complete playlist update, intentional clear", flush=True)

    blocked.rename(target / "obstruction")
    (target / "old-b").rename(blocked)
    external = equal_length_edit(alpha, b"3")
    before = latest()
    with player(["Alpha", "Claim"]):
        summary = wait(lambda: result(before))
        assert "写入 0 张歌单" in summary and summary.count("自动同步已保留") == 2, summary
        assert alpha.read_bytes() == external and stamp("Alpha") == old["Alpha"]
        assert claim.read_bytes() == b"preserve manual edits"
    sql("DELETE FROM subscription")
    db.commit()
    print("PASS automatic conflicts protect changed and equal-length files without prompts", flush=True)

    song = target / "#artist/a.wav"
    song.write_bytes(b"unmanaged")
    before = latest()
    saved = stamp("Other")
    with player(["Other"]):
        summary = wait(lambda: result(before))
        assert "自动同步已保留" in summary and stamp("Other") == saved, summary
        assert song.read_bytes() == b"unmanaged"
    sql("DELETE FROM subscription")
    db.commit()
    with player() as send:
        send("Other", overwrite_tracks=False)
        assert song.read_bytes() == b"unmanaged"
        song.write_bytes(b"changed again")
        send("Other", overwrite_tracks=True)
        assert song.read_bytes() == (source / a).read_bytes()
    print("PASS automatic audio conflict, manual reuse and confirmed replacement", flush=True)

def reimport():
    # Ask the real playlist loader to round-trip a valid copy, then inspect its saved list.
    setup({"Reload": []})
    with player():
        time.sleep(1)
        sp.run([exe, "/add", target / "removed.m3u8"], cwd=host, startupinfo=si, check=True, timeout=10)
        time.sleep(3)
    current = (lists / "index.txt").read_text("utf-8-sig").splitlines()
    saved = [(lists / ("playlist-" + line.split(":")[0] + ".fplite")).read_text("utf-8-sig")
             for line in current]
    entries = [Path(track).name for text in saved for track in text.splitlines() if "#artist" in track]
    assert entries == ["b.wav", "a.wav", "b.wav"], saved
    print("PASS foobar2000 M3U8 reimport preserves # paths, order and duplicates", flush=True)

def audio():
    samples = {}
    for bits in (8, 16, 24):
        name = f"depth{bits}"
        n = 1 << (bits - 2)
        values = (64, 128, 192, 128) if bits == 8 else (-n, 0, n, 0)
        raw = b"".join(i.to_bytes(bits // 8, "little", signed=bits != 8) for i in values) * 2048
        samples[bits] = raw
        with wave.open(str(source / f"{name}.wav"), "wb") as f:
            f.setparams((1, bits // 8, 44100, 0, "NONE", "not compressed"))
            f.writeframes(raw)
    for i in (1, 2):
        shutil.copy2(root / "build/verify/fixtures/Album.flac", source / f"disc {i}.flac")
    sheet = ('FILE "disc 1.flac" WAVE\n  TRACK 01 AUDIO\n    INDEX 01 00:00:00\n'
             'FILE "disc 2.flac" WAVE\n  TRACK 02 AUDIO\n    INDEX 01 00:00:00\n')
    for name, encoding in [("bom", "utf-8-sig"), ("plain", "utf-8")]:
        (source / f"{name}.cue").write_text(sheet, encoding)
    setup({"PCM": [f"depth{n}.wav" for n in samples], "CUE": ["bom.cue\t1", "plain.cue\t1"]})
    sql("UPDATE device SET pattern='%filename%', encoder='all'")
    sql("INSERT INTO encoder_profile VALUES(?, 'flac','','','','',0,5,1)", (dev,))
    db.commit()
    with player() as send:
        summary = send("PCM")
        assert "发送 3 首" in summary, summary
        for bits, expected in samples.items():
            sign = "unsigned" if bits == 8 else "signed"
            raw = sp.check_output([flac, "--silent", "-d", "-c", "--force-raw-format",
                                   "--endian=little", f"--sign={sign}", target / f"depth{bits}.flac"],
                                  creationflags=sp.CREATE_NO_WINDOW)
            assert raw == expected, (bits, raw[:16], expected[:16])
        print("PASS 8/16/24-bit PCM through FLAC, byte-for-byte including 0x80 silence", flush=True)
        sql("UPDATE device SET encoder='copy'")
        db.commit()
        def cue_signatures():
            summary = send("CUE")
            assert "发送 2 首" in summary, summary
            return dict(sql("SELECT path,signature FROM track WHERE path IN ('bom.flac','plain.flac')"))
        before = cue_signatures()
        assert len(before) == 2, before
        for disc in (1, 2):
            # Remove only this test's output from the lookup path to avoid an audio overwrite dialog.
            for name in before:
                (target / name).rename(target / f"before-{disc}-{name}")
            audio_file = source / f"disc {disc}.flac"
            info = audio_file.stat()
            with audio_file.open("ab") as f:
                f.write(b"\0" * 32)
            os.utime(audio_file, ns=(info.st_atime_ns, info.st_mtime_ns))
            after = cue_signatures()
            assert all(after[k] != before[k] for k in before), (disc, before, after)
            before = after
        print("PASS CUE with and without BOM, changing only the size of each FILE", flush=True)

if __name__ == "__main__":
    try:
        playlists()
        reimport()
        audio()
    finally:
        db.close()

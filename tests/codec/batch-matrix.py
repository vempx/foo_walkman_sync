from pathlib import Path
import ctypes, hashlib, json, os, shutil, sqlite3, subprocess as sp, sys, tempfile, time, uuid, zipfile

root=Path(__file__).resolve().parents[3]
qa=root/"build/codec QA"
qa.mkdir(parents=True, exist_ok=True)
kind=sys.argv[1]
assert kind in ("standard","foobox")
base=Path(tempfile.mkdtemp(prefix=kind+" 音楽 ",dir=qa))
source=root/"build/verify/player"
host=base/"portable player"
inputs=base/"sources"
host.mkdir(); inputs.mkdir()
for file in source.iterdir():
    if file.is_file(): shutil.copy2(file,host/file.name)
shutil.copytree(source/"runtime",host/"runtime")
shutil.copytree(source/"components",host/"components",ignore=shutil.ignore_patterns("foo_converter.dll") if kind=="standard" else None)
if kind=="foobox":
    shutil.copytree(source/"profile",host/"profile",ignore=shutil.ignore_patterns("walkman-sync","playlists-v2.0","running"))
    shutil.copytree(source/"encoders",host/"encoders")
profile=host/"profile"; state=profile/"walkman-sync"; state.mkdir(parents=True)
devices=profile/"user-components-x64/foo_walkman_sync"; devices.mkdir(parents=True,exist_ok=True)
with zipfile.ZipFile(root/"build/x64/foo_walkman_sync.fb2k-component") as z:
    (devices/"foo_walkman_sync.dll").write_bytes(z.read("x64/foo_walkman_sync.dll"))
fixtures=root/"build/verify/fixtures"
srcflac=inputs/"日本語 tone.flac"; srcmp3=inputs/"lossy sample.mp3"
shutil.copy2(fixtures/"tone-96000.flac",srcflac); shutil.copy2(fixtures/"tone-44100.mp3",srcmp3)
si=sp.STARTUPINFO();si.dwFlags|=sp.STARTF_USESHOWWINDOW;si.wShowWindow=0
def tool(args):
    return sp.check_output(args,startupinfo=si,creationflags=sp.CREATE_NO_WINDOW)
if kind=="standard":
    tool([source/"encoders/flac.exe","--silent","-f","--tag=TITLE=Stock host test","-o",srcflac,fixtures/"tone-44100.wav"])
tool([source/"encoders/metaflac.exe","--import-picture-from="+str(Path(__file__).parent/"front.jpg"),srcflac])
pl=profile/"playlists-v2.0";pl.mkdir()
gid=str(uuid.uuid4()).upper();dev="{"+str(uuid.uuid4()).upper()+"}"
(pl/"index.txt").write_text(gid+":Codec QA\n",encoding="utf-8-sig")
extra=inputs/"family 88.flac"
if kind=="foobox":
    shutil.copy2(fixtures/"tone-88200.flac",extra)
tracks=[srcflac,srcmp3]+([extra] if kind=="foobox" else [])
(pl/("playlist-"+gid+".fplite")).write_text("".join("file://"+str(f)+"\n" for f in tracks),encoding="utf-8-sig")
gid2=str(uuid.uuid4()).upper()
with (pl/"index.txt").open("a",encoding="utf-8") as f: f.write(gid2+":Second QA\n")
(pl/("playlist-"+gid2+".fplite")).write_text("file://"+str(srcmp3)+"\n",encoding="utf-8-sig")
if kind=="foobox":
    sp.run(["powershell","-NoProfile","-ExecutionPolicy","Bypass","-File",root/"walkman/integrations/foobox/install-foobox.ps1","-ProfilePath",profile],check=True,creationflags=sp.CREATE_NO_WINDOW)
    js=profile/"foobox/script/js_panels/jsspm.js"
    with js.open("a",encoding="utf-8") as f: f.write((Path(__file__).parent/"batch-panel.js").read_text("utf-8"))
db=sqlite3.connect(state/"records.sqlite",timeout=10)
db.execute("CREATE TABLE device(id TEXT PRIMARY KEY,name TEXT,location TEXT,root TEXT,pattern TEXT,encoder TEXT,resampler TEXT,quality INTEGER,chain TEXT)")
vol=ctypes.create_unicode_buffer(256)
assert ctypes.windll.kernel32.GetVolumeNameForVolumeMountPointW(base.anchor,vol,256)
db.execute("insert into device values(?,?,?,?,?,?,?,?,?)",(dev,"Encoder QA","vol:"+vol.value,str((base/"initial").relative_to(base.anchor)),"%filename%","aac","Resampler (SoX)",100,""))
db.commit()
exe=host/"foobar2000.exe"
proc=sp.Popen([exe],cwd=host,startupinfo=si)
def panel(action):
    nonce=str(uuid.uuid4())
    (state/"panel-request.txt").write_text("\n".join([action,nonce,"0","Codec QA","{"+gid+"}",dev]),encoding="utf-8")
    tool([exe,"/command:Walkman Sync Panel"])
    return nonce
def probe(path):
    return json.loads(tool([source/"encoders/ffprobe.exe","-v","error","-show_streams","-show_format","-of","json",path]))
def trackcheck(path,codec,art):
    j=probe(path); assert j["streams"][0]["codec_name"]==codec,(path,j["streams"])
    if art: assert any(k.lower()=="title" for k in j["format"].get("tags",{})) or any(k.lower()=="title" for k in j["streams"][0].get("tags",{})),path
    if art: assert any(s["disposition"]["attached_pic"] for s in j["streams"]),(path,"missing cover",j["streams"])
def run(name,fmt,extension,codec,policy="lossless",custom=None,fail=None):
    dest=base/name
    db.execute("update device set root=?,encoder=?",(str(dest.relative_to(base.anchor)),policy))
    db.execute("delete from encoder_profile")
    if fmt:
        row=custom or ("","","","",24,{"mp3":2,"flac":5,"nero":60,"vorbis":5,"opus":128}.get(fmt,0))
        db.execute("insert into encoder_profile values(?,?,?,?,?,?,?,?,?)",(dev,fmt,*row,1))
    before=db.execute("select coalesce(max(rowid),0) from report").fetchone()[0];db.commit()
    panel("send")
    for i in range(150):
        row=db.execute("select summary from report where rowid>? order by rowid desc limit 1",(before,)).fetchone()
        if row:break
        time.sleep(.1)
    assert row,("no completion record",name)
    items=[s for s in (dest/"Codec QA.m3u8").read_text(encoding="utf-8-sig").splitlines() if s and not s.startswith("#")]
    print(name,row[0],items,flush=True)
    mp3ext=extension if policy=="all" else "mp3"
    expected=["日本語 tone."+extension,"lossy sample."+mp3ext]+(["family 88."+extension] if kind=="foobox" else [])
    if fail:
        assert fail in row[0] and items==[expected[1]],(row,items)
        return
    assert items==expected,(row,items)
    trackcheck(dest/items[0],codec,True)
    if policy=="all": trackcheck(dest/items[1],codec,False)
    else: assert (dest/items[1]).read_bytes()==srcmp3.read_bytes()
    if policy=="copy": assert (dest/items[0]).read_bytes()==srcflac.read_bytes()
    if kind=="foobox" and codec=="aac":
        rates=[int(probe(dest/items[i])["streams"][0]["sample_rate"]) for i in (0,2)]
        expectedRates=([24000,22050] if name=="Apple lower targets" else [48000,44100]) if fmt!="nero" else [96000,88200]
        assert rates==expectedRates,(rates,expectedRates)
try:
    time.sleep(4)
    assert proc.poll() is None
    nonce=panel("list");time.sleep(.25)
    assert (state/"panel-response.txt").read_text(encoding="utf-8-sig").splitlines()[0]==nonce
    db.execute("insert or replace into audio_options values(?,0,44100,48000,'tvbr',256)",(dev,));db.commit()
    if kind=="standard":
        run("no encoders copy",None,"flac","flac","copy")
        run("no pack missing AAC",None,"m4a","aac","aac",fail="找不到编码器")
        shutil.copytree(source/"encoders",host/"encoders")
    # Only use paths relative to the test host when invoking shipped encoders.
    run("previous release AAC",None,"m4a","aac","aac")
    for fmt,ext,c in [("mp3","mp3","mp3"),("flac","flac","flac"),("opus","opus","opus"),("vorbis","ogg","vorbis"),("nero","m4a","aac")]:
        run(fmt,fmt,ext,c)
    if kind=="foobox":
        db.execute("insert or replace into apple_aac_rates values(?,22050,24000)",(dev,));db.commit()
        run("Apple lower targets","aac","m4a","aac")
        db.execute("update audio_options set downsample=1");db.commit()
        run("alac resampled","alac","m4a","alac")
    else: run("alac native","alac","m4a","alac")
    run("all to FLAC","flac","flac","flac","all")
    run("custom WAV path spaces","custom:file","flac","flac",custom=("Test custom","flac.exe",'--silent -6 -o "%d" "%s"',"flac",24,0))
    run("custom standard input","custom:stdin","flac","flac",custom=("Test stdin","flac.exe","--silent -6 -o %d -","flac",16,0))
    run("custom invalid args","custom:err","flac","flac",custom=("Test error","flac.exe","--unsupported-qa -o %d %s","flac",24,0),fail="退出码")
    if kind=="standard":
        for fmt,mode,value,extension,codec in [
            ("mp3","abr",160,"mp3","mp3"),("mp3","cbr",192,"mp3","mp3"),("nero","abr",160,"m4a","aac"),
            ("nero","cbr",192,"m4a","aac"),("vorbis","managed",128,"ogg","vorbis"),
            ("opus","cvbr",128,"opus","opus"),("opus","cbr",96,"opus","opus"),("alac","fast",0,"m4a","alac")]:
            db.execute("delete from codec_mode")
            db.execute("insert into codec_mode values(?,?,?,?,1)",(dev,fmt,mode,value));db.commit()
            run(fmt+" "+mode,fmt,extension,codec,custom=("","","","",24,value))
            if fmt=="mp3" and mode=="cbr":
                assert int(probe(base/(fmt+" "+mode)/("日本語 tone."+extension))["streams"][0]["bit_rate"])==value*1000
    if kind=="foobox":
        dest=base/"batch send"
        db.execute("update device set root=?,encoder='copy'",(str(dest.relative_to(base.anchor)),))
        db.commit()
        def paneljs(action):
            (state/"qa-action").write_text(action)
            for i in range(160):
                if (state/"qa-result").exists(): break
                time.sleep(.1)
            result=(state/"qa-result").read_text(encoding="utf-8-sig");(state/"qa-result").unlink()
            assert result=="OK",(action,result)
        def latest():return db.execute("select coalesce(max(rowid),0) from report").fetchone()[0]
        def waitreport(before):
            for i in range(120):
                if latest()>before:break
                time.sleep(.15)
            assert latest()>before
            print(db.execute("select summary from report order by rowid desc limit 1").fetchone()[0],flush=True)
        paneljs("subscribe")
        assert db.execute("select count(*) from subscription").fetchone()[0]==2
        before=latest();paneljs("batch");waitreport(before)
        assert len(list(dest.glob("*.m3u8")))==2
        assert (dest/"Second QA.m3u8").read_text("utf-8").splitlines()[-1]=="lossy sample.mp3"
        dest=base/"tracks only"
        db.execute("update device set root=?",(str(dest.relative_to(base.anchor)),));db.commit()
        before=latest();paneljs("tracks");waitreport(before)
        assert sorted(x.name for x in dest.iterdir())==sorted([srcmp3.name,extra.name])
        dest=base/"manual all"
        db.execute("update device set root=?",(str(dest.relative_to(base.anchor)),))
        db.execute("update subscription set automatic=1 where list=?",("{"+gid2+"}",))
        db.execute("insert or replace into connect_sync values(?,0)",(dev,));db.commit()
        before=latest();paneljs("manual");waitreport(before)
        assert len(list(dest.glob("*.m3u8")))==2
        paneljs("unsubscribe")
        assert db.execute("select count(*) from subscription").fetchone()[0]==0
        print("PASS batch playlist and native track context menu, manual File menu",flush=True)
    print("PASS",kind,base,flush=True)
finally:
    if proc.poll() is None:
        tool([exe,"/exit"]);proc.wait(timeout=12)
    db.close()

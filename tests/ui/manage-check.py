from pathlib import Path
import sqlite3,sys,uuid,hashlib
p=Path(sys.argv[1]).resolve()
if p.parent != Path(__file__).resolve().parents[3] / 'build/codec QA':
    raise ValueError('Expected private test host')
state=p/'portable player/profile/walkman-sync'
db=sqlite3.connect(state/'records.sqlite')
dev=(state/"qa-device-id").read_text() if sys.argv[2]=="deleted" else db.execute("select id from device where name='Encoder QA'").fetchone()[0]
other="{11111111-1111-4111-8111-111111111111}"
if sys.argv[2]=="seed":
    (state/"qa-device-id").write_text(dev)
    gid=(p/'portable player/profile/playlists-v2.0/index.txt').read_text("utf-8-sig").split(":")[0]
    db.execute("insert or replace into subscription values(?,?,0)",(dev,"{"+gid+"}"))
    db.execute("insert or replace into connect_sync values(?,0)",(dev,))
    db.execute("insert or replace into device select ?,?, ?,root,pattern,encoder,resampler,quality,chain from device where id=?",(other,"Other QA","offline",dev))
    for device in [dev,other]:
        db.execute("insert into report values(?,?,?)",(device,"test","guard"))
        db.execute("insert or replace into track values(?,?,?,?,?,?)",(device+"\nold-root","guard","identity","sig","stamp","sent"))
        db.execute("insert or replace into exported values(?,?,?,?)",(device+"\nold-root","list","test.m3u8","stamp"))
    db.commit()
elif sys.argv[2]=="saved":
    assert db.execute("select automatic from subscription where device=?",(dev,)).fetchone()==(1,)
    assert db.execute("select enabled from connect_sync where device=?",(dev,)).fetchone()==(0,)
    assert db.execute("select mode,value from codec_mode where device=? and codec='mp3' and active=1",(dev,)).fetchone()==('cbr',224)
else:
    opts=sys.argv[2]
    if opts=="cancel": assert db.execute("select count(*) from track where instr(device,?)=1",(dev+"\n",)).fetchone()[0]>0
    if opts=="clear":
        assert db.execute("select count(*) from track where instr(device,?)=1",(dev+"\n",)).fetchone()[0]==0
        assert db.execute("select count(*) from exported where instr(device,?)=1",(dev+"\n",)).fetchone()[0]==0
        for table in ["report","subscription","encoder_profile","connect_sync"]:
            count=db.execute("select count(*) from "+table+" where device=?",(dev,)).fetchone()[0]
            assert (count>0)==(table!="report"),table
    if opts=="deleted":
        for table in ["report","subscription","encoder_profile","audio_options","apple_aac_rates","connect_sync","codec_mode"]:
            assert db.execute("select count(*) from "+table+" where device=?",(dev,)).fetchone()==(0,),table
        assert not db.execute("select 1 from device where id=?",(dev,)).fetchone()
    for table in ["track","exported","report"]:
        assert db.execute("select count(*) from "+table+" where instr(device,?)=1",(other,)).fetchone()[0]>0
    assert db.execute("select 1 from device where id=?",(other,)).fetchone()
    assert (p/"manual all/Second QA.m3u8").exists()
print("PASS",sys.argv[2])

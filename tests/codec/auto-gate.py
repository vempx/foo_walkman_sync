from pathlib import Path
import sqlite3,sys,subprocess as sp,time
base=Path(sys.argv[1]).resolve()
if base.parent != Path(__file__).resolve().parents[3] / 'build/codec QA':
    raise ValueError('Expected private test host')
host=base/'portable player'; profile=host/'profile';db=sqlite3.connect(profile/'walkman-sync/records.sqlite')
playlists=(profile/'playlists-v2.0/index.txt').read_text("utf-8-sig").splitlines()
first,second=["{"+i.split(":")[0]+"}" for i in playlists[:2]]
dev=db.execute("select id from device where name='Encoder QA'").fetchone()[0]
db.executemany("insert or replace into subscription values(?,?,?)",[(dev,first,0),(dev,second,1)])
si=sp.STARTUPINFO();si.dwFlags|=sp.STARTF_USESHOWWINDOW;si.wShowWindow=0
for master in [0,1]:
    dest=base/("auto-on-reconnect-"+str(master))
    before=db.execute("select count(*) from report where device=?",(dev,)).fetchone()[0]
    db.execute("update device set root=?,encoder='copy' where id=?",(str(dest.relative_to(base.anchor)),dev))
    db.execute("insert or replace into connect_sync values(?,?)",(dev,master));db.commit()
    exe=host/'foobar2000.exe';proc=sp.Popen([exe],cwd=host,startupinfo=si)
    try:
        for _ in range(45):
            time.sleep(.15)
            if (dest/'Second QA.m3u8').is_file():break
        if master:
            assert sorted(x.name for x in dest.iterdir())==['Second QA.m3u8','lossy sample.mp3']
        else:
            assert not dest.exists()
            assert db.execute("select count(*) from report where device=?",(dev,)).fetchone()[0]==before
        print("PASS master",master,"autoselect",second,flush=True)
    finally:
        sp.run([exe,'/exit'],startupinfo=si);proc.wait(12)

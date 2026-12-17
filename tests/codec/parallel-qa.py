import ctypes as c
from ctypes import wintypes as w
import os, shutil, sqlite3, subprocess as sp, sys, tempfile, time, uuid, wave, zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[3]
qa = root / 'build/codec QA'
qa.mkdir(parents=True, exist_ok=True)
seed = root / 'build/verify/player'
base = Path(tempfile.mkdtemp(prefix='parallel ',dir=qa))
host = base / 'player'
host.mkdir()
for file in seed.iterdir():
    if file.is_file(): shutil.copy2(file,host/file.name)
for folder in ('components', 'runtime'):
    if (seed/folder).exists(): shutil.copytree(seed/folder,host/folder)
profile = host / 'profile'
state = profile / 'walkman-sync'
state.mkdir(parents=True)
comp = profile / 'user-components-x64/foo_walkman_sync'
comp.mkdir(parents=True)
with zipfile.ZipFile(root/'build/x64/foo_walkman_sync.fb2k-component') as zip_file:
    (comp/'foo_walkman_sync.dll').write_bytes(zip_file.read('x64/foo_walkman_sync.dll'))
fixture = base / 'sources'
fixture.mkdir()
# The slow test encoder fails on the WAV with 15,000 frames. The first transfer
# completes while several other encoders are still running.
names = ['d','b-fail','e','a','c','f']
for name, frames in zip(names, [18000,15000,17500,11000,16000,16500]):
    with wave.open(str(fixture/(name+'.wav')), 'wb') as file:
        file.setparams((2,2,44100,0,'NONE','not compressed'))
        file.writeframes(bytes(frames*4))
playlist = profile/'playlists-v2.0'
playlist.mkdir()
guid = str(uuid.uuid4()).upper()
(playlist/'index.txt').write_text(guid+':Parallel QA\n','utf-8-sig')
(playlist/('playlist-'+guid+'.fplite')).write_text(''.join('file://'+str(fixture/(n+'.wav'))+'\n' for n in names),'utf-8-sig')
db = sqlite3.connect(state/'records.sqlite')
device='{'+str(uuid.uuid4()).upper()+'}'
vol=c.create_unicode_buffer(256)
assert c.windll.kernel32.GetVolumeNameForVolumeMountPointW(base.anchor,vol,256)
db.execute('CREATE TABLE device(id TEXT PRIMARY KEY,name TEXT,location TEXT,root TEXT,pattern TEXT,encoder TEXT,resampler TEXT,quality INTEGER,chain TEXT)')
db.execute('insert into device values(?,?,?,?,?,?,?,?,?)',(device,'Parallel QA','vol:'+vol.value,str((base/'target').relative_to(base.anchor)),'%filename%','all','',127,''))
db.commit()
trace=base/'trace'
trace.mkdir()
staging=base/'staging'
staging.mkdir()
env={**os.environ,'TEMP':str(staging),'TMP':str(staging),'WALKMAN_QA_TRACE':str(trace)}
si=sp.STARTUPINFO();si.dwFlags|=sp.STARTF_USESHOWWINDOW;si.wShowWindow=0
exe=host/'foobar2000.exe'
def call(*args):
    return sp.run([exe,*args],startupinfo=si,creationflags=sp.CREATE_NO_WINDOW,check=True,timeout=10)
def wait_for(predicate,secs=15):
    until=time.monotonic()+secs
    while time.monotonic()<until:
        if value:=predicate(): return value
        time.sleep(.05)
    raise AssertionError('Timed out')
def send():
    (state/'panel-request.txt').write_text('\n'.join(['send',str(uuid.uuid4()),'0','Parallel QA','{'+guid+'}',device]),'utf-8')
    call('/command:Walkman Sync Panel')
def result(root):
    row=db.execute('select summary from report where rowid>? order by rowid desc limit 1',(root,)).fetchone()
    return row[0] if row else None
proc=sp.Popen([exe],cwd=host,env=env,startupinfo=si)
print('Fixture',base,flush=True)
try:
    wait_for(lambda:db.execute("select name from sqlite_master where name='encoder_profile'").fetchone())
    db.execute('insert into encoder_profile values(?,?,?,?,?,?,?,?,?)',
               (device,'custom:parallel-qa','Parallel QA',str(qa/'parallel-encoder.exe'),'%s %d','wav',16,0,1))
    db.commit()
    send()
    wait_for(lambda:len(list(trace.glob('*.start'))) >= 2)
    # The first file must appear while at least one of the other jobs is running.
    wait_for(lambda:(base/'target/a.wav').exists())
    assert len(list(trace.glob('*.end'))) < len(names)-1
    summary=wait_for(lambda:result(0))
    print(summary,flush=True)
    assert '发送 5 首' in summary and 'QA requested failure' in summary
    expected=[name+'.wav' for name in names if name!='b-fail']
    files=[x for x in (base/'target/Parallel QA.m3u8').read_text('utf-8').splitlines() if not x.startswith('#')]
    assert files==expected,(files,expected)
    assert [r[0] for r in db.execute('select path from track order by rowid')]==sorted(expected)
    starts=sorted(int(f.read_text()) for f in trace.glob('*.start'))
    ends=sorted(int(f.read_text()) for f in trace.glob('*.end'))
    assert len(starts)==6 and starts[1]<ends[0]
    wait_for(lambda:not list(staging.glob('fb2k-walkman-*')))
    print('PASS overlapping encoder processes, upload during encoding, serial writes, original playlist order, isolated failure',flush=True)
    (trace/'delay').write_text('10000')
    db.execute('update device set root=?',(str((base/'cancelled').relative_to(base.anchor)),))
    db.commit()
    last=db.execute('select max(rowid) from report').fetchone()[0]
    old=set(trace.glob('*.start'))
    send()
    active=wait_for(lambda:(fresh if len(fresh:=set(trace.glob('*.start'))-old)>=2 else None))
    user=c.windll.user32
    enum_proc=c.WINFUNCTYPE(w.BOOL,w.HWND,w.LPARAM)
    def find_progress():
        found=[]
        @enum_proc
        def visit(hwnd,param):
            pid=w.DWORD()
            user.GetWindowThreadProcessId(hwnd,c.byref(pid))
            title=c.create_unicode_buffer(300)
            user.GetWindowTextW(hwnd,title,300)
            if pid.value==proc.pid and title.value=='Parallel QA':
                found.append(hwnd)
            return True
        user.EnumWindows(visit,0)
        return found[0] if found else None
    progress=wait_for(find_progress,3)
    user.PostMessageW(progress,0x10,0,0)
    summary=wait_for(lambda:result(last),8)
    print(summary,flush=True)
    assert '已取消' in summary and not (base/'cancelled').exists(),summary
    assert all(not path.with_suffix('.end').exists() for path in active)
    wait_for(lambda:not list(staging.glob('fb2k-walkman-*')))
    print('PASS cancel running encoders and clean temporary files',flush=True)
finally:
    if proc.poll() is None:
        call('/exit')
        proc.wait(12)
    db.close()

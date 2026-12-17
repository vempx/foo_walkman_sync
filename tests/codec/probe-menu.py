from pathlib import Path
import subprocess as sp,sys,time
base = Path(sys.argv[1]).resolve()
if base.parent != Path(__file__).resolve().parents[3] / 'build/codec QA':
    raise ValueError('Expected private test host')
p=base/'portable player'
state=p/'profile/walkman-sync'
js=p/'profile/foobox/script/js_panels/jsspm.js'
text=js.read_text('utf-8-sig')
text=text[:text.rindex("window.SetInterval(function ()")]
test=Path(__file__).with_name('batch-panel.js').read_text('utf-8-sig').replace('if (!actions) throw Error("adapter returned no actions");','''if (!actions) {
 const results=[];
 for (const name of ["文件/Walkman Sync Panel","File/Walkman Sync Panel","Walkman Sync Panel"]) results.push(name+"="+fb.RunMainMenuCommand(name));
 throw Error("no actions "+results.join(";")+" reply="+utils.ReadTextFile(folder+"panel-response.txt",65001));
}''')
js.write_text(text+test,'utf-8-sig')
(state/'qa-action').write_text('subscribe')
si=sp.STARTUPINFO();si.dwFlags|=sp.STARTF_USESHOWWINDOW;si.wShowWindow=0
proc=sp.Popen([p/'foobar2000.exe'],cwd=p,startupinfo=si)
try:
 for i in range(90):
    if (state/'qa-result').exists():break
    time.sleep(.15)
 print((state/'qa-result').read_text('utf-8-sig'))
finally:
 sp.run([p/'foobar2000.exe','/exit'],startupinfo=si);proc.wait(10)

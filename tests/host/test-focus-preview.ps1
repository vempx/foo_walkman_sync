$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PreviewQA {
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
}
'@
$exe=(Resolve-Path -LiteralPath "$PSScriptRoot/../../../build/verify/player/foobar2000.exe").Path
$profileDir=Join-Path (Split-Path $exe) 'profile'
$panel=Join-Path $profileDir 'foobox/script/js_panels/jsspm.js'
$marker=Join-Path $profileDir 'walkman-sync/preview-test-index.txt'
$original=[IO.File]::ReadAllBytes($panel)
$fixture=@'
;(() => {
 let previous = "";
 window.SetInterval(() => {
   const text=utils.ReadTextFile(fb.ProfilePath+"walkman-sync\\preview-test-index.txt",65001).trim();
   if (text===previous) return;
   previous=text;
   plman.ActivePlaylist=0;
   plman.SetPlaylistFocusItem(0,Number(text));
 },150);
})();
'@
$p=$null
try {
    [IO.File]::WriteAllText($marker,'2')
    [IO.File]::AppendAllText($panel,[Environment]::NewLine+$fixture)
    $p=Start-Process $exe -WorkingDirectory (Split-Path $exe) -WindowStyle Hidden -PassThru
    Start-Sleep -Seconds 3
    if($p.HasExited -or $p.Path -ne $exe){throw 'Isolated player did not launch'}
    Start-Process $exe -ArgumentList '/config' -WindowStyle Hidden -Wait
    $cond=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty,$p.Id)
    function Windows {[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$cond)}
    function Children($w){$w.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)}
    Start-Sleep -Milliseconds 500
    $prefs=Windows | Where-Object {$_.Current.Name -match 'Preferences|参数选项|首选项'}|Select-Object -First 1
    if(!$prefs){throw 'No preferences window'}
    $toolsNode=Children $prefs | Where-Object {$_.Current.Name -in @('Tools','工具') -and $_.Current.ControlType.ProgrammaticName -eq 'ControlType.TreeItem'}|Select-Object -First 1
    if($toolsNode){$toolsNode.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()}
    $page=Children $prefs | Where-Object {$_.Current.Name -eq 'Walkman Sync'} | Select-Object -First 1
    $page.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Start-Sleep -Milliseconds 350
    function Item($id){Children $prefs|Where-Object {$_.Current.AutomationId -eq "$id"}|Select-Object -First 1}
    (Item 205).GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('Artist\Album\%filename%')
    $dir=Item 213
    $file=Item 224
    if(!$dir.Current.Name.EndsWith('Artist\Album\') -or $dir.Current.BoundingRectangle.Bottom -gt $file.Current.BoundingRectangle.Top+1){throw "Unexpected preview layout $($dir.Current.Name)"}
    foreach($pair in @(@('2','tone-44100.mp3'),@('1','tone-96000.flac'),@('0','tone-88200.flac'))){
        [IO.File]::WriteAllText($marker,$pair[0])
        for($i=0;$i -lt 25 -and $file.Current.Name -ne $pair[1];$i++){Start-Sleep -Milliseconds 100}
        if($file.Current.Name -ne $pair[1]){throw ("Expected "+$pair[1]+"; got "+$file.Current.Name)}
        Write-Output ($dir.Current.Name+' | '+$file.Current.Name)
    }
}finally{
    if($prefs){$cancel=Children $prefs|Where-Object {$_.Current.AutomationId -eq '2' -and $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Button'}|Select-Object -First 1
        if($cancel){[void][PreviewQA]::PostMessage($cancel.Current.NativeWindowHandle,0xf5,0,0);Start-Sleep -Milliseconds 300}}
    [IO.File]::WriteAllBytes($panel,$original)
    if($p -and !$p.HasExited -and $p.Path -eq $exe){Start-Process $exe -ArgumentList '/exit' -WindowStyle Hidden -Wait; if(!$p.WaitForExit(7000)){throw 'Test player did not exit'}}
    if(Test-Path -LiteralPath $marker){Remove-Item -LiteralPath $marker}
}

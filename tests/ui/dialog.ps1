param([Parameter(Mandatory=$true)][string]$TestDir)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class CodecCheck {
    delegate bool Callback(IntPtr w,IntPtr p);
    [DllImport("user32.dll")] static extern bool EnumWindows(Callback cb,IntPtr p);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w,out uint pid);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr w,StringBuilder s,int max);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr w,int id);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr w);
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr w);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr w,int m,IntPtr a,IntPtr b);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr w,int m,IntPtr a,IntPtr b);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageW")] public static extern IntPtr TextMessage(IntPtr w,int m,IntPtr a,string text);
    public static IntPtr Dialog(int pid,string title){
        IntPtr result=IntPtr.Zero;
        EnumWindows((w,p)=>{uint id;GetWindowThreadProcessId(w,out id);if(id!=pid)return true;
            var s=new StringBuilder(300);GetWindowText(w,s,300);if(s.ToString()!=title)return true;
            result=w;return false;},IntPtr.Zero);return result;
    }
}
'@
$exe=(Resolve-Path "$TestDir/portable player/foobar2000.exe").Path
$qaRoot = (Resolve-Path -LiteralPath "$PSScriptRoot/../../../build/codec QA").Path
if(!(Split-Path (Resolve-Path -LiteralPath $TestDir).Path).Equals($qaRoot,[StringComparison]::OrdinalIgnoreCase)){throw 'Expected private test host'}
$p=Start-Process $exe -WorkingDirectory (Split-Path $exe) -WindowStyle Hidden -PassThru
function Control($w,$id){$c=[CodecCheck]::GetDlgItem($w,$id);if(!$c.ToInt64()){throw "Missing $id"};$c}
function Click($w,$id){[void][CodecCheck]::PostMessage((Control $w $id),0xf5,0,0);Start-Sleep -Milliseconds 120}
function SelectValue($w,$id,$index){
    $c=Control $w $id
    if([CodecCheck]::SendMessage($c,0x14e,$index,0).ToInt64() -ne $index){throw 'Invalid choice'}
    [void][CodecCheck]::SendMessage($w,0x111,($id+65536),$c)
}
function SetText($w,$id,$s){if(![CodecCheck]::TextMessage((Control $w $id),0xc,0,$s).ToInt64()){throw "Set $id"}}
function Dialog($title){
    for($i=0;$i -lt 30;$i++){ $w=[CodecCheck]::Dialog($p.Id,$title);if($w.ToInt64()){return $w};Start-Sleep -Milliseconds 100};throw "Missing dialog $title"
}
try{
    Start-Sleep -Seconds 2
    Start-Process $exe -ArgumentList '/config' -WindowStyle Hidden -Wait
    Start-Sleep -Milliseconds 700
    $cond=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty,$p.Id)
    $windows=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$cond)
    $prefs=$windows|Where-Object {$_.Current.Name -match 'Preferences|参数选项|首选项'}|Select-Object -First 1
    function Children{$prefs.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)}
    $toolsNode=Children|Where-Object {$_.Current.Name -in @('Tools','工具') -and $_.Current.ControlType.ProgrammaticName -eq 'ControlType.TreeItem'}|Select-Object -First 1
    if($toolsNode){$toolsNode.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()}
    $pageNode=Children|Where-Object {$_.Current.Name -eq 'Walkman Sync'}|Select-Object -First 1
    $pageNode.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Start-Sleep -Milliseconds 200
    $edit=Children|Where-Object {$_.Current.AutomationId -eq '205'}|Select-Object -First 1
    $page=[CodecCheck]::GetParent($edit.Current.NativeWindowHandle)
    SelectValue $page 206 0
    if(![CodecCheck]::IsWindowEnabled((Control $page 216))){throw 'Encoder settings inaccessible under copy policy'}
    Click $page 216
    $a=Dialog '设备编码设置'
    SelectValue $a 225 0
    if([CodecCheck]::IsWindowEnabled((Control $a 220)) -or [CodecCheck]::SendMessage((Control $a 220),0xf0,0,0).ToInt32() -ne 1){throw 'Apple resampler not mandatory'}
    if([CodecCheck]::SendMessage((Control $a 222),0x146,0,0).ToInt32() -ne 3){throw 'Apple rate cap failed'}
    SelectValue $a 221 1
    SelectValue $a 225 5
    if(![CodecCheck]::IsWindowEnabled((Control $a 220)) -or [CodecCheck]::SendMessage((Control $a 220),0xf0,0,0).ToInt32() -ne 0){throw 'Nero prior off setting lost'}
    if([CodecCheck]::SendMessage((Control $a 222),0x146,0,0).ToInt32() -ne 5){throw 'Nero lost high rates'}
    SelectValue $a 225 0
    if([CodecCheck]::SendMessage((Control $a 221),0x147,0,0).ToInt32() -ne 1){throw 'Apple target lost'}
    Click $a 227
    $c=Dialog '自定义命令行编码器'
    SetText $c 203 'UI FLAC';SetText $c 229 'flac.exe';SetText $c 231 '.flac';SetText $c 232 '--silent -4 -o %d -'
    Click $c 1
    if([CodecCheck]::Dialog($p.Id,'自定义命令行编码器').ToInt64()){throw 'Custom settings not accepted'}
    Click $a 1
    if([CodecCheck]::Dialog($p.Id,'设备编码设置').ToInt64()){throw 'Audio settings not accepted'}
    SelectValue $page 206 2
    Click $prefs.Current.NativeWindowHandle 1
    Start-Sleep -Milliseconds 350
    $db=Join-Path $TestDir 'portable player/profile/walkman-sync/records.sqlite'
    & python -c "import sqlite3,sys;d=sqlite3.connect(sys.argv[1]); assert d.execute('select encoder from device').fetchone()==('all',); assert d.execute('select name,exe,args,ext,bits from encoder_profile where active=1').fetchone()==('UI FLAC','flac.exe','--silent -4 -o %d -','flac',24); assert d.execute('select rate44 from apple_aac_rates').fetchone()==(22050,); assert d.execute('select downsample from audio_options').fetchone()==(0,)" $db
    if($LASTEXITCODE){throw 'Settings did not persist'}
    Write-Output 'PASS native settings: copy policy, Apple lock and ceilings, Nero toggle, named encoder, persisted settings'
}finally{
    foreach($title in @('自定义命令行编码器','设备编码设置')){$w=[CodecCheck]::Dialog($p.Id,$title);if($w.ToInt64()){Click $w 2}}
    if($prefs -and [CodecCheck]::GetDlgItem($prefs.Current.NativeWindowHandle,2).ToInt64()){Click $prefs.Current.NativeWindowHandle 2}
    if(!$p.HasExited -and $p.Path -eq $exe){Start-Process $exe -ArgumentList '/exit' -WindowStyle Hidden -Wait;if(!$p.WaitForExit(6000)){throw 'Test host did not exit'}}
}

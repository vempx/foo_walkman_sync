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
& python "$PSScriptRoot/manage-check.py" $TestDir seed
if($LASTEXITCODE){throw "Cannot seed isolated QA"}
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
    function DbCheck($step){& python "$PSScriptRoot/manage-check.py" $TestDir $step; if($LASTEXITCODE){throw "Database check $step"}}
    $lv=Control $page 210
    if([CodecCheck]::SendMessage($lv,0x1004,0,0).ToInt32() -ne 1){throw 'Missing subscription row'}
    $header=[CodecCheck]::SendMessage($lv,0x101f,0,0)
    if([CodecCheck]::SendMessage($header,0x1200,0,0).ToInt32() -ne 2){throw 'Not two columns'}
    $x=[CodecCheck]::SendMessage($lv,0x101d,0,0).ToInt32()+12
    $region=(Children|Where-Object {$_.Current.Name -eq 'Codec QA' -and $_.Current.ControlType.ProgrammaticName -eq 'ControlType.ListItem'} | Select-Object -First 1).Current.BoundingRectangle
    $listRegion=[Windows.Automation.AutomationElement]::FromHandle($lv).Current.BoundingRectangle
    $y=[int]($region.Y-$listRegion.Y+$region.Height/2-1)
    if($y -lt 10){throw "Missing first row: $region $listRegion"}
    $point=$y*65536+$x
    [void][CodecCheck]::SendMessage($lv,0x201,1,$point)
    [void][CodecCheck]::SendMessage($lv,0x202,0,$point)
    Click $page 216
    $a=Dialog '设备编码设置'
    SelectValue $a 225 1
    SelectValue $a 219 2
    SetText $a 207 '224'
    Click $a 1
    $apply=Children | Where-Object {$_.Current.Name -in @('应用','Apply','套用') -and $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Button'}|Select-Object -First 1
    if(!$apply){throw 'Missing Apply'}
    $apply.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 250
    DbCheck saved
    foreach($op in @(@(237,7,'cancel'),@(237,6,'clear'),@(236,6,'deleted'))){
        Click $page $op[0]
        $confirm=Dialog 'Walkman Sync'
        Click $confirm $op[1]
        DbCheck $op[2]
    }
    Write-Output 'PASS right-hand checkbox, persisted MP3 mode, clear confirmation, delete device, other device and output preservation'
}finally{
    foreach($title in @('自定义命令行编码器','设备编码设置')){$w=[CodecCheck]::Dialog($p.Id,$title);if($w.ToInt64()){Click $w 2}}
    if($prefs -and [CodecCheck]::GetDlgItem($prefs.Current.NativeWindowHandle,2).ToInt64()){Click $prefs.Current.NativeWindowHandle 2}
    if(!$p.HasExited -and $p.Path -eq $exe){Start-Process $exe -ArgumentList '/exit' -WindowStyle Hidden -Wait;if(!$p.WaitForExit(6000)){throw 'Test host did not exit'}}
}

param([Parameter(Mandatory=$true)][string]$TestDir)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class CodecCheck {
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr w);
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr w,IntPtr dc,uint flags);
    public static void ClickAt(IntPtr w, int point){PostMessage(w,0x200,IntPtr.Zero,(IntPtr)point);PostMessage(w,0x201,(IntPtr)1,(IntPtr)point);PostMessage(w,0x202,IntPtr.Zero,(IntPtr)point);}
    [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(long pt);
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
    $null=[CodecCheck]::SetThreadDpiAwarenessContext(-4)
    $lv=Control $page 210
    $dpi=[CodecCheck]::GetDpiForWindow($lv)
    $count=[CodecCheck]::SendMessage($lv,0x1004,0,0).ToInt32()
    if($count -ne 2){throw "Unexpected row count $count"}
    $listRegion=[Windows.Automation.AutomationElement]::FromHandle($lv).Current.BoundingRectangle
    $hdr=[CodecCheck]::SendMessage($lv,0x101f,0,0)
    $head=[Windows.Automation.AutomationElement]::FromHandle($hdr).Current.BoundingRectangle
    function Shot($file){
        $bmp=[Drawing.Bitmap]::new([int]$listRegion.Width,[int]$listRegion.Height)
        $g=[Drawing.Graphics]::FromImage($bmp)
        $dc=$g.GetHdc()
        $ok=[CodecCheck]::PrintWindow($lv,$dc,2)
        $g.ReleaseHdc($dc)
        $g.Dispose()
        if(!$ok){throw 'List capture failed'}
        $bmp.Save((Join-Path $TestDir "$file.png"))
        $bmp.Dispose()
    }
    function State($i){1+[CodecCheck]::SendMessage((Control $lv ($i+1)),0xf0,0,0).ToInt32()}
    Write-Output "DPI $dpi; rows $count; before $(State 0),$(State 1)"
    if((State 0) -ne 1 -or (State 1) -ne 2){throw 'Incorrect initial check states'}
    Shot before
    [CodecCheck]::ClickAt($lv,40*65536+30)
    Start-Sleep -Milliseconds 60
    $wname=[CodecCheck]::SendMessage($lv,0x101d,0,0).ToInt32()
    $wcheck=[CodecCheck]::SendMessage($lv,0x101d,1,0).ToInt32()
    $x=$wname+$wcheck/2
    $box=Control $lv 1
    $bounds=[Windows.Automation.AutomationElement]::FromHandle($box).Current.BoundingRectangle
    $center=$bounds.X+$bounds.Width/2-$listRegion.X
    if([Math]::Abs($center-$x) -gt 2){throw "Checkbox is off center: $center vs $x"}
    $y=[int]($bounds.Y+$bounds.Height/2-$listRegion.Y)
    $hit=[CodecCheck]::WindowFromPoint(([long]($listRegion.Y+$y) -shl 32) -bor [long]($listRegion.X+$x))
    if($hit -ne $box){throw "Checkbox not under center point: $hit vs $box"}
    [CodecCheck]::ClickAt($hit,([int]($bounds.Height/2)*65536+[int]($bounds.Width/2)))
    Start-Sleep -Milliseconds 150
    Write-Output "Click at $x,$y; after $(State 0),$(State 1)"
    Shot after
    if((State 0) -ne 2 -or (State 1) -ne 2){throw 'Right-hand checkbox did not toggle'}
    [void][CodecCheck]::SendMessage($lv,0x100,32,1)
    [void][CodecCheck]::SendMessage($lv,0x101,32,1)
    if((State 0) -ne 1){throw 'Space did not toggle back'}
    [void][CodecCheck]::SendMessage($lv,0x100,32,1)
    [void][CodecCheck]::SendMessage($lv,0x101,32,1)
    Click $prefs.Current.NativeWindowHandle 1
    Start-Sleep -Milliseconds 350
    & python -c "import sqlite3,sys; d=sqlite3.connect(sys.argv[1]); assert d.execute('select sum(automatic),count(*) from subscription').fetchone()==(2,2)" "$TestDir/portable player/profile/walkman-sync/records.sqlite"
    if($LASTEXITCODE){throw 'Row state was not saved'}
    Write-Output "PASS mouse, keyboard and saved checkboxes"
}finally{
    foreach($title in @('自定义命令行编码器','设备编码设置')){$w=[CodecCheck]::Dialog($p.Id,$title);if($w.ToInt64()){Click $w 2}}
    if($prefs -and [CodecCheck]::GetDlgItem($prefs.Current.NativeWindowHandle,2).ToInt64()){Click $prefs.Current.NativeWindowHandle 2}
    if(!$p.HasExited -and $p.Path -eq $exe){Start-Process $exe -ArgumentList '/exit' -WindowStyle Hidden -Wait;if(!$p.WaitForExit(6000)){throw 'Test host did not exit'}}
}

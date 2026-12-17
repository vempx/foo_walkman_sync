$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PreviewQA {
  [StructLayout(LayoutKind.Sequential)]public struct R{ public int l,t,r,b; public override string ToString(){return l+","+t+" "+(r-l)+"x"+(b-t);} }
  [DllImport("user32.dll")]public static extern int GetDpiForWindow(IntPtr w);
  [DllImport("user32.dll")]public static extern IntPtr GetParent(IntPtr w);
  [DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr w,out R rect);
  [DllImport("user32.dll")]public static extern bool GetClientRect(IntPtr w,out R rect);
  [DllImport("user32.dll")]public static extern bool SetWindowPos(IntPtr w,IntPtr after,int x,int y,int width,int height,uint flags);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
}
'@
$exe=(Resolve-Path -LiteralPath "$PSScriptRoot/../../../build/verify/player/foobar2000.exe").Path
$p=$null
try {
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
    $edit=(Item 205).Current.NativeWindowHandle
    $pg=[PreviewQA]::GetParent($edit)
    $top=$prefs.Current.NativeWindowHandle
    function SizeOfWin($w){$r=[PreviewQA+R]::new();[void][PreviewQA]::GetWindowRect($w,[ref]$r);$r}
    function Geom{
        foreach($w in @($edit,$pg,[PreviewQA]::GetParent($pg),$top)){
            Write-Output ("hwnd "+$w+" dpi "+[PreviewQA]::GetDpiForWindow($w)+" rect "+(SizeOfWin $w))
        }
        foreach($id in @(201,202,205,213,224,210,211,217,1)){ $item=Item $id; Write-Output ("ctrl "+$id+" "+$item.Current.BoundingRectangle) }
    }
    Geom
    $pageRect=SizeOfWin $pg
    $listRect=(Item 210).Current.BoundingRectangle
    $preview=(Item 213).Current.BoundingRectangle
    $button=(Item 217).Current.BoundingRectangle
    if($pageRect.r-$preview.Right -notin (0..20) -or $pageRect.b-$button.Bottom -notin (0..26) -or $listRect.Right -ne $preview.Right -or $listRect.Bottom -gt $button.Top){throw "Unexpected page margins or overlapping controls"}
    $r=SizeOfWin $pg
    [void][PreviewQA]::SetWindowPos($pg,0,0,0,$r.r-$r.l-100,$r.b-$r.t-75,22)
    Start-Sleep -Milliseconds 300
    Geom
    if((Item 213).Current.BoundingRectangle.Width -ne $preview.Width-100 -or (Item 210).Current.BoundingRectangle.Height -ne $listRect.Height-75){throw "Controls failed to follow page resize"}
    [void][PreviewQA]::SetWindowPos($pg,0,0,0,$r.r-$r.l,$r.b-$r.t,22)
}finally{
    if($prefs){$cancel=Children $prefs|Where-Object {$_.Current.AutomationId -eq '2' -and $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Button'}|Select-Object -First 1
        if($cancel){[void][PreviewQA]::PostMessage($cancel.Current.NativeWindowHandle,0xf5,0,0);Start-Sleep -Milliseconds 300}}
    if($p -and !$p.HasExited -and $p.Path -eq $exe){Start-Process $exe -ArgumentList '/exit' -WindowStyle Hidden -Wait; if(!$p.WaitForExit(7000)){throw 'Test player did not exit'}}
}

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
    public static string Text(IntPtr w) {
        var buffer = new StringBuilder(1024);
        GetWindowText(w,buffer,buffer.Capacity); return buffer.ToString();
    }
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
function OpenPrefs {
    Start-Sleep -Seconds 2
    Start-Process $exe -ArgumentList '/config' -WindowStyle Hidden -Wait
    Start-Sleep -Milliseconds 700
    $cond=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty,$p.Id)
    $windows=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$cond)
    $script:prefs=$windows|Where-Object {$_.Current.Name -match 'Preferences|参数选项|首选项'}|Select-Object -First 1
    function script:Children{$prefs.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)}
    $toolsNode=Children|Where-Object {$_.Current.Name -in @('Tools','工具') -and $_.Current.ControlType.ProgrammaticName -eq 'ControlType.TreeItem'}|Select-Object -First 1
    if($toolsNode){$toolsNode.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()}
    $pageNode=Children|Where-Object {$_.Current.Name -eq 'Walkman Sync'}|Select-Object -First 1
    $pageNode.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Start-Sleep -Milliseconds 200
    $edit=Children|Where-Object {$_.Current.AutomationId -eq '205'}|Select-Object -First 1
    $script:page=[CodecCheck]::GetParent($edit.Current.NativeWindowHandle)
}
function Apply {
    $apply=Children | Where-Object {$_.Current.Name -in @('应用','Apply','套用') -and $_.Current.ControlType.ProgrammaticName -eq 'ControlType.Button'} | Select-Object -First 1
    if(!$apply){throw 'Missing Apply'}
    $apply.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 220
}
function PlayerCommand($command) {
    Start-Process $exe -ArgumentList ('/command:"'+$command+'"') -WindowStyle Hidden -Wait
}
function PlayerExit {
    if(!$p.HasExited -and $p.Path -eq $exe){
        Start-Process $exe -ArgumentList '/exit' -WindowStyle Hidden -Wait
        if(!$p.WaitForExit(6000)){throw 'Test host did not exit'}
    }
}
try {
    OpenPrefs
    $state=Join-Path $TestDir 'portable player/profile/walkman-sync'
    $labels=@('编码设置…','編碼設定…','Encoding…','エンコード設定…','Encodage…','Kodierung…')
    $titles=@('设备编码设置','裝置編碼設定','Device encoding settings','機器のエンコード設定','Encodage de l’’appareil','Kodierung für das Gerät')
    $send=@('发送','傳送','Send','送信','Envoyer','Senden')
    $subscribe=@('订阅','訂閱','Subscribe','購読',("S"+[char]0x2019+"abonner"),'Abonnieren')
    if([CodecCheck]::SendMessage((Control $page 238),0x146,0,0).ToInt32() -ne 6){throw 'Expected six languages'}
    for($i=0;$i -lt $labels.Length;$i++){
        $previous=[CodecCheck]::SendMessage((Control $page 238),0x147,0,0).ToInt32()
        SelectValue $page 238 $i
        if($i -ne $previous){Apply}
        if([CodecCheck]::Text((Control $page 216)) -ne $labels[$i]){throw "Incorrect preference labels $i"}
        Click $page 216
        $a=Dialog $titles[$i]
        Click $a 2
        $nonce=[guid]::NewGuid().ToString()
        [IO.File]::WriteAllText((Join-Path $state 'qa-language-request.txt'),$nonce)
        $replyPath=Join-Path $state 'qa-language-result.txt'
        for($attempt=0;$attempt -lt 35;$attempt++){
            if(Test-Path -LiteralPath $replyPath){
                $reply=[IO.File]::ReadAllLines($replyPath)
                if($reply.Length -ge 2 -and $reply[0] -eq $nonce){break}
            }
            Start-Sleep -Milliseconds 100
        }
        if($reply.Length -lt 4 -or $reply[0] -ne $nonce){throw "Foobox menu request failed $i : $reply"}
        $fields=$reply[3].Split([char]9)
        if($fields[4] -ne $send[$i] -or $fields[5] -ne $subscribe[$i]){throw "Incorrect bridge translation $i : $reply"}
        Write-Output "PASS language ${i}: $($labels[$i]), $($fields[4]), $($fields[5])"
    }
    SelectValue $page 238 2
    Click $prefs.Current.NativeWindowHandle 2
    OpenPrefs
    if([CodecCheck]::Text((Control $page 216)) -ne $labels[5]){throw 'Cancel changed the saved language'}
    Click $prefs.Current.NativeWindowHandle 2
    PlayerExit
    $p=Start-Process $exe -WorkingDirectory (Split-Path $exe) -WindowStyle Hidden -PassThru
    OpenPrefs
    if([CodecCheck]::Text((Control $page 216)) -ne $labels[5]){throw 'Language did not persist across restart'}
    if([CodecCheck]::SendMessage((Control $page 238),0x147,0,0).ToInt32() -ne 5){throw 'Language selection did not persist'}
    Write-Output 'PASS Apply, Cancel and persisted language'
} finally {
    if($prefs -and [CodecCheck]::GetDlgItem($prefs.Current.NativeWindowHandle,2).ToInt64()){Click $prefs.Current.NativeWindowHandle 2}
    PlayerExit
}

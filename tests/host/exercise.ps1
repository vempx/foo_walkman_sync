$ErrorActionPreference='Stop'
$base=(Resolve-Path -LiteralPath "$PSScriptRoot/../../../build/verify").Path
$exe=(Resolve-Path -LiteralPath "$base\player\foobar2000.exe").Path
$process=Get-Process foobar2000 | Where-Object Path -eq $exe | Select-Object -First 1
if (!$process){throw 'Test player is not running'}
$prof="$base\player\profile"
$bridge="$prof\walkman-sync"
$line=(Get-Content "$prof\playlists-v2.0\index.txt" -Encoding UTF8 -TotalCount 1).Split(':',2)
function Invoke-Panel($text) {
    [IO.File]::WriteAllText("$bridge\panel-request.txt",$text,[Text.UTF8Encoding]::new($false))
    Start-Process -FilePath $exe -ArgumentList '/command:"Walkman Sync Panel"' -WindowStyle Hidden -Wait
}
Invoke-Panel ("list","qa02","0",$line[1],"","" -join [char]10)
$reply=[IO.File]::ReadAllLines("$bridge\panel-response.txt")
if ($reply[0] -ne 'qa02') {throw 'Panel reply did not match request'}
$reply
$device=$reply[2].Split([char]9)[0]
Invoke-Panel ("send","qa02","0",$line[1],$reply[1],$device -join [char]10)
for($i=0;$i -lt 20;$i++){if(Get-ChildItem "$base\target-aac" -Filter '*.m3u8' -ErrorAction SilentlyContinue){break};Start-Sleep -Milliseconds 250}
Get-ChildItem "$base\target-aac" -ErrorAction SilentlyContinue | Select-Object Name,Length
Add-Type -AssemblyName UIAutomationClient
$cond=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty,$process.Id)
$wins=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$cond)
foreach($win in $wins){ $win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition) | Select-Object -First 18 | ForEach-Object {$_.Current.Name} }

$ErrorActionPreference='Stop'
$base=(Resolve-Path -LiteralPath "$PSScriptRoot/../../../build/verify").Path
$exe=Join-Path $base 'player\foobar2000.exe'
$profileDir=Join-Path $base 'player\profile'
$bridge=Join-Path $profileDir 'walkman-sync'
$target=Join-Path $base 'target-cue'
$device='{C8709561-B0EF-4C17-AB2D-84AFF188619E}'
$list='{678B794A-6D8A-4680-A150-31D87AC6650C}'
$name='作业用曲'
$testPlayer=Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -WindowStyle Hidden -PassThru
try {
    Start-Sleep -Seconds 3
    if($testPlayer.HasExited -or $testPlayer.Path -ine $exe){throw 'Standalone test player failed to launch'}
    function Panel($action) {
        $nonce=[Guid]::NewGuid().ToString()
        $request=@($action,$nonce,'1',$name,$list,$device) -join [Environment]::NewLine
        [IO.File]::WriteAllText("$bridge\panel-request.txt",$request,[Text.UTF8Encoding]::new($true))
        Start-Process -FilePath $exe -ArgumentList '/command:"Walkman Sync Panel"' -WindowStyle Hidden -Wait
        if($action -eq 'list') {
            for($retry=0;$retry -lt 20;$retry++){
                $response=[IO.File]::ReadAllLines("$bridge\panel-response.txt")
                if($response[0] -eq $nonce){break}
                Start-Sleep -Milliseconds 100
            }
            if($response[0] -ne $nonce -or $response[1] -ne $list){
                Write-Output ([Convert]::ToHexString([Text.Encoding]::UTF8.GetBytes($request)))
                $wins=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$cond)
                foreach($win in $wins){$win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition) | Select-Object -First 15 | ForEach-Object {$_.Current.Name}}
                throw 'Right-clicked playlist identity did not match'
            }
            $response[2]
        }
    }
    Add-Type -AssemblyName UIAutomationClient
    $cond=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty,$testPlayer.Id)
    function ClickConflict($buttons) {
        $deadline=[datetime]::Now.AddSeconds(12)
        do {
            $wins=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$cond)
            foreach($win in $wins){
                $all=$win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
                $first=$all | Where-Object {$_.Current.Name -eq $buttons[0]} | Select-Object -First 1
                if($first){
                    foreach($label in $buttons){
                        $button=$all | Where-Object {$_.Current.Name -eq $label} | Select-Object -First 1
                        $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
                    }
                    return
                }
            }
            Start-Sleep -Milliseconds 200
        } while([datetime]::Now -lt $deadline)
        throw "Conflict dialog not found: $buttons"
    }
    function WaitForOutput($before) {
        $path=Join-Path $target "$name.m3u8"
        for($i=0;$i -lt 60;$i++){if((Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).LastWriteTimeUtc -gt $before){return};Start-Sleep -Milliseconds 150}
        throw 'Playlist not published'
    }
    Panel 'list'
    Panel 'subscribe'
    $info=Panel 'list';if (!$info.EndsWith(([char]9+'1'))){throw 'Subscribe failed'}
    Panel 'send'
    ClickConflict @('全部沿用')
    WaitForOutput ([datetime]::MinValue)
    $playlist=Join-Path $target "$name.m3u8"
    Get-Content $playlist -Encoding UTF8
    $mp3=Join-Path $target 'tone-44100.mp3'
    if((Get-Item $mp3).Length -eq (Get-Item "$base\fixtures\tone-44100.mp3").Length){throw 'Conflict adoption overwrote the pre-existing file'}
    $before=(Get-Item $playlist).LastWriteTimeUtc
    $trackTime=(Get-Item "$target\Cue 3.flac").LastWriteTimeUtc
    Panel 'send'
    WaitForOutput $before
    if((Get-Item "$target\Cue 3.flac").LastWriteTimeUtc -ne $trackTime){throw 'Managed audio was retransferred'}
    [IO.File]::AppendAllText($mp3,'changed')
    $before=(Get-Item $playlist).LastWriteTimeUtc
    Panel 'send'
    ClickConflict @('全选','应用选择')
    WaitForOutput $before
    if((Get-FileHash $mp3).Hash -ne (Get-FileHash "$base\fixtures\tone-44100.mp3").Hash){throw 'Confirmed overwrite failed'}
    Panel 'unsubscribe'
    if(!(Test-Path -LiteralPath $playlist)){throw 'Unsubscribe removed playlist'}
    Write-Output 'PASS: selected playlist, subscribe, adopt, repeat, overwrite, unsubscribe'
} finally {
    if(!$testPlayer.HasExited -and $testPlayer.Path -ieq $exe){Start-Process -FilePath $exe -ArgumentList '/exit' -WindowStyle Hidden -Wait;[void]$testPlayer.WaitForExit(5000)}
}

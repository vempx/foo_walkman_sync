$ErrorActionPreference='Stop'
$b=(Resolve-Path -LiteralPath "$PSScriptRoot/../../../build/verify").Path
$exe=Join-Path $b 'player\foobar2000.exe'
$marker="$b\player\profile\walkman-sync\foobox-test.txt"
$old=(Get-Item $marker).LastWriteTimeUtc
$previous=(Get-Item "$b\target-cue\作业用曲.m3u8").LastWriteTimeUtc
$p=Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -WindowStyle Hidden -PassThru
try{
    for($i=0;$i -lt 55;$i++){
        if((Get-Item $marker).LastWriteTimeUtc -gt $old){break}
        if($p.HasExited){throw ('Player exited ' + $p.ExitCode)}
        Start-Sleep -Milliseconds 250
    }
    if((Get-Item $marker).LastWriteTimeUtc -le $old){throw ('Panel did not initialize: '+$p.MainWindowTitle)}
    $out=Get-Content -LiteralPath $marker -Encoding UTF8
    Write-Output $out
    if($out -notlike 'PASS*'){throw 'Panel check failed'}
    for($i=0;$i -lt 20;$i++){if((Get-Item "$b\target-cue\作业用曲.m3u8").LastWriteTimeUtc -gt $previous){break};Start-Sleep -Milliseconds 200}
    if((Get-Item "$b\target-cue\作业用曲.m3u8").LastWriteTimeUtc -le $previous){throw 'Menu command did not write selected playlist'}
}finally{
    if(!$p.HasExited -and $p.Path -ieq $exe){
        Start-Process -FilePath $exe -ArgumentList '/exit' -WindowStyle Hidden -Wait
        if(!$p.WaitForExit(6500)){Write-Output ("Remaining test window: "+$p.MainWindowTitle)}
    }
}

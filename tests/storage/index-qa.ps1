$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..\..").Path
$out = Join-Path $root 'build\walkman\index-qa'
$null = New-Item -ItemType Directory -Force -Path $out
$locator = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $locator -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1
if (!$vs) { throw 'Visual Studio C++ tools were not found.' }
& "$vs\Common7\Tools\Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
Push-Location -LiteralPath $out
try {
    & cl.exe /nologo /std:c++20 /EHsc /W4 /utf-8 "$PSScriptRoot\index-qa.cpp" /Fe:index-qa.exe
    if ($LASTEXITCODE) { throw 'Unable to build the directory index test.' }
    & .\index-qa.exe
    if ($LASTEXITCODE) { throw 'Directory index test failed.' }
} finally {
    Pop-Location
}

param(
    [string] $PrebuiltSdkDir,
    [ValidateSet('x64', 'x86')][string] $Architecture = 'x64'
)

$ErrorActionPreference = 'Stop'
$locator = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$msbuild = & $locator -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -find 'MSBuild\Current\Bin\amd64\MSBuild.exe' | Select-Object -First 1
if (!$msbuild) { throw 'MSBuild or the C++ desktop workload was not found.' }
$platform = if ($Architecture -eq 'x86') { 'Win32' } else { 'x64' }
$prefix = if ($Architecture -eq 'x86') { '' } else { 'x64/' }
$out = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\build\$Architecture"))
$options = @()
if (!$PrebuiltSdkDir) {
    $required = 'foobar2000_component_client.lib', 'foobar2000_SDK.lib', 'pfc.lib'
    if (!($required | Where-Object { !(Test-Path -LiteralPath (Join-Path $out $_) -PathType Leaf) })) {
        $PrebuiltSdkDir = $out
    }
}
if ($PrebuiltSdkDir) {
    $sdk = (Resolve-Path -LiteralPath $PrebuiltSdkDir).Path
    $options += "/p:PrebuiltSdkDir=$sdk"
}
& $msbuild "$PSScriptRoot\foo_walkman_sync.vcxproj" /m:4 /nr:false /nologo /v:minimal /p:Configuration=Release "/p:Platform=$platform" /p:PlatformToolset=v145 "/p:OutDir=$out/" /p:CL_MPCount=4 @options
if ($LASTEXITCODE) { throw "Build failed ($LASTEXITCODE)" }
$package = Join-Path $out 'foo_walkman_sync.fb2k-component'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$temporary = Join-Path $out ([IO.Path]::GetRandomFileName())
$foobox = Join-Path $PSScriptRoot 'integrations\foobox'
try {
    $zip = [IO.Compression.ZipFile]::Open($temporary, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $dll = Join-Path $out 'foo_walkman_sync.dll'
        $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $dll, "$($prefix)foo_walkman_sync.dll")
        foreach ($name in 'install-foobox.ps1', 'foobox-menu.js') {
            $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, (Join-Path $foobox $name), "$($prefix)foobox/$name")
        }
    } finally { $zip.Dispose() }
    Move-Item -LiteralPath $temporary -Destination $package -Force
} finally {
    if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary }
}
Write-Output $package

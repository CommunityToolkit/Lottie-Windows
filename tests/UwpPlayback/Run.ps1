# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][string]$ToolPath,
    [Parameter(Mandatory)][string]$WorkDir,
    [Parameter(Mandatory)][string]$ConfigFile,
    [Parameter(Mandatory)][ValidateSet('Nightly','Release')][string]$Lane,
    [string]$CorpusRoot,
    [switch]$InstallFrameworks
)

$ErrorActionPreference = 'Stop'
$id = [Guid]::NewGuid().ToString('N')
$work = (New-Item -ItemType Directory -Force $WorkDir).FullName
$run = (New-Item -ItemType Directory (Join-Path $work "u-$($id.Substring(0,8))")).FullName
$results = (New-Item -ItemType Directory -Force (Join-Path $work "results\UwpPlayback-$id")).FullName

function Invoke-Logged([string]$Program, [string[]]$Arguments, [string]$Directory, [string]$Step, [int]$Seconds) {
    $stdout = Join-Path $results "$Step.log"
    $stderr = Join-Path $results "$Step.error.log"
    $quoted = @($Arguments | ForEach-Object { '"' + $_ + '"' })
    $proc = Start-Process $Program -ArgumentList $quoted -PassThru -NoNewWindow -WorkingDirectory $Directory `
        -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    try {
        # Windows PowerShell must retain the handle to read ExitCode after a timed wait.
        $null = $proc.Handle
        if (!$proc.WaitForExit($Seconds * 1000)) {
            Stop-ProcessTree $proc.Id
            throw "$Step timed out after $Seconds seconds; see $stdout and $stderr"
        }
        if ($proc.ExitCode -ne 0) {
            throw "$Step failed ($($proc.ExitCode)); see $stdout and $stderr"
        }
    } finally { $proc.Dispose() }
}

function Stop-ProcessTree([int]$ProcessId) {
    foreach ($child in (Get-CimInstance Win32_Process -Filter "ParentProcessId = $ProcessId")) {
        Stop-ProcessTree $child.ProcessId
    }
    Stop-Process -Id $ProcessId -Force -ErrorAction SilentlyContinue
}

try {
    $ToolPath = (Resolve-Path -LiteralPath $ToolPath).Path
    $ConfigFile = (Resolve-Path -LiteralPath $ConfigFile).Path
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -property installationPath
    $msbuild = (Resolve-Path -LiteralPath "$vs\MSBuild\Current\Bin\amd64\MSBuild.exe").Path
    $makeappx = (Resolve-Path -LiteralPath "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.0.26100.0\x64\MakeAppx.exe").Path
    $samples = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..\LottieSamples\Assets").Path
    $fixtures = (New-Item -ItemType Directory "$run\Fixtures").FullName
    Copy-Item -LiteralPath "$samples\LightBulb.json" -Destination $fixtures
    if ($Lane -eq 'Nightly' -and $CorpusRoot) {
        $extra = Get-ChildItem -LiteralPath $CorpusRoot -Recurse -File -Filter 'LT_RectJump.json' | Select-Object -First 1
        if ($extra) { Copy-Item -LiteralPath $extra.FullName -Destination $fixtures }
    }

    Invoke-Logged $ToolPath @('-InputFile', "$fixtures\LightBulb.json", '-Language', 'flatbuffer', '-WinUIVersion', '2.8',
        '-MinimumUapVersion','7','-TargetUapVersion','15','-OutputFolder',$fixtures) $run 'generate' 120
    foreach ($range in '7-10','11-14','15-15') {
        $bytes = [IO.File]::ReadAllBytes("$fixtures\LightBulb.uap$range.lcomp")
        if ([Text.Encoding]::ASCII.GetString($bytes,4,4) -cne 'LCMP') { throw "Invalid .lcomp identifier in $range" }
        # FlatBuffers root -> signed vtable offset -> field 1 (required_uap_version:ushort).
        $root = [BitConverter]::ToInt32($bytes,0)
        $vtable = $root - [BitConverter]::ToInt32($bytes,$root)
        $field = [BitConverter]::ToUInt16($bytes,$vtable+6)
        if (!$field -or [BitConverter]::ToUInt16($bytes,$root+$field) -ne [int]$range.Split('-')[0]) {
            throw "Incorrect contract metadata for $range"
        }
    }
    $bytes[$root+$field] = 255
    $bytes[$root+$field+1] = 255
    [IO.File]::WriteAllBytes("$fixtures\Future.lcomp",$bytes)
    $hashes = @(Get-ChildItem -LiteralPath $fixtures -File | Get-FileHash | Select-Object Path,Hash)
    $hashes | ConvertTo-Json | Set-Content "$results\fixtures.json"

    # Do not let an enclosing repository inject projects, targets or package versions into the consumer.
    foreach ($name in 'Directory.Build.props','Directory.Build.targets','Directory.Packages.props') {
        Set-Content -LiteralPath "$run\$name" -Value '<Project />'
    }
    $flavors = if ($Lane -eq 'Nightly') { 'Modern' } else { 'Modern','Classic' }
    foreach ($flavor in $flavors) {
        $app = (New-Item -ItemType Directory "$run\$flavor").FullName
        $null = New-Item -ItemType Directory "$app\Assets"
        Copy-Item -LiteralPath $fixtures -Recurse -Destination $app
        Copy-Item -LiteralPath "$PSScriptRoot\App.xaml","$PSScriptRoot\App.xaml.cs","$PSScriptRoot\$flavor.csproj" -Destination $app
        foreach ($logo in 'Square44x44Logo.scale-100.png','Square150x150Logo.scale-100.png','StoreLogo.scale-100.png','SplashScreen.scale-200.png') {
            Copy-Item -LiteralPath "$samples\$logo" -Destination "$app\Assets"
        }
        $product = [Guid]::NewGuid()
        $identity = 'Lottie.Playback.' + $product.ToString('N')
        (Get-Content -LiteralPath "$PSScriptRoot\Package.appxmanifest" -Raw).Replace('IDENTITY',$identity).Replace('PRODUCT_GUID',$product.ToString()) |
            Set-Content -LiteralPath "$app\Package.appxmanifest" -Encoding UTF8
        Write-Host "Building $flavor $Version for $identity; logs: $results"
        Invoke-Logged $msbuild @("$flavor.csproj",'/restore','/t:Build','/nologo','/v:minimal','/nr:false',
            '/p:Configuration=Release','/p:Platform=x64',"/p:CandidateVersion=$Version","/p:RestoreConfigFile=$ConfigFile",
            '/p:AppxBundle=Never','/p:NuGetAudit=false','/p:AppxPackageSigningEnabled=false','/p:GenerateAppxPackageOnBuild=true'
        ) $app "$flavor-build" 1800
        $assets = Get-Content -LiteralPath "$app\obj\project.assets.json" -Raw | ConvertFrom-Json
        $key = "CommunityToolkit.Uwp.Lottie/$Version"
        $library = $assets.libraries.PSObject.Properties[$key].Value
        $compiled = @($assets.targets.PSObject.Properties | ForEach-Object {
            $_.Value.PSObject.Properties[$key].Value.compile.PSObject.Properties.Name
        } | Where-Object { $_ } | Sort-Object -Unique)
        $expected = if ($flavor -eq 'Classic') { 'lib/uap*/CommunityToolkit.WinUI.Lottie.winmd' }
                    else { 'lib/net10.0-windows*/CommunityToolkit.Uwp.Lottie.dll' }
        if ($library.type -ne 'package' -or !($compiled -like $expected)) { throw "$flavor did not restore $key ($expected)" }
        [ordered]@{ Package=$key; SHA512=$library.sha512; Compile=$compiled; Identity=$identity } |
            ConvertTo-Json | Set-Content -LiteralPath "$results\$flavor-candidate.json"
        $packages = @(Get-ChildItem "$app\AppPackages" -File -Recurse | Where-Object {
            $_.Extension -in '.appx','.msix' -and $_.DirectoryName -notmatch '\\Dependencies(\\|$)'
        })
        if ($packages.Count -ne 1) { throw "Expected one $flavor application package; found $($packages.Count)" }
        $layout = "$run\$flavor-layout"
        Invoke-Logged $makeappx @('unpack','/p',$packages[0].FullName,'/d',$layout) $run "$flavor-unpack" 120
        foreach ($fixture in $hashes) {
            $name = [IO.Path]::GetFileName($fixture.Path)
            if ((Get-FileHash -LiteralPath "$layout\Fixtures\$name").Hash -ne $fixture.Hash) {
                throw "Packaged $flavor fixture differs from the generated/staged input: $name"
            }
        }
        $manifest = [xml](Get-Content -Raw -LiteralPath "$layout\AppxManifest.xml")
        if ($manifest.Package.Identity.Name -ne $identity) { throw 'Packaged identity mismatch' }
        if ($flavor -eq 'Classic' -and !($manifest.Package.Dependencies.PackageDependency.Name -like 'Microsoft.NET.Native.Runtime.*')) {
            throw 'Classic package does not declare a .NET Native runtime dependency'
        }
        if ($InstallFrameworks) {
            $dependencies = Join-Path $packages[0].DirectoryName 'Dependencies\x64'
            Invoke-Logged "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" @(
                '-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',"$PSScriptRoot\Install-Frameworks.ps1",
                '-ManifestPath',"$layout\AppxManifest.xml",'-DependencyDir',$dependencies
            ) $app "$flavor-frameworks" 300
        }
        & "$PSScriptRoot\Invoke-Layout.ps1" -Layout $layout -Results "$results\$flavor"
    }
} catch {
    $_ | Out-String | Set-Content -LiteralPath "$results\failure.txt"
    throw
}

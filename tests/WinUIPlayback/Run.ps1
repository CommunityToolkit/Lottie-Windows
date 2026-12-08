# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][string]$ToolPath,
    [Parameter(Mandatory)][string]$WorkDir,
    [Parameter(Mandatory)][string]$ConfigFile,
    [Parameter(Mandatory)][ValidateSet('PR','Release')][string]$Lane,
    [string]$JsonCorpus,
    [ValidateSet('x64','ARM64')][string]$Platform = 'x64',
    [switch]$PrepareOnly
)

$ErrorActionPreference = 'Stop'
$WorkDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($WorkDir)
$id = [Guid]::NewGuid().ToString('N').Substring(0,8)
$results = New-Item -ItemType Directory -Force -Path "$WorkDir\results\WinUIPlayback-$id"
$stage = New-Item -ItemType Directory -Path "$WorkDir\play-$id"
$cases = [Collections.Generic.List[object]]::new()

function Add-Case($name, $kind, $inputFile, $referenceFolder, $threshold, $avgThreshold) {
    $out = New-Item -ItemType Directory -Path "$stage\c$($cases.Count)"
    & $ToolPath -InputFile $inputFile -Language flatbuffer -WinUIVersion 3.0 -OutputFolder $out.FullName *>> "$results\generator.log"
    if ($LASTEXITCODE) { throw "LottieGen failed for $inputFile (exit $LASTEXITCODE)." }
    $compiled = @(Get-ChildItem -LiteralPath $out.FullName -File -Filter '*.lcomp' | Sort-Object Name | ForEach-Object FullName)
    if (!$compiled.Count) { throw "LottieGen produced no .lcomp for $inputFile." }
    $cases.Add(@{ Name=$name; Kind=$kind; Paths=@($inputFile) + $compiled; Folder=$referenceFolder
                  Threshold=$threshold; AverageThreshold=$avgThreshold })
}

$locationPushed = $false
try {
    if ($PrepareOnly -and $Lane -ne 'Release') { throw '-PrepareOnly is only for manual Release deployment.' }
    $ToolPath = (Resolve-Path -LiteralPath $ToolPath).Path
    $ConfigFile = (Resolve-Path -LiteralPath $ConfigFile).Path
    if ($JsonCorpus) { $JsonCorpus = (Resolve-Path -LiteralPath $JsonCorpus).Path }
    Push-Location $stage.FullName
    $locationPushed = $true
    foreach ($file in 'Playback.csproj','App.xaml','App.xaml.cs','References.cs','Marker.json') {
        Copy-Item -LiteralPath "$PSScriptRoot\$file" -Destination $stage.FullName
    }
    # Stop MSBuild/NuGet directory traversal even for a work directory nested inside a checkout.
    foreach ($boundary in 'Directory.Build.props','Directory.Build.targets','Directory.Packages.props') {
        Set-Content -LiteralPath "$stage\$boundary" -Value '<Project />'
    }
    Set-Content -LiteralPath "$stage\global.json" -Value '{"sdk":{"version":"10.0.100","rollForward":"latestFeature"}}'
    Add-Case Marker Fixture "$stage\Marker.json" '' 0.01 0.01
    if ($Lane -eq 'PR') {
        if (!$JsonCorpus) { throw 'PR requires the staged JSON corpus (-JsonCorpus).' }
        $fixtures = (Resolve-Path "$PSScriptRoot\..\Fixtures\LottieTest").Path
        $sequences = Get-Content -LiteralPath "$fixtures\Cases.json" -Raw | ConvertFrom-Json
        foreach ($case in $sequences) {
            $folder = Join-Path $fixtures $case.name
            $count = @(Get-ChildItem -LiteralPath "$folder\Frames" -File -Filter 'frame*.png').Count
            if ($count -ne $case.samples) { throw "Expected $($case.samples) reference frames for $($case.name), found $count." }
            Add-Case $case.name Sequence "$folder\Lottie.json" $folder $case.threshold $case.'avg-threshold'
        }
        $json = @(Get-ChildItem -LiteralPath $JsonCorpus -Filter '*.json' -File | Sort-Object Name)
        if ($json.Count -ne 57) { throw "Expected 57 JSON corpus inputs, found $($json.Count)." }
        foreach ($file in $json) { Add-Case $file.BaseName Realize $file.FullName '' 0 0 }
    }

    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $msbuild = & $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -find 'MSBuild\Current\Bin\amd64\MSBuild.exe' | Select-Object -First 1
    if (!$msbuild) {
        $msbuild = & $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -find 'MSBuild\Current\Bin\MSBuild.exe' | Select-Object -First 1
    }
    if (!$msbuild) { throw 'Visual Studio MSBuild with WinUI build tools is required.' }
    & $msbuild Playback.csproj -restore "/p:RestoreConfigFile=$ConfigFile" "/p:LottieVersion=$Version" "/p:Platform=$Platform" -p:Configuration=Release -p:RuntimeIdentifier= '-p:OutDir=bin\app\' -nologo -nr:false -v:minimal *> "$results\build.log"
    if ($LASTEXITCODE) { throw "Playback build failed: $(Get-Content "$results\build.log" -Tail 10 | Out-String)" }
    $payload = "$stage\bin\app"
    $assets = New-Item -ItemType Directory -Path "$payload\fixture"
    $cases[0].Paths = @(foreach ($path in $cases[0].Paths) {
        Copy-Item -LiteralPath $path -Destination $assets.FullName
        'fixture\' + [IO.Path]::GetFileName($path)
    })
    $settings = @{ Cases=$cases; Results=$(if ($PrepareOnly) { 'results' } else { $results.FullName }); Platform=$Platform }
    $settings | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$payload\run.json" -Encoding UTF8
    if ($PrepareOnly) {
        Write-Host "PREPARED ONLY (not tested). Copy the complete $payload directory to the interactive target and run Playback.exe."
        return
    }
    $app = Start-Process -FilePath "$payload\Playback.exe" -WorkingDirectory $payload -PassThru
    if (!$app.WaitForExit($(if ($Lane -eq 'PR') { 900000 } else { 90000 }))) {
        Stop-Process -Id $app.Id -ErrorAction SilentlyContinue
        throw 'Playback host timed out; interactive Windows composition is required.'
    }
    if ($app.ExitCode -ne 0 -or !(Test-Path -LiteralPath "$results\passed")) {
        throw "Playback failed (exit $($app.ExitCode)); see $results."
    }
    Write-Host "WinUI playback passed. Results: $results"
} catch {
    $_ | Out-String | Set-Content -LiteralPath "$results\failure.txt"
    throw
} finally {
    if ($locationPushed) { Pop-Location }
}

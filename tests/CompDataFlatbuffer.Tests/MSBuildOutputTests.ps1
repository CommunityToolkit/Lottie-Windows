# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

<#
.SYNOPSIS
Tests the net472 task with Visual Studio MSBuild and the real .NET 10 generator.
.DESCRIPTION
Run after building LottieGen\MSBuildTask\LottieGen.MsBuild.csproj with /t:Build
and publishing LottieGen\win-x64\LottieGen.win-x64.csproj, both with
/p:Configuration=Release /p:Platform=AnyCPU.
Alternatively, pass TaskAssembly and ToolFolder from an extracted LottieGen.MsBuild
package. Generated test files are kept under this project's obj folder only for
the duration of the test.
.EXAMPLE
.\tests\CompDataFlatbuffer.Tests\MSBuildOutputTests.ps1
.EXAMPLE
.\tests\CompDataFlatbuffer.Tests\MSBuildOutputTests.ps1 -TaskAssembly .\package\bin\LottieGen.MsBuild.dll -ToolFolder .\package\bin
#>
[CmdletBinding()]
param(
    [string] $MSBuild,
    [string] $TaskAssembly = "$PSScriptRoot\..\..\LottieGen\MSBuildTask\bin\AnyCPU\Release\net472\LottieGen.MsBuild.dll",
    [string] $ToolFolder = "$PSScriptRoot\..\..\LottieGen\win-x64\bin\AnyCPU\Release\net10.0\win-x64\publish"
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if (!$MSBuild) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $MSBuild = & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\MSBuild.exe' |
        Select-Object -First 1
}
if (!$MSBuild -or !(Test-Path -LiteralPath $MSBuild -PathType Leaf)) {
    throw 'Visual Studio MSBuild.exe was not found. Supply -MSBuild explicitly.'
}
$TaskAssembly = (Resolve-Path -LiteralPath $TaskAssembly).Path
$ToolFolder = (Resolve-Path -LiteralPath $ToolFolder).Path
if (!(Test-Path -LiteralPath "$ToolFolder\LottieGen.exe" -PathType Leaf)) {
    throw "LottieGen.exe was not found in $ToolFolder."
}

$project = Join-Path $PSScriptRoot 'MSBuildOutputTests.proj'
$workspace = Join-Path $PSScriptRoot "obj\MSBuildOutputTests-$([Guid]::NewGuid().ToString('N'))"
$fixture = (Resolve-Path "$PSScriptRoot\..\..\LottieSamples\Assets\LightBulb.json").Path
$extensions = @{
    cs = @('.cs')
    cx = @('.cpp', '.h')
    cppwinrt = @('.cpp', '.h', '.idl')
    flatbuffer = @('.lcomp')
}

function Invoke-Consumer([string] $Target, [hashtable] $Properties) {
    $arguments = @($project, '/nologo', '/v:q', '/nr:false', "/t:$Target", "/p:TaskAssembly=$TaskAssembly", "/p:ToolFolder=$ToolFolder")
    foreach ($property in $Properties.GetEnumerator()) {
        $arguments += "/p:$($property.Key)=$($property.Value)"
    }
    & $MSBuild @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "MSBuild consumer failed: $Target $($Properties.InputFile)"
    }
}

function Test-OutputSet([string] $Language, [string] $InputPath, [string] $Case, [int] $AnimationCount, [string] $WinUIVersion = '2.8') {
    $output = Join-Path $workspace "$Case\generated files\nested"
    $null = New-Item -ItemType Directory -Path $output -Force
    $stale = Join-Path $output "Unrelated$($extensions[$Language][0])"
    [IO.File]::WriteAllText($stale, 'An existing file is not an output of this invocation.')
    $list = Join-Path $workspace "$Case\outputs.txt"
    # Relative paths are resolved from the MSBuild project, not the PowerShell caller.
    $outputArgument = if ($Case.StartsWith('json-')) { $output.Substring($PSScriptRoot.Length + 1) } else { $output }
    Invoke-Consumer Generate @{
        InputFile = $InputPath
        OutputFolder = $outputArgument
        Language = $Language
        WinUIVersion = $WinUIVersion
        OutputList = $list
    }

    $reported = @([IO.File]::ReadAllLines($list) | Sort-Object)
    $produced = @(Get-ChildItem -LiteralPath $output -File |
        Where-Object { $_.FullName -ne $stale -and $_.Extension -in $extensions[$Language] } |
        ForEach-Object FullName | Sort-Object)
    if (!$produced.Count -or ($reported -join "`n") -cne ($produced -join "`n")) {
        throw "$Case returned the wrong output set.`nReported: $($reported -join ', ')`nProduced: $($produced -join ', ')"
    }
    $minimum = $AnimationCount * $extensions[$Language].Count
    if ($Language -eq 'flatbuffer' -and $WinUIVersion -eq '2.8') {
        if ($produced.Count -le $minimum) {
            throw "$Case did not exercise UAP fallback variants."
        }
    } elseif ($produced.Count -ne $minimum) {
        throw "$Case produced $($produced.Count) files; expected $minimum."
    }
    Write-Host "PASS $Case ($($produced.Count) output files)"
}

try {
    $inputFolder = New-Item -ItemType Directory -Path "$workspace\source files\nested" -Force
    $input = Join-Path $inputFolder.FullName 'Light.Bulb-test.json'
    $second = Join-Path $inputFolder.FullName 'Second.Motion.json'
    $invalid = Join-Path $inputFolder.FullName 'Invalid.json'
    Copy-Item -LiteralPath $fixture -Destination $input
    Copy-Item -LiteralPath $fixture -Destination $second
    [IO.File]::WriteAllText($invalid, '{ invalid json }')

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archivePath = Join-Path $inputFolder.FullName 'Motion.Set.lottie'
    $archive = [IO.Compression.ZipFile]::Open($archivePath, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $writer = [IO.StreamWriter]::new($archive.CreateEntry('manifest.json').Open())
        try {
            $writer.Write('{"version":"1.0","generator":"MSBuildOutputTests","animations":[{"id":"light.on"},{"id":"other-motion"}]}')
        } finally {
            $writer.Dispose()
        }
        foreach ($id in @('light.on', 'other-motion')) {
            $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $fixture, "animations/$id.json")
        }
    } finally {
        $archive.Dispose()
    }

    foreach ($language in @('cs', 'cx', 'cppwinrt', 'flatbuffer')) {
        Test-OutputSet $language $input.Substring($PSScriptRoot.Length + 1) "json-$language" 1
        Test-OutputSet $language $archivePath "archive-$language" 2
    }
    Test-OutputSet flatbuffer $input 'winui3-flatbuffer' 1 '3.0'
    Invoke-Consumer Reuse @{
        InputFile = $input
        SecondInput = $second
        InvalidInput = $invalid
        OutputFolder = (Join-Path $workspace 'reuse')
    }
    Write-Host 'PASS task reuse (success, success, failure)'
    Write-Host 'All 10 MSBuild output regression cases passed.'
} finally {
    if (Test-Path -LiteralPath $workspace) {
        Remove-Item -LiteralPath $workspace -Recurse -Force
    }
}

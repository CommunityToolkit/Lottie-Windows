# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

#requires -Version 7.0

<#
.SYNOPSIS
Runs one coverage group against five NuGet packages from the same build.
.DESCRIPTION
Use an interactive Windows desktop for playback, PowerShell 7, .NET 10, and the
Visual Studio 2026 Windows application and C++ build tools. WorkDir must not
exist; use a short path for native build tools. Results are in WorkDir\results.
Nightly WinUI and Tooling also require the two data directories at the revisions
in package-tests.yml. Release checks reject unsigned packages.
.PARAMETER DependencyFeed
Optional local NuGet feed containing third-party dependencies for offline runs.
The five Lottie package IDs still resolve exclusively from the candidate feed.
.PARAMETER InstallFrameworks
Opt in on a disposable UWP test machine to install missing framework APPXs
from the consumer build's x64 dependencies. Not needed on a configured desktop.
.EXAMPLE
.\Run.ps1 -Lane PR -Group WinUI -PackageDir C:\artifacts\packages -WorkDir C:\lt\w1
.EXAMPLE
.\Run.ps1 -Lane Release -Group WinUI -Platform ARM64 -PackageDir C:\signed -WorkDir C:\lt\a1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('PR','Nightly','Release')][string]$Lane,
    [Parameter(Mandatory)][ValidateSet('Tooling','WinUI','Uwp')][string]$Group,
    [Parameter(Mandatory)][string]$PackageDir,
    [Parameter(Mandatory)][string]$WorkDir,
    [string]$DependencyFeed,
    [string]$CorpusRoot,
    [string]$AndroidFixtures,
    [switch]$VerifySignatures,
    [switch]$InstallFrameworks,
    [ValidateSet('x64','ARM64')][string]$Platform = 'x64'
)

$ErrorActionPreference = 'Stop'
if ($Lane -eq 'PR' -and $Group -eq 'Uwp') { throw 'UWP playback belongs to Nightly and Release.' }
if ($InstallFrameworks -and $Group -ne 'Uwp') { throw 'InstallFrameworks applies only to the Uwp group.' }
if ($Group -ne 'Tooling' -and (![Environment]::UserInteractive -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0)) {
    throw "$Group playback requires an interactive desktop. Run as the signed-in test user, not a Session 0 service."
}
if ($Platform -eq 'ARM64' -and $Group -ne 'WinUI') { throw 'Use the WinUI group for the physical ARM64 playback check.' }
if ($Platform -eq 'ARM64' -and [Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'Arm64') {
    throw 'The ARM64 playback check must execute on ARM64 Windows; cross-compilation is not playback.'
}
if ($Lane -eq 'Release') { $VerifySignatures = $true }
$WorkDir = [IO.Path]::GetFullPath($WorkDir)
$dirs = @{ Tooling = 'ToolingCoverage'; WinUI = 'WinUIPlayback'; Uwp = 'UwpPlayback' }
$oldPackages = $env:NUGET_PACKAGES
$oldConfig = $env:RestoreConfigFile
try {
    & "$PSScriptRoot\Prepare-Candidate.ps1" -PackageDir $PackageDir -WorkDir $WorkDir -DependencyFeed $DependencyFeed -VerifySignatures:$VerifySignatures
    $candidate = Get-Content -LiteralPath "$WorkDir\results\candidate.json" -Raw | ConvertFrom-Json
    [ordered]@{
        Lane = $Lane
        Group = $Group
        Platform = $Platform
        OSVersion = [Environment]::OSVersion.Version.ToString()
        OSArchitecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
        ProcessArchitecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
        Interactive = [Environment]::UserInteractive
    } | ConvertTo-Json | Set-Content -LiteralPath "$WorkDir\results\host.json"
    $env:NUGET_PACKAGES = Join-Path $WorkDir 'nuget'
    $env:RestoreConfigFile = Join-Path $WorkDir 'NuGet.Config'
    $toolDir = Join-Path $WorkDir 'tools'
    & dotnet tool install LottieGen --version $candidate.Version --tool-path $toolDir --configfile $env:RestoreConfigFile
    if ($LASTEXITCODE) { throw 'Installing the candidate LottieGen failed.' }
    $options = @{
        Version = $candidate.Version
        ToolPath = (Get-Item -LiteralPath "$toolDir\LottieGen.exe").FullName
        Lane = $Lane
        WorkDir = $WorkDir
        ConfigFile = $env:RestoreConfigFile
    }
    if ($Lane -eq 'Nightly' -and $Group -ne 'Uwp') {
        if (!$CorpusRoot -or !$AndroidFixtures) { throw 'Nightly requires both pinned reference-data directories.' }
        $options.CorpusRoot = (Get-Item -LiteralPath $CorpusRoot).FullName
        $options.JsonCorpus = Join-Path $WorkDir 'corpus'
        & "$PSScriptRoot\Stage-Corpus.ps1" -CorpusRoot $options.CorpusRoot -AndroidFixtures $AndroidFixtures -Destination $options.JsonCorpus
    }
    if ($Group -eq 'WinUI') { $options.Platform = $Platform }
    $script = Join-Path $PSScriptRoot "..\$($dirs[$Group])\Run.ps1"
    # Isolate test scripts and their process-wide variables; propagate their actual exit status.
    $arguments = @(foreach ($key in $options.Keys) { "-$key"; [string]$options[$key] })
    if ($InstallFrameworks) { $arguments += '-InstallFrameworks' }
    & pwsh -NoLogo -NoProfile -File $script @arguments
    if ($LASTEXITCODE) { throw "$Group $Lane checks failed (exit $LASTEXITCODE)." }
} finally {
    $env:NUGET_PACKAGES = $oldPackages
    $env:RestoreConfigFile = $oldConfig
}

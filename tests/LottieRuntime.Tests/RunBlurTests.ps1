# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$LottieGen,

    [string]$MetadataTests = (Join-Path $PSScriptRoot "bin\MetadataTests.exe"),

    [string]$VisualSourceTests = (Join-Path $PSScriptRoot "bin\VisualSourceTests.exe")
)

$ErrorActionPreference = "Stop"
$LottieGen = (Resolve-Path -LiteralPath $LottieGen).Path
$MetadataTests = (Resolve-Path -LiteralPath $MetadataTests).Path
$VisualSourceTests = (Resolve-Path -LiteralPath $VisualSourceTests).Path
$fixture = Join-Path $PSScriptRoot "..\Assets\MinimalBlur.json"
$output = Join-Path $PSScriptRoot "bin\BlurFixtures"
New-Item -ItemType Directory -Force -Path $output | Out-Null
Get-ChildItem -LiteralPath $output -Filter "*.lcomp" -File | Remove-Item

& $LottieGen -InputFile $fixture -Language flatbuffer -WinUIVersion 2.8 -OutputFolder $output
if ($LASTEXITCODE -ne 0) { throw "LottieGen failed to generate the blur fixture." }

$variants = @(Get-ChildItem -LiteralPath $output -Filter "*.lcomp" -File | Sort-Object Name)
if ($variants.Count -eq 0) { throw "LottieGen generated no blur variants." }
$paths = @($variants.FullName)
& $MetadataTests --require-blur @paths
if ($LASTEXITCODE -ne 0) { throw "Native metadata or blur realization tests failed." }

& $VisualSourceTests @paths
if ($LASTEXITCODE -ne 0) { throw "Native visual-source blur tests failed." }

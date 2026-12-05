# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$CorpusRoot,
    [Parameter(Mandatory)][string]$AndroidFixtures,
    [Parameter(Mandatory)][string]$Destination
)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $Destination) { throw "Corpus directory already exists: $Destination" }
$null = New-Item -ItemType Directory -Path $Destination
$android = Get-Content -LiteralPath "$PSScriptRoot\AndroidFixtures.txt"
foreach ($name in $android) {
    Copy-Item -LiteralPath (Join-Path $AndroidFixtures "$name.json") -Destination (Join-Path $Destination "LA_$name.json")
}
$plan = Get-Content -LiteralPath (Join-Path $CorpusRoot 'TestPlan.json') -Raw | ConvertFrom-Json
foreach ($test in @($plan.'image-sequence-tests') + @($plan.'lottifiles-gif-tests')) {
    $name = $test.name
    if ($name -notmatch '^[A-Za-z0-9_-]+$') { throw "Invalid reference fixture name: $name" }
    Copy-Item -LiteralPath (Join-Path $CorpusRoot "$name\Lottie.json") -Destination (Join-Path $Destination "LT_$name.json")
}
foreach ($name in 'LightBulb', 'LottieLogo1', 'LottieLogo1_Modified') {
    Copy-Item -LiteralPath "$PSScriptRoot\..\..\LottieSamples\Assets\$name.json" -Destination $Destination
}
$count = @(Get-ChildItem -LiteralPath $Destination -File -Filter '*.json').Count
if ($count -ne 62) { throw "Expected the pinned 62-file corpus; found $count." }

# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$LottieNativePackageVersion,

    [Parameter(Mandatory)]
    [string]$LottieGenToolPath,

    [string]$RestorePackagesPath
)

$ErrorActionPreference = "Stop"
$LottieGenToolPath = (Resolve-Path -LiteralPath $LottieGenToolPath).Path
$project = Join-Path $PSScriptRoot "JsonBuildTests.csproj"
$commonArguments = @(
    "-p:LottieNativePackageVersion=$LottieNativePackageVersion"
    "-p:LottieGenToolPath=$LottieGenToolPath"
)
if ($RestorePackagesPath) {
    $commonArguments += "-p:RestorePackagesPath=$RestorePackagesPath"
}

$properties = & dotnet msbuild $project -nologo "-getProperty:IntermediateOutputPath,OutDir" @commonArguments
if ($LASTEXITCODE -ne 0) { throw "Could not evaluate the JSON build test project." }
$properties = ($properties | Out-String | ConvertFrom-Json).Properties
$intermediate = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $properties.IntermediateOutputPath))
$output = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $properties.OutDir))
$roots = @((Join-Path $intermediate "Lottie"), (Join-Path $output "Lottie"))

function Invoke-ConsumerBuild {
    param(
        [string]$WinUIVersion = "3.0",
        [string]$Strict = "true",
        [switch]$Clean,
        [switch]$ExpectFailure
    )

    $arguments = @("build", $project, "--no-restore", "--verbosity", "minimal") + $commonArguments
    $arguments += @("-p:LottieGenWinUIVersion=$WinUIVersion", "-p:LottieGenStrict=$Strict")
    if ($Clean) { $arguments += "-t:Clean" }
    & dotnet @arguments
    if (($LASTEXITCODE -eq 0) -eq $ExpectFailure.IsPresent) {
        throw "Unexpected consumer build exit code: $LASTEXITCODE"
    }
}

function Get-CompositionState {
    param([int]$VariantsPerAnimation)

    $state = @{}
    foreach ($root in $roots) {
        foreach ($name in @("MinimalBlur", "LightBulb")) {
            $directory = Join-Path $root $name
            $files = @(Get-ChildItem -LiteralPath $directory -Filter "*.lcomp" -File)
            if ($files.Count -ne $VariantsPerAnimation) {
                throw "Expected $VariantsPerAnimation compositions in $directory; found $($files.Count)."
            }
            foreach ($file in $files) { $state[$file.FullName] = $file.LastWriteTimeUtc.Ticks }
        }
    }
    return $state
}

function Assert-Unchanged {
    param([hashtable]$Before, [hashtable]$After)

    if ($Before.Count -ne $After.Count) { throw "An unchanged build changed the output file set." }
    foreach ($path in $Before.Keys) {
        if ($Before[$path] -ne $After[$path]) { throw "An unchanged build rewrote $path." }
    }
}

Invoke-ConsumerBuild
$baseline = Get-CompositionState 1
Invoke-ConsumerBuild
Assert-Unchanged $baseline (Get-CompositionState 1)

$missingOutput = Join-Path $roots[0] "MinimalBlur\MinimalBlur.lcomp"
Remove-Item -LiteralPath $missingOutput
Invoke-ConsumerBuild
$regenerated = Get-CompositionState 1
if ($baseline[$missingOutput] -eq $regenerated[$missingOutput]) {
    throw "Deleting a generated composition did not regenerate its input."
}
foreach ($path in $baseline.Keys | Where-Object { $_ -like "*\LightBulb\*" }) {
    if ($baseline[$path] -ne $regenerated[$path]) { throw "Regeneration unnecessarily rewrote $path." }
}

Invoke-ConsumerBuild -WinUIVersion "2.8" -Strict "false"
$fallbacks = Get-CompositionState 3
foreach ($path in $baseline.Keys) {
    if (Test-Path -LiteralPath $path) { throw "Changing options retained stale composition $path." }
}
Invoke-ConsumerBuild -WinUIVersion "2.8" -Strict "false"
Assert-Unchanged $fallbacks (Get-CompositionState 3)

Invoke-ConsumerBuild -WinUIVersion "invalid" -ExpectFailure
$manifests = @("MinimalBlur", "LightBulb" | ForEach-Object {
    Join-Path $roots[0] "$_\outputs.txt"
} | Where-Object { Test-Path -LiteralPath $_ })
if ($manifests.Count -eq 2) { throw "Failed generation retained every successful-output manifest." }

Invoke-ConsumerBuild
$null = Get-CompositionState 1
Invoke-ConsumerBuild -Clean
foreach ($root in $roots) {
    if (Test-Path -LiteralPath $root) {
        $files = @(Get-ChildItem -LiteralPath $root -File -Recurse)
        if ($files.Count -ne 0) { throw "Clean retained generated files under $root." }
    }
}
Invoke-ConsumerBuild
$null = Get-CompositionState 1
Write-Host "JSON build generation, incremental, fallback, failure, and clean regressions passed."

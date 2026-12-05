# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PackageDir,
    [Parameter(Mandatory)][string]$WorkDir,
    [string]$DependencyFeed,
    [switch]$VerifySignatures
)

$ErrorActionPreference = 'Stop'
$packageIds = @(
    'LottieGen', 'LottieGen.MsBuild', 'CommunityToolkit.WinUI.Lottie',
    'CommunityToolkit.Uwp.Lottie', 'CommunityToolkit.WinUI.Lottie.Native'
)
$PackageDir = (Get-Item -LiteralPath $PackageDir).FullName
$WorkDir = [IO.Path]::GetFullPath($WorkDir)
if (Test-Path -LiteralPath $WorkDir) { throw "Use a new work directory: $WorkDir" }
$null = New-Item -ItemType Directory -Path $WorkDir
$results = New-Item -ItemType Directory -Path (Join-Path $WorkDir 'results')
$feed = New-Item -ItemType Directory -Path (Join-Path $WorkDir 'feed')
$inventory = @{}
$versions = @()
foreach ($file in Get-ChildItem -LiteralPath $PackageDir -Recurse -File -Filter '*.nupkg') {
    $archive = [IO.Compression.ZipFile]::OpenRead($file.FullName)
    try {
        $entries = @($archive.Entries | Where-Object FullName -Match '^[^/\\]+\.nuspec$')
        if ($entries.Count -ne 1) { throw "Expected one root nuspec in $($file.Name)" }
        $reader = [Xml.XmlReader]::Create($entries[0].Open(), [Xml.XmlReaderSettings]@{ CloseInput = $true })
        try {
            $spec = [xml]::new()
            $spec.Load($reader)
        } finally { $reader.Dispose() }
    } finally { $archive.Dispose() }
    $id = [string]$spec.package.metadata.id
    $version = [string]$spec.package.metadata.version
    if ($id -notin $packageIds -or $inventory.ContainsKey($id)) { throw "Unexpected or duplicate candidate: $id" }
    if ($version -notmatch '^\d+\.\d+\.\d+(-[A-Za-z0-9.-]+)?$') { throw "Invalid candidate version: $version" }
    $copy = Join-Path $feed.FullName "$id.$version.nupkg"
    Copy-Item -LiteralPath $file.FullName -Destination $copy
    if ($VerifySignatures) {
        & dotnet nuget verify $copy --all
        if ($LASTEXITCODE) { throw "Signature verification failed for $id." }
    }
    $inventory[$id] = (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash
    $versions += $version
}
foreach ($id in $packageIds) {
    if (!$inventory.ContainsKey($id)) { throw "Missing candidate package: $id" }
}
$versions = @($versions | Select-Object -Unique)
if ($versions.Count -ne 1) { throw "Candidate package versions disagree: $versions" }
$config = Join-Path $WorkDir 'NuGet.Config'
$source = [Security.SecurityElement]::Escape($feed.FullName)
$dependencies = 'https://api.nuget.org/v3/index.json'
if ($DependencyFeed) {
    $directory = Get-Item -LiteralPath $DependencyFeed
    if (!$directory.PSIsContainer) { throw "DependencyFeed is not a directory: $DependencyFeed" }
    $dependencies = [Security.SecurityElement]::Escape($directory.FullName)
}
$mapping = ($packageIds | ForEach-Object { "      <package pattern=`"$_`" />" }) -join "`n"
@"
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSources>
    <clear />
    <add key="candidate" value="$source" />
    <add key="dependencies" value="$dependencies" />
  </packageSources>
  <fallbackPackageFolders><clear /></fallbackPackageFolders>
  <packageSourceMapping>
    <clear />
    <packageSource key="candidate">
$mapping
    </packageSource>
    <packageSource key="dependencies"><package pattern="*" /></packageSource>
  </packageSourceMapping>
</configuration>
"@ | Set-Content -LiteralPath $config -Encoding utf8NoBOM
[ordered]@{
    Version = $versions[0]
    Packages = $inventory
    SignaturesVerified = [bool]$VerifySignatures
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $results.FullName 'candidate.json')

# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ManifestPath,
    [Parameter(Mandatory)][string]$DependencyDir
)

$ErrorActionPreference = 'Stop'
$manifest = [xml](Get-Content -LiteralPath $ManifestPath -Raw)
if ($manifest.Package.Identity.ProcessorArchitecture -ne 'x64') { throw 'Expected an x64 consumer manifest' }

function Test-Installed($Dependency) {
    $match = Get-AppxPackage -Name $Dependency.Name -PackageTypeFilter Framework -ErrorAction Stop | Where-Object {
        $_.Name -eq $Dependency.Name -and $_.Publisher -ceq $Dependency.Publisher -and
        $_.Architecture -eq 'x64' -and [version]$_.Version -ge [version]$Dependency.MinVersion
    }
    return [bool]$match
}

$missing = @(foreach ($dep in $manifest.Package.Dependencies.PackageDependency) {
    if (!$dep.Name -or !$dep.Publisher -or !$dep.MinVersion) { throw 'Incomplete framework requirement in application manifest' }
    if (Test-Installed $dep) {
        Write-Host "Already registered: $($dep.Name) x64 >= $($dep.MinVersion)"
    } else {
        $dep
    }
})
if (!$missing.Count) { return }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$available = @(foreach ($file in Get-ChildItem -LiteralPath $DependencyDir -File | Where-Object Extension -in '.appx','.msix') {
    $archive = [IO.Compression.ZipFile]::OpenRead($file.FullName)
    try {
        $xml = [xml]::new()
        $xml.XmlResolver = $null
        $stream = $archive.GetEntry('AppxManifest.xml').Open()
        try { $xml.Load($stream) } finally { $stream.Dispose() }
        $id = $xml.Package.Identity
        if ($xml.Package.Properties.Framework -eq 'true' -and $id.ProcessorArchitecture -eq 'x64') {
            [pscustomobject]@{ Name=$id.Name; Publisher=$id.Publisher; Version=[version]$id.Version;
                Path=$file.FullName; Requires=@($xml.Package.Dependencies.PackageDependency | ForEach-Object { if ($_) { $_.Name } }) }
        }
    } finally { $archive.Dispose() }
})

# Validate all missing inputs before changing registration. Never infer identity from the file name.
$plan = @{}
foreach ($dep in $missing) {
    $package = $available | Where-Object {
        $_.Name -eq $dep.Name -and $_.Publisher -ceq $dep.Publisher -and $_.Version -ge [version]$dep.MinVersion
    } | Sort-Object Version -Descending | Select-Object -First 1
    if (!$package) { throw "No matching x64 framework in ${DependencyDir}: $($dep.Name) >= $($dep.MinVersion), $($dep.Publisher)" }
    $plan[$dep.Name] = $package
}
while ($plan.Count) {
    $next = $plan.Values | Where-Object { !@($_.Requires | Where-Object { $plan.ContainsKey($_) }).Count } | Select-Object -First 1
    if (!$next) { throw "Cyclic framework dependencies: $($plan.Keys -join ', ')" }
    $dep = $missing | Where-Object Name -eq $next.Name | Select-Object -First 1
    if (!(Test-Installed $dep)) {
        Write-Host "Installing signed framework for current user: $($next.Path) ($($next.Version))"
        Add-AppxPackage -Path $next.Path -ErrorAction Stop
        if (!(Test-Installed $dep)) { throw "Framework still missing after deployment: $($dep.Name) x64 >= $($dep.MinVersion)" }
    }
    $plan.Remove($next.Name)
}

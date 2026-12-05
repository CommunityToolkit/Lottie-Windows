# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Layout,
    [Parameter(Mandatory)][string]$Results
)

$ErrorActionPreference = 'Stop'
$Layout = (Resolve-Path -LiteralPath $Layout).Path
$Results = (New-Item -ItemType Directory -Force $Results).FullName
$manifestPath = Join-Path $Layout 'AppxManifest.xml'
$manifest = [xml](Get-Content -LiteralPath $manifestPath -Raw)
$identity = [string]$manifest.Package.Identity.Name
if ($identity -cnotmatch '^Lottie\.Playback\.[0-9a-f]{32}$' -or $manifest.Package.Identity.Publisher -ne 'CN=LottiePlaybackTest') {
    throw "Not a playback test package: $identity"
}
function Invoke-Deployment([scriptblock]$Action, [string]$Argument) {
    $job = Start-Job -ScriptBlock $Action -ArgumentList $Argument
    try {
        if (!(Wait-Job $job -Timeout 120)) { throw "AppX deployment timed out: $identity" }
        Receive-Job $job -ErrorAction Stop
    } finally { Remove-Job $job -Force }
}

$local = $null
$start = Get-Date
$mutex = [Threading.Mutex]::new($false, 'Local\Lottie.UwpPlayback')
$locked = $false
$attempted = $false
try {
    # Two test windows sharing the interactive session can suspend each other's animations.
    try { $locked = $mutex.WaitOne([TimeSpan]::FromMinutes(8)) }
    catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { throw 'Timed out waiting for another UWP playback test to finish' }
    if (Get-AppxPackage -Name $identity) { throw "Refusing to replace existing registration: $identity" }
    $attempted = $true
    Invoke-Deployment { param($path) Add-AppxPackage -Register $path -ErrorAction Stop } $manifestPath
    $pkg = Get-AppxPackage -Name $identity
    if (!$pkg -or $pkg.InstallLocation -ne $Layout) { throw "Unexpected install location for $identity" }
    $local = "$env:LOCALAPPDATA\Packages\$($pkg.PackageFamilyName)\LocalState"
    if (Test-Path "$local\status.txt") { throw "Unexpected stale status for $identity" }
    Start-Process explorer.exe "shell:AppsFolder\$($pkg.PackageFamilyName)!App"
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (!(Test-Path "$local\status.txt") -and $timer.Elapsed.TotalSeconds -lt 180) { Start-Sleep -Milliseconds 500 }
    if (!(Test-Path "$local\status.txt")) { throw "$identity produced no completion marker in 180 seconds" }
    if ((Get-Content -LiteralPath "$local\status.txt" -Raw).Trim() -cne 'PASS') { throw "$identity failed; see $Results\playback.log" }
} catch {
    $_ | Out-String | Set-Content -LiteralPath "$Results\failure.txt"
    foreach ($channel in 'Application','Microsoft-Windows-AppModel-Runtime/Admin','Microsoft-Windows-AppXDeploymentServer/Operational') {
        Get-WinEvent -FilterHashtable @{LogName=$channel; StartTime=$start} -MaxEvents 200 -ErrorAction SilentlyContinue |
            Where-Object { $_.Message -like "*$identity*" } | Select-Object TimeCreated,ProviderName,Id,Message |
            Format-List | Out-File -Append -LiteralPath "$Results\deployment-events.log"
    }
    throw
} finally {
    try {
        if ($local -and (Test-Path $local)) {
            Get-ChildItem -LiteralPath $local -File | Where-Object Name -in 'playback.log','status.txt' |
                Copy-Item -Destination $Results
        }
    } finally {
        try {
            if ($attempted) {
                $owned = Get-AppxPackage -Name $identity | Where-Object {
                    $_.Name -ceq $identity -and $_.Publisher -eq 'CN=LottiePlaybackTest' -and $_.InstallLocation -eq $Layout
                }
                if ($owned) {
                    Invoke-Deployment { param($fullName) Remove-AppxPackage -Package $fullName -ErrorAction Stop } $owned.PackageFullName
                    if (Get-AppxPackage -Name $identity | Where-Object InstallLocation -eq $Layout) { throw "Failed to unregister $identity" }
                }
            }
        } catch {
            $_ | Out-String | Set-Content -LiteralPath "$Results\cleanup-failure.txt"
            throw
        } finally {
            if ($locked) { $mutex.ReleaseMutex() }
            $mutex.Dispose()
        }
    }
}
Write-Host "PASS and unregistered $identity ($Results)"

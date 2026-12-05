# Licensed to the .NET Foundation under one or more agreements.
# The .NET Foundation licenses this file to you under the MIT license.
# See the LICENSE file in the project root for more information.

#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][string]$ToolPath,
    [Parameter(Mandatory)][string]$WorkDir,
    [Parameter(Mandatory)][string]$ConfigFile,
    [Parameter(Mandatory)][ValidateSet('PR', 'Nightly', 'Release')][string]$Lane,
    [string]$CorpusRoot,
    [string]$JsonCorpus
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false # The JSON regression suite deliberately tests a failed build.
Set-StrictMode -Version Latest

function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments 2>&1 | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$Program exited with $LASTEXITCODE. Arguments: $($Arguments -join ' ')" }
}

function New-Folder([string]$Path) {
    [void][IO.Directory]::CreateDirectory($Path)
}

function Restore-Test([string]$Project, [string[]]$Properties) {
    Invoke-Checked dotnet (@('restore', $Project, '--configfile', $ConfigFile, '--packages', $packages) + $Properties)
}

function Build-Test([string]$Project, [string[]]$Properties) {
    Invoke-Checked $msbuild (@($Project, '/nologo', '/nr:false', '/m:1', '/v:minimal') + $Properties)
}

$WorkDir = [IO.Path]::GetFullPath($WorkDir)
$results = Join-Path $WorkDir 'results'
New-Folder $results
Start-Transcript -LiteralPath "$results\tooling.log" | Out-Null
try {
    if (-not $env:NUGET_PACKAGES) { throw 'Set NUGET_PACKAGES to the isolated restore cache before invoking this runner.' }
    $packages = [IO.Path]::GetFullPath($env:NUGET_PACKAGES)
    $ToolPath = (Get-Item -LiteralPath $ToolPath -ErrorAction Stop).FullName
    $ConfigFile = (Resolve-Path -LiteralPath $ConfigFile).Path
    $repo = (Resolve-Path "$PSScriptRoot\..\..").Path
    $stage = Join-Path $WorkDir 'tc'
    if (Test-Path -LiteralPath $stage) { throw "Use a fresh work directory; staging path already exists: $stage" }
    $runtime = "$stage\tests\LottieRuntime.Tests"
    $managed = "$runtime\Win2DNativeCopy"
    $taskTests = "$stage\tests\CompDataFlatbuffer.Tests"
    $gen = "$stage\gen"
    foreach ($folder in @($runtime, $managed, $taskTests, $gen, "$stage\tests\Assets", "$stage\LottieSamples\Assets")) {
        New-Folder $folder
    }

    # Stage only consumer fixtures, never product sources. Keep all obj/bin/restore state off the checkout
    # even when WorkDir is below it; parent Directory.Build.* files are not part of a package consumer.
    foreach ($name in @('Directory.Build.props', 'Directory.Build.targets')) {
        [IO.File]::WriteAllText("$stage\$name", '<Project />')
    }
    Copy-Item -LiteralPath "$repo\global.json" -Destination $stage
    Copy-Item -LiteralPath "$repo\tests\Assets\MinimalBlur.json" -Destination "$stage\tests\Assets"
    Copy-Item -LiteralPath "$repo\LottieSamples\Assets\LightBulb.json" -Destination "$stage\LottieSamples\Assets"
    foreach ($name in @('MSBuildOutputTests.ps1', 'MSBuildOutputTests.proj')) {
        Copy-Item -LiteralPath "$repo\tests\CompDataFlatbuffer.Tests\$name" -Destination $taskTests
    }
    foreach ($name in @('JsonBuildTests.csproj', 'RunJsonBuildTests.ps1', 'PackageTests.cpp', 'PackageTests.vcxproj',
                         'WinUI3PackageTests.vcxproj', 'WinUI3Dependencies.csproj')) {
        Copy-Item -LiteralPath "$repo\tests\LottieRuntime.Tests\$name" -Destination $runtime
    }
    Copy-Item -LiteralPath "$repo\tests\LottieRuntime.Tests\Win2DNativeCopy\Win2DNativeCopy.csproj" -Destination $managed
    Copy-Item -LiteralPath "$PSScriptRoot\GeneratedCpp.vcxproj", "$PSScriptRoot\pch.h", "$PSScriptRoot\pch.cpp" -Destination $gen

    $fixtures = @("$repo\tests\Assets\MinimalBlur.json", "$repo\LottieSamples\Assets\LightBulb.json")
    if ($Lane -eq 'Nightly') {
        if ($JsonCorpus) {
            $extra = @(Get-ChildItem -LiteralPath $JsonCorpus -Filter '*.json' -File | Sort-Object Name)
            if ($extra.Count -lt 62) { throw "Expected the full staged Nightly corpus (at least 62 JSON files); found $($extra.Count)." }
        } elseif ($CorpusRoot) {
            # LottieTest\Tests also contains TestPlan.json and frame metadata, which are not animations.
            $extra = @(Get-ChildItem -LiteralPath $CorpusRoot -Filter 'Lottie.json' -File -Recurse | Sort-Object FullName)
        } else {
            throw "$Lane requires the staged JSON corpus (-JsonCorpus or -CorpusRoot)."
        }
        if ($extra.Count -lt 2) { throw "Expected a larger staged JSON corpus for $Lane; found $($extra.Count) files." }
        $fixtures += $extra.FullName
    }
    $fixtures | Set-Content -LiteralPath "$results\tooling-inputs.txt"
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (-not $vs) { throw 'Install Visual Studio with full MSBuild and the x64 C++ tools.' }
    $msbuild = (Resolve-Path "$vs\MSBuild\Current\Bin\amd64\MSBuild.exe").Path
    $cl = Get-ChildItem "$vs\VC\Tools\MSVC\*\bin\Hostx64\x64\cl.exe" |
        Sort-Object { [version]$_.Directory.Parent.Parent.Parent.Name } -Descending | Select-Object -First 1
    if (-not $cl) { throw "Could not locate x64 cl.exe under $vs." }
    $kits = Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots' 'KitsRoot10'
    $sdk = Get-ChildItem -LiteralPath "$kits\bin" -Directory | Where-Object {
        $_.Name -match '^10\.0\.\d+\.0$' -and (Test-Path "$($_.FullName)\x64\cppwinrt.exe")
    } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1 -ExpandProperty Name
    if (-not $sdk) { throw 'A Windows SDK with cppwinrt.exe is required.' }
    $sdkBin = "$kits\bin\$sdk\x64"
    $nativeProps = @('/p:Platform=x64', "/p:WindowsTargetPlatformVersion=$sdk")
    Write-Host "Testing $Version ($Lane) with $msbuild and Windows SDK $sdk."

    Push-Location $stage
    try {
        Restore-Test "$runtime\WinUI3Dependencies.csproj" @("-p:LottiePackageVersion=$Version")
        $assets = Get-Content -LiteralPath "$runtime\obj\project.assets.json" -Raw | ConvertFrom-Json -AsHashtable
        $downloads = @{}
        foreach ($download in $assets.project.frameworks.Values.downloadDependencies) {
            $v = $download.version.Trim('[]').Split(',')[0].Trim()
            $downloads[$download.name] = Join-Path $packages "$($download.name.ToLowerInvariant())\$v"
        }
        $taskBin = Join-Path $downloads['LottieGen.MsBuild'] 'bin'
        & "$taskTests\MSBuildOutputTests.ps1" -MSBuild $msbuild -TaskAssembly "$taskBin\LottieGen.MsBuild.dll" -ToolFolder $taskBin | Out-Host

        Restore-Test "$runtime\JsonBuildTests.csproj" @("-p:LottieNativePackageVersion=[$Version]")
        & "$runtime\RunJsonBuildTests.ps1" -LottieNativePackageVersion "[$Version]" -LottieGenToolPath $ToolPath -RestorePackagesPath $packages | Out-Host
        $nativePkg = Join-Path $packages "communitytoolkit.winui.lottie.native\$($Version.ToLowerInvariant())"
        $web = Join-Path $downloads['Microsoft.Web.WebView2'] 'lib\Microsoft.Web.WebView2.Core.winmd'
        $mux = Join-Path $downloads['Microsoft.UI.Xaml'] 'lib\uap10.0\Microsoft.UI.Xaml.winmd'
        $appLib = Join-Path $downloads['Microsoft.WindowsAppSDK'] 'lib'
        $appRefs = @("$appLib\uap10.0", "$appLib\uap10.0.18362", $web)
        foreach ($projection in @('WinUI2', 'WinUI3')) {
            $headers = "$stage\$projection"
            $refs = if ($projection -eq 'WinUI2') { @($mux, $web) } else { $appRefs }
            Invoke-Checked "$sdkBin\cppwinrt.exe" (@('-base', '-input', "$sdk+") + $refs + @('-output', $headers))
            $name = if ($projection -eq 'WinUI2') { 'PackageTests' } else { 'WinUI3PackageTests' }
            Build-Test "$runtime\$name.vcxproj" ($nativeProps + @('/p:Configuration=Debug', "/p:LottieRuntimeProjection=$projection",
                "/p:LottieRuntimePackageRoot=$nativePkg", "/p:ProjectionHeaders=$headers", "/p:LottieGenToolPath=$ToolPath"))
            $out = if ($projection -eq 'WinUI2') { "$runtime\bin\PackageTests\WinUI2" } else { "$runtime\bin\WinUI3PackageTests" }
            Invoke-Checked "$out\$name.exe" @()
            if ($projection -eq 'WinUI2' -and @(Get-ChildItem -LiteralPath "$out\Lottie\MinimalBlur" -File -Filter '*.lcomp').Count -ne 3) {
                throw 'Expected three WinUI 2 native build variants of MinimalBlur.'
            }
            Write-Host "PASS $projection native package compile, link, and invocation."
        }

        $formats = "$stage\formats"
        Invoke-Checked $ToolPath @('-InputFile', "$stage\LottieSamples\Assets\LightBulb.json", '-WinUIVersion', '3.0', '-OutputFolder', $formats,
            '-Language', 'flatbuffer', '-Language', 'dgml', '-Language', 'lottieyaml', '-Language', 'stats')
        foreach ($file in @('LightBulb.lcomp', 'LightBulb.dgml', 'LightBulb-Lottie.yaml', 'LottieGen_Lottie.tsv', 'LottieGen_WinComp.tsv')) {
            if (-not (Get-Item -LiteralPath "$formats\$file").Length) { throw "Empty packaged CLI output: $file" }
        }
        $dgml = [xml][IO.File]::ReadAllText("$formats\LightBulb.dgml")
        if ($dgml.DocumentElement.LocalName -ne 'DirectedGraph') { throw 'Expected a DGML graph.' }
        Write-Host 'PASS packaged CLI flatbuffer, DGML, Lottie YAML and stats generation.'

        $idls = @()
        for ($i = 0; $i -lt $fixtures.Count; $i++) {
            # A distinct namespace and directory per file prevent silently overwriting same-named inputs.
            $case = 'C{0:D3}' -f $i
            $src = "$gen\src\$case"
            New-Folder $src
            $arguments = @('-InputFile', $fixtures[$i], '-Language', 'cs', '-Language', 'cppwinrt', '-WinUIVersion', '3.0',
                           '-Namespace', "Coverage.$case", '-OutputFolder', $src)
            if ($i % 2 -eq 1) { $arguments += @('-CSharpVersion', '12', '-GenerateColorBindings') }
            Invoke-Checked $ToolPath $arguments
            foreach ($extension in @('cs', 'cpp', 'h', 'idl')) {
                $files = @(Get-ChildItem -LiteralPath $src -Filter "*.$extension" -File)
                if ($files.Count -ne 1 -or !$files[0].Length) { throw "Expected one nonempty .$extension for $($fixtures[$i])." }
                if ($extension -eq 'idl') { $idls += "#include `"src\$case\$($files[0].Name)`"" }
            }
        }
        # Build the generated C# against real WinUI 3 and Win2D references; the existing consumer's
        # AfterTargets assertion also verifies that exactly one native Win2D DLL reaches the output root.
        $win2dProps = @("/p:LottiePackageVersion=[$Version]", '/p:Platform=x64', '/p:AllowUnsafeBlocks=true',
            "/p:GeneratedAnimationDirectory=$gen\src", "/p:ExpectedAnimations=$($fixtures.Count)")
        Build-Test "$managed\Win2DNativeCopy.csproj" ($win2dProps + @('/restore', "/p:RestoreConfigFile=$ConfigFile", "/p:RestorePackagesPath=$packages"))
        Write-Host 'PASS packaged Win2D platform-only native copy and C# compilation.'

        Push-Location $gen
        try {
            [IO.File]::WriteAllLines("$gen\Coverage.idl", [string[]]$idls)
            $midl = @('/nomidl', '/winrt', '/I', "$kits\Include\$sdk\winrt", '/I', "$kits\Include\$sdk\shared",
                      '/metadata_dir', "$kits\UnionMetadata\$sdk", '/reference', "$kits\UnionMetadata\$sdk\Windows.winmd", '/reference', $web)
            foreach ($dir in $appRefs[0..1]) {
                foreach ($md in Get-ChildItem -LiteralPath $dir -File -Filter '*.winmd') { $midl += @('/reference', $md.FullName) }
            }
            # MIDLRT tokenizes /cpp_cmd on spaces internally, even when passed a quoted absolute path.
            $previousPath = $env:PATH
            try {
                $env:PATH = "$($cl.DirectoryName);$previousPath"
                Invoke-Checked "$sdkBin\midlrt.exe" ($midl + @('/winmd', 'Coverage.winmd', 'Coverage.idl'))
            } finally { $env:PATH = $previousPath }
            # Use a component name distinct from the generated namespace: LottieGen requests fully
            # qualified .g.h names, whereas cppwinrt strips a matching component-name prefix.
            Invoke-Checked "$sdkBin\cppwinrt.exe" (@('-input', "$gen\Coverage.winmd", '-reference', "$sdk+") + $appRefs +
                @('-component', '-prefix', '-name', 'Consumer', '-output', "$gen\component"))
            Build-Test "$gen\GeneratedCpp.vcxproj" ($nativeProps + @('/p:Configuration=Release', "/p:ProjectionHeaders=$stage\WinUI3",
                "/p:ComponentHeaders=$gen\component", "/p:ExpectedAnimations=$($fixtures.Count)"))
        } finally { Pop-Location }
        Write-Host "PASS compiled generated C# and C++/WinRT from all $($fixtures.Count) inputs."
        [ordered]@{
            Version = $Version
            Lane = $Lane
            WindowsSdk = $sdk
            NativeConsumersExecuted = @('WinUI2-x64', 'WinUI3-x64')
            CSharpInputsCompiled = $fixtures.Count
            CppWinRTInputsCompiled = $fixtures.Count
        } | ConvertTo-Json | Set-Content -LiteralPath "$results\tooling-passed.json"
    } finally { Pop-Location }
} catch {
    Write-Host "FAIL: $($_.Exception.Message)`n$($_.ScriptStackTrace)"
    throw
} finally {
    Stop-Transcript | Out-Null
}

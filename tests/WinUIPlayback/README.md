# WinUI 3 package playback

From PowerShell on an interactive Windows desktop:

```powershell
.\Run.ps1 -Version $candidateVersion -ToolPath $installedLottieGenExe `
  -ConfigFile $nugetConfig -WorkDir $isolatedDirectory -Lane PR -JsonCorpus $stagedCorpus
```

`PR` reads the After Effects references in `..\Fixtures\LottieTest` and the
57 JSONs staged by `..\Coverage\Stage-Corpus.ps1`. `Release` needs no external fixtures.
`-Platform x64|ARM64` defaults to `x64`. The caller owns the work directory
(new or existing), exact candidate tool, NuGet config/source mapping, and
`NUGET_PACKAGES`. Every invocation creates a new project/output directory;
reruns never use stale builds, frames or pass markers.

The project is an unpackaged desktop application consuming the **NuGet package**,
not an MSIX install or a project/DLL reference. It requires VS MSBuild with
Windows SDK/WinUI build tools and .NET 10. It deploys the Windows App SDK
app-locally; the host needs no separately installed Windows App SDK runtime.
Win2D is transitive: the build asserts the native DLL is at the output root
with an empty `RuntimeIdentifier`; the process actually creates a `CanvasDevice`.
Directory-level build/central package files from an enclosing checkout are not
imported.

## What is compared

* **Every lane:** `Marker.json` is an original MIT fixture, not a corpus sample.
  Its independent oracle paints a 24×16 red rectangle on white at three
  specified coordinates. A live `AnimatedVisualPlayer` seeks out of order.
  While it plays a timed interval, another visual realized from the same
  source is disposed and the managed GC/finalizers run. The test checks the
  resulting frame **without seeking**, then seeks again. It runs once for the
  JSON and for each candidate-generated `.lcomp`. Matching blank images,
  failed capture, premature playback completion or a missing compositor fail.
* **PR visual references:** The six original After Effects projects, JSON exports
  and 161 reference PNGs from [LottieTest](https://github.com/CommunityToolkit/Lottie-Windows/tree/407b72f2684c5c76bf0627be979ac3f9ae548aea/LottieTest/Tests)
  are in `..\Fixtures\LottieTest`. No other checkout is needed for these six cases.
  Both the JSON and its compiled binary are compared to the same PNGs, not to one
  another. PNG filenames provide frame indices; progress is `index / number-of-frames`
  using each project's `Test.json`. The score counts pixels with RGB Euclidean distance >64, divided by
  reference foreground pixels (distance ≥4 from the first reference pixel)
  plus integer `pixelCount/5`. Both the worst and mean scores must be strictly
  below that case's thresholds in `Cases.json`.
* **PR broader corpus:** every JSON and every generated `.lcomp` must
  produce a non-null composition root, positive size and duration. This checks
  realization, not pixel fidelity or external image content.

Upload `$WorkDir\results`. Each invocation records build/generator output and
per-source results; reference mismatches include worst-frame `expected.png`,
`actual.png` and a thresholded `diff.png`. Infrastructure failures may have
only logs. Build errors, a nonzero process exit, timeout, or missing completion
marker fail the script. Session 0/headless runners are not a supported
substitute; there is no skip or comparison against a self-generated baseline.

## Manual Release run on another Windows device

On the build PC run the command above with `-Lane Release -Platform ARM64
-PrepareOnly` (use `x64` for an x64 target). **Preparation is not a test.**
Copy the entire printed `bin\app` directory, including its subdirectories,
`fixture` and `run.json`, to an empty writable directory on the target. No
SDK, Visual Studio, CLI, corpus, checkout, or separately installed Windows App
SDK is needed there. Install the matching architecture's **.NET 10 Desktop
Runtime** on a Windows version supported by .NET 10 and Windows App SDK 1.6.
From an unlocked interactive desktop with composition and animations enabled:

```powershell
Set-Location C:\PlaybackDrop
$p = Start-Process .\Playback.exe -WorkingDirectory $PWD -PassThru
if (!$p.WaitForExit(90000)) { Stop-Process -Id $p.Id; throw 'Playback timeout' }
if ($p.ExitCode -ne 0 -or !(Test-Path .\results\passed)) { throw "Playback failed: $($p.ExitCode)" }
Get-Content .\results\playback.log
```

Collect the target's `results` directory, not the preparation log. No code
signing, registration, installation or publishing of the app is performed.

# WinUI 3 package playback

From PowerShell on an interactive Windows desktop:

```powershell
.\Run.ps1 -Version $candidateVersion -ToolPath $installedLottieGenExe `
  -ConfigFile $nugetConfig -WorkDir $isolatedDirectory -Lane PR
```

`PR` and `Release` need no external fixtures. `Nightly` additionally requires
`-CorpusRoot <LottieTest\Tests>` and `-JsonCorpus <flat directory of 62 JSONs>`.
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
* **Nightly visual references:** `LottieTest\Tests` must come from
  `CommunityToolkit/Lottie-Windows` PR #510, commit
  `407b72f2684c5c76bf0627be979ac3f9ae548aea`. Only data is read: the plan,
  `Lottie.json`, `Test.json`, PNG sequences and GIFs. The plan and each case's
  input manifest are SHA-256 pinned (UTF-8 JSON, LF-normalized); no code is
  loaded from the corpus. Both formats are compared to six After Effects
  sequences and five composited GIFs, not to one another. Sparse PNG filenames
  provide frame indices; progress is `index / number-of-frames`. GIFs use
  #510's stride `max(1,(count-1)/29)`, excluding the last frame, with progress
  `index / count` (the reference exports and the JSON can have different
  durations). GIF offsets, transparency, and disposal are decoded by GDI+.
  The #510 score counts pixels with RGB Euclidean distance >64, divided by
  reference foreground pixels (distance ≥4 from the first reference pixel)
  plus integer `pixelCount/5`. Both the worst and mean scores must be strictly
  below that case's pinned thresholds.
* **Nightly broader corpus:** every JSON and every generated `.lcomp` must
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

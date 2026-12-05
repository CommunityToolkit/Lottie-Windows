# Packaged UWP playback

Run on an **unlocked, interactive x64 Windows desktop** with Developer Mode, .NET 10 SDK, Visual Studio desktop MSBuild with UWP/XAML tooling, and Windows SDK 10.0.26100.0. Release also needs the classic UWP/.NET Native C++ toolchain. By default, install the x64 framework packages declared by the generated `AppxManifest.xml` before testing. The runner does not change Developer Mode or sign packages.

```powershell
.\Run.ps1 -Version $version -ToolPath $candidateLottieGenExe -WorkDir $work `
    -ConfigFile $nugetConfig -Lane Release
```

Use a short, isolated work path (particularly for the .NET Native compiler). The calling coverage runner supplies a fresh `NUGET_PACKAGES` and a config mapping candidate package IDs to the candidate feed. Both consumers restore the **exact** `CommunityToolkit.Uwp.Lottie` version with no project references. Nightly runs the modern .NET 10 consumer; Release also packages and runs the classic UAP consumer with .NET Native enabled. An optional Nightly `-CorpusRoot` adds the prior `LT_RectJump.json` case if present.

On a **disposable CI runner**, opt in with `-InstallFrameworks` to provision missing current-user frameworks after each build. It checks the app manifest's name, publisher and minimum version against installed x64 frameworks; only missing requirements are selected from that build's `Dependencies\x64` package manifests. Windows verifies signatures during normal package installation. There are no downloads, forced downgrades, certificate imports or dependency uninstalls. Installations remain registered after the test. See `*-frameworks*.log` under the results directory for decisions and errors.

The applications share the XAML player from the previous UWP smoke app. At run time the script stages the repository's `LottieSamples\Assets\LightBulb.json` and logos. LottieGen generates three `.lcomp` variants. For JSON and the device-selected binary, the app exercises the public StorageFile, URI and unnamed input stream overloads; checks two rendered seek positions differ; and plays through a forced collection to the expected rendered end frame. `results\UwpPlayback-*\` contains build/generator logs, fixture hashes and per-app status/trace. A timeout, an absent result or an assertion failure fails the lane.

## Contract coverage

The app measures the **actual** UniversalApiContract with `ApiInformation`. On a contract-15+ desktop it additionally plays the compatible variants selected for simulated consumer ceilings of 14 and 10. It checks that the candidate rejects a copy of the binary fixture whose required contract field alone was raised to 65535. Neither test changes the system version or the candidate assembly. **This is not old-OS execution.**

For the real lower-contract release check, run the lane on a supported pre-15 desktop, or copy a freshly built `u-*\Modern-layout` / `Classic-layout` and this directory's `Invoke-Layout.ps1` to an unlocked x64 test machine (Windows 10 19041+, for example). No build tools are needed on the latter device. Keep the unpacked layouts intact. Use Developer Mode and satisfy the manifest framework dependencies on that machine. For each layout:

```powershell
.\Invoke-Layout.ps1 -Layout D:\test\Classic-layout -Results D:\test\results\Classic
```

Verify `playback.log` reports `actualUap` **below 15**, successful playback of `uap7-10` or `uap11-14` as appropriate, rejection of the **unmodified** `uap15-15` binary naming both required and supported contract versions, and `status.txt` contains `PASS`. Preserve those results separately from modern-host simulation.

## Shared-workstation safety

Each build creates a fresh GUID identity per consumer. Playback tests serialize activation within the interactive session. The test briefly takes focus; do not lock the desktop or minimize its window during capture. Registration refuses existing identities. Cleanup is current-user only: it matches the exact name, publisher and layout and removes only that package's full name. It never removes dependencies, closes unrelated apps or modifies the candidate binaries.

## Local validation

Packaged x64 Nightly (including `LT_RectJump`) and Release (modern and classic .NET Native) ran on Windows build 26200.9911, actual UAP 19, with candidate `9.0.261204-rc.6.g5079d27f2d`. Both lower-contract variants played on that host; the intentionally incompatible fixture was rejected. A separate registration-collision check confirmed the harness refused a pre-existing package and left it registered. This smoke test is not a full corpus comparison; a physical or virtual pre-15 desktop is still required for real older-OS coverage.

One classic run timed out during the compiled-stream case. The unchanged native layout passed on replay, and a subsequent full Release run passed. The cause was not established; the runner records timeouts as failures and does not retry them automatically.

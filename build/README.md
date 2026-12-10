# Building Lottie-Windows

## Prerequisites
* [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) (selected by <code>global.json</code>)
* Windows SDK May 2019 Update (18362) and Windows SDK 10.0.26100
* Windows SDK 10.0.22621 only if building ARM32 Lottie Viewer, including the full Viewer bundle
* Visual Studio 2026 or later, with the .NET desktop and Universal Windows Platform development workloads

## As the GitHub Actions build does it
Run <code>build\build.ps1 --target=Package</code> (or <code>build\Build.bat</code>). The script finds the newest Visual Studio 2026 or later installation with vswhere, and <code>nuget.exe</code> must be on the PATH or in <code>build\tools</code>. This will build everything in RELEASE configuration, run some checks, and produce nuget packages.

This is the slowest and most complete way to build. You should build this way to make sure your pull request can build on the official build system (<code>.github\workflows\dotnet-build.yml</code>).

## From Visual Studio
Open the <code>Lottie-Windows.sln</code> in Visual Studio and build as you normally would. 

Use the <code>Debug</code> configuration to save a lot of time (the <code>Release</code> configuration of Lottie Viewer runs the .NET native compiler, which does a lot of slow optimization work).

## Just LottieGen
Turbocharge your workflow with the smaller <code>LottieGen\LottieGen.sln</code> in Visual Studio. This solution does not include the Lottie Viewer code or the DLLs, but it does include all the source needed to translating Lottie .json files to Windows.UI.Composition.

This solution was added as a useful subset for use on slow laptops. It can even be built with <code>Dotnet Build</code> with no Visual Studio installed.

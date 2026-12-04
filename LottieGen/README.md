# LottieGen command-line code generator for Lottie-Windows

LottieGen generates C#, C++, and binary `.lcomp` files from Lottie / Bodymovin JSON files and `.lottie` archives. It is a [.NET global tool](https://learn.microsoft.com/dotnet/core/tools/global-tools) for Windows, Linux, and macOS.

LottieGen 9 targets `net10.0`. Install the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) to install, run, or build the .NET tool. The Windows x64 executable in `LottieGen.MsBuild` is self-contained and does not require a separate .NET runtime installation.

# Run without installation

From the repository root, build and run the tool directly:

    dotnet run --project LottieGen/DotnetTool/LottieGen.csproj -- -Help

# Install as a .NET global tool

### Installing

The latest release version can be [installed from NuGet](https://www.nuget.org/packages/LottieGen):

    dotnet tool install -g LottieGen

For a signed CI build, choose the exact `LottieGen` version from
[CommunityToolkit-MainLatest](https://dev.azure.com/dotnet/CommunityToolkit/_artifacts/feed/CommunityToolkit-MainLatest)
and replace `VERSION` below:

    dotnet tool install -g LottieGen --add-source https://pkgs.dev.azure.com/dotnet/CommunityToolkit/_packaging/CommunityToolkit-MainLatest/nuget/v3/index.json --version VERSION

Local builds can be installed from your bin\nupkg directory:

    dotnet tool install -g LottieGen --add-source f:\GitHub\Lottie-Windows\bin\nupkg

Local builds can also be run directly without installing, see above.

### Updating
    dotnet tool update -g LottieGen

### Uninstalling
    dotnet tool uninstall -g LottieGen

# Generate a binary animation

From the repository root, generate a WinUI 3 animation for the [native runtime](../source/LottieRuntime/README.md):

```powershell
LottieGen -InputFile LottieSamples/Assets/LightBulb.json -Language flatbuffer -WinUIVersion 3.0 -OutputFolder generated
```

This writes `generated/LottieSamples/Assets/LightBulb.lcomp`, preserving the relative input directory. For WinUI 2, use `-WinUIVersion 2.8`; the tool can emit multiple `.lcomp` variants for different Windows API contract versions.

For a `.lottie` archive with one animation, the output uses the archive name. For multiple animations, the tool appends each animation ID: for example, `Toggle.lottie` with IDs `on` and `off` produces `Toggle_on.lcomp` and `Toggle_off.lcomp` for WinUI 3.

# Help
All of the help for LottieGen is built into the tool.

    LottieGen -Help

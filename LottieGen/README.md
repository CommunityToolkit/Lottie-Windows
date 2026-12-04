# LottieGen command-line code generator for Lottie-Windows

LottieGen generates C#, C++, and binary `.lcomp` files from Lottie / Bodymovin JSON files and `.lottie` archives. It is a [.NET global tool](https://learn.microsoft.com/dotnet/core/tools/global-tools) for Windows, Linux, and macOS.

The tool targets `net9.0` and requires the [.NET 9 runtime](https://dotnet.microsoft.com/download/dotnet/9.0) by default. To install it with `dotnet tool install` or build it from source, install the .NET 9 SDK, which includes the runtime.

# Run without installation

From the repository root, build and run the tool directly:

    dotnet run --project LottieGen/DotnetTool/LottieGen.csproj -- -Help

# Install as a .NET Core global tool
*The following commands are examples only; adjust the paths and versions as necessary.*

LottieGen is built as a [.NET global tool](https://docs.microsoft.com/en-us/dotnet/core/tools/global-tools).

### Installing

The latest release version can be [installed from NuGet](https://www.nuget.org/packages/LottieGen):

    dotnet tool install -g LottieGen

A specific release version can be installed from NuGet:

    dotnet tool install -g LottieGen --version 7.0.0

CI builds can be installed from Azure DevOps. From the [main branch](https://dev.azure.com/dotnet/WindowsCommunityToolkit/_packaging?_a=package&feed=WindowsCommunityToolkit-MainLatest&package=LottieGen&protocolType=NuGet):

    dotnet tool install -g LottieGen --add-source https://pkgs.dev.azure.com/dotnet/WindowsCommunityToolkit/_packaging/WindowsCommunityToolkit-MainLatest/nuget/v3/index.json --version 7.0.0-build.2

From [PRs](https://dev.azure.com/dotnet/WindowsCommunityToolkit/_packaging?_a=package&feed=WindowsCommunityToolkit-PullRequests&protocolType=NuGet&package=CommunityToolkit.WinUI.LottieGen):

    dotnet tool install -g LottieGen --add-source https://pkgs.dev.azure.com/dotnet/WindowsCommunityToolkit/_packaging/WindowsCommunityToolkit-PullRequests/nuget/v3/index.json --version 7.0.0-build.2

Note that these builds may not be as stable as the official release builds.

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

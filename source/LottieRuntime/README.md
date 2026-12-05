# LottieRuntime

Native C++/WinRT source builders for serialized Lottie animations.

The reader builds a Composition visual tree directly with the caller's
`Compositor`. There is no COM activation layer and no runtime DLL. The consumer
compiles `LottieRuntime.cpp` with exactly one projection definition:

| Composition API | Preprocessor definition |
| --- | --- |
| `Windows.UI.Composition` (WinUI 2/UWP) | `LOTTIE_RUNTIME_WINUI2` |
| `Microsoft.UI.Composition` (WinUI 3/Windows App SDK) | `LOTTIE_RUNTIME_WINUI3` |

The source and header reject builds where neither or both definitions are set.
This keeps the ABI-incompatible projections separate without duplicating the
interpreter.

## Producing buffers

### Getting LottieGen

Use a LottieGen package that includes `-Language flatbuffer` and install the
.NET 10 runtime for LottieGen 9. The commands below use the .NET 10 SDK. Pin the tool's
version in a local manifest at the application or solution root:

```powershell
# Run only if the repository has no tool manifest.
dotnet new tool-manifest
dotnet tool install LottieGen --version VERSION
dotnet tool restore
```

Replace `VERSION` with the selected package version and commit the generated
`dotnet-tools.json` manifest, at the root or under `.config` depending on the SDK.
On other machines and in CI, run `dotnet tool restore` before building. Builds
invoke the installed tool without restoring it.

For an unpublished build from this repository, first pack the tool and install
that version from the local package directory:

```powershell
dotnet pack .\LottieGen\DotnetTool\LottieGen.csproj -o C:\packages
dotnet tool install LottieGen --version VERSION --add-source C:\packages
```

Alternatively, build `LottieGen\DotnetTool\LottieGen.csproj` and set
`LottieGenToolPath` in the consuming project to the resulting `LottieGen.exe`.
This bypasses tool-manifest lookup.

### Running the tool directly

```powershell
dotnet tool run LottieGen -- -InputFile animation.json -Language flatbuffer -WinUIVersion 3.0 -OutputFolder .
```

WinUI 3 generates a single latest-contract translation. For WinUI 2, use
`-WinUIVersion 2.8`. If one translation covers the requested UAP range, this writes
`Animation.lcomp`. If fallbacks are required, LottieGen writes one file per
supported range, for example:

```text
Animation.uap14-plus.lcomp
Animation.uap10-13.lcomp
Animation.uap7-9.lcomp
```

The consumer selects the file matching its Composition API contract. The data is
not tied to either projection: the same variant can be read by the WinUI 2 or
WinUI 3 builder when that projection provides the APIs required by the variant.

### Format compatibility

The reader checks the file's `min_reader_version` independently of its schema
version. Newer readers load older files. Older readers load newer schemas with a
supported minimum reader version and ignore unknown optional fields, losing only
those optional features. A file requiring unsupported interpretation rules is
rejected explicitly. See the [schema versioning rules](../LottieFlatbuffer/README.md#versioning).

### Generating JSON assets during a build

The native package's build targets support a `LottieAnimation` item in
`.vcxproj` and `.csproj` files:

```xml
<ItemGroup>
  <LottieAnimation Include="Animations\Spinner.json" />
  <LottieAnimation Include="Animations\Confirmation.json" />
</ItemGroup>
```

For C++, install `CommunityToolkit.WinUI.Lottie.Native` and select
`LottieRuntimeProjection` as described below. An SDK-style C# project can
reference the same package for its generation targets:

```xml
<ItemGroup>
  <PackageReference Include="CommunityToolkit.WinUI.Lottie.Native"
                    Version="VERSION" PrivateAssets="all" />
  <LottieAnimation Include="Animations\Spinner.json" />
</ItemGroup>
<PropertyGroup>
  <LottieGenWinUIVersion>3.0</LottieGenWinUIVersion>
  <LottieGenStrict>true</LottieGenStrict>
</PropertyGroup>
```

The C# import runs generation without compiling the native reader. To play the
generated file with a managed `AnimatedVisualPlayer`, use
[`LottieVisualSource`](../../Lottie-Windows/README.md) from the matching managed package.

Generation runs before compilation. Intermediate files go under
`$(IntermediateOutputPath)Lottie` (`$(IntDir)Lottie` for C++), and all generated
variants are copied to `$(OutDir)Lottie\Spinner`. For WinUI 3, the example produces
`Lottie\Spinner\Spinner.lcomp`. WinUI 2 can produce several UAP-specific files.
The host loads the appropriate output as described below.

The targets skip unchanged inputs, regenerate when inputs, options, the tool
executable or tool manifest change, and regenerate missing outputs. Clean removes
the tracked generated files. `@(LottieComposition)` exposes generated paths and
their `TargetPath` metadata for additional resource or packaging targets.
The targets copy files; they do not generate C++ resource scripts or embed managed
resources.

| Setting | Default |
| --- | --- |
| `LottieGenWinUIVersion` | `2.8` for native WinUI 2 projects; otherwise `3.0` |
| `LottieGenStrict` | `false`; `true` fails on parsing or translation issues |
| `LottieGenToolPath` | Empty; uses the local tool manifest |
| `LottieGenToolManifest` | Nearest ancestor's `dotnet-tools.json` or `.config\dotnet-tools.json`; `.config` wins at the same level |
| Per-item `OutputName` | JSON filename without its extension |

`OutputName` selects the intermediate and output subfolder; the `.lcomp` filename
comes from the JSON filename. Use distinct values for inputs with the same filename:

```xml
<ItemGroup>
  <LottieAnimation Include="Light\Spinner.json" OutputName="LightSpinner" />
  <LottieAnimation Include="Dark\Spinner.json" OutputName="DarkSpinner" />
</ItemGroup>
```

## Incorporating the reader

### Native NuGet package

Install `CommunityToolkit.WinUI.Lottie.Native` into a C++ project through
Visual Studio's NuGet package manager. Its `build\native` targets add the reader
sources, headers, projection definition, and system libraries to the project.
The host supplies C++/WinRT and the Microsoft.UI.Xaml 2.8 or Windows App SDK
projection headers. Set the projection before the package's `.targets` import:

```xml
<PropertyGroup>
  <LottieRuntimeProjection>WinUI3</LottieRuntimeProjection>
</PropertyGroup>
```

Use `WinUI2` for Windows.UI.Composition hosts. Build code that includes the public
headers as C++20 or later. The packaged implementation files compile as C++20
with precompiled headers disabled. To use only the core reader, set
`LottieRuntimeIncludeVisualSource` to `false` before the import; the default is
`true`.

The package includes FlatBuffers 25.2.10 headers and license. Consuming it requires
no vcpkg restore. `LottieGen` is a separate dotnet-tool package and contains the
generator.

### Source integration

Add `LottieRuntime.cpp` to the native project, define the matching projection
flag, and add `source\LottieRuntime` and the include directory from the vcpkg
`flatbuffers` port to its include paths. The checked-in C++ binding requires
FlatBuffers **25.2.10**. Build as C++20 and link:

```text
d2d1.lib
dxguid.lib
shcore.lib
shlwapi.lib
windowsapp.lib
```

Include `LottieRuntime.h`, create the compositor in the host, and pass it to the
reader:

```cpp
#include <LottieRuntime.h>

auto bytes = ReadFileBytes(L"Animation.lcomp");
auto root = CommunityToolkit::WinUI2::Lottie::LoadComposition(compositor, bytes);
```

The same projection definition must be visible to every file that includes
`LottieRuntime.h`. WinUI 3 builds use the corresponding
`CommunityToolkit::WinUI3::Lottie` namespace. The distinct namespaces allow both
projection-specific objects to be linked into the same binary.

`LoadComposition` returns the root `Visual`. `ProgressPropertySet(root)` returns
the Composition property set containing the `Progress` scalar. For
`AnimatedVisualPlayer`, use `LottieVisualSource` (below) rather than wrapping the
root yourself.

Animations containing loaded image surfaces must be loaded on the XAML UI thread
with the XAML host's compositor (for example, the compositor obtained from
`ElementCompositionPreview::GetElementVisual(element)`). `LoadedImageSurface`
uses XAML's image pipeline; initializing only a dispatcher queue or supplying an
unrelated `Compositor` is not sufficient for these assets.

### Loading metadata and live theme properties

```cpp
namespace Lottie = CommunityToolkit::WinUI2::Lottie;
auto animation = Lottie::LoadCompositionWithMetadata(compositor, bytes);
auto root = animation.Root;                  // Visual
auto duration = animation.Duration;          // Windows::Foundation::TimeSpan
auto size = animation.Size;                  // Windows::Foundation::Numerics::float2
auto framesPerSecond = animation.FramesPerSecond; // float
auto progress = Lottie::ProgressPropertySet(root);
for (auto const& marker : animation.Markers)
{
    // marker.Name is hstring; Progress and DurationProgress are floats.
    RegisterMarker(marker.Name, marker.Progress, marker.DurationProgress);
}
if (animation.ThemeProperties)
{
    // Use the actual serialized property name and Composition storage type.
    animation.ThemeProperties.InsertVector4(L"Foreground", foregroundVector);
}
```

`LoadedComposition` owns its metadata and retains the Composition objects; the
input buffer may be released after loading. `Duration.count()` is the serialized
duration in **100ns ticks**, not milliseconds. `Size` and `FramesPerSecond` are
the serialized source dimensions and frame rate, not inferred from the visual
tree. Serialized zero values are preserved, including buffers produced without
source timing metadata.

`Markers` is a `std::vector<CompositionMarker>` with `Name`, `Progress`, and
`DurationProgress`. Both numeric values are fractions of the entire animation's
duration, not frame numbers or seconds. Names, order, duplicates, and finite
out-of-playback-range markers are preserved, matching the serializer's unfiltered
source markers. A host projecting markers to `IMapView<hstring, double>` must
choose its own duplicate-name and out-of-range policy. The runtime does not
invent separate start/end marker names, clamp markers, or nudge frame positions.

`ThemeProperties` is nullable. When present it is the **same standalone
CompositionPropertySet** used by expressions in the loaded graph, not the root's
progress property set and not a new set populated from metadata defaults.
Updating an existing property therefore targets the loaded animation. Color
bindings may be stored as `Vector4`; use the names/types generated for the asset.
Theme lifetime follows the returned Composition objects.

### Observing and reusing loaded images

`LoadedComposition.ImageSurfaces` is a
`std::vector<CompositionImageSurface>`. Each descriptor contains `Index`
(`uint32_t`, the serialized surface-table index) and `Surface`
(`ICompositionSurface`). These are the **actual cached `LoadedImageSurface`
objects used by the returned graph**, not new image loads. Descriptors are in
serialized index order; visual surfaces and unrealized images are excluded.
The runtime header does not add a XAML dependency for this field.

A WinUI 2 host can include `<winrt/Windows.UI.Xaml.Media.h>`, cast a descriptor's
`Surface` to `winrt::Windows::UI::Xaml::Media::LoadedImageSurface`, and subscribe
to its `LoadCompleted` event. A WinUI 3 host uses the matching
`Microsoft.UI.Xaml.Media` projection. Image completion, asynchronous-loading
policy, notifications, retry/fallback, and event revocation belong to the host.
The runtime starts image loading but does not wait for decoding or substitute
a static visual. A host waiting for images should retain the first
`LoadedComposition` and attach its already-created root once ready.

To create another tree without restarting those image loads:

```cpp
auto another = Lottie::LoadCompositionWithMetadata(
    compositor, bytes, animation.ImageSurfaces);
```

This additive three-argument overload seeds the new interpreter's image cache.
The original two-argument overload and `LoadComposition` remain available.
Only reuse descriptors from the **same serialized buffer and XAML host
compositor**; indices do not identify images across different files or UAP
variants. Null objects, duplicate/out-of-range indices, nonimage surface indices,
and objects that are not the selected projection's `LoadedImageSurface` are
rejected with `winrt::hresult_invalid_argument`. Images without a supplied
descriptor are loaded normally.

### Stopping and restarting animations

Loading starts every animation, paused and driven by `Progress`. A host that
implements `IAnimatedVisual2` (for `AnimatedVisualPlayer`'s
`AnimationOptimization="Resources"`) can release and recreate them:

```cpp
void DestroyAnimations() { Lottie::StopAnimations(animation); }
void CreateAnimations() { Lottie::StartAnimations(animation); }
```

`StopAnimations` stops every keyframe animation the load started; expression
bindings, including those to `Progress` and `ThemeProperties`, stay live.
`StartAnimations` restarts them on the same controllers, restoring each implicit
controller's pause state, comment and controller animations, so playback
resumes from the current `Progress`. Both calls are idempotent and no-ops on a
default `LoadedComposition`.

`CanRestartAnimations(animation)` returns false when the graph cannot be
restarted faithfully, for example when another object references an implicit
controller that a restart would replace. Both calls are then no-ops and the
animations stay running, so a host can keep advertising `IAnimatedVisual2`.
Restart state is shared by copies of the same `LoadedComposition`.

### Hosting in AnimatedVisualPlayer

`LottieVisualSource.cpp` and `LottieVisualSource.h` adapt a buffer to
`Microsoft.UI.Xaml.Controls.IAnimatedVisualSource2`, replacing per-animation
LottieGen classes. Compile `LottieVisualSource.cpp` alongside `LottieRuntime.cpp`
with the same projection flag; it also needs the C++/WinRT projection of
Microsoft.UI.Xaml 2.8 (WinUI 2) or the Windows App SDK (WinUI 3).

```cpp
#include <LottieVisualSource.h>

namespace Lottie = CommunityToolkit::WinUI2::Lottie;

// One RCDATA resource per UAP variant; the highest available contract wins.
static constexpr Lottie::EmbeddedCompositionVariant variants[]{
    { 15, L"SPINNER_UAP15" },
    { 7, L"SPINNER_UAP7" },
};

static int anchor;
auto bytes = Lottie::LoadEmbeddedComposition(&anchor, variants);
player.Source(Lottie::CreateAnimatedVisualSource(bytes));
```

`CreateAnimatedVisualSource` does not copy the buffer, so pass one that outlives
the source, such as an embedded resource. The source:

- exposes the metadata's duration, frame rate, size and markers;
- forwards `SetColorProperty` to every live and future visual, ignoring names
  that are not bound properties. `IAnimatedVisualSource2` has no scalar setter,
  so use the free function `SetScalarProperty(source, name, value)` for scalars;
- creates visuals that implement `IAnimatedVisual2`, so
  `AnimationOptimization="Resources"` stops their animations while idle, and
  `IClosable`;
- for animations with images, also implements `IDynamicAnimatedVisualSource`
  and `INotifyPropertyChanged`.

`AnimatedVisualSourceOptions` reproduces the behaviour of each LottieGen
version's generated code:

| Option | Default | Effect |
|---|---|---|
| `Markers` | `MarkerPolicy::FirstWins` | `FirstWins` keeps the first marker of each name; `Unique` sanitizes names and suffixes duplicates with `_<n>`. |
| `IncludeFinalFrameMarkers` | `true` | Whether a marker on the final frame is kept. |
| `ReportLoadErrors` | `false` | Return null and report the message through `diagnostics` instead of throwing. |
| `AsynchronousImageLoading` | `false` | Return null until every image has loaded, then raise `AnimatedVisualInvalidated`. |

`LoadCompositionWithMetadata` requires a metadata table and rejects negative
duration/dimensions/frame rate/marker duration, nonfinite numeric metadata,
invalid string/property-set indices and a theme index that refers to an owned
property set. Missing markers mean an empty vector; the theme sentinel means
`nullptr`. These are explicit format conventions, not exception fallbacks.
`LoadComposition` retains its original Visual-only contract and can still load
buffers without metadata.

## Validation and safety

The reader verifies the FlatBuffer identifier and structure, range-checks every
node index, rejects unsupported schema versions and unavailable WinUI 2 API contracts,
detects geometry and visual-child cycles, and limits recursive visual, shape,
geometry, brush, and object-reference traversal to 128 levels.
Malformed input throws `winrt::hresult_invalid_argument`; unsupported content
throws `winrt::hresult_not_implemented`.

## Validation tool

`LottieRuntimeTool.vcxproj` builds `LottieRuntime.exe`, a WinUI 2 validation and
inspection harness that compiles the reader directly.

MSBuild restores the `flatbuffers` port from the root `vcpkg.json` before native
compilation. The manifest pins the registry baseline and FlatBuffers version.
Headers, tools, and the upstream license are restored under `vcpkg_installed`;
the repository does not carry a copy of the FlatBuffers headers.

The build selects vcpkg in this order: `FlatBuffersVcpkgRoot`, `VcpkgRoot`,
`VCPKG_ROOT`, Visual Studio's bundled `VC\vcpkg`, then a repo-local `.vcpkg`
checkout. If none is installed, the first native build fetches and bootstraps
the repo-local copy at the manifest's baseline. Git, PowerShell, the MSVC C++
tools, and network access are required for that first restore. Subsequent
builds reuse installed packages and vcpkg's binary cache.

The restore runs vcpkg explicitly; `vcpkg integrate install` is unnecessary.
User-wide vcpkg auto-linking is disabled for this header-only consumer. Managed
builds and packing `LottieGen` do not restore vcpkg dependencies. Packing the
native package restores the port to include the native headers and license.
IDE design-time builds skip restore.

Defaults are `x64-windows` for x64 and `arm64-windows` for ARM64, with native-host
`flatc` installed through the port's host dependency. Override
`FlatBuffersVcpkgTriplet`, `FlatBuffersVcpkgHostTriplet`, or
`FlatBuffersVcpkgInstalledDir` when using a different layout.

An explicit `/p:FlatBuffersIncludeDirectory=C:\deps\flatbuffers\include`
skips vcpkg discovery and restore. That directory must contain FlatBuffers
25.2.10 headers; the generated binding checks the version at compile time.
An explicitly selected vcpkg root without `vcpkg.exe` is an error.

### Packing the native reader

```powershell
dotnet pack .\LottieRuntime\LottieRuntime.csproj -c Release
```

The package uses the repository's version and writes to `bin\nupkg`. It is also
packed by the solution build. With custom headers, provide
`/p:FlatBuffersIncludeDirectory=C:\deps\flatbuffers\include` and
`/p:FlatBuffersLicenseFile=C:\deps\flatbuffers\LICENSE.txt`.

The package-consumer smoke test compiles through the extracted package's targets
and uses its headers and sources. Build LottieGen, then extract the native
`.nupkg` into `C:\packages\lottie-native`. From a Visual Studio Developer Command
Prompt at the repository root:

```cmd
msbuild tests\LottieRuntime.Tests\PackageTests.vcxproj /p:Platform=x64 /p:LottieRuntimeProjection=WinUI2 /p:LottieRuntimePackageRoot=C:\packages\lottie-native /p:ProjectionHeaders=C:\headers\mux /p:LottieGenToolPath="%CD%\LottieGen\DotnetTool\bin\net10.0\LottieGen.exe"
tests\LottieRuntime.Tests\bin\PackageTests\WinUI2\PackageTests.exe
```

`ProjectionHeaders` contains the host's generated `winrt\Microsoft.UI.Xaml.*.h`
headers. To test the core reader independently of the visual-source adapter,
append `/p:LottieRuntimeIncludeVisualSource=false`.

### WinUI 3 compile/link test

`WinUI3PackageTests.vcxproj` compiles and links the packaged reader and
`LottieVisualSource.cpp` as C++20 with `/W4 /WX`. It stays outside the main
solution. Its dependency manifest pins the same Windows App SDK and WebView2
versions as the managed WinUI 3 project.

After extracting the native package into `C:\packages\lottie-native`, run from
an x64 Visual Studio Developer Command Prompt at the repository root:

```cmd
dotnet restore tests\LottieRuntime.Tests\WinUI3Dependencies.csproj -p:BaseIntermediateOutputPath=bin\WinUI3Dependencies\obj\ -p:RestorePackagesPath="%CD%\tests\LottieRuntime.Tests\bin\WinUI3Packages"
"%WindowsSdkDir%bin\%WindowsSDKVersion%x64\cppwinrt.exe" -base -in sdk+ -in tests\LottieRuntime.Tests\bin\WinUI3Packages\microsoft.windowsappsdk\1.6.241114003\lib\uap10.0 -in tests\LottieRuntime.Tests\bin\WinUI3Packages\microsoft.windowsappsdk\1.6.241114003\lib\uap10.0.18362 -in tests\LottieRuntime.Tests\bin\WinUI3Packages\microsoft.web.webview2\1.0.3240.44\lib\Microsoft.Web.WebView2.Core.winmd -out tests\LottieRuntime.Tests\bin\winui3-projection
msbuild tests\LottieRuntime.Tests\WinUI3PackageTests.vcxproj /m:1 /p:Platform=x64 /p:Configuration=Debug /p:LottieRuntimePackageRoot=C:\packages\lottie-native /p:ProjectionHeaders="%CD%\tests\LottieRuntime.Tests\bin\winui3-projection"
```

The test verifies compilation and linking. Execution and rendering require a
Windows App SDK host with runtime/bootstrap initialization.

### JSON build regression tests

The SDK-style consumer tests the package's C# auto-import, generation for two
JSON inputs, incremental builds, missing-output recovery, UAP fallback changes,
failed generation, and clean. Pack the native package and LottieGen, then run
from the repository root with the native package's version:

```powershell
dotnet restore .\tests\LottieRuntime.Tests\JsonBuildTests.csproj -p:LottieNativePackageVersion=VERSION -p:RestoreAdditionalProjectSources=C:\packages
.\tests\LottieRuntime.Tests\RunJsonBuildTests.ps1 -LottieNativePackageVersion VERSION -LottieGenToolPath .\LottieGen\DotnetTool\bin\net10.0\LottieGen.exe
```

`C:\packages` contains the packed native package. The runner uses restored
dependencies and leaves the consumer built with WinUI 3 output.

### Package layout and private FlatBuffers versions

`CommunityToolkit.WinUI.Lottie.Native` contains `schema\lottie_comp.fbs`, the native
`.cpp` files under `src`, and all headers under `inc\lottiecomp`:
`LottieRuntime.h`, `LottieVisualSource.h`, `Generated\lottie_comp_generated.h`,
and `flatbuffers\*.h`. The port's upstream license is included as
`licenses\flatbuffers.LICENSE.txt`. Its
`build\native\CommunityToolkit.WinUI.Lottie.Native.targets` supplies the include
path and source files.

To use a private FlatBuffers version, regenerate the binding with that version's
`flatc.exe` and compile against its matching headers. From the extracted package
root:

```powershell
& C:\deps\flatbuffers\flatc.exe --cpp --scoped-enums -o .\inc\lottiecomp\Generated .\schema\lottie_comp.fbs
```

Put the private FlatBuffers include directory before `inc\lottiecomp` in the
compiler's include search order, or replace `inc\lottiecomp\flatbuffers` with
that version's headers. The generated binding's version assertion remains in
force. Keep the schema and generator options unchanged to preserve the format.

```powershell
& "C:\Program Files\Microsoft Visual Studio\18\Professional\Common7\Tools\Launch-VsDevShell.ps1" -SkipAutomaticLocation
msbuild .\source\LottieRuntime\LottieRuntimeTool.vcxproj /p:Platform=x64 /p:Configuration=Release
```

The executable is written to:

```text
source\LottieRuntime\x64\Release\LottieRuntime.exe
```

It validates a buffer by default, prints the interpreted Composition hierarchy
with `--dump`, or displays and animates it with `--show`:

```powershell
.\source\LottieRuntime\x64\Release\LottieRuntime.exe Animation.lcomp
.\source\LottieRuntime\x64\Release\LottieRuntime.exe Animation.lcomp --dump
.\source\LottieRuntime\x64\Release\LottieRuntime.exe Animation.lcomp --show
```

### Focused native metadata tests

`tests\LottieRuntime.Tests\MetadataTests.cpp` exercises the native API, malformed
metadata, buffer verification, the legacy no-metadata contract, and theme-cache
identity, including a child's expression referencing its not-yet-initialized
parent's owned properties, image/brush cache identity, image reuse across new
trees, and invalid image-cache descriptors. It uses the existing generated schema
and vcpkg's FlatBuffers headers, without an additional test framework. The harness initializes XAML
on its dispatcher thread and uses its host visual's compositor to exercise image
assets through `LoadedImageSurface`; its manifest declares the Windows version
required for desktop XAML hosting.
From an x64 Visual Studio Developer Command Prompt at the repository root:

```cmd
msbuild source\LottieRuntime\LottieRuntimeTool.vcxproj /t:RestoreFlatBuffers /p:Platform=x64
mkdir tests\LottieRuntime.Tests\bin
cl /nologo /std:c++20 /EHsc /W4 /WX /DWIN32_LEAN_AND_MEAN /DNOMINMAX /DLOTTIE_RUNTIME_WINUI2 /Ivcpkg_installed\x64-windows\include tests\LottieRuntime.Tests\MetadataTests.cpp /Fotests\LottieRuntime.Tests\bin\MetadataTests.obj /Fetests\LottieRuntime.Tests\bin\MetadataTests.exe /link /MANIFEST:EMBED /MANIFESTINPUT:tests\LottieRuntime.Tests\MetadataTests.manifest CoreMessaging.lib d2d1.lib dxguid.lib ole32.lib shcore.lib shlwapi.lib windowsapp.lib
tests\LottieRuntime.Tests\bin\MetadataTests.exe
```

Pass optional `.lcomp` paths to also load real generator output and print its
dimensions, duration, frame rate, marker count, and realized image count. For
image-bearing files the runner also creates another tree with the returned image
descriptors and asserts that every image object is reused rather than reloaded.
Prefix the paths with `--legacy` to exercise the Visual-only `LoadComposition`
path instead, separating graph-realization failures from metadata validation.

### Visual source tests

`tests\LottieRuntime.Tests\VisualSourceTests.cpp` exercises `LottieVisualSource`
on each `.lcomp` path passed to it, checking:

- duration, markers and image detection;
- that `IAnimatedVisual2` stops and restarts animations;
- that bound theme colors and scalars reach live and later visuals, and unbound
  names are ignored;
- that `Close` releases the visual;
- for image assets, that another compositor throws by default and is reported
  through `diagnostics` with `ReportLoadErrors`.

It includes `LottieVisualSource.cpp` directly so it can read each visual's theme
properties.

It needs a C++/WinRT projection that includes Microsoft.UI.Xaml 2.8. Generate it
with cppwinrt from the `Microsoft.UI.Xaml` 2.8 and `Microsoft.Web.WebView2`
NuGet packages (substitute their local paths):

```cmd
msbuild source\LottieRuntime\LottieRuntimeTool.vcxproj /t:RestoreFlatBuffers /p:Platform=x64
cppwinrt.exe -base -in sdk+ -in <Microsoft.UI.Xaml>\lib\uap10.0\Microsoft.UI.Xaml.winmd -in <Microsoft.Web.WebView2>\lib\Microsoft.Web.WebView2.Core.winmd -out tests\LottieRuntime.Tests\bin\mux
mkdir tests\LottieRuntime.Tests\bin\vst
cl /nologo /std:c++20 /EHsc /W4 /WX /bigobj /DWIN32_LEAN_AND_MEAN /DNOMINMAX /DLOTTIE_RUNTIME_WINUI2 /Itests\LottieRuntime.Tests\bin\mux /Ivcpkg_installed\x64-windows\include /Isource\LottieRuntime tests\LottieRuntime.Tests\VisualSourceTests.cpp source\LottieRuntime\LottieRuntime.cpp /Fotests\LottieRuntime.Tests\bin\vst\ /Fetests\LottieRuntime.Tests\bin\VisualSourceTests.exe /link /MANIFEST:EMBED /MANIFESTINPUT:tests\LottieRuntime.Tests\MetadataTests.manifest CoreMessaging.lib d2d1.lib dxguid.lib ole32.lib shcore.lib shlwapi.lib windowsapp.lib
tests\LottieRuntime.Tests\bin\VisualSourceTests.exe Animation.lcomp
```

### Blur regression corpus

After building LottieGen and both native harnesses above, run:

```powershell
.\tests\LottieRuntime.Tests\RunBlurTests.ps1 -LottieGen .\LottieGen\DotnetTool\bin\net10.0\LottieGen.exe
```

The runner translates the checked-in
[`MinimalBlur.json`](../../tests/Assets/README.md) fixture and loads every generated
UAP variant through both harnesses. The metadata harness requires a serialized
Gaussian blur in variants targeting UAP 8 or later and requires at least one
blur-bearing variant. Effect realization exercises all Direct2D blur properties.

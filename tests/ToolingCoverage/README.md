# Packaged tooling coverage

Use `..\Coverage\Run.ps1 -Group Tooling` for the integrated gate. This runner
consumes the installed candidate CLI and the exact version of the MSBuild,
native, and WinUI managed packages from the caller's NuGet configuration.
It does not build the product or install global tools.

| Check | What must pass |
| --- | --- |
| Packaged MSBuild task | Full-framework MSBuild, JSON and multi-animation `.lottie` outputs in four languages, UAP variants, and task reuse after success and failure. |
| Native package build targets | The SDK-style JSON consumer checks unchanged builds, missing-output recovery, changed options, failed generation, clean and rebuild. |
| Native consumers | Compile, link and execute x64 WinUI 2 and WinUI 3 console consumers using the package's sources and real C++/WinRT projections. Each calls the reader with invalid input and requires the expected exception. The WinUI 2 build also copies all three blur variants. This is not a playback test. |
| CLI formats | Generate binary, DGML, YAML and stats for LightBulb. |
| Generated source consumers | Build WinUI 3 C# with the candidate Win2D copy target (platform-only, no RID); compile generated C++/WinRT source, header and IDL into a static library using MIDLRT, C++/WinRT and MSVC. No source rewrites or mock WinRT interfaces. |

PR and Release compile MinimalBlur and LightBulb. Nightly additionally compiles
every JSON in the staged `-JsonCorpus` directory (at least the pinned 62), or
every `Lottie.json` under `-CorpusRoot` when run directly. `WorkDir\results`
contains `tooling-inputs.txt`, `tooling.log`, and, only after all checks pass,
`tooling-passed.json`. Scratch projects and generated code stay under
`WorkDir\tc`. Always use a new, short work path.

Requires PowerShell 7 x64, .NET 10 SDK, Visual Studio 2026 MSBuild and x64 C++
tools, a Windows SDK containing `cppwinrt.exe` and `midlrt.exe` (tested with
10.0.26100.0), and access to the configured NuGet sources. No signing identity,
vcpkg integration, application deployment, or interactive desktop is needed.

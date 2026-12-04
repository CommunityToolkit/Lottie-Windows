// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#nullable enable

using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Runtime;
using System.Text.Json;
using Google.FlatBuffers;
using Xunit;
using Fb = CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer.Schema;

namespace CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer.Tests
{
    public class GeneratorRegressionTests
    {
        [Theory]
        [InlineData("stats")]
        [InlineData("dgml")]
        [InlineData("flatbuffer")]
        public void WinUI3OutputsUseTheLatestContract(string language)
        {
            WithOutputFolder(outputFolder =>
            {
                var exitCode = RunGenerator(
                    "-InputFile", Corpus.GetFilePath("LightBulb.json"),
                    "-WinUIVersion", "3.0", "-Language", language,
                    "-Strict", "-OutputFolder", outputFolder);

                Assert.Equal(0, exitCode);
                Assert.False(File.Exists(Path.Combine(outputFolder, "Errors.tsv")));
                Assert.NotEmpty(Directory.GetFiles(outputFolder));
                if (language == "flatbuffer")
                {
                    Assert.Single(Directory.GetFiles(outputFolder, "*.lcomp"));
                }
            });
        }

        [Fact]
        public void WinUI2StillGeneratesFallbackVariants()
        {
            WithOutputFolder(outputFolder =>
            {
                var exitCode = RunGenerator(
                    "-InputFile", Corpus.GetFilePath("LightBulb.json"),
                    "-WinUIVersion", "2.8", "-Language", "flatbuffer",
                    "-OutputFolder", outputFolder);

                Assert.Equal(0, exitCode);
                var versions = Directory.GetFiles(outputFolder, "*.lcomp")
                    .Select(file => Fb.LottieComposition.GetRootAsLottieComposition(
                        new ByteBuffer(File.ReadAllBytes(file))).RequiredUapVersion)
                    .ToArray();
                Assert.True(versions.Length > 1, "WinUI 2 lost its fallback variants.");
                Assert.True(versions.Min() < versions.Max(), "Fallback variants require the same contract.");
            });
        }

        [Fact]
        public void BlurFixturePreservesBothBlurAmounts()
        {
            var bytes = Corpus.Translate("MinimalBlur.json").Serialize();
            var composition = Fb.LottieComposition.GetRootAsLottieComposition(new ByteBuffer(bytes));
            var blurAmounts = Enumerable.Range(0, composition.EffectsLength)
                .Select(index => composition.Effects(index))
                .OfType<Fb.Effect>()
                .Where(effect => effect.Kind == Fb.EffectKind.GaussianBlur)
                .Select(effect => effect.BlurAmount)
                .OrderBy(amount => amount)
                .ToArray();

            Assert.Equal(new[] { (float)(10 / 3.33), (float)(20 / 3.33) }, blurAmounts);
        }

        [Fact]
        public void ArchiveEntriesMatchSeparateSingleAnimationArchives()
        {
            WithOutputFolder(folder =>
            {
                var bulb = (Id: "light.on", Fixture: "LightBulb.json");
                var blur = (Id: "blur", Fixture: "MinimalBlur.json");
                var combined = Path.Combine(folder, "combined");
                var separate = Path.Combine(folder, "separate");
                Generate(CreateArchive(folder, "Motion.Set", bulb, blur), combined);
                Generate(CreateArchive(folder, "Motion_Set_light_on", bulb), separate);
                Generate(CreateArchive(folder, "Motion_Set_blur", blur), separate);

                var filenames = OutputNames(separate);
                Assert.Contains("Motion_Set_light_on.cs", filenames);
                Assert.Contains("Motion_Set_blur.cs", filenames);
                Assert.NotEmpty(Directory.GetFiles(separate, "Motion_Set_light_on*.lcomp"));
                Assert.NotEmpty(Directory.GetFiles(separate, "Motion_Set_blur*.lcomp"));
                Assert.Equal(filenames, OutputNames(combined));
                foreach (var name in filenames)
                {
                    var expected = Path.Combine(separate, name);
                    var actual = Path.Combine(combined, name);
                    if (Path.GetExtension(name) == ".cs")
                    {
                        // The generator banner identifies the input archive, which differs between these runs.
                        Assert.Equal(SourceWithoutBanner(expected), SourceWithoutBanner(actual));
                    }
                    else
                    {
                        Assert.Equal(File.ReadAllBytes(expected), File.ReadAllBytes(actual));
                    }
                }
            });

            static void Generate(string input, string output) =>
                Assert.Equal(0, RunGenerator("-InputFile", input, "-Language", "cs", "-Language", "flatbuffer",
                    "-WinUIVersion", "2.8", "-OutputFolder", output));

            static string[] OutputNames(string folder) =>
                new DirectoryInfo(folder).GetFiles().Select(file => file.Name).Order(StringComparer.Ordinal).ToArray();

            static string[] SourceWithoutBanner(string path) =>
                File.ReadLines(path).SkipWhile(line => line.StartsWith("//", StringComparison.Ordinal)).ToArray();
        }

        [Theory]
        [InlineData("light-on", "light.on")]
        [InlineData("On", "on")]
        public void CollidingArchiveNamesFailBeforeWritingOutputs(string first, string second)
        {
            WithOutputFolder(folder =>
            {
                var archive = CreateArchive(folder, "Motion", (first, "LightBulb.json"), (second, "MinimalBlur.json"));
                var output = Directory.CreateDirectory(Path.Combine(folder, "out"));
                Assert.NotEqual(0, RunGenerator("-InputFile", archive, "-Language", "flatbuffer", "-OutputFolder", output.FullName));
                Assert.Empty(output.GetFiles());
            });
        }

        static string CreateArchive(string folder, string name, params (string Id, string Fixture)[] animations)
        {
            var path = Path.Combine(folder, $"{name}.lottie");
            using var archive = ZipFile.Open(path, ZipArchiveMode.Create);
            using (var stream = archive.CreateEntry("manifest.json").Open())
            {
                JsonSerializer.Serialize(stream, new
                {
                    version = "1.0",
                    generator = "LottieGen.Tests",
                    animations = animations.Select(animation => new { id = animation.Id }),
                });
            }

            foreach (var (id, fixture) in animations)
            {
                archive.CreateEntryFromFile(Corpus.GetFilePath(fixture), $"animations/{id}.json");
            }

            return path;
        }

        static int RunGenerator(params string[] arguments)
        {
            var entryPoint = Assembly.Load("LottieGen").EntryPoint
                ?? throw new InvalidOperationException("LottieGen has no entry point.");
            var latencyMode = GCSettings.LatencyMode;
            try
            {
                return Assert.IsType<int>(entryPoint.Invoke(null, new object[] { arguments }));
            }
            finally
            {
                GCSettings.LatencyMode = latencyMode;
            }
        }

        static void WithOutputFolder(Action<string> test)
        {
            var folder = Path.Combine(Path.GetTempPath(), $"LottieGen.Tests-{Guid.NewGuid():N}");
            Directory.CreateDirectory(folder);
            try
            {
                test(folder);
            }
            finally
            {
                Directory.Delete(folder, recursive: true);
            }
        }
    }
}

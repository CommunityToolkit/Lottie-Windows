// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#nullable enable

using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime;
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

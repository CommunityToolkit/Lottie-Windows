// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

using System;
using System.Linq;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading.Tasks;
using CommunityToolkit.WinUI.Lottie;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel;
using Windows.ApplicationModel.Activation;
using Windows.Foundation.Metadata;
using Windows.Storage;
using Windows.System.Profile;
using Windows.UI;
using Windows.UI.Xaml;
using Windows.UI.Xaml.Controls;
using Windows.UI.Xaml.Media;
using Windows.UI.Xaml.Media.Imaging;

namespace Playback
{
    sealed partial class App : Application
    {
        StorageFile trace;
        AnimatedVisualPlayer player;
        Grid canvas;

        public App() => InitializeComponent();

        protected override async void OnLaunched(LaunchActivatedEventArgs args)
        {
            var local = ApplicationData.Current.LocalFolder;
            trace = await local.CreateFileAsync("playback.log", CreationCollisionOption.ReplaceExisting);
            try
            {
                player = (AnimatedVisualPlayer)((DataTemplate)Resources["Player"]).LoadContent();
                canvas = new Grid { Width = 256, Height = 256, Background = new SolidColorBrush(Colors.White) };
                canvas.Children.Add(player);
                Window.Current.Content = new Grid { Children = { canvas } };
                Window.Current.Activate();

                int device = 1;
                while (ApiInformation.IsApiContractPresent("Windows.Foundation.UniversalApiContract", (ushort)(device + 1)))
                {
                    device++;
                }

                await Log($"Package={Package.Current.Id.FullName} OS={AnalyticsInfo.VersionInfo.DeviceFamilyVersion} actualUap={device}");
                string variant = SelectVariant(device);
                await Log("Device-selected fixture: " + variant);
                foreach (var method in new[] { "file", "uri", "stream" })
                {
                    await Exercise("LightBulb.json", method);
                    await Exercise(variant, method);
                }

                foreach (var ceiling in new[] { 14, 10 })
                {
                    if (device > ceiling)
                    {
                        string lower = SelectVariant(ceiling);
                        Require(lower != variant, "Lower contract must select a different fixture.");
                        await Log($"Consumer selection at simulated UAP {ceiling} (not an old OS): {lower}");
                        await Exercise(lower, "file");
                    }
                }

                // On an old OS the higher, unmodified generator output itself is incompatible.
                // On current Windows only the required-contract field of a fixture copy is raised.
                string rejected = device < 15 ? "LightBulb.uap15-15.lcomp" : "Future.lcomp";
                int required = device < 15 ? 15 : ushort.MaxValue;
                await Log($"Checking runtime rejection: {rejected} (required {required}, actual {device})");
                try
                {
                    await new LottieVisualSource().SetSourceAsync(FixtureUri(rejected));
                    throw new InvalidOperationException("Accepted an incompatible fixture.");
                }
                catch (ArgumentException ex) when (ex.Message.Contains($"requires UAP contract {required}; the player supports {device}"))
                {
                    await Log("Rejected: " + ex.Message);
                }

                var fixtures = await Package.Current.InstalledLocation.GetFolderAsync("Fixtures");
                if (await fixtures.TryGetItemAsync("LT_RectJump.json") != null)
                {
                    await Exercise("LT_RectJump.json", "stream");
                }

                await Finish(local, "PASS");
            }
            catch (Exception ex)
            {
                await Log(ex.ToString());
                await Finish(local, "FAIL");
            }

            Exit();
        }

        static string SelectVariant(int cap)
        {
            Require(cap >= 7, "This sample requires at least UAP 7.");
            return cap >= 15 ? "LightBulb.uap15-15.lcomp" : cap >= 11 ? "LightBulb.uap11-14.lcomp" : "LightBulb.uap7-10.lcomp";
        }

        static Uri FixtureUri(string name) => new Uri("ms-appx:///Fixtures/" + name);

        Task Log(string message) => FileIO.AppendTextAsync(trace, $"{DateTimeOffset.UtcNow:O} {message}{Environment.NewLine}").AsTask();

        static async Task Finish(StorageFolder local, string result)
        {
            var file = await local.CreateFileAsync("status.tmp");
            await FileIO.WriteTextAsync(file, result);
            await file.RenameAsync("status.txt");
        }

        async Task Exercise(string name, string method)
        {
            await Log($"Loading {name} via {method}");
            player.Source = null;
            var source = new LottieVisualSource();
            var uri = FixtureUri(name);
            if (method == "uri")
            {
                await source.SetSourceAsync(uri);
            }
            else
            {
                var file = await StorageFile.GetFileFromApplicationUriAsync(uri);
                if (method == "file")
                {
                    await source.SetSourceAsync(file);
                }
                else
                {
                    using (var stream = await file.OpenSequentialReadAsync())
                    {
                        await source.SetSourceAsync(stream);
                    }
                }
            }

            player.Source = source;
            for (int i = 0; i < 100 && !player.IsAnimatedVisualLoaded; i++)
            {
                await Task.Delay(50);
            }

            Require(player.IsAnimatedVisualLoaded && player.Duration.TotalSeconds > 0, "Player did not load a non-empty animation.");
            await Log("Loaded; checking rendered seek positions.");
            player.SetProgress(0.10);
            var first = await Pixels();
            player.SetProgress(0.90);
            var last = await Pixels();
            Require(!first.SequenceEqual(last), "Seeking produced identical rendered frames.");
            player.SetProgress(0.10);
            var replayStart = await Pixels();
            Require(first.SequenceEqual(replayStart), "Seeking back did not restore the start frame.");

            await Log("Seek frames matched; starting playback and GC.");
            player.PlaybackRate = player.Duration.TotalSeconds * 0.8 / 2.0;
            var play = player.PlayAsync(0.10, 0.90, false).AsTask();
            await Task.Delay(150);
            Require(player.IsPlaying && !play.IsCompleted, "Playback never started.");
            await Task.Run(() =>
            {
                GC.Collect();
                GC.WaitForPendingFinalizers();
                GC.Collect();
            });
            await Log("Collection completed; waiting for playback end frame.");
            Require(await Task.WhenAny(play, Task.Delay(10000)) == play, "PlayAsync timed out after GC.");
            await play;
            var played = await Pixels();
            Require(last.SequenceEqual(played), "Playback did not reach the expected rendered end frame after GC.");
            await Log($"Passed {name} via {method}: duration={player.Duration.TotalSeconds:F3}s, seek + playback through GC");
        }

        async Task<byte[]> Pixels()
        {
            await Task.Delay(250);
            var bitmap = new RenderTargetBitmap();
            await bitmap.RenderAsync(canvas, 256, 256);
            var pixels = (await bitmap.GetPixelsAsync()).ToArray();
            Require(pixels.Length == 256 * 256 * 4, "Unexpected rendered dimensions.");
            return pixels;
        }

        static void Require(bool condition, string message)
        {
            if (!condition)
            {
                throw new InvalidOperationException(message);
            }
        }
    }
}

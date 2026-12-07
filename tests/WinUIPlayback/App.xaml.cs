// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading.Tasks;
using CommunityToolkit.WinUI.Lottie;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics;

namespace Playback;

internal sealed record Spec(string Name, string Kind, string[] Paths, string Folder, double Threshold, double AverageThreshold);
internal sealed record Settings(Spec[] Cases, string Results, string Platform);

public partial class App : Application
{
    readonly Settings settings = System.Text.Json.JsonSerializer.Deserialize<Settings>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "run.json")))!;
    Grid surface = null!;
    AnimatedVisualPlayer player = null!;
    Window window = null!;

    public App() => InitializeComponent();

    protected override async void OnLaunched(LaunchActivatedEventArgs args)
    {
        int failures = 0;
        try
        {
            Directory.SetCurrentDirectory(AppContext.BaseDirectory);
            Directory.CreateDirectory(settings.Results);
            File.Delete(Path.Combine(settings.Results, "passed"));
            Log($"Starting {RuntimeInformation.ProcessArchitecture} Windows App SDK self-contained host.");
            if (!Environment.UserInteractive || Process.GetCurrentProcess().SessionId == 0)
                throw new Exception("Interactive Windows desktop required; cannot test playback in a service session.");
            if (!settings.Platform.Equals(RuntimeInformation.ProcessArchitecture.ToString(), StringComparison.OrdinalIgnoreCase))
                throw new Exception($"Expected {settings.Platform} host; running {RuntimeInformation.ProcessArchitecture}.");
            // Instantiate native Win2D, not just its projection.
            using var device = new Microsoft.Graphics.Canvas.CanvasDevice();
            surface = new Grid { Background = new SolidColorBrush(Colors.White) };
            player = new AnimatedVisualPlayer { AutoPlay = false, Stretch = Stretch.Uniform };
            surface.Children.Add(player);
            window = new Window { Title = "Lottie package playback", Content = surface };
            window.Activate();
            await WaitFor(() => surface.IsLoaded && surface.XamlRoot != null, "window/compositor");
            // Match the antialiased edges in the After Effects references.
            ElementCompositionPreview.GetElementVisual(player).BorderMode = CompositionBorderMode.Soft;
            foreach (var spec in settings.Cases)
            {
                foreach (var path in spec.Paths)
                {
                    var source = new LottieVisualSource();
                    var id = spec.Kind + "-" + spec.Name + "-" + Path.GetFileName(path);
                    try
                    {
                        using (var stream = File.OpenRead(path))
                        using (var input = stream.AsInputStream())
                            await source.SetSourceAsync(input);
                        if (spec.Kind == "Realize")
                        {
                            using var instance = source.TryCreateAnimatedVisual(ElementCompositionPreview.GetElementVisual(surface).Compositor, out _);
                            if (instance?.RootVisual == null || instance.Duration <= TimeSpan.Zero || instance.Size.X <= 0 || instance.Size.Y <= 0)
                                throw new Exception("Invalid realized visual.");
                        }
                        else
                        {
                            player.Source = source;
                            await WaitFor(() => player.IsAnimatedVisualLoaded, "AnimatedVisualPlayer source");
                            if (spec.Kind == "Fixture")
                                await CheckLifetime(source, id);
                            else
                                await CompareFrames(spec, id);
                        }

                        Log("PASS " + id);
                    }
                    catch (Exception ex)
                    {
                        failures++;
                        Log($"FAIL {id}: {ex}");
                    }
                    finally
                    {
                        player.Source = null;
                    }
                }
            }
            if (failures != 0) throw new Exception($"{failures} playback case(s) failed.");
            File.WriteAllText(Path.Combine(settings.Results, "passed"), $"Completed {settings.Cases.Sum(s => s.Paths.Length)} inputs.");
            Environment.Exit(0);
        }
        catch (Exception ex)
        {
            Log(ex.ToString());
            Environment.Exit(1);
        }
    }

    void Log(string text) => File.AppendAllText(Path.Combine(settings.Results, "playback.log"), text + Environment.NewLine);

    static async Task WaitFor(Func<bool> ready, string operation)
    {
        var clock = Stopwatch.StartNew();
        while (!ready())
        {
            if (clock.Elapsed > TimeSpan.FromSeconds(10)) throw new TimeoutException(operation);
            await Task.Delay(20);
        }
    }

    void Resize(int width, int height)
    {
        var scale = surface.XamlRoot.RasterizationScale;
        surface.Width = width / scale;
        surface.Height = height / scale;
        window.AppWindow.Resize(new SizeInt32(width + 80, height + 120));
        surface.UpdateLayout();
    }

    async Task<byte[]> Capture(int width, int height)
    {
        await ElementCompositionPreview.GetElementVisual(surface).Compositor.RequestCommitAsync();
        var target = new RenderTargetBitmap();
        await target.RenderAsync(surface, width, height);
        var pixels = (await target.GetPixelsAsync()).ToArray();
        if (target.PixelWidth != width || target.PixelHeight != height || pixels.Length != width * height * 4)
            throw new Exception($"Capture returned {target.PixelWidth}x{target.PixelHeight}, expected {width}x{height}.");
        return pixels;
    }

    async Task<byte[]> Seek(double progress, int width, int height)
    {
        player.SetProgress(progress);
        return await Capture(width, height);
    }

    async Task CheckLifetime(LottieVisualSource source, string id)
    {
        if (Math.Abs(player.Duration.TotalSeconds - 2) > .001) throw new Exception($"Unexpected duration {player.Duration}.");
        Resize(96, 64);
        foreach (var (position, progress) in new[] { (2, .88), (0, .1), (1, .5) })
            CheckMarker(id, $"seek-{position}", position, await Seek(progress, 96, 64));

        var clock = Stopwatch.StartNew();
        var playing = player.PlayAsync(.1, .88, false).AsTask();
        await WaitFor(() => player.IsPlaying || playing.IsCompleted, "playback start");
        if (!player.IsPlaying) throw new Exception("Playback completed without entering IsPlaying.");
        using (var sibling = source.TryCreateAnimatedVisual(ElementCompositionPreview.GetElementVisual(surface).Compositor, out _)
            ?? throw new Exception("Could not realize a sibling visual.")) { }
        await Task.Run(() => { GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect(); });
        await playing.WaitAsync(TimeSpan.FromSeconds(15));
        if (clock.Elapsed.TotalSeconds < 1 || player.IsPlaying || !player.IsAnimatedVisualLoaded)
            throw new Exception($"Playback did not run to completion ({clock.Elapsed}).");
        // No seek here: a no-op PlayAsync must not pass a final-frame check.
        CheckMarker(id, "played", 2, await Capture(96, 64));
        CheckMarker(id, "after-gc", 1, await Seek(.5, 96, 64));
    }

    void CheckMarker(string id, string sample, int position, byte[] actual)
    {
        var frame = References.Marker(position);
        var score = frame.Score(actual);
        if (score < .01) return;
        frame.SaveFailure(settings.Results, id, sample, actual);
        throw new Exception($"{sample}: oracle mismatch ({score:F6}).");
    }

    async Task CompareFrames(Spec spec, string id)
    {
        double sum = 0, worst = -1;
        Frame? worstExpected = null;
        byte[]? worstActual = null;
        int count = 0, worstIndex = 0;
        foreach (var frame in References.Read(spec))
        {
            if (count == 0) Resize(frame.Width, frame.Height);
            var actual = await Seek(frame.Progress, frame.Width, frame.Height);
            var score = frame.Score(actual);
            sum += score;
            count++;
            if (score > worst)
            {
                worst = score;
                worstExpected = frame;
                worstActual = actual;
                worstIndex = frame.Index;
            }
        }
        if (count == 0) throw new Exception("No reference frames.");
        Log($"{id}: {count} samples; worst {worst:F6} (frame {worstIndex}), average {sum / count:F6}; limits {spec.Threshold}, {spec.AverageThreshold}");
        if (worst >= spec.Threshold || sum / count >= spec.AverageThreshold)
        {
            worstExpected!.SaveFailure(settings.Results, id, $"frame-{worstIndex}", worstActual!);
            throw new Exception("Reference thresholds exceeded.");
        }
    }
}

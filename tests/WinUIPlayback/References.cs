// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace Playback;

internal sealed record Frame(int Index, double Progress, int Width, int Height, byte[] Expected)
{
    static int Distance(byte[] a, int i, byte[] b, int j)
    {
        int blue = a[i] - b[j], green = a[i + 1] - b[j + 1], red = a[i + 2] - b[j + 2];
        return red * red + green * green + blue * blue;
    }

    public double Score(byte[] actual)
    {
        if (Expected.Length != actual.Length) throw new ArgumentException("Image sizes differ.");
        int different = 0, foreground = 0;
        for (int i = 0; i < Expected.Length; i += 4)
        {
            if (Distance(Expected, i, actual, i) > 64 * 64) different++;
            if (Distance(Expected, i, Expected, 0) >= 4 * 4) foreground++;
        }
        return (double)different / (foreground + Width * Height / 5);
    }

    public void SaveFailure(string root, string id, string sample, byte[] actual)
    {
        var folder = Directory.CreateDirectory(Path.Combine(root, id, sample)).FullName;
        var diff = new byte[Expected.Length];
        for (int i = 0; i < diff.Length; i += 4)
        {
            if (Distance(Expected, i, actual, i) > 64 * 64) diff[i] = diff[i + 2] = 255;
            diff[i + 3] = 255;
        }
        foreach (var (name, pixels) in new[] { ("expected", Expected), ("actual", actual), ("diff", diff) })
        {
            using var bitmap = new Bitmap(Width, Height, PixelFormat.Format32bppArgb);
            var data = bitmap.LockBits(new Rectangle(0, 0, Width, Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            try { Marshal.Copy(pixels, 0, data.Scan0, pixels.Length); }
            finally { bitmap.UnlockBits(data); }
            bitmap.Save(Path.Combine(folder, name + ".png"), ImageFormat.Png);
        }
    }
}

internal static class References
{
    public static Frame Marker(int position)
    {
        const int width = 96, height = 64;
        var pixels = new byte[width * height * 4];
        Array.Fill(pixels, (byte)255);
        var (left, top) = position switch { 0 => (8, 12), 1 => (36, 24), 2 => (64, 36), _ => throw new ArgumentOutOfRangeException() };
        for (int y = top; y < top + 16; y++)
            for (int x = left; x < left + 24; x++)
                pixels[(y * width + x) * 4] = pixels[(y * width + x) * 4 + 1] = 0;
        return new Frame(position, 0, width, height, pixels);
    }

    public static IEnumerable<Frame> Read(Spec spec)
    {
        if (spec.Kind == "Sequence")
        {
            using var metadata = JsonDocument.Parse(File.ReadAllText(Path.Combine(spec.Folder, "Test.json")));
            var total = metadata.RootElement.GetProperty("number-of-frames").GetInt32();
            foreach (var path in Directory.GetFiles(Path.Combine(spec.Folder, "Frames"), "frame*.png").Order(StringComparer.Ordinal))
            {
                var index = int.Parse(Path.GetFileNameWithoutExtension(path).AsSpan(5));
                using var png = Image.FromFile(path);
                yield return Decode(png, index, (double)index / total);
            }
        }
        else
        {
            // GDI+ presents the composited logical GIF frame (including offsets and disposal).
            using var gif = Image.FromFile(Path.Combine(spec.Folder, "Animation.gif"));
            int total = gif.GetFrameCount(FrameDimension.Time);
            // These exports are re-clocked relative to the JSON. #510 compares normalized
            // frame phase, not GIF wall time divided by the JSON's duration.
            for (int i = 0; i < total - 1; i += Math.Max(1, (total - 1) / 29))
            {
                gif.SelectActiveFrame(FrameDimension.Time, i);
                yield return Decode(gif, i, (double)i / total);
            }
        }
    }

    static Frame Decode(Image image, int index, double progress)
    {
        using var bitmap = new Bitmap(image.Width, image.Height, PixelFormat.Format32bppArgb);
        using (var graphics = Graphics.FromImage(bitmap))
        {
            graphics.Clear(Color.White);
            graphics.DrawImageUnscaled(image, 0, 0);
        }
        var data = bitmap.LockBits(new Rectangle(0, 0, image.Width, image.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var pixels = new byte[image.Width * image.Height * 4];
        try { Marshal.Copy(data.Scan0, pixels, 0, pixels.Length); }
        finally { bitmap.UnlockBits(data); }
        return new Frame(index, progress, image.Width, image.Height, pixels);
    }
}

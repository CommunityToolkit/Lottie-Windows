// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

using System;
using System.IO;
using System.Linq;
using System.Numerics;
using System.Text;
using CommunityToolkit.WinUI.Lottie.LottieData.Serialization;
using CommunityToolkit.WinUI.Lottie.LottieToWinComp;
using CommunityToolkit.WinUI.Lottie.UIData.Tools;
using CommunityToolkit.WinUI.Lottie.WinCompData;
using Xunit;

namespace CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer.Tests
{
    public class RectangleGradientTests
    {
        [Theory]
        [InlineData(4, 0, 0)]
        [InlineData(0, 28, 22)]
        public void OnlyPlainRectangleGradientsSubtractTheTopLeft(int radius, int offsetX, int offsetY)
        {
            var shape = TranslateRectangle(12, radius, """{ "k": [24, 16] }""");
            var brush = Assert.IsType<CompositionLinearGradientBrush>(shape.FillBrush);
            var offset = new Vector2(offsetX, offsetY);

            Assert.Equal(new Vector2(30, 24) - offset, brush.StartPoint);
            Assert.Equal(new Vector2(50, 36) - offset, brush.EndPoint);
        }

        [Theory]
        [InlineData(false)]
        [InlineData(true)]
        public void AnimatedUap7FallbackDoesNotReadGeometryPosition(bool splitSize)
        {
            var size = splitSize
                ? """{ "x": { "k": [{ "t": 0, "s": [24] }, { "t": 30, "s": [36] }] }, "y": { "k": 16 } }"""
                : """{ "k": [{ "t": 0, "s": [24, 16] }, { "t": 30, "s": [36, 16] }] }""";
            var shape = TranslateRectangle(7, 0, size);
            var geometry = Assert.IsType<CompositionRoundedRectangleGeometry>(shape.Geometry);
            Assert.Contains(geometry.Animators, a => a.AnimatedProperty == (splitSize ? "Size.X" : "Size"));

            // Only size is animated, so this geometry has no Position property to reference.
            var brush = Assert.IsType<CompositionLinearGradientBrush>(shape.FillBrush);
            var expressions = brush.Animators.Select(a => a.Animation).OfType<ExpressionAnimation>();
            Assert.DoesNotContain(expressions, e => e.Expression.ToText().Contains("geometry.Position", StringComparison.Ordinal));
            Assert.Equal(new Vector2(30, 24), brush.StartPoint);
            Assert.Equal(new Vector2(50, 36), brush.EndPoint);
        }

        static CompositionSpriteShape TranslateRectangle(uint uapVersion, int radius, string size)
        {
            var json = $$"""
                {
                  "v": "5.7.4", "fr": 60, "ip": 0, "op": 60, "w": 80, "h": 60,
                  "layers": [{
                    "ty": 4, "ind": 1, "ip": 0, "op": 60, "st": 0,
                    "ks": { "o": { "k": 100 }, "r": { "k": 0 }, "p": { "k": [0, 0] },
                            "a": { "k": [0, 0] }, "s": { "k": [100, 100, 100] } },
                    "shapes": [
                      { "ty": "rc", "p": { "k": [40, 30] }, "s": {{size}}, "r": { "k": {{radius}} } },
                      { "ty": "gf", "t": 1, "o": { "k": 100 }, "s": { "k": [30, 24] }, "e": { "k": [50, 36] },
                        "g": { "p": 2, "k": { "k": [0, 1, 0, 0, 1, 0, 0, 1] } } }
                    ]
                  }]
                }
                """;
            using var stream = new MemoryStream(Encoding.UTF8.GetBytes(json));
            var lottie = LottieCompositionReader.ReadLottieCompositionFromJsonStream(
                stream, LottieCompositionReader.Options.IgnoreMatchNames, out _);
            Assert.NotNull(lottie);
            var result = LottieToWinCompTranslator.TryTranslateLottieComposition(
                lottie, new TranslatorConfiguration { TargetUapVersion = uapVersion });
            Assert.NotNull(result.RootVisual);
            var graph = Graph.FromCompositionObject(result.RootVisual, includeVertices: false);
            return Assert.Single(graph.Nodes.Select(n => n.Object).OfType<CompositionSpriteShape>());
        }
    }
}

// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#nullable enable

using System;
using System.Linq;
using CommunityToolkit.WinUI.Lottie.LottieMetadata;
using CommunityToolkit.WinUI.Lottie.WinCompData;
using CommunityToolkit.WinUI.Lottie.WinCompData.Expressions;
using Google.FlatBuffers;
using Xunit;
using Fb = CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer.Schema;

namespace CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer.Tests
{
    public class PlaybackReaderTests
    {
        [Fact]
        public void VerifiesAndReadsLargeAnimation()
        {
            var compositor = new Compositor();
            var root = compositor.CreateContainerVisual();
            for (var i = 0; i < 2048; i++)
            {
                var child = compositor.CreateSpriteVisual();
                child.Comment = $"Layer {i}";
                root.Children.Add(child);
            }

            var metadata = new LottieCompositionMetadata("Layers", 60, 0, 60, Array.Empty<(string, double, double)>());
            var bytes = CompositionSerializer.Serialize(root, 14, metadata, null, 64, 64);
            Assert.True(bytes.Length > short.MaxValue);
            var result = CompositionDeserializer.DeserializeForPlayback(bytes, 14);
            var children = Assert.IsType<ContainerVisual>(result.RootVisual).Children;
            Assert.Equal(2048, children.Count);
            Assert.Equal("Layer 2047", children[2047].Comment);

            // The same ordinary end-of-file check must apply throughout a large file.
            Array.Resize(ref bytes, bytes.Length - 16);
            Assert.False(Fb.LottieComposition.VerifyLottieComposition(new ByteBuffer(bytes)));
        }

        [Fact]
        public void ReadsDetachedGraphAndPlaybackMetadata()
        {
            var compositor = new Compositor();
            var root = compositor.CreateContainerVisual();
            root.Opacity = 0.75f;
            var theme = compositor.CreatePropertySet();
            theme.InsertScalar("Alpha", 0.5f);
            var animation = compositor.CreateExpressionAnimation(Expression.Scalar("theme.Alpha"));
            animation.SetReferenceParameter("theme", theme);
            animation.SetReferenceParameter("self", root);
            root.StartAnimation("Opacity", animation);
            var metadata = new LottieCompositionMetadata("Test", 60, 0, 90, Array.Empty<(string, double, double)>());
            var bytes = CompositionSerializer.Serialize(root, 14, metadata, null, 20, 30);
            var result = CompositionDeserializer.DeserializeForPlayback(bytes, 14);
            Array.Clear(bytes, 0, bytes.Length);

            Assert.IsType<ContainerVisual>(result.RootVisual);
            Assert.Equal(0.75f, result.RootVisual.Opacity);
            Assert.Equal(20f, result.Width);
            Assert.Equal(30f, result.Height);
            Assert.Equal(TimeSpan.FromSeconds(1.5), result.Duration);
            Assert.Equal((ushort)14, result.RequiredUapVersion);
            var parameters = result.RootVisual.Animators.Single().Animation.ReferenceParameters.ToDictionary(p => p.Key, p => p.Value);
            Assert.NotNull(result.ThemingPropertySet);
            Assert.Same(parameters["theme"], result.ThemingPropertySet);
            Assert.Same(parameters["self"], result.RootVisual);
        }

        [Fact]
        public void GraphOnlyReaderDoesNotRequirePlaybackMetadata()
        {
            var bytes = Buffer(includeMetadata: false);
            Assert.IsType<ContainerVisual>(CompositionDeserializer.Deserialize(bytes.AsSpan()));
            Assert.Throws<FlatBufferFormatException>(() => CompositionDeserializer.DeserializeForPlayback(bytes, 15));
        }

        [Theory]
        [InlineData(float.NaN, 1f, 1)]
        [InlineData(1f, float.PositiveInfinity, 1)]
        [InlineData(0f, 1f, 1)]
        [InlineData(1f, -1f, 1)]
        [InlineData(1f, 1f, 0)]
        [InlineData(1f, 1f, -1)]
        public void RejectsUnusablePlaybackMetadata(float width, float height, long ticks)
            => Assert.Throws<FlatBufferFormatException>(() =>
                CompositionDeserializer.DeserializeForPlayback(Buffer(width, height, ticks), 15));

        [Theory]
        [InlineData(0u)] // Owned by the root visual, not a standalone theme.
        [InlineData(1u)] // Outside the property-set vector.
        public void RejectsInvalidTheme(uint theme)
            => Assert.Throws<FlatBufferFormatException>(() =>
                CompositionDeserializer.DeserializeForPlayback(Buffer(theme: theme), 15));

        [Fact]
        public void RejectsVisualContainmentCycle()
        {
            var bytes = Buffer(children: new[] { new[] { 1u }, new[] { 0u } });
            Assert.Throws<FlatBufferFormatException>(() => CompositionDeserializer.DeserializeForPlayback(bytes, 15));
        }

        [Theory]
        [InlineData(false)]
        [InlineData(true)]
        public void RejectsDeepGraphsRegardlessOfOrder(bool leafFirst)
        {
            var children = new uint[257][];
            children[0] = leafFirst
                ? Enumerable.Range(1, children.Length - 1).Select(i => (uint)i).ToArray()
                : new[] { 1u };
            for (var i = 1; i < children.Length; i++)
            {
                var child = leafFirst ? i - 1 : i + 1;
                children[i] = child > 0 && child < children.Length ? new[] { (uint)child } : Array.Empty<uint>();
            }

            var bytes = Buffer(children: children);
            Assert.Throws<FlatBufferFormatException>(() => CompositionDeserializer.DeserializeForPlayback(bytes, 15));
        }

        [Fact]
        public void BoundsRealizationOfAliasedNodeTables()
        {
            var builder = new FlatBufferBuilder(256);
            var leaf = Visual(builder, Array.Empty<uint>());
            var group = Visual(builder, Enumerable.Repeat(0u, 2048).ToArray());
            var root = Visual(builder, Enumerable.Range(1, 256).Select(i => (uint)i).ToArray());
            var visuals = Fb.LottieComposition.CreateVisualsVector(
                builder, new[] { leaf }.Concat(Enumerable.Repeat(group, 256)).Append(root).ToArray());
            var metadata = Fb.Metadata.CreateMetadata(builder, width: 1, height: 1, duration_ticks: 1);
            var composition = Fb.LottieComposition.CreateLottieComposition(
                builder, metadataOffset: metadata, root_visual: 257, visualsOffset: visuals);
            Fb.LottieComposition.FinishLottieCompositionBuffer(builder, composition);
            var bytes = builder.SizedByteArray();

            Assert.Throws<FlatBufferFormatException>(() => CompositionDeserializer.DeserializeForPlayback(bytes, 15));
        }

        static Offset<Fb.Visual> Visual(FlatBufferBuilder builder, uint[] children, Offset<Fb.CompObj> state = default)
        {
            var childVector = Fb.Visual.CreateChildrenVector(builder, children);
            Fb.Visual.StartVisual(builder);
            Fb.Visual.AddChildren(builder, childVector);
            Fb.Visual.AddBase(builder, state);
            Fb.Visual.AddOpacity(builder, 0.75f);
            return Fb.Visual.EndVisual(builder);
        }

        static byte[] Buffer(
            float width = 20, float height = 30, long ticks = 123456,
            bool includeMetadata = true, uint theme = Format.NullIndex, uint[][]? children = null)
        {
            var builder = new FlatBufferBuilder(256);
            var state = Fb.CompObj.CreateCompObj(builder, properties: 0);
            var visuals = Fb.LottieComposition.CreateVisualsVector(
                builder, (children ?? new[] { Array.Empty<uint>() })
                    .Select((c, i) => Visual(builder, c, i == 0 ? state : default)).ToArray());
            var sets = Fb.LottieComposition.CreatePropertySetsVector(
                builder, new[] { Fb.PropertySet.CreatePropertySet(builder, owner: 0) });
            var metadata = includeMetadata
                ? Fb.Metadata.CreateMetadata(builder, width: width, height: height, duration_ticks: ticks, theming_property_set: theme)
                : default;
            var composition = Fb.LottieComposition.CreateLottieComposition(
                builder, Format.Version, 14, metadata, root_visual: 0, visualsOffset: visuals, property_setsOffset: sets);
            Fb.LottieComposition.FinishLottieCompositionBuffer(builder, composition);
            return builder.SizedByteArray();
        }
    }
}

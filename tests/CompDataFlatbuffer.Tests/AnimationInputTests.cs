// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#nullable enable

using System;
using System.IO;
using System.Text;
using CommunityToolkit.WinUI.Lottie.LottieData.Serialization;
using Xunit;

namespace CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer.Tests
{
    public class AnimationInputTests
    {
        [Fact]
        public void ReadsCompiledAnimationWithoutNameLengthOrSeeking()
        {
            var translated = Corpus.Translate("LightBulb.json");
            using var stream = new ShortReadStream(translated.Serialize());
            var prefix = AnimationInput.ReadPrefix(stream);
            Assert.True(AnimationInput.IsCompiled(null, prefix));
            var compiled = AnimationInput.ReadCompiled(stream, prefix, translated.RequiredUapVersion);
            Assert.Equal(translated.Width, compiled.Width);
            Assert.Equal(CompositionTreeDumper.Dump(translated.RootVisual), CompositionTreeDumper.Dump(compiled.RootVisual));
        }

        [Fact]
        public void RejectsVariantThatNeedsANewerContract()
        {
            var translated = Corpus.Translate("LightBulb.json");
            using var stream = new MemoryStream(translated.Serialize());
            var prefix = AnimationInput.ReadPrefix(stream);
            var ex = Assert.Throws<FlatBufferFormatException>(() =>
                AnimationInput.ReadCompiled(stream, prefix, translated.RequiredUapVersion - 1u));
            Assert.Contains($"requires UAP contract {translated.RequiredUapVersion}", ex.Message);
        }

        [Fact]
        public void PreservesJsonPrefixAndReadsPastShortReads()
        {
            var text = "{\"xxLCMP\":0,\"v\":\"5.7.4\",\"fr\":60,\"ip\":0,\"op\":60,\"w\":96,\"h\":64,\"layers\":[]}";
            using var stream = new ShortReadStream(Encoding.UTF8.GetBytes(text));
            var prefix = AnimationInput.ReadPrefix(stream);
            Assert.False(AnimationInput.IsCompiled(null, prefix));
            var json = LottieCompositionReader.ReadLottieCompositionFromJsonStream(
                stream, LottieCompositionReader.Options.None, out _, prefix);
            Assert.NotNull(json);
            Assert.Equal(96, json.Width);
            Assert.Equal(TimeSpan.FromSeconds(1), json.Duration);
        }

        [Fact]
        public void RejectsTruncatedNamedBinaryWithoutFallingBackToJson()
        {
            using var stream = new ShortReadStream(new byte[3]);
            var prefix = AnimationInput.ReadPrefix(stream);
            Assert.True(AnimationInput.IsCompiled("animation.LCOMP", prefix));
            Assert.Throws<FlatBufferFormatException>(() => AnimationInput.ReadCompiled(stream, prefix, 15));
        }

        sealed class ShortReadStream : MemoryStream
        {
            internal ShortReadStream(byte[] bytes)
                : base(bytes)
            {
            }

            public override bool CanSeek => false;

            public override long Length => throw new NotSupportedException();

            public override int Read(byte[] buffer, int offset, int count) =>
                base.Read(buffer, offset, Math.Min(3, count));
        }
    }
}

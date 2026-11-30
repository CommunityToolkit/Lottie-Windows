// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#nullable enable

using System;
using CommunityToolkit.WinUI.Lottie.WinCompData;
using Google.FlatBuffers;
using Xunit;
using Fb = CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer.Schema;

namespace CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer.Tests
{
    /// <summary>
    /// Verifies format compatibility and rejection of malformed input.
    /// </summary>
    /// <remarks>
    /// A serialized composition is likely to be loaded from a file or downloaded, so
    /// it has to be treated as untrusted. Malformed input must fail with a
    /// <see cref="FlatBufferFormatException"/>: no other exception type, no crash, and
    /// no hang. The native interpreter performs the same checks, so this is also a
    /// specification of what that interpreter has to reject.
    /// </remarks>
    public class RobustnessTests
    {
        [Theory]
        [InlineData(1, false, null)]
        [InlineData(Format.Version, false, Format.Version)]
        [InlineData(Format.Version + 1, true, (ushort)1)]
        [InlineData(Format.Version + 1, true, Format.Version)]
        public void CompatibleSchemaVersionsPreserveKnownProperties(
            int schemaVersion, bool unknownField, ushort? minimumReaderVersion)
        {
            var bytes = VersionedBuffer((ushort)schemaVersion, minimumReaderVersion, unknownField);
            var visual = Assert.IsType<ContainerVisual>(CompositionDeserializer.Deserialize(bytes));

            Assert.Equal(0.625f, visual.Opacity);
        }

        [Fact]
        public void UnsupportedMinimumReaderVersionIsRejected()
        {
            var bytes = VersionedBuffer(Format.Version + 1, Format.Version + 1);

            var exception = Assert.Throws<FlatBufferFormatException>(
                () => CompositionDeserializer.Deserialize(bytes));

            Assert.Contains($"requires reader version {Format.Version + 1}", exception.Message);
        }

        [Fact]
        public void NewerCompatibleSchemaStillRejectsInvalidIndices()
        {
            var bytes = VersionedBuffer(Format.Version + 1, unknownField: true, rootVisual: 1);

            Assert.Throws<FlatBufferFormatException>(() => CompositionDeserializer.Deserialize(bytes));
        }

        static byte[] VersionedBuffer(
            ushort schemaVersion,
            ushort? minimumReaderVersion = null,
            bool unknownField = false,
            uint rootVisual = 0)
        {
            var builder = new FlatBufferBuilder(256);
            Fb.Visual.StartVisual(builder);
            Fb.Visual.AddOpacity(builder, 0.625f);
            var visual = Fb.Visual.EndVisual(builder);
            var visuals = Fb.LottieComposition.CreateVisualsVector(builder, new[] { visual });

            // Append a future optional field beyond the current root's 22 fields.
            const int futureField = 22;
            builder.StartTable(futureField + 1);
            Fb.LottieComposition.AddSchemaVersion(builder, schemaVersion);
            Fb.LottieComposition.AddRootVisual(builder, rootVisual);
            Fb.LottieComposition.AddVisuals(builder, visuals);
            if (minimumReaderVersion is ushort minimum)
            {
                Fb.LottieComposition.AddMinReaderVersion(builder, minimum);
            }

            if (unknownField)
            {
                builder.AddFloat(futureField, 0.5f, 0);
            }

            var composition = Fb.LottieComposition.EndLottieComposition(builder);
            Fb.LottieComposition.FinishLottieCompositionBuffer(builder, composition);
            return builder.SizedByteArray();
        }

        [Fact]
        public void GeneratedSchemaTypesAreInternal()
        {
            Assert.DoesNotContain(
                typeof(CompositionDeserializer).Assembly.GetTypes(),
                type => type.Namespace == typeof(Schema.LottieComposition).Namespace && type.IsVisible);
        }

        [Fact]
        public void EmptyBufferIsRejected()
            => Assert.Throws<FlatBufferFormatException>(() => CompositionDeserializer.Deserialize(Array.Empty<byte>()));

        [Fact]
        public void GarbageIsRejected()
        {
            var garbage = new byte[512];
            new Random(0).NextBytes(garbage);

            Assert.Throws<FlatBufferFormatException>(() => CompositionDeserializer.Deserialize(garbage));
        }

        [Fact]
        public void BufferWithTheWrongFileIdentifierIsRejected()
        {
            var buffer = Corpus.Translate("LightBulb.json").Serialize();

            // The file identifier sits at offset 4, immediately after the root offset.
            buffer[4] = (byte)'X';

            Assert.Throws<FlatBufferFormatException>(() => CompositionDeserializer.Deserialize(buffer));
        }

        [Theory]
        [MemberData(nameof(Corpus.FileNames), MemberType = typeof(Corpus))]
        public void TruncatedBuffersAreRejected(string fileName)
        {
            var buffer = Corpus.Translate(fileName).Serialize();

            // Truncation is checked at a spread of lengths rather than at every length,
            // which would make the test run for minutes without finding anything more.
            for (var length = 0; length < buffer.Length; length += Math.Max(1, buffer.Length / 64))
            {
                var truncated = new byte[length];
                Array.Copy(buffer, truncated, length);

                Assert.Throws<FlatBufferFormatException>(() => CompositionDeserializer.Deserialize(truncated));
            }
        }

        [Theory]
        [MemberData(nameof(Corpus.FileNames), MemberType = typeof(Corpus))]
        public void CorruptedBuffersDoNotCrash(string fileName)
        {
            var original = Corpus.Translate(fileName).Serialize();
            var random = new Random(fileName.GetHashCode(StringComparison.Ordinal));

            // Unlike truncation, a flipped bit may leave a buffer that is still valid,
            // just describing a different animation. So the requirement here is weaker:
            // the reader either succeeds or reports a format error, but never throws
            // something else and never reads outside the buffer.
            for (var i = 0; i < 200; i++)
            {
                var corrupted = (byte[])original.Clone();
                corrupted[random.Next(corrupted.Length)] ^= (byte)(1 << random.Next(8));

                try
                {
                    CompositionDeserializer.Deserialize(corrupted);
                }
                catch (FlatBufferFormatException)
                {
                }
            }
        }
    }
}

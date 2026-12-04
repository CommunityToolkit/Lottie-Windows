// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#nullable enable

using System;
using System.Buffers.Binary;
using System.IO;
using CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer;

namespace CommunityToolkit.WinUI.Lottie
{
    static class AnimationInput
    {
        internal static byte[] ReadPrefix(Stream stream)
        {
            var prefix = new byte[8];
            var length = Fill(stream, prefix, 0);
            Array.Resize(ref prefix, length);
            return prefix;
        }

        internal static bool IsCompiled(string? fileName, byte[] prefix)
        {
            if (fileName?.EndsWith(Format.FileExtension, StringComparison.OrdinalIgnoreCase) == true)
            {
                return true;
            }

            // JSON can also contain "LCMP" at byte 4. Its first four text bytes
            // cannot be a little-endian root offset into a supported FlatBuffer.
            if (prefix.Length < 8 || BinaryPrimitives.ReadUInt32LittleEndian(prefix) >= CompositionDeserializer.MaximumBufferLength)
            {
                return false;
            }

            for (var i = 0; i < Format.FileIdentifier.Length; i++)
            {
                if (prefix[4 + i] != Format.FileIdentifier[i])
                {
                    return false;
                }
            }

            return true;
        }

        internal static CompositionReadResult ReadCompiled(Stream stream, byte[] prefix, uint supportedUapVersion)
        {
            const int limit = CompositionDeserializer.MaximumBufferLength;
            var size = stream.CanSeek ? stream.Length - stream.Position + prefix.Length : 8192;
            if (size > limit || size < prefix.Length)
            {
                throw new FlatBufferFormatException("Invalid .lcomp stream length.");
            }

            var bytes = new byte[(int)size];
            prefix.CopyTo(bytes, 0);
            var length = prefix.Length;
            while (true)
            {
                length = Fill(stream, bytes, length);
                if (length < bytes.Length)
                {
                    break;
                }

                // Look for EOF before growing: seekable inputs normally fit exactly.
                var next = stream.ReadByte();
                if (next < 0)
                {
                    break;
                }

                if (length == limit)
                {
                    throw new FlatBufferFormatException("The .lcomp stream exceeds the reader's size limit.");
                }

                Array.Resize(ref bytes, Math.Min(limit, Math.Max(8, length * 2)));
                bytes[length++] = (byte)next;
            }

            Array.Resize(ref bytes, length);
            return CompositionDeserializer.DeserializeForPlayback(bytes, supportedUapVersion);
        }

        static int Fill(Stream stream, byte[] bytes, int length)
        {
            while (length < bytes.Length)
            {
                var count = stream.Read(bytes, length, bytes.Length - length);
                if (count == 0)
                {
                    break;
                }

                length += count;
            }

            return length;
        }
    }
}

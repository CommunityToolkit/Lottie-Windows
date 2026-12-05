// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#nullable enable

using System;
using Google.FlatBuffers;

namespace CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer
{
    // Implements only the checks emitted by flatc for LCMP. In FlatBuffers 25.2.10
    // the C# verifier narrows absolute vtable addresses to Int16. Only the slots
    // inside a vtable are 16-bit; tables on either side of 32 KiB are ordinary.
    sealed class CompositionBufferVerifier
    {
        readonly ByteBuffer _buffer;
        readonly int _start;
        readonly TableBounds[] _stack = new TableBounds[64];
        int _depth;
        int _remainingObjects = 500_000;

        internal CompositionBufferVerifier(ByteBuffer buffer)
        {
            _buffer = buffer;
            _start = buffer.Position;
        }

        internal bool VerifyBuffer(string identifier, bool sizePrefixed, Func<CompositionBufferVerifier, uint, bool> verify)
        {
            // LCMP uses a root offset and a four-byte identifier, never a size prefix.
            if (sizePrefixed || identifier.Length != 4 || _start < 0 || _start > _buffer.Length - 8)
            {
                return false;
            }

            for (var i = 0; i < identifier.Length; i++)
            {
                if (_buffer.Get(_start + 4 + i) != identifier[i])
                {
                    return false;
                }
            }

            return Target(_start, out var root) && root >= _start + 8 && verify(this, (uint)root);
        }

        internal bool VerifyTableStart(uint tablePos)
        {
            if (_depth == _stack.Length || _remainingObjects-- <= 0 ||
                !Contains(tablePos, 4) || !Aligned((int)tablePos, 4))
            {
                return false;
            }

            var table = (int)tablePos;

            // Shared vtables may be after their table. Widen *before* subtracting
            // the signed displacement and check the whole vtable before reading slots.
            var address = (long)table - _buffer.GetInt(table);
            if (!Contains(address, 4) || !Aligned((int)address, 2))
            {
                return false;
            }

            var vtable = (int)address;

            // Table.__offset reads the vtable size and field slots using GetShort.
            // Don't certify a relative offset the generated accessor can't represent.
            var vtableSize = _buffer.GetShort(vtable);
            var objectSize = _buffer.GetUshort(vtable + 2);
            if (vtableSize < 4 || (vtableSize & 1) != 0 || !Contains(vtable, vtableSize) ||
                objectSize < 4 || !Contains(table, objectSize) ||
                (vtable < table ? vtable + vtableSize > table : table + objectSize > vtable))
            {
                return false;
            }

            _stack[_depth++] = new TableBounds(table, vtable, vtableSize, objectSize);
            return true;
        }

        internal bool VerifyTableEnd(uint tablePos)
        {
            if (_depth == 0 || _stack[_depth - 1].Table != tablePos)
            {
                return false;
            }

            _depth--;
            return true;
        }

        internal bool VerifyField(uint tablePos, int slot, int size, int alignment, bool required)
            => Field(tablePos, slot, size, alignment, required, out _);

        internal bool VerifyTable(uint tablePos, int slot, Func<CompositionBufferVerifier, uint, bool> verify, bool required)
            => Field(tablePos, slot, 4, 4, required, out var field) &&
               (field < 0 || (Target(field, out var target) && verify(this, (uint)target)));

        internal bool VerifyVectorOfData(uint tablePos, int slot, int elementSize, bool required)
            => Vector(tablePos, slot, elementSize, required, out _, out _);

        internal bool VerifyVectorOfTables(uint tablePos, int slot, Func<CompositionBufferVerifier, uint, bool> verify, bool required)
        {
            if (!Vector(tablePos, slot, 4, required, out var data, out var count) || count > _remainingObjects)
            {
                return false;
            }

            for (var i = 0; i < count; i++)
            {
                if (!Target(data + (4 * i), out var target) || !verify(this, (uint)target))
                {
                    return false;
                }
            }

            return true;
        }

        internal bool VerifyVectorOfStrings(uint tablePos, int slot, bool required)
        {
            if (!Vector(tablePos, slot, 4, required, out var data, out var count) || count > _remainingObjects)
            {
                return false;
            }

            _remainingObjects -= count;
            for (var i = 0; i < count; i++)
            {
                if (!Target(data + (4 * i), out var target))
                {
                    return false;
                }

                var length = _buffer.GetInt(target);
                var text = target + 4;
                if (length < 0 || length >= _buffer.Length - text || _buffer.Get(text + length) != 0)
                {
                    return false;
                }
            }

            return true;
        }

        bool Field(uint tablePos, int slot, int size, int alignment, bool required, out int position)
        {
            position = -1;
            var bounds = _stack[_depth - 1];
            if (bounds.Table != tablePos)
            {
                return false;
            }

            // slot, size and alignment are constants emitted by flatc, not file data.
            var offset = slot < bounds.VtableSize ? _buffer.GetShort(bounds.Vtable + slot) : 0;
            if (offset == 0)
            {
                return !required;
            }

            if (offset < 4 || offset > bounds.ObjectSize - size)
            {
                return false;
            }

            position = bounds.Table + offset;
            return Aligned(position, alignment);
        }

        bool Vector(uint tablePos, int slot, int elementSize, bool required, out int data, out int count)
        {
            data = count = 0;
            if (!Field(tablePos, slot, 4, 4, required, out var field))
            {
                return false;
            }

            if (field < 0)
            {
                return true;
            }

            if (!Target(field, out var vector))
            {
                return false;
            }

            count = _buffer.GetInt(vector);
            data = vector + 4;
            return count >= 0 && count <= (_buffer.Length - data) / elementSize;
        }

        // The caller has verified the four-byte offset slot. All referenced LCMP
        // objects start with an aligned four-byte table displacement or length.
        bool Target(int slot, out int target)
        {
            var offset = _buffer.GetInt(slot);
            if (offset < 4 || offset > _buffer.Length - slot - 4)
            {
                target = 0;
                return false;
            }

            target = slot + offset;
            return Aligned(target, 4);
        }

        bool Contains(long address, int size) => address >= (long)_start + 8 && address <= _buffer.Length - size;

        bool Aligned(int address, int alignment) => ((address - _start) & (alignment - 1)) == 0;

        readonly struct TableBounds
        {
            internal TableBounds(int table, int vtable, int vtableSize, int objectSize)
                => (Table, Vtable, VtableSize, ObjectSize) = (table, vtable, vtableSize, objectSize);

            internal int Table { get; }

            internal int Vtable { get; }

            internal int VtableSize { get; }

            internal int ObjectSize { get; }
        }
    }
}

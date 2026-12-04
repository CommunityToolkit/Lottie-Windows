// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#nullable enable

using System;
using CommunityToolkit.WinUI.Lottie.WinCompData;

namespace CommunityToolkit.WinUI.Lottie.CompDataFlatbuffer
{
    /// <summary>
    /// Detached composition data needed by the managed player. No buffer or schema
    /// objects are retained; the theme set, if present, belongs to this graph.
    /// </summary>
    sealed class CompositionReadResult
    {
        internal CompositionReadResult(
            Visual rootVisual, float width, float height, TimeSpan duration,
            ushort requiredUapVersion, CompositionPropertySet? themingPropertySet)
        {
            RootVisual = rootVisual;
            Width = width;
            Height = height;
            Duration = duration;
            RequiredUapVersion = requiredUapVersion;
            ThemingPropertySet = themingPropertySet;
        }

        internal Visual RootVisual { get; }

        internal float Width { get; }

        internal float Height { get; }

        internal TimeSpan Duration { get; }

        internal ushort RequiredUapVersion { get; }

        internal CompositionPropertySet? ThemingPropertySet { get; }
    }
}

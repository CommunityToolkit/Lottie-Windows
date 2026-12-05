// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#nullable enable

using System;
using System.Collections.Generic;
using System.Numerics;
using Microsoft.UI.Xaml.Controls;

#if WINAPPSDK
using Microsoft.UI.Composition;
#else
using Windows.UI.Composition;
#endif

namespace CommunityToolkit.WinUI.Lottie
{
    /// <summary>
    /// Type and any parent types should be marked partial for trimming and AOT compatibility if passed across the WinRT ABI.
    /// </summary>
    internal sealed partial class DisposableAnimatedVisual : IAnimatedVisual, IDisposable
    {
        // DWM needs the shared controllers to stay alive for the lifetime of the visual.
        readonly List<AnimationController>? _customAnimationControllers;

        internal DisposableAnimatedVisual(Visual rootVisual, List<AnimationController>? customAnimationControllers)
        {
            RootVisual = rootVisual;
            _customAnimationControllers = customAnimationControllers;
        }

        public Visual RootVisual { get; }

        public TimeSpan Duration { get; set; }

        public Vector2 Size { get; set; }

        public void Dispose()
        {
            RootVisual?.Dispose();
            _customAnimationControllers?.Clear();
        }
    }
}

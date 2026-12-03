// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

#include <LottieRuntime.h>

#if defined(LOTTIE_RUNTIME_WINUI3)
namespace Lottie = CommunityToolkit::WinUI3::Lottie;
#else
namespace Lottie = CommunityToolkit::WinUI2::Lottie;
#endif

int main()
{
    winrt::init_apartment();
    try
    {
        Lottie::LoadComposition(nullptr, {});
    }
    catch (winrt::hresult_invalid_argument const&)
    {
        return 0;
    }
    return 1;
}

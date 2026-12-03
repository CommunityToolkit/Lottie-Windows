# Regression animations

`MinimalBlur.json` is an original fixture covered by the repository's MIT
license. It contains one red rectangle with Gaussian blur amount 10, nested in
a precomposition with blur amount 20. Both effects use horizontal-and-vertical
blur without repeating edge pixels. This exercises the shape-layer and
precomposition translation paths, visual surfaces, and native Direct2D blur
properties without external assets.

The managed corpus tests round-trip this animation. The native
[`RunBlurTests.ps1`](../LottieRuntime.Tests/RunBlurTests.ps1) runner generates its
UAP variants and loads them through both native harnesses.

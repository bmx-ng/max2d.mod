# Max2D.GLMax2D

```blitzmax
SuperStrict
Framework Max2D.GLMax2D

Graphics 640,480,0
While Not KeyDown(KEY_ESCAPE) And Not AppTerminate()
    Cls()
    DrawText("Hello World",10,10)
    Flip()
Wend
EndGraphics()
```

This backend uses `Max2D.Core`, `BRL.GLGraphics` and `Pub.Glew`. It does not import
BRL.Max2D or SDL. Existing image/font loaders remain usable.

## Using an SDL3 window

For applications using the SDL3 event system, use `Max2D.SDL3GLMax2D` in place of `Max2D.GLMax2D`. Both providers share `Max2D.GLRenderer` for texture storage, drawing, shader compilation and readback. The SDL3 module leaves the active driver unchanged on import, allowing a program to choose a renderer at startup.

```blitzmax
SuperStrict
Framework Max2D.SDL3GLMax2D

SetGraphicsDriver(SDLGLMax2DDriver(), 0)
Graphics 640,480,0
While Not AppTerminate() And Not KeyDown(KEY_ESCAPE)
    Cls()
    DrawText("SDL3 and OpenGL", 16, 16)
    Flip()
Wend
EndGraphics()
```

SDL3 enables quad batching and tries GPU instancing by default. This works with core OpenGL 3.3 functions or the `ARB_draw_instanced` and `ARB_instanced_arrays` extensions on older desktop contexts. If those functions or the optional vertex shader are unavailable, the renderer automatically uses indexed rectangles. Custom effect programs retain their original vertex format.

The vertex shader expands a four-corner strip from one 64-byte record per rectangle. Batches with differing scissors add eight bytes for four physical clip edges. Position, affine axes, UVs, colour, shape parameters and atlas selection come from the compact record. A single immutable 32-byte corner buffer serves all instanced draws.

```blitzmax
Local gl:TSDLGLMax2DContext = TSDLGLMax2DContext(TMax2DGraphics.Current().context)
Local active:Int = gl.SetQuadInstancing(True)
' Draw and present a frame before checking the cumulative rectangle count.
Print gl.GeometryStats().instancedQuads
```

Use `SetQuadInstancing(False)` to select indexed expansion for comparison. Switching modes flushes pending draws. Quad batching must also be enabled to use instancing.

Consecutive rectangles, rounded shapes and glyphs can share a draw across viewport changes. The renderer preserves drawing order and records physical clip edges for each rectangle. With instancing, the renderer assigns up to eight texture slots in first-use order. Repeated images reuse their slot. A ninth texture, a change of blend or render target, arbitrary triangles or the 4,096-quad limit ends the batch. Solid shapes do not consume a slot. The slot uses an existing word in each textured record, so a batch with eight sources uses the same bytes per instance as a single-source draw.

Each OpenGL texture unit uses its bound texture’s sampling settings. This works on GL 2.1 without separate sampler objects. Alpha-only glyphs, straight-alpha images, automatically generated mipmaps and vertically inverted render images can share a draw. The shader handles orientation and premultiplication per source. Changing the source textures rebinds them even when the vertex buffer is reused.

Multi-texture rendering is enabled by default. Call `gl.SetMultiTexture(False)` for the previous behaviour and `gl.SetMultiTexture(True)` to restore it. The method flushes pending work and returns whether the eight-slot path is active. Without instancing, eight fragment texture units or a usable shader, OpenGL can still group up to three non-mipmapped glyph atlas pages. This smaller program also handles ordinary glyph-only batches. The cumulative `multiDraws` and `textureSlots` fields in `gl.GeometryStats()` count draws using the eight-slot program and their occupied slots.

To compare with the six-vertex path, use the current SDL3 context after opening the window. Changing the setting flushes pending work. The cumulative `streamedBytes` count measures vertex uploads and excludes the static corner buffer and the optional 48 KiB index buffer.

```blitzmax
Local context:TSDLGLMax2DContext = TSDLGLMax2DContext(TMax2DGraphics.Current().context)
context.SetQuadBatching(False)
' Draw the reference scene here.
context.SetQuadBatching(True)
```

SDL3 contexts retain geometry by default. Rectangles and triangles can reuse their previous vertex buffer across frames. The renderer compares records by draw position and checks physical clip edges and any transform used to trim solid fills. Submission order helps find candidates but never establishes equality. Textures and other draw state are bound each time.

```blitzmax
Local gl:TSDLGLMax2DContext = TSDLGLMax2DContext(TMax2DGraphics.Current().context)
gl.SetRetainedGeometry(True, True)
' Draw and present several frames before sampling the counters.
Local usage:TGLGeometryStats = gl.GeometryStats()
Print "Vertex buffer bytes " + usage.gpuBytes
Print "Comparison bytes " + usage.mirrorBytes
Print "Reused bytes " + usage.reusedBytes
```

Changing the mode flushes pending work and clears retained buffers. Use `SetRetainedGeometry(False)` for streaming or `SetRetainedGeometry(True, False)` for continuous retention. Both caching modes respect the 32-draw and 8 MiB combined CPU and vertex buffer limits per context. Adaptive mode releases frequently rewritten buffers and retries after eight streamed draws. For offscreen rendering without `Flip`, call `BeginGeometryFrame()` before each frame. Read counters after flushing or presenting. Allocation sizes are current values, while transfer and reuse counts accumulate over the context lifetime.

Each SDL3 window owns a GL context. Create textures and render images on the canvas that will use them. SDL3 reports separate input and drawable sizes for high-DPI displays. The renderer accepts desktop GL over EGL on Wayland as well as GLX on X11. MaxUI applications should use `UISetGraphicsDriver(SDLGLMax2DDriver())` before their event loop instead of opening a graphics window directly.

## Rendering

Requires desktop OpenGL 2.1, GLSL 1.20 and `EXT_framebuffer_object`. Creation fails
with an explanatory error if these are unavailable; shader compile/link errors
include the driver log. This is a desktop compatibility-context backend, not an
OpenGL ES or core-profile backend.

- The core's ordered triangle batches are uploaded to a streaming vertex buffer.
  Each native context owns a shader program, vertex buffer and fallback white
  texture. Images and framebuffer objects also belong to their owning context.
- RGBA asset textures retain straight alpha. Render targets store premultiplied
  alpha. The fragment shader handles modulation, target texture orientation and
  alpha conversion. SOLID/SHADE target sampling requires no conversion texture
  or GPU readback; explicit image readback returns straight-alpha pixels.
- SOLID, ALPHA, LIGHT and SHADE follow the new core's blend contract. MASK is
  additionally supported: fragments with modulated alpha below 0.5 are discarded;
  the surviving colour/alpha replaces the destination. Mipmapped images and
  targets are supported; see [mipmap lifecycle and atlas limits](mipmaps.md).
- Virtual presentation, integer scaling, letterbox bars, clipping, atlas subviews,
  dynamic edits, bitmap/scalable fonts and physical pixel transfers use the same
  core paths as the SDL renderer. FBO images are flipped at sampling/readback so
  public image coordinates remain top-left based.
- Context creation, resource deletion and closing a non-current window activate
  the owning GL context and restore the selected window where appropriate.
  Deferred releases remain on the rendering thread.

The backend owns GL rendering state. Mixing arbitrary raw GL calls with queued
Max2D draws is not a supported interop API yet. Use the normal Max2D target and
state APIs; push/pop Max2D state does not save arbitrary external GL state.

## Window management

`GraphicsResize` and `GraphicsPosition` now operate on owned windowed contexts.
`CanResize()` returns true. Resizing keeps the GL context, textures and render
images alive; the new Max2D core refreshes presentation and preserves explicitly
configured virtual resolution. Positions describe the client area's top-left
relative to the desktop. Window decoration and creation flags are unchanged.
Attached widgets and exclusive fullscreen contexts reject these operations.
Runtime borderless switching is supported on macOS, Windows, and Linux/X11 owned
windows with EWMH fullscreen and RandR 1.5 support. Runtime exclusive switching is
supported on macOS and Windows; see [window modes](window-modes.md). Native widget attachment and native handle export are not implemented
in this Max2D backend.

The underlying BRL.GLGraphics implementation supplies macOS, Win32 and X11
operations. Window sizes retain the existing platform coordinate units: Cocoa
points, Win32 client coordinates under the process's existing DPI awareness,
and X11 pixels. This does not add per-monitor DPI handling to Windows GL.
X11 window-manager requests are asynchronous. Resize and position now wait up to
one second for the actual requested geometry, then report failure if it was not
applied. Queued input and window events remain available to normal system polling.
Owned windows receive structure notifications instead of intercepting the window
manager's resize requests. This has been tested under GNOME/Xwayland on Linux ARM64;
other X11 window managers remain unvalidated.

Legacy BRL.GLMax2D remains usable. Its existing wrapper does not advertise
`CanResize` and does not automatically refresh rendering state after a direct
canvas resize: use `canvas.Resize(...)` followed by `SetGraphics(canvas)`.
Its wrapper still reports position as -1; query the underlying TGLGraphics
settings to obtain client position.

On macOS, output dimensions are queried from the active OpenGL view in backing
pixels, while BRL window/event coordinates remain in points. This keeps Retina
viewports, letterboxing, native overlays, readback and mouse conversion aligned.
The view is queried again when the core refreshes presentation, including after
render-target switches. Render images retain their explicitly requested pixel
sizes. Other platforms currently use the dimensions supplied by BRL.GLGraphics.
BRL.GLGraphics now queries live owned-window dimensions as well as widget sizes.

This follows Apple's [OpenGL backing-surface coordinate guidance](https://developer.apple.com/documentation/appkit/nsopenglview/wantsbestresolutionopenglsurface?language=objc).

## Validation

From the SDK root:

```sh
./bin/bmk makeapp -r -ud max2d_gl -o /private/tmp/max2d-gl-test mod/max2d.mod/tests/integration.bmx
/private/tmp/max2d-gl-test
```

The fixed-coordinate pixel fixtures explicitly select 1× GL surfaces on macOS;
Retina coverage is provided separately below.
The `max2d_gl` definition selects GL for the shared smoke, integration,
api_coverage, dirty_regions and scalable_text tests. Without it they still select
SDL3. Only the programmatic resize assertions are skipped when the selected
window driver reports that it cannot resize.

`tests/gl_targets.bmx` directly selects GL and tests target-to-target and target-
to-window alpha, asymmetric texture orientation, all five blend modes, restoration
after reading a different framebuffer, and closing a non-current window.

Release integration, API, dirty-region, scalable-font, and GL target/blend tests
passed on macOS 15.7.4 / Apple M4 Max. The window-management regressions are recorded separately below;
see the [stabilisation report](stabilisation.md) for the subsequent Windows/Linux
regression selection and remaining coverage gaps. The shared
suite tests rendering semantics, not complete equivalence with historical
BRL.GLMax2D behaviour.

## Historical benchmark (affected by the Retina viewport bug)

Build the existing benchmark with `-ud max2d_gl`; no SDL environment variables
are needed. The GL timing adapter uses a monotonic OS clock, and records the
actual GL renderer string.

[Initial capture](../benchmarks/results/2026-09-21-opengl.csv): 20 warmup frames,
120 measured frames, release ARM64, macOS 15.7.4, Apple M4 Max, NotoSans-Regular.ttf
from the existing imgui module. All twelve two-window resource cycles completed
with empty closed-context frame registries.

| Workload | Median frame ms | Submissions/frame |
| --- | ---: | ---: |
| 4,096 sprites, separate textures | 8.207 | 4,096 |
| Same sprites, atlas | 0.245 | 4 |
| Eight ALPHA target composites | 0.651 | 16 |
| Eight SOLID target composites | 0.599 | 16 |

Two adjacent atlas edits upload 648 source pixels per frame, as with SDL. These
are individual captures; different window/compositor pacing makes direct timing
rankings against the prior SDL/Metal run unreliable. Repeated measurements and
GPU profiling are needed before claiming comparative speedups. Read the benchmark
methodology for memory and counter limitations.

## Retina regression

The initial tests assumed window dimensions equalled backing dimensions and
missed a Retina viewport bug: a 640×480 point
window could have a 1280×960 drawable, while the backend used 640×480 for its GL
viewport. This produced a half-sized scene in the lower-left corner. The macOS
backing-size query fixes the viewport, scissor, native overlays and readback.

Build the regression as a HiDPI GUI application, not just a console executable:

```sh
./bin/bmk makeapp -r -t gui -hi -o /private/tmp/max2d-gl-hidpi mod/max2d.mod/tests/gl_hidpi.bmx
/private/tmp/max2d-gl-hidpi.app/Contents/MacOS/max2d-gl-hidpi retina
```

The optional `retina` argument requires a backing width greater than the window
width, preventing an accidental 1× run from counting as Retina validation. On the
development display it reports a 640×480 window and 1280×960 drawable. Pixel
checks cover both letterbox bars, the far-right scene edge, rectangle scale,
a top-right native overlay, window-to-virtual input mapping and target switching.
The GUI Retina test passed; `examples/gl_hello.bmx` was rebuilt with `-t gui -hi`.
The earlier benchmark capture predates this fix and used the incorrect viewport
on Retina. Treat its timings as historical only; it did not render the intended
full-window workload. Console builds can also receive a Retina drawable.
The `lowdpi` test argument explicitly requests a one-pixel-per-point macOS GL
surface and checks 640×480 rendering with the same pixel assertions.

## Window-management regression

`tests/gl_window_management.bmx` exercises repeated resize/position requests,
live settings, viewport updates, virtual mouse conversion, GL context identity,
texture retention and render-image retention. `tests/brl_gl_window_management.bmx`
checks direct legacy canvas operations and image rendering after reselection.
Both passed on macOS and in the Windows 11 Parallels VM. On Linux ARM64 under
GNOME/Xwayland, the new Max2D test passes with Parallels acceleration, including
growing, shrinking, restoring the original size, and drawing at both window edges.
The render-target/blend and mipmap suites also pass. Legacy BRL compatibility passes
with `LIBGL_ALWAYS_SOFTWARE=1`; its image readback still fails with this VM's
accelerated driver. Do not interpret the software-renderer pass as accelerated
legacy validation. Native X11 sessions, mixed-DPI monitor transitions and
attached-widget management remain unvalidated.

## Runtime exclusive regression

`tests/gl_fullscreen.bmx` changes to an enumerated display mode, checks actual
display pixels/rate, and tests windowed/exclusive/borderless round trips. It verifies
GL context identity, texture names, translucent render-image pixels, input conversion,
window geometry and desktop-mode restoration. Focus loss uses application hiding on
macOS and minimization on Windows; both must release the display and restore the
requested mode and retained resources on return. Exclusive close must restore the
desktop. macOS additionally checks capture release and application presentation options.

The regression passed on macOS Retina (1920x1200 at 120 Hz) and Windows 11 Parallels
(1280x1024 at 120 Hz), along with borderless and legacy BRL.GLMax2D window-management
tests. Multiple monitors, unplugging a captured display, failed native restoration,
and physical Windows GPUs remain unvalidated. Linux runtime exclusive fullscreen remains
unsupported; EWMH borderless fullscreen is validated under GNOME/Xwayland. The example queries modes after window creation; legacy native GL
mode-list semantics and startup-exclusive paths are unchanged.


The borderless regression also passes on Linux ARM64 GNOME/Xwayland with VM
acceleration. Its native helper independently checks the fullscreen property and
RandR monitor bounds, and checks that the original sizing hints return on exit.

## Shader packages and effect parity

Import `Max2D.GLEffects` for ABI 1–5 packages with desktop GLSL assets, including
`CreateColorMatrixEffect`, `CreateDistortionEffect` and `CreateGradedDistortionEffect`. The shared `Max2D.ShaderEffects` module owns package
schemas and parameters. Contexts cache compiled programs by package identity;
closing a context releases them. Existing packages need regeneration/embedding
to include the GLSL 1.20 asset. Two-texture packages include displacement,
dissolve, texture masks and transformed/shared maps. ABI 5 also supports three
images in a single pass, including textured normal/specular lighting.

Build `examples/color_matrix.bmx` with `-ud max2d_gl` for the interactive
original/contrast/sepia comparison. `examples/coordinate_effects.bmx` and
`examples/graded_distortion.bmx` also accept `-ud max2d_gl`. See [shader packages](shader-packages.md)
for generation and support checks. The complete effects gallery and all focused
shader/map examples accept the same build flag. The linear HDR scene also offers
an OpenGL SDR presentation path. Actual HDR window presentation is SDL GPU-only.

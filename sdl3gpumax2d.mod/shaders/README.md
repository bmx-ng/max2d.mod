# Rebuilding the embedded shaders

Keep ordinary sprite and triangle rendering equivalent in `draw.metal`, `draw.vert`/`draw.frag` and `draw.hlsl`. Their uniforms
are a vertex transform and fragment flags for coverage, source premultiplication,
alpha testing and destination premultiplication. Bindings follow
[SDL_CreateGPUShader](https://wiki.libsdl.org/SDL3/SDL_CreateGPUShader).

Compile all seven Vulkan assets and validate the binaries with glslang and SPIRV-Tools, then regenerate the embedded header. Run from this directory with Python 3 installed.

```sh
sh compile.sh
```

`embed.py` embeds those SPIR-V files and the Metal source into `../shaders.h`.
Metal source is compiled by the OS when the GPU device is created.

On Windows, build `compile.cpp` with the SDK's MinGW compiler and `-ld3dcompiler`,
then run the resulting tool with `draw.hlsl` and `../shaders_dxbc.h` as arguments.
It compiles shader model 5.1 DXBC with SDL's register-space conventions. Commit
sources, SPIR-V assets and both generated headers together. No build tool or
runtime shader-cross library is required by applications.

`compactMain` / `compact.vert` expands each 64-byte affine rectangle record into
six vertices. Its storage buffer is at Metal buffer(1), GLSL set 0 binding 0,
and HLSL t0 space0. The shared vertex transform stays at uniform slot 0.
The native buffer stores both representations in drawing order; compact records
are aligned to 64 bytes. The first-vertex offset selects their storage-buffer
index. Keep this layout in sync with Core's rectangle records and the C recorder.

## Metal and Vulkan compact shapes

The compact vertex shader recognises a shape record by float 10 equal to -1.
Ordinary sprites use zero. Floats 0–5 describe the affine quad including
the coverage fringe. Floats 6–9 hold local half-width, half-height, radius
and coverage half-width. Float 11 holds the inset stroke width or zero for
a fill. Floats 12–15 retain the normal colour. When sharing a glyph texture
the native batcher must leave these shape parameters intact.

Metal and Vulkan advertise this extension. Other shaders continue
to receive ordinary sprites and tessellated geometry. After Metal-only edits,
run `python3 embed.py` in this directory to regenerate `shaders.h`.

## Metal and Vulkan per-instance clipping

The optional INSTANCE_CLIPS variant reuses the same bindings. In the mapped
upload only, float 10 holds the absolute index of a ushort4 in the storage
buffer. A negative index identifies a rounded shape. The table follows the
geometry and stores left, top, exclusive right and exclusive bottom in
physical pixels. The first index is always positive and exactly representable
within the native upload limit. The vertex stage reads the rectangle and
passes it flat to the fragment stage. Ordinary pipelines and effects keep
their existing records and stage interfaces.

## Metal and Vulkan multi-texture batching

MULTI_TEXTURE also defines INSTANCE_CLIPS. Eight fragment textures and
matching samplers occupy slots 0–7. The first two uniform components
carry coverage and premultiplication masks. The remaining components
preserve the ordinary blend flags. Unused bindings repeat slot zero.

In the mapped upload, the magnitude of float 10 is now
`clipIndex * 8 + textureSlot + 1`. The bias preserves the rounded-shape
sign for slot zero. Index zero skips the clip table and uses the hardware
scissor alone. Even at 262144 units of 32 bytes and one 8-byte rectangle
per 64-byte instance, the encoded integer stays below 2^24. Keep the
array sizes and decoding in sync with TEXTURE_SLOTS in glue.c.


Vulkan binds each sampler separately at set 2, bindings 0 through 7. The
fragment shader computes texture gradients before choosing a slot so that
mip selection is defined even when neighbouring instances choose different
images. No descriptor indexing extension is needed. The vertex shader reads
the clip table as pairs of unsigned 32-bit words to preserve all four edges.

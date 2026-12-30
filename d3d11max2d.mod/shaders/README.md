# D3D11 shaders

`draw.hlsl` contains the vertex/pixel shaders. `compile.cpp` is a Windows build
tool using D3DCompiler. Compile it with `g++ -static -ld3dcompiler`, then pass the
HLSL input and `draw_shaders.cpp` output paths. Commit the generated C++ source.

Applications link the bytecode directly and do not load D3DCompiler. The profiles
are vs_4_0 and ps_4_0, requiring Direct3D feature level 10.0 or higher.

The build tool compiles two quad vertex shaders and four quad pixel shaders. The
`INSTANCE_CLIP` variant reads an additional `R16G16B16A16_UINT` attribute
at offset 64. It passes the four physical edges without interpolation and
tests pixel centres in `SV_POSITION` against those bounds.

Both clipping paths support a `MULTI_TEXTURE` pixel shader. Textured instances
store the slot in `endAndStyle.w`, which rounded shapes use for border width.
The shader reads `options.x` and `options.z` as bit masks for coverage and
premultiplication. Slot 0 uses the least significant bit. Shader Model 4
requires literal resource indices, so each branch samples a fixed pair
of registers with UV gradients calculated before slot selection.

The triangle pipeline uses Max2D's eight-float XY/RGBA/UV format.
The compact pipeline uses one 16-float record per instance. Its vertex shader
expands a four-vertex strip using the vertex ID. The pixel shader uses the
rectangle's signed distance for antialiased fills and inset borders. D3D11 pixel centres do
not use D3D9's half-pixel adjustment. MASKBLEND uses shader discard at alpha 0.5.

Render images and mipmapped images store premultiplied RGBA. The pixel shader converts sampled premultiplied
colour to straight RGB before tinting, then premultiplies SOLID/MASK output when
writing another render image. ALPHA/LIGHT use source-alpha hardware blending.

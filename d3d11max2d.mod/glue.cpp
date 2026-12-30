#include <windows.h>
#include <map>
#include <string>
#include <max2d.mod/shadereffects.mod/package.h>
#include <max2d.mod/core.mod/blend.h>
#include <d3d11.h>
#include <d3d10.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <algorithm>
#include <vector>
#include <cstdint>
#include <limits>
extern const unsigned char m2d11_vertex_shader[],m2d11_pixel_shader[];
extern const size_t m2d11_vertex_shader_size,m2d11_pixel_shader_size;
extern const unsigned char m2d11_quad_vertex[],m2d11_quad_pixel[];
extern const size_t m2d11_quad_vertex_size,m2d11_quad_pixel_size;
extern const unsigned char m2d11_clip_vertex[],m2d11_clip_pixel[];
extern const size_t m2d11_clip_vertex_size,m2d11_clip_pixel_size;
extern const unsigned char m2d11_multi_pixel[],m2d11_multi_clip_pixel[];
extern const size_t m2d11_multi_pixel_size,m2d11_multi_clip_pixel_size;
struct M2D11Texture;
struct M2D11Package { ID3D11PixelShader *shader; int slots,abi,samplers; };
enum : unsigned { GeometrySlots=32, GeometryBudget=8*1024*1024 };
struct GeometrySlot {
 ID3D11Buffer *buffer;
 unsigned char *copy;
 UINT capacity,valid,churn,cooldown;
};
struct M2D11 {
 void *overlay;
 void (*releaseOverlay)(void *);
 GeometrySlot geometry[GeometrySlots];
 unsigned nextSlot,usedSlots,residentBytes;
 ID3D11Device *device;ID3D11DeviceContext *context;
 ID3D11PixelShader *multiPS,*multiClipPS;
 ID3D11VertexShader *clipVS;ID3D11PixelShader *clipPS;ID3D11InputLayout *clipLayout;
 ID3D11VertexShader *quadVS;ID3D11PixelShader *quadPS;ID3D11InputLayout *quadLayout;
 ID3D11VertexShader *vs;ID3D11PixelShader *ps;ID3D11InputLayout *layout;
 std::map<const void *,ID3D11PixelShader *> effects;
 ID3D11PixelShader *effect;
 float effectParameters[4];
 std::map<std::string,M2D11Package> packages;
 M2D11Package *package;
 M2D11Texture *auxiliary[4];
 /* Native material capacity; public package limits are unchanged. */
 float packageValues[M2D_NATIVE_PARAMETER_SLOTS*4];
 ID3D11Buffer *vertices,*settings,*packageModes,*packageParameters;UINT capacity;
 std::map<int,ID3D11BlendState *> customBlends;
 ID3D11BlendState *blends[5];ID3D11SamplerState *samplers[2];
 ID3D11RasterizerState *raster;ID3D11DepthStencilState *depth;
 int mipmaps;
	int coverage;
 int width,height,ox,oy;float sx,sy;D3D11_RECT clip;
};
struct M2D11Texture {
	ID3D11Texture2D *texture;
	ID3D11ShaderResourceView *view;
	ID3D11RenderTargetView *target;
	int filtered,mipmapped,mipDirty,coverage;
};
static char errorText[192];
static int fail(const char *message) { snprintf(errorText,sizeof(errorText),"%s",message); return 0; }
static int check(HRESULT hr,const char *operation){
 if(SUCCEEDED(hr))return 1;
 snprintf(errorText,sizeof(errorText),"%s failed (HRESULT 0x%08lx)",operation,(unsigned long)hr);return 0;
}
static int clamp(int x,int lo,int hi){return std::max(lo,std::min(hi,x));}
template<class T> static void release(T *&p){if(p){p->Release();p=nullptr;}}
extern "C" {
const char *m2d11_error(){return errorText;}
void **m2d11_overlay(M2D11 *c,M2D11Texture *target,int *view,void (*release)(void *)){
 if(c->releaseOverlay && c->releaseOverlay!=release)return nullptr;
 c->releaseOverlay=release;
 view[0]=c->clip.left;view[1]=c->clip.top;
 view[2]=c->clip.right-c->clip.left;view[3]=c->clip.bottom-c->clip.top;
 if(target)target->mipDirty=target->mipmapped;
 return &c->overlay;
}
void m2d11_close(M2D11 *c){
 if(!c)return;
 c->context->ClearState();
 if(c->overlay)c->releaseOverlay(c->overlay);
 for(auto &slot:c->geometry){release(slot.buffer);free(slot.copy);}
 for(auto &entry:c->packages) release(entry.second.shader);
 for(auto &entry:c->effects) release(entry.second);
 release(c->clipVS);release(c->clipPS);release(c->clipLayout);
 release(c->multiPS);release(c->multiClipPS);
 release(c->quadVS);release(c->quadPS);release(c->quadLayout);
 release(c->vs);release(c->ps);release(c->layout);release(c->vertices);release(c->settings);release(c->packageModes);release(c->packageParameters);
 for(auto &entry:c->customBlends)release(entry.second);
 for(auto &s:c->blends)release(s);for(auto &s:c->samplers)release(s);
 release(c->raster);release(c->depth);delete c;
}
int m2d11_blend(M2D11 *c,int mode) {
	if(mode>=1 && mode<=5) return 1;
	M2DBlend b;
	if(!m2d_blend_decode(mode,&b)) return 0;
	if(c->customBlends.count(mode)) return c->customBlends[mode]!=nullptr;
	static const D3D11_BLEND factors[]={D3D11_BLEND_ZERO,D3D11_BLEND_ZERO,D3D11_BLEND_ONE,D3D11_BLEND_SRC_COLOR,D3D11_BLEND_INV_SRC_COLOR,D3D11_BLEND_SRC_ALPHA,D3D11_BLEND_INV_SRC_ALPHA,D3D11_BLEND_DEST_COLOR,D3D11_BLEND_INV_DEST_COLOR,D3D11_BLEND_DEST_ALPHA,D3D11_BLEND_INV_DEST_ALPHA};
	static const D3D11_BLEND_OP ops[]={D3D11_BLEND_OP_ADD,D3D11_BLEND_OP_ADD,D3D11_BLEND_OP_SUBTRACT,D3D11_BLEND_OP_REV_SUBTRACT,D3D11_BLEND_OP_MIN,D3D11_BLEND_OP_MAX};
	D3D11_BLEND_DESC desc={};
	auto &r=desc.RenderTarget[0];
	r.RenderTargetWriteMask=D3D11_COLOR_WRITE_ENABLE_ALL;
	r.BlendEnable=TRUE;
	r.SrcBlend=factors[b.src];
	r.DestBlend=factors[b.dst];
	r.BlendOp=ops[b.op];
	r.SrcBlendAlpha=factors[b.srcAlpha];
	r.DestBlendAlpha=factors[b.dstAlpha];
	r.BlendOpAlpha=ops[b.opAlpha];
	ID3D11BlendState *state=nullptr;
	c->device->CreateBlendState(&desc,&state);
	c->customBlends[mode]=state;
	return state!=nullptr;
}
void *m2d11_open(ID3D11Device *device,ID3D11DeviceContext *context){
 M2D11 *c=new M2D11();c->device=device;c->context=context;
 UINT support=0;
 const UINT required=D3D11_FORMAT_SUPPORT_TEXTURE2D|D3D11_FORMAT_SUPPORT_SHADER_SAMPLE|D3D11_FORMAT_SUPPORT_RENDER_TARGET|D3D11_FORMAT_SUPPORT_MIP_AUTOGEN;
 c->mipmaps=SUCCEEDED(device->CheckFormatSupport(DXGI_FORMAT_R8G8B8A8_UNORM,&support))&&(support&required)==required;
	support=0;
	const UINT coverageRequired=D3D11_FORMAT_SUPPORT_TEXTURE2D|D3D11_FORMAT_SUPPORT_SHADER_SAMPLE;
	c->coverage=SUCCEEDED(device->CheckFormatSupport(DXGI_FORMAT_R8_UNORM,&support))&&(support&coverageRequired)==coverageRequired;
 HRESULT hr=device->CreateVertexShader(m2d11_vertex_shader,m2d11_vertex_shader_size,nullptr,&c->vs);
 if(SUCCEEDED(hr))hr=device->CreatePixelShader(m2d11_pixel_shader,m2d11_pixel_shader_size,nullptr,&c->ps);
 D3D11_INPUT_ELEMENT_DESC input[]={
  {"POSITION",0,DXGI_FORMAT_R32G32_FLOAT,0,0,D3D11_INPUT_PER_VERTEX_DATA,0},
  {"COLOR",0,DXGI_FORMAT_R32G32B32A32_FLOAT,0,8,D3D11_INPUT_PER_VERTEX_DATA,0},
  {"TEXCOORD",0,DXGI_FORMAT_R32G32_FLOAT,0,24,D3D11_INPUT_PER_VERTEX_DATA,0}};
 if(SUCCEEDED(hr))hr=device->CreateInputLayout(input,3,m2d11_vertex_shader,m2d11_vertex_shader_size,&c->layout);
 D3D11_BUFFER_DESC buffer={};buffer.ByteWidth=48;buffer.Usage=D3D11_USAGE_DYNAMIC;buffer.BindFlags=D3D11_BIND_CONSTANT_BUFFER;buffer.CPUAccessFlags=D3D11_CPU_ACCESS_WRITE;
 if(SUCCEEDED(hr))hr=device->CreateBuffer(&buffer,nullptr,&c->settings);
 D3D11_RASTERIZER_DESC raster={};raster.FillMode=D3D11_FILL_SOLID;raster.CullMode=D3D11_CULL_NONE;raster.DepthClipEnable=TRUE;raster.ScissorEnable=TRUE;
 if(SUCCEEDED(hr))hr=device->CreateRasterizerState(&raster,&c->raster);
 D3D11_DEPTH_STENCIL_DESC depth={};depth.DepthEnable=FALSE;depth.DepthWriteMask=D3D11_DEPTH_WRITE_MASK_ZERO;depth.DepthFunc=D3D11_COMPARISON_ALWAYS;
 if(SUCCEEDED(hr))hr=device->CreateDepthStencilState(&depth,&c->depth);
 for(int b=1;b<=5&&SUCCEEDED(hr);++b){
  D3D11_BLEND_DESC desc={};auto &r=desc.RenderTarget[0];r.RenderTargetWriteMask=D3D11_COLOR_WRITE_ENABLE_ALL;
  r.BlendEnable=b>=3;r.BlendOp=r.BlendOpAlpha=D3D11_BLEND_OP_ADD;
  r.SrcBlend=b==5?D3D11_BLEND_DEST_COLOR:D3D11_BLEND_SRC_ALPHA;
  r.DestBlend=b==5?D3D11_BLEND_ZERO:(b==4?D3D11_BLEND_ONE:D3D11_BLEND_INV_SRC_ALPHA);
  r.SrcBlendAlpha=b==3?D3D11_BLEND_ONE:D3D11_BLEND_ZERO;r.DestBlendAlpha=b==3?D3D11_BLEND_INV_SRC_ALPHA:D3D11_BLEND_ONE;
  hr=device->CreateBlendState(&desc,&c->blends[b-1]);
 }
 for(int i=0;i<2&&SUCCEEDED(hr);++i){
  D3D11_SAMPLER_DESC s={};s.Filter=i?D3D11_FILTER_MIN_MAG_MIP_LINEAR:D3D11_FILTER_MIN_MAG_MIP_POINT;
  s.AddressU=s.AddressV=s.AddressW=D3D11_TEXTURE_ADDRESS_CLAMP;s.MaxAnisotropy=1;s.ComparisonFunc=D3D11_COMPARISON_NEVER;s.MaxLOD=D3D11_FLOAT32_MAX;
  hr=device->CreateSamplerState(&s,&c->samplers[i]);
 }
 if(!check(hr,"Create D3D11 rendering pipeline")){m2d11_close(c);return nullptr;}
 return c;
}
// Bytecode keys are immutable embedded assets. Every native device owns its shaders.
void *m2d11_create_image_effect(M2D11 *c,const void *code,size_t size) {
 if(!c||!code||!size) return nullptr;
 auto found=c->effects.find(code);
 if(found!=c->effects.end()) return found->second;
 ID3D11PixelShader *shader=nullptr;
 if(!check(c->device->CreatePixelShader(code,size,nullptr,&shader),"Create image effect")) return nullptr;
 c->effects[code]=shader;
 return shader;
}
void *m2d11_package_shader(M2D11 *c,M2DPackage *p) {
 if(!c||!p||!p->d3d11)return nullptr;
 if(p->slots<1||p->slots>M2D_NATIVE_PARAMETER_SLOTS || p->samplers<1 || p->samplers>5 ||
    (p->samplers>3 && p->abi!=M2D_NATIVE_MATERIAL_ABI) ||
    (p->abi==M2D_NATIVE_MATERIAL_ABI && p->slots<p->samplers-1)) {
  fail("Invalid native shader texture layout");return nullptr;
 }
 auto found=c->packages.find(p->key);
 if(found!=c->packages.end())return &found->second;
 // Package-only uniform buffers are allocated once, on first use.
 D3D11_BUFFER_DESC buffer={};buffer.ByteWidth=16;buffer.Usage=D3D11_USAGE_DYNAMIC;
 buffer.BindFlags=D3D11_BIND_CONSTANT_BUFFER;buffer.CPUAccessFlags=D3D11_CPU_ACCESS_WRITE;
 if(!c->packageModes&&!check(c->device->CreateBuffer(&buffer,nullptr,&c->packageModes),"Create package modes"))return nullptr;
 buffer.ByteWidth=M2D_NATIVE_PARAMETER_SLOTS*16;
 if(!c->packageParameters&&!check(c->device->CreateBuffer(&buffer,nullptr,&c->packageParameters),"Create package parameters"))return nullptr;
 ID3D11PixelShader *shader=nullptr;
 if(!check(c->device->CreatePixelShader(p->d3d11,p->d3d11Size,nullptr,&shader),"Create package shader"))return nullptr;
 M2D11Package entry={shader,p->slots,p->abi,p->samplers};
 return &c->packages.emplace(p->key,entry).first->second;
}
static void select_package(M2D11 *c,M2D11Package *p,const float *values,M2D11Texture **textures,int count) {
 c->package=p;c->effect=p->shader;
 memcpy(c->packageValues,values,p->slots*16);
 int modes=p->abi==M2D_NATIVE_MATERIAL_ABI?p->samplers-1:
     ((p->abi==5 || p->abi==M2D_NATIVE_LIGHTING_ABI)?2:(p->abi>=3?1:0));
 for(int i=0;i<4;i++) {
  M2D11Texture *texture=i<count?textures[i]:nullptr;
  c->auxiliary[i]=texture;
  if(i>=modes) continue;
  float *mode=c->packageValues+(p->slots-modes+i)*4;
  mode[0]=texture&&texture->coverage?1.f:0.f;
  mode[1]=texture&&(texture->target||texture->mipmapped)?1.f:0.f;
 }
}
int m2d11_select_texture_set(M2D11 *c,M2D11Package *p,const float *values,M2D11Texture **textures,int count) {
 if(!p || !values || count<0 || count>4 || count!=p->samplers-1)
  return fail("Texture count does not match native shader");
 for(int i=0;i<count;i++) if(!textures[i]) return fail("Missing native effect texture");
 select_package(c,p,values,textures,count);
 return 1;
}
void m2d11_select_package_effect(M2D11 *c,M2D11Package *p,const float *values,M2D11Texture *second,M2D11Texture *third) {
 M2D11Texture *textures[]={second,third};
 select_package(c,p,values,textures,third?2:(second?1:0));
}
void m2d11_select_image_effect(M2D11 *c,ID3D11PixelShader *shader,float x,float y,float z,float w) {
 if(!c) return;
 c->package=nullptr;memset(c->auxiliary,0,sizeof(c->auxiliary));c->effect=shader;
 c->effectParameters[0]=x;c->effectParameters[1]=y;c->effectParameters[2]=z;c->effectParameters[3]=w;
}
void m2d11_texture_size(M2D11 *c,int *width,int *height) {
	// The graphics driver requires feature level 10.0 or later.
	*width=*height=c->device->GetFeatureLevel()>=D3D_FEATURE_LEVEL_11_0 ? D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION : D3D10_REQ_TEXTURE2D_U_OR_V_DIMENSION;
}
int m2d11_render_image(M2D11 *c,int width,int height) {
	UINT support=0;
	const UINT required=D3D11_FORMAT_SUPPORT_TEXTURE2D|D3D11_FORMAT_SUPPORT_SHADER_SAMPLE|D3D11_FORMAT_SUPPORT_RENDER_TARGET|D3D11_FORMAT_SUPPORT_BLENDABLE;
	return SUCCEEDED(c->device->CheckFormatSupport(DXGI_FORMAT_R8G8B8A8_UNORM,&support))&&(support&required)==required;
}
int m2d11_float_target_supported(M2D11 *c,int bits) {
	if(bits!=16 && bits!=32) return 0;
	UINT support=0;
	const UINT required=D3D11_FORMAT_SUPPORT_TEXTURE2D|D3D11_FORMAT_SUPPORT_SHADER_SAMPLE|D3D11_FORMAT_SUPPORT_RENDER_TARGET|D3D11_FORMAT_SUPPORT_BLENDABLE;
	DXGI_FORMAT format=bits==16?DXGI_FORMAT_R16G16B16A16_FLOAT:DXGI_FORMAT_R32G32B32A32_FLOAT;
	return SUCCEEDED(c->device->CheckFormatSupport(format,&support))&&(support&required)==required;
}
int m2d11_compressed_supported(M2D11 *c,int compression) {
	if(compression!=1 && compression!=3) return 0;
	DXGI_FORMAT format=compression==1?DXGI_FORMAT_BC1_UNORM:DXGI_FORMAT_BC3_UNORM;
	UINT support=0;
	const UINT required=D3D11_FORMAT_SUPPORT_TEXTURE2D|D3D11_FORMAT_SUPPORT_SHADER_SAMPLE|D3D11_FORMAT_SUPPORT_MIP;
	return SUCCEEDED(c->device->CheckFormatSupport(format,&support))&&(support&required)==required;
}
int m2d11_float_supported(M2D11 *c,int bits) {
	if(bits!=16 && bits!=32) return 0;
	UINT support=0;
	const UINT required=D3D11_FORMAT_SUPPORT_TEXTURE2D|D3D11_FORMAT_SUPPORT_SHADER_SAMPLE;
	DXGI_FORMAT format=bits==16?DXGI_FORMAT_R16G16B16A16_FLOAT:DXGI_FORMAT_R32G32B32A32_FLOAT;
	return SUCCEEDED(c->device->CheckFormatSupport(format,&support))&&(support&required)==required;
}
int m2d11_supplied_supported(M2D11 *c,int coverage,int bits) {
	DXGI_FORMAT format=bits==16?DXGI_FORMAT_R16G16B16A16_FLOAT:bits==32?DXGI_FORMAT_R32G32B32A32_FLOAT:coverage?DXGI_FORMAT_R8_UNORM:DXGI_FORMAT_R8G8B8A8_UNORM;
	UINT support=0;
	const UINT required=D3D11_FORMAT_SUPPORT_TEXTURE2D|D3D11_FORMAT_SUPPORT_SHADER_SAMPLE|D3D11_FORMAT_SUPPORT_MIP;
	return SUCCEEDED(c->device->CheckFormatSupport(format,&support))&&(support&required)==required;
}
int m2d11_coverage_supported(M2D11 *c) {
	return c->coverage;
}
int m2d11_coverage(M2D11Texture *t) {
	return t->coverage;
}
int m2d11_mipmaps(M2D11 *c){return c->mipmaps;}
void m2d11_dirty(M2D11Texture *t){if(t&&t->mipmapped)t->mipDirty=1;}
ID3D11RenderTargetView *m2d11_target(M2D11Texture *t){return t->target;}
void m2d11_destroy(M2D11Texture *t){if(t){release(t->target);release(t->view);release(t->texture);delete t;}}
void *m2d11_create(M2D11 *c,int w,int h,int flags,int target,int coverage,int floatBits,int levels,int compression){
	if(compression && (target || !levels || (w%4) || (h%4) || !m2d11_compressed_supported(c,compression))) {
		check(E_NOTIMPL,"Compressed texture request unsupported");
		return nullptr;
	}
	if(floatBits && ((target && !m2d11_float_target_supported(c,floatBits)) || ((flags&4) && !levels) || !m2d11_float_supported(c,floatBits))) {
		check(E_NOTIMPL,"Floating-point texture request unsupported");
		return nullptr;
	}
	M2D11Texture *t=new M2D11Texture();
	t->filtered=(flags&2)!=0;
	// Only automatically generated chains use premultiplied storage.
	t->mipmapped=(flags&4)!=0 && !levels;
	t->mipDirty=t->mipmapped;
	t->coverage=coverage&&c->coverage&&!target&&!t->mipmapped&&!floatBits;
 if(t->mipmapped&&!c->mipmaps){delete t;check(E_NOTIMPL,"Automatic RGBA mipmaps unsupported");return nullptr;}
	D3D11_TEXTURE2D_DESC d={};
	d.Width=w;
	d.Height=h;
	d.ArraySize=1;
	d.MipLevels=levels?levels:t->mipmapped?0:1;
	d.Format=compression==1?DXGI_FORMAT_BC1_UNORM:compression==3?DXGI_FORMAT_BC3_UNORM:floatBits==16?DXGI_FORMAT_R16G16B16A16_FLOAT:floatBits==32?DXGI_FORMAT_R32G32B32A32_FLOAT:t->coverage?DXGI_FORMAT_R8_UNORM:DXGI_FORMAT_R8G8B8A8_UNORM;
	d.SampleDesc.Count=1;
 d.Usage=D3D11_USAGE_DEFAULT;d.BindFlags=D3D11_BIND_SHADER_RESOURCE|((target||t->mipmapped)?D3D11_BIND_RENDER_TARGET:0);
 d.MiscFlags=t->mipmapped?D3D11_RESOURCE_MISC_GENERATE_MIPS:0;
 HRESULT hr=c->device->CreateTexture2D(&d,nullptr,&t->texture);
 if(SUCCEEDED(hr))hr=c->device->CreateShaderResourceView(t->texture,nullptr,&t->view);
 if(SUCCEEDED(hr)&&target)hr=c->device->CreateRenderTargetView(t->texture,nullptr,&t->target);
 if(SUCCEEDED(hr)&&target){float zero[4]={};c->context->ClearRenderTargetView(t->target,zero);}
 if(!check(hr,"Create image texture")){m2d11_destroy(t);return nullptr;}return t;
}
int m2d11_update_level(M2D11 *c,M2D11Texture *t,int level,const unsigned char *pixels,int pitch) {
	ID3D11ShaderResourceView *empty[8]={};
	c->context->PSSetShaderResources(0,8,empty);
	c->context->UpdateSubresource(t->texture,level,nullptr,pixels,pitch,0);
	return check(c->device->GetDeviceRemovedReason(),"Upload supplied mip level");
}
/* pixels starts at the upload region; x/y locate it in the destination. */
int m2d11_update(M2D11 *c,M2D11Texture *t,const unsigned char *pixels,int pitch,int x,int y,int w,int h){
 ID3D11ShaderResourceView *empty[8]={};c->context->PSSetShaderResources(0,8,empty);
 D3D11_BOX box={(UINT)x,(UINT)y,0,(UINT)(x+w),(UINT)(y+h),1};
 // Filter premultiplied pixels so transparent RGB cannot bleed into lower levels.
 // Keep the caller's CPU pixmap straight-alpha, and convert only the dirty region.
 const unsigned char *source=pixels;
 std::vector<unsigned char> converted;
 if(t->mipmapped){
  converted.resize(size_t(w)*h*4);
  for(int row=0;row<h;++row)for(int col=0;col<w;++col){
   const auto in=source+row*pitch+col*4;auto out=converted.data()+(size_t(row)*w+col)*4;
   for(int k=0;k<3;++k)out[k]=(in[k]*in[3]+127)/255;out[3]=in[3];
  }
  source=converted.data();pitch=w*4;
 }
 c->context->UpdateSubresource(t->texture,0,&box,source,pitch,0);
 m2d11_dirty(t);
 return check(c->device->GetDeviceRemovedReason(),"Upload image");
}
int m2d11_view(M2D11 *c,int width,int height,int ox,int oy,int vw,int vh,float sx,float sy,int x,int y,int w,int h){
 c->width=width;c->height=height;c->ox=ox;c->oy=oy;c->sx=sx;c->sy=sy;
 c->clip.left=clamp(ox+(int)floor(x*sx),ox,ox+vw);c->clip.top=clamp(oy+(int)floor(y*sy),oy,oy+vh);
 c->clip.right=w?clamp(ox+(int)ceil((x+w)*sx),ox,ox+vw):c->clip.left;
 c->clip.bottom=h?clamp(oy+(int)ceil((y+h)*sy),oy,oy+vh):c->clip.top;return 1;
}
// Only the compact renderer requests this pipeline. Legacy triangle-only
// contexts keep their existing shader and effect ABI.
int m2d11_quads(M2D11 *c) {
 if(c->quadLayout)return 1;
 D3D11_INPUT_ELEMENT_DESC attributes[]={
  {"TEXCOORD",0,DXGI_FORMAT_R32G32B32A32_FLOAT,0,0,D3D11_INPUT_PER_INSTANCE_DATA,1},
  {"TEXCOORD",1,DXGI_FORMAT_R32G32B32A32_FLOAT,0,16,D3D11_INPUT_PER_INSTANCE_DATA,1},
  {"TEXCOORD",2,DXGI_FORMAT_R32G32B32A32_FLOAT,0,32,D3D11_INPUT_PER_INSTANCE_DATA,1},
  {"COLOR",0,DXGI_FORMAT_R32G32B32A32_FLOAT,0,48,D3D11_INPUT_PER_INSTANCE_DATA,1},
  {"TEXCOORD",3,DXGI_FORMAT_R16G16B16A16_UINT,0,64,D3D11_INPUT_PER_INSTANCE_DATA,1}};
 HRESULT hr=c->device->CreateVertexShader(m2d11_quad_vertex,m2d11_quad_vertex_size,nullptr,&c->quadVS);
 if(SUCCEEDED(hr))hr=c->device->CreatePixelShader(m2d11_quad_pixel,m2d11_quad_pixel_size,nullptr,&c->quadPS);
 if(SUCCEEDED(hr))hr=c->device->CreateInputLayout(attributes,4,m2d11_quad_vertex,m2d11_quad_vertex_size,&c->quadLayout);
 if(SUCCEEDED(hr))hr=c->device->CreateVertexShader(m2d11_clip_vertex,m2d11_clip_vertex_size,nullptr,&c->clipVS);
 if(SUCCEEDED(hr))hr=c->device->CreatePixelShader(m2d11_clip_pixel,m2d11_clip_pixel_size,nullptr,&c->clipPS);
 if(SUCCEEDED(hr))hr=c->device->CreateInputLayout(attributes,5,m2d11_clip_vertex,m2d11_clip_vertex_size,&c->clipLayout);
 if(SUCCEEDED(hr))hr=c->device->CreatePixelShader(m2d11_multi_pixel,m2d11_multi_pixel_size,nullptr,&c->multiPS);
 if(SUCCEEDED(hr))hr=c->device->CreatePixelShader(m2d11_multi_clip_pixel,m2d11_multi_clip_pixel_size,nullptr,&c->multiClipPS);
 if(FAILED(hr)){
  release(c->multiPS);release(c->multiClipPS);
  release(c->quadVS);release(c->quadPS);release(c->quadLayout);
  release(c->clipVS);release(c->clipPS);release(c->clipLayout);
 }
 return check(hr,"Create rectangle pipeline");
}
// The caller owns the clip stream, so a device replacement cannot lose
// pending bounds. Each span captures the same integer scissor used by RS.
struct QuadClip { uint16_t left,top,right,bottom; };
static_assert(sizeof(QuadClip)==8,"Unexpected clip layout");
int m2d11_save_clip(M2D11 *c,QuadClip *clips,int first,int end) {
 if(c->effect || c->package)return 0;
 auto r=c->clip;
 std::fill(clips+first,clips+end,QuadClip{uint16_t(r.left),uint16_t(r.top),uint16_t(r.right),uint16_t(r.bottom)});
 return 1;
}

// The union is safe if every edge a primitive crosses is also an edge
// of the union. Otherwise keep the union as a coarse hardware scissor
// and enforce each original rectangle in the shader.
static bool planClips(M2D11 *c,const QuadClip *clips,int count,const float *v,D3D11_RECT &bounds) {
 bounds={c->width,c->height,0,0};
 bool uniform=true;
 for(int i=0;i<count;++i){
  const QuadClip &r=clips[i];
  if(std::memcmp(&r,clips,sizeof(r)))uniform=false;
  if(r.left>=r.right || r.top>=r.bottom)continue;
  bounds.left=std::min<LONG>(bounds.left,r.left);
  bounds.top=std::min<LONG>(bounds.top,r.top);
  bounds.right=std::max<LONG>(bounds.right,r.right);
  bounds.bottom=std::max<LONG>(bounds.bottom,r.bottom);
 }
 if(uniform)return false;
 for(int i=0;i<count;++i,v+=16){
  const QuadClip &r=clips[i];
  if(r.left>=r.right || r.top>=r.bottom || v[3]!=0 || v[4]!=0 || v[2]<0 || v[5]<0)return true;
  const float x=c->ox+v[0]*c->sx,y=c->oy+v[1]*c->sy;
  if((r.left!=bounds.left && x<r.left) || (r.top!=bounds.top && y<r.top) ||
     (r.right!=bounds.right && x+v[2]*c->sx>r.right) ||
     (r.bottom!=bounds.bottom && y+v[5]*c->sy>r.bottom))return true;
 }
 return false;
}

// Match submissions by order, but only reuse bytes after an exact comparison.
// Textures, uniforms, scissors and pipeline state are rebound by draw().
static void dropGeometry(M2D11 *c,GeometrySlot &s){
 c->residentBytes-=s.capacity;
 release(s.buffer);
 free(s.copy);
 s=GeometrySlot{};
}
void m2d11_geometry_frame(M2D11 *c){
 if(!c)return;
 for(unsigned i=c->nextSlot;i<c->usedSlots;++i)dropGeometry(c,c->geometry[i]);
 c->usedSlots=c->nextSlot;
 c->nextSlot=0;
}
void m2d11_geometry_reset(M2D11 *c){
 if(!c)return;
 // Remove the immediate context's reference to the last bound buffer.
 ID3D11Buffer *empty=nullptr;
 UINT zero=0;
 c->context->IASetVertexBuffers(0,1,&empty,&zero,&zero);
 c->nextSlot=0;
 m2d11_geometry_frame(c);
}
int m2d11_geometry_size(M2D11 *c){return c?c->residentBytes:0;}

static void writeRecords(unsigned char *out,const float *data,const QuadClip *clips,UINT first,UINT end,UINT stride){
 if(!clips){
  memcpy(out+first*stride,reinterpret_cast<const unsigned char *>(data)+first*stride,(end-first)*stride);
  return;
 }
 for(UINT i=first;i<end;++i){
  memcpy(out+i*stride,data+i*16,64);
  memcpy(out+i*stride+64,clips+i,8);
 }
}

// Shared DISCARD buffer for streaming draws and packed partial uploads.
static bool reserveStream(M2D11 *c,UINT bytes){
 if(bytes<=c->capacity)return true;
 D3D11_BUFFER_DESC d={};
 d.ByteWidth=std::max(bytes,UINT(65536));
 d.Usage=D3D11_USAGE_DYNAMIC;
 d.BindFlags=D3D11_BIND_VERTEX_BUFFER;
 d.CPUAccessFlags=D3D11_CPU_ACCESS_WRITE;
 ID3D11Buffer *next=nullptr;
 if(!check(c->device->CreateBuffer(&d,nullptr,&next),"Create vertex buffer"))return false;
 release(c->vertices);
 c->vertices=next;
 c->capacity=d.ByteWidth;
 return true;
}

// DEFAULT buffers preserve untouched bytes across UpdateSubresource calls.
// Streaming and clipped clears use a separate dynamic DISCARD buffer.
static ID3D11Buffer *residentGeometry(M2D11 *c,const float *data,const QuadClip *clips,
                                      UINT count,UINT stride,bool adaptive,long long *metrics){
 if(c->nextSlot>=GeometrySlots)return nullptr;
 auto &s=c->geometry[c->nextSlot++];
 c->usedSlots=std::max(c->usedSlots,c->nextSlot);
 if(s.cooldown){--s.cooldown;return nullptr;}
 const UINT bytes=count*stride;
 if(s.capacity<bytes){
  unsigned churn=s.churn;
  dropGeometry(c,s);
  if(bytes>GeometryBudget/2-c->residentBytes)return nullptr;
  s.copy=static_cast<unsigned char *>(malloc(bytes));
  if(!s.copy)return nullptr;
  D3D11_BUFFER_DESC desc={};
  desc.ByteWidth=bytes;desc.Usage=D3D11_USAGE_DEFAULT;desc.BindFlags=D3D11_BIND_VERTEX_BUFFER;
  if(FAILED(c->device->CreateBuffer(&desc,nullptr,&s.buffer))){dropGeometry(c,s);return nullptr;}
  s.capacity=bytes;c->residentBytes+=bytes;s.churn=churn;
 }
 struct Range {UINT first,end;};
 Range ranges[12];
 UINT n=0,changed=0;
 const auto src=reinterpret_cast<const unsigned char *>(data);
 if(!s.valid){
  changed=count;
 }else if(clips || bytes>s.valid || memcmp(s.copy,src,bytes)){
  for(UINT i=0;i<count;++i){
   auto record=s.copy+i*stride;
   if((i+1)*stride<=s.valid &&
      (clips ? !memcmp(record,data+i*16,64) && !memcmp(record+64,clips+i,8)
             : !memcmp(record,src+i*stride,stride)))continue;
   // Merge nearby edits rather than issuing a driver call for every quad.
   if(n && i<=ranges[n-1].end+2){
    changed+=i+1-ranges[n-1].end;
    ranges[n-1].end=i+1;
   }else{
    if(n==12){changed=count;break;}
    ranges[n++]={i,i+1};
    ++changed;
   }
  }
 }
 if(changed*3>=count*2){
  if(adaptive && ++s.churn>=3){
   dropGeometry(c,s);
   s.cooldown=8;
   return nullptr;
  }
  ranges[0]={0,count};n=1;changed=count;
 }else s.churn=0;
 // Several UpdateSubresource calls on a busy vertex buffer can each
 // require driver staging. Map once and let the GPU scatter the edits.
 // Keep one or two local updates direct. If the stream buffer is
 // unavailable, use the same direct path without changing the mirror.
 bool packed=adaptive && n>=3 && reserveStream(c,changed*stride);
 D3D11_MAPPED_SUBRESOURCE mapped;
 if(packed && FAILED(c->context->Map(c->vertices,0,D3D11_MAP_WRITE_DISCARD,0,&mapped)))packed=false;
 UINT offset=0;
 for(UINT i=0;i<n;++i){
  auto r=ranges[i];
  writeRecords(s.copy,data,clips,r.first,r.end,stride);
  D3D11_BOX box={r.first*stride,0,0,r.end*stride,1,1};
  if(packed){
   memcpy(static_cast<unsigned char *>(mapped.pData)+offset,s.copy+box.left,box.right-box.left);
   offset+=box.right-box.left;
  }else c->context->UpdateSubresource(s.buffer,0,&box,s.copy+box.left,0,0);
 }
 if(packed){
  c->context->Unmap(c->vertices,0);
  offset=0;
  for(UINT i=0;i<n;++i){
   auto r=ranges[i];
   UINT end=offset+(r.end-r.first)*stride;
   D3D11_BOX box={offset,0,0,end,1,1};
   c->context->CopySubresourceRegion(s.buffer,0,r.first*stride,0,0,c->vertices,0,&box);
   offset=end;
  }
 }
 s.valid=bytes;
 metrics[1]+=changed*stride;
 if(clips)metrics[4]+=changed*8;
 // Count host transfers, excluding the device-local copies.
 metrics[7]+=(packed?1:n);
 metrics[8]+=bytes-changed*stride;
 if(!n)++metrics[9];
 return s.buffer;
}

static int draw(M2D11 *c,ID3D11RenderTargetView *target,M2D11Texture *t,int blend,const float *v,int count,bool pixels,bool outputPremult,long long *metrics=nullptr,bool quad=false,const QuadClip *clips=nullptr,M2D11Texture **sources=nullptr,int slots=0,int retention=0){
 if(count<=0)return 1;
 if(slots && (!quad || !sources || slots<2 || slots>8 || c->effect))return check(E_INVALIDARG,"Quad texture table");
 D3D11_RECT scissor=c->clip;
 const bool clipped=clips && planClips(c,clips,count,v,scissor);
 if(scissor.right<=scissor.left || scissor.bottom<=scissor.top)return 1;
 UINT stride=clipped?72:quad?64:32;
 if(c->width<=0||c->height<=0||!m2d11_blend(c,blend)||count>0x7fffffff/stride)return check(E_INVALIDARG,"Draw arguments");
 UINT bytes=count*stride;
 auto ctx=c->context;D3D11_MAPPED_SUBRESOURCE mapped;
 auto bounds=clipped?clips:nullptr;
 auto buffer=retention?residentGeometry(c,v,bounds,count,stride,retention==2,metrics):nullptr;
 if(!buffer){
  if(!reserveStream(c,bytes))return 0;
  buffer=c->vertices;
  if(!check(ctx->Map(buffer,0,D3D11_MAP_WRITE_DISCARD,0,&mapped),"Map vertices"))return 0;
  writeRecords(static_cast<unsigned char *>(mapped.pData),v,bounds,0,count,stride);
  ctx->Unmap(buffer,0);
  if(metrics){
   metrics[1]+=bytes;
   if(clipped)metrics[4]+=8*count;
   metrics[7]++;
   if(retention)metrics[10]++;
  }
 }
	float settings[]={
		2*(pixels?1:c->sx)/c->width,-2*(pixels?1:c->sy)/c->height,
		pixels?-1.f:2.f*c->ox/c->width-1,pixels?1.f:1-2.f*c->oy/c->height,
		t?(t->coverage?2.f:1.f):0.f,blend==1?1.f:0.f,
		t&&(t->target||t->mipmapped)?1.f:0.f,outputPremult&&blend<=2?1.f:0.f,
        c->effectParameters[0],c->effectParameters[1],c->effectParameters[2],c->effectParameters[3]
	};
 // The multi-texture shader reads coverage and premultiplication as slot masks.
 if(slots){
  unsigned coverage=0,premult=0;
  for(int i=0;i<slots;++i){
   if(sources[i]->coverage)coverage|=1u<<i;
   if(sources[i]->target||sources[i]->mipmapped)premult|=1u<<i;
  }
  settings[4]=float(coverage);settings[6]=float(premult);
 }
 if(clipped){
  settings[8]=2.f/c->width;settings[9]=-2.f/c->height;
  settings[10]=-1.f;settings[11]=1.f;
 }
 if(!check(ctx->Map(c->settings,0,D3D11_MAP_WRITE_DISCARD,0,&mapped),"Map settings"))return 0;
 memcpy(mapped.pData,settings,sizeof(settings));ctx->Unmap(c->settings,0);
 UINT offset=0;ctx->IASetVertexBuffers(0,1,&buffer,&stride,&offset);ctx->IASetInputLayout(clipped?c->clipLayout:quad?c->quadLayout:c->layout);
 ctx->IASetPrimitiveTopology(quad?D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP:D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
 ctx->VSSetShader(clipped?c->clipVS:quad?c->quadVS:c->vs,nullptr,0);auto ps=clipped?c->clipPS:quad?c->quadPS:c->ps;
 if(slots)ps=clipped?c->multiClipPS:c->multiPS;
 ctx->PSSetShader(!pixels&&c->effect?c->effect:ps,nullptr,0);ctx->GSSetShader(nullptr,nullptr,0);ctx->HSSetShader(nullptr,nullptr,0);ctx->DSSetShader(nullptr,nullptr,0);
 ctx->VSSetConstantBuffers(0,1,&c->settings);ctx->PSSetConstantBuffers(0,1,&c->settings);
 if(c->package&&!pixels) {
  float mode[]={t&&t->coverage?1.f:0.f,settings[6],settings[5],settings[7]};
  if(!check(ctx->Map(c->packageModes,0,D3D11_MAP_WRITE_DISCARD,0,&mapped),"Map package modes"))return 0;
  memcpy(mapped.pData,mode,sizeof(mode));ctx->Unmap(c->packageModes,0);
  if(!check(ctx->Map(c->packageParameters,0,D3D11_MAP_WRITE_DISCARD,0,&mapped),"Map package parameters"))return 0;
  memcpy(mapped.pData,c->packageValues,c->package->slots*16);ctx->Unmap(c->packageParameters,0);
  ID3D11Buffer *buffers[]={c->packageModes,c->packageParameters};ctx->PSSetConstantBuffers(0,2,buffers);
 }
 // Unbind the previous source before making it a destination, and bind the
 // new destination before sampling a texture that was previously a target.
 ID3D11ShaderResourceView *empty[8]={};ctx->PSSetShaderResources(0,8,empty);
 ctx->OMSetRenderTargets(1,&target,nullptr);
 int generated=0;
 ID3D11ShaderResourceView *views[8]={};
 ID3D11SamplerState *filters[8]={};
 const int bindings=slots?slots:(c->package&&!pixels?5:1);
 for(int i=0;i<bindings;++i){
  auto texture=slots?sources[i]:(i?c->auxiliary[i-1]:t);
  if(texture&&texture->mipmapped&&texture->mipDirty){ctx->GenerateMips(texture->view);texture->mipDirty=0;++generated;}
  views[i]=texture?texture->view:nullptr;
  filters[i]=c->samplers[texture?texture->filtered:0];
 }
 ctx->PSSetShaderResources(0,bindings,views);
 ctx->PSSetSamplers(0,bindings,filters);
 if(metrics&&slots){metrics[5]++;metrics[6]+=slots;}
 ctx->OMSetBlendState(blend<=5?c->blends[blend-1]:c->customBlends[blend],nullptr,0xffffffff);ctx->OMSetDepthStencilState(c->depth,0);
 D3D11_VIEWPORT viewport={0,0,(float)c->width,(float)c->height,0,1};ctx->RSSetViewports(1,&viewport);ctx->RSSetState(c->raster);ctx->RSSetScissorRects(1,&scissor);
 if(metrics){metrics[0]++;if(quad)metrics[2]+=count;if(clipped)metrics[3]++;}
 if(quad)ctx->DrawInstanced(4,count,0,0);else ctx->Draw(count,0);
 return check(c->device->GetDeviceRemovedReason(),"Draw triangles")?1+generated:0;
}
int m2d11_submit(M2D11 *c,ID3D11RenderTargetView *target,M2D11Texture *t,int blend,const float *v,int count,int premult,long long *metrics,int quad,const QuadClip *clips,M2D11Texture **sources,int slots,int retention){
 if(quad&&!m2d11_quads(c))return 0;
 return draw(c,target,t,blend,v,count,false,premult!=0,metrics,quad!=0,clips,sources,slots,retention);
}
int m2d11_clear(M2D11 *c,ID3D11RenderTargetView *target,int bars,int r,int g,int b,float a,int br,int bg,int bb,int premult){
 float rgba[]={r/255.f,g/255.f,b/255.f,a};
 if(premult)for(int i=0;i<3;++i)rgba[i]*=a;
 if(bars){float bar[]={br/255.f,bg/255.f,bb/255.f,1};c->context->ClearRenderTargetView(target,bar);}
 if(c->clip.right<=c->clip.left||c->clip.bottom<=c->clip.top)return 1;
 if(c->clip.left==0&&c->clip.top==0&&c->clip.right==c->width&&c->clip.bottom==c->height){c->context->ClearRenderTargetView(target,rgba);return check(c->device->GetDeviceRemovedReason(),"Clear");}
 float w=(float)c->width,h=(float)c->height,R=rgba[0],G=rgba[1],B=rgba[2];
 float v[]={0,0,R,G,B,a,0,0,w,0,R,G,B,a,0,0,w,h,R,G,B,a,0,0,0,0,R,G,B,a,0,0,w,h,R,G,B,a,0,0,0,h,R,G,B,a,0,0};
 return draw(c,target,nullptr,2,v,6,true,false);
}
int m2d11_read(M2D11 *c,ID3D11RenderTargetView *target,int x,int y,int w,int h,unsigned char *pixels,int pitch,int premult){
 ID3D11Resource *resource=nullptr;target->GetResource(&resource);ID3D11Texture2D *back=nullptr;
 HRESULT hr=resource->QueryInterface(__uuidof(ID3D11Texture2D),(void **)&back);release(resource);
 if(!check(hr,"Readback resource"))return 0;
 D3D11_TEXTURE2D_DESC d;back->GetDesc(&d);
 if(x<0||y<0||w<=0||h<=0||x>(int)d.Width-w||y>(int)d.Height-h){release(back);return check(E_INVALIDARG,"Readback bounds");}
 d.Width=w;d.Height=h;d.MipLevels=1;d.ArraySize=1;d.Usage=D3D11_USAGE_STAGING;d.CPUAccessFlags=D3D11_CPU_ACCESS_READ;d.BindFlags=0;d.MiscFlags=0;
 ID3D11Texture2D *copy=nullptr;hr=c->device->CreateTexture2D(&d,nullptr,&copy);
 if(FAILED(hr)){release(back);return check(hr,"Readback staging texture");}
 D3D11_BOX box={(UINT)x,(UINT)y,0,(UINT)(x+w),(UINT)(y+h),1};c->context->CopySubresourceRegion(copy,0,0,0,0,back,0,&box);release(back);
 D3D11_MAPPED_SUBRESOURCE map;hr=c->context->Map(copy,0,D3D11_MAP_READ,0,&map);
 if(SUCCEEDED(hr)){
  for(int row=0;row<h;++row){auto out=pixels+row*pitch;memcpy(out,(unsigned char *)map.pData+row*map.RowPitch,w*4);for(int col=0;col<w;++col){auto px=out+col*4;if(premult){for(int k=0;k<3;++k)px[k]=px[3]?std::min(255,(px[k]*255+px[3]/2)/px[3]):0;}else px[3]=255;}}
  c->context->Unmap(copy,0);
 }
 release(copy);return check(hr,"Map readback");
}
static float decode_half(uint16_t value) {
	int exponent=(value>>10)&31;
	int mantissa=value&1023;
	float result;
	if(!exponent) result=std::ldexp(float(mantissa),-24);
	else if(exponent==31) result=mantissa?std::numeric_limits<float>::quiet_NaN():std::numeric_limits<float>::infinity();
	else result=std::ldexp(float(1024+mantissa),exponent-25);
	return value&32768?-result:result;
}
int m2d11_read_float(M2D11 *c,M2D11Texture *t,float *pixels) {
	D3D11_TEXTURE2D_DESC d;
	t->texture->GetDesc(&d);
	bool half=d.Format==DXGI_FORMAT_R16G16B16A16_FLOAT;
	if(!half && d.Format!=DXGI_FORMAT_R32G32B32A32_FLOAT) return check(E_INVALIDARG,"Float readback format");
	d.MipLevels=1;
	d.Usage=D3D11_USAGE_STAGING;
	d.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
	d.BindFlags=0;
	d.MiscFlags=0;
	ID3D11Texture2D *copy=nullptr;
	HRESULT hr=c->device->CreateTexture2D(&d,nullptr,&copy);
	if(FAILED(hr)) return check(hr,"Float readback staging texture");
	c->context->CopySubresourceRegion(copy,0,0,0,0,t->texture,0,nullptr);
	D3D11_MAPPED_SUBRESOURCE mapped;
	hr=c->context->Map(copy,0,D3D11_MAP_READ,0,&mapped);
	if(SUCCEEDED(hr)) {
		for(UINT y=0;y<d.Height;++y) {
			const unsigned char *row=(const unsigned char *)mapped.pData+(size_t)y*mapped.RowPitch;
			float *output=pixels+(size_t)y*d.Width*4;
			for(UINT x=0;x<d.Width;++x) {
				float *p=output+x*4;
				if(half) {
					uint16_t channels[4];
					memcpy(channels,row+x*8,8);
					for(int k=0;k<4;++k) p[k]=decode_half(channels[k]);
				} else memcpy(p,row+x*16,16);
				for(int k=0;k<3;++k) p[k]=p[3]!=0?p[k]/p[3]:0;
			}
		}
		c->context->Unmap(copy,0);
	}
	release(copy);
	return check(hr,"Float readback mapping") && check(c->device->GetDeviceRemovedReason(),"Float readback");
}

}

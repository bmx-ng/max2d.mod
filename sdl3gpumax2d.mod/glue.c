/* Native SDL GPU command recording. zlib/libpng licence. */
#include <SDL3/SDL.h>
#include <max2d.mod/shadereffects.mod/package.h>
#include <max2d.mod/core.mod/blend.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "shaders.h"
#include "shaders_dxbc.h"

typedef struct GPUContext GPUContext;
typedef struct GPUImageEffect GPUImageEffect;
typedef struct GPUBlendPipeline {
	int blend,kind,compact;
	SDL_GPUGraphicsPipeline *pipeline;
	struct GPUBlendPipeline *next;
} GPUBlendPipeline;
struct GPUImageEffect {
	GPUContext *owner;
	char *key;
	Uint32 parameterBytes;
	int samplers,mergeable;
	SDL_GPUShader *fragment;
	GPUBlendPipeline *pipelines;
	GPUImageEffect *next;
};
typedef struct {
	GPUContext *owner;
	Uint64 serial;
	int whiteX,whiteY; /* Centre of a verified 2x2 opaque coverage block, or zero. */
	SDL_GPUTexture *texture;
	int width,height,target,coverage,filtered;
	/* Known opaque prefix, including partially filled scroll scratch images. */
	int opaqueW,opaqueH;
	int levels,automatic,dirty,bytesPerUnit,kind,requiresSampling;
	SDL_GPUSampler *sampler;
} GPUFrame;
typedef struct {
	GPUFrame *destination,*source;
	int blend,first,count,generate,compact,batchEnd,instanceSafe;
	Uint8 slot,textureCount,hasClips,opaqueClear;
	SDL_GPUGraphicsPipeline *pipeline;
	SDL_Rect clip;
	float transform[4];
	GPUImageEffect *effect;
	union { float small[4]; size_t offset; } effectParameters;
} GPUDraw;
enum BatchBoundary {
	JOIN_DRAW, BREAK_TARGET, BREAK_TEXTURE, BREAK_BLEND, BREAK_CLIP,
	BREAK_TRANSFORM, BREAK_GEOMETRY, BREAK_EFFECT, BREAK_MIPMAP, BREAK_FLUSH
};
enum { VULKAN_DEFAULT_LIMIT=32, VULKAN_MAX_LIMIT=128 };
struct GPUContext {
	/* Vulkan submits to a single SDL graphics queue per device. */
	SDL_GPUFence *pending[VULKAN_MAX_LIMIT];
	int limit,tracked,peak;
	Uint64 submissions,checkpoints,checkpointNs;
	SDL_GPUDevice *device;
	SDL_Window *window;
	GPUFrame *backbuffer,*white,*effectTextures[4];
	SDL_GPUShader *vertex,*fragment,*compactVertex,*clipVertex,*clipFragment,*multiVertex,*multiFragment;
	SDL_GPUGraphicsPipeline *clipPipelines[4][6],*multiPipelines[4][6];
	int instanceClips,clipUnavailable,multiTexture,multiUnavailable;
	Uint64 clipBytes,clipDraws,multiDraws,textureSlots;
	SDL_GPUGraphicsPipeline *pipelines[4][6];
	SDL_GPUGraphicsPipeline *compactPipelines[4][6];
	SDL_GPUSampler *samplers[2][32];
	GPUBlendPipeline *customBlends;
	GPUImageEffect *imageEffects,*selectedEffect;
 /* Native sixteen-light groups use 109 vectors; public package limits are unchanged. */
	float effectParameters[M2D_NATIVE_PARAMETER_SLOTS*4];
	unsigned char *effectData;
	size_t effectDataCount,effectDataCapacity;
	SDL_GPUBuffer *vertices;
	SDL_GPUTransferBuffer *upload;
	Uint32 bufferSize;
	int retainGeometry,adaptiveGeometry,fullStreams,bypassStreams;
	Uint64 geometryBypasses;
	unsigned char *resident,*staging;
	Uint32 residentSize,residentCapacity;
	Uint64 reusedBytes,skippedUploads;
	GPUDraw *draws;
	int drawCount,drawCapacity;
	Uint64 drawsIssued,drawsMerged,recordNs;
	int timeRecords,solidBatching,clipBatching,metal,packedShaders;
	Uint64 samplerBinds,scissorSets;
	Uint64 nextSerial,lastTarget,lastImage;
	Uint64 textureChanges,targetChanges,geometryUploads,geometryBytes;
	Uint64 breaks[BREAK_FLUSH+1];
	float *data;
	int vertexCount,vertexCapacity;
	float transform[4];
	SDL_Rect clip;
	int sync;
	int vkCopies,tracePresent,directEnabled;
	GPUFrame *display; /* borrowed until either image is written */
	Uint64 copiedRegions;
	int windowKind;
	SDL_GPUSwapchainComposition composition;
};
static int fail(const char *message) { SDL_SetError("Max2D SDL GPU: %s",message); return 0; }
/* With a claimed window SDL Vulkan recycles completed command buffers on
   presentation or a fence wait. Polling fence status alone does not recycle
   them. Retire a prefix at a time so the GPU can continue on the newer half. */
static void retire_commands(GPUContext *c,int count) {
	for(int i=0;i<count;++i) SDL_ReleaseGPUFence(c->device,c->pending[i]);
	c->tracked-=count;
	memmove(c->pending,c->pending+count,c->tracked*sizeof(*c->pending));
}
static int wait_prefix(GPUContext *c,int count) {
	Uint64 start=SDL_GetTicksNS();
	if(!SDL_WaitForGPUFences(c->device,true,&c->pending[count-1],1)) return 0;
	c->checkpointNs+=SDL_GetTicksNS()-start;
	++c->checkpoints;
	retire_commands(c,count);
	return 1;
}
static SDL_GPUCommandBuffer *acquire_command(GPUContext *c) {
	if(c->limit && c->tracked>=c->limit && !wait_prefix(c,(c->tracked+1)/2)) return NULL;
	return SDL_AcquireGPUCommandBuffer(c->device);
}
static int submit_command(GPUContext *c,SDL_GPUCommandBuffer *cmd) {
	if(!c->limit) return SDL_SubmitGPUCommandBuffer(cmd);
	SDL_GPUFence *fence=SDL_SubmitGPUCommandBufferAndAcquireFence(cmd);
	if(!fence) return 0;
	c->pending[c->tracked++]=fence;
	++c->submissions;
	if(c->tracked>c->peak) c->peak=c->tracked;
	return 1;
}
int m2d_gpu_limit(GPUContext *c,int limit) {
	if(!c->limit) return fail("Submission limits require a Vulkan device");
	if(limit<1 || limit>VULKAN_MAX_LIMIT) return fail("Expected a submission limit from 1 to 128");
	if(c->tracked>limit && !wait_prefix(c,c->tracked-limit)) return 0;
	c->limit=limit;
	c->peak=c->tracked;
	return 1;
}
void m2d_gpu_queue_stats(GPUContext *c,Sint64 *out) {
	out[0]=c->limit; out[1]=c->tracked; out[2]=c->peak;
	out[3]=c->submissions; out[4]=c->checkpoints; out[5]=c->checkpointNs;
}
static int flush(GPUContext *c);
static void release_frame(GPUFrame *f) {
	if(!f) return;
	SDL_ReleaseGPUTexture(f->owner->device,f->texture);
	free(f);
}
/* Private format codes shared with TextureKind in the BlitzMax wrapper. */
static SDL_GPUTextureFormat texture_format(int kind) {
	switch(kind) {
	case 0:
		return SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM;
	case 1:
		return SDL_GPU_TEXTUREFORMAT_R8_UNORM;
	case 2:
		return SDL_GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT;
	case 3:
		return SDL_GPU_TEXTUREFORMAT_R32G32B32A32_FLOAT;
	case 4:
		return SDL_GPU_TEXTUREFORMAT_BC1_RGBA_UNORM;
	case 5:
		return SDL_GPU_TEXTUREFORMAT_BC3_RGBA_UNORM;
	default:
		return SDL_GPU_TEXTUREFORMAT_INVALID;
	}
}
int m2d_gpu_support(GPUContext *c,int kind,int renderable) {
	SDL_GPUTextureFormat format=texture_format(kind);
	SDL_GPUTextureUsageFlags usage=SDL_GPU_TEXTUREUSAGE_SAMPLER;
	if(renderable) usage|=SDL_GPU_TEXTUREUSAGE_COLOR_TARGET;
	return SDL_GPUTextureSupportsFormat(c->device,format,SDL_GPU_TEXTURETYPE_2D,usage);
}
static int ensure_pipelines(GPUContext *c,int kind);
int m2d_gpu_target_support(GPUContext *c,int kind) {
	return (kind==0 || kind==2 || kind==3) && m2d_gpu_support(c,kind,1) && ensure_pipelines(c,kind);
}
static GPUFrame *create_frame(GPUContext *c,int w,int h,int target,int kind,int filtered,int automatic,int levels) {
	/* SDL GPU uses a portable 16384 limit for two-dimensional textures. */
	if(w<=0 || h<=0 || w>16384 || h>16384) { fail("Texture dimensions exceed SDL GPU limits"); return NULL; }
	if(target && !m2d_gpu_target_support(c,kind)) return NULL;
	if(automatic) {
		levels=1;
		for(int size=w>h?w:h;size>1;size/=2) ++levels;
	}
	if(!levels) levels=1;
	if(levels>32) { fail("Too many mip levels"); return NULL; }
	if(!c->samplers[filtered][levels-1]) {
		SDL_GPUSamplerCreateInfo sampler={0};
		sampler.min_filter=sampler.mag_filter=filtered?SDL_GPU_FILTER_LINEAR:SDL_GPU_FILTER_NEAREST;
		sampler.mipmap_mode=filtered?SDL_GPU_SAMPLERMIPMAPMODE_LINEAR:SDL_GPU_SAMPLERMIPMAPMODE_NEAREST;
		sampler.address_mode_u=sampler.address_mode_v=sampler.address_mode_w=SDL_GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE;
		sampler.max_lod=(float)(levels-1);
		c->samplers[filtered][levels-1]=SDL_CreateGPUSampler(c->device,&sampler);
		if(!c->samplers[filtered][levels-1]) return NULL;
	}
	SDL_GPUTextureCreateInfo info={0};
	info.type=SDL_GPU_TEXTURETYPE_2D;
	info.format=texture_format(kind);
	info.usage=SDL_GPU_TEXTUREUSAGE_SAMPLER|((target||automatic)?SDL_GPU_TEXTUREUSAGE_COLOR_TARGET:0);
	info.width=w;
	info.height=h;
	info.layer_count_or_depth=1;
	info.num_levels=levels;
	SDL_GPUTexture *texture=SDL_CreateGPUTexture(c->device,&info);
	if(!texture) return NULL;
	GPUFrame *f=calloc(1,sizeof(*f));
	if(!f) { SDL_ReleaseGPUTexture(c->device,texture); fail("Out of memory"); return NULL; }
	f->owner=c;
	f->serial=++c->nextSerial;
	f->texture=texture;
	f->width=w;
	f->height=h;
	f->target=target;
	f->kind=kind;
	f->coverage=kind==1;
	f->bytesPerUnit=kind==1?1:(kind==2 || kind==4)?8:(kind==3 || kind==5)?16:4;
	f->filtered=filtered;
	f->levels=levels;
	f->automatic=automatic;
	f->dirty=automatic;
	f->sampler=c->samplers[filtered][levels-1];
	if(target) {
		SDL_GPUCommandBuffer *cmd=acquire_command(c);
		if(!cmd) { release_frame(f); return NULL; }
		SDL_GPUColorTargetInfo colour={0};
		colour.texture=texture;
		colour.load_op=SDL_GPU_LOADOP_CLEAR;
		colour.store_op=SDL_GPU_STOREOP_STORE;
		SDL_GPURenderPass *pass=SDL_BeginGPURenderPass(cmd,&colour,1,NULL);
		if(!pass) { SDL_CancelGPUCommandBuffer(cmd); release_frame(f); return NULL; }
		SDL_EndGPURenderPass(pass);
		if(!submit_command(c,cmd)) { release_frame(f); return NULL; }
	}
	return f;
}
/* Coverage pages already contain white ink. Track its position without
 * reserving atlas space or changing any texels. A whole 2x2 block keeps
 * linear sampling opaque even with small UV interpolation errors. */
static void coverage_white(GPUFrame *f,const unsigned char *pixels,int pitch,int x,int y,int w,int h) {
	if(f->whiteX) {
		if(x>f->whiteX || y>f->whiteY || x+w<f->whiteX || y+h<f->whiteY) return;
		f->whiteX=0;
	}
	if(w<2) return;
	for(int j=1;j<h;j++) {
		const unsigned char *row=pixels+(size_t)j*pitch;
		const unsigned char *end=row+w-1;
		while(row<end && (row=memchr(row,255,(size_t)(end-row)))) {
			if(row[1]==255 && row[-pitch]==255 && row[1-pitch]==255) {
				f->whiteX=x+w-(int)(end-row);
				f->whiteY=y+j;
				return;
			}
			row++;
		}
	}
}
/* The borrowed image and the SDR window have equal dimensions and opaque
 * pixels. Preserve the readable window before an independent write to either. */
static int preserve_window(GPUContext *c) {
	GPUFrame *f=c->display;
	if(!f) return 1;
	SDL_GPUCommandBuffer *cmd=acquire_command(c);
	if(!cmd) return 0;
	SDL_GPUCopyPass *pass=SDL_BeginGPUCopyPass(cmd);
	if(!pass) { SDL_CancelGPUCommandBuffer(cmd); return 0; }
	SDL_GPUTextureLocation src={f->texture,0,0,0,0,0};
	SDL_GPUTextureLocation dst={c->backbuffer->texture,0,0,0,0,0};
	SDL_CopyGPUTextureToTexture(pass,&src,&dst,f->width,f->height,1,false);
	SDL_EndGPUCopyPass(pass);
	if(!submit_command(c,cmd)) return 0;
	c->display=NULL;
	return 1;
}

int m2d_gpu_update_level(GPUFrame *f,const unsigned char *pixels,int pitch,int level,int x,int y,int w,int h) {
	GPUContext *c=f->owner;
	if(!flush(c)) return 0;
	if(f==c->display && !preserve_window(c)) return 0;
	if(f->target) { f->requiresSampling=1; f->opaqueW=0; }
	/* One storage unit is a pixel, or a 4x4 block for BC formats. */
	int bpp=f->bytesPerUnit;
	/* Bundled SDL Metal uploads use destination width as the row stride.
	 * Pack tightly there; D3D12 benefits from its 256-byte upload alignment. */
	int block=f->kind>=4?4:1;
	int rows=(h+block-1)/block;
	Uint64 packedRow=(Uint64)((w+block-1)/block)*bpp;
	Uint64 row=packedRow;
	if(SDL_strcmp(SDL_GetGPUDeviceDriver(c->device),"direct3d12")==0) row=(row+255)&~(Uint64)255;
	if(row*rows>0xffffffffu) return fail("Upload is too large");
	SDL_GPUTransferBufferCreateInfo info={0};
	info.usage=SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD;
	info.size=(Uint32)(row*rows);
	SDL_GPUTransferBuffer *transfer=SDL_CreateGPUTransferBuffer(c->device,&info);
	if(!transfer) return 0;
	unsigned char *mapped=SDL_MapGPUTransferBuffer(c->device,transfer,false);
	if(!mapped) { SDL_ReleaseGPUTransferBuffer(c->device,transfer); return 0; }
	for(int yy=0;yy<rows;++yy) {
		unsigned char *output=mapped+yy*row;
		const unsigned char *input=pixels+(size_t)yy*pitch;
		if(f->automatic && !f->coverage) {
			for(int xx=0;xx<w;++xx) {
				for(int k=0;k<3;++k) output[xx*4+k]=(input[xx*4+k]*input[xx*4+3]+127)/255;
				output[xx*4+3]=input[xx*4+3];
			}
		} else memcpy(output,input,(size_t)packedRow);
	}
	SDL_UnmapGPUTransferBuffer(c->device,transfer);
	SDL_GPUCommandBuffer *cmd=acquire_command(c);
	if(!cmd) { SDL_ReleaseGPUTransferBuffer(c->device,transfer); return 0; }
	SDL_GPUCopyPass *pass=SDL_BeginGPUCopyPass(cmd);
	SDL_GPUTextureTransferInfo source={transfer,0,(Uint32)(row/bpp)*block,(Uint32)rows*block};
	SDL_GPUTextureRegion dest={0};
	dest.texture=f->texture;
	dest.mip_level=level;
	dest.x=x;
	dest.y=y;
	dest.w=w;
	dest.h=h;
	dest.d=1;
	/* Partial updates must retain untouched texels: do not cycle the texture. */
	SDL_UploadToGPUTexture(pass,&source,&dest,false);
	SDL_EndGPUCopyPass(pass);
	int ok=submit_command(c,cmd);
	SDL_ReleaseGPUTransferBuffer(c->device,transfer);
	if(ok && f->automatic) f->dirty=1;
	if(ok && f->coverage && !f->target && f->levels==1)
		coverage_white(f,pixels,pitch,x,y,w,h);
	return ok;
}
int m2d_gpu_update(GPUFrame *f,const unsigned char *pixels,int pitch,int x,int y,int w,int h) {
	return m2d_gpu_update_level(f,pixels,pitch,0,x,y,w,h);
}

void m2d_gpu_abandon(GPUContext *c) {
	if(c) c->drawCount=c->effectDataCount=c->vertexCount=0;
}
void m2d_gpu_close(GPUContext *c) {
	if(!c) return;
	if(c->device) {
		flush(c);
		SDL_WaitForGPUIdle(c->device);
		retire_commands(c,c->tracked);
		release_frame(c->backbuffer);
		release_frame(c->white);
		while(c->imageEffects) {
			GPUImageEffect *effect=c->imageEffects;
			c->imageEffects=effect->next;
			while(effect->pipelines) {
				GPUBlendPipeline *entry=effect->pipelines;
				effect->pipelines=entry->next;
				SDL_ReleaseGPUGraphicsPipeline(c->device,entry->pipeline);
				free(entry);
			}
			SDL_ReleaseGPUShader(c->device,effect->fragment);
			free(effect->key);
			free(effect);
		}
		while(c->customBlends) {
			GPUBlendPipeline *entry=c->customBlends;
			c->customBlends=entry->next;
			if(entry->pipeline) SDL_ReleaseGPUGraphicsPipeline(c->device,entry->pipeline);
			free(entry);
		}
		for(int kind=0;kind<4;++kind) for(int i=1;i<=5;++i) {
			if(c->pipelines[kind][i]) SDL_ReleaseGPUGraphicsPipeline(c->device,c->pipelines[kind][i]);
			if(c->compactPipelines[kind][i]) SDL_ReleaseGPUGraphicsPipeline(c->device,c->compactPipelines[kind][i]);
			if(c->multiPipelines[kind][i]) SDL_ReleaseGPUGraphicsPipeline(c->device,c->multiPipelines[kind][i]);
			if(c->clipPipelines[kind][i]) SDL_ReleaseGPUGraphicsPipeline(c->device,c->clipPipelines[kind][i]);
		}
		for(int i=0;i<2;++i) for(int level=0;level<32;++level) {
			if(c->samplers[i][level]) SDL_ReleaseGPUSampler(c->device,c->samplers[i][level]);
		}
		if(c->vertex) SDL_ReleaseGPUShader(c->device,c->vertex);
		if(c->compactVertex) SDL_ReleaseGPUShader(c->device,c->compactVertex);
		if(c->multiVertex) SDL_ReleaseGPUShader(c->device,c->multiVertex);
		if(c->multiFragment) SDL_ReleaseGPUShader(c->device,c->multiFragment);
		if(c->clipVertex) SDL_ReleaseGPUShader(c->device,c->clipVertex);
		if(c->clipFragment) SDL_ReleaseGPUShader(c->device,c->clipFragment);
		if(c->fragment) SDL_ReleaseGPUShader(c->device,c->fragment);
		if(c->vertices) SDL_ReleaseGPUBuffer(c->device,c->vertices);
		if(c->upload) SDL_ReleaseGPUTransferBuffer(c->device,c->upload);
		if(c->window) SDL_ReleaseWindowFromGPUDevice(c->device,c->window);
		SDL_DestroyGPUDevice(c->device);
	}
	free(c->draws);
	free(c->data);
	free(c->effectData);
	free(c->resident);
	free(c->staging);
	free(c);
}
static SDL_GPUShader *shader(GPUContext *c,int stage) {
	int clipped=stage>=3,multi=stage>=5;
	int fragment=stage==1 || stage==3 || stage==5,compact=stage==2 || stage==4 || stage==6;
	SDL_GPUShaderCreateInfo info={0};
	SDL_GPUShaderFormat formats=SDL_GetGPUShaderFormats(c->device);
	if(clipped && !(formats & (SDL_GPU_SHADERFORMAT_MSL|SDL_GPU_SHADERFORMAT_SPIRV))) return NULL;
	info.stage=fragment?SDL_GPU_SHADERSTAGE_FRAGMENT:SDL_GPU_SHADERSTAGE_VERTEX;
	info.num_uniform_buffers=1;
	info.num_storage_buffers=compact?1:0;
	info.num_samplers=fragment?(multi?8:1):0;
	if(formats & SDL_GPU_SHADERFORMAT_MSL) {
		info.format=SDL_GPU_SHADERFORMAT_MSL;
		info.code=(const Uint8 *)gpu_metal;
		info.code_size=sizeof(gpu_metal);
		info.entrypoint=fragment?"pixelMain":compact?"compactMain":"vertexMain";
		if(clipped) {
			static const char prefix[]="#define INSTANCE_CLIPS 1\n";
			static const char both[]="#define INSTANCE_CLIPS 1\n#define MULTI_TEXTURE 1\n";
			size_t n=multi?sizeof(both)-1:sizeof(prefix)-1;
			char source[sizeof(both)-1+sizeof(gpu_metal)];
			memcpy(source,multi?both:prefix,n);
			memcpy(source+n,gpu_metal,sizeof(gpu_metal));
			info.code=(const Uint8 *)source;
			info.code_size=n+sizeof(gpu_metal);
			return SDL_CreateGPUShader(c->device,&info);
		}
	} else if(formats & SDL_GPU_SHADERFORMAT_SPIRV) {
		info.format=SDL_GPU_SHADERFORMAT_SPIRV;
		// The stage IDs also select the descriptor layout in create_pipeline.
#define SPV(asset) do { info.code=asset; info.code_size=sizeof(asset); } while(0)
		switch(stage) {
		case 0: SPV(gpu_vert_spv); break;
		case 1: SPV(gpu_frag_spv); break;
		case 2: SPV(gpu_compact_spv); break;
		case 3: SPV(gpu_clip_frag_spv); break;
		case 4: SPV(gpu_clip_vert_spv); break;
		case 5: SPV(gpu_multi_frag_spv); break;
		case 6: SPV(gpu_multi_vert_spv); break;
		default: return NULL;
		}
#undef SPV
		info.entrypoint="main";
	} else {
		info.format=SDL_GPU_SHADERFORMAT_DXBC;
		info.code=fragment?gpu_fragment_dxbc:compact?gpu_compact_dxbc:gpu_vertex_dxbc;
		info.code_size=fragment?gpu_fragment_dxbc_size:compact?gpu_compact_dxbc_size:gpu_vertex_dxbc_size;
		info.entrypoint=fragment?"pixelMain":compact?"compactMain":"vertexMain";
	}
	return SDL_CreateGPUShader(c->device,&info);
}
static SDL_GPUGraphicsPipeline *create_pipeline(GPUContext *c,int kind,int compact,int blend,SDL_GPUShader *fragment) {
	if(compact && !c->compactVertex) {
		c->compactVertex=shader(c,2);
		if(!c->compactVertex) return NULL;
	}
	SDL_GPUVertexBufferDescription buffer={0,32,SDL_GPU_VERTEXINPUTRATE_VERTEX,0};
	SDL_GPUVertexAttribute attributes[3]={{0,0,SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2,0},{1,0,SDL_GPU_VERTEXELEMENTFORMAT_FLOAT4,8},{2,0,SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2,24}};
	SDL_GPUColorTargetDescription colour={0};
	colour.format=texture_format(kind);
	SDL_GPUColorTargetBlendState *b=&colour.blend_state;
	b->enable_blend=blend>=3;
	b->color_blend_op=SDL_GPU_BLENDOP_ADD;
	b->alpha_blend_op=SDL_GPU_BLENDOP_ADD;
	b->src_color_blendfactor=blend==5?SDL_GPU_BLENDFACTOR_DST_COLOR:SDL_GPU_BLENDFACTOR_ONE;
	b->dst_color_blendfactor=blend==3?SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA:blend==4?SDL_GPU_BLENDFACTOR_ONE:SDL_GPU_BLENDFACTOR_ZERO;
	b->src_alpha_blendfactor=blend==3?SDL_GPU_BLENDFACTOR_ONE:SDL_GPU_BLENDFACTOR_ZERO;
	b->dst_alpha_blendfactor=blend==3?SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA:SDL_GPU_BLENDFACTOR_ONE;
	M2DBlend custom;
	if(m2d_blend_decode(blend,&custom)) {
		static const SDL_GPUBlendFactor factors[]={SDL_GPU_BLENDFACTOR_ZERO,SDL_GPU_BLENDFACTOR_ZERO,SDL_GPU_BLENDFACTOR_ONE,SDL_GPU_BLENDFACTOR_SRC_COLOR,SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_COLOR,SDL_GPU_BLENDFACTOR_SRC_ALPHA,SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA,SDL_GPU_BLENDFACTOR_DST_COLOR,SDL_GPU_BLENDFACTOR_ONE_MINUS_DST_COLOR,SDL_GPU_BLENDFACTOR_DST_ALPHA,SDL_GPU_BLENDFACTOR_ONE_MINUS_DST_ALPHA};
		static const SDL_GPUBlendOp ops[]={SDL_GPU_BLENDOP_ADD,SDL_GPU_BLENDOP_ADD,SDL_GPU_BLENDOP_SUBTRACT,SDL_GPU_BLENDOP_REVERSE_SUBTRACT,SDL_GPU_BLENDOP_MIN,SDL_GPU_BLENDOP_MAX};
		b->src_color_blendfactor=factors[custom.src];
		b->dst_color_blendfactor=factors[custom.dst];
		b->color_blend_op=ops[custom.op];
		b->src_alpha_blendfactor=factors[custom.srcAlpha];
		b->dst_alpha_blendfactor=factors[custom.dstAlpha];
		b->alpha_blend_op=ops[custom.opAlpha];
	}
	SDL_GPUGraphicsPipelineCreateInfo pipeline={0};
	pipeline.vertex_shader=fragment==c->multiFragment?c->multiVertex:fragment==c->clipFragment?c->clipVertex:(compact?c->compactVertex:c->vertex);
	pipeline.fragment_shader=fragment;
	if(!compact) pipeline.vertex_input_state=(SDL_GPUVertexInputState){&buffer,1,attributes,3};
	pipeline.primitive_type=SDL_GPU_PRIMITIVETYPE_TRIANGLELIST;
	pipeline.rasterizer_state.fill_mode=SDL_GPU_FILLMODE_FILL;
	pipeline.target_info.color_target_descriptions=&colour;
	pipeline.target_info.num_color_targets=1;
	return SDL_CreateGPUGraphicsPipeline(c->device,&pipeline);
}
static SDL_GPUGraphicsPipeline *blend_pipeline(GPUContext *c,int kind,int compact,int blend) {
	if(blend>=1 && blend<=5) {
		SDL_GPUGraphicsPipeline **p=compact?c->compactPipelines[kind]:c->pipelines[kind];
		if(!p[blend]) p[blend]=create_pipeline(c,kind,compact,blend,c->fragment);
		return p[blend];
	}
	M2DBlend spec;
	if(!m2d_blend_decode(blend,&spec)) return NULL;
	for(GPUBlendPipeline *entry=c->customBlends;entry;entry=entry->next) {
		if(entry->blend==blend && entry->kind==kind && entry->compact==compact) return entry->pipeline;
	}
	GPUBlendPipeline *entry=calloc(1,sizeof(*entry));
	if(!entry) { fail("Out of memory"); return NULL; }
	entry->blend=blend;
	entry->kind=kind;
	entry->compact=compact;
	entry->pipeline=create_pipeline(c,kind,compact,blend,c->fragment);
	entry->next=c->customBlends;
	c->customBlends=entry;
	return entry->pipeline;
}

/* Optional modules supply shader packages. Native caches belong to this context;
 * the ordinary drawing shader and its uniforms are unchanged. */
void *m2d_gpu_image_effect(GPUContext *c,const char *key,const SDL_GPUShaderCreateInfo *info) {
	for(GPUImageEffect *effect=c->imageEffects;effect;effect=effect->next)
		if(strcmp(effect->key,key)==0) return effect;
	if(info->stage!=SDL_GPU_SHADERSTAGE_FRAGMENT || (info->num_samplers<1 || info->num_samplers>5) ||
		info->num_uniform_buffers!=2 || info->num_storage_buffers || info->num_storage_textures) {
		fail("Invalid image effect shader layout");
		return NULL;
	}
	GPUImageEffect *effect=calloc(1,sizeof(*effect));
	if(!effect) { fail("Out of memory"); return NULL; }
	effect->key=malloc(strlen(key)+1);
	if(!effect->key) { free(effect); fail("Out of memory"); return NULL; }
	strcpy(effect->key,key);
	effect->fragment=SDL_CreateGPUShader(c->device,info);
	if(!effect->fragment) { free(effect->key); free(effect); return NULL; }
	effect->owner=c;
	effect->parameterBytes=16;
	effect->samplers=info->num_samplers;
	effect->next=c->imageEffects;
	c->imageEffects=effect;
	return effect;
}
/* Packages use bounded float4 slots; built-ins retain 16-byte uniforms. */
void *m2d_gpu_image_effect_package(GPUContext *c,const char *key,const SDL_GPUShaderCreateInfo *info,int bytes,int mergeable) {
	if(bytes<16 || bytes>M2D_NATIVE_PARAMETER_SLOTS*16 || bytes%16 || bytes<(int)(info->num_samplers-1)*16) { fail("Invalid effect parameter size"); return NULL; }
	GPUImageEffect *effect=m2d_gpu_image_effect(c,key,info);
	if(effect) { effect->parameterBytes=(Uint32)bytes; effect->mergeable=mergeable; }
	return effect;
}
void *m2d_gpu_image_effect_sized(GPUContext *c,const char *key,const SDL_GPUShaderCreateInfo *info,int bytes) {
	return m2d_gpu_image_effect_package(c,key,info,bytes,0);
}
void m2d_gpu_select_package_effect(GPUContext *c,GPUImageEffect *effect,const float *parameters) {
	c->selectedEffect=effect;
	memset(c->effectTextures,0,sizeof(c->effectTextures));
	if(effect) memcpy(c->effectParameters,parameters,effect->parameterBytes);
}
/* Copy bindings and their sampling modes only after validating the whole set. */
int m2d_gpu_select_texture_set(GPUContext *c,GPUImageEffect *effect,const float *parameters,GPUFrame **textures,int count) {
    if(!effect || effect->owner!=c || !parameters || count<0 || count>4 ||
       count!=effect->samplers-1 || effect->parameterBytes<(Uint32)count*16)
        return fail("Texture count does not match native shader");
    for(int i=0;i<count;i++) if(!textures[i] || textures[i]->owner!=c)
        return fail("Invalid native effect texture");
    m2d_gpu_select_package_effect(c,effect,parameters);
    for(int i=0;i<count;i++) {
        GPUFrame *texture=textures[i];
        c->effectTextures[i]=texture;
        int slot=effect->parameterBytes/4-(count-i)*4;
        c->effectParameters[slot]=(float)texture->coverage;
        c->effectParameters[slot+1]=(float)(texture->target || (texture->automatic && !texture->coverage));
    }
    return 1;
}
int m2d_gpu_select_texture_effect(GPUContext *c,GPUImageEffect *effect,const float *parameters,GPUFrame *texture,GPUFrame *third) {
    if(!effect || (effect->samplers!=2 && effect->samplers!=3) || effect->parameterBytes<96)
        return fail("Invalid texture effect layout");
    GPUFrame *textures[]={texture,third};
    return m2d_gpu_select_texture_set(c,effect,parameters,textures,effect->samplers-1);
}
static SDL_GPUGraphicsPipeline *image_effect_pipeline(GPUContext *c,GPUImageEffect *effect,int kind,int compact,int blend) {
	if(!effect || effect->owner!=c) { fail("Invalid image effect owner"); return NULL; }
	for(GPUBlendPipeline *entry=effect->pipelines;entry;entry=entry->next)
		if(entry->kind==kind && entry->compact==compact && entry->blend==blend) return entry->pipeline;
	GPUBlendPipeline *entry=calloc(1,sizeof(*entry));
	if(!entry) { fail("Out of memory"); return NULL; }
	entry->pipeline=create_pipeline(c,kind,compact,blend,effect->fragment);
	if(!entry->pipeline) { free(entry); return NULL; }
	entry->kind=kind;
	entry->compact=compact;
	entry->blend=blend;
	entry->next=effect->pipelines;
	effect->pipelines=entry;
	return entry->pipeline;
}
int m2d_gpu_image_effect_support(GPUContext *c,GPUImageEffect *effect,GPUFrame *target,int blend,int compact) {
	return image_effect_pipeline(c,effect,target?target->kind:c->windowKind,compact,blend)!=NULL;
}
void m2d_gpu_select_image_effect(GPUContext *c,GPUImageEffect *effect,float p0,float p1,float p2,float p3) {
	c->selectedEffect=effect;
	memset(c->effectTextures,0,sizeof(c->effectTextures));
	c->effectParameters[0]=p0;
	c->effectParameters[1]=p1;
	c->effectParameters[2]=p2;
	c->effectParameters[3]=p3;
}
int m2d_gpu_blend(GPUContext *c,int blend) {
	return blend_pipeline(c,c->windowKind,0,blend)!=NULL;
}
static int ensure_pipelines_mode(GPUContext *c,int kind,int compact) {
	for(int blend=1;blend<=5;++blend) {
		if(!blend_pipeline(c,kind,compact,blend)) return 0;
	}
	return 1;
}
static int ensure_pipelines(GPUContext *c,int kind) { return ensure_pipelines_mode(c,kind,0); }
int m2d_gpu_compact_support(GPUContext *c) { return ensure_pipelines_mode(c,c->windowKind,1); }
/* Keep the preference local to this driver. Changing SDL_HINT_GPU_DRIVER
 * would affect unrelated windows and later event loops. */
enum { GPU_DEFAULT, GPU_VULKAN, GPU_HARDWARE_VULKAN, GPU_METAL };
void *m2d_gpu_open_attached(SDL_Window *window, int preference, int (*claim)(SDL_GPUDevice *, SDL_Window *)) {
	GPUContext *c=calloc(1,sizeof(*c));
	if(!c) { fail("Out of memory"); return NULL; }
	c->sync=1;
	const char *requested=preference==GPU_DEFAULT?NULL:preference==GPU_METAL?"metal":"vulkan";
#ifdef NDEBUG
	const bool debug=false;
#else
	const bool debug=true;
#endif
	if(preference==GPU_HARDWARE_VULKAN) {
		SDL_PropertiesID props=SDL_CreateProperties();
		if(!props) goto error;
		if(SDL_SetStringProperty(props,SDL_PROP_GPU_DEVICE_CREATE_NAME_STRING,requested) &&
		   SDL_SetBooleanProperty(props,SDL_PROP_GPU_DEVICE_CREATE_DEBUGMODE_BOOLEAN,debug) &&
		   SDL_SetBooleanProperty(props,SDL_PROP_GPU_DEVICE_CREATE_SHADERS_SPIRV_BOOLEAN,true) &&
		   SDL_SetBooleanProperty(props,SDL_PROP_GPU_DEVICE_CREATE_VULKAN_REQUIRE_HARDWARE_ACCELERATION_BOOLEAN,true))
			c->device=SDL_CreateGPUDeviceWithProperties(props);
		SDL_DestroyProperties(props);
	} else {
		c->device=SDL_CreateGPUDevice(SDL_GPU_SHADERFORMAT_MSL|SDL_GPU_SHADERFORMAT_SPIRV|SDL_GPU_SHADERFORMAT_DXBC,debug,requested);
	}
	if(!c->device) goto error;
	if(!(claim ? claim(c->device,window) : SDL_ClaimWindowForGPUDevice(c->device,window))) goto error;
	c->window=window;
	c->solidBatching=1;
	c->clipBatching=1;
	c->multiTexture=c->instanceClips=1;
	c->metal=SDL_strcmp(SDL_GetGPUDeviceDriver(c->device),"metal")==0;
	if(SDL_strcmp(SDL_GetGPUDeviceDriver(c->device),"vulkan")==0) c->limit=VULKAN_DEFAULT_LIMIT;
	c->vkCopies=c->limit && !SDL_GetHintBoolean("MAX2D_DISABLE_VULKAN_COPIES",false);
	c->directEnabled=(c->metal || c->limit) && !SDL_GetHintBoolean("MAX2D_DISABLE_DIRECT_PRESENT",false);
	c->tracePresent=SDL_GetHintBoolean("MAX2D_TRACE_PRESENT",false);
	c->packedShaders=c->metal || c->limit!=0;
	if(requested && SDL_strcmp(SDL_GetGPUDeviceDriver(c->device),requested)!=0) {
		SDL_SetError("Requested %s but SDL selected %s",requested,SDL_GetGPUDeviceDriver(c->device));
		goto error;
	}
	c->vertex=shader(c,0);
	c->fragment=shader(c,1);
	if(!c->vertex || !c->fragment) goto error;
	if(!ensure_pipelines(c,0)) goto error;
	c->white=create_frame(c,1,1,0,0,0,0,1);
	if(!c->white) goto error;
	const unsigned char white[4]={255,255,255,255};
	if(!m2d_gpu_update(c->white,white,4,0,0,1,1)) goto error;
	return c;
error: {
	char message[1024];
	SDL_strlcpy(message,SDL_GetError(),sizeof(message));
	m2d_gpu_close(c);
	SDL_SetError("%s",message);
	return NULL;
}
}
void *m2d_gpu_open(SDL_Window *window,int preference) {
	return m2d_gpu_open_attached(window,preference,NULL);
}
const char *m2d_gpu_name(GPUContext *c) { return SDL_GetGPUDeviceDriver(c->device); }
int m2d_gpu_output(GPUContext *c,int *w,int *h) { return SDL_GetWindowSizeInPixels(c->window,w,h); }
void *m2d_gpu_create(GPUContext *c,int w,int h,int flags,int target,int kind,int levels) {
	return create_frame(c,w,h,target,kind,(flags&2)!=0,(flags&4)!=0 && levels==0,levels);
}
void m2d_gpu_destroy(GPUFrame *f) {
	if(!f) return;
	if(!flush(f->owner)) {
		/* Queued, unsubmitted commands cannot outlive their source textures. */
		f->owner->drawCount=0;
		f->owner->effectDataCount=0;
		f->owner->vertexCount=0;
	}
	if(f->owner->display==f) {
		/* Both are single-level RGBA8 targets. Keep the presented storage. */
		GPUFrame *window=f->owner->backbuffer;
		SDL_GPUTexture *old=window->texture;
		window->texture=f->texture;
		f->texture=old;
		f->owner->display=NULL;
	}
	release_frame(f);
}
static int ensure_backbuffer(GPUContext *c,int w,int h) {
	if(c->backbuffer && c->backbuffer->width==w && c->backbuffer->height==h && c->backbuffer->kind==c->windowKind) return 1;
	if(!flush(c)) return 0;
	GPUFrame *frame=create_frame(c,w,h,1,c->windowKind,0,0,1);
	if(!frame) return 0;
	c->display=NULL;
	release_frame(c->backbuffer);
	c->backbuffer=frame;
	return 1;
}
/* Extended linear output is opt-in. Values are linear sRGB, with 1 as reference
 * white; existing image data and drawing colours are not implicitly decoded. */
int m2d_gpu_hdr_support(GPUContext *c) {
	return SDL_WindowSupportsGPUSwapchainComposition(c->device,c->window,SDL_GPU_SWAPCHAINCOMPOSITION_HDR_EXTENDED_LINEAR)
		&& m2d_gpu_target_support(c,2);
}
int m2d_gpu_hdr(GPUContext *c) { return c->windowKind==2; }
float m2d_gpu_hdr_headroom(GPUContext *c) {
	return SDL_GetFloatProperty(SDL_GetWindowProperties(c->window),SDL_PROP_WINDOW_HDR_HEADROOM_FLOAT,1.f);
}
float m2d_gpu_sdr_white(GPUContext *c) {
	return SDL_GetFloatProperty(SDL_GetWindowProperties(c->window),SDL_PROP_WINDOW_SDR_WHITE_LEVEL_FLOAT,1.f);
}
int m2d_gpu_set_hdr(GPUContext *c,int enabled) {
	int kind=enabled?2:0;
	if(kind==c->windowKind) return 1;
	if(enabled && !m2d_gpu_hdr_support(c)) return fail("Extended linear HDR output is unsupported");
	if(!ensure_pipelines(c,kind) || !ensure_pipelines_mode(c,kind,1) || !flush(c)) return 0;
	int w,h;
	if(!SDL_GetWindowSizeInPixels(c->window,&w,&h)) return 0;
	if(w<1 || h<1) return fail("Cannot change HDR output for an empty window");
	GPUFrame *frame=create_frame(c,w,h,1,kind,0,0,1);
	if(!frame) return 0;
	SDL_GPUSwapchainComposition composition=enabled?SDL_GPU_SWAPCHAINCOMPOSITION_HDR_EXTENDED_LINEAR:SDL_GPU_SWAPCHAINCOMPOSITION_SDR;
	SDL_GPUPresentMode mode=c->sync?SDL_GPU_PRESENTMODE_VSYNC:SDL_GPU_PRESENTMODE_IMMEDIATE;
	if(!SDL_WindowSupportsGPUPresentMode(c->device,c->window,mode)) mode=SDL_GPU_PRESENTMODE_VSYNC;
	if(!SDL_SetGPUSwapchainParameters(c->device,c->window,composition,mode)) { release_frame(frame); return 0; }
	c->display=NULL;
	release_frame(c->backbuffer);
	c->backbuffer=frame;
	c->windowKind=kind;
	c->composition=composition;
	return 1;
}
static int clampi(int n,int lo,int hi) { return n<lo?lo:n>hi?hi:n; }
int m2d_gpu_view(GPUContext *c,GPUFrame *target,int width,int height,int ox,int oy,int vw,int vh,float sx,float sy,int x,int y,int w,int h) {
	if(!target && !ensure_backbuffer(c,width,height)) return 0;
	c->transform[0]=2*sx/width;
	c->transform[1]=-2*sy/height;
	c->transform[2]=2.f*ox/width-1;
	c->transform[3]=1-2.f*oy/height;
	int left=clampi(ox+(int)floorf(x*sx),ox,ox+vw);
	int top=clampi(oy+(int)floorf(y*sy),oy,oy+vh);
	int right=w?clampi(ox+(int)ceilf((x+w)*sx),ox,ox+vw):left;
	int bottom=h?clampi(oy+(int)ceilf((y+h)*sy),oy,oy+vh):top;
	c->clip=(SDL_Rect){left,top,right-left,bottom-top};
	return 1;
}
static int record_draw(GPUContext *c,GPUFrame *target,GPUFrame *source,int blend,const float *vertices,int count,int compact) {
	Uint64 start=c->timeRecords?SDL_GetTicksNS():0;
    if(c->selectedEffect) for(int i=0;i<c->selectedEffect->samplers-1;i++) {
        GPUFrame *texture=c->effectTextures[i];
        if(!texture || texture->owner!=c || texture==target)
            return fail("Invalid effect texture or target feedback");
    }
	if(!c->clip.w || !c->clip.h) return 1;
	if(count<0 || count>262144) return fail("Vertex batch is too large");
	SDL_GPUGraphicsPipeline *pipeline=c->selectedEffect?
		image_effect_pipeline(c,c->selectedEffect,target?target->kind:c->windowKind,compact,blend):
		blend_pipeline(c,target?target->kind:c->windowKind,compact,blend);
	if(!pipeline) return 0;
	/* Offsets are in 32-byte units; storage records require 64-byte alignment. */
	int padding=compact?(c->vertexCount & 1):0;
	if(c->vertexCount+count+padding>262144) {
		if(c->timeRecords) c->recordNs+=SDL_GetTicksNS()-start;
		if(!flush(c)) return 0;
		if(c->timeRecords) start=SDL_GetTicksNS();
		padding=0;
	}
	if(c->drawCount==c->drawCapacity) {
		int capacity=c->drawCapacity?c->drawCapacity*2:128;
		GPUDraw *draws=realloc(c->draws,(size_t)capacity*sizeof(*draws));
		if(!draws) return fail("Out of memory");
		c->draws=draws;
		c->drawCapacity=capacity;
	}
	if(c->vertexCount+count+padding>c->vertexCapacity) {
		int capacity=c->vertexCapacity?c->vertexCapacity*2:8192;
		if(capacity<c->vertexCount+count+padding) capacity=c->vertexCount+count+padding;
		float *data=realloc(c->data,(size_t)capacity*32);
		if(!data) return fail("Out of memory");
		c->data=data;
		c->vertexCapacity=capacity;
	}
	/* Large package uniforms share a retained arena; ordinary draw records do not grow. */
	if(c->selectedEffect && (c->selectedEffect->parameterBytes>16 || c->selectedEffect->samplers>1)) {
		size_t needed=c->effectDataCount+c->selectedEffect->parameterBytes+(c->selectedEffect->samplers-1)*sizeof(GPUFrame *);
		if(needed>c->effectDataCapacity) {
			size_t capacity=c->effectDataCapacity?c->effectDataCapacity*2:4096;
			if(capacity<needed) capacity=needed;
			unsigned char *data=realloc(c->effectData,capacity);
			if(!data) return fail("Out of memory");
			c->effectData=data; c->effectDataCapacity=capacity;
		}
	}
	if(padding) {
		memset(c->data+(size_t)c->vertexCount*8,0,32);
		++c->vertexCount;
	}
	GPUDraw *draw=&c->draws[c->drawCount++];
	draw->pipeline=pipeline;
	draw->effect=c->selectedEffect;
	if(draw->effect) {
		if(draw->effect->parameterBytes<=16 && draw->effect->samplers==1) memcpy(draw->effectParameters.small,c->effectParameters,16);
		else {
			draw->effectParameters.offset=c->effectDataCount;
			memcpy(c->effectData+c->effectDataCount,c->effectParameters,draw->effect->parameterBytes);
			c->effectDataCount+=draw->effect->parameterBytes;
            size_t textureBytes=(draw->effect->samplers-1)*sizeof(GPUFrame *);
            memcpy(c->effectData+c->effectDataCount,c->effectTextures,textureBytes);
            c->effectDataCount+=textureBytes;
		}
	}
	draw->compact=compact;
	draw->batchEnd=draw->instanceSafe=0;
	draw->slot=draw->textureCount=draw->hasClips=draw->opaqueClear=0;
	draw->destination=target;
	draw->source=source;
	draw->blend=blend;
	draw->first=c->vertexCount;
	draw->count=count;
	draw->generate=source && source->automatic && source->dirty && source->levels>1;
	if(source && source->automatic) source->dirty=0;
	if(target && target->automatic) target->dirty=1;
	draw->clip=c->clip;
	memcpy(draw->transform,c->transform,sizeof(c->transform));
	memcpy(c->data+(size_t)c->vertexCount*8,vertices,(size_t)count*32);
	c->vertexCount+=count;
	if(c->timeRecords) c->recordNs+=SDL_GetTicksNS()-start;
	return 1+draw->generate;
}
int m2d_gpu_draw(GPUContext *c,GPUFrame *target,GPUFrame *source,int blend,const float *vertices,int count) {
	return record_draw(c,target,source,blend,vertices,count,0);
}
int m2d_gpu_draw_quads(GPUContext *c,GPUFrame *target,GPUFrame *source,int blend,const float *records,int count) {
	if(count<0 || count>131072) return fail("Rectangle batch is too large");
	return record_draw(c,target,source,blend,records,count*2,1);
}

static void generate_mips(GPUContext *c,SDL_GPUCommandBuffer *cmd,GPUFrame *frame) {
	/* Bundled SDL Vulkan mip generation does not clamp shifted dimensions.
	 * Explicit per-level GPU blits keep rectangular chains valid through 1x1. */
	if(frame->width!=frame->height && SDL_strcmp(SDL_GetGPUDeviceDriver(c->device),"vulkan")==0) {
		int w=frame->width;
		int h=frame->height;
		for(int level=1;level<frame->levels;++level) {
			int nextW=w>1?w/2:1;
			int nextH=h>1?h/2:1;
			SDL_GPUBlitInfo blit={0};
			blit.source.texture=frame->texture;
			blit.source.mip_level=level-1;
			blit.source.w=w;
			blit.source.h=h;
			blit.destination.texture=frame->texture;
			blit.destination.mip_level=level;
			blit.destination.w=nextW;
			blit.destination.h=nextH;
			blit.load_op=SDL_GPU_LOADOP_DONT_CARE;
			blit.filter=SDL_GPU_FILTER_LINEAR;
			SDL_BlitGPUTexture(cmd,&blit);
			w=nextW;
			h=nextH;
		}
	} else SDL_GenerateMipmapsForGPUTexture(cmd,frame->texture);
}
/* Keep the first record's mip generation and never cross a later generation.
 * Triangle lists must meet at primitive boundaries. Compact records always
 * contain complete sprites, each occupying two vertex-buffer units. */
static enum BatchBoundary batch_boundary(const GPUContext *c,const GPUDraw *a,const GPUDraw *b,int ignoreClip,int ignoreTexture) {
	if(b->generate) return BREAK_MIPMAP;
	if(a->destination!=b->destination) return BREAK_TARGET;
	if(!ignoreTexture && a->source!=b->source) return BREAK_TEXTURE;
	if(a->blend!=b->blend) return BREAK_BLEND;
	if(a->compact!=b->compact || a->first+a->count!=b->first || (!a->compact && a->count%3))
		return BREAK_GEOMETRY;
	if(!ignoreClip && memcmp(&a->clip,&b->clip,sizeof(a->clip))) return BREAK_CLIP;
	if(memcmp(a->transform,b->transform,sizeof(a->transform))) return BREAK_TRANSFORM;
	if(a->pipeline!=b->pipeline || a->effect!=b->effect) return BREAK_EFFECT;
	if(!a->effect) return JOIN_DRAW;
	/* Custom fragment programs may observe per-draw primitive IDs. */
	if(!a->effect->mergeable) return BREAK_EFFECT;
	size_t bytes=a->effect->parameterBytes;
	if(bytes<=16 && a->effect->samplers==1)
		return memcmp(a->effectParameters.small,b->effectParameters.small,bytes)?BREAK_EFFECT:JOIN_DRAW;
	bytes+=(a->effect->samplers-1)*sizeof(GPUFrame *);
	return memcmp(c->effectData+a->effectParameters.offset,c->effectData+b->effectParameters.offset,bytes)?BREAK_EFFECT:JOIN_DRAW;
}
/* Replace the implicit white texture only on ordinary solid records.
 * Keep records in painter order. The normal boundary checks still decide
 * which neighbours can actually be issued as one draw. */
static void share_coverage(GPUContext *c) {
	GPUFrame *page=NULL;
	int start=0;
	for(int i=0;i<=c->drawCount;i++) {
		GPUDraw *next=i<c->drawCount?&c->draws[i]:NULL;
		if(next && !next->source && !next->effect) continue;
		GPUFrame *after=next && !next->effect && next->source && next->source->whiteX?next->source:NULL;
		GPUFrame *ink=page?page:after;
		/* Bound the CPU work for long runs of tessellated geometry.
		 * Leave the complete run alone rather than split an existing batch. */
		if(ink && start<i && c->draws[i-1].first+c->draws[i-1].count-c->draws[start].first<=4096) {
			float u=(float)ink->whiteX/ink->width,v=(float)ink->whiteY/ink->height;
			for(int j=start;j<i;j++) {
				GPUDraw *draw=&c->draws[j];
				draw->source=ink;
				float *p=c->data+(size_t)draw->first*8;
				float *end=p+(size_t)draw->count*8;
				if(draw->compact) {
					/* Rounded records carry distances instead of UVs. */
					for(;p<end;p+=16) {
						if(p[10]==-1.f) continue;
						p[6]=p[8]=u; p[7]=p[9]=v;
					}
				} else {
					for(;p<end;p+=8) { p[6]=u; p[7]=v; }
				}
			}
		}
		page=after;
		start=i+1;
	}
}
int m2d_gpu_shape_support(GPUContext *c) {
	return c->packedShaders && !c->selectedEffect;
}
int m2d_gpu_clip_batching(GPUContext *c,int enabled) {
	if(!flush(c)) return 0;
	c->clipBatching=enabled;
	return 1;
}
int m2d_gpu_solid_batching(GPUContext *c,int enabled) {
	if(!flush(c)) return 0;
	c->solidBatching=enabled;
	return 1;
}
/* Express each scissor edge as an inward-facing limit (left, top,
 * -right, -bottom). A cut edge is fixed. An edge outside all primitives
 * can move up to the nearest covered pixel without changing any samples. */
typedef struct { int low[4],high[4]; } ClipRange;

static ClipRange clip_range(GPUContext *c,int start,int stop,GPUFrame *target) {
	const SDL_Rect r=c->draws[start].clip;
	ClipRange fixed={{r.x,r.y,-r.x-r.w,-r.y-r.h},{r.x,r.y,-r.x-r.w,-r.y-r.h}};
	ClipRange range={{0,0,-target->width,-target->height},{target->width,target->height,0,0}};
	/* Don't walk large meshes to save a single state change. */
	if(c->draws[stop-1].first+c->draws[stop-1].count-c->draws[start].first>4096) return fixed;
	for(int i=start;i<stop;i++) {
		GPUDraw *d=&c->draws[i];
		if(d->effect || !d->count) return fixed;
		double sx=0.5*target->width*d->transform[0], sy=-0.5*target->height*d->transform[1];
		double ox=0.5*target->width*(1.0+d->transform[2]), oy=0.5*target->height*(1.0-d->transform[3]);
		if(!(sx>0 && sy>0 && fabs(ox)<=65536 && fabs(oy)<=65536)) return fixed;
		double left=INFINITY,top=INFINITY,right=-INFINITY,bottom=-INFINITY;
		const float *p=c->data+(size_t)d->first*8;
		const float *end=p+(size_t)d->count*8;
		for(;p<end;p+=d->compact?16:8) {
			/* Compact positions include both transformed axes and the
			 * shader's antialias fringe. Bound intermediate magnitudes too,
			 * so cancellation in extreme transforms cannot defeat the margin. */
			double x=p[0]*sx,y=p[1]*sy;
			double ax=0,ay=0,bx=0,by=0;
			if(d->compact) {
				ax=p[2]*sx; ay=p[3]*sy;
				bx=p[4]*sx; by=p[5]*sy;
			}
			if(!(fabs(x)+fabs(ax)+fabs(bx)<=65536 && fabs(y)+fabs(ay)+fabs(by)<=65536)) return fixed;
			left=fmin(left,x+fmin(0,ax)+fmin(0,bx));
			right=fmax(right,x+fmax(0,ax)+fmax(0,bx));
			top=fmin(top,y+fmin(0,ay)+fmin(0,by));
			bottom=fmax(bottom,y+fmax(0,ay)+fmax(0,by));
		}
		/* A large quad behind a tiny scissor can cost far more fragment
		 * work than the draw we save. Reuse the physical bounds above.
		 * Unexamined runs (large meshes, effects) stay on scissors. */
		double area=(right-left)*(bottom-top);
		d->instanceSafe=area<=16384 || area<=4.0*r.w*r.h;
		/* Single-sampled targets use half-integer pixel centres. Leave
		 * a quarter pixel for vertex arithmetic and rasterizer rounding. */
		double limits[4]={ox+left,oy+top,-ox-right,-oy-bottom};
		for(int k=0;k<4;k++) {
			double limit=floor(limits[k]+0.25);
			if(limit<fixed.low[k]) range.low[k]=range.high[k]=fixed.low[k];
			else if(limit<range.high[k]) range.high[k]=(int)limit;
		}
	}
	return range;
}

static int intersect_clips(ClipRange *a,ClipRange b) {
	for(int k=0;k<4;k++) {
		if(a->low[k]>b.high[k] || b.low[k]>a->high[k]) return 0;
		if(a->low[k]>b.low[k]) b.low[k]=a->low[k];
		if(a->high[k]<b.high[k]) b.high[k]=a->high[k];
	}
	if(b.low[0]+b.low[2]>=0 || b.low[1]+b.low[3]>=0) return 0;
	*a=b;
	return 1;
}

static void apply_clip(GPUContext *c,int first,int stop,ClipRange range) {
	const int *p=range.low;
	SDL_Rect shared={p[0],p[1],-p[2]-p[0],-p[3]-p[1]};
	for(int j=first;j<stop;j++) c->draws[j].clip=shared;
}

/* Keep equal-scissor runs intact. Only consecutive runs can combine;
 * the normal pipeline/texture/geometry merge checks still apply. */
static void share_scissors(GPUContext *c) {
	int first=0;
	ClipRange common;
	for(int start=0;start<c->drawCount;) {
		GPUDraw *draw=&c->draws[start];
		int stop=start+1;
		while(stop<c->drawCount && c->draws[stop].destination==draw->destination &&
		      !memcmp(&draw->clip,&c->draws[stop].clip,sizeof(SDL_Rect))) stop++;
		int last=stop==c->drawCount || c->draws[stop].destination!=draw->destination;
		/* A single scissor on this target only needs the pass state cache. */
		if(first!=start || !last) {
			GPUFrame *target=draw->destination?draw->destination:c->backbuffer;
			ClipRange next=clip_range(c,start,stop,target);
			if(start==first) common=next;
			else if(!intersect_clips(&common,next)) {
				apply_clip(c,first,start,common);
				first=start;
				common=next;
			}
			if(last) apply_clip(c,first,stop,common);
		}
		if(last) first=stop;
		start=stop;
	}
}

static SDL_GPUGraphicsPipeline *instance_pipeline(GPUContext *c,const GPUDraw *draw,int multi) {
	int kind=draw->destination?draw->destination->kind:c->windowKind;
	SDL_GPUGraphicsPipeline **p=multi?&c->multiPipelines[kind][draw->blend]:&c->clipPipelines[kind][draw->blend];
	int *unavailable=multi?&c->multiUnavailable:&c->clipUnavailable;
	if(*p || *unavailable) return *p;
	SDL_GPUShader **vertex=multi?&c->multiVertex:&c->clipVertex;
	SDL_GPUShader **fragment=multi?&c->multiFragment:&c->clipFragment;
	if(!*vertex) *vertex=shader(c,multi?6:4);
	if(!*fragment) *fragment=shader(c,multi?5:3);
	if(*vertex && *fragment) *p=create_pipeline(c,kind,1,draw->blend,*fragment);
	if(!*p) *unavailable=1;
	return *p;
}

int m2d_gpu_instance_clips(GPUContext *c,int enabled) {
	if(!flush(c)) return 0;
	c->instanceClips=enabled;
	return 1;
}

int m2d_gpu_multi_texture(GPUContext *c,int enabled) {
	if(!flush(c)) return 0;
	c->multiTexture=enabled;
	return 1;
}

/* Keep in sync with the Metal and Vulkan sampler bindings. */
enum { TEXTURE_SLOTS=8 };

/* Assign slots in painter order. Only widen scissors for checked instances.
 * A ninth texture always starts a fresh table. */
static Uint32 plan_instances(GPUContext *c,int *patch) {
	Uint32 entries=0;
	int clips=c->clipBatching && c->instanceClips && !c->clipUnavailable;
	for(int first=0;first<c->drawCount;) {
		GPUDraw *draw=&c->draws[first];
		int end=first+1,rects=1,safe=draw->instanceSafe;
		int multi=c->multiTexture && !c->multiUnavailable;
		draw->batchEnd=draw->hasClips=draw->textureCount=draw->slot=0;
		if(draw->compact && !draw->effect && draw->blend>=1 && draw->blend<=5) {
			GPUFrame *slots[TEXTURE_SLOTS]={draw->source};
			int used=1;
			while(end<c->drawCount) {
				GPUDraw *a=&c->draws[end-1],*b=a+1;
				if(batch_boundary(c,a,b,clips,multi)!=JOIN_DRAW) break;
				int changed=memcmp(&a->clip,&b->clip,sizeof(SDL_Rect))!=0;
				if((changed || rects>1) && !(safe && b->instanceSafe)) break;
				int slot=0;
				while(slot<used && slots[slot]!=b->source) slot++;
				if(slot==TEXTURE_SLOTS) break;
				if(slot==used) slots[used++]=b->source;
				b->slot=slot;
				safe&=b->instanceSafe;
				rects+=changed;
				end++;
			}
			if((used>1 || rects>1) && instance_pipeline(c,draw,used>1)) {
				draw->batchEnd=end;
				draw->textureCount=used;
				draw->hasClips=rects>1;
				if(rects>1) entries+=rects;
				*patch=1;
			}
		}
		first=end;
	}
	return entries;
}

/* Append packed physical edges to the same storage buffer as the sprites.
 * The native buffer limit keeps every signed index exactly representable.
 * Patch only the mapped copy, never the caller's records. */
static void write_instances(GPUContext *c,unsigned char *mapped,Uint32 offset) {
	for(int first=0;first<c->drawCount;first++) {
		GPUDraw *draw=&c->draws[first];
		int end=draw->batchEnd;
		if(!end) continue;
		SDL_Rect previous={0};
		float index=0;
		for(int i=first;i<end;i++) {
			GPUDraw *d=&c->draws[i];
			SDL_Rect r=d->clip;
			if(draw->hasClips && (i==first || memcmp(&previous,&r,sizeof(r)))) {
				Uint16 edges[4]={(Uint16)r.x,(Uint16)r.y,(Uint16)(r.x+r.w),(Uint16)(r.y+r.h)};
				memcpy(mapped+offset,edges,sizeof(edges));
				index=(float)(offset/8);
				offset+=sizeof(edges);
				previous=r;
			}
			for(int j=d->first;j<d->first+d->count;j+=2) {
				float code=draw->textureCount>1?index*TEXTURE_SLOTS+d->slot+1:index;
				float tag=c->data[j*8+10]==-1.f?-code:code;
				memcpy(mapped+(size_t)j*32+40,&tag,sizeof(tag));
			}
		}
		first=end-1;
	}
}

static void release_geometry_cache(GPUContext *c) {
	free(c->resident);
	free(c->staging);
	c->resident=c->staging=NULL;
	c->residentSize=c->residentCapacity=0;
}

int m2d_gpu_retain_geometry(GPUContext *c,int enabled,int adaptive) {
	if(!flush(c)) return 0;
	c->retainGeometry=enabled && c->packedShaders;
	c->adaptiveGeometry=c->retainGeometry && adaptive;
	c->fullStreams=c->bypassStreams=0;
	if(!c->retainGeometry) release_geometry_cache(c);
	return 1;
}

/* One resident stream per context. Compare the final packed bytes, including
 * shader tags and clip edges. No frame pointers or draw state are cached. */
enum { MAX_UPDATES=12, UPDATE_BLOCK=256 };
typedef struct { Uint32 offset,size; } GeometryUpdate;

static int geometry_updates(GPUContext *c,const unsigned char *data,Uint32 size,GeometryUpdate *updates) {
	int count=0;
	Uint32 changed=0;
	for(Uint32 pos=0;pos<size;pos+=UPDATE_BLOCK) {
		Uint32 n=SDL_min(size-pos,UPDATE_BLOCK);
		if(pos+n<=c->residentSize && !memcmp(data+pos,c->resident+pos,n)) continue;
		changed+=n;
		if(changed>size*3/5) goto full;
		if(count && updates[count-1].offset+updates[count-1].size==pos)
			updates[count-1].size+=n;
		else {
			if(count==MAX_UPDATES) goto full;
			updates[count++]=(GeometryUpdate){pos,n};
		}
	}
	return count;
full:
	updates[0]=(GeometryUpdate){0,size};
	return 1;
}

static int prepare_geometry_cache(GPUContext *c,Uint32 size) {
	if(!c->retainGeometry) return 0;
	if(c->bypassStreams) {
		c->bypassStreams--;
		c->geometryBypasses++;
		return 0;
	}
	if(size<4096) return 0;
	if(size<=c->residentCapacity) return 1;
	unsigned char *resident=malloc(size),*staging=malloc(size);
	if(!resident || !staging) {
		free(resident);
		free(staging);
		return 0;
	}
	free(c->resident);
	free(c->staging);
	c->resident=resident;
	c->staging=staging;
	c->residentCapacity=size;
	c->residentSize=0;
	return 1;
}

/* Render images store premultiplied RGBA. An unmodified point-sampled
 * SOLID draw between two such images can preserve the bytes directly.
 * Never apply this to the straight-alpha window, effects or scaled draws. */
static int transfer_quad(const GPUContext *c,const GPUDraw *draw,SDL_GPUTextureLocation *src,SDL_GPUTextureLocation *dst,Uint32 *w,Uint32 *h) {
	GPUFrame *a=draw->source,*b=draw->destination;
	if(!a || !b || a==b || a->requiresSampling || !a->target || !b->target || a->kind || b->kind ||
	   a->levels!=1 || b->levels!=1 || a->filtered || draw->effect || draw->blend!=2 ||
	   !draw->compact || draw->count!=2 || draw->batchEnd || draw->generate) return 0;
	const float *t=draw->transform,*q=c->data+8*draw->first;
	if(t[0]!=2.f/b->width || t[1]!=-2.f/b->height || t[2]!=-1 || t[3]!=1 ||
	   q[3]!=0 || q[4]!=0 || q[10]!=0 || q[12]!=1 || q[13]!=1 || q[14]!=1 || q[15]!=1) return 0;
	const SDL_Rect *r=&draw->clip;
	if(!(q[0]>=r->x && q[1]>=r->y && q[2]>0 && q[5]>0 &&
	     q[0]+q[2]<=r->x+r->w && q[1]+q[5]<=r->y+r->h &&
	     q[0]==floorf(q[0]) && q[1]==floorf(q[1]) && q[2]==floorf(q[2]) && q[5]==floorf(q[5]))) return 0;
	float x=roundf(q[6]*a->width),y=roundf(q[7]*a->height);
	if(!(x>=0 && y>=0 && x+q[2]<=a->width && y+q[5]<=a->height &&
	     q[6]==x/a->width && q[7]==y/a->height &&
	     q[8]==(x+q[2])/a->width && q[9]==(y+q[5])/a->height)) return 0;
	*src=(SDL_GPUTextureLocation){a->texture,0,0,(Uint32)x,(Uint32)y,0};
	*dst=(SDL_GPUTextureLocation){b->texture,0,0,(Uint32)q[0],(Uint32)q[1],0};
	*w=(Uint32)q[2];
	*h=(Uint32)q[5];
	return 1;
}

static int flush_draws(GPUContext *c) {
	if(!c->drawCount) return 1;
	Uint32 geometry=(Uint32)c->vertexCount*32,clipBytes=0;
	if(c->solidBatching && c->drawCount>1) share_coverage(c);
	if(c->clipBatching && c->drawCount>1) {
		share_scissors(c);
	}
	int patch=0;
	if(c->packedShaders && c->drawCount>1 && (c->multiTexture || (c->clipBatching && c->instanceClips)))
		clipBytes=8*plan_instances(c,&patch);
	Uint32 size=geometry+clipBytes;
	if(size>c->bufferSize) {
		SDL_GPUBufferCreateInfo buffer={SDL_GPU_BUFFERUSAGE_VERTEX|SDL_GPU_BUFFERUSAGE_GRAPHICS_STORAGE_READ,size,0};
		SDL_GPUTransferBufferCreateInfo transfer={SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD,size,0};
		SDL_GPUBuffer *vertices=SDL_CreateGPUBuffer(c->device,&buffer);
		SDL_GPUTransferBuffer *upload=SDL_CreateGPUTransferBuffer(c->device,&transfer);
		if(!vertices || !upload) {
			if(vertices) SDL_ReleaseGPUBuffer(c->device,vertices);
			if(upload) SDL_ReleaseGPUTransferBuffer(c->device,upload);
			return 0;
		}
		if(c->vertices) SDL_ReleaseGPUBuffer(c->device,c->vertices);
		if(c->upload) SDL_ReleaseGPUTransferBuffer(c->device,c->upload);
		c->vertices=vertices;
		c->upload=upload;
		c->bufferSize=size;
		c->residentSize=0;
	}
	GeometryUpdate updates[MAX_UPDATES]={{0,size}};
	int retained=prepare_geometry_cache(c,size),countUpdates=1;
	const unsigned char *data=(const unsigned char *)c->data;
	if(retained) {
		if(patch) {
			memcpy(c->staging,data,geometry);
			write_instances(c,c->staging,geometry);
			data=c->staging;
		}
		countUpdates=geometry_updates(c,data,size,updates);
	}
	/* Revalidate only after successful submission, including early exits. */
	c->residentSize=0;
	if(countUpdates) {
		unsigned char *mapped=SDL_MapGPUTransferBuffer(c->device,c->upload,true);
		if(!mapped) return 0;
		if(retained) {
			for(int j=0;j<countUpdates;j++) {
				GeometryUpdate r=updates[j];
				memcpy(mapped+r.offset,data+r.offset,r.size);
				memcpy(c->resident+r.offset,data+r.offset,r.size);
			}
		} else {
			memcpy(mapped,data,geometry);
			if(patch) write_instances(c,mapped,geometry);
		}
		SDL_UnmapGPUTransferBuffer(c->device,c->upload);
	}
	SDL_GPUCommandBuffer *cmd=acquire_command(c);
	if(!cmd) return 0;
	Uint32 transferred=0;
	if(countUpdates) {
		SDL_GPUCopyPass *copy=SDL_BeginGPUCopyPass(cmd);
		for(int j=0;j<countUpdates;j++) {
			GeometryUpdate r=updates[j];
			SDL_GPUTransferBufferLocation source={c->upload,r.offset};
			SDL_GPUBufferRegion dest={c->vertices,r.offset,r.size};
			/* Partial copies must preserve the other bytes on this backing. */
			SDL_UploadToGPUBuffer(copy,&source,&dest,r.size==size);
			transferred+=r.size;
			if(r.offset+r.size>geometry) c->clipBytes+=r.offset+r.size-SDL_max(geometry,r.offset);
		}
		SDL_EndGPUCopyPass(copy);
	}
	c->geometryUploads+=countUpdates;
	c->geometryBytes+=transferred;
	c->reusedBytes+=size-transferred;
	c->skippedUploads+=countUpdates==0;
	SDL_GPURenderPass *pass=NULL;
	GPUFrame *active=NULL,*boundImage=NULL;
	SDL_GPUGraphicsPipeline *boundPipeline=NULL;
	SDL_Rect scissor={0};
	for(int i=0;i<c->drawCount;++i) {
		GPUDraw *draw=&c->draws[i];
		int firstRecord=i,count=draw->count;
		GPUFrame *textures[TEXTURE_SLOTS];
		GPUDraw combined;
		if(draw->batchEnd) {
			/* The plan spans a maximal run with no other state changes.
			 * Keep the source records intact in case submission fails. */
			combined=*draw;
			combined.pipeline=instance_pipeline(c,draw,draw->textureCount>1);
			textures[0]=draw->source?draw->source:c->white;
			SDL_Rect *bounds=&combined.clip;
			while(i+1<draw->batchEnd) {
				GPUDraw *d=&c->draws[++i];
				textures[d->slot]=d->source?d->source:c->white;
				count+=d->count;
				int right=SDL_max(bounds->x+bounds->w,d->clip.x+d->clip.w);
				int bottom=SDL_max(bounds->y+bounds->h,d->clip.y+d->clip.h);
				bounds->x=SDL_min(bounds->x,d->clip.x);
				bounds->y=SDL_min(bounds->y,d->clip.y);
				bounds->w=right-bounds->x;
				bounds->h=bottom-bounds->y;
			}
			draw=&combined;
		}
		while(i+1<c->drawCount) {
			enum BatchBoundary boundary=batch_boundary(c,&c->draws[i],&c->draws[i+1],0,0);
			/* An overdraw guard may split even equal adjacent scissors. */
			if(boundary==JOIN_DRAW && (draw->batchEnd || c->draws[i+1].batchEnd)) boundary=BREAK_CLIP;
			if(boundary!=JOIN_DRAW) { c->breaks[boundary]++; break; }
			count+=c->draws[++i].count;
		}
		GPUFrame *target=draw->destination?draw->destination:c->backbuffer;
		/* Additive, custom and effect draws can leave RGB under zero
		 * alpha. Sampling discards those channels, a byte copy would not.
		 * Stay conservative for the remainder of the image lifetime. */
		if(draw->destination && (draw->blend==4 || draw->blend>5 || draw->effect))
			target->requiresSampling=1;
		if(c->vkCopies && firstRecord==i) {
			SDL_GPUTextureLocation src,dst;
			Uint32 w,h;
			if(transfer_quad(c,draw,&src,&dst,&w,&h)) {
				if(pass) SDL_EndGPURenderPass(pass);
				pass=NULL;
				active=NULL;
				SDL_GPUCopyPass *copy=SDL_BeginGPUCopyPass(cmd);
				if(!copy) { SDL_CancelGPUCommandBuffer(cmd); return 0; }
				SDL_CopyGPUTextureToTexture(copy,&src,&dst,w,h,1,false);
				SDL_EndGPUCopyPass(copy);
				c->copiedRegions++;
				continue;
			}
		}
		if(draw->generate) {
			if(pass) SDL_EndGPURenderPass(pass);
			pass=NULL;
			active=NULL;
			generate_mips(c,cmd,draw->source);
		}
		if(target!=active) {
			if(pass) SDL_EndGPURenderPass(pass);
			SDL_GPUColorTargetInfo colour={0};
			colour.texture=target->texture;
			colour.load_op=SDL_GPU_LOADOP_LOAD;
			colour.store_op=SDL_GPU_STOREOP_STORE;
			pass=SDL_BeginGPURenderPass(cmd,&colour,1,NULL);
			if(!pass) { SDL_CancelGPUCommandBuffer(cmd); return 0; }
			active=target;
			boundImage=NULL;
			boundPipeline=NULL;
			scissor.w=0;
		}
		GPUFrame *image=draw->source?draw->source:c->white;
		float mode[4]={(float)image->coverage,(float)(image->target || (image->automatic && !image->coverage)),draw->blend==1,draw->blend==3 || draw->blend==4 || (draw->destination && draw->blend<=2)};
		if(draw->textureCount>1) {
			// The first two mode values become per-slot bit masks.
			unsigned coverage=0,premult=0;
			for(int j=0;j<draw->textureCount;j++) {
				GPUFrame *t=textures[j];
				if(t->coverage) coverage|=1u<<j;
				if(t->target || (t->automatic && !t->coverage)) premult|=1u<<j;
			}
			mode[0]=(float)coverage;
			mode[1]=(float)premult;
		}
		SDL_PushGPUVertexUniformData(cmd,0,draw->transform,sizeof(draw->transform));
		SDL_PushGPUFragmentUniformData(cmd,0,mode,sizeof(mode));
		if(draw->effect) SDL_PushGPUFragmentUniformData(cmd,1,(draw->effect->parameterBytes<=16 && draw->effect->samplers==1)?(void *)draw->effectParameters.small:(void *)(c->effectData+draw->effectParameters.offset),draw->effect->parameterBytes);
		if(!c->solidBatching || boundPipeline!=draw->pipeline) {
			SDL_BindGPUGraphicsPipeline(pass,draw->pipeline);
			/* Metal retains fragment texture slots across the two standard
			 * vertex layouts. Rebind on pipeline changes elsewhere. */
			if(!c->metal) boundImage=NULL;
			boundPipeline=draw->pipeline;
		}
		if(!c->clipBatching || memcmp(&scissor,&draw->clip,sizeof(scissor))) {
			scissor=draw->clip;
			SDL_SetGPUScissor(pass,&scissor);
			c->scissorSets++;
		}
		SDL_GPUBufferBinding buffer={c->vertices,0};
		if(draw->compact) SDL_BindGPUVertexStorageBuffers(pass,0,&c->vertices,1);
		else SDL_BindGPUVertexBuffers(pass,0,&buffer,1);
		if(draw->textureCount>1) {
			SDL_GPUTextureSamplerBinding bindings[TEXTURE_SLOTS];
			for(int j=0;j<TEXTURE_SLOTS;j++) {
				GPUFrame *t=j<draw->textureCount?textures[j]:image;
				bindings[j]=(SDL_GPUTextureSamplerBinding){t->texture,t->sampler};
			}
			SDL_BindGPUFragmentSamplers(pass,0,bindings,TEXTURE_SLOTS);
			c->samplerBinds++;
			boundImage=image;
			c->multiDraws++;
			c->textureSlots+=draw->textureCount;
		} else if(!c->solidBatching || boundImage!=image || draw->effect) {
			SDL_GPUTextureSamplerBinding sampler={image->texture,image->sampler};
			SDL_BindGPUFragmentSamplers(pass,0,&sampler,1);
			c->samplerBinds++;
			boundImage=draw->effect?NULL:image;
		}
        if(draw->effect && draw->effect->samplers>=2) {
            SDL_GPUTextureSamplerBinding bindings[4];
            int count=draw->effect->samplers-1;
            for(int i=0;i<count;i++) {
                GPUFrame *texture;
                memcpy(&texture,c->effectData+draw->effectParameters.offset+draw->effect->parameterBytes+i*sizeof(texture),sizeof(texture));
                bindings[i]=(SDL_GPUTextureSamplerBinding){texture->texture,texture->sampler};
            }
            SDL_BindGPUFragmentSamplers(pass,1,bindings,count);
        }
		SDL_DrawGPUPrimitives(pass,draw->compact?count*3:count,1,draw->compact?draw->first*3:draw->first,0);
		/* Serial numbers survive texture release and address reuse between flushes. */
		if(c->lastImage) {
			if(!firstRecord) c->breaks[BREAK_FLUSH]++;
			c->textureChanges+=image->serial!=c->lastImage;
			c->targetChanges+=target->serial!=c->lastTarget;
		}
		c->lastImage=image->serial;
		c->lastTarget=target->serial;
		if(draw->hasClips) c->clipDraws++;
		c->drawsIssued++;
		c->drawsMerged+=(Uint64)(i-firstRecord);
	}
	if(pass) SDL_EndGPURenderPass(pass);
	c->drawCount=0;
	c->effectDataCount=0;
	c->vertexCount=0;
	if(!submit_command(c,cmd)) return 0;
	if(retained) c->residentSize=size;
	/* Three consecutive full transfers (including cold or undersized
	 * submissions) retire the mirrors. Probe again after eight streams.
	 * A probe always starts cold, never assuming stale GPU bytes are valid. */
	if(c->adaptiveGeometry && !c->bypassStreams) {
		if(transferred<size) c->fullStreams=0;
		else if(c->residentCapacity && ++c->fullStreams>=3) {
			release_geometry_cache(c);
			c->fullStreams=0;
			c->bypassStreams=8;
		}
	}
	return 1;
}
/* Track only provably opaque pixels. Alpha, light and shade blending
 * preserve opaque destinations. A partial copy into fresh scratch storage
 * establishes a smaller rectangle that can be copied back safely. */
static void track_opacity(GPUContext *c,const GPUDraw *d) {
	GPUFrame *b=d->destination;
	if(!b || b->kind) return;
	if(d->opaqueClear) {
		b->opaqueW=b->width;
		b->opaqueH=b->height;
		return;
	}
	if(!d->effect && d->blend>=3 && d->blend<=5) return;
	if(!d->effect && d->blend==2 && d->compact && d->count==2) {
		const float *q=c->data+8*d->first;
		if(!d->source && q[10]>=0 && q[15]==1) return;
		SDL_GPUTextureLocation src,dst;
		Uint32 w,h;
		if(transfer_quad(c,d,&src,&dst,&w,&h) &&
		   src.x+w<=(Uint32)d->source->opaqueW && src.y+h<=(Uint32)d->source->opaqueH) {
			if(!dst.x && !dst.y && (w>(Uint32)b->opaqueW || h>(Uint32)b->opaqueH)) {
				b->opaqueW=w;
				b->opaqueH=h;
			}
			return;
		}
	}
	b->opaqueW=b->opaqueH=0;
}

static int covers_window(const GPUContext *c,const GPUDraw *d) {
	GPUFrame *b=c->backbuffer;
	if(d->destination || !b || b->kind || d->effect || d->blend!=2 ||
	   !d->compact || d->count!=2 || d->clip.w!=b->width || d->clip.h!=b->height) return 0;
	const float *q=c->data+8*d->first;
	return q[0]==0 && q[1]==0 && q[3]==0 && q[4]==0 && q[10]==0 &&
	       d->transform[2]==-1 && d->transform[3]==1 &&
	       fabsf(q[2]*d->transform[0]-2)<1e-6f && fabsf(q[5]*d->transform[1]+2)<1e-6f;
}

static int flush(GPUContext *c) {
	if(!c->drawCount || !c->directEnabled) return flush_draws(c);
	int touchesDisplay=0,overwritesWindow=0;
	for(int i=0;i<c->drawCount;i++) {
		GPUDraw *d=&c->draws[i];
		if(c->display) {
			if(!d->destination || d->destination==c->display) touchesDisplay=1;
			if(!d->destination && (d->opaqueClear || covers_window(c,d))) overwritesWindow=1;
		}
		track_opacity(c,d);
	}
	GPUDraw *last=&c->draws[c->drawCount-1];
	GPUFrame *f=last->source;
	int replace=covers_window(c,last);
	if(replace && f && f->target && !f->kind && !f->filtered && f->levels==1 &&
	   f->width==c->backbuffer->width && f->height==c->backbuffer->height &&
	   f->opaqueW==f->width && f->opaqueH==f->height) {
		const float *q=c->data+8*last->first;
		if(q[6]==0 && q[7]==0 && q[8]==1 && q[9]==1 &&
		   q[12]==1 && q[13]==1 && q[14]==1 && q[15]==1) {
			/* Drop only the final full-window draw. Earlier commands keep
			 * their original order, including repairs to the source. */
			c->drawCount--;
			c->vertexCount=last->first;
			if(!flush_draws(c)) return 0;
			c->vertexCount=0;
			c->display=f;
			return 1;
		}
	}
	if(c->display && touchesDisplay) {
		if(overwritesWindow) c->display=NULL;
		else if(!preserve_window(c)) return 0;
	}
	return flush_draws(c);
}

static int clear_rect(GPUContext *c,GPUFrame *target,int r,int g,int b,float a) {
	GPUFrame *dest=target?target:c->backbuffer;
	float vertices[48];
	const int corners[12]={0,0,1,0,0,1,0,1,1,0,1,1};
	float saved[4];
	memcpy(saved,c->transform,sizeof(saved));
	c->transform[0]=2.f/dest->width;
	c->transform[1]=-2.f/dest->height;
	c->transform[2]=-1;
	c->transform[3]=1;
	for(int i=0;i<6;++i) {
		float *v=vertices+i*8;
		v[0]=corners[i*2]*dest->width;
		v[1]=corners[i*2+1]*dest->height;
		v[2]=r/255.f;
		v[3]=g/255.f;
		v[4]=b/255.f;
		v[5]=a;
		v[6]=v[7]=0;
	}
	int ok=m2d_gpu_draw(c,target,NULL,2,vertices,6);
	if(ok && a==1 && !c->selectedEffect && c->clip.w==dest->width && c->clip.h==dest->height)
		c->draws[c->drawCount-1].opaqueClear=1;
	memcpy(c->transform,saved,sizeof(saved));
	return ok;
}
int m2d_gpu_clear(GPUContext *c,GPUFrame *target,int bars,int r,int g,int b,float a,int br,int bg,int bb) {
	if(bars) {
		GPUFrame *dest=target?target:c->backbuffer;
		SDL_Rect saved=c->clip;
		c->clip=(SDL_Rect){0,0,dest->width,dest->height};
		int ok=clear_rect(c,target,br,bg,bb,1);
		c->clip=saved;
		if(!ok) return 0;
	}
	return clear_rect(c,target,r,g,b,a);
}
void m2d_gpu_set_record_timing(GPUContext *c,int enabled) { c->timeRecords=enabled; }
Uint64 m2d_gpu_record_ns(GPUContext *c) { return c->recordNs; }
void m2d_gpu_draw_counts(GPUContext *c,Uint64 *issued,Uint64 *merged) {
	*issued=c->drawsIssued;
	*merged=c->drawsMerged;
}
/* Cumulative snapshot. Never drain queued draws just to measure them. */
void m2d_gpu_features(GPUContext *c,int *v) {
    v[0]=c->packedShaders;
    v[1]=c->solidBatching;
    v[2]=c->clipBatching;
    v[3]=c->packedShaders && !c->clipUnavailable;
    v[4]=c->instanceClips && c->clipBatching;
    v[5]=c->packedShaders && !c->multiUnavailable;
    v[6]=c->multiTexture;
    v[7]=c->retainGeometry;
    v[8]=c->adaptiveGeometry;
}
void m2d_gpu_batch_stats(GPUContext *c,Sint64 *values) {
	values[0]=c->drawsIssued;
	values[1]=c->drawsMerged;
	values[2]=c->textureChanges;
	values[3]=c->targetChanges;
	values[4]=c->geometryUploads;
	values[5]=c->geometryBytes;
	for(int i=1;i<=BREAK_FLUSH;i++) values[5+i]=c->breaks[i];
	values[15]=c->samplerBinds;
	values[16]=c->scissorSets;
	values[17]=c->clipBytes;
	values[18]=c->clipDraws;
	values[19]=c->multiDraws;
	values[20]=c->textureSlots;
	values[21]=c->reusedBytes;
	values[22]=c->skippedUploads;
	values[23]=c->geometryBypasses;
	values[24]=2*(Sint64)c->residentCapacity;
	/* Metal and Vulkan reuse the ordinary vertex buffer for retained draws. */
	values[25]=!c->packedShaders ? -1 : (c->retainGeometry ? (Sint64)c->bufferSize : 0);
}
int m2d_gpu_flush_offscreen(GPUContext *c) { return flush(c); }

int m2d_gpu_present(GPUContext *c,int sync) {
	Uint64 begin=c->tracePresent?SDL_GetTicksNS():0;
	if(!flush(c)) return 0;
	Uint64 flushed=c->tracePresent?SDL_GetTicksNS():0;
	c->lastImage=c->lastTarget=0;
	sync=sync!=0;
	if(sync!=c->sync) {
		SDL_GPUPresentMode mode=sync?SDL_GPU_PRESENTMODE_VSYNC:SDL_GPU_PRESENTMODE_IMMEDIATE;
		if(!SDL_WindowSupportsGPUPresentMode(c->device,c->window,mode)) mode=SDL_GPU_PRESENTMODE_VSYNC;
		if(!SDL_SetGPUSwapchainParameters(c->device,c->window,c->composition,mode)) return 0;
		c->sync=sync;
	}
	SDL_GPUCommandBuffer *cmd=acquire_command(c);
	if(!cmd) return 0;
	Uint64 ready=c->tracePresent?SDL_GetTicksNS():0;
	SDL_GPUTexture *swap=NULL;
	Uint32 w,h;
	if(!SDL_WaitAndAcquireGPUSwapchainTexture(cmd,c->window,&swap,&w,&h)) { SDL_CancelGPUCommandBuffer(cmd); return 0; }
	Uint64 acquired=c->tracePresent?SDL_GetTicksNS():0;
	GPUFrame *output=c->display?c->display:c->backbuffer;
	if(swap && output) {
		SDL_GPUBlitInfo blit={0};
		blit.source.texture=output->texture;
		blit.source.w=output->width;
		blit.source.h=output->height;
		blit.destination.texture=swap;
		blit.destination.w=w;
		blit.destination.h=h;
		blit.load_op=SDL_GPU_LOADOP_DONT_CARE;
		blit.filter=SDL_GPU_FILTER_NEAREST;
		SDL_BlitGPUTexture(cmd,&blit);
	}
	Uint64 recorded=c->tracePresent?SDL_GetTicksNS():0;
	int ok=submit_command(c,cmd);
	if(c->tracePresent) {
		Uint64 end=SDL_GetTicksNS();
		if(c->display) SDL_Log("DIRECT_PRESENT");
		SDL_Log("PRESENT_NS,%llu,%llu,%llu,%llu,%llu,%llu",
			(unsigned long long)(flushed-begin),(unsigned long long)(ready-flushed),
			(unsigned long long)(acquired-ready),
			(unsigned long long)(recorded-acquired),(unsigned long long)(end-recorded),
			(unsigned long long)c->copiedRegions);
		c->copiedRegions=0;
	}
	return ok;
}
static float decode_half(Uint16 value) {
	int exponent=(value>>10)&31;
	int mantissa=value&1023;
	float result;
	if(!exponent) result=ldexpf((float)mantissa,-24);
	else if(exponent==31) result=mantissa?NAN:INFINITY;
	else result=ldexpf((float)(1024+mantissa),exponent-25);
	return value&32768?-result:result;
}
static int read_pixels(GPUContext *c,GPUFrame *frame,int x,int y,int w,int h,unsigned char *pixels,int pitch,int floating) {
	if(!flush(c)) return 0;
	GPUFrame *f=frame?frame:(c->display?c->display:c->backbuffer);
	if(!f || x<0 || y<0 || w>f->width || h>f->height || x>f->width-w || y>f->height-h) return fail("Read rectangle outside surface");
	if(!frame && !floating && f->kind!=0) return fail("GrabPixmap cannot capture an HDR window; read a floating-point render image instead");
	if(floating ? (f->kind!=2 && f->kind!=3) : f->kind!=0) return fail("Readback format mismatch");
	int bpp=f->bytesPerUnit;
	Uint64 row=((Uint64)w*bpp+255)&~(Uint64)255;
	if(row*h>0xffffffffu) return fail("Readback is too large");
	SDL_GPUTransferBufferCreateInfo info={SDL_GPU_TRANSFERBUFFERUSAGE_DOWNLOAD,(Uint32)(row*h),0};
	SDL_GPUTransferBuffer *transfer=SDL_CreateGPUTransferBuffer(c->device,&info);
	if(!transfer) return 0;
	SDL_GPUCommandBuffer *cmd=acquire_command(c);
	if(!cmd) { SDL_ReleaseGPUTransferBuffer(c->device,transfer); return 0; }
	SDL_GPUCopyPass *pass=SDL_BeginGPUCopyPass(cmd);
	SDL_GPUTextureRegion source={0};
	source.texture=f->texture;
	source.x=x;
	source.y=y;
	source.w=w;
	source.h=h;
	source.d=1;
	SDL_GPUTextureTransferInfo dest={transfer,0,(Uint32)row/bpp,(Uint32)h};
	SDL_DownloadFromGPUTexture(pass,&source,&dest);
	SDL_EndGPUCopyPass(pass);
	SDL_GPUFence *fence=SDL_SubmitGPUCommandBufferAndAcquireFence(cmd);
	int ok=0;
	if(fence && SDL_WaitForGPUFences(c->device,true,&fence,1)) {
		/* The synchronous download also completes all earlier queue work. */
		if(c->tracked) retire_commands(c,c->tracked);
		const unsigned char *mapped=SDL_MapGPUTransferBuffer(c->device,transfer,false);
		if(mapped) {
			for(int yy=0;yy<h;++yy) {
				if(!floating) {
					memcpy(pixels+(size_t)yy*pitch,mapped+yy*row,(size_t)w*4);
					continue;
				}
				for(int xx=0;xx<w;++xx) {
					float value[4];
					const unsigned char *sourcePixel=mapped+yy*row+(size_t)xx*bpp;
					if(f->kind==2) {
						Uint16 halves[4];
						memcpy(halves,sourcePixel,8);
						for(int k=0;k<4;++k) value[k]=decode_half(halves[k]);
					} else memcpy(value,sourcePixel,16);
					if(f->target) for(int k=0;k<3;++k) value[k]=value[3]>0?value[k]/value[3]:0;
					memcpy(pixels+(size_t)yy*pitch+(size_t)xx*16,value,16);
				}
			}
			SDL_UnmapGPUTransferBuffer(c->device,transfer);
			ok=1;
		}
	}
	if(fence) SDL_ReleaseGPUFence(c->device,fence);
	SDL_ReleaseGPUTransferBuffer(c->device,transfer);
	if(ok && !floating && frame && frame->target) for(int yy=0;yy<h;++yy) for(int xx=0;xx<w;++xx) {
		unsigned char *p=pixels+(size_t)yy*pitch+xx*4;
		int a=p[3];
		for(int k=0;k<3;++k) p[k]=a?clampi((p[k]*255+a/2)/a,0,255):0;
	}
	return ok;
}

int m2d_gpu_read(GPUContext *c,GPUFrame *frame,int x,int y,int w,int h,unsigned char *pixels,int pitch) {
	return read_pixels(c,frame,x,y,w,h,pixels,pitch,0);
}
int m2d_gpu_read_float(GPUContext *c,GPUFrame *frame,unsigned char *pixels) {
	GPUFrame *f=frame?frame:(c->display?c->display:c->backbuffer);
	if(!f) return fail("Window backbuffer is unavailable");
	return read_pixels(c,frame,0,0,f->width,f->height,pixels,f->width*16,1);
}

/* Borrowed device and a scoped window overlay for native GPU integrations.
 * Callbacks are native C functions and must not throw or re-enter Max2D. */
SDL_GPUDevice *m2d_gpu_device(GPUContext *c) { return c->device; }
int m2d_gpu_window_format(GPUContext *c) { return texture_format(c->windowKind); }
void m2d_gpu_target_clip(GPUContext *c,int *x,int *y,int *w,int *h) {
	*x=c->clip.x; *y=c->clip.y; *w=c->clip.w; *h=c->clip.h;
}
int m2d_gpu_target_format(GPUContext *c,GPUFrame *target) {
	return texture_format(target ? target->kind : c->windowKind);
}
static int overlay(GPUContext *c,GPUFrame *target,int clipped,
	void (*prepare)(void *, SDL_GPUCommandBuffer *),
	void (*draw)(void *, SDL_GPUCommandBuffer *, SDL_GPURenderPass *), void *data) {
	if (!prepare || !draw) return fail("overlay callbacks are required");
	if (target && (target->owner!=c || !target->target)) return fail("invalid overlay target");
	GPUFrame *destination=target ? target : c->backbuffer;
	if (!destination) return fail("overlay target is not available");
	if (clipped && (!c->clip.w || !c->clip.h)) return 1;
	if (!flush(c)) return 0;
	if (c->display && (!target || target==c->display) && !preserve_window(c)) return 0;
	if (target) target->opaqueW=0;
	SDL_GPUCommandBuffer *cmd = acquire_command(c);
	if (!cmd) return 0;
	prepare(data, cmd);
	SDL_GPUColorTargetInfo colour = {0};
	colour.texture = destination->texture;
	colour.load_op = SDL_GPU_LOADOP_LOAD;
	colour.store_op = SDL_GPU_STOREOP_STORE;
	SDL_GPURenderPass *pass = SDL_BeginGPURenderPass(cmd, &colour, 1, NULL);
	if (!pass) { SDL_CancelGPUCommandBuffer(cmd); return 0; }
	if (clipped) SDL_SetGPUScissor(pass,&c->clip);
	draw(data, cmd, pass);
	SDL_EndGPURenderPass(pass);
	if (!submit_command(c,cmd)) return 0;
	if (target) target->requiresSampling=1;
	if (target && target->automatic) target->dirty=1;
	return 1;
}
int m2d_gpu_window_overlay(GPUContext *c,
	void (*prepare)(void *, SDL_GPUCommandBuffer *),
	void (*draw)(void *, SDL_GPUCommandBuffer *, SDL_GPURenderPass *), void *data) {
	return overlay(c,NULL,0,prepare,draw,data);
}
int m2d_gpu_target_overlay(GPUContext *c,GPUFrame *target,
	void (*prepare)(void *, SDL_GPUCommandBuffer *),
	void (*draw)(void *, SDL_GPUCommandBuffer *, SDL_GPURenderPass *), void *data) {
	return overlay(c,target,1,prepare,draw,data);
}

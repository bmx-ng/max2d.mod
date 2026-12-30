#include <max2d.mod/core.mod/blend.h>
#include <max2d.mod/shadereffects.mod/package.h>
/* Desktop GL 2.1 / GLSL 1.20, with EXT framebuffer objects. */
#include "pub.mod/glew.mod/GL/glew.h"
#include <stdlib.h>
#include <stdio.h>
#include <stdint.h>
#include <math.h>
#include <string.h>
#include <limits.h>

#include "geometry.h"
enum { INDEXED_QUADS = 4096 };
typedef struct { uint64_t serial; GLuint texture, fbo; int width,height,target,mipmapped,mip_dirty,coverage,bytes_per_pixel; GLenum upload_type,compressed_format; int block_bytes; } M2DGLFrame;
typedef struct M2DGLProgram {
    GLuint program;
    GLint clip_map,coverage, transform, textured, source_target, source_premult, premultiply, mask, parameters;
    const void *key;
    int base_level_only, nearest_taps, user_slots, abi, samplers;
    char *package_key;
    GLint user_parameters, auxiliary_target[4];
    struct M2DGLProgram *next;
} M2DGLProgram;
typedef struct {
    void *overlay;
    void (*release_overlay)(void *);
    GeometryCache geometry;
    M2DGLProgram instances;
    GLuint corners;
    M2DGLProgram multi;
    GLint multi_info;
    int64_t multi_draws,texture_slots;
    uint64_t serial,last_texture,last_target;
    int64_t draws,texture_changes,target_changes,scissors,clip_draws,clip_bytes;
    int use_instances,core_instances;
    int64_t instanced_quads;
    M2DGLProgram base, *effects, *effect;
 /* Native material layouts share this capacity; public package limits are unchanged. */
    float effect_parameters[M2D_NATIVE_PARAMETER_SLOTS*4];
    M2DGLFrame *auxiliary[4];
    GLuint buffer, white, indices;
    float *expanded;
    size_t capacity;
    int width,height,clip[4];
    GLushort clips[INDEXED_QUADS][4];
    int saved_clips;
    float sx,sy,ox,oy;
} M2DGL;
static char error[2048];
const char *m2d_gl_error(void) { return error; }
static int fail(const char *message) { snprintf(error,sizeof(error),"%s",message); return 0; }
static int checked(void) {
    GLenum e=glGetError();
    if(e==GL_NO_ERROR) return 1;
    snprintf(error,sizeof(error),"OpenGL error 0x%x",e); return 0;
}
#include "geometry.inc"
static GLuint shader(GLenum type,const char *source) {
    GLuint s=glCreateShader(type); GLint ok=0;
    glShaderSource(s,1,&source,NULL); glCompileShader(s); glGetShaderiv(s,GL_COMPILE_STATUS,&ok);
    if(!ok) { glGetShaderInfoLog(s,sizeof(error),NULL,error); glDeleteShader(s); return 0; }
    return s;
}
static const char *vertex_source="#version 120\nattribute vec4 clipBox; varying vec4 limits; attribute vec2 position; attribute vec4 colour; attribute vec2 uv;\n"
        "uniform vec4 transform; varying vec4 tint; varying vec2 texcoord; attribute vec4 bounds; attribute float ramp; varying vec4 shape; varying float edge;\n"
        "void main(){ limits=clipBox; gl_Position=vec4(position*transform.xy+transform.zw,0.0,1.0); tint=colour; texcoord=uv; shape=bounds; edge=ramp; }";

static const char *instance_vertex_source=
#include "instance.vert.inc"
;

static int program_init(M2DGLProgram *p,const char *source,const char *vertex) {
    GLuint v=shader(GL_VERTEX_SHADER,vertex); if(!v) return 0;
    GLuint f=shader(GL_FRAGMENT_SHADER,source); if(!f) {glDeleteShader(v);return 0;}
    p->program=glCreateProgram(); glAttachShader(p->program,v);glAttachShader(p->program,f);
    int compact=vertex==instance_vertex_source;
    glBindAttribLocation(p->program,0,"position");
    glBindAttribLocation(p->program,1,"colour");
    glBindAttribLocation(p->program,2,compact ? "originAndX" : "uv");
    glBindAttribLocation(p->program,3,compact ? "yAndStart" : "bounds");
    glBindAttribLocation(p->program,4,compact ? "endAndStyle" : "ramp");
    glBindAttribLocation(p->program,5,"clipBox");
    glLinkProgram(p->program);glDeleteShader(v);glDeleteShader(f);
    GLint ok=0;glGetProgramiv(p->program,GL_LINK_STATUS,&ok);
    if(!ok) {glGetProgramInfoLog(p->program,sizeof(error),NULL,error);glDeleteProgram(p->program);p->program=0;return 0;}
    p->transform=glGetUniformLocation(p->program,"transform");
    p->clip_map=glGetUniformLocation(p->program,"clipMap");
    p->coverage=glGetUniformLocation(p->program,"coverage");
    p->textured=glGetUniformLocation(p->program,"textured");
    p->source_target=glGetUniformLocation(p->program,"sourceTarget");
    p->source_premult=glGetUniformLocation(p->program,"sourcePremult");
    p->premultiply=glGetUniformLocation(p->program,"premultiply");
    p->mask=glGetUniformLocation(p->program,"mask");
    const char *target_names[]={"secondTarget","thirdTarget","fourthTarget","fifthTarget"};
    for(int i=0;i<4;i++) p->auxiliary_target[i]=glGetUniformLocation(p->program,target_names[i]);
    p->parameters=glGetUniformLocation(p->program,"parameters");
    GLint previous=0;glGetIntegerv(GL_CURRENT_PROGRAM,&previous);
    glUseProgram(p->program);glUniform1i(glGetUniformLocation(p->program,"image"),0);
    const char *image_names[]={"secondImage","thirdImage","fourthImage","fifthImage"};
    for(int i=0;i<4;i++) glUniform1i(glGetUniformLocation(p->program,image_names[i]),i+1);
    glUseProgram(previous);
    if(!checked()) {glDeleteProgram(p->program);p->program=0;return 0;}
    return 1;
}
/* Optional providers own the stable key and source; the context owns the cache. */
void *m2d_gl_find_image_effect(M2DGL *c,const void *key) {
    for(M2DGLProgram *p=c->effects;p;p=p->next) if(p->key==key) return p;
    return NULL;
}
void *m2d_gl_create_image_effect(M2DGL *c,const void *key,const char *source,int base_level_only) {
    M2DGLProgram *p=m2d_gl_find_image_effect(c,key);
    if(p) return p;
    p=calloc(1,sizeof(*p));if(!p) {fail("Out of memory");return NULL;}
    if(!program_init(p,source,vertex_source)) {free(p);return NULL;}
    p->key=key;p->base_level_only=base_level_only;p->next=c->effects;c->effects=p;
    return p;
}
/* Package cache keys are copied: asset lifetime is independent of contexts. */
// Native Direct3D assets share the package owner; this adapter uses only GLSL.
void *m2d_gl_package_shader(M2DGL *c,const M2DPackage *package) {
    if(!package || package->slots<1 || package->slots>M2D_NATIVE_PARAMETER_SLOTS) {fail("Invalid native shader parameter count");return NULL;}
    if(package->samplers<1 || package->samplers>5 ||
       (package->samplers>3 && package->abi!=M2D_NATIVE_MATERIAL_ABI) ||
       (package->abi==M2D_NATIVE_MATERIAL_ABI && package->slots<package->samplers-1)) {
        fail("Invalid native shader texture layout");return NULL;
    }
    if(!package->glsl) {fail("No OpenGL asset for this package ABI");return NULL;}
    for(M2DGLProgram *p=c->effects;p;p=p->next)
        if(p->package_key && !strcmp(p->package_key,package->key)) return p;
    M2DGLProgram *p=calloc(1,sizeof(*p));
    if(!p) {fail("Out of memory");return NULL;}
    if(!program_init(p,(const char *)package->glsl,vertex_source)) {free(p);return NULL;}
    p->package_key=malloc(strlen(package->key)+1);
    if(!p->package_key) {glDeleteProgram(p->program);free(p);fail("Out of memory");return NULL;}
    strcpy(p->package_key,package->key);
    p->user_slots=package->slots;p->abi=package->abi;p->samplers=package->samplers;
    p->base_level_only=p->nearest_taps=package->abi>=2;
    p->user_parameters=glGetUniformLocation(p->program,"p[0]");
    p->next=c->effects;c->effects=p;
    return p;
}
static void select_package(M2DGL *c,M2DGLProgram *p,const float *values,M2DGLFrame **textures,int count) {
    c->effect=p;
    memcpy(c->effect_parameters,values,(size_t)p->user_slots*4*sizeof(float));
    for(int i=0;i<4;i++) {
        M2DGLFrame *frame=i<count?textures[i]:NULL;
        c->auxiliary[i]=frame;
        if(!frame) continue;
        int modes=p->abi==M2D_NATIVE_MATERIAL_ABI?p->samplers-1:
            ((p->abi==5 || p->abi==M2D_NATIVE_LIGHTING_ABI)?2:1);
        int slot=(p->abi==M2D_NATIVE_MATERIAL_ABI?p->user_slots-modes+i:
            (i==0?p->user_slots-modes:p->user_slots-1))*4;
        c->effect_parameters[slot]=(float)frame->coverage;
        c->effect_parameters[slot+1]=(float)(frame->target || (frame->mipmapped && !frame->coverage));
    }
}
int m2d_gl_select_texture_set(M2DGL *c,M2DGLProgram *p,const float *values,M2DGLFrame **textures,int count) {
    if(!p || !values || count<0 || count>4 || count!=p->samplers-1)
        return fail("Texture count does not match native shader");
    for(int i=0;i<count;i++) if(!textures[i]) return fail("Missing native shader texture");
    select_package(c,p,values,textures,count);
    return 1;
}
void m2d_gl_select_package_effect(M2DGL *c,M2DGLProgram *p,const float *values,M2DGLFrame *second,M2DGLFrame *third) {
    M2DGLFrame *textures[]={second,third};
    select_package(c,p,values,textures,third?2:(second?1:0));
}
void m2d_gl_select_image_effect(M2DGL *c,M2DGLProgram *p,float x,float y,float z,float w) {
    c->effect=p;memset(c->auxiliary,0,sizeof(c->auxiliary));
    c->effect_parameters[0]=x;c->effect_parameters[1]=y;c->effect_parameters[2]=z;c->effect_parameters[3]=w;
}
/* Native overlays borrow the current framebuffer and the physical,
   top-left scissor. Resources belong to this GL context. */
void **m2d_gl_overlay(M2DGL *c,M2DGLFrame *target,int *view,void (*release)(void *)) {
    if(c->release_overlay && c->release_overlay!=release)return NULL;
    c->release_overlay=release;
    view[0]=c->clip[0];view[1]=c->height-c->clip[1]-c->clip[3];
    view[2]=c->clip[2];view[3]=c->clip[3];
    view[4]=target?target->fbo:0;
    if(target)target->mip_dirty=target->mipmapped;
    return &c->overlay;
}
void m2d_gl_close(M2DGL *c) {
    if(!c) return;
    if(c->overlay)c->release_overlay(c->overlay);
    m2d_gl_geometry_mode(c,0,0);
    if(c->white) glDeleteTextures(1,&c->white);
    if(c->multi.program) glDeleteProgram(c->multi.program);
    if(c->instances.program) glDeleteProgram(c->instances.program);
    if(c->corners) glDeleteBuffers(1,&c->corners);
    if(c->indices) glDeleteBuffers(1,&c->indices);
    if(c->buffer) glDeleteBuffers(1,&c->buffer);
    while(c->effects) {
        M2DGLProgram *p=c->effects;c->effects=p->next;
        glDeleteProgram(p->program);free(p->package_key);free(p);
    }
    if(c->base.program) glDeleteProgram(c->base.program);
    free(c->expanded);
    free(c);
}
void *m2d_gl_open(void) {
    GLenum result=glewInit();
#ifdef __linux__
    /* GLEW loads desktop GL before probing GLX. SDL Wayland uses EGL and
       has no GLX display. We use no GLX entry points in this renderer. */
    if(result==GLEW_ERROR_NO_GLX_DISPLAY) result=GLEW_OK;
#endif
    if(result!=GLEW_OK) { fail((const char *)glewGetErrorString(result)); return NULL; }
    while(glGetError()!=GL_NO_ERROR) {}
    if(!GLEW_VERSION_2_1 || !GLEW_EXT_framebuffer_object) {
        fail("Requires desktop OpenGL 2.1 and EXT_framebuffer_object"); return NULL;
    }
    /* Ordinary and supplied-mip assets are straight-alpha; auto-mip assets and framebuffer
       textures are premultiplied. Only framebuffer textures are vertically
       inverted. Convert in the shader, including SOLID/SHADE, so
       target composition never needs a CPU readback or a second texture. */
	/* Alpha-only textures need explicit white RGB to match PF_A8 pixmaps. */
    const char *fs="#version 120\n"
#include "draw.frag.inc"
    ;
    const char *multi_fs="#version 120\n#define MULTI\n"
#include "draw.frag.inc"
    ;
    M2DGL *c=calloc(1,sizeof(*c));if(!c) {fail("Out of memory");return NULL;}
    if(!program_init(&c->base,fs,vertex_source)) {m2d_gl_close(c);return NULL;}
    c->core_instances=GLEW_VERSION_3_3 && glDrawArraysInstanced && glVertexAttribDivisor;
    int arb=GLEW_ARB_draw_instanced && GLEW_ARB_instanced_arrays &&
            glDrawArraysInstancedARB && glVertexAttribDivisorARB;
    if (c->core_instances || arb) {
        /* Optional shader failure must leave the original program usable. */
        M2DGLProgram candidate={0};
        if (program_init(&candidate,fs,instance_vertex_source)) {
            /* Strip order 1,2,0,3 shares the original 0-2 diagonal and winding. */
            static const GLfloat corners[]={1,0, 1,1, 0,0, 0,1};
            glGenBuffers(1,&c->corners);
            glBindBuffer(GL_ARRAY_BUFFER,c->corners);
            glBufferData(GL_ARRAY_BUFFER,sizeof(corners),corners,GL_STATIC_DRAW);
            glBindBuffer(GL_ARRAY_BUFFER,0);
            if (checked()) c->instances=candidate;
            else glDeleteProgram(candidate.program);
        }
    }
    GLint units=0;
    glGetIntegerv(GL_MAX_TEXTURE_IMAGE_UNITS,&units);
    if (c->instances.program && units>=8) {
        M2DGLProgram candidate={0};
        if (program_init(&candidate,multi_fs,instance_vertex_source)) {
            const GLint slots[8]={0,1,2,3,4,5,6,7};
            GLint previous=0;
            glGetIntegerv(GL_CURRENT_PROGRAM,&previous);
            glUseProgram(candidate.program);
            glUniform1iv(glGetUniformLocation(candidate.program,"images[0]"),8,slots);
            c->multi_info=glGetUniformLocation(candidate.program,"info[0]");
            glUseProgram(previous);
            if (checked() && c->multi_info>=0) c->multi=candidate;
            else glDeleteProgram(candidate.program);
        }
    }
    glGenBuffers(1,&c->buffer);
    glActiveTexture(GL_TEXTURE0);glGenTextures(1,&c->white);glBindTexture(GL_TEXTURE_2D,c->white);
    const uint8_t white[4]={255,255,255,255};
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,1,1,0,GL_RGBA,GL_UNSIGNED_BYTE,white);
    if(!checked()) {m2d_gl_close(c); return NULL;}
    return c;
}
void m2d_gl_destroy(M2DGLFrame *f) {
    if(!f) return;
    if(f->fbo) glDeleteFramebuffersEXT(1,&f->fbo);
    if(f->texture) glDeleteTextures(1,&f->texture);
    free(f);
}
int m2d_gl_compressed_supported(void) {
	return GLEW_EXT_texture_compression_s3tc!=0;
}
int m2d_gl_float_supported(int bits) {
	return (GLEW_ARB_texture_float||GLEW_APPLE_float_pixels||GLEW_VERSION_3_0) &&
		(bits==32 || (bits==16 && (GLEW_ARB_half_float_pixel||GLEW_APPLE_float_pixels||GLEW_VERSION_3_0)));
}
int m2d_gl_float_target_supported(int bits) {
	if(!m2d_gl_float_supported(bits)) return 0;
	return GLEW_ARB_color_buffer_float || GLEW_VERSION_3_0 ||
		(bits==16 && GLEW_APPLE_float_pixels && glewGetExtension("GL_APPLEX_color_buffer_float_16_blend"));
}
void *m2d_gl_create(int w,int h,int flags,int target,int storage,int levels) {
	int compressed=storage==4 || storage==5;
	if(compressed && (target || !levels || !m2d_gl_compressed_supported())) {
		fail("Compressed texture request unsupported");
		return NULL;
	}
	int coverage=storage==1;
	int bits=storage==2?16:storage==3?32:0;
	if(bits && ((target && !m2d_gl_float_target_supported(bits)) || ((flags&4) && !levels) || !m2d_gl_float_supported(bits))) {
		fail("Floating-point texture request unsupported");
		return NULL;
	}
    GLint max=0; glGetIntegerv(GL_MAX_TEXTURE_SIZE,&max);
    if(w<=0 || h<=0 || w>max || h>max) {fail("Texture dimensions exceed OpenGL limits");return NULL;}
    M2DGLFrame *f=calloc(1,sizeof(*f)); if(!f) {fail("Out of memory");return NULL;}
	f->coverage=coverage;
	f->compressed_format=compressed?(storage==4?GL_COMPRESSED_RGBA_S3TC_DXT1_EXT:GL_COMPRESSED_RGBA_S3TC_DXT5_EXT):0;
	f->block_bytes=compressed?(storage==4?8:16):0;
	f->bytes_per_pixel=bits?bits/2:coverage?1:4;
	f->upload_type=bits==16?GL_HALF_FLOAT_ARB:bits==32?GL_FLOAT:GL_UNSIGNED_BYTE;
    f->width=w; f->height=h; f->target=target;
	/* Only automatically generated chains use premultiplied storage. */
	f->mipmapped=(flags&4)!=0 && !levels;
	f->mip_dirty=f->mipmapped;
    glActiveTexture(GL_TEXTURE0); glGenTextures(1,&f->texture); glBindTexture(GL_TEXTURE_2D,f->texture);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,(f->mipmapped || levels>1)?
        ((flags&2)?GL_LINEAR_MIPMAP_LINEAR:GL_NEAREST_MIPMAP_NEAREST):((flags&2)?GL_LINEAR:GL_NEAREST));
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,(flags&2)?GL_LINEAR:GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE); glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
	int level_width=w,level_height=h;
	for(int level=0;level<(levels?levels:1);++level) {
		if(compressed) {
			size_t size=((size_t)level_width+3)/4*((level_height+3)/4)*f->block_bytes;
			if(size>INT_MAX) {
				m2d_gl_destroy(f);
				fail("Compressed texture is too large");
				return NULL;
			}
			glCompressedTexImage2D(GL_TEXTURE_2D,level,f->compressed_format,level_width,level_height,0,(GLsizei)size,NULL);
		} else {
			glTexImage2D(GL_TEXTURE_2D,level,bits==16?GL_RGBA16F_ARB:bits==32?GL_RGBA32F_ARB:coverage?GL_ALPHA8:GL_RGBA8,level_width,level_height,0,coverage?GL_ALPHA:GL_RGBA,f->upload_type,NULL);
		}
		level_width=level_width>1?level_width/2:1;
		level_height=level_height>1?level_height/2:1;
	}
	if(levels) glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,levels-1);
    if(target) {
        GLint old; glGetIntegerv(GL_FRAMEBUFFER_BINDING_EXT,&old);
        glGenFramebuffersEXT(1,&f->fbo); glBindFramebufferEXT(GL_FRAMEBUFFER_EXT,f->fbo);
        glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT,GL_COLOR_ATTACHMENT0_EXT,GL_TEXTURE_2D,f->texture,0);
        GLenum status=glCheckFramebufferStatusEXT(GL_FRAMEBUFFER_EXT);
        if(status==GL_FRAMEBUFFER_COMPLETE_EXT) {
            GLboolean scissor=glIsEnabled(GL_SCISSOR_TEST); glDisable(GL_SCISSOR_TEST);
            glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE); glClearColor(0,0,0,0); glClear(GL_COLOR_BUFFER_BIT);
            if(scissor) glEnable(GL_SCISSOR_TEST);
        }
        glBindFramebufferEXT(GL_FRAMEBUFFER_EXT,old);
        if(status!=GL_FRAMEBUFFER_COMPLETE_EXT) {m2d_gl_destroy(f);fail("Incomplete OpenGL framebuffer");return NULL;}
    }
    if(!checked()) {m2d_gl_destroy(f); return NULL;}
    return f;
}
int m2d_gl_update_compressed(M2DGLFrame *f,int level,const uint8_t *pixels,int pitch,int w,int h) {
	size_t row_bytes=((size_t)w+3)/4*f->block_bytes;
	size_t rows=((size_t)h+3)/4;
	size_t size=row_bytes*rows;
	if(!f->compressed_format || size>INT_MAX) return fail("Invalid compressed upload");
	uint8_t *packed=NULL;
	if((size_t)pitch!=row_bytes) {
		packed=malloc(size);
		if(!packed) return fail("Out of memory");
		for(size_t row=0;row<rows;++row) memcpy(packed+row*row_bytes,pixels+row*pitch,row_bytes);
		pixels=packed;
	}
	glActiveTexture(GL_TEXTURE0);
	glBindTexture(GL_TEXTURE_2D,f->texture);
	glCompressedTexSubImage2D(GL_TEXTURE_2D,level,0,0,w,h,f->compressed_format,(GLsizei)size,pixels);
	free(packed);
	return checked();
}
/* Supplied levels retain their straight-alpha bytes. */
int m2d_gl_update_level(M2DGLFrame *f,int level,const uint8_t *pixels,int pitch,int w,int h) {
	glActiveTexture(GL_TEXTURE0);
	glBindTexture(GL_TEXTURE_2D,f->texture);
	glPixelStorei(GL_UNPACK_ALIGNMENT,1);
	uint8_t *packed=NULL;
	if(pitch%f->bytes_per_pixel) {
		if((size_t)w>SIZE_MAX/(size_t)h/(size_t)f->bytes_per_pixel) return fail("Texture update is too large");
		size_t row_bytes=(size_t)w*f->bytes_per_pixel;
		packed=malloc(row_bytes*h);
		if(!packed) return fail("Out of memory");
		for(int row=0;row<h;++row) memcpy(packed+row*row_bytes,pixels+(size_t)row*pitch,row_bytes);
		pixels=packed;
		glPixelStorei(GL_UNPACK_ROW_LENGTH,0);
	} else {
		glPixelStorei(GL_UNPACK_ROW_LENGTH,pitch/f->bytes_per_pixel);
	}
	glTexSubImage2D(GL_TEXTURE_2D,level,0,0,w,h,f->coverage?GL_ALPHA:GL_RGBA,f->upload_type,pixels);
	glPixelStorei(GL_UNPACK_ROW_LENGTH,0);
	free(packed);
	return checked();
}
/* pixels starts at the upload region; x/y locate it in the destination. */
int m2d_gl_update(M2DGLFrame *f,const uint8_t *pixels,int pitch,int x,int y,int w,int h) {
    glActiveTexture(GL_TEXTURE0); glBindTexture(GL_TEXTURE_2D,f->texture);
    glPixelStorei(GL_UNPACK_ALIGNMENT,1);
    const uint8_t *data=pixels;
    uint8_t *converted=NULL;
    if(f->mipmapped) {
        /* Average premultiplied colours so invisible RGB cannot bleed into
           lower levels. CPU pixels and locks continue to use straight alpha. */
        if((size_t)w>SIZE_MAX/4/(size_t)h) return fail("Texture update is too large");
        converted=malloc((size_t)w*h*4);
        if(!converted) return fail("Out of memory");
        for(int row=0;row<h;++row) for(int col=0;col<w;++col) {
            const uint8_t *p=data+(size_t)row*pitch+col*4;
            uint8_t *q=converted+((size_t)row*w+col)*4;
            for(int k=0;k<3;++k) q[k]=(p[k]*p[3]+127)/255;
            q[3]=p[3];
        }
        data=converted;glPixelStorei(GL_UNPACK_ROW_LENGTH,0);
    } else if(pitch%f->bytes_per_pixel) {
		if((size_t)w>SIZE_MAX/(size_t)h/(size_t)f->bytes_per_pixel) return fail("Texture update is too large");
		size_t row_bytes=(size_t)w*f->bytes_per_pixel;
		converted=malloc(row_bytes*h);
		if(!converted) return fail("Out of memory");
		for(int row=0;row<h;++row) memcpy(converted+row*row_bytes,pixels+(size_t)row*pitch,row_bytes);
		data=converted;
		glPixelStorei(GL_UNPACK_ROW_LENGTH,0);
	} else glPixelStorei(GL_UNPACK_ROW_LENGTH,pitch/f->bytes_per_pixel);
    glTexSubImage2D(GL_TEXTURE_2D,0,x,y,w,h,f->coverage?GL_ALPHA:GL_RGBA,f->upload_type,data);
    glPixelStorei(GL_UNPACK_ROW_LENGTH,0);free(converted);
    if(!checked()) return 0;
    f->mip_dirty=f->mipmapped;
    return 1;
}
static int clampi(int x,int a,int b) {return x<a?a:x>b?b:x;}
int m2d_gl_view(M2DGL *c,M2DGLFrame *f,int width,int height,int ox,int oy,int vw,int vh,float sx,float sy,int x,int y,int w,int h) {
    c->width=width; c->height=height; c->sx=sx;c->sy=sy;c->ox=ox;c->oy=oy;
    /* Scissor edges are physical pixels, with a bottom-left GL origin.
       A zero logical extent stays empty even under fractional scaling. */
    int l=clampi(ox+(int)floorf(x*sx),ox,ox+vw), t=clampi(oy+(int)floorf(y*sy),oy,oy+vh);
    int r=w?clampi(ox+(int)ceilf((x+w)*sx),ox,ox+vw):l;
    int b=h?clampi(oy+(int)ceilf((y+h)*sy),oy,oy+vh):t;
    c->clip[0]=l;c->clip[1]=height-b;c->clip[2]=r>l?r-l:0;c->clip[3]=b>t?b-t:0;
	if(GLEW_ARB_color_buffer_float) glClampColorARB(GL_CLAMP_FRAGMENT_COLOR_ARB,GL_FIXED_ONLY_ARB);
	else if(GLEW_VERSION_3_0) glClampColor(GL_CLAMP_FRAGMENT_COLOR,GL_FIXED_ONLY);
    glBindFramebufferEXT(GL_FRAMEBUFFER_EXT,f?f->fbo:0);
    glViewport(0,0,width,height); glEnable(GL_SCISSOR_TEST); glScissor(c->clip[0],c->clip[1],c->clip[2],c->clip[3]); c->scissors++;
    return checked();
}
static const GLenum blendFactors[]={0,GL_ZERO,GL_ONE,GL_SRC_COLOR,GL_ONE_MINUS_SRC_COLOR,GL_SRC_ALPHA,GL_ONE_MINUS_SRC_ALPHA,GL_DST_COLOR,GL_ONE_MINUS_DST_COLOR,GL_DST_ALPHA,GL_ONE_MINUS_DST_ALPHA};
static const GLenum blendOps[]={0,GL_FUNC_ADD,GL_FUNC_SUBTRACT,GL_FUNC_REVERSE_SUBTRACT,GL_MIN,GL_MAX};
int m2d_gl_blend(int mode) {
	M2DBlend b;
	return (mode>=1 && mode<=5) || m2d_blend_decode(mode,&b);
}
int m2d_gl_instancing(M2DGL *c,int enabled) {
    c->use_instances=enabled && c->instances.program;
    return c->use_instances;
}

static void instance_divisors(M2DGL *c,int clipped,GLuint divisor) {
    for (GLuint i=1;i<=(clipped?5:4);i++) {
        if (c->core_instances) glVertexAttribDivisor(i,divisor);
        else glVertexAttribDivisorARB(i,divisor);
    }
}

int m2d_gl_multi_available(M2DGL *c) {
    return c->use_instances && c->multi.program && !c->effect;
}

static int submit(M2DGL *c,M2DGLFrame *dest,M2DGLFrame *f,int blend,int count,int stride,int indexed,M2DGLFrame **textures,int slots) {
    int instanced=stride==16 || stride==18;
    int multi=slots>3;
    for(int i=0;i<slots;i++) {
        if(textures[i]==dest) return fail("Cannot sample the current render target");
        if(!textures[i]->coverage) multi=1;
    }
    if (multi && (!instanced || !m2d_gl_multi_available(c))) return fail("Unsupported multi-texture draw");
    M2DGLProgram *p=multi ? &c->multi : (instanced ? &c->instances : (c->effect?c->effect:&c->base));
    for(int i=0;i<4;i++) if(c->auxiliary[i] && c->auxiliary[i]==dest)
        return fail("Effect texture cannot be the render destination");
    glUseProgram(p->program);
    if(c->effect) {
        if(p->user_slots) glUniform4fv(p->user_parameters,p->user_slots,c->effect_parameters);
        else glUniform4fv(p->parameters,1,c->effect_parameters);
    }
    glDisable(GL_DEPTH_TEST);glDisable(GL_STENCIL_TEST);glDisable(GL_CULL_FACE);glDisable(GL_ALPHA_TEST);
    glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
    glUniform4f(p->transform,2*c->sx/c->width,-2*c->sy/c->height,2*c->ox/c->width-1,1-2*c->oy/c->height);
	glUniform1i(p->coverage,f&&f->coverage);
    glUniform1i(p->textured,f!=NULL);glUniform1i(p->source_target,f&&f->target);
    glUniform1i(p->source_premult,f&&(f->target||(f->mipmapped&&!f->coverage)));
    glUniform1i(p->mask,blend==1);glUniform1i(p->premultiply,blend==3||blend==4||(dest&&blend<=2));
    /* Sampling parameters belong to each texture object in OpenGL 2.1.
       Bind complete textures even on unused units of the active program. */
    int generated=0;
    GLfloat info[8][3]={{0}};
    int units=multi ? 8 : (c->effect ? 1 : 3);
    for (int i=0;i<units;i++) {
        M2DGLFrame *image=i<slots ? textures[i] : (i==0 ? f : NULL);
        glActiveTexture(GL_TEXTURE0+i);
        glBindTexture(GL_TEXTURE_2D,image ? image->texture : c->white);
        if (!image) continue;
        if (image->mip_dirty) {
            glGenerateMipmapEXT(GL_TEXTURE_2D);
            if (!checked()) { glActiveTexture(GL_TEXTURE0); return 0; }
            image->mip_dirty=0;
            generated++;
        }
        if (multi) {
            info[i][0]=image->coverage;
            info[i][1]=image->target;
            info[i][2]=image->target || (image->mipmapped && !image->coverage);
        }
    }
    if (multi) glUniform3fv(c->multi_info,8,&info[0][0]);
    glActiveTexture(GL_TEXTURE0);
    for(int i=0;i<4;i++) {
        M2DGLFrame *frame=c->auxiliary[i];
        if(!frame) continue;
        glActiveTexture(GL_TEXTURE1+i);glBindTexture(GL_TEXTURE_2D,frame->texture);
        if(frame->mip_dirty) {
            glGenerateMipmapEXT(GL_TEXTURE_2D);
            if(!checked()) {glActiveTexture(GL_TEXTURE0);return 0;}
            frame->mip_dirty=0;generated++;
        }
        glUniform1i(p->auxiliary_target[i],frame->target);
    }
    glActiveTexture(GL_TEXTURE0);
    glBlendEquation(GL_FUNC_ADD);
    if(blend<=2) glDisable(GL_BLEND);
    else {
        glEnable(GL_BLEND);
        M2DBlend b;
        if(m2d_blend_decode(blend,&b)) {
            glBlendEquationSeparate(blendOps[b.op],blendOps[b.opAlpha]);
            glBlendFuncSeparate(blendFactors[b.src],blendFactors[b.dst],blendFactors[b.srcAlpha],blendFactors[b.dstAlpha]);
        }
        else if(blend==3) glBlendFuncSeparate(GL_ONE,GL_ONE_MINUS_SRC_ALPHA,GL_ONE,GL_ONE_MINUS_SRC_ALPHA);
        else if(blend==4) glBlendFuncSeparate(GL_ONE,GL_ONE,GL_ZERO,GL_ONE);
        else glBlendFuncSeparate(GL_DST_COLOR,GL_ZERO,GL_ZERO,GL_ONE);
    }
    glEnableVertexAttribArray(0);glEnableVertexAttribArray(1);glEnableVertexAttribArray(2);
    int clipped=stride==10 || stride==15 || stride==18;
    if (instanced) {
        glEnableVertexAttribArray(3); glEnableVertexAttribArray(4);
        glVertexAttribPointer(1,4,GL_FLOAT,GL_FALSE,stride*sizeof(float),(void*)(12*sizeof(float)));
        glVertexAttribPointer(2,4,GL_FLOAT,GL_FALSE,stride*sizeof(float),0);
        glVertexAttribPointer(3,4,GL_FLOAT,GL_FALSE,stride*sizeof(float),(void*)(4*sizeof(float)));
        glVertexAttribPointer(4,4,GL_FLOAT,GL_FALSE,stride*sizeof(float),(void*)(8*sizeof(float)));
        if (clipped && c->sx>0 && c->sy>0)
            glUniform4f(p->clip_map,c->ox,c->height-c->oy,1/c->sx,1/c->sy);
        else glUniform4f(p->clip_map,0,0,0,0);
    } else {
        glVertexAttribPointer(0,2,GL_FLOAT,GL_FALSE,stride*sizeof(float),(void*)0);
        glVertexAttribPointer(1,4,GL_FLOAT,GL_FALSE,stride*sizeof(float),(void*)(2*sizeof(float)));
        glVertexAttribPointer(2,2,GL_FLOAT,GL_FALSE,stride*sizeof(float),(void*)(6*sizeof(float)));
    }
    if (clipped) {
        glEnableVertexAttribArray(5);
        glVertexAttribPointer(5,4,GL_UNSIGNED_SHORT,GL_FALSE,stride*sizeof(float),(void*)((stride-2)*sizeof(float)));
    } else {
        glDisableVertexAttribArray(5);
        glVertexAttrib4f(5,0,0,1e9f,1e9f);
    }
    if (instanced) {
        glBindBuffer(GL_ARRAY_BUFFER,c->corners);
        glVertexAttribPointer(0,2,GL_FLOAT,GL_FALSE,0,0);
        instance_divisors(c,clipped,1);
    } else if (stride >= 13) {
        glEnableVertexAttribArray(3); glEnableVertexAttribArray(4);
        glVertexAttribPointer(3,4,GL_FLOAT,GL_FALSE,stride*sizeof(float),(void*)(8*sizeof(float)));
        glVertexAttribPointer(4,1,GL_FLOAT,GL_FALSE,stride*sizeof(float),(void*)(12*sizeof(float)));
    } else {
        glDisableVertexAttribArray(3); glDisableVertexAttribArray(4);
        glVertexAttrib4f(3,0,0,0,0); glVertexAttrib1f(4,0);
    }
    /* GLSL 1.20 has no core fragment textureLod. Restrict neighbourhood-effect sampling to
       level zero and restore the texture's existing mip range after the draw. */
    GLint base_level=0,max_level=0,min_filter=0,mag_filter=0;
    if(p->base_level_only && f) {
        glGetTexParameteriv(GL_TEXTURE_2D,GL_TEXTURE_BASE_LEVEL,&base_level);
        glGetTexParameteriv(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,&max_level);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_BASE_LEVEL,0);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,0);
    }
    if(p->nearest_taps && f) {
        glGetTexParameteriv(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,&min_filter);
        glGetTexParameteriv(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,&mag_filter);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    }
    GLint saved[4][4];
    int changed[4]={0};
    for(int i=0;i<4;i++) {
        M2DGLFrame *frame=c->auxiliary[i];
        if(!frame || frame==f) continue;
        int duplicate=0;
        for(int j=0;j<i;j++) if(frame==c->auxiliary[j]) duplicate=1;
        if(duplicate) continue;
        changed[i]=1;
        glActiveTexture(GL_TEXTURE1+i);
        glGetTexParameteriv(GL_TEXTURE_2D,GL_TEXTURE_BASE_LEVEL,&saved[i][0]);
        glGetTexParameteriv(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,&saved[i][1]);
        glGetTexParameteriv(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,&saved[i][2]);
        glGetTexParameteriv(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,&saved[i][3]);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_BASE_LEVEL,0);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,0);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    }
    if (clipped) glDisable(GL_SCISSOR_TEST);
    if (instanced) {
        if (c->core_instances) glDrawArraysInstanced(GL_TRIANGLE_STRIP,0,4,count);
        else glDrawArraysInstancedARB(GL_TRIANGLE_STRIP,0,4,count);
        instance_divisors(c,clipped,0);
        c->instanced_quads+=count;
    } else if (indexed) {
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,c->indices);
        glDrawElements(GL_TRIANGLES,count/4*6,GL_UNSIGNED_SHORT,0);
        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,0);
    } else glDrawArrays(GL_TRIANGLES,0,count);
    if (clipped) glEnable(GL_SCISSOR_TEST);
    for(int i=0;i<4;i++) if(changed[i]) {
        glActiveTexture(GL_TEXTURE1+i);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_BASE_LEVEL,saved[i][0]);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,saved[i][1]);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,saved[i][2]);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,saved[i][3]);
    }
    glActiveTexture(GL_TEXTURE0);
    if(p->nearest_taps && f) {
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,min_filter);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,mag_filter);
    }
    if(p->base_level_only && f) {
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_BASE_LEVEL,base_level);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAX_LEVEL,max_level);
    }
    if(!checked()) return 0;
    /* Serial numbers stay unique when OpenGL recycles texture names. */
    if (f && !f->serial) f->serial=++c->serial;
    if (dest && !dest->serial) dest->serial=++c->serial;
    uint64_t source=f ? f->serial : 0, target=dest ? dest->serial : 0;
    if (c->last_texture) {
        c->texture_changes+=c->last_texture!=source+1;
        c->target_changes+=c->last_target!=target+1;
    }
    c->last_texture=source+1;
    c->last_target=target+1;
    c->draws++;
    c->clip_draws+=clipped;
    if (multi) { c->multi_draws++; c->texture_slots+=slots; }
    if(dest) dest->mip_dirty=dest->mipmapped;
    return 1+generated;
}
int m2d_gl_submit(M2DGL *c,M2DGLFrame *dest,M2DGLFrame *f,int blend,const float *v,int count,int64_t *streamed) {
    GeometryPlan plan;
    geometry_plan(c,&plan,v,count,32,0);
    if (!upload_geometry(c,&plan,v,v,count,32,0,streamed)) return 0;
    return submit(c,dest,f,blend,count,8,0,NULL,0);
}

/* GL 2.1 does not require instanced arrays. Expand a whole affine batch once
   into reusable staging memory. Textured batches keep the ordinary layout. */
/* One immutable index pattern per context, sized for the core compact batch.
   Preserve the original diagonal and triangle order even for reflected quads. */
static int quad_indices(M2DGL *c) {
    if (c->indices) return 1;
    GLushort *indices=malloc(INDEXED_QUADS*6*sizeof(*indices));
    if (!indices) return fail("Cannot allocate OpenGL quad indices");
    for (int i=0;i<INDEXED_QUADS;i++) {
        GLushort *p=indices+6*i;
        p[0]=p[3]=4*i; p[1]=4*i+1; p[2]=p[4]=4*i+2; p[5]=4*i+3;
    }
    glGenBuffers(1,&c->indices);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,c->indices);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER,INDEXED_QUADS*6*sizeof(*indices),indices,GL_STATIC_DRAW);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER,0);
    free(indices);
    if (checked()) return 1;
    glDeleteBuffers(1,&c->indices);
    c->indices=0;
    return 0;
}

/* Snapshot only the quads appended since the previous clip change.
   The current scissor remains authoritative for clears and ordinary triangles. */
void m2d_gl_save_clip(M2DGL *c,int count) {
    const int *r=c->clip;
    while (c->saved_clips<count) {
        GLushort *out=c->clips[c->saved_clips++];
        out[0]=r[0]; out[1]=r[1]; out[2]=r[0]+r[2]; out[3]=r[1]+r[3];
    }
}

static int draw_quads(M2DGL *c,M2DGLFrame *dest,M2DGLFrame *f,int blend,const float *q,int count,int batched,int64_t *streamed,M2DGLFrame **textures,int slots) {
    if (slots<0 || slots>8) return fail("Invalid texture slot count");
    static const int corners[4][2]={{0,0},{1,0},{1,1},{0,1}};
    static const int order[6]={0,1,2,0,2,3};
    if (count<=0 || count>INT_MAX/(6*15*(int)sizeof(float))) return fail("Invalid quad batch");
    int instanced=batched && c->use_instances && !c->effect;
    int indexed=batched && !instanced && count<=INDEXED_QUADS;
    if (indexed && !quad_indices(c)) return 0;
    int vertices=instanced ? 1 : (indexed ? 4 : 6);
    int stride=(f || batched) && !slots ? 8 : 13;
    if (instanced) stride=16;
    else if (batched) {
        for (int i=0;i<count;i++) {
            float tag=q[i*16+10];
            if (tag<0 || (f && tag>0)) { stride=13; break; }
        }
    }
    int clipped=c->saved_clips!=0;
    if (clipped) {
        m2d_gl_save_clip(c,count);
        c->saved_clips=0;
        stride+=2; /* four physical 16-bit edges */
    }
    size_t size=(size_t)count*vertices*stride*sizeof(float);
    if ((!instanced || clipped) && size>c->capacity) {
        float *buffer=realloc(c->expanded,size);
        if (!buffer) return fail("Cannot allocate OpenGL quad batch");
        c->expanded=buffer;
        c->capacity=size;
    }
    GeometryPlan plan;
    int unit=vertices*stride*sizeof(float);
    const float *source=q;
    geometry_plan(c,&plan,source,count,unit,clipped);
    if (instanced) {
        /* Unclipped draws can upload the original records directly. */
        if (clipped) {
            for (int r=0;r<plan.ranges;r++) {
                for (int i=plan.first[r];i<plan.end[r];i++) {
                    float *dst=c->expanded+i*stride;
                    memcpy(dst,q+i*16,64);
                    memcpy(dst+16,c->clips[i],8);
                }
            }
        }
        if (!upload_geometry(c,&plan,q,clipped ? c->expanded : q,count,unit,clipped,streamed)) return 0;
        return submit(c,dest,f,blend,count,stride,0,textures,slots);
    }
    for (int range=0;range<plan.ranges;range++) {
        for (int i=plan.first[range];i<plan.end[range];i++) {
            q=source+i*16;
            float *v=c->expanded+i*vertices*stride;
            int rounded=q[10]<0;
            /* Avoid shading a whole surface for each small tile. Only plain axis-aligned
               fills have no interpolated coordinates to preserve. Leave a pixel of
               slack so the fragment test still owns the exact high-DPI clip edge. */
            int trim=clipped && q[10]>0 && q[3]==0 && q[4]==0 && c->sx>0 && c->sy>0;
            float left=0,top=0,right=0,bottom=0;
            if (trim) {
                const GLushort *r=c->clips[i];
                left=(r[0]-1-c->ox)/c->sx; right=(r[2]+1-c->ox)/c->sx;
                top=(c->height-r[3]-1-c->oy)/c->sy; bottom=(c->height-r[1]+1-c->oy)/c->sy;
            }
            for (int j=0;j<vertices;j++,v+=stride) {
                int k=indexed ? j : order[j];
                int x=corners[k][0],y=corners[k][1];
                v[0]=q[0]+x*q[2]+y*q[4]; v[1]=q[1]+x*q[3]+y*q[5];
                if (trim) {
                    v[0]=fmaxf(left,fminf(v[0],right));
                    v[1]=fmaxf(top,fminf(v[1],bottom));
                }
                memcpy(v+2,q+12,4*sizeof(float));
                if (clipped) memcpy(v+stride-2,c->clips[i],sizeof(c->clips[i]));
                if (rounded) {
                    v[6]=(2*x-1)*(q[6]+q[9]); v[7]=(2*y-1)*(q[7]+q[9]);
                    v[8]=q[6]; v[9]=q[7]; v[10]=q[8]; v[11]=q[11]; v[12]=q[9];
                } else {
                    v[6]=q[6+2*x]; v[7]=q[7+2*y];
                    if (stride>=13) {
                        memset(v+8,0,5*sizeof(float));
                        if (slots) v[11]=q[11];
                        if (q[10]>0) v[8]=-1; /* Solid within a textured batch. */
                    }
                }
            }
        }
    }
    if (!upload_geometry(c,&plan,source,c->expanded,count,unit,clipped,streamed)) return 0;
    return submit(c,dest,f,blend,count*vertices,stride,indexed,textures,slots);
}

/* A viewport change can leave a whole queued batch under the previous
   clip. Use its exact hardware scissor for that draw, then restore the
   current view even on failure. Mixed clips still travel with each quad. */
int m2d_gl_quads(M2DGL *c,M2DGLFrame *dest,M2DGLFrame *f,int blend,const float *q,int count,int batched,int64_t *streamed,M2DGLFrame **textures,int slots) {
    int shared=c->saved_clips>0 && c->saved_clips==count;
    const GLushort *r=c->clips[0];
    for (int i=1;shared && i<count;i++)
        shared=!memcmp(r,c->clips[i],sizeof(c->clips[i]));
    int restore=0;
    if (shared) {
        c->saved_clips=0;
        restore=r[0]!=c->clip[0] || r[1]!=c->clip[1] || r[2]-r[0]!=c->clip[2] || r[3]-r[1]!=c->clip[3];
        if (restore) {
            glScissor(r[0],r[1],r[2]-r[0],r[3]-r[1]);
            c->scissors++;
        }
    }
    int result=draw_quads(c,dest,f,blend,q,count,batched,streamed,textures,slots);
    if (restore) {
        glScissor(c->clip[0],c->clip[1],c->clip[2],c->clip[3]);
        c->scissors++;
    }
    return result;
}

int m2d_gl_clear(M2DGL *c,M2DGLFrame *target,int bars,int r,int g,int b,float a,int br,int bg,int bb) {
    glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
    if(bars) {glDisable(GL_SCISSOR_TEST);glClearColor(br/255.f,bg/255.f,bb/255.f,1);glClear(GL_COLOR_BUFFER_BIT);}
    glEnable(GL_SCISSOR_TEST);glScissor(c->clip[0],c->clip[1],c->clip[2],c->clip[3]); c->scissors++;
    float factor=target?a:1;glClearColor(r/255.f*factor,g/255.f*factor,b/255.f*factor,a);glClear(GL_COLOR_BUFFER_BIT);
    if(!checked()) return 0;
    if(target) target->mip_dirty=target->mipmapped;
    return 1;
}
int m2d_gl_read(M2DGL *c,M2DGLFrame *f,int windowWidth,int windowHeight,int x,int y,int w,int h,uint8_t *pixels,int pitch) {
    int width=f?f->width:windowWidth,height=f?f->height:windowHeight;
    if(x<0||y<0||w>width||h>height||x>width-w||y>height-h) return fail("Readback rectangle outside surface");
    uint8_t *row=malloc((size_t)w*4);if(!row)return fail("Out of memory");
    /* Reading an arbitrary target must preserve the active drawing target. */
    GLint old;glGetIntegerv(GL_FRAMEBUFFER_BINDING_EXT,&old);glBindFramebufferEXT(GL_FRAMEBUFFER_EXT,f?f->fbo:0);
    glPixelStorei(GL_PACK_ALIGNMENT,1);glPixelStorei(GL_PACK_ROW_LENGTH,pitch/4);
    glReadPixels(x,height-y-h,w,h,GL_RGBA,GL_UNSIGNED_BYTE,pixels);
    glPixelStorei(GL_PACK_ROW_LENGTH,0);glBindFramebufferEXT(GL_FRAMEBUFFER_EXT,old);
    for(int yy=0;yy<h/2;++yy){uint8_t *a=pixels+(size_t)yy*pitch,*b=pixels+(size_t)(h-1-yy)*pitch;memcpy(row,a,w*4);memcpy(a,b,w*4);memcpy(b,row,w*4);}
    free(row);
    if(f) for(int yy=0;yy<h;++yy) for(int xx=0;xx<w;++xx){uint8_t *p=pixels+(size_t)yy*pitch+xx*4;int a=p[3];for(int k=0;k<3;++k)p[k]=a?clampi((p[k]*255+a/2)/a,0,255):0;}
    return checked();
}

int m2d_gl_read_float(M2DGLFrame *f,float *pixels) {
	GLint old,clamping=GL_FIXED_ONLY_ARB;
	glGetIntegerv(GL_FRAMEBUFFER_BINDING_EXT,&old);
	glBindFramebufferEXT(GL_FRAMEBUFFER_EXT,f->fbo);
	if(GLEW_ARB_color_buffer_float || GLEW_VERSION_3_0) {
		glGetIntegerv(GL_CLAMP_READ_COLOR_ARB,&clamping);
		if(GLEW_ARB_color_buffer_float) glClampColorARB(GL_CLAMP_READ_COLOR_ARB,GL_FALSE);
		else glClampColor(GL_CLAMP_READ_COLOR,GL_FALSE);
	}
	glPixelStorei(GL_PACK_ALIGNMENT,1);
	glPixelStorei(GL_PACK_ROW_LENGTH,0);
	glReadPixels(0,0,f->width,f->height,GL_RGBA,GL_FLOAT,pixels);
	if(GLEW_ARB_color_buffer_float) glClampColorARB(GL_CLAMP_READ_COLOR_ARB,clamping);
	else if(GLEW_VERSION_3_0) glClampColor(GL_CLAMP_READ_COLOR,clamping);
	glBindFramebufferEXT(GL_FRAMEBUFFER_EXT,old);
	if(!checked()) return 0;
	for(int y=0;y<f->height/2;++y) {
		float *top=pixels+(size_t)y*f->width*4;
		float *bottom=pixels+(size_t)(f->height-1-y)*f->width*4;
		for(size_t x=0;x<(size_t)f->width*4;++x) {
			float value=top[x];
			top[x]=bottom[x];
			bottom[x]=value;
		}
	}
	for(size_t i=0;i<(size_t)f->width*f->height;++i) {
		float *p=pixels+i*4;
		for(int channel=0;channel<3;++channel) p[channel]=p[3]!=0?p[channel]/p[3]:0;
	}
	return 1;
}
void m2d_gl_texture_size(void *context, int *width, int *height) {
	GLint limit=0;
	glGetIntegerv(GL_MAX_TEXTURE_SIZE,&limit);
	*width=*height=limit;
}

int m2d_gl_render_image(int width, int height) {
	GLint limits[2]={0,0};
	glGetIntegerv(GL_MAX_VIEWPORT_DIMS,limits);
	return width<=limits[0] && height<=limits[1];
}

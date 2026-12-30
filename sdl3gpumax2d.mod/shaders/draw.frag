#version 450
layout(location=0) in vec4 tint;
layout(location=1) in vec2 texcoord;
layout(location=2) flat in vec4 shape;
layout(location=3) flat in float edge;
layout(location=0) out vec4 result;
#ifdef INSTANCE_CLIPS
layout(location=4) flat in uvec4 bounds;
#endif
#ifdef MULTI_TEXTURE
layout(location=5) flat in uint slot;
// Separate bindings avoid requiring non-uniform descriptor indexing.
layout(set=2,binding=0) uniform sampler2D image0;
layout(set=2,binding=1) uniform sampler2D image1;
layout(set=2,binding=2) uniform sampler2D image2;
layout(set=2,binding=3) uniform sampler2D image3;
layout(set=2,binding=4) uniform sampler2D image4;
layout(set=2,binding=5) uniform sampler2D image5;
layout(set=2,binding=6) uniform sampler2D image6;
layout(set=2,binding=7) uniform sampler2D image7;
vec4 sampleSlot(vec2 dx,vec2 dy) {
	switch(slot) {
	case 0u: return textureGrad(image0,texcoord,dx,dy);
	case 1u: return textureGrad(image1,texcoord,dx,dy);
	case 2u: return textureGrad(image2,texcoord,dx,dy);
	case 3u: return textureGrad(image3,texcoord,dx,dy);
	case 4u: return textureGrad(image4,texcoord,dx,dy);
	case 5u: return textureGrad(image5,texcoord,dx,dy);
	case 6u: return textureGrad(image6,texcoord,dx,dy);
	default: return textureGrad(image7,texcoord,dx,dy);
	}
}
#else
layout(set=2,binding=0) uniform sampler2D image;
#endif
layout(set=3,binding=0) uniform Modes { vec4 mode; };
float roundDistance(vec2 point,vec2 extent,float radius) {
	vec2 q=abs(point)-extent+radius;
	return length(max(q,vec2(0)))+min(max(q.x,q.y),0.0)-radius;
}
void main() {
	vec2 dx=dFdx(texcoord),dy=dFdy(texcoord);
#ifdef INSTANCE_CLIPS
	if(bounds.w!=0u && (any(lessThan(gl_FragCoord.xy,vec2(bounds.xy))) ||
		any(greaterThanEqual(gl_FragCoord.xy,vec2(bounds.zw))))) discard;
#endif
	vec4 c;
	if(shape.x>0) {
		float d=roundDistance(texcoord,shape.xy,shape.z);
		if(shape.w>0) d=max(d,-roundDistance(texcoord,shape.xy-shape.w,max(0.0,shape.z-shape.w)));
		if(d>edge) discard;
		c=vec4(1,1,1,edge>0?clamp(0.5-d/(2*edge),0,1):1);
	} else {
#ifdef MULTI_TEXTURE
		c=sampleSlot(dx,dy);
		uint bit=1u<<slot;
		bool coverage=(uint(mode.x)&bit)!=0u,premult=(uint(mode.y)&bit)!=0u;
#else
		c=textureGrad(image,texcoord,dx,dy);
		bool coverage=mode.x!=0,premult=mode.y!=0;
#endif
		if(coverage) c=vec4(1,1,1,c.r);
		if(premult) c.rgb=c.a>0?c.rgb/c.a:vec3(0);
	}
	c*=tint;
	if(mode.z!=0 && c.a<0.5) discard;
	if(mode.w!=0) c.rgb*=c.a;
	result=c;
}

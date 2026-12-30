#include <metal_stdlib>
using namespace metal;
struct Input {
	float2 position [[attribute(0)]];
	float4 colour [[attribute(1)]];
	float2 uv [[attribute(2)]];
};
struct Output {
	float4 position [[position]];
	float4 colour;
	float2 uv;
	float4 shape [[flat]]; // half extents, radius, inset border width
	float edge [[flat]];
#ifdef INSTANCE_CLIPS
	ushort4 bounds [[flat]];
#ifdef MULTI_TEXTURE
	ushort slot [[flat]];
#endif
#endif
};
vertex Output vertexMain(Input input [[stage_in]], constant float4 &transform [[buffer(0)]]) {
	Output output;
	output.position=float4(input.position*transform.xy+transform.zw,0,1);
	output.colour=input.colour;
	output.uv=input.uv;
	output.shape=float4(0);
	output.edge=0;
#ifdef INSTANCE_CLIPS
	output.bounds=ushort4(0);
#ifdef MULTI_TEXTURE
	output.slot=0;
#endif
#endif
	return output;
}
inline float roundDistance(float2 point,float2 extent,float radius) {
	float2 q=abs(point)-extent+radius;
	return length(max(q,float2(0)))+min(max(q.x,q.y),0.0f)-radius;
}
fragment float4 pixelMain(Output input [[stage_in]],
#ifdef MULTI_TEXTURE
	array<texture2d<float>,8> images [[texture(0)]], array<sampler,8> states [[sampler(0)]],
#else
	texture2d<float> image [[texture(0)]], sampler sampleState [[sampler(0)]],
#endif
	constant float4 &mode [[buffer(0)]]) {
#ifdef INSTANCE_CLIPS
	// Pixel centres use the same top-left physical coordinates as SDL scissors.
	float2 pixel=input.position.xy;
	if(input.bounds.w && (any(pixel<float2(input.bounds.xy)) || any(pixel>=float2(input.bounds.zw)))) discard_fragment();
#endif
	float4 c;
	if(input.shape.x>0) {
		float d=roundDistance(input.uv,input.shape.xy,input.shape.z);
		float inset=input.shape.w;
		if(inset>0) {
			float inner=roundDistance(input.uv,input.shape.xy-inset,max(0.0f,input.shape.z-inset));
			d=max(d,-inner);
		}
		if(d>input.edge) discard_fragment();
		float coverage=input.edge>0?saturate(0.5f-d/(2*input.edge)):1.0f;
		c=float4(1,1,1,coverage);
	} else {
#ifdef MULTI_TEXTURE
		c=images[input.slot].sample(states[input.slot],input.uv);
		uint bit=1u<<input.slot;
		bool coverage=(uint(mode.x)&bit)!=0, premult=(uint(mode.y)&bit)!=0;
#else
		c=image.sample(sampleState,input.uv);
		bool coverage=mode.x!=0, premult=mode.y!=0;
#endif
		if(coverage) c=float4(1,1,1,c.r);
		if(premult) c.rgb=c.a>0?c.rgb/c.a:float3(0);
	}
	c*=input.colour;
	if(mode.z!=0 && c.a<0.5) discard_fragment();
	if(mode.w!=0) c.rgb*=c.a;
	return c;
}
struct Sprite { float4 origin_dx; float4 dy_uv0; float4 uv1_pad; float4 colour; };
vertex Output compactMain(uint id [[vertex_id]], constant float4 &transform [[buffer(0)]], device const Sprite *sprites [[buffer(1)]]) {
	const float2 corners[6]={float2(0,0),float2(1,0),float2(1,1),float2(0,0),float2(1,1),float2(0,1)};
	Sprite s=sprites[id/6];
	float2 corner=corners[id%6];
	float2 p=s.origin_dx.xy+s.origin_dx.zw*corner.x+s.dy_uv0.xy*corner.y;
	Output output;
	output.position=float4(p*transform.xy+transform.zw,0,1);
	output.colour=s.colour;
#ifdef INSTANCE_CLIPS
	// Absolute 8-byte offset. The sign preserves the rounded-shape tag.
	device const ushort4 *clips=reinterpret_cast<device const ushort4 *>(sprites);
	uint index=uint(abs(s.uv1_pad.z));
#ifdef MULTI_TEXTURE
	// One-based encoding keeps the shape sign even for slot zero without a table.
	index--;
	output.slot=index&7;
	index>>=3;
#endif
	output.bounds=index?clips[index]:ushort4(0);
	s.uv1_pad.z=s.uv1_pad.z<0?-1.0f:0.0f;
#endif
	if(s.uv1_pad.z==-1.0f) {
		output.shape=float4(s.dy_uv0.zw,s.uv1_pad.x,s.uv1_pad.w);
		output.edge=s.uv1_pad.y;
		output.uv=(corner*2-1)*(output.shape.xy+output.edge);
	} else {
		output.shape=float4(0);
		output.edge=0;
		output.uv=mix(s.dy_uv0.zw,s.uv1_pad.xy,corner);
	}
	return output;
}

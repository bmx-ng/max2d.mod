cbuffer Settings : register(b0) {
 float4 transform; // logical XY to clip XY
 float4 options;   // source (0=none, 1=RGBA, 2=coverage), mask, source premultiplied, output premultiplied
 float4 pixelToClip; // physical pixel XY to clip space, used for oversized solid fills
};
struct Input {float2 position:POSITION;float4 color:COLOR0;float2 uv:TEXCOORD0;};
struct Output {float4 position:SV_POSITION;float4 color:COLOR0;float2 uv:TEXCOORD0;};
Output vertexMain(Input input) {
 Output o;
 o.position=float4(input.position*transform.xy+transform.zw,0,1);
 o.color=input.color;o.uv=input.uv;
 return o;
}
Texture2D image : register(t0);
SamplerState imageSampler : register(s0);
float4 pixelMain(Output input):SV_TARGET {
 float4 c=float4(1,1,1,1);
 if(options.x>0)c=image.Sample(imageSampler,input.uv);
	// R8 stores opacity; drawing colour supplies RGB.
	if(options.x>1)c=float4(1,1,1,c.r);
 if(options.z>0)c.rgb=c.a>0?c.rgb/max(c.a,0.0001):float3(0,0,0);
 c*=input.color;
 if(options.y>0)clip(c.a-0.5);
 if(options.w>0)c.rgb*=c.a;
 return c;
}

// One 64-byte Max2D record per instance. The vertex ID selects a strip corner.
struct Quad {
 float4 originAndX : TEXCOORD0;
 float4 yAndStart : TEXCOORD1;
 float4 endAndStyle : TEXCOORD2;
 float4 tint : COLOR0;
#ifdef INSTANCE_CLIP
 uint4 bounds : TEXCOORD3;
#endif
};
struct QuadOutput {
 float4 position : SV_POSITION;
 float4 tint : COLOR0;
 float2 uv : TEXCOORD0;
 nointerpolation float4 shape : TEXCOORD1;
 nointerpolation float edge : TEXCOORD2;
#ifdef INSTANCE_CLIP
 nointerpolation float4 bounds : TEXCOORD3;
#endif
};
QuadOutput quadVertex(Quad q, uint id : SV_VertexID) {
 QuadOutput o;
 float2 corner=float2(id&1,id>>1);
 float2 p=q.originAndX.xy+corner.x*q.originAndX.zw+corner.y*q.yAndStart.xy;
 o.position=float4(p*transform.xy+transform.zw,0,1);
#ifdef INSTANCE_CLIP
 o.bounds=q.bounds;
 // Avoid rasterizing a full-window background once for every small tile.
 // Leave a one-pixel guard band and preserve interpolation on other shapes.
 if(q.endAndStyle.z>0 && q.originAndX.w==0 && q.yAndStart.x==0) {
  float2 a=(o.bounds.xy-1)*pixelToClip.xy+pixelToClip.zw;
  float2 b=(o.bounds.zw+1)*pixelToClip.xy+pixelToClip.zw;
  o.position.xy=clamp(o.position.xy,float2(a.x,b.y),float2(b.x,a.y));
 }
#endif
 o.tint=q.tint;
 if(q.endAndStyle.z<0) {
  o.edge=q.endAndStyle.y;
  o.shape=float4(q.yAndStart.zw,q.endAndStyle.x,q.endAndStyle.w);
  o.uv=(corner*2-1)*(o.shape.xy+o.edge);
 } else {
  o.edge=0;
  o.shape=float4(-q.endAndStyle.z,0,0,q.endAndStyle.w);
  o.uv=float2(corner.x?q.endAndStyle.x:q.yAndStart.z,corner.y?q.endAndStyle.y:q.yAndStart.w);
 }
 return o;
}
float roundedDistance(float2 p,float2 extent,float radius) {
 float2 q=abs(p)-extent+radius;
 return length(max(q,0))+min(max(q.x,q.y),0)-radius;
}
#ifdef MULTI_TEXTURE
// SM4 needs literal resource indices. Compute derivatives before branching
// so minified textures keep the same mip selection across slot boundaries.
Texture2D sources[8] : register(t0);
SamplerState filters[8] : register(s0);
float4 sampleSlot(uint slot,float2 uv,float2 dx,float2 dy) {
 float4 result=0;
 #define SAMPLE_SLOT(N) case N: result=sources[N].SampleGrad(filters[N],uv,dx,dy); break;
 [branch] switch(slot) {
  SAMPLE_SLOT(0) SAMPLE_SLOT(1) SAMPLE_SLOT(2) SAMPLE_SLOT(3)
  SAMPLE_SLOT(4) SAMPLE_SLOT(5) SAMPLE_SLOT(6) SAMPLE_SLOT(7)
 }
 return result;
}
#endif
float4 quadPixel(QuadOutput i):SV_TARGET {
#ifdef INSTANCE_CLIP
 if(any(i.position.xy<i.bounds.xy) || any(i.position.xy>=i.bounds.zw)) discard;
#endif
#ifdef MULTI_TEXTURE
 float2 dx=ddx(i.uv),dy=ddy(i.uv);
#endif
 float4 c=1;
 if(i.shape.x>0) {
  float d=roundedDistance(i.uv,i.shape.xy,i.shape.z);
  if(i.shape.w>0) d=max(d,-roundedDistance(i.uv,i.shape.xy-i.shape.w,max(0,i.shape.z-i.shape.w)));
  clip(i.edge-d);
  if(i.edge>0) c.a=saturate(0.5-d/(2*i.edge));
#ifdef MULTI_TEXTURE
 } else if(i.shape.x==0) {
  uint slot=(uint)i.shape.w;
  uint flag=1u<<slot;
  c=sampleSlot(slot,i.uv,dx,dy);
  if(((uint)options.x & flag)!=0) c=float4(1,1,1,c.r);
  if(((uint)options.z & flag)!=0) c.rgb=c.a>0?c.rgb/max(c.a,0.0001):float3(0,0,0);
#else
 } else if(i.shape.x==0 && options.x>0) {
  c=image.Sample(imageSampler,i.uv);
  if(options.x>1) c=float4(1,1,1,c.r);
  if(options.z>0) c.rgb=c.a>0?c.rgb/max(c.a,0.0001):float3(0,0,0);
#endif
 }
 c*=i.tint;
 if(options.y>0) clip(c.a-0.5);
 if(options.w>0) c.rgb*=c.a;
 return c;
}

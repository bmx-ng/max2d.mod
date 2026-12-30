#version 450
layout(location=0) out vec4 tint;
layout(location=1) out vec2 texcoord;
layout(location=2) flat out vec4 shape;
layout(location=3) flat out float edge;
#ifdef INSTANCE_CLIPS
layout(location=4) flat out uvec4 bounds;
#ifdef MULTI_TEXTURE
layout(location=5) flat out uint slot;
#endif
#endif
layout(set=1,binding=0) uniform Transform { vec4 transform; };
// Four 16-byte words per sprite, followed by packed 8-byte scissors.
// Read the tail as integers so NaN canonicalisation cannot corrupt edges.
layout(std430,set=0,binding=0) readonly buffer Sprites { uvec2 words[]; };
vec4 read4(uint i) { return uintBitsToFloat(uvec4(words[i],words[i+1u])); }
void main() {
	const vec2 corners[6]=vec2[6](vec2(0,0),vec2(1,0),vec2(1,1),vec2(0,0),vec2(1,1),vec2(0,1));
	uint i=uint(gl_VertexIndex/6)*8u;
	vec4 a=read4(i), b=read4(i+2u), c=read4(i+4u);
	tint=read4(i+6u);
	vec2 corner=corners[gl_VertexIndex%6];
	vec2 p=a.xy+a.zw*corner.x+b.xy*corner.y;
	gl_Position=vec4(p*transform.xy+transform.zw,0,1);
#ifdef INSTANCE_CLIPS
	uint index=uint(abs(c.z));
#ifdef MULTI_TEXTURE
	index--;
	slot=index&7u;
	index>>=3u;
#endif
	uvec2 packedClip=index!=0u?words[index]:uvec2(0);
	bounds=uvec4(packedClip.x&65535u,packedClip.x>>16u,packedClip.y&65535u,packedClip.y>>16u);
#endif
	if(c.z<0) {
		shape=vec4(b.zw,c.x,c.w);
		edge=c.y;
		texcoord=(corner*2-1)*(shape.xy+edge);
	} else {
		shape=vec4(0);
		edge=0;
		texcoord=mix(b.zw,c.xy,corner);
	}
}

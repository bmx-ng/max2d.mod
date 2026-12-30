// Build tool only: applications use checked-in bytecode, not D3DCompiler.
#include <windows.h>
#include <d3dcompiler.h>
#include <fstream>
#include <iterator>
#include <string>
#include <cstdio>
int main(int argc,char **argv){
 if(argc!=3)return 1;
 std::ifstream in(argv[1]);if(!in)return 1;
 std::string source((std::istreambuf_iterator<char>(in)),std::istreambuf_iterator<char>());
 FILE *out=fopen(argv[2],"wb");if(!out)return 1;
 fprintf(out,"// Generated from shaders/draw.hlsl by shaders/compile.cpp.\n#include <cstddef>\n");
 const char *entries[]={"vertexMain","pixelMain","quadVertex","quadPixel"},*profiles[]={"vs_4_0","ps_4_0","vs_4_0","ps_4_0"},*names[]={"m2d11_vertex_shader","m2d11_pixel_shader","m2d11_quad_vertex","m2d11_quad_pixel"};
 const D3D_SHADER_MACRO clipped[]={{"INSTANCE_CLIP","1"},{nullptr,nullptr}};
 const D3D_SHADER_MACRO multi[]={{"MULTI_TEXTURE","1"},{nullptr,nullptr}};
 const D3D_SHADER_MACRO both[]={{"MULTI_TEXTURE","1"},{"INSTANCE_CLIP","1"},{nullptr,nullptr}};
 const char *clipNames[]={"m2d11_clip_vertex","m2d11_clip_pixel","m2d11_multi_pixel","m2d11_multi_clip_pixel"};
 for(int n=0;n<8;++n){
  int stage=n<4?n:n<6?n-2:3;
  const char *name=n<4?names[n]:clipNames[n-4];
  ID3DBlob *code=nullptr,*errors=nullptr;
  HRESULT hr=D3DCompile(source.data(),source.size(),"draw.hlsl",n<4?nullptr:n<6?clipped:n==6?multi:both,nullptr,entries[stage],profiles[stage],D3DCOMPILE_OPTIMIZATION_LEVEL3,0,&code,&errors);
  if(errors){fwrite(errors->GetBufferPointer(),1,errors->GetBufferSize(),stderr);errors->Release();}
  if(FAILED(hr)){fclose(out);return 1;}
  fprintf(out,"extern const unsigned char %s[]={\n",name);
  auto bytes=(const unsigned char *)code->GetBufferPointer();
  for(size_t i=0;i<code->GetBufferSize();++i)fprintf(out,"0x%02x,%s",bytes[i],(i%16==15||i+1==code->GetBufferSize())?"\n":" ");
  fprintf(out,"\n};\nextern const size_t %s_size=sizeof(%s);\n",name,name);code->Release();
 }
 return fclose(out)!=0;
}

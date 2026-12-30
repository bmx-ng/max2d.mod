SuperStrict

Rem
bbdoc: Shared desktop OpenGL renderer for Max2D window providers.
about: Applications normally import Max2D.GLMax2D or Max2D.SDL3GLMax2D.
End Rem
Module Max2D.GLRenderer
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"

Import Max2D.Core
Import Pub.Glew
Import Pub.OpenGL
Import "glue.c"

Rem
bbdoc: Native OpenGL texture storage owned by a Max2D context.
End Rem
Type TGLImageFrame Extends TImageFrame

	Rem
	bbdoc: Opaque backend resource handle; managed by the owning graphics context.
	End Rem
	Field native:Byte Ptr

	Rem
	bbdoc: Releases this frame's native graphics resources on the rendering thread.
	End Rem
 Method NativeDestroy() Override
  owner.Activate()
  m2d_gl_destroy(native)
  native=Null
 End Method

End Type

Rem
bbdoc: Per-context OpenGL geometry counters and current cache allocations in bytes.
End Rem
Type TGLGeometryStats
	Rem
	bbdoc: Vertex buffer writes, including partial updates, since the context opened.
	End Rem
	Field uploads:Long
	Rem
	bbdoc: Vertex bytes drawn without uploading them again.
	End Rem
	Field reusedBytes:Long
	Rem
	bbdoc: Complete draws served from retained buffers.
	End Rem
	Field skippedUploads:Long
	Rem
	bbdoc: Draws streamed because of adaptive bypass or cache limits.
	End Rem
	Field bypasses:Long
	Rem
	bbdoc: Current host memory reserved for compact records and clips.
	End Rem
	Field mirrorBytes:Long
	Rem
	bbdoc: Current retained vertex buffer allocation, excluding the shared index buffer.
	End Rem
	Field gpuBytes:Long
	Rem
	bbdoc: Rectangles expanded by the OpenGL vertex shader since this context opened.
	End Rem
	Field instancedQuads:Long
	Rem
	bbdoc: Draws using the eight-sampler instance shader.
	End Rem
	Field multiDraws:Long
	Rem
	bbdoc: Total occupied texture slots in those draws, excluding unused sampler bindings.
	End Rem
	Field textureSlots:Long
End Type

Rem
bbdoc: Max2D rendering context implemented with OpenGL.
End Rem
Type TGLRendererContext Extends TMax2DContext Abstract

	Rem
	bbdoc: Opaque backend resource handle; managed by the owning graphics context.
	End Rem
	Field native:Byte Ptr

	Rem
	bbdoc: Cumulative streamed vertex bytes, excluding the static index buffer.
	End Rem
	Field streamedBytes:Long

	Rem
	bbdoc: Clears the cache and selects whether to reuse unchanged vertex data.
	param: Enable per-context geometry retention.
	param: Temporarily stream batches that repeatedly change by at least two thirds.
	End Rem
	Method SetRetainedGeometry(enabled:Int,adaptive:Int=True)
		CheckOpen()
		Flush()
		Activate()
		m2d_gl_geometry_mode(native,enabled,adaptive)
		retainShapes=enabled
		shapeCounters.adaptive=enabled And adaptive
	End Method

	Rem
	bbdoc: Starts a new sequence of offscreen draws when no window is presented.
	about: SDL3 windows do this automatically on presentation. Use this before each offscreen frame to match draws by submission order.
	End Rem
	Method BeginGeometryFrame()
		CheckOpen()
		Flush()
		Activate()
		m2d_gl_geometry_frame(native)
	End Method

	Private
	Field shapeCounters:TMax2DShapeCounters=New TMax2DShapeCounters
	Field retainShapes:Int
	Public

	Method RetainedShapeCounters:TMax2DShapeCounters() Override
		If compactQuads And mixSolidQuads And retainShapes Then
			Return shapeCounters
		End If
		Return Null
	End Method

	Method RendererCapabilities:TMax2DRendererCapabilities() Override
		Local caps:TMax2DRendererCapabilities=Super.RendererCapabilities()
		caps.driver="opengl"
		caps.backend="opengl"
		Local v:Int[5]
		m2d_gl_features(native,v)
		caps.Define(EMax2DFeature.GPUExpansion,compactQuads And v[0],mixSolidQuads And v[1])
		caps.Define(EMax2DFeature.SolidBatching,compactQuads,mixSolidQuads)
		caps.Define(EMax2DFeature.ClipBatching,compactQuads,mixSolidQuads)
		caps.Define(EMax2DFeature.InstanceClipping,compactQuads,mixSolidQuads)
		caps.Define(EMax2DFeature.MultiTexture,compactQuads And v[2],multiTexture And mixSolidQuads And v[1])
		If caps.Supports(EMax2DFeature.MultiTexture) Then caps.maxTextures=8
		caps.Define(EMax2DFeature.RetainedGeometry,True,v[3])
		caps.Define(EMax2DFeature.AdaptiveGeometry,True,v[3] And v[4])
		caps.Define(EMax2DFeature.RetainedShapes,compactQuads,RetainedShapeCounters()<>Null)
		Return caps
	End Method

	Method NativeRenderStats:TMax2DRenderStats() Override
		Local result:TMax2DRenderStats=New TMax2DRenderStats
		Local v:Long[15]
		m2d_gl_geometry_stats(native,v)
		result.geometryBytes=streamedBytes
		result.geometryUploads=v[0]
		result.reusedBytes=v[1]
		result.skippedUploads=v[2]
		result.geometryBypasses=v[3]
		result.mirrorBytes=v[4]
		result.gpuBytes=v[5]
		result.instancedQuads=v[6]
		result.multiDraws=v[7]
		result.textureSlots=v[8]
		result.drawCalls=v[9]
		' Each GL draw binds one primary texture or one complete texture table.
		result.samplerBinds=v[9]
		result.textureSwitches=v[10]
		result.targetSwitches=v[11]
		result.scissorSets=v[12]
		result.clipDraws=v[13]
		result.clipBytes=v[14]
		result.Provide(EMax2DMetric.Draws)
		result.Provide(EMax2DMetric.Geometry)
		result.Provide(EMax2DMetric.Switches)
		result.Provide(EMax2DMetric.Bindings)
		result.Provide(EMax2DMetric.Scissors)
		result.Provide(EMax2DMetric.Clips)
		result.Provide(EMax2DMetric.Textures)
		result.Provide(EMax2DMetric.Retention)
		result.Provide(EMax2DMetric.VertexBuffers)
		result.Provide(EMax2DMetric.Instances)
		If compactQuads Then shapeCounters.Report(result)
		Return result
	End Method

	Rem
	bbdoc: Reads cumulative upload counters and current allocations without flushing pending draws.
	returns: A snapshot for this context.
	End Rem
	Method GeometryStats:TGLGeometryStats()
		Local stats:TMax2DRenderStats=CaptureRenderStats()
		Local result:TGLGeometryStats=New TGLGeometryStats
		result.uploads=stats.geometryUploads
		result.reusedBytes=stats.reusedBytes
		result.skippedUploads=stats.skippedUploads
		result.bypasses=stats.geometryBypasses
		result.mirrorBytes=stats.mirrorBytes
		result.gpuBytes=stats.gpuBytes
		result.instancedQuads=stats.instancedQuads
		result.multiDraws=stats.multiDraws
		result.textureSlots=stats.textureSlots
		Return result
	End Method

	Rem
	bbdoc: Selects GPU expansion of batched rectangles when supported by this context.
	param: Pass False to use the indexed CPU expansion path.
	returns: True if instancing was selected. Unsupported drivers keep the indexed path.
	End Rem
	Method SetQuadInstancing:Int(enabled:Int)
		CheckOpen()
		Flush()
		Return m2d_gl_instancing(native,enabled)
	End Method

	Rem
	bbdoc: Enables indexed quads and combines solid shapes with adjacent textured rectangles.
	param: Pass False to compare with the original six-vertex OpenGL path.
	End Rem
	Method SetQuadBatching(enabled:Int)
		CheckOpen()
		Flush()
		mixSolidQuads=compactQuads And enabled
	End Method

	Rem
	bbdoc: Throws the backend's error when a native operation fails.
	param: Nonzero for native-operation success; zero triggers an exception.
	End Rem
 Method Require(ok:Int)
  If ok Then Return
  Local message:String="Max2D OpenGL: "+String.FromUTF8String(m2d_gl_error())
  If message.EndsWith("OpenGL error 0x507") Then DeviceLost(message)
  Throw message
 End Method

	Rem
	bbdoc: Returns the backend handle for an image frame, or Null for no texture.
	param: Texture frame to sample, or Null for untextured geometry.
	End Rem
 Method NativeFrame:Byte Ptr(frame:TImageFrame)
  If frame Then Return TGLImageFrame(frame).native
 End Method

	Rem
	bbdoc: Initialise the renderer after attaching the provider's graphics window.
	End Rem
	Method OpenRenderer()
		Activate()
		native=m2d_gl_open()
		Require(native<>Null)
	End Method

	Rem
	bbdoc: Allocates a native image frame or render target.
	param: Positive image width in pixels.
	param: Positive image height in pixels.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	param: Whether to allocate render-target storage.
	End Rem
	Method NativeCreate:TImageFrame(width:Int,height:Int,flags:Int,target:Int) Override
		Activate()
		Local frame:TGLImageFrame=New TGLImageFrame
		frame.native=m2d_gl_create(width,height,flags,target,False,0)
		Require(frame.native<>Null)
		Return frame
	End Method

	Rem
	bbdoc: Allocates a native image frame with the requested storage format.
	param: Positive image width in pixels.
	param: Positive image height in pixels.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	param: Whether to allocate render-target storage.
	param: Pixel storage format from BRL.PixelFormat.
	End Rem
	Method NativeCreateFormat:TImageFrame(width:Int,height:Int,flags:Int,target:Int,pixelFormat:Int) Override
		Local storage:Int
		Select pixelFormat
			Case PF_RGBA16F
				storage=2
			Case PF_RGBA32F
				storage=3
			Case PF_A8
				If Not target And Not (flags & MIPMAPPEDIMAGE) Then storage=1
		End Select
		If storage=0 Then Return NativeCreate(width,height,flags,target)
		Activate()
		Local frame:TGLImageFrame=New TGLImageFrame
		frame.native=m2d_gl_create(width,height,flags,target,storage,0)
		Require(frame.native<>Null)
		frame.pixelFormat=pixelFormat
		Return frame
	End Method

	Rem
	bbdoc: Checks whether supplied texture data can be uploaded by this context.
	param: Texture storage and mip levels to use.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	End Rem
	Method TextureDataSupport:ETextureFormatSupport(data:TTextureData,flags:Int) Override
		If Not data Or data.LevelCount()=1 Then Return Super.TextureDataSupport(data,flags)
		If flags & DYNAMICIMAGE Or Not ValidTextureSize(data.Width(),data.Height()) Then Return ETextureFormatSupport.Unsupported
		Return TextureFormatSupport(data.Format(),flags & ~MIPMAPPEDIMAGE)
	End Method

	Rem
	bbdoc: Allocates native storage for supplied texture data and mip levels.
	param: Texture storage and mip levels to use.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	End Rem
	Method NativeCreateTexture:TImageFrame(data:TTextureData,flags:Int) Override
		If data.LevelCount()=1 And data.Format()<>PF_BC1_RGBA And data.Format()<>PF_BC3_RGBA Then Return Super.NativeCreateTexture(data,flags)
		Activate()
		Local storage:Int
		Select data.Format()
			Case PF_BC1_RGBA
				storage=4
			Case PF_BC3_RGBA
				storage=5
			Case PF_A8
				storage=1
			Case PF_RGBA16F
				storage=2
			Case PF_RGBA32F
				storage=3
		End Select
		Local frame:TGLImageFrame=New TGLImageFrame
		frame.native=m2d_gl_create(data.Width(),data.Height(),flags,False,storage,data.LevelCount())
		Require(frame.native<>Null)
		frame.pixelFormat=data.Format()
		Return frame
	End Method

	Rem
	bbdoc: Uploads the supplied texture levels into an existing native frame.
	param: Native image frame owned by this context.
	param: Texture storage and mip levels to use.
	End Rem
	Method NativeUpdateTexture(frame:TImageFrame,data:TTextureData) Override
		If data.Format()=PF_BC1_RGBA Or data.Format()=PF_BC3_RGBA Then
			Activate()
			For Local index:Int=0 Until data.LevelCount()
				Local level:TTextureLevel=data.Level(index)
				Require(m2d_gl_update_compressed(NativeFrame(frame),index,level.Data(),level.Pitch(),level.Width(),level.Height()))
			Next
			Return
		End If
		If data.LevelCount()>1 Then
			Activate()
			For Local index:Int=0 Until data.LevelCount()
				Local level:TTextureLevel=data.Level(index)
				Require(m2d_gl_update_level(NativeFrame(frame),index,level.Data(),level.Pitch(),level.Width(),level.Height()))
			Next
			Return
		End If
		If data.Format()<>PF_RGBA16F And data.Format()<>PF_RGBA32F Then
			Super.NativeUpdateTexture(frame,data)
			Return
		End If
		Activate()
		Local level:TTextureLevel=data.Level()
		Require(m2d_gl_update(NativeFrame(frame),level.Data(),level.Pitch(),0,0,level.Width(),level.Height()))
	End Method

	Rem
	bbdoc: Uploads a rectangle from a full source pixmap into a native frame.
	param: Native image frame owned by this context.
	param: Source pixel data.
	param: Left edge of the pixel rectangle.
	param: Top edge of the pixel rectangle.
	param: Width of the pixel rectangle.
	param: Height of the pixel rectangle.
	End Rem
	Method NativeUpdateSource(frame:TImageFrame,pixmap:TPixmap,x:Int,y:Int,w:Int,h:Int) Override
		NativeUpdate(frame,pixmap,x,y,w,h)
	End Method

	Rem
	bbdoc: Uploads pixels into a rectangle of a native image frame.
	param: Native image frame owned by this context.
	param: Source pixel data.
	param: Left edge of the pixel rectangle.
	param: Top edge of the pixel rectangle.
	param: Width of the pixel rectangle.
	param: Height of the pixel rectangle.
	End Rem
	Method NativeUpdate(frame:TImageFrame,pixmap:TPixmap,x:Int,y:Int,w:Int,h:Int) Override
		Activate()
		Local region:TPixmap=UploadRegion(pixmap,x,y,w,h,frame.pixelFormat)
		Require(m2d_gl_update(NativeFrame(frame),region.pixels,region.pitch,x,y,w,h))
	End Method

	Rem
	bbdoc: Submits an interleaved triangle batch to the native renderer.
	param: Texture frame to sample, or Null for untextured geometry.
	param: Blend mode, such as ALPHABLEND or SOLIDBLEND.
	param: Interleaved vertices, with eight floats per vertex: x, y, r, g, b, a, u, v.
	param: Number of items to process.
	End Rem
 Method NativeSubmit(frame:TImageFrame,blend:Int,vertices:Float Ptr,count:Int) Override
  Activate()
  Local result:Int=m2d_gl_submit(native,NativeFrame(target),NativeFrame(frame),blend,vertices,count,Varptr streamedBytes)
  Require(result)
  stats.mipmapGenerations:+result-1
 End Method

	Rem
	bbdoc: Reports whether the current context uses the rounded rectangle shader path.
	End Rem
	Method SupportsRoundedQuads:Int() Override
		Return compactQuads
	End Method

	Field multiTexture:Int=True
	Field textures:TImageFrame[8]
	Field nativeTextures:Byte Ptr[8]
	Field textureSlot:Int, textureStart:Int, textureCount:Int

	Rem
	bbdoc: Allows eight texture and sampler pairs to share an instanced rectangle draw.
	param: Pass False to keep the original three-page glyph path and separate colour textures.
	returns: True if multi-texture batching is active with the current instancing settings.
	End Rem
	Method SetMultiTexture:Int(enabled:Int)
		CheckOpen()
		Flush()
		multiTexture=enabled
		Return enabled And mixSolidQuads And m2d_gl_multi_available(native)
	End Method

	Rem
	bbdoc: Reuses a slot or adds the texture in drawing order. A full table ends the batch.
	End Rem
	Method ShareQuadTexture:Int(frame:TImageFrame) Override
		Local limit:Int=8
		If Not multiTexture Or Not m2d_gl_multi_available(native) Then
			If batchFrame.pixelFormat<>PF_A8 Or frame.pixelFormat<>PF_A8 Then Return False
			If batchFrame.target Or frame.target Or ((batchFrame.flags | frame.flags) & MIPMAPPEDIMAGE) Then Return False
			limit=3
		End If
		If Not textureCount Then
			textures[0]=batchFrame
			textureCount=1
		End If
		Local slot:Int
		While slot<textureCount And textures[slot]<>frame
			slot:+1
		Wend
		If slot=limit Then Return False
		If slot=textureCount Then
			textures[slot]=frame
			textureCount:+1
		End If
		MarkTextureSlot()
		textureSlot=slot
		Return True
	End Method

	' Only the batch copy carries the slot. Rounded borders use the same word for width.
	Method MarkTextureSlot()
		If textureSlot Then
			For Local i:Int=textureStart Until batchCount
				If batch[i*16+10]=0 Then batch[i*16+11]=textureSlot
			Next
		End If
		textureStart=batchCount
	End Method

	Rem
	bbdoc: Submits compact rectangles with their source textures in original drawing order.
	End Rem
	Method NativeSubmitQuads(frame:TImageFrame,blend:Int,records:Float Ptr,count:Int) Override
		Activate()
		If textureCount Then
			MarkTextureSlot()
			frame=textures[0]
			For Local i:Int=0 Until textureCount
				nativeTextures[i]=NativeFrame(textures[i])
			Next
		End If
		Local result:Int=m2d_gl_quads(native,NativeFrame(target),NativeFrame(frame),blend,records,count,mixSolidQuads,Varptr streamedBytes,nativeTextures,textureCount)
		For Local i:Int=0 Until textureCount
			textures[i]=Null
			nativeTextures[i]=Null
		Next
		textureStart=0; textureSlot=0; textureCount=0
		Require(result)
		stats.mipmapGenerations:+result-1
	End Method

	Rem
	bbdoc: Records the physical clip of pending rectangles before changing the scissor.
	End Rem
	Method ApplyClip() Override
		CheckOpen()
		If Not mixSolidQuads Or Not batchQuads Or pixelWidth>65535 Or pixelHeight>65535 Or batch.Length>4096*16 Then
			ApplyView()
			Return
		End If
		If batchCount Then m2d_gl_save_clip(native,batchCount)
		NativeView(target,view)
	End Method

	Rem
	bbdoc: Applies the render target, presentation transform and clipping rectangle.
	param: Render-target frame, or Null for the window backbuffer.
	param: Virtual dimensions, presentation and clipping settings.
	End Rem
 Method NativeView(frame:TImageFrame,view:TMax2DView) Override
  Activate()
  Require(m2d_gl_view(native,NativeFrame(frame),pixelWidth,pixelHeight,pixelOffsetX,pixelOffsetY,pixelViewportWidth,pixelViewportHeight,..
   pixelScaleX,pixelScaleY,view.x,view.y,view.w,view.h))
 End Method

	Rem
	bbdoc: Clears the active native target with the supplied colour.
	param: Red component, from 0 to 255.
	param: Green component, from 0 to 255.
	param: Blue component, from 0 to 255.
	param: Opacity multiplier, from 0.0 to 1.0.
	End Rem
 Method NativeClear(red:Int,green:Int,blue:Int,alpha:Float) Override
  Activate()
  Require(m2d_gl_clear(native,NativeFrame(target),view.presentation=VIRTUAL_LETTERBOX Or view.presentation=VIRTUAL_INTEGER,..
   red,green,blue,alpha,view.barRed,view.barGreen,view.barBlue))
 End Method

	Rem
	bbdoc: Reads native target pixels into a pixmap.
	param: Render-target frame, or Null for the window backbuffer.
	param: Left edge of the pixel rectangle.
	param: Top edge of the pixel rectangle.
	param: Width of the pixel rectangle.
	param: Height of the pixel rectangle.
	End Rem
 Method NativeRead:TPixmap(frame:TImageFrame,x:Int,y:Int,w:Int,h:Int) Override
  Activate()
  Local width:Int,height:Int
  NativeOutputSize(width,height)
  Local pixmap:TPixmap=CreatePixmap(w,h,PF_RGBA8888)
  Require(m2d_gl_read(native,NativeFrame(frame),width,height,x,y,w,h,pixmap.pixels,pixmap.pitch))
  Return pixmap
 End Method

	Rem
	bbdoc: Reports whether a blend mode is supported by this context.
	param: Blend mode, such as ALPHABLEND or SOLIDBLEND.
	End Rem
 Method SupportsBlend:Int(blend:Int) Override
  Return m2d_gl_blend(blend)
 End Method

	Rem
	bbdoc: Reports native, converted or unsupported storage for a texture format.
	param: Pixel storage format from BRL.PixelFormat.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	End Rem
	Method TextureFormatSupport:ETextureFormatSupport(pixelFormat:Int,flags:Int) Override
		If pixelFormat=PF_BC1_RGBA Or pixelFormat=PF_BC3_RGBA Then
			If Not SupportsImageFlags(flags) Or (flags & (MIPMAPPEDIMAGE|DYNAMICIMAGE)) Then Return ETextureFormatSupport.Unsupported
			Activate()
			If m2d_gl_compressed_supported() Then Return ETextureFormatSupport.Native
			Return ETextureFormatSupport.Unsupported
		End If
		Local support:ETextureFormatSupport=Super.TextureFormatSupport(pixelFormat,flags)
		If pixelFormat=PF_RGBA16F Or pixelFormat=PF_RGBA32F Then
			If Not SupportsImageFlags(flags) Or (flags & MIPMAPPEDIMAGE) Then Return ETextureFormatSupport.Unsupported
			Activate()
			Local bits:Int=16
			If pixelFormat=PF_RGBA32F Then bits=32
			If m2d_gl_float_supported(bits) Then Return ETextureFormatSupport.Native
			Return ETextureFormatSupport.Unsupported
		End If
		If support=ETextureFormatSupport.Converted And Not (flags & MIPMAPPEDIMAGE) Then Return ETextureFormatSupport.Native
		Return support
	End Method

	Rem
	bbdoc: Gets maximum supported texture dimensions, with zero for an unreported limit.
	param: Receives width of the rectangle or drawing surface.
	param: Receives height of the rectangle or drawing surface.
	End Rem
	Method TextureSize(width:Int Var,height:Int Var) Override
		Activate()
		m2d_gl_texture_size(native,Varptr width,Varptr height)
	End Method

	Rem
	bbdoc: Checks render-target support for dimensions, image flags and storage format.
	param: Positive image width in pixels.
	param: Positive image height in pixels.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	param: Pixel storage format from BRL.PixelFormat.
	End Rem
	Method SupportsRenderImageFormat:Int(width:Int,height:Int,flags:Int,pixelFormat:Int) Override
		If pixelFormat=PF_RGBA8888 Then Return SupportsRenderImage(width,height,flags)
		If pixelFormat<>PF_RGBA16F And pixelFormat<>PF_RGBA32F Then Return False
		If (flags & MIPMAPPEDIMAGE) Or Not SupportsRenderImage(width,height,flags) Then Return False
		Local bits:Int=16
		If pixelFormat=PF_RGBA32F Then bits=32
		Return m2d_gl_float_target_supported(bits)
	End Method

	Rem
	bbdoc: Reads native render-target storage without reducing floating-point range.
	param: Native image frame owned by this context.
	End Rem
	Method NativeReadTexture:TTextureData(frame:TImageFrame) Override
		If frame.pixelFormat=PF_RGBA8888 Then Return Super.NativeReadTexture(frame)
		Activate()
		Local size:Long=GetPixelFormatInfo(PF_RGBA32F).StorageSize(frame.width,frame.height)
		If size>$7fffffff Then Throw "Max2D: floating-point readback exceeds byte-array size limit"
		Local bytes:Byte[]=New Byte[Int(size)]
		Require(m2d_gl_read_float(NativeFrame(frame),bytes))
		Return TTextureData.Create([TTextureLevel.Create(frame.width,frame.height,PF_RGBA32F,bytes)])
	End Method

	Rem
	bbdoc: Checks render-target support for dimensions and image flags.
	param: Positive image width in pixels.
	param: Positive image height in pixels.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	End Rem
	Method SupportsRenderImage:Int(width:Int,height:Int,flags:Int) Override
		If Not SupportsImageFlags(flags) Or Not ValidTextureSize(width,height) Then Return False
		Return m2d_gl_render_image(width,height)
	End Method

	Rem
	bbdoc: Reports whether an image flag combination is supported by this context.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	End Rem
 Method SupportsImageFlags:Int(flags:Int) Override
  Return (flags & ~(MASKEDIMAGE|FILTEREDIMAGE|MIPMAPPEDIMAGE|DYNAMICIMAGE))=0
 End Method

	Rem
	bbdoc: Requests a new window size.
	param: Width of the rectangle or drawing surface.
	param: Height of the rectangle or drawing surface.
	End Rem
 Method Resize(width:Int,height:Int) Override
  Activate()
  Try
   graphics.Resize(width,height)
  Catch error:Object
   Local selected:TMax2DGraphics=TMax2DGraphics.selected
   If selected And selected.context=Self Then SetGraphics(selected)
   Throw error
  End Try
 End Method

	Rem
	bbdoc: Requests a new window position.
	param: Horizontal coordinate.
	param: Vertical coordinate.
	End Rem
 Method Position(x:Int,y:Int) Override
  Try
   graphics.Position(x,y)
  Catch error:Object
   Local selected:TMax2DGraphics=TMax2DGraphics.selected
   If selected And selected.context=Self Then SetGraphics(selected)
   Throw error
  End Try
 End Method

	Rem
	bbdoc: Closes the graphics resources owned by this object.
	End Rem
 Method Close() Override
  If closed Then Return
  Local previous:TMax2DGraphics=TMax2DGraphics.selected
  Activate()
  Flush()
  target=Null
  While Not frames.IsEmpty()
   TImageFrame(frames.RemoveFirst()).Dispose()
  Wend
  uploadImage=Null
  m2d_gl_close(native); native=Null
  If Not keepGraphics Then graphics.Close()
  graphics=Null; closed=True
  If previous And previous.context<>Self And Not previous.context.closed Then previous.context.Activate()
 End Method

End Type

Private
Extern "C"
	Function m2d_gl_blend:Int(blend:Int)
 Function m2d_gl_error:Byte Ptr()
 Function m2d_gl_open:Byte Ptr()
 Function m2d_gl_multi_available:Int(context:Byte Ptr)
 Function m2d_gl_instancing:Int(context:Byte Ptr,enabled:Int)
 Function m2d_gl_geometry_mode(context:Byte Ptr,enabled:Int,adaptive:Int)
 Function m2d_gl_geometry_frame(context:Byte Ptr)
 Function m2d_gl_features(context:Byte Ptr,values:Int Ptr)
 Function m2d_gl_geometry_stats(context:Byte Ptr,values:Long Ptr)
 Function m2d_gl_close(context:Byte Ptr)
	Function m2d_gl_compressed_supported:Int()
	Function m2d_gl_update_compressed:Int(frame:Byte Ptr,level:Int,pixels:Byte Ptr,pitch:Int,w:Int,h:Int)
	Function m2d_gl_float_target_supported:Int(bits:Int)
	Function m2d_gl_read_float:Int(frame:Byte Ptr,pixels:Byte Ptr)
	Function m2d_gl_float_supported:Int(bits:Int)
 Function m2d_gl_create:Byte Ptr(width:Int,height:Int,flags:Int,target:Int,storage:Int,levels:Int)
 Function m2d_gl_destroy(frame:Byte Ptr)
	Function m2d_gl_update_level:Int(frame:Byte Ptr,level:Int,pixels:Byte Ptr,pitch:Int,w:Int,h:Int)
 Function m2d_gl_update:Int(frame:Byte Ptr,pixels:Byte Ptr,pitch:Int,x:Int,y:Int,w:Int,h:Int)
 Function m2d_gl_save_clip(context:Byte Ptr,count:Int)
 Function m2d_gl_quads:Int(context:Byte Ptr,target:Byte Ptr,frame:Byte Ptr,blend:Int,records:Float Ptr,count:Int,batched:Int,streamed:Long Ptr,textures:Byte Ptr Ptr,slots:Int)
 Function m2d_gl_submit:Int(context:Byte Ptr,target:Byte Ptr,frame:Byte Ptr,blend:Int,vertices:Float Ptr,count:Int,streamed:Long Ptr)
 Function m2d_gl_view:Int(context:Byte Ptr,target:Byte Ptr,width:Int,height:Int,ox:Int,oy:Int,vw:Int,vh:Int,sx:Float,sy:Float,x:Int,y:Int,w:Int,h:Int)
 Function m2d_gl_clear:Int(context:Byte Ptr,target:Byte Ptr,bars:Int,r:Int,g:Int,b:Int,a:Float,br:Int,bg:Int,bb:Int)
 Function m2d_gl_read:Int(context:Byte Ptr,target:Byte Ptr,width:Int,height:Int,x:Int,y:Int,w:Int,h:Int,pixels:Byte Ptr,pitch:Int)

	Function m2d_gl_render_image:Int(width:Int,height:Int)
	Function m2d_gl_texture_size(context:Byte Ptr,width:Int Ptr,height:Int Ptr)
End Extern

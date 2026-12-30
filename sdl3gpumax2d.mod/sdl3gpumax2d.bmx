SuperStrict
Rem
bbdoc: Max2D drawing through SDL's native GPU API (Metal, Vulkan or Direct3D 12).
End Rem
Module Max2D.SDL3GPUMax2D
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"
ModuleInfo "CC_OPTS: -I%PWD%/../../sdl3.mod/sdl3.mod/SDL3/include"

Import Max2D.Core
Import SDL3.SDL3Graphics
Import "glue.c"

' Device-local overlay caches are released before destruction of the SDL device.
Interface ISDLGPUOverlayResource
	Method ReleaseOverlay()
End Interface

Rem
bbdoc: Native SDL3 GPU texture storage owned by a Max2D context.
End Rem
Type TSDLGPUImageFrame Extends TImageFrame

	Rem
	bbdoc: Opaque backend resource handle; managed by the owning graphics context.
	End Rem
	Field native:Byte Ptr

	Rem
	bbdoc: Releases this frame's native graphics resources on the rendering thread.
	End Rem
	Method NativeDestroy() Override
		If native Then m2d_gpu_destroy(native)
		native=Null
	End Method

End Type

Rem
bbdoc: Per-context counters shared with retained shape producers.
End Rem
Type TSDLGPUGeometryCounters Extends TMax2DShapeCounters
End Type

Rem
bbdoc: Per-context Vulkan submission statistics. Other SDL GPU drivers report zeros.
about: Tracked counts are conservative upper bounds. The GPU may have finished work before we retire its fence.
End Rem
Type TSDLGPUSubmissionStats
	Rem
	bbdoc: Current asynchronous submission limit, outstanding tracked fences and highest tracked count since setting the limit.
	End Rem
	Field submissionLimit:Int, tracked:Int, peakTracked:Int
	Rem
	bbdoc: Lifetime asynchronous submissions, queue checkpoint waits and nanoseconds spent in those waits. Synchronous readbacks are excluded.
	End Rem
	Field submissions:Long, checkpoints:Long, checkpointNS:Long
End Type

Rem
bbdoc: Max2D rendering context implemented with SDL3 GPU.
End Rem
Type TSDLGPUMax2DContext Extends TMax2DContext

 Rem
 bbdoc: Returns the selected drawing target's logical format, including PF_RGBA16F for an HDR window.
 End Rem
 Method DrawingPixelFormat:Int() Override
  If target Then Return target.pixelFormat
  If HDROutput() Then Return PF_RGBA16F
  Return PF_RGBA8888
 End Method

	Rem
	bbdoc: Opaque backend resource handle; managed by the owning graphics context.
	End Rem
	Field native:Byte Ptr
	Field overlayResources:ISDLGPUOverlayResource[]
	Field compactShapes:Int = True
	Field geometryCounters:TSDLGPUGeometryCounters = New TSDLGPUGeometryCounters
	Internal
	Field compactSupported:Int
	Field retainedGeometry:Int
	Public

	Method RendererCapabilities:TMax2DRendererCapabilities() Override
		Local caps:TMax2DRendererCapabilities=Super.RendererCapabilities()
		caps.backend="sdlgpu"
		caps.driver=String.FromUTF8String(m2d_gpu_name(native))
		Local v:Int[9]
		m2d_gpu_features(native,v)
		Local shapes:Int=v[0] And compactSupported
		caps.Define(EMax2DFeature.CompactQuads,compactSupported,compactQuads)
		caps.Define(EMax2DFeature.RetainedText,compactSupported,compactQuads And textGeometry<>Null)
		caps.Define(EMax2DFeature.GPUExpansion,compactSupported,compactQuads)
		caps.Define(EMax2DFeature.RoundedQuads,shapes,compactQuads And SupportsRoundedQuads())
		caps.Define(EMax2DFeature.SolidBatching,True,v[1])
		caps.Define(EMax2DFeature.ClipBatching,True,v[2])
		caps.Define(EMax2DFeature.InstanceClipping,v[3] And compactSupported,v[4] And compactQuads)
		caps.Define(EMax2DFeature.MultiTexture,v[5] And compactSupported,v[6] And compactQuads)
		If caps.Supports(EMax2DFeature.MultiTexture) Then caps.maxTextures=8
		caps.Define(EMax2DFeature.RetainedGeometry,v[0],v[7])
		caps.Define(EMax2DFeature.AdaptiveGeometry,v[0],v[8])
		caps.Define(EMax2DFeature.RetainedShapes,shapes,CanRetainShapes())
		Return caps
	End Method

	Method NativeRenderStats:TMax2DRenderStats() Override
		Local v:Long[26]
		m2d_gpu_batch_stats(native,v)
		Local result:TSDLGPUBatchStats = New TSDLGPUBatchStats
		result.drawCalls = v[0]
		result.mergedRecords = v[1]
		result.textureSwitches = v[2]
		result.targetSwitches = v[3]
		result.geometryUploads = v[4]
		result.geometryBytes = v[5]
		result.targetBreaks = v[6]
		result.textureBreaks = v[7]
		result.blendBreaks = v[8]
		result.clipBreaks = v[9]
		result.transformBreaks = v[10]
		result.geometryBreaks = v[11]
		result.effectBreaks = v[12]
		result.mipmapBreaks = v[13]
		result.flushBreaks = v[14]
		result.samplerBinds = v[15]
		result.scissorSets = v[16]
		result.clipBytes = v[17]
		result.clipDraws = v[18]
		result.multiDraws = v[19]
		result.textureSlots = v[20]
		result.reusedBytes = v[21]
		result.skippedUploads = v[22]
		result.geometryBypasses = v[23]
		result.mirrorBytes = v[24]
		result.gpuBytes = Max(Long(0),v[25])
		If v[25]>=0 Then result.Provide(EMax2DMetric.VertexBuffers)
		geometryCounters.Report(result)
		result.Provide(EMax2DMetric.Draws)
		result.Provide(EMax2DMetric.Geometry)
		result.Provide(EMax2DMetric.Switches)
		result.Provide(EMax2DMetric.Bindings)
		result.Provide(EMax2DMetric.Scissors)
		result.Provide(EMax2DMetric.Batching)
		result.Provide(EMax2DMetric.Clips)
		result.Provide(EMax2DMetric.Textures)
		result.Provide(EMax2DMetric.Retention)
		Return result
	End Method

	Method RetainedShapeCounters:TMax2DShapeCounters() Override
		If CanRetainShapes() Then Return geometryCounters
		Return Null
	End Method

	Method CanRetainShapes:Int()
		Return retainedGeometry And compactShapes And compactQuads And Not closed And m2d_gpu_shape_support(native)
	End Method

	Method SupportsRoundedQuads:Int() Override
		Return compactShapes And m2d_gpu_shape_support(native)
	End Method

	Rem
	bbdoc: Bound asynchronous Max2D and overlay submissions on this Vulkan device.
	param: limit Maximum tracked command buffers from 1 to 128. New Vulkan contexts default to 32.
	about: Lowering the limit may wait for earlier work. Applies to automatic Vulkan selection too.
	End Rem
	Method SetVulkanSubmissionLimit(limit:Int)
		CheckOpen()
		Require(m2d_gpu_limit(native,limit))
	End Method

	Rem
	bbdoc: Inspect backpressure without flushing or waiting for the GPU.
	returns: A snapshot of the current queue and lifetime counters.
	End Rem
	Method SubmissionStats:TSDLGPUSubmissionStats()
		CheckOpen()
		Local counters:Long[6]
		m2d_gpu_queue_stats(native,counters)
		Local result:TSDLGPUSubmissionStats=New TSDLGPUSubmissionStats
		result.submissionLimit=Int(counters[0])
		result.tracked=Int(counters[1])
		result.peakTracked=Int(counters[2])
		result.submissions=counters[3]
		result.checkpoints=counters[4]
		result.checkpointNS=counters[5]
		Return result
	End Method

	Rem
	bbdoc: Returns the borrowed SDL_GPUDevice used by this context.
	about: The pointer remains valid until this graphics context closes. Do not destroy it or claim its window again. Release external resources before closing graphics.
	End Rem
	Method GetGPUDevice:Byte Ptr()
		If closed Then Throw "Max2D SDL GPU: context is closed"
		Return m2d_gpu_device(native)
	End Method

	Rem
	bbdoc: Returns the SDL_GPUTextureFormat used for the window's intermediate drawing target.
	about: Native window overlays use this format and SDL_GPU_SAMPLECOUNT_1, not necessarily the swapchain's format.
	End Rem
	Method WindowOverlayFormat:Int()
		CheckOpen()
		Return m2d_gpu_window_format(native)
	End Method

	Rem
	bbdoc: Reports support for extended linear HDR presentation on this window.
	about: This checks the output format, not whether the display currently has HDR brightness headroom.
	End Rem
	Method SupportsHDROutput:Int()
		CheckOpen()
		Return m2d_gpu_hdr_support(native)
	End Method

	Rem
	bbdoc: Enables extended linear HDR output, or restores the default SDR output.
	about: Requires this context to be current with the window selected. Flushes drawing and clears the window buffer. HDR uses RGBA16F and linear sRGB values; ordinary colours and textures are not automatically converted from sRGB. Reference white is 1; use SDRWhiteLevel for the OS white point. Rebuild native overlay pipelines after changing mode. Unsupported requests throw and preserve the previous mode. GrabPixmap of the HDR window is unsupported; read a floating-point render image for HDR captures.
	End Rem
	Method SetHDROutput(enabled:Int)
		CheckOpen()
		If TMax2DGraphics.Current().context<>Self Then Throw "Max2D SDL GPU: HDR context is not current"
		If target Then Throw "Max2D SDL GPU: select the window before changing HDR output"
		Flush()
		Require(m2d_gpu_set_hdr(native,enabled))
		ApplyView()
	End Method

	Rem
	bbdoc: Reports whether this context is configured for extended linear HDR output.
	about: This does not guarantee that the current display has brightness above SDR white.
	End Rem
	Method HDROutput:Int()
		CheckOpen()
		Return m2d_gpu_hdr(native)
	End Method

	Rem
	bbdoc: Returns current display headroom as a multiple of SDR white; 1 means no extra brightness.
	about: Query again after moving the window or changing display settings.
	End Rem
	Method HDRHeadroom:Float()
		CheckOpen()
		Return m2d_gpu_hdr_headroom(native)
	End Method

	Rem
	bbdoc: Returns the operating system's SDR white level in extended linear output units.
	about: Multiply linear content by this value to align normal white with the desktop white point.
	End Rem
	Method SDRWhiteLevel:Float()
		CheckOpen()
		Return m2d_gpu_sdr_white(native)
	End Method

	Rem
	bbdoc: Flushes Max2D drawing and submits a native GPU overlay to this window.
	param: Native C callback void prepare(void *data, SDL_GPUCommandBuffer *command), called outside the render pass.
	param: Native C callback void draw(void *data, SDL_GPUCommandBuffer *command, SDL_GPURenderPass *pass).
	param: Borrowed callback data, used synchronously before this method returns.
	about: This context must be current and the window must be the active target. The pass preserves existing pixels and uses physical-pixel coordinates. Max2D owns and submits the command buffer; callbacks must not submit it, end the pass, re-enter Max2D or throw exceptions. Flip presents the result normally. Subsequent Max2D drawing is ordered after the overlay. Core drawing statistics exclude native overlay work.
	End Rem
	Method RenderWindowOverlay(prepare:Byte Ptr,draw:Byte Ptr,data:Byte Ptr)
		If closed Then Throw "Max2D SDL GPU: context is closed"
		If TMax2DGraphics.Current().context<>Self Then Throw "Max2D SDL GPU: overlay context is not current"
		If target Then Throw "Max2D SDL GPU: window overlays require the window render target"
		Flush()
		Require(m2d_gpu_window_overlay(native,prepare,draw,data))
	End Method

	Rem
	bbdoc: The active scissor in physical target pixels, including letterboxing.
	End Rem
	Method TargetOverlayClip(x:Int Var,y:Int Var,w:Int Var,h:Int Var)
		CheckOpen()
		m2d_gpu_target_clip(native,x,y,w,h)
	End Method

	Rem
	bbdoc: Single-sample colour format of the currently selected window or render image.
	End Rem
	Method TargetOverlayFormat:Int()
		CheckOpen()
		Return m2d_gpu_target_format(native,NativeFrame(target))
	End Method

	Rem
	bbdoc: Like RenderWindowOverlay, on the current target with its physical scissor applied.
	about: The draw callback must preserve the scissor. Empty clips skip both callbacks.
	End Rem
	Method RenderTargetOverlay(prepare:Byte Ptr,draw:Byte Ptr,data:Byte Ptr)
		CheckOpen()
		If TMax2DGraphics.Current().context<>Self Then Throw "Max2D SDL GPU: overlay context is not current"
		Flush()
		Require(m2d_gpu_target_overlay(native,NativeFrame(target),prepare,draw,data))
	End Method

	Rem
	bbdoc: Throws the backend's error when a native operation fails.
	param: Nonzero for native-operation success; zero triggers an exception.
	End Rem
	Method Require(ok:Int)
		If ok Then Return
		Local message:String="Max2D SDL GPU: "+SDL_GetError()
		Local code:String=message.ToLower()
		If code.Contains("device_lost") Or code.Contains("device lost") Or code.Contains("device_removed") Or code.Contains("device removed") Or code.Contains("device_reset") Then DeviceLost(message)
		Throw message
	End Method

	Rem
	bbdoc: Returns the backend handle for an image frame, or Null for no texture.
	param: Texture frame to sample, or Null for untextured geometry.
	End Rem
	Method NativeFrame:Byte Ptr(frame:TImageFrame)
		If frame Then Return TSDLGPUImageFrame(frame).native
	End Method

	Rem
	bbdoc: Makes this graphics context current for native rendering operations.
	End Rem
	Method Activate() Override
		SDLGraphicsDriver().SetGraphics(graphics)
	End Method

	Rem
	bbdoc: Closes the graphics resources owned by this object.
	End Rem
	Method Close() Override
		If closed Then Return
		If deviceLoss Then m2d_gpu_abandon(native)
		Flush()
		For Local resource:ISDLGPUOverlayResource=EachIn overlayResources
			resource.ReleaseOverlay()
		Next
		overlayResources=Null
		target=Null
		While Not frames.IsEmpty()
			TImageFrame(frames.RemoveFirst()).Dispose()
		Wend
		m2d_gpu_close(native)
		native=Null
		Super.Close()
	End Method

	Rem
	bbdoc: Reports whether runtime exclusive fullscreen switching is implemented.
	End Rem
	Method SupportsFullscreen:Int() Override
		Return Not TSDLGraphics(graphics)._context.attached
	End Method

	Rem
	bbdoc: Reports whether runtime borderless fullscreen switching is implemented.
	End Rem
	Method SupportsBorderlessFullscreen:Int() Override
		Return Not TSDLGraphics(graphics)._context.attached
	End Method

	Rem
	bbdoc: Returns the established windowed, exclusive or borderless fullscreen mode.
	End Rem
	Method WindowMode:Int() Override
		Return TSDLGraphics(graphics).WindowMode()
	End Method

	Rem
	bbdoc: Changes the window's presentation mode and refreshes its native resources.
	param: MAX2D_WINDOWED, MAX2D_FULLSCREEN or MAX2D_BORDERLESS_FULLSCREEN.
	param: Width of the rectangle or drawing surface.
	param: Height of the rectangle or drawing surface.
	param: Refresh rate in hertz; zero selects the backend default.
	End Rem
	Method SetWindowMode(mode:Int,width:Int,height:Int,hertz:Int) Override
		Local g:TSDLGraphics=TSDLGraphics(graphics)
		If mode=MAX2D_BORDERLESS_FULLSCREEN Then
			g.SetBorderlessFullscreen(True)
		Else
			g.SetFullscreen(mode=MAX2D_FULLSCREEN,width,height,hertz)
		End If
	End Method

	Rem
	bbdoc: Gets the window coordinate extent used by mouse input.
	param: Receives width of the rectangle or drawing surface.
	param: Receives height of the rectangle or drawing surface.
	End Rem
	Method NativeInputSize(width:Int Var,height:Int Var) Override
		Local context:TSDLGraphicsContext=TSDLGraphics(graphics)._context
		If context.attached Then
			SDLAttachedSize(context.window.windowPtr,width,height,False)
		Else
			Require(context.window.GetSize(width,height))
		End If
	End Method

	Method NativeWindowSafeArea(x:Int Var,y:Int Var,width:Int Var,height:Int Var) Override
		Local window:TSDLWindow=TSDLGraphics(graphics)._context.window
		If Not window.GetSafeArea(x,y,width,height) Then Super.NativeWindowSafeArea(x,y,width,height)
	End Method

	Rem
	bbdoc: Requests a new window size.
	param: Width of the rectangle or drawing surface.
	param: Height of the rectangle or drawing surface.
	End Rem
	Method Resize(width:Int,height:Int) Override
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
		Local window:TSDLWindow=TSDLGraphics(graphics)._context.window
		Local currentX:Int,currentY:Int
		Require(window.GetPosition(currentX,currentY))
		If currentX<>x Or currentY<>y Then
			If WindowMode()<>MAX2D_WINDOWED Then
				SetGraphics(TMax2DGraphics.Current())
				Throw "Max2D SDL3: leave fullscreen before positioning the window"
			End If
			Require(window.SetPosition(x,y))
		End If
		Require(window.GetPosition(currentX,currentY))
		graphics.Position(currentX,currentY)
	End Method

	Rem
	bbdoc: Enables timing of geometry record construction before adjacent draw merging.
	param: True to collect elapsed time in GetRecordNanoseconds. Defaults to False.
	End Rem
	Method SetRecordTiming(enabled:Int)
		CheckOpen()
		m2d_gpu_set_record_timing(native, enabled)
	End Method

	Rem
	bbdoc: Reads cumulative elapsed geometry recording time without flushing.
	returns: Nanoseconds for record setup and copying vertices, bindings and parameters while timing was enabled. Excludes capacity-triggered flushes.
	End Rem
	Method GetRecordNanoseconds:ULong()
		CheckOpen()
		Return m2d_gpu_record_ns(native)
	End Method

	Rem
	bbdoc: Reads cumulative SDL GPU geometry command counts for this context.
	param: Receives the number of geometry draw commands recorded into SDL GPU render passes.
	param: Receives the number of adjacent draw records absorbed into preceding commands.
	about: Reading these counters does not flush pending geometry or wait for the GPU. Sample after Flip for frame totals. Counts exclude blits, uploads and external rendering, and accumulate for the lifetime of this context.
	End Rem
	Method GetDrawCounts(issued:ULong Var, merged:ULong Var)
		CheckOpen()
		m2d_gpu_draw_counts(native, Varptr issued, Varptr merged)
	End Method

	Rem
	bbdoc: Presents the window backbuffer with the requested synchronization setting.
	param: Presentation synchronization setting; negative uses the backend default.
	End Rem
	Method Present:Int(sync:Int) Override
		If Not m2d_gpu_present(native,sync) Then DeviceLost("Max2D SDL GPU: "+SDL_GetError())
		Return True
	End Method

	Method FlushOffscreen() Override
		Flush()
		If Not deviceLoss And Not m2d_gpu_flush_offscreen(native) Then DeviceLost("Max2D SDL GPU: "+SDL_GetError())
	End Method

	Rem
	bbdoc: Gets the drawable window dimensions in native pixels.
	param: Receives width of the rectangle or drawing surface.
	param: Receives height of the rectangle or drawing surface.
	End Rem
	Method NativeOutputSize(width:Int Var,height:Int Var) Override
		Local context:TSDLGraphicsContext=TSDLGraphics(graphics)._context
		If context.attached Then
			SDLAttachedSize(context.window.windowPtr,width,height,True)
			Return
		End If
		Require(m2d_gpu_output(native,Varptr width,Varptr height))
	End Method

	Rem
	bbdoc: Maps a pixel format to the native GPU glue's storage-kind identifier.
	param: Pixel storage format from BRL.PixelFormat.
	End Rem
	Method TextureKind:Int(pixelFormat:Int)
		Select pixelFormat
			Case PF_RGBA8888
				Return 0
			Case PF_A8
				Return 1
			Case PF_RGBA16F
				Return 2
			Case PF_RGBA32F
				Return 3
			Case PF_BC1_RGBA
				Return 4
			Case PF_BC3_RGBA
				Return 5
		End Select
		Return -1
	End Method

	Rem
	bbdoc: Allocates a native image frame or render target.
	param: Positive image width in pixels.
	param: Positive image height in pixels.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	param: Whether to allocate render-target storage.
	End Rem
	Method NativeCreate:TImageFrame(width:Int,height:Int,flags:Int,target:Int) Override
		Return NativeCreateFormat(width,height,flags,target,PF_RGBA8888)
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
		Local frame:TSDLGPUImageFrame=New TSDLGPUImageFrame
		frame.native=m2d_gpu_create(native,width,height,flags,target,TextureKind(pixelFormat),0)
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
		If data And (data.Format()=PF_BC1_RGBA Or data.Format()=PF_BC3_RGBA) Then
			If Not ValidTextureSize(data.Width(),data.Height()) Or data.Width() Mod 4 Or data.Height() Mod 4 Then Return ETextureFormatSupport.Unsupported
			If data.LevelCount()>1 Then flags=flags & ~MIPMAPPEDIMAGE
			Return TextureFormatSupport(data.Format(),flags)
		End If
		If Not data Or data.LevelCount()=1 Then Return Super.TextureDataSupport(data,flags)
		If (flags & DYNAMICIMAGE) Or Not ValidTextureSize(data.Width(),data.Height()) Then Return ETextureFormatSupport.Unsupported
		Return TextureFormatSupport(data.Format(),flags & ~MIPMAPPEDIMAGE)
	End Method

	Rem
	bbdoc: Allocates native storage for supplied texture data and mip levels.
	param: Texture storage and mip levels to use.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	End Rem
	Method NativeCreateTexture:TImageFrame(data:TTextureData,flags:Int) Override
		If data.LevelCount()=1 Then Return Super.NativeCreateTexture(data,flags)
		Local frame:TSDLGPUImageFrame=New TSDLGPUImageFrame
		frame.native=m2d_gpu_create(native,data.Width(),data.Height(),flags,False,TextureKind(data.Format()),data.LevelCount())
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
		If data.LevelCount()=1 And data.Format()<>PF_RGBA16F And data.Format()<>PF_RGBA32F And data.Format()<>PF_BC1_RGBA And data.Format()<>PF_BC3_RGBA Then
			Super.NativeUpdateTexture(frame,data)
			Return
		End If
		For Local index:Int=0 Until data.LevelCount()
			Local level:TTextureLevel=data.Level(index)
			Require(m2d_gpu_update_level(NativeFrame(frame),level.Data(),level.Pitch(),index,0,0,level.Width(),level.Height()))
		Next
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
		Local region:TPixmap=UploadRegion(pixmap,x,y,w,h,frame.pixelFormat)
		Require(m2d_gpu_update(NativeFrame(frame),region.pixels,region.pitch,x,y,w,h))
	End Method

	Rem
	bbdoc: Submits an interleaved triangle batch to the native renderer.
	param: Texture frame to sample, or Null for untextured geometry.
	param: Blend mode, such as ALPHABLEND or SOLIDBLEND.
	param: Interleaved vertices, with eight floats per vertex: x, y, r, g, b, a, u, v.
	param: Number of items to process.
	End Rem
	Method NativeSubmit(frame:TImageFrame,blend:Int,vertices:Float Ptr,count:Int) Override
		Local result:Int=m2d_gpu_draw(native,NativeFrame(target),NativeFrame(frame),blend,vertices,count)
		Require(result)
		stats.mipmapGenerations:+result-1
	End Method

	Rem
	bbdoc: Records compact affine rectangles in submission order.
	param: Texture to sample, or Null for solid geometry.
	param: Blend mode.
	param: Sixteen-float rectangle records defined by TMax2DContext.NativeSubmitQuads.
	param: Number of rectangles.
	End Rem
	Method NativeSubmitQuads(frame:TImageFrame,blend:Int,vertices:Float Ptr,count:Int) Override
		Local result:Int=m2d_gpu_draw_quads(native,NativeFrame(target),NativeFrame(frame),blend,vertices,count)
		Require(result)
		stats.mipmapGenerations:+result-1
	End Method

	Rem
	bbdoc: Applies the render target, presentation transform and clipping rectangle.
	param: Render-target frame, or Null for the window backbuffer.
	param: Virtual dimensions, presentation and clipping settings.
	End Rem
	Method NativeView(frame:TImageFrame,view:TMax2DView) Override
		Require(m2d_gpu_view(native,NativeFrame(frame),pixelWidth,pixelHeight,pixelOffsetX,pixelOffsetY,pixelViewportWidth,pixelViewportHeight,..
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
		Require(m2d_gpu_clear(native,NativeFrame(target),view.presentation=VIRTUAL_LETTERBOX Or view.presentation=VIRTUAL_INTEGER,..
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
		Local pixels:TPixmap=CreatePixmap(w,h,PF_RGBA8888)
		Require(m2d_gpu_read(native,NativeFrame(frame),x,y,w,h,pixels.pixels,pixels.pitch))
		Return pixels
	End Method

	Rem
	bbdoc: Reports whether a blend mode is supported by this context.
	param: Blend mode, such as ALPHABLEND or SOLIDBLEND.
	End Rem
	Method SupportsBlend:Int(blend:Int) Override
		Return m2d_gpu_blend(native,blend)
	End Method

	Rem
	bbdoc: Reports whether an image flag combination is supported by this context.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	End Rem
	Method SupportsImageFlags:Int(flags:Int) Override
		If flags & ~(MASKEDIMAGE|FILTEREDIMAGE|DYNAMICIMAGE|MIPMAPPEDIMAGE) Then Return False
		Return Not (flags & MIPMAPPEDIMAGE) Or m2d_gpu_support(native,False,True)
	End Method

	Rem
	bbdoc: Reports native, converted or unsupported storage for a texture format.
	param: Pixel storage format from BRL.PixelFormat.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	End Rem
	Method TextureFormatSupport:ETextureFormatSupport(pixelFormat:Int,flags:Int) Override
		If Not SupportsImageFlags(flags) Then Return ETextureFormatSupport.Unsupported
		If (pixelFormat=PF_RGBA16F Or pixelFormat=PF_RGBA32F Or pixelFormat=PF_BC1_RGBA Or pixelFormat=PF_BC3_RGBA) And (flags & (MIPMAPPEDIMAGE|DYNAMICIMAGE)) Then Return ETextureFormatSupport.Unsupported
		Local kind:Int=TextureKind(pixelFormat)
		If kind>=0 Then
			If m2d_gpu_support(native,kind,(flags & MIPMAPPEDIMAGE)<>0) Then Return ETextureFormatSupport.Native
		End If
		Return ETextureFormatSupport.Unsupported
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
		If (flags & MIPMAPPEDIMAGE) Or Not SupportsImageFlags(flags) Or Not ValidTextureSize(width,height) Then Return False
		Return m2d_gpu_target_support(native,TextureKind(pixelFormat))
	End Method

	Rem
	bbdoc: Reads native render-target storage without reducing floating-point range.
	param: Native image frame owned by this context.
	End Rem
	Method NativeReadTexture:TTextureData(frame:TImageFrame) Override
		If frame.pixelFormat=PF_RGBA8888 Then Return Super.NativeReadTexture(frame)
		Local size:Long=GetPixelFormatInfo(PF_RGBA32F).StorageSize(frame.width,frame.height)
		If size>$7fffffff Then Throw "Max2D: floating-point readback exceeds byte-array size limit"
		Local bytes:Byte[]=New Byte[Int(size)]
		Require(m2d_gpu_read_float(native,NativeFrame(frame),bytes))
		Return TTextureData.Create([TTextureLevel.Create(frame.width,frame.height,PF_RGBA32F,bytes)])
	End Method

	Rem
	bbdoc: Checks render-target support for dimensions and image flags.
	param: Positive image width in pixels.
	param: Positive image height in pixels.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	End Rem
	Method SupportsRenderImage:Int(width:Int,height:Int,flags:Int) Override
		Return SupportsImageFlags(flags) And ValidTextureSize(width,height) And m2d_gpu_support(native,False,True)
	End Method

	Rem
	bbdoc: Reports SDL GPU's portable 2D texture dimension limit.
	about: Larger dimensions are rejected before native allocation, including on Metal where an invalid descriptor can abort the process.
	End Rem
	Method TextureSize(width:Int Var,height:Int Var) Override
		width = 16384; height = 16384
	End Method

End Type

Rem
bbdoc: Graphics driver for the SDL3 GPU Max2D backend.
End Rem
Type TSDLGPUMax2DDriver Extends TMax2DDriver
	Internal
	Field preference:Int
	Public

	Rem
	bbdoc: Returns display modes reported by the underlying graphics driver.
	End Rem
	Method GraphicsModes:TGraphicsMode[]() Override
		Return SDLGraphicsDriver().GraphicsModes()
	End Method

	Rem
	bbdoc: Attaches native SDL GPU drawing to a GUI-owned canvas.
	param: Native canvas handle supplied by MaxGUI.
	param: Graphics surface flags.
	about: Import SDL3.SDL3MaxGUI on macOS. The gadget must outlive the attached graphics.
	End Rem
	Method AttachGraphics:TGraphics(widget:Byte Ptr,flags:Long) Override
		Local graphics:TSDLGraphics=SDLGraphicsDriver().AttachGraphics(widget,flags|SDL_GRAPHICS_GPU)
		If Not graphics Then Return Null
		Local context:TSDLGPUMax2DContext=New TSDLGPUMax2DContext
		context.graphics=graphics
		context.native=m2d_gpu_open_attached(graphics._context.window.windowPtr,preference,SDLAttachGPUClaim)
		If Not context.native Then
			Local message:String=SDL_GetError()
			graphics.Close()
			Throw "Max2D SDL GPU: "+message
		End If
		context.compactQuads=m2d_gpu_compact_support(context.native)<>0
		context.compactSupported=context.compactQuads
		context.windowView.Reset(graphics._context.width,graphics._context.height)
		context.view=context.windowView
		Local canvas:TMax2DGraphics=New TMax2DGraphics
		canvas.context=context
		canvas.driver=Self
		canvas.imageFont=TImageFont.DefaultFont()
		Return canvas
	End Method

	Rem
	bbdoc: Creates the backend context for a graphics window.
	param: Width of the rectangle or drawing surface.
	param: Height of the rectangle or drawing surface.
	param: Fullscreen colour depth; zero requests a window.
	param: Refresh rate in hertz; zero selects the backend default.
	param: BRL.Graphics window-creation flags.
	param: Horizontal coordinate.
	param: Vertical coordinate.
	End Rem
	Method CreateContext:TMax2DContext(width:Int,height:Int,depth:Int,hertz:Int,flags:Long,x:Int,y:Int) Override
		If flags & SDL_GRAPHICS_GL Then Throw "Max2D SDL GPU: OpenGL flags are unsupported"
		Local graphics:TSDLGraphics=SDLGraphicsDriver().CreateGraphics(width,height,depth,hertz,flags|SDL_GRAPHICS_GPU,x,y)
		If Not graphics Then Return Null
		Try
			Return ReopenContext(graphics)
		Catch error:Object
			graphics.Close()
			Throw error
		End Try
	End Method

	Method ReopenContext:TMax2DContext(host:TGraphics) Override
		Local graphics:TSDLGraphics=TSDLGraphics(host)
		Local context:TSDLGPUMax2DContext=New TSDLGPUMax2DContext
		context.graphics=graphics
		context.native=m2d_gpu_open(graphics._context.window.windowPtr,preference)
		If Not context.native Then Throw "Max2D SDL GPU: "+SDL_GetError()
		context.compactQuads=m2d_gpu_compact_support(context.native)<>0
		context.compactSupported=context.compactQuads
		Return context
	End Method

	Rem
	bbdoc: Returns the renderer's descriptive name.
	End Rem
	Method ToString:String() Override
		If preference=3 Then Return "Max2D SDL3 Metal"
		If preference=2 Then Return "Max2D SDL3 hardware Vulkan"
		If preference=1 Then Return "Max2D SDL3 Vulkan"
		Return "Max2D SDL3 GPU"
	End Method

	Rem
	bbdoc: Gets the local handle used for drawing primitives.
	param: Kind of native graphics handle requested.
	End Rem
	Method GetHandle:Byte Ptr(handleType:EGraphicsHandleType=EGraphicsHandleType.Window) Override
		If Not current Then Return Null
		Local window:TSDLWindow=TSDLGraphics(current.context.graphics)._context.window
		If handleType=EGraphicsHandleType.Display Then Return window.GetDisplayHandle()
		Return window.GetHandle()
	End Method

End Type

Rem
bbdoc: Returns the shared SDL3 GPU Max2D graphics driver.
End Rem
Function SDLGPUMax2DDriver:TSDLGPUMax2DDriver()
	Global driver:TSDLGPUMax2DDriver=New TSDLGPUMax2DDriver
	Return driver
End Function

Rem
bbdoc: Requests native Vulkan through SDL GPU for both created and attached windows.
param: hardwareOnly Require an accelerated Vulkan device, excluding CPU implementations.
returns: The shared Vulkan driver. Context creation fails if Vulkan is unavailable.
about: Pass to SetGraphicsDriver before creating a window. Other SDL GPU drivers keep automatic device selection.
End Rem
Function SDLVulkanMax2DDriver:TSDLGPUMax2DDriver(hardwareOnly:Int=False)
	Global driver:TSDLGPUMax2DDriver=New TSDLGPUMax2DDriver
	Global accelerated:TSDLGPUMax2DDriver=New TSDLGPUMax2DDriver
	If hardwareOnly Then
		accelerated.preference=2
		Return accelerated
	End If
	driver.preference=1
	Return driver
End Function

Rem
bbdoc: Requests native Metal through SDL GPU.
returns: The shared Metal driver. Context creation fails if Metal is unavailable.
End Rem
Function SDLMetalMax2DDriver:TSDLGPUMax2DDriver()
	Global driver:TSDLGPUMax2DDriver=New TSDLGPUMax2DDriver
	driver.preference=3
	Return driver
End Function

Rem
bbdoc: Returns the active native SDL GPU driver name, such as metal, vulkan or direct3d12.
End Rem
Function SDLGPUMax2DDriverName:String()
	Local context:TSDLGPUMax2DContext=TSDLGPUMax2DContext(TMax2DGraphics.Current().context)
	If Not context Then Throw "Max2D: current context is not SDL3 GPU"
	Return String.FromUTF8String(m2d_gpu_name(context.native))
End Function

Rem
bbdoc: Enables Metal and Vulkan shader clipping for compatible compact instances with different scissors.
about: Requires clip batching. Changing this setting drains queued draws.
End Rem
Function SetSDLGPUMax2DInstanceClipping(enabled:Int)
	Local context:TSDLGPUMax2DContext=TSDLGPUMax2DContext(TMax2DGraphics.Current().context)
	If Not context Then Throw "Max2D: current context is not SDL3 GPU"
	context.Flush()
	context.Require(m2d_gpu_instance_clips(context.native,enabled<>0))
End Function

Rem
bbdoc: Enables Metal and Vulkan batching of up to eight texture and sampler pairs per compact draw.
about: Enabled by default. Drains pending draws before changing the setting.
End Rem
Function SetSDLGPUMax2DMultiTexture(enabled:Int)
	Local context:TSDLGPUMax2DContext=TSDLGPUMax2DContext(TMax2DGraphics.Current().context)
	If Not context Then Throw "Max2D: current context is not SDL3 GPU"
	context.Flush()
	context.Require(m2d_gpu_multi_texture(context.native,enabled<>0))
End Function

Rem
bbdoc: Reuses unchanged ranges of the previous Metal or Vulkan geometry stream. Drains queued draws.
about: Set adaptive to True to temporarily bypass unproductive caching. MaxUI windows enable this by default.
End Rem
Function SetSDLGPUMax2DRetainedGeometry(enabled:Int,adaptive:Int=False)
	Local context:TSDLGPUMax2DContext=TSDLGPUMax2DContext(TMax2DGraphics.Current().context)
	If Not context Then Throw "Max2D: current context is not SDL3 GPU"
	context.Flush()
	context.Require(m2d_gpu_retain_geometry(context.native,enabled<>0,adaptive<>0))
	context.geometryCounters.adaptive = enabled And adaptive
	context.retainedGeometry = enabled And context.RendererCapabilities().Enabled(EMax2DFeature.RetainedGeometry)
End Function

Rem
bbdoc: Shares safe scissors and skips redundant scissor commands on the current SDL GPU context.
about: Enabled by default. Drains pending draws before changing the setting.
End Rem
Function SetSDLGPUMax2DClipBatching(enabled:Int)
	Local context:TSDLGPUMax2DContext=TSDLGPUMax2DContext(TMax2DGraphics.Current().context)
	If Not context Then Throw "Max2D: current context is not SDL3 GPU"
	context.Flush()
	context.Require(m2d_gpu_clip_batching(context.native,enabled<>0))
End Function

Rem
bbdoc: Allows solid geometry to sample opaque white from adjacent coverage textures.
about: Enabled by default. Drains queued draws before changing the current SDL GPU context.
End Rem
Function SetSDLGPUMax2DSolidBatching(enabled:Int)
	Local context:TSDLGPUMax2DContext=TSDLGPUMax2DContext(TMax2DGraphics.Current().context)
	If Not context Then Throw "Max2D: current context is not SDL3 GPU"
	context.Flush()
	context.Require(m2d_gpu_solid_batching(context.native,enabled<>0))
End Function

Rem
bbdoc: Enables or disables compact sprite and glyph submission on the current SDL3 GPU context.
param: True to enable compact submission; False restores expanded triangles.
about: New contexts enable compact submission when its pipelines can be created, otherwise they use expanded triangles. Explicitly enabling it reports pipeline-creation failures. Flushes pending drawing before changing mode. Other contexts are unaffected.
End Rem
Function SetSDLGPUMax2DCompactSprites(enabled:Int)
	Local context:TSDLGPUMax2DContext=TSDLGPUMax2DContext(TMax2DGraphics.Current().context)
	If Not context Then Throw "Max2D: current context is not SDL3 GPU"
	context.Flush()
	If enabled Then context.Require(m2d_gpu_compact_support(context.native))
	If enabled Then context.compactSupported=True
	context.compactQuads=enabled<>0
End Function

Rem
bbdoc: SDL GPU Max2D commands recorded after compatible draws are merged.
about: Switches compare consecutive draws within a presentation, using the primary texture and destination. Each batch break has one cause. Geometry bytes include alignment padding.
End Rem
Type TSDLGPUBatchStats Extends TMax2DRenderStats
End Type

Rem
bbdoc: Reads cumulative native counters or the difference from an earlier snapshot of this context.
about: Does not flush pending geometry or wait for the GPU. Returns Null for other drivers.
End Rem
Function CaptureSDLGPUBatchStats:TSDLGPUBatchStats(previous:TSDLGPUBatchStats=Null)
	Local context:TSDLGPUMax2DContext = TSDLGPUMax2DContext(TMax2DGraphics.Current().context)
	If Not context Or context.closed Then Return Null
	Return TSDLGPUBatchStats(context.CaptureRenderStats(previous))
End Function

Extern "C"
	Function m2d_gpu_shape_support:Int(context:Byte Ptr)
	Function m2d_gpu_instance_clips:Int(context:Byte Ptr,enabled:Int)
	Function m2d_gpu_multi_texture:Int(context:Byte Ptr,enabled:Int)
	Function m2d_gpu_retain_geometry:Int(context:Byte Ptr,enabled:Int,adaptive:Int)
	Function m2d_gpu_clip_batching:Int(context:Byte Ptr,enabled:Int)
	Function m2d_gpu_solid_batching:Int(context:Byte Ptr,enabled:Int)
	Function m2d_gpu_features(context:Byte Ptr,values:Int Ptr)
	Function m2d_gpu_batch_stats(context:Byte Ptr,values:Long Ptr)
	Function m2d_gpu_hdr_support:Int(context:Byte Ptr)
	Function m2d_gpu_set_hdr:Int(context:Byte Ptr,enabled:Int)
	Function m2d_gpu_hdr:Int(context:Byte Ptr)
	Function m2d_gpu_hdr_headroom:Float(context:Byte Ptr)
	Function m2d_gpu_sdr_white:Float(context:Byte Ptr)
	Function m2d_gpu_blend:Int(context:Byte Ptr,blend:Int)
	Function m2d_gpu_limit:Int(context:Byte Ptr,limit:Int)
	Function m2d_gpu_queue_stats(context:Byte Ptr,values:Long Ptr)
	Function m2d_gpu_device:Byte Ptr(context:Byte Ptr)
	Function m2d_gpu_window_format:Int(context:Byte Ptr)
	Function m2d_gpu_target_clip(context:Byte Ptr,x:Int Var,y:Int Var,w:Int Var,h:Int Var)
	Function m2d_gpu_target_format:Int(context:Byte Ptr,target:Byte Ptr)
	Function m2d_gpu_target_overlay:Int(context:Byte Ptr,target:Byte Ptr,prepare:Byte Ptr,draw:Byte Ptr,data:Byte Ptr)
	Function m2d_gpu_window_overlay:Int(context:Byte Ptr,prepare:Byte Ptr,draw:Byte Ptr,data:Byte Ptr)
	Function m2d_gpu_open:Byte Ptr(window:Byte Ptr,preference:Int)
	Function m2d_gpu_open_attached:Byte Ptr(window:Byte Ptr,preference:Int,claim:Int(device:Byte Ptr,window:Byte Ptr))
	Function m2d_gpu_abandon(context:Byte Ptr)
	Function m2d_gpu_close(context:Byte Ptr)
	Function m2d_gpu_name:Byte Ptr(context:Byte Ptr)
	Function m2d_gpu_output:Int(context:Byte Ptr,width:Int Ptr,height:Int Ptr)
	Function m2d_gpu_set_record_timing(context:Byte Ptr,enabled:Int)
	Function m2d_gpu_record_ns:ULong(context:Byte Ptr)
	Function m2d_gpu_draw_counts(context:Byte Ptr,issued:ULong Ptr,merged:ULong Ptr)
	Function m2d_gpu_flush_offscreen:Int(context:Byte Ptr)
	Function m2d_gpu_present:Int(context:Byte Ptr,sync:Int)
	Function m2d_gpu_create:Byte Ptr(context:Byte Ptr,width:Int,height:Int,flags:Int,target:Int,kind:Int,levels:Int)
	Function m2d_gpu_target_support:Int(context:Byte Ptr,kind:Int)
	Function m2d_gpu_read_float:Int(context:Byte Ptr,frame:Byte Ptr,pixels:Byte Ptr)
	Function m2d_gpu_support:Int(context:Byte Ptr,kind:Int,renderable:Int)
	Function m2d_gpu_update_level:Int(frame:Byte Ptr,pixels:Byte Ptr,pitch:Int,level:Int,x:Int,y:Int,w:Int,h:Int)
	Function m2d_gpu_destroy(frame:Byte Ptr)
	Function m2d_gpu_update:Int(frame:Byte Ptr,pixels:Byte Ptr,pitch:Int,x:Int,y:Int,w:Int,h:Int)
	Function m2d_gpu_compact_support:Int(context:Byte Ptr)
	Function m2d_gpu_draw_quads:Int(context:Byte Ptr,target:Byte Ptr,source:Byte Ptr,blend:Int,vertices:Float Ptr,count:Int)
	Function m2d_gpu_draw:Int(context:Byte Ptr,target:Byte Ptr,source:Byte Ptr,blend:Int,vertices:Float Ptr,count:Int)
	Function m2d_gpu_view:Int(context:Byte Ptr,target:Byte Ptr,width:Int,height:Int,ox:Int,oy:Int,vw:Int,vh:Int,sx:Float,sy:Float,x:Int,y:Int,w:Int,h:Int)
	Function m2d_gpu_clear:Int(context:Byte Ptr,target:Byte Ptr,bars:Int,red:Int,green:Int,blue:Int,alpha:Float,barRed:Int,barGreen:Int,barBlue:Int)
	Function m2d_gpu_read:Int(context:Byte Ptr,target:Byte Ptr,x:Int,y:Int,w:Int,h:Int,pixels:Byte Ptr,pitch:Int)
End Extern

SetGraphicsDriver(SDLGPUMax2DDriver(),0)

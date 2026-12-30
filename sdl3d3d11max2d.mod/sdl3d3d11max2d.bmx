SuperStrict

Rem
bbdoc: Native Direct3D 11 Max2D renderer hosted by SDL3 windows.
about: Select SDLD3D11Max2DDriver() before opening a graphics window.
End Rem
Module Max2D.SDL3D3D11Max2D
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"

?win32
Import Max2D.D3D11Max2D
Import BRL.DXGraphics
Import SDL3.SDL3Graphics

Rem
bbdoc: Direct3D 11 renderer with an independent context for each SDL3 window.
End Rem
Type TSDLD3D11Max2DContext Extends TD3D11Max2DContext
	Private
	Field host:TD3D11Graphics
	Public

	Rem
	bbdoc: Creates a device for the borrowed SDL window handle and enables compact rectangle submission.
	End Rem
	Method OpenRenderer()
		host=New TD3D11Graphics
		host._hwnd=TSDLGraphics(graphics)._context.window.GetHandle()
		If Not host._hwnd Then Throw "Max2D SDL D3D11: no native window handle"
		host._windowDpi=bmx_d3d11_window_dpi(host._hwnd)
		EnsureDevice()
		Require(m2d11_quads(native))
		compactQuads=True
		mixSolidQuads=True
	End Method

	Method DeviceHost:TD3D11Graphics() Override
		Return host
	End Method

	Method CloseHost() Override
		' SDL owns the HWND. TD3D11Graphics.Close would also destroy it.
		If host And host.native Then
			bmx_d3d11_close(host.native)
			host.native=Null
		End If
		host=Null
		If graphics And Not keepGraphics Then graphics.Close()
	End Method

	Method RendererCapabilities:TMax2DRendererCapabilities() Override
		Local caps:TMax2DRendererCapabilities=Super.RendererCapabilities()
		caps.backend="sdld3d11"
		caps.Define(EMax2DFeature.GPUExpansion,True,compactQuads)
		caps.Define(EMax2DFeature.SolidBatching,True,mixSolidQuads)
		Return caps
	End Method

	Method SupportsRoundedQuads:Int() Override
		Return compactQuads
	End Method

	Rem
	bbdoc: Makes this window's SDL context current on the rendering thread.
	End Rem
	Method Activate() Override
		SDLGraphicsDriver().SetGraphics(graphics)
	End Method

	Rem
	bbdoc: Swaps the window buffers. A negative sync interval requests the default refresh interval.
	End Rem
	Method Present:Int(sync:Int) Override
		EnsureDevice()
		Local result:Int=bmx_d3d11_present(host.native,sync<>0)
		EndDrawSequence()
		If result<0 Then
			If host.DeviceStatus()>=0 Then Throw "Max2D SDL D3D11: "+String.FromUTF8String(bmx_d3d11_error())
			EnsureDevice()
			Return False
		End If
		Return result
	End Method

	Rem
	bbdoc: Reports SDL window coordinates before high-DPI scaling.
	End Rem
	Method NativeInputSize(width:Int Var,height:Int Var) Override
		If Not TSDLGraphics(graphics)._context.window.GetSize(width,height) Then Throw SDL_GetError()
	End Method

	Rem
	bbdoc: Reports the drawable dimensions in physical pixels.
	End Rem
	Method NativeOutputSize(width:Int Var,height:Int Var) Override
		If Not TSDLGraphics(graphics)._context.window.GetSizeInPixels(width,height) Then Throw SDL_GetError()
		' BRL scales the swap chain relative to the DPI at creation. SDL wants
		' physical pixels even when dragging between different DPI monitors.
		Local dpi:Int=bmx_d3d11_window_dpi(host._hwnd)
		If dpi<>host._windowDpi Then
			host._windowDpi=dpi
			m2d11_close(native)
			native=Null
			EnsureDevice()
		End If
	End Method

	Rem
	bbdoc: Reports the usable rectangle in SDL window coordinates.
	End Rem
	Method NativeWindowSafeArea(x:Int Var,y:Int Var,width:Int Var,height:Int Var) Override
		If Not TSDLGraphics(graphics)._context.window.GetSafeArea(x,y,width,height) Then Super.NativeWindowSafeArea(x,y,width,height)
	End Method

	Rem
	bbdoc: Returns True for SDL3 exclusive fullscreen support.
	End Rem
	Method SupportsFullscreen:Int() Override
		Return True
	End Method

	Rem
	bbdoc: Returns True for desktop fullscreen support.
	End Rem
	Method SupportsBorderlessFullscreen:Int() Override
		Return True
	End Method

	Rem
	bbdoc: Returns the current Max2D presentation mode.
	End Rem
	Method WindowMode:Int() Override
		Return TSDLGraphics(graphics).WindowMode()
	End Method

	Rem
	bbdoc: Changes the SDL3 presentation mode and refreshes window settings.
	End Rem
	Method SetWindowMode(mode:Int,width:Int,height:Int,hertz:Int) Override
		TSDLGraphics(graphics).ChangeWindowMode(mode,width,height,hertz)
	End Method
End Type

Rem
bbdoc: Creates SDL3 windows with Direct3D 11 rendering.
End Rem
Type TSDLD3D11Max2DDriver Extends TMax2DDriver
	Rem
	bbdoc: Returns the display modes reported by SDL3.
	End Rem
	Method GraphicsModes:TGraphicsMode[]() Override
		Return SDLGraphicsDriver().GraphicsModes()
	End Method

	Rem
	bbdoc: Returns True because SDL3 windows can be resized.
	End Rem
	Method CanResize:Int() Override
		Return True
	End Method

	Method ReopenContext:TMax2DContext(graphics:TGraphics) Override
		Local context:TSDLD3D11Max2DContext=New TSDLD3D11Max2DContext
		context.graphics=graphics
		Try
			context.OpenRenderer()
		Catch error:Object
			context.keepGraphics=True
			context.Close()
			Throw error
		End Try
		Return context
	End Method

	Rem
	bbdoc: Creates an SDL3 window and initialises its Direct3D 11 renderer.
	End Rem
	Method CreateContext:TMax2DContext(width:Int,height:Int,depth:Int,hertz:Int,flags:Long,x:Int,y:Int) Override
		If flags & SDL_GRAPHICS_GL Then Throw "Max2D SDL D3D11: incompatible OpenGL window flags"
		Local previous:TMax2DGraphics=TMax2DGraphics.selected
		If previous And Not previous.context.closed Then previous.context.Flush()
		Local context:TSDLD3D11Max2DContext=New TSDLD3D11Max2DContext
		Try
			context.graphics=SDLGraphicsDriver().CreateGraphics(width,height,depth,hertz,flags|SDL_GRAPHICS_GPU|GRAPHICS_BACKBUFFER,x,y)
			If Not context.graphics Then Throw "Max2D SDL D3D11: "+SDL_GetError()
			context.OpenRenderer()
		Catch error:Object
			If context.graphics Then context.Close()
			Throw error
		Finally
			If previous And Not previous.context.closed Then previous.context.Activate()
		End Try
		Return context
	End Method

	Rem
	bbdoc: Returns the selected window or display handle, or Null when no canvas is current.
	End Rem
	Method GetHandle:Byte Ptr(handleType:EGraphicsHandleType=EGraphicsHandleType.Window) Override
		If Not current Then Return Null
		Local window:TSDLWindow=TSDLGraphics(current.context.graphics)._context.window
		If handleType=EGraphicsHandleType.Display Then Return window.GetDisplayHandle()
		Return window.GetHandle()
	End Method

	Rem
	bbdoc: Returns the name of this driver.
	End Rem
	Method ToString:String() Override
		Return "Max2D SDL3 Direct3D 11"
	End Method
End Type

Rem
bbdoc: Returns the SDL3 Direct3D 11 driver.
End Rem
Function SDLD3D11Max2DDriver:TSDLD3D11Max2DDriver()
	Global driver:TSDLD3D11Max2DDriver=New TSDLD3D11Max2DDriver
	Return driver
End Function

Extern "C"
	Function m2d11_quads:Int(context:Byte Ptr)
End Extern
?

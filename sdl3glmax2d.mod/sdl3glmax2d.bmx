SuperStrict

Rem
bbdoc: Desktop OpenGL 2.1 Max2D renderer hosted by SDL3 windows.
about: Requires GLSL 1.20 and EXT_framebuffer_object. Select SDLGLMax2DDriver() before opening a graphics window.
End Rem
Module Max2D.SDL3GLMax2D
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"

Import Max2D.GLRenderer
Import SDL3.SDL3Graphics

Rem
bbdoc: OpenGL renderer with an independent context for each SDL3 window.
End Rem
Type TSDLGLMax2DContext Extends TGLRendererContext
	Internal
	Method InitialiseRenderer()
		OpenRenderer()
		compactQuads=True
		mixSolidQuads=True
		SetQuadInstancing(True)
		SetRetainedGeometry(True)
	End Method
	Public
	Rem
	bbdoc: Makes this window's OpenGL context current on the rendering thread.
	End Rem
	Method Activate() Override
		SDLGraphicsDriver().SetGraphics(graphics)
	End Method

	Rem
	bbdoc: Swaps the window buffers. A negative sync interval requests the default refresh interval.
	End Rem
	Method Present:Int(sync:Int) Override
		BeginGeometryFrame()
		Local ok:Int=SDLGraphicsDriver().Flip(sync)
		If Not ok And managedRecovery Then DeviceLost("Max2D OpenGL swap failed: "+SDL_GetError())
		Return ok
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
bbdoc: Creates SDL3 windows with desktop OpenGL rendering.
End Rem
Type TSDLGLMax2DDriver Extends TMax2DDriver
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
		Local host:TSDLGraphicsContext=TSDLGraphics(graphics)._context
		If host.glContext Then host.glContext.Free()
		host.glContext=host.window.GLCreateContext()
		If Not host.glContext Then Throw "Max2D SDL OpenGL: "+SDL_GetError()
		host.sync=-2
		Local context:TSDLGLMax2DContext=New TSDLGLMax2DContext
		context.graphics=graphics
		Try
			context.InitialiseRenderer()
		Catch error:Object
			context.keepGraphics=True
			context.Close()
			Throw error
		End Try
		Return context
	End Method

	Rem
	bbdoc: Creates an SDL3 window and initialises its desktop OpenGL renderer.
	End Rem
	Method CreateContext:TMax2DContext(width:Int,height:Int,depth:Int,hertz:Int,flags:Long,x:Int,y:Int) Override
		If flags & SDL_GRAPHICS_GPU Then Throw "Max2D SDL OpenGL: incompatible GPU window flags"
		Local previous:TMax2DGraphics=TMax2DGraphics.selected
		If previous And Not previous.context.closed Then previous.context.Flush()
		Local context:TSDLGLMax2DContext=New TSDLGLMax2DContext
		Try
			context.graphics=SDLGraphicsDriver().CreateGraphics(width,height,depth,hertz,flags|SDL_GRAPHICS_GL|GRAPHICS_BACKBUFFER,x,y)
			If Not context.graphics Then Throw "Max2D SDL OpenGL: "+SDL_GetError()
			context.InitialiseRenderer()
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
	bbdoc: Returns the name and minimum OpenGL version of this driver.
	End Rem
	Method ToString:String() Override
		Return "Max2D SDL3 OpenGL 2.1"
	End Method
End Type

Rem
bbdoc: Returns the SDL3 desktop OpenGL driver without changing the current driver.
End Rem
Function SDLGLMax2DDriver:TSDLGLMax2DDriver()
	Global driver:TSDLGLMax2DDriver=New TSDLGLMax2DDriver
	Return driver
End Function

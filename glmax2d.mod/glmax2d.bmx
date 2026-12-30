SuperStrict

Rem
bbdoc: Draw with the desktop OpenGL Max2D backend.
End Rem
Module Max2D.GLMax2D
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"

Import Max2D.GLRenderer
Import BRL.GLGraphics
?osx
Import "drawable.m"
?

Rem
bbdoc: OpenGL renderer hosted by BRL.GLGraphics.
End Rem
Type TGLMax2DContext Extends TGLRendererContext

	Rem
	bbdoc: Makes this graphics context current for native rendering operations.
	End Rem
 Method Activate() Override
  GLGraphicsDriver().SetGraphics(graphics)
 End Method

	Rem
	bbdoc: Presents the window backbuffer with the requested synchronization setting.
	param: Presentation synchronization setting; negative uses the backend default.
	End Rem
 Method Present:Int(sync:Int) Override
  BeginGeometryFrame()
  If sync<0 Then sync=1
  GLGraphicsDriver().Flip(sync)
  Return True
 End Method

	Rem
	bbdoc: Gets the window coordinate extent used by mouse input.
	param: Receives width of the rectangle or drawing surface.
	param: Receives height of the rectangle or drawing surface.
	End Rem
 Method NativeInputSize(width:Int Var,height:Int Var) Override
  TGLGraphics(graphics).ClientSize(width,height)
 End Method

	Rem
	bbdoc: Gets the drawable window dimensions in native pixels.
	param: Receives width of the rectangle or drawing surface.
	param: Receives height of the rectangle or drawing surface.
	End Rem
 Method NativeOutputSize(width:Int Var,height:Int Var) Override
?osx
  Activate()
  If m2d_gl_drawable_size(Varptr width,Varptr height) Then Return
?
  TGLGraphics(graphics).ClientSize(width,height)
 End Method

	Rem
	bbdoc: Reports whether runtime exclusive fullscreen switching is implemented.
	End Rem
 Method SupportsFullscreen:Int() Override
  Return TGLGraphics(graphics).SupportsFullscreen()
 End Method

	Rem
	bbdoc: Reports whether runtime borderless fullscreen switching is implemented.
	End Rem
 Method SupportsBorderlessFullscreen:Int() Override
  Return TGLGraphics(graphics).SupportsBorderless()
 End Method

	Rem
	bbdoc: Returns the established windowed, exclusive or borderless fullscreen mode.
	End Rem
 Method WindowMode:Int() Override
  If TGLGraphics(graphics).IsBorderless() Then Return MAX2D_BORDERLESS_FULLSCREEN
  Return Super.WindowMode()
 End Method

	Rem
	bbdoc: Changes the window's presentation mode and refreshes its native resources.
	param: MAX2D_WINDOWED, MAX2D_FULLSCREEN or MAX2D_BORDERLESS_FULLSCREEN.
	param: Width of the rectangle or drawing surface.
	param: Height of the rectangle or drawing surface.
	param: Refresh rate in hertz; zero selects the backend default.
	End Rem
 Method SetWindowMode(mode:Int,width:Int,height:Int,hertz:Int) Override
  Activate()
  Local g:TGLGraphics=TGLGraphics(graphics)
  If mode=MAX2D_FULLSCREEN Then
   g.SetFullscreen(True,width,height,hertz)
  Else
   g.SetFullscreen(False)
   If mode=MAX2D_BORDERLESS_FULLSCREEN Then g.SetBorderless(True)
  End If
 End Method
End Type

Rem
bbdoc: Graphics driver for the OpenGL Max2D backend.
End Rem
Type TGLMax2DDriver Extends TMax2DDriver

	Rem
	bbdoc: Returns display modes reported by the underlying graphics driver.
	End Rem
 Method GraphicsModes:TGraphicsMode[]() Override
  If current And TGLGraphics(current.context.graphics).SupportsFullscreen() Then Return TGLGraphics(current.context.graphics).FullscreenModes()
  Return GLGraphicsDriver().GraphicsModes()
 End Method

	Rem
	bbdoc: Reports whether the driver supports resizing its graphics windows.
	End Rem
 Method CanResize:Int() Override
  Return GLGraphicsDriver().CanResize()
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
  ' Creating a native GL context changes the current context. Submit the old
  ' canvas first, then restore it until the new canvas is explicitly selected.
  Local previous:TMax2DGraphics=TMax2DGraphics.selected
  If previous And Not previous.context.closed Then previous.context.Flush()
  Local graphics:TGLGraphics=GLGraphicsDriver().CreateGraphics(width,height,depth,hertz,flags|GRAPHICS_BACKBUFFER,x,y)
  If Not graphics Or Not graphics._context Then Return Null
  Local context:TGLMax2DContext=New TGLMax2DContext
  context.graphics=graphics
  Try
   context.OpenRenderer()
  Catch error:Object
   context.Close()
   Throw error
  End Try
  If previous And Not previous.context.closed Then previous.context.Activate()
  Return context
 End Method

	Rem
	bbdoc: Returns the renderer's descriptive name.
	End Rem
 Method ToString:String() Override
  Return "Max2D OpenGL 2.1"
 End Method

End Type

Rem
bbdoc: Returns the shared OpenGL Max2D graphics driver.
End Rem
Function GLMax2DDriver:TGLMax2DDriver()
 Global driver:TGLMax2DDriver=New TGLMax2DDriver
 Return driver
End Function

?osx
Extern "C"
 Function m2d_gl_drawable_size:Int(width:Int Ptr,height:Int Ptr)
End Extern
?

SetGraphicsDriver(GLMax2DDriver(),0)

SuperStrict
Framework Max2D.SDL3GPUMax2D
Import Max2D.SDL3GLMax2D
Import Max2D.SDL3RenderMax2D
Import BRL.StandardIO

Function Check(ok:Int,message:String)
	If Not ok Then Throw message
End Function

Function Near(value:Float,expected:Float)
	Check(Abs(value-expected)<0.001,"Expected "+expected+" got "+value)
End Function

Function Pixel(p:TPixmap,x:Int,y:Int,colour:Int)
	Local actual:Int=p.ReadPixel(x,y) & $ffffff
	Check(actual=colour,"Pixel "+x+","+y+" expected "+colour+" got "+actual)
End Function

If AppArgs.Length>1 Then
	Select AppArgs[1]
		Case "opengl"
			SetGraphicsDriver(SDLGLMax2DDriver())
		Case "vulkan"
			SetGraphicsDriver(SDLVulkanMax2DDriver())
		Case "sdl"
			SetGraphicsDriver(SDLRenderMax2DDriver())
		Default
			SetGraphicsDriver(SDLGPUMax2DDriver())
	End Select
End If
Graphics 480,300
SetVirtualResolution(240,150)
Local wx:Float,wy:Float
Check(VirtualToWindow(40,30,wx,wy),"Window mapping")
Local parent:TRenderImage=TRenderImage.Create(480,300,0)
SetRenderImage(parent)
SetVirtualResolution(240,150)
SetClsColor(11,22,33)
Cls()

Local scene:TMax2DViewport=New TMax2DViewport
scene.SetVirtualResolution(80,60,VIRTUAL_INTEGER)
scene.SetBarColor($123456)
Local pixelGame:TMax2DViewport=New TMax2DViewport
pixelGame.SetFramebufferResolution(80,60)
Local saved:TMax2DInputMapping
Local calls:Int
Local paint:Closure<()>=Function()
	calls:+1
	Check(VirtualResolutionWidth()=80 And VirtualResolutionHeight()=60,"Virtual size")
	Check(NativeResolutionWidth()=200 And NativeResolutionHeight()=160,"Full-size rasterisation")
	saved=CaptureWindowInput()
	Local x:Float,y:Float
	Check(WindowToVirtual(wx,wy,x,y),"Window point")
	Near(x,20); Near(y,10)
	Local camera:TCamera2D=New TCamera2D
	camera.x=20
	SetCamera(camera)
	Check(WindowToWorld(wx,wy,x,y),"Camera input")
	Near(x,40); Near(y,10)
	SetCamera(Null)
	PushMax2DState()
	SetNativeResolution()
	Check(WindowToVirtual(wx,wy,x,y),"Native input")
	Near(x,60); Near(y,40)
	PopMax2DState()
	SetColor(255,0,0)
	DrawRect(0,0,80,60)
	SetViewport(0,0,5,5)
	Check(Not WindowToVirtual(wx,wy,x,y,True),"Scoped clip")
	SetAlpha(0.5)
End Function

SetViewport(12,0,220,150)
SetAlpha(0.75)
scene.Draw(10,10,100,80,paint)
Near(GetAlpha(),0.75)
Local l:Int,t:Int,w:Int,h:Int
GetViewport(l,t,w,h)
Check(l=12 And w=220 And VirtualResolutionWidth()=240,"Parent restore")
Local pixels:TPixmap=ReadRenderImage(parent)
Pixel(pixels,21,25,$0b1621)
Pixel(pixels,25,25,$123456)
Pixel(pixels,40,40,$ff0000)
Pixel(pixels,199,159,$ff0000)
Pixel(pixels,200,160,$123456)

SetViewport(0,0,240,150)
Local scenePaint:Closure<()>=Function()
	Check(NativeResolutionWidth()=80 And NativeResolutionHeight()=60,"Fixed pixel buffer")
	SetColor(0,255,0)
	DrawRect(2,2,1,1)
End Function
Local nativePaint:Closure<()>=Function()
	Check(VirtualResolutionWidth()=200 And VirtualResolutionHeight()=160,"Native overlay size")
	Local x:Float,y:Float
	pixelGame.InputMapping().VirtualToNative(5,9,x,y)
	Near(x,30); Near(y,38)
	Check(WindowToVirtual(wx,wy,x,y),"Overlay input")
	Near(x,60); Near(y,40)
	DrawText("Native",30,38)
End Function
pixelGame.Draw(10,10,100,80,scenePaint,nativePaint)
PushMax2DState()
SetNativeResolution()
SetColor(0,0,0)
SetAlpha(1)
DrawRect(240,0,240,180)
SetColor(255,255,255)
DrawText("Native",290,58)
PopMax2DState()
pixels=ReadRenderImage(parent)
Pixel(pixels,44,44,$00ff00)
Pixel(pixels,45,45,$00ff00)
Pixel(pixels,46,46,0)
Local ink:Int
For Local y:Int=54 Until 84
	For Local x:Int=48 Until 136
		Local rgb:Int=pixels.ReadPixel(x,y) & $ffffff
		Pixel(pixels,x+240,y,rgb)
		If rgb Then ink:+1
	Next
Next
Check(ink>10,"Empty text comparison")

' Resize one view without mutating its previous snapshot or the other view.
Local original:TMax2DInputMapping=saved
scene.Draw(10,10,100,80,paint)
scene.Draw(0,0,80,60,Function()
	Check(NativeResolutionWidth()=160,"Resize")
End Function)
Local vx:Float,vy:Float
Check(original.WindowToVirtual(wx,wy,vx,vy),"Stable mapping")
Near(vx,20); Near(vy,10)
Check(pixelGame.InputMapping().viewWidth=160 And calls=2,"Independent scene state")
Local caught:Int
Try
	scene.Draw(0,0,80,60,Function()
		Throw "test callback"
	End Function)
Catch problem:String
	caught=problem="test callback"
End Try
Check(caught And VirtualResolutionWidth()=240,"Callback failure restores target")
Check(WindowToVirtual(wx,wy,vx,vy),"Restored window input")
Near(vx,40); Near(vy,30)
scene.ReleaseFrames()
pixelGame.ReleaseFrames()
SetRenderImage(Null)
parent.ReleaseFrames()
EndGraphics()
Print "Embedded viewport checks passed"

SuperStrict
Framework Max2D.SDL3GPUMax2D
Import BRL.StandardIO
Function Check(ok:Int,message:String)
	If Not ok Then Throw message
End Function
If AppArgs.Length>1 And AppArgs[1]="--vulkan" Then SetGraphicsDriver(SDLVulkanMax2DDriver(),0)
Try
	Local graphics:TGraphics=Graphics(80,60,0,0)
	Check(graphics<>Null,"Create graphics")
	Local context:TMax2DContext=TMax2DGraphics.Current().context
	Local pixels:TPixmap=CreatePixmap(2,2,PF_RGBA8888)
	pixels.ClearPixels($ffff0000)
	Local image:TImage=LoadImage(pixels,0)
	Local target:TRenderImage=CreateRenderImage(8,8,0)
	SetRenderImage(target)
	SetBlend(SOLIDBLEND)
	' Exceed the native queue's vertex limit; earlier draws must survive its flush.
	For Local i:Int=0 Until 45000
		DrawImage(image,0,0)
	Next
	SetColor(0,255,0)
	DrawRect(4,4,2,2)
	FlushMax2D()
	Local gpu:TSDLGPUMax2DContext=TSDLGPUMax2DContext(context)
	If SDLGPUMax2DDriverName()="vulkan" Then
		Check(gpu.SubmissionStats().submissionLimit=32,"Vulkan submission default")
		gpu.SetVulkanSubmissionLimit(5)
		' Interleave texture uploads with drawing without presenting or reading back.
		SetColor(255,255,255)
		For Local i:Int=0 Until 96
			pixels.ClearPixels($ff000040+i)
			Local stamp:TImage=LoadImage(pixels,0)
			DrawImage(stamp,6,6)
			FlushMax2D()
			stamp.ReleaseFrames()
		Next
		Local queue:TSDLGPUSubmissionStats=gpu.SubmissionStats()
		Check(queue.checkpoints>0 And queue.peakTracked=5 And queue.tracked<=5,"Upload queue exceeded limit")
		Check(ReadRenderImage(target).ReadPixel(6,6)=$ff00009f,"Texture order across checkpoints")
		Check(gpu.SubmissionStats().tracked=0,"Readback retires preceding submissions")
	Else
		Check(gpu.SubmissionStats().submissionLimit=0,"Unexpected Vulkan queue")
	End If
	Local oldFrame:TImageFrame=image.Frame()
	Local registered:Int=context.frames.Count()
	image.ReleaseFrames()
	GCCollect()
	FlushMax2D()
	Check(oldFrame.closed,"Deferred source release drained")
	Check(context.frames.Count()=registered-1,"Deferred release updates cached registry count")
	Local result:TPixmap=ReadRenderImage(target)
	Check(result.ReadPixel(0,0)=$ffff0000,"Queued source survives release and queue growth")
	Check(result.ReadPixel(4,4)=$ff00ff00,"Drawing after queue rollover preserves order")
	Check(image.Frame()<>oldFrame,"Released image can recreate its texture")
	SetRenderImage(Null)
	SetNativeResolution()
	SetColor(255,255,255)
	For Local pass:Int=0 Until 4
		DrawImage(target,0,0)
		FlushMax2D()
		GraphicsResize(80+pass*7,60+pass*5)
		PollSystem()
		Cls()
		DrawImage(target,0,0)
		Check((GrabPixmap(0,0,1,1).ReadPixel(0,0)&$ffffff)=$ff0000,"Resize preserves render-image contents")
		Flip(pass Mod 2)
	Next
	' Destroy a queued source target while another target remains selected.
	Local destination:TRenderImage=CreateRenderImage(8,8,0)
	SetRenderImage(destination)
	DrawImage(target,0,0)
	FlushMax2D()
	target.ReleaseFrames()
	FlushMax2D()
	Check(ReadRenderImage(destination).ReadPixel(4,4)=$ff00ff00,"Queued target sampling survives source release")
	SetRenderImage(Null)
	EndGraphics()
	Check(context.frames.IsEmpty(),"Closing drains frame ownership registry")
	Check(context.frames.Count()=0,"Closing clears cached registry count")
	Print "Max2D SDL GPU lifetime tests passed"
Catch error:Object
	Print "FAILED: "+error.ToString()
	EndWithCode(1)
End Try

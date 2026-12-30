Rem
bbdoc: An independent Max2D drawing destination embedded in a parent rectangle.
about: Each viewport owns reusable render images. Draw uses the current graphics context and restores its target, state and input mapping on exit. Placement is in parent virtual screen coordinates, independent of the parent's camera and object transforms.
End Rem
Type TMax2DViewport
	Private
	Field scene:TMax2DView = New TMax2DView
	Field fixedPixels:Int, active:Int, lastBuffer:Int
	Field owner:TMax2DContext
	Field output:TRenderImage, buffer:TRenderImage
	Field mapping:TMax2DInputMapping

	Method CheckIdle()
		If active Then
			Throw "Max2D: cannot reconfigure or re-enter a drawing viewport"
		End If
	End Method

	Method Configure(w:Float, h:Float, mode:Int, fixed:Int)
		CheckIdle()
		If Not (w > 0 And h > 0) Or IsInf(w) Or IsInf(h) Then
			Throw "Max2D: invalid viewport resolution"
		End If

		If mode <> VIRTUAL_STRETCH And mode <> VIRTUAL_LETTERBOX And mode <> VIRTUAL_INTEGER And mode <> VIRTUAL_NATIVE Then
			Throw "Max2D: invalid viewport presentation"
		End If

		If fixed And mode = VIRTUAL_NATIVE Then
			Throw "Max2D: native mode requires an output-sized buffer"
		End If

		If w = scene.width And h = scene.height And mode = scene.presentation And fixed = fixedPixels Then
			Return
		End If

		ReleaseFrames()
		scene.Reset(w, h)
		scene.presentation = mode
		fixedPixels = fixed
	End Method

	Method Target:TRenderImage(image:TRenderImage, w:Int, h:Int)
		If image And image.width = w And image.height = h Then
			Return image
		End If

		If image Then
			image.ReleaseFrames()
		End If

		Return TRenderImage.Create(w, h, 0)
	End Method

	Method ResetDrawing()
		SetCamera(Null)
		ResetCoordinates()
		SetOrigin(0, 0)
		SetHandle(0, 0)
		SetTransform()
		SetLineWidth(1)
		SetBlend(ALPHABLEND)
		SetAlpha(1)
		SetColor(255, 255, 255)
	End Method

	Method BeginTarget(g:TMax2DGraphics, image:TRenderImage, native:Int)
		g.SetRenderImage(image)
		g.context.view.fullClip = True
		If native Then
			g.SetVirtualResolution(image.width, image.height, VIRTUAL_NATIVE)
		Else
			g.SetVirtualResolution(scene.width, scene.height, scene.presentation)
		End If

		ResetDrawing()
		SetVirtualBarColor(scene.barRed, scene.barGreen, scene.barBlue)
		SetClsColor(0, 0, 0)
		Cls()
	End Method

	Internal
	Method Owns:Int(image:TRenderImage)
		Return image And (image = output Or image = buffer)
	End Method

	Method CurrentMapping:TMax2DInputMapping(g:TMax2DGraphics)
		' A scoped SetNativeResolution or SetViewport can change the active
		' pass without changing the scene snapshot used after presentation.
		If Not Owns(g.renderImage) Then
			Return mapping
		End If

		Local view:TMax2DView = g.context.view
		If g.renderImage = buffer Then
			If view.fullClip Then
				Return mapping
			End If

			Local clipped:TMax2DView = New TMax2DView
			clipped.Reset(scene.width, scene.height)
			clipped.presentation = scene.presentation
			clipped.fullClip = False
			clipped.x = view.x
			clipped.y = view.y
			clipped.w = view.w
			clipped.h = view.h
			view = clipped
		End If

		Return TMax2DInputMapping.Embedded(view, mapping.parent, mapping.left, mapping.top, ..
			mapping.pixelWidth / mapping.densityX, mapping.pixelHeight / mapping.densityY, mapping.pixelWidth, mapping.pixelHeight)
	End Method

	Public
	Rem
	bbdoc: Creates a viewport that initially uses one unit per output pixel.
	End Rem
	Method New()
		scene.presentation = VIRTUAL_NATIVE
	End Method

	Rem
	bbdoc: Renders virtual drawing units at the full resolution of the embedded rectangle.
	param: width Virtual width.
	param: height Virtual height.
	param: presentation VIRTUAL_STRETCH, VIRTUAL_LETTERBOX, VIRTUAL_INTEGER or VIRTUAL_NATIVE.
	End Rem
	Method SetVirtualResolution(width:Float, height:Float, presentation:Int = VIRTUAL_STRETCH)
		Configure(width, height, presentation, False)
	End Method

	Rem
	bbdoc: Matches the virtual size to the rectangle's output pixels on each draw.
	End Rem
	Method SetNativeResolution()
		Configure(1, 1, VIRTUAL_NATIVE, False)
	End Method

	Rem
	bbdoc: Rasterises into a fixed-size image before scaling with nearest-neighbour sampling.
	param: width Horizontal game pixels.
	param: height Vertical game pixels.
	param: presentation VIRTUAL_INTEGER, VIRTUAL_LETTERBOX or VIRTUAL_STRETCH.
	End Rem
	Method SetFramebufferResolution(width:Int, height:Int, presentation:Int = VIRTUAL_INTEGER)
		Configure(width, height, presentation, True)
	End Method

	Rem
	bbdoc: Sets the colour of unused presentation bars.
	param: rgb Colour in $RRGGBB format.
	End Rem
	Method SetBarColor(rgb:Int)
		scene.barRed = (rgb Shr 16) & 255
		scene.barGreen = (rgb Shr 8) & 255
		scene.barBlue = rgb & 255
	End Method

	Rem
	bbdoc: Returns the scene mapping for the latest draw, including during the native overlay pass.
	returns: A snapshot, or Null before drawing and after release or reconfiguration.
	End Rem
	Method InputMapping:TMax2DInputMapping()
		Return mapping
	End Method

	Rem
	bbdoc: Releases cached render images while retaining the configured resolution.
	End Rem
	Method ReleaseFrames()
		CheckIdle()
		If buffer Then
			buffer.ReleaseFrames()
		End If

		If output Then
			output.ReleaseFrames()
		End If

		output = Null
		buffer = Null
		owner = Null
		mapping = Null
	End Method

	Rem
	bbdoc: Paints the embedded scene, optionally draws an overlay in native pixels, and composites within the parent clip.
	param: x Left edge in parent virtual coordinates.
	param: y Top edge in parent virtual coordinates.
	param: width Width in parent virtual units.
	param: height Height in parent virtual units.
	param: paint Callback that draws the scene on the current Max2D canvas.
	param: nativeOverlay Optional callback in output pixels covering the full rectangle including bars.
	param: present Set False to update only the offscreen image without drawing into the parent.
	about: Draw clears the scene to black before invoking paint. Use Cls to choose a different background. Do not call Flip in either callback. CaptureWindowInput follows the active pass. Save InputMapping for picking after Draw returns.
	End Rem
	Method Draw(x:Float, y:Float, width:Float, height:Float, paint:Closure<()>, nativeOverlay:Closure<()>=Null, present:Int = True)
		CheckIdle()
		If width <= 0 Or height <= 0 Then
			mapping = Null
			Return
		End If

		Local g:TMax2DGraphics = TMax2DGraphics.Current()
		Local gpu:TMax2DContext = g.context
		If owner <> gpu Then
			ReleaseFrames()
			owner = gpu
		End If

		Local sx:Float = gpu.pixelScaleX, sy:Float = gpu.pixelScaleY
		Local left:Int = Floor(x * sx), top:Int = Floor(y * sy)
		Local pw:Int = Ceil((x + width) * sx) - left, ph:Int = Ceil((y + height) * sy) - top
		If pw <= 0 Or ph <= 0 Then
			mapping = Null
			Return
		End If

		x = left / sx
		y = top / sy
		width = pw / sx
		height = ph / sy
		If scene.presentation = VIRTUAL_NATIVE Then
			scene.Reset(pw, ph)
		End If

		Local parent:TMax2DInputMapping = CaptureWindowInput()
		mapping = TMax2DInputMapping.Embedded(scene, parent, x, y, width, height, pw, ph)
		Local previous:TMax2DViewport = g.embeddedViewport
		active = True
		PushMax2DState()
		Try
			g.embeddedViewport = Self
			If fixedPixels Then
				buffer = Target(buffer, Int(scene.width), Int(scene.height))
				BeginTarget(g, buffer, True)
			Else
				output = Target(output, pw, ph)
				BeginTarget(g, output, False)
			End If

			If paint Then
				paint()
			End If

			If nativeOverlay Then
				If fixedPixels Then
					' Upscale before rasterising native labels, never the other way round.
					output = Target(output, pw, ph)
					BeginTarget(g, output, False)
					SetBlend(SOLIDBLEND)
					DrawImageRect(buffer, 0, 0, scene.width, scene.height)
				End If

				g.SetRenderImage(output)
				g.context.view.fullClip = True
				g.SetVirtualResolution(pw, ph, VIRTUAL_NATIVE)
				ResetDrawing()
				nativeOverlay()
			End If
		Finally
			g.embeddedViewport = previous
			active = False
			PopMax2DState()
		End Try

		lastBuffer = fixedPixels And Not nativeOverlay
		If present Then
			Composite(x, y, width, height, sx, sy)
		Else
			gpu.FlushOffscreen()
		End If
	End Method

	Rem
	bbdoc: Composites the last completed viewport image without repeating the draw callbacks.
	param: x Left edge in parent coordinates.
	param: y Top edge in parent coordinates.
	param: width Current rectangle width.
	param: height Current rectangle height.
	returns: False when a changed destination or graphics context needs a new draw.
	End Rem
	Method PresentLast:Int(x:Float, y:Float, width:Float, height:Float)
		CheckIdle()
		Local gpu:TMax2DContext = TMax2DGraphics.Current().context
		If Not mapping Or gpu <> owner Then
			Return False
		End If

		Local sx:Float = gpu.pixelScaleX, sy:Float = gpu.pixelScaleY
		Local left:Int = Floor(x * sx), top:Int = Floor(y * sy)
		If left <> Floor(mapping.left * sx + 0.5) Or top <> Floor(mapping.top * sy + 0.5) Then
			Return False
		End If

		If Ceil((x + width) * sx) - left <> mapping.pixelWidth Or Ceil((y + height) * sy) - top <> mapping.pixelHeight Then
			Return False
		End If

		Composite(left / sx, top / sy, mapping.pixelWidth / sx, mapping.pixelHeight / sy, sx, sy)
		Return True
	End Method

	Private
	Method Composite(x:Float, y:Float, width:Float, height:Float, sx:Float, sy:Float)
		PushMax2DState()
		Try
			ResetDrawing()
			SetBlend(SOLIDBLEND)
			If lastBuffer Then
				' Skip the output-sized intermediate when there is no overlay.
				SetColor(scene.barRed, scene.barGreen, scene.barBlue)
				DrawRect(x, y, width, height)
				SetColor(255, 255, 255)
				DrawImageRect(buffer, x + mapping.offsetX / sx, y + mapping.offsetY / sy, mapping.viewWidth / sx, mapping.viewHeight / sy)
			Else
				DrawImageRect(output, x, y, width, height)
			End If
		Finally
			PopMax2DState()
		End Try
	End Method
End Type

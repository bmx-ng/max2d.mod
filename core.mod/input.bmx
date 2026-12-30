
Rem
bbdoc: A snapshot of the window-to-scene mapping, independent of subsequent drawing state changes.
about: Capture before switching to native overlays. Ordinary render images retain the window mapping. An embedded viewport scopes input to its own presentation.
End Rem
Type TMax2DInputMapping

	Rem
	bbdoc: Whether this result contains a usable mapping or source range.
	End Rem
	Field valid:Int

	Rem
	bbdoc: Width of the captured window input coordinate range.
	End Rem
	Field windowWidth:Int

	Rem
	bbdoc: Height of the captured window input coordinate range.
	End Rem
	Field windowHeight:Int

	Rem
	bbdoc: Destination width in native pixels.
	End Rem
	Field pixelWidth:Int

	Rem
	bbdoc: Destination height in native pixels.
	End Rem
	Field pixelHeight:Int

	Rem
	bbdoc: Horizontal scale factor.
	End Rem
	Field scaleX:Float

	Rem
	bbdoc: Vertical scale factor.
	End Rem
	Field scaleY:Float

	Rem
	bbdoc: Horizontal native-pixel offset of the captured scene.
	End Rem
	Field offsetX:Int

	Rem
	bbdoc: Vertical native-pixel offset of the captured scene.
	End Rem
	Field offsetY:Int

	Rem
	bbdoc: Captured displayed scene width in native pixels.
	End Rem
	Field viewWidth:Int

	Rem
	bbdoc: Captured displayed scene height in native pixels.
	End Rem
	Field viewHeight:Int

	Rem
	bbdoc: Horizontal start of the captured scene-relative pixel viewport.
	End Rem
	Field clipX:Int

	Rem
	bbdoc: Vertical start of the captured scene-relative pixel viewport.
	End Rem
	Field clipY:Int

	Rem
	bbdoc: Captured viewport width in native pixels.
	End Rem
	Field clipWidth:Int

	Rem
	bbdoc: Captured viewport height in native pixels.
	End Rem
	Field clipHeight:Int

	Rem
	bbdoc: Captures a virtual view and window/input dimensions for later coordinate conversion.
	param: Virtual dimensions, presentation and clipping settings.
	param: Width of the window's input coordinate range.
	param: Height of the window's input coordinate range.
	param: Width of the drawable surface in native pixels.
	param: Height of the drawable surface in native pixels.
	End Rem
	Function Create:TMax2DInputMapping(view:TMax2DView, windowWidth:Int, windowHeight:Int, pixelWidth:Int, pixelHeight:Int)
		Local result:TMax2DInputMapping = New TMax2DInputMapping
		result.windowWidth = windowWidth; result.windowHeight = windowHeight
		result.pixelWidth = pixelWidth; result.pixelHeight = pixelHeight
		If windowWidth <= 0 Or windowHeight <= 0 Or pixelWidth <= 0 Or pixelHeight <= 0 Then
			Return result
		End If

		If Not view Or view.width <= 0 Or view.height <= 0 Then
			Return result
		End If

		view.MapOutput(pixelWidth, pixelHeight, result.scaleX, result.scaleY, result.offsetX, result.offsetY, result.viewWidth, result.viewHeight)
		If result.scaleX <= 0 Or result.scaleY <= 0 Then
			Return result
		End If

		result.clipX = Floor(view.x * result.scaleX); result.clipY = Floor(view.y * result.scaleY)
		If view.w > 0 Then
			result.clipWidth = Ceil((view.x + view.w) * result.scaleX) - result.clipX
		End If

		If view.h > 0 Then
			result.clipHeight = Ceil((view.y + view.h) * result.scaleY) - result.clipY
		End If

		If view.fullClip Then
			result.clipX = 0; result.clipY = 0; result.clipWidth = result.viewWidth; result.clipHeight = result.viewHeight
		End If

		result.valid = True
		Return result
	End Function

	Rem
	bbdoc: Projects virtual scene coordinates to native output pixels, including presentation bars.
	param: x Virtual X.
	param: y Virtual Y.
	param: px Receives the horizontal pixel coordinate.
	param: py Receives the vertical pixel coordinate.
	End Rem
	Method VirtualToNative(x:Float, y:Float, px:Float Var, py:Float Var)
		px = offsetX + x * scaleX
		py = offsetY + y * scaleY
	End Method

	Internal
	Field parent:TMax2DInputMapping
	Field left:Float, top:Float
	Field densityX:Float = 1, densityY:Float = 1

	Public
	Rem
	bbdoc: Maps a view embedded inside another scene, retaining both coordinate systems.
	param: view Child presentation and virtual size.
	param: container Input snapshot for the enclosing scene.
	param: x Left edge in enclosing virtual units.
	param: y Top edge in enclosing virtual units.
	param: width Width in enclosing virtual units.
	param: height Height in enclosing virtual units.
	param: pixelsWide Child output width in native pixels.
	param: pixelsHigh Child output height in native pixels.
	returns: An independent input snapshot for the embedded view.
	End Rem
	Function Embedded:TMax2DInputMapping(view:TMax2DView, container:TMax2DInputMapping, x:Float, y:Float, width:Float, height:Float, pixelsWide:Int, pixelsHigh:Int)
		Local result:TMax2DInputMapping = Create(view, pixelsWide, pixelsHigh, pixelsWide, pixelsHigh)
		If Not container Or Not container.valid Or width <= 0 Or height <= 0 Then
			result.valid = False
			Return result
		End If

		result.parent = container
		result.left = x
		result.top = y
		result.densityX = pixelsWide / width
		result.densityY = pixelsHigh / height
		Return result
	End Function

	Rem
	bbdoc: Maps window input through all enclosing viewports. Outside positions remain unclamped.
	param: x Window X.
	param: y Window Y.
	param: virtualX Receives the virtual X.
	param: virtualY Receives the virtual Y.
	param: checkViewport Also test the clipping rectangles.
	returns: True for a point inside the scene and its ancestors.
	End Rem
	Method WindowToVirtual:Int(x:Float, y:Float, virtualX:Float Var, virtualY:Float Var, checkViewport:Int = False)
		Local inside:Int = True
		If parent Then
			inside = parent.WindowToVirtual(x, y, x, y, checkViewport)
		End If

		Return ParentToVirtual(x, y, virtualX, virtualY, checkViewport) And inside
	End Method

	Rem
	bbdoc: Converts a point already expressed in the enclosing virtual coordinate system.
	param: x Parent X, or window X for a root mapping.
	param: y Parent Y, or window Y for a root mapping.
	param: virtualX Receives the virtual X.
	param: virtualY Receives the virtual Y.
	param: checkViewport Also test the local clipping rectangle.
	returns: True inside the scene, excluding bars.
	End Rem
	Method ParentToVirtual:Int(x:Float, y:Float, virtualX:Float Var, virtualY:Float Var, checkViewport:Int = False)
		virtualX = 0; virtualY = 0
		If Not valid Then
			Return False
		End If

		If parent Then
			x = (x - left) * densityX
			y = (y - top) * densityY
		End If

		Local px:Float = x * pixelWidth / windowWidth - offsetX, py:Float = y * pixelHeight / windowHeight - offsetY
		virtualX = px / scaleX; virtualY = py / scaleY
		If x < 0 Or y < 0 Or x >= windowWidth Or y >= windowHeight Then
			Return False
		End If

		If px < 0 Or py < 0 Or px >= viewWidth Or py >= viewHeight Then
			Return False
		End If

		If checkViewport Then
			If px < clipX Or py < clipY Or px >= clipX + clipWidth Or py >= clipY + clipHeight Then
				Return False
			End If
		End If

		Return True
	End Method

	Rem
	bbdoc: Converts a virtual point to window coordinates. Returns False only if this mapping is invalid.
	param: Horizontal virtual screen coordinate.
	param: Vertical virtual screen coordinate.
	param: Receives horizontal window input coordinate.
	param: Receives vertical window input coordinate.
	End Rem
	Method VirtualToWindow:Int(x:Float, y:Float, windowX:Float Var, windowY:Float Var)
		windowX = 0; windowY = 0
		If Not valid Then
			Return False
		End If

		windowX = (offsetX + x * scaleX) * windowWidth / pixelWidth
		windowY = (offsetY + y * scaleY) * windowHeight / pixelHeight
		If parent Then
			Return parent.VirtualToWindow(left + windowX / densityX, top + windowY / densityY, windowX, windowY)
		End If

		Return True
	End Method

	Rem
	bbdoc: Converts a window-space movement vector into virtual units.
	param: Horizontal displacement.
	param: Vertical displacement.
	param: Receives horizontal displacement in virtual units.
	param: Receives vertical displacement in virtual units.
	End Rem
	Method WindowDeltaToVirtual:Int(dx:Float, dy:Float, virtualDX:Float Var, virtualDY:Float Var)
		If parent Then
			parent.WindowDeltaToVirtual(dx, dy, dx, dy)
		End If

		Return ParentDeltaToVirtual(dx, dy, virtualDX, virtualDY)
	End Method

	Rem
	bbdoc: Converts displacement from the parent coordinate system without applying position offsets.
	param: dx Parent horizontal movement.
	param: dy Parent vertical movement.
	param: virtualDX Receives horizontal movement.
	param: virtualDY Receives vertical movement.
	returns: True for a valid mapping.
	End Rem
	Method ParentDeltaToVirtual:Int(dx:Float, dy:Float, virtualDX:Float Var, virtualDY:Float Var)
		virtualDX = 0; virtualDY = 0
		If Not valid Then
			Return False
		End If

		virtualDX = dx * densityX * pixelWidth / windowWidth / scaleX
		virtualDY = dy * densityY * pixelHeight / windowHeight / scaleY
		Return True
	End Method

End Type

Rem
bbdoc: An affine transform captured for a particular draw position and handle.
about: Local coordinates are before handle subtraction. Inversion handles rotation, scale, reflection and shear; collapsed transforms return False.
End Rem
Type TMax2DDrawTransform

	Rem
	bbdoc: Affine coefficient mapping input x to output x.
	End Rem
	Field xx:Double

	Rem
	bbdoc: Affine coefficient mapping input y to output x.
	End Rem
	Field xy:Double

	Rem
	bbdoc: Affine coefficient mapping input x to output y.
	End Rem
	Field yx:Double

	Rem
	bbdoc: Affine coefficient mapping input y to output y.
	End Rem
	Field yy:Double

	Rem
	bbdoc: Horizontal affine translation.
	End Rem
	Field tx:Double

	Rem
	bbdoc: Vertical affine translation.
	End Rem
	Field ty:Double

	Rem
	bbdoc: Captures the complete affine transform for a draw position and local handle.
	param: Drawing state to inspect or apply.
	param: Horizontal position at which the object will be drawn.
	param: Vertical position at which the object will be drawn.
	param: Horizontal handle offset in local coordinates.
	param: Vertical handle offset in local coordinates.
	End Rem
	Function Create:TMax2DDrawTransform(state:TMax2DState, drawX:Float, drawY:Float, handleX:Float, handleY:Float)
		Local result:TMax2DDrawTransform = New TMax2DDrawTransform
		result.xx = state.ix; result.xy = state.iy; result.yx = state.jx; result.yy = state.jy
		result.tx = drawX + Double(state.originX) - handleX * result.xx - handleY * result.xy
		result.ty = drawY + Double(state.originY) - handleX * result.yx - handleY * result.yy
		Local xx:Double = result.xx, xy:Double = result.xy, yx:Double = result.yx, yy:Double = result.yy, tx:Double = result.tx, ty:Double = result.ty
		result.xx = state.coordXX * xx + state.coordXY * yx; result.xy = state.coordXX * xy + state.coordXY * yy
		result.yx = state.coordYX * xx + state.coordYY * yx; result.yy = state.coordYX * xy + state.coordYY * yy
		result.tx = state.coordXX * tx + state.coordXY * ty + state.coordTX
		result.ty = state.coordYX * tx + state.coordYY * ty + state.coordTY
		xx = result.xx;xy = result.xy;yx = result.yx;yy = result.yy;tx = result.tx;ty = result.ty
		result.xx = state.cameraXX * xx + state.cameraXY * yx; result.xy = state.cameraXX * xy + state.cameraXY * yy
		result.yx = state.cameraYX * xx + state.cameraYY * yx; result.yy = state.cameraYX * xy + state.cameraYY * yy
		result.tx = state.cameraXX * tx + state.cameraXY * ty + state.cameraTX
		result.ty = state.cameraYX * tx + state.cameraYY * ty + state.cameraTY
		Return result
	End Function

	Rem
	bbdoc: Transforms local drawing coordinates into virtual screen coordinates.
	param: Horizontal coordinate.
	param: Vertical coordinate.
	param: Receives horizontal virtual coordinate.
	param: Receives vertical virtual coordinate.
	End Rem
	Method LocalToVirtual(x:Float, y:Float, virtualX:Float Var, virtualY:Float Var)
		virtualX = Float(x * xx + y * xy + tx); virtualY = Float(x * yx + y * yy + ty)
	End Method

	Rem
	bbdoc: Inverts the captured drawing transform, returning False for a collapsed transform.
	param: Horizontal coordinate.
	param: Vertical coordinate.
	param: Receives horizontal local drawing coordinate.
	param: Receives vertical local drawing coordinate.
	End Rem
	Method VirtualToLocal:Int(x:Float, y:Float, localX:Float Var, localY:Float Var)
		localX = 0; localY = 0
		Local determinant:Double = xx * yy - xy * yx
		If determinant = 0 Then
			Return False
		End If

		Local px:Double = Double(x) - tx, py:Double = Double(y) - ty
		localX = Float((px * yy - py * xy) / determinant)
		localY = Float((py * xx - px * yx) / determinant)
		Return True
	End Method

End Type

Rem
bbdoc: Polling context for hosts that already convert the pointer into virtual scene units.
about: Use SetScenePointer before activating this context. GetVirtualMouse and GetWorldMouse
then use the supplied scene point without applying the window transform again.
End Rem
Type TMax2DSceneInput Extends TPolledInputContext
	Internal
	Field sceneX:Float, sceneY:Float, insideScene:Int
	Public
	Rem
	bbdoc: Updates both the integer polling position and the precise Max2D scene position.
	param: x Horizontal scene position.
	param: y Vertical scene position.
	param: inside True when the pointer lies inside the displayed scene.
	End Rem
	Method SetScenePointer(x:Float, y:Float, inside:Int)
		sceneX = x
		sceneY = y
		insideScene = inside
		SetPointer(x, y)
	End Method
End Type

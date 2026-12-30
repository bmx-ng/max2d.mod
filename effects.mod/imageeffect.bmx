Rem
bbdoc: Reusable description of an image sampling or colour effect.
about: Pass an effect explicitly to DrawImageEffect; no ambient effect is selected. Descriptions can be created before Graphics and reused across contexts, but render images bound by shader effects still belong to their creating context. Native shader resources are cached by the current graphics context and released when that context closes. Drawing-state scopes do not roll back edits to description objects.
End Rem
Type TMax2DImageEffect Abstract
End Type

Rem
bbdoc: Adjustable saturation applied to straight RGB after image sampling and drawing tint.
about: Zero produces grayscale, one preserves colour, and larger values increase saturation. Luminance uses weights 0.2126, 0.7152 and 0.0722 on the sampled colour components, without an implicit colour-space conversion. Alpha is preserved.
End Rem
Type TMax2DSaturationEffect Extends TMax2DImageEffect

	Private

	Field amount:Float = 1

	Public

	Rem
	bbdoc: Changes saturation for subsequent effect draws.
	param: Finite, nonnegative saturation value.
	about: Previously queued draws retain the value they used. This updates a reusable description and allocates no graphics resource.
	End Rem
	Method SetAmount(value:Float)
		If value < 0 Or IsNan(value) Or IsInf(value) Then
			Throw "Max2D Effects: saturation must be finite and nonnegative"
		End If

		amount = value
	End Method

	Rem
	bbdoc: Returns the selected saturation value.
	returns: The selected saturation value.
	End Rem
	Method GetAmount:Float()
		Return amount
	End Method

End Type

Rem
bbdoc: Creates a reusable saturation effect without allocating graphics resources.
param: Finite, nonnegative saturation; zero is grayscale and one preserves colour.
returns: A new #TMax2DSaturationEffect instance configured with the supplied settings.
End Rem
Function CreateSaturationEffect:TMax2DSaturationEffect(amount:Float = 1)
	Local effect:TMax2DSaturationEffect = New TMax2DSaturationEffect
	effect.SetAmount(amount)
	Return effect
End Function

Rem
bbdoc: Replaces image RGB with a selected colour while preserving sampled alpha.
about: Drawing tint multiplies the selected colour and drawing alpha multiplies the source alpha. Works with ordinary and render images. Useful for silhouettes, shadows and coloured glows in explicit layer chains.
End Rem
Type TMax2DColorizeEffect Extends TMax2DImageEffect

	Private
	Field red:Int = 255
	Field green:Int = 255
	Field blue:Int = 255

	Public

	Rem
	bbdoc: Sets silhouette RGB components, each from zero to 255.
	param: Red component in the inclusive range 0..255.
	param: Green component in the inclusive range 0..255.
	param: Blue component in the inclusive range 0..255.
	about: Invalid components leave the previous colour unchanged. Previously submitted draws retain their colour.
	End Rem
	Method SetColor(r:Int, g:Int, b:Int)
		If r < 0 Or r > 255 Or g < 0 Or g > 255 Or b < 0 Or b > 255 Then
			Throw "Max2D Effects: colour components must be between zero and 255"
		End If

		red = r
		green = g
		blue = b
	End Method

	Rem
	bbdoc: Returns the selected silhouette RGB components.
	param: Receives red component in the inclusive range 0..255.
	param: Receives green component in the inclusive range 0..255.
	param: Receives blue component in the inclusive range 0..255.
	End Rem
	Method GetColor(r:Int Var, g:Int Var, b:Int Var)
		r = red
		g = green
		b = blue
	End Method

End Type

Rem
bbdoc: Creates a reusable silhouette colour description without graphics resources.
param: Red component in the inclusive range 0..255.
param: Green component in the inclusive range 0..255.
param: Blue component in the inclusive range 0..255.
returns: A new #TMax2DColorizeEffect instance configured with the supplied settings.
about: Components range from zero to 255. The default is white.
End Rem
Function CreateColorizeEffect:TMax2DColorizeEffect(red:Int = 255, green:Int = 255, blue:Int = 255)
	Local effect:TMax2DColorizeEffect = New TMax2DColorizeEffect
	effect.SetColor(red, green, blue)
	Return effect
End Function

Rem
bbdoc: One axis of a nine-tap blur that filters premultiplied colour and alpha together.
about: Requires a premultiplied render-image source. Draw horizontal and vertical effects into separate caller-owned render images for a two-dimensional blur. Radius is in source-image pixels, from zero to four. Pad the group with transparent pixels to retain the blur outside its content bounds. Each draw uses one pass; no scratch image is allocated automatically.
End Rem
Type TMax2DBlurEffect Extends TMax2DImageEffect

	Private
	Field radius:Float = 4
	Field horizontal:Int = True

	Public

	Rem
	bbdoc: Sets the source-pixel sampling radius from zero to four.
	param: Sampling radius from zero to four source pixels.
	about: Four uses the full binomial kernel; smaller radii scale its sample spacing. Zero preserves the source. Values must be finite.
	End Rem
	Method SetRadius(value:Float)
		If value < 0 Or value > 4 Or IsNan(value) Or IsInf(value) Then
			Throw "Max2D Effects: blur radius must be finite and between zero and four"
		End If

		radius = value
	End Method

	Rem
	bbdoc: Returns the source-pixel sampling radius.
	returns: The source-pixel sampling radius.
	End Rem
	Method GetRadius:Float()
		Return radius
	End Method

	Rem
	bbdoc: Selects horizontal sampling when True, or vertical sampling when False.
	param: True for horizontal sampling, False for vertical sampling.
	End Rem
	Method SetHorizontal(value:Int)
		horizontal = value <> 0
	End Method

	Rem
	bbdoc: Returns True for horizontal sampling.
	returns: True for horizontal sampling.
	End Rem
	Method IsHorizontal:Int()
		Return horizontal
	End Method

End Type

Rem
bbdoc: Creates a reusable single-axis blur description without graphics resources.
param: Source-pixel sampling radius, from zero to four.
param: True for horizontal sampling, False for vertical sampling.
returns: A new #TMax2DBlurEffect instance configured with the supplied settings.
End Rem
Function CreateBlurEffect:TMax2DBlurEffect(radius:Float = 4, horizontal:Int = True)
	Local effect:TMax2DBlurEffect = New TMax2DBlurEffect
	effect.SetRadius(radius)
	effect.SetHorizontal(horizontal)
	Return effect
End Function

Rem
bbdoc: Produces an outer outline from a render image's alpha using a circular pixel neighbourhood.
about: The output is a white mask with alpha equal to the maximum nearby alpha minus the centre alpha. Drawing tint colours the mask and drawing alpha scales it. The source colour is ignored. Radius is an integer from zero to four source pixels; zero produces a transparent mask. Requires a render-image source. Pad content by at least the radius to keep its outline inside the image bounds. This is a discrete circular stencil, not a distance-field stroke.
End Rem
Type TMax2DOutlineEffect Extends TMax2DImageEffect

	Private
	Field radius:Int = 1

	Public

	Rem
	bbdoc: Sets the outline radius from zero to four source pixels.
	param: Sampling radius from zero to four source pixels; integral values only.
	about: Previously submitted draws retain their radius. Fractional radii are not supported.
	End Rem
	Method SetRadius(value:Int)
		If value < 0 Or value > 4 Then
			Throw "Max2D Effects: outline radius must be between zero and four"
		End If

		radius = value
	End Method

	Rem
	bbdoc: Returns the outline radius in source pixels.
	returns: The outline radius in source pixels.
	End Rem
	Method GetRadius:Int()
		Return radius
	End Method
End Type

Rem
bbdoc: Creates a reusable alpha-outline effect without graphics resources.
param: Integer radius from zero to four source pixels.
returns: A new #TMax2DOutlineEffect instance configured with the supplied settings.
End Rem
Function CreateOutlineEffect:TMax2DOutlineEffect(radius:Int = 1)
	Local effect:TMax2DOutlineEffect = New TMax2DOutlineEffect
	effect.SetRadius(radius)
	Return effect
End Function

Rem
bbdoc: Extracts colour above a luminance threshold for bloom composition.
about: After drawing tint, straight RGB luminance uses weights 0.2126, 0.7152 and 0.0722 with no implicit colour-space conversion. RGB is preserved and alpha is multiplied by max(luminance-threshold,0)/luminance, or zero at zero luminance. This retains colour while weighting its premultiplied energy once. Works with ordinary and render images. Blur the extracted layer and add it over the original with LIGHTBLEND.
End Rem
Type TMax2DBrightPassEffect Extends TMax2DImageEffect

	Private
	Field threshold:Float = 0.6

	Public
	Rem
	bbdoc: Sets the finite, nonnegative luminance threshold for subsequent draws.
	param: Finite nonnegative luminance threshold in source colour units.
	about: Zero retains positive-luminance pixels; one removes normalized RGB highlights at or below white. Larger thresholds can be used with floating-point inputs. Previously submitted draws retain their threshold.
	End Rem
	Method SetThreshold(value:Float)
		If value < 0 Or IsNan(value) Or IsInf(value) Then
			Throw "Max2D Effects: bright-pass threshold must be finite and nonnegative"
		End If

		threshold = value
	End Method

	Rem
	bbdoc: Returns the selected luminance threshold.
	returns: The selected luminance threshold.
	End Rem
	Method GetThreshold:Float()
		Return threshold
	End Method
End Type

Rem
bbdoc: Creates a reusable brightness-extraction effect without graphics resources.
param: Finite, nonnegative luminance threshold; defaults to 0.6.
returns: A new #TMax2DBrightPassEffect instance configured with the supplied settings.
End Rem
Function CreateBrightPassEffect:TMax2DBrightPassEffect(threshold:Float = 0.6)
	Local effect:TMax2DBrightPassEffect = New TMax2DBrightPassEffect
	effect.SetThreshold(threshold)
	Return effect
End Function

Rem
bbdoc: Maps nonnegative HDR colour into display range with exposure, per-channel Reinhard mapping and a power curve.
about: After drawing tint, each straight RGB channel is mapped as 1-1/(1+max(channel,0)*exposure), then raised to 1/gamma. Alpha is preserved. Gamma one leaves the mapped values linear; other values apply a simple power curve, not full colour management. Works with ordinary and render images, including floating-point sources.
End Rem
Type TMax2DToneMapEffect Extends TMax2DImageEffect

	Private
	Field exposure:Float = 1
	Field gamma:Float = 1

	Public
	Rem
	bbdoc: Sets a finite, nonnegative exposure multiplier; zero produces black.
	param: Finite nonnegative exposure multiplier; zero produces black.
	End Rem
	Method SetExposure(value:Float)
		If value < 0 Or IsNan(value) Or IsInf(value) Then
			Throw "Max2D Effects: exposure must be finite and nonnegative"
		End If

		exposure = value
	End Method

	Rem
	bbdoc: Returns the exposure multiplier.
	returns: The exposure multiplier.
	End Rem
	Method GetExposure:Float()
		Return exposure
	End Method

	Rem
	bbdoc: Sets the power-curve gamma from 0.1 to 10; one leaves mapped RGB linear.
	param: Power-curve gamma from 0.1 to 10.
	End Rem
	Method SetGamma(value:Float)
		If value < 0.1 Or value > 10 Or IsNan(value) Or IsInf(value) Then
			Throw "Max2D Effects: gamma must be finite and between 0.1 and 10"
		End If

		gamma = value
	End Method

	Rem
	bbdoc: Returns the selected gamma.
	returns: The selected gamma.
	End Rem
	Method GetGamma:Float()
		Return gamma
	End Method
End Type

Rem
bbdoc: Creates a reusable tone-mapping effect without graphics resources.
param: Finite, nonnegative exposure multiplier; defaults to one.
param: Power-curve gamma from 0.1 to 10; defaults to one.
returns: A new #TMax2DToneMapEffect instance configured with the supplied settings.
End Rem
Function CreateToneMapEffect:TMax2DToneMapEffect(exposure:Float = 1, gamma:Float = 1)
	Local effect:TMax2DToneMapEffect = New TMax2DToneMapEffect
	effect.SetExposure(exposure)
	effect.SetGamma(gamma)
	Return effect
End Function

Rem
bbdoc: Import-based extension contract for explicit image effects.
about: Backend modules register a provider once. Providers must preserve drawing state, capture parameters for queued draws and release native resources with their context. No provider is invoked for ordinary DrawImage calls.
End Rem
Type TMax2DImageEffectBackend Abstract

	Rem
	bbdoc: Reports whether this provider handles a context and effect description.
	param: Active graphics context.
	param: Requested effect description.
	returns: True if this provider handles a context and effect description, False otherwise.
	End Rem
	Method Handles:Int(context:TMax2DContext, effect:TMax2DImageEffect) Abstract

	Rem
	bbdoc: Checks support for the current target, blend mode and submission path.
	param: Active drawing canvas.
	param: Requested effect description.
	returns: True when the requested operation is supported by the current provider and state, False otherwise.
	End Rem
	Method Supports:Int(canvas:TMax2DGraphics, effect:TMax2DImageEffect) Abstract

	Rem
	bbdoc: Draws an image with an effect while preserving canvas drawing state.
	param: Active drawing canvas.
	param: Source image.
	param: Requested effect description.
	param: Horizontal drawing position.
	param: Vertical drawing position.
	param: Zero-based image frame.
	End Rem
	Method Draw(canvas:TMax2DGraphics, image:TImage, effect:TMax2DImageEffect, x:Float, y:Float, frame:Int) Abstract

	Rem
	bbdoc: Draws repeated images at interleaved x,y positions.
	param: Current Max2D drawing canvas, including target and drawing state.
	param: Borrowed image; its lifetime remains application-owned.
	param: Required reusable image-effect description.
	param: Interleaved X,Y drawing positions in submission order; the array must have even length.
	param: Zero-based frame index in the supplied image.
	about: Providers may override this to coalesce compatible sprites. The default preserves ordering by invoking Draw for each position. The caller has validated an even, nonempty positions array.
	End Rem
	Method DrawBatch(canvas:TMax2DGraphics, image:TImage, effect:TMax2DImageEffect, positions:Float[], frame:Int)
		For Local i:Int = 0 Until positions.Length Step 2
			Draw(canvas, image, effect, positions[i], positions[i + 1], frame)
		Next
	End Method

End Type

Private

Global imageEffectBackends:TList = New TList

Function ImageEffectBackend:TMax2DImageEffectBackend(canvas:TMax2DGraphics, effect:TMax2DImageEffect)
	Local link:TLink = imageEffectBackends.FirstLink()
	While link
		Local backend:TMax2DImageEffectBackend = TMax2DImageEffectBackend(link.Value())
		' Advance before invoking the provider, matching list enumeration order.
		link = link.NextLink()
		If backend.Handles(canvas.context, effect) Then
			Return backend
		End If
	Wend

	Return Null
End Function

Public

Rem
bbdoc: Registers an optional image-effect backend provider.
param: Provider instance retained for the lifetime of the application.
about: Intended for backend module initialization on the rendering thread.
End Rem
Function RegisterMax2DImageEffectBackend(backend:TMax2DImageEffectBackend)
	If Not backend Then
		Throw "Max2D Effects: backend is null"
	End If

	imageEffectBackends.AddLast(backend)
End Function

Rem
bbdoc: Checks an effect against the active backend, target, blend and submission path.
param: Effect description to check.
returns: True when the requested operation is supported by the current provider and state, False otherwise.
about: Call after Graphics. Returns False if no provider is imported. This checks the effect and drawing state, not a source image, secondary texture binding or buffer layout; drawing still validates those inputs. A successful query may compile and cache a shader and pipeline; warm it before timing. Query again after changing context, target format, blend mode or compact-sprite mode.
End Rem
Function Max2DSupportsImageEffect:Int(effect:TMax2DImageEffect)
	If Not effect Then
		Return False
	End If

	Local canvas:TMax2DGraphics = TMax2DGraphics.Current()
	Local backend:TMax2DImageEffectBackend = ImageEffectBackend(canvas, effect)
	If Not backend Then
		Return False
	End If

	Return backend.Supports(canvas, effect)
End Function

Rem
bbdoc: Draws one image through a reusable effect, using the normal image handle, transform, camera, tint and blend.
param: Source image; sampling the current render target is forbidden.
param: Reusable effect description.
param: Horizontal drawing position.
param: Vertical drawing position.
param: Zero-based image frame.
about: Each call ends the previous batch and submits one effect image. It needs no intermediate image or readback. Parameters are captured for that draw; later edits do not change queued work. Use an explicit render-image layer to process a whole group in one call. No ambient effect remains selected afterwards. Unsupported effects throw before drawing.
End Rem
Function DrawImageEffect(image:TImage, effect:TMax2DImageEffect, x:Float, y:Float, frame:Int = 0)
	If Not image Or Not effect Then
		Throw "Max2D Effects: image and effect are required"
	End If

	Local canvas:TMax2DGraphics = TMax2DGraphics.Current()
	If image = canvas.renderImage Then
		Throw "Max2D Effects: an effect cannot sample the current target"
	End If

	Local backend:TMax2DImageEffectBackend = ImageEffectBackend(canvas, effect)
	If Not backend Then
		Throw "Max2D Effects: no backend supports this image effect"
	End If

	If Not backend.Supports(canvas, effect) Then
		Throw "Max2D Effects: image effect unsupported for this drawing state"
	End If

	backend.Draw(canvas, image, effect, x, y, frame)
End Function

Rem
bbdoc: Draws repeated copies of one image through an effect at interleaved x,y positions.
param: Source image; sampling the current render target is forbidden.
param: Reusable effect description.
param: Reusable array containing x,y pairs in drawing order; no array copy is made.
param: Zero-based image frame shared by all copies.
about: Uses the normal image handle and current drawing state. The SDL GPU, OpenGL, native D3D9 and native D3D11 providers capture parameters once and batch copies up to the existing sprite-buffer capacity. It ends the preceding batch and flushes before returning, leaving no ambient effect. Empty positions are a no-op; an odd length throws before drawing. Allocate and update the positions array outside the draw call to avoid per-frame allocation. Providers without batch acceleration may submit each copy separately.
End Rem
Function DrawImageEffectBatch(image:TImage, effect:TMax2DImageEffect, positions:Float[], frame:Int = 0)
	If Not image Or Not effect Then
		Throw "Max2D Effects: image and effect are required"
	End If

	If positions.Length Mod 2 Then
		Throw "Max2D Effects: positions must contain x,y pairs"
	End If

	If Not positions.Length Then
		Return
	End If

	Local canvas:TMax2DGraphics = TMax2DGraphics.Current()
	If image = canvas.renderImage Then
		Throw "Max2D Effects: an effect cannot sample the current target"
	End If

	Local backend:TMax2DImageEffectBackend = ImageEffectBackend(canvas, effect)
	If Not backend Then
		Throw "Max2D Effects: no backend supports this image effect"
	End If

	If Not backend.Supports(canvas, effect) Then
		Throw "Max2D Effects: image effect unsupported for this drawing state"
	End If

	backend.DrawBatch(canvas, image, effect, positions, frame)
End Function

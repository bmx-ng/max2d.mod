' A padded atlas region belongs to the shared source, so edits through any
' subview (or the page itself) can refresh its border before the next upload.

Private
Type TImageSamplingFrame
	Field image:TImage
	Field source:TImageSource
	Field version:Long
	Field x:Int, y:Int, tx:Int, ty:Int, tw:Int, th:Int
End Type

Public

Rem
bbdoc: An atlas rectangle with extruded padding maintained by its shared image source.
End Rem
Type TImageRegion

	Rem
	bbdoc: Left edge of the content region on the atlas page, excluding padding.
	End Rem
	Field x:Int

	Rem
	bbdoc: Top edge of the content region on the atlas page, excluding padding.
	End Rem
	Field y:Int

	Rem
	bbdoc: Logical width of this object or region.
	End Rem
	Field width:Int

	Rem
	bbdoc: Logical height of this object or region.
	End Rem
	Field height:Int

	Rem
	bbdoc: Number of extruded border pixels surrounding each atlas region.
	End Rem
	Field padding:Int

	Rem
	bbdoc: Copies edge pixels into the padding around this atlas region.
	param: Source pixel data.
	End Rem
	Method Extrude(pixmap:TPixmap)
		For Local py:Int = y - padding Until y + height + padding
			Local cy:Int = Min(y + height - 1, Max(y, py))
			For Local border:Int = 1 To padding
				pixmap.WritePixel(x - border, py, pixmap.ReadPixel(x, cy))
				pixmap.WritePixel(x + width - 1 + border, py, pixmap.ReadPixel(x + width - 1, cy))
			Next
		Next

		For Local px:Int = x Until x + width
			For Local border:Int = 1 To padding
				pixmap.WritePixel(px, y - border, pixmap.ReadPixel(px, y))
				pixmap.WritePixel(px, y + height - 1 + border, pixmap.ReadPixel(px, y + height - 1))
			Next
		Next
	End Method

End Type

Rem
bbdoc: Placement of stored pixels within an image's original logical dimensions.
End Rem
Type TImageTrim

	Rem
	bbdoc: Stored-pixel left offset within the original logical image.
	End Rem
	Field x:Int

	Rem
	bbdoc: Stored-pixel top offset within the original logical image.
	End Rem
	Field y:Int

	Rem
	bbdoc: Stored-pixel width; zero denotes a fully transparent frame.
	End Rem
	Field width:Int

	Rem
	bbdoc: Stored-pixel height; zero denotes a fully transparent frame.
	End Rem
	Field height:Int
End Type

Rem
bbdoc: Shared CPU image storage and the native frames created from it.
End Rem
Type TImageSource
	Field geometryIdentity:TTextGeometryIdentity

	Rem
	bbdoc: CPU pixel storage shared by this image source or atlas entry.
	End Rem
	Field pixmap:TPixmap

	Rem
	bbdoc: Owned texture data retained for uploads and context recreation.
	End Rem
	Field textureData:TTextureData

	Rem
	bbdoc: Width of shared source storage in pixels.
	End Rem
	Field width:Int

	Rem
	bbdoc: Height of shared source storage in pixels.
	End Rem
	Field height:Int

	Rem
	bbdoc: Image creation and sampling flags.
	End Rem
	Field flags:Int

	Rem
	bbdoc: Whether the source represents a render image instead of CPU image pixels.
	End Rem
	Field renderTarget:Int

	Rem
	bbdoc: Requested render-target pixel format.
	End Rem
	Field targetFormat:Int = PF_RGBA8888

	Rem
	bbdoc: Context to which a render image is bound after native allocation.
	End Rem
	Field targetOwner:TMax2DContext

	Rem
	bbdoc: Revision used to track cached or uploaded source data.
	End Rem
	Field version:Long = 1

	Rem
	bbdoc: Left edge of the pending pixel upload rectangle.
	End Rem
	Field dirtyX:Int

	Rem
	bbdoc: Top edge of the pending pixel upload rectangle.
	End Rem
	Field dirtyY:Int

	Rem
	bbdoc: Width of the pending pixel upload rectangle; zero means no pending region.
	End Rem
	Field dirtyW:Int

	Rem
	bbdoc: Height of the pending pixel upload rectangle; zero means no pending region.
	End Rem
	Field dirtyH:Int

	Rem
	bbdoc: Image view currently holding a lock on this shared source.
	End Rem
	Field lockImage:TImage

	Rem
	bbdoc: Frame index of the active image lock.
	End Rem
	Field lockIndex:Int

	Rem
	bbdoc: Pixmap exposed by the current CPU image lock.
	End Rem
	Field lockPixels:TPixmap

	Rem
	bbdoc: Whether a CPU image lock is active.
	End Rem
	Field locked:Int

	Rem
	bbdoc: Whether the active lock allows pixel edits.
	End Rem
	Field writing:Int

	Rem
	bbdoc: Native frames associated with this owner.
	End Rem
	Field frames:TList = New TList

	Rem
	bbdoc: Padded atlas regions whose borders must be refreshed after pixel edits.
	End Rem
	Field regions:TList = New TList

	Rem
	bbdoc: Cached CPU collision mask for the current source revision.
	End Rem
	Field collisionMask:TCollisionMask

	' Existing CPU algorithms can read byte-addressable texture storage through a borrowed view.

	Rem
	bbdoc: Returns borrowed CPU pixels when the image storage supports a pixmap view.
	End Rem
	Method ReadPixels:TPixmap()
		If pixmap Then
			Return pixmap
		End If

		If Not textureData Then
			Throw "Max2D: image has no CPU pixels"
		End If

		If textureData.Format() <> PF_RGBA8888 And textureData.Format() <> PF_A8 Then
			Throw "Max2D: this texture storage has no pixmap view"
		End If

		Local level:TTextureLevel = textureData.Level()
		Local pixels:TPixmap = CreateStaticPixmap(level.Data(), level.Width(), level.Height(), level.Pitch(), level.Format())
		pixels._source = textureData
		Return pixels
	End Method

	Rem
	bbdoc: Marks a changed pixel rectangle and refreshes affected atlas padding.
	param: Horizontal coordinate.
	param: Vertical coordinate.
	param: Width of the pixel rectangle.
	param: Height of the pixel rectangle.
	End Rem
	Method Changed(x:Int, y:Int, w:Int, h:Int)
		Local left:Int = x, top:Int = y, right:Int = x + w, bottom:Int = y + h
		For Local region:TImageRegion = EachIn regions
			Local rx:Int = region.x - region.padding, ry:Int = region.y - region.padding
			Local rw:Int = region.width + region.padding * 2, rh:Int = region.height + region.padding * 2
			If x < rx + rw And x + w > rx And y < ry + rh And y + h > ry Then
				region.Extrude(pixmap)
				left = Min(left, rx); top = Min(top, ry); right = Max(right, rx + rw); bottom = Max(bottom, ry + rh)
			End If
		Next

		version :+ 1
		dirtyX = left; dirtyY = top; dirtyW = right - left; dirtyH = bottom - top
		' Each context can lag by a different number of edits. Accumulate its
		' pending bounds until that frame uploads; new frames still upload fully.
		For Local frame:TImageFrame = EachIn frames
			If frame.closed Or frame.releasePending Then
				Continue
			End If

			If frame.dirtyW > 0 And frame.dirtyH > 0 Then
				Local r:Int = Max(frame.dirtyX + frame.dirtyW, right)
				Local b:Int = Max(frame.dirtyY + frame.dirtyH, bottom)
				frame.dirtyX = Min(frame.dirtyX, left); frame.dirtyY = Min(frame.dirtyY, top)
				frame.dirtyW = r - frame.dirtyX; frame.dirtyH = b - frame.dirtyY
			Else
				frame.dirtyX = left; frame.dirtyY = top; frame.dirtyW = right - left; frame.dirtyH = bottom - top
			End If
		Next
	End Method

	Rem
	bbdoc: Gets or creates the native frame for a context and uploads pending changes.
	param: Rendering context that owns the native resources.
	End Rem
	Method Frame:TImageFrame(context:TMax2DContext)
		context.CheckOpen()
		If locked And writing Then
			Throw "Max2D: unlock the image before drawing"
		End If

		If renderTarget And targetOwner And targetOwner <> context Then
			Throw "Max2D: render images belong to their creating context"
		End If

		Local result:TImageFrame
		Local link:TLink = frames.FirstLink()
		While link
			Local following:TLink = link.NextLink()
			Local frame:TImageFrame = TImageFrame(link.Value())
			If frame.closed Or frame.releasePending Then
				link.Remove()
			Else If frame.owner = context Then
				result = frame
			End If

			link = following
		Wend

		If Not result Then
			Local pixelFormat:Int = targetFormat
			If pixmap Then
				pixelFormat = pixmap.format
			End If

			If textureData Then
				pixelFormat = textureData.Format()
			End If

			result = context.CreateFrame(width, height, flags, renderTarget, pixelFormat, textureData)
			frames.AddLast(result)
			If renderTarget Then
				targetOwner = context
			End If
		End If

		If Not renderTarget And result.version <> version Then
			If textureData Then
				context.UpdateTextureFrame(result, textureData)
			Else If result.version > 0 And result.dirtyW > 0 And result.dirtyH > 0 Then
				context.UpdateFrame(result, pixmap, result.dirtyX, result.dirtyY, result.dirtyW, result.dirtyH)
			Else
				context.UpdateFrame(result, pixmap, 0, 0, width, height)
			End If

			result.dirtyW = 0; result.dirtyH = 0
			result.version = version
		End If

		Return result
	End Method

	Rem
	bbdoc: Queues native image frames for release by their owning rendering contexts.
	End Rem
	Method ReleaseFrames()
		For Local frame:TImageFrame = EachIn frames
			frame.releasePending = True
		Next

		frames.Clear()
	End Method

	Rem
	bbdoc: Queues native frame release without performing graphics work in the finalizer.
	End Rem
	Method Delete()
		' Managed bookkeeping only. The rendering thread drains the release queue.
		ReleaseFrames()
	End Method

End Type

Rem
bbdoc: A view of one or more image regions. Native resources are context-specific.
End Rem
Type TImage

	Rem
	bbdoc: Logical width in pixels, including any trimmed transparent borders; treat as read-only.
	End Rem
	Field width:Int

	Rem
	bbdoc: Logical height in pixels, including any trimmed transparent borders; treat as read-only.
	End Rem
	Field height:Int

	Rem
	bbdoc: Image creation and sampling flags; configure through image factories.
	End Rem
	Field flags:Int

	Rem
	bbdoc: Horizontal drawing handle measured from the logical image's left edge.
	End Rem
	Field handle_x:Float

	Rem
	bbdoc: Vertical drawing handle measured from the logical image's top edge.
	End Rem
	Field handle_y:Float

	Rem
	bbdoc: Shared source storage for each animation frame; maintained by image factories.
	End Rem
	Field sources:TImageSource[]

	Rem
	bbdoc: Per-frame left edges within shared source storage; maintained by image factories.
	End Rem
	Field sourceX:Int[]

	Rem
	bbdoc: Per-frame top edges within shared source storage; maintained by image factories.
	End Rem
	Field sourceY:Int[]

	Rem
	bbdoc: Per-frame durations in milliseconds; zero means no timing was supplied.
	End Rem
	Field frameDuration:Int[]

	Rem
	bbdoc: Optional per-frame trim placement within the original logical dimensions.
	End Rem
	Field trims:TImageTrim[]

	Private
	Field samplingFrames:TImageSamplingFrame[]
	Public
	Rem
	bbdoc: Backend integration: resolves a frame to full logical pixel storage for coordinate sampling.
	about: Untrimmed frames return Self and preserve the frame index. Trimmed CPU-backed byte images retain one expanded image per requested frame and return index zero. The transparent margins, filtering flags and handle are preserved. Source pixel revisions refresh retained storage; unchanged draws allocate nothing. The extra CPU/GPU storage belongs to this image and is released with it. The returned image is borrowed and must not be modified. Unsupported CPU storage and locked images throw.
	End Rem
	Method SamplingImage:TImage(index:Int Var)
		CheckIndex(index)
		Local trim:TImageTrim = Trim(index)
		If Not trim Then
			Return Self
		End If

		Local source:TImageSource = sources[index]
		If source.locked Then
			Throw "Max2D: cannot sample a locked trimmed image"
		End If

		If source.renderTarget Then
			Throw "Max2D: trimmed sampling requires CPU image storage"
		End If

		If Not samplingFrames Then
			samplingFrames = New TImageSamplingFrame[sources.Length]
		End If

		Local entry:TImageSamplingFrame = samplingFrames[index]
		If Not entry Then
			entry = New TImageSamplingFrame
			samplingFrames[index] = entry
		End If

		Local rebuild:Int = Not entry.image
		If entry.image Then
			rebuild = entry.image.width <> width Or entry.image.height <> height Or entry.image.flags <> flags
		End If

		Local refresh:Int = rebuild Or entry.source <> source Or entry.version <> source.version Or entry.x <> sourceX[index] Or entry.y <> sourceY[index] Or entry.tx <> trim.x Or entry.ty <> trim.y Or entry.tw <> trim.width Or entry.th <> trim.height
		If refresh Then
			Local pixels:TPixmap = Lock(index, True, False)
			Try
				If rebuild Then
					entry.image = TImage.FromPixmap(pixels, flags, pixels.format)
				Else
					entry.image.ReplacePixels(pixels)
				End If
			Finally
				Unlock(index)
			End Try

			entry.source = source;entry.version = source.version
			entry.x = sourceX[index];entry.y = sourceY[index]
			entry.tx = trim.x;entry.ty = trim.y;entry.tw = trim.width;entry.th = trim.height
		End If

		entry.image.handle_x = handle_x;entry.image.handle_y = handle_y
		index = 0
		Return entry.image
	End Method

	Rem
	bbdoc: Returns a frame's trim metadata, or Null when the full logical image is stored.
	param: Zero-based index.
	End Rem
	Method Trim:TImageTrim(index:Int = 0)
		If trims Then
			Return trims[index]
		End If

		Return Null
	End Method

	Rem
	bbdoc: Sets a frame's stored-pixel rectangle within its original logical dimensions.
	param: Zero-based index.
	param: Horizontal coordinate.
	param: Vertical coordinate.
	param: Width of the pixel rectangle.
	param: Height of the pixel rectangle.
	End Rem
	Method SetTrim(index:Int, x:Int, y:Int, w:Int, h:Int)
		CheckIndex(index)
		If x < 0 Or y < 0 Or w < 0 Or h < 0 Or Long(x) + w > width Or Long(y) + h > height Or ((w = 0) <> (h = 0)) Then
			Throw "Max2D: invalid image trim"
		End If

		If Not trims Then
			trims = New TImageTrim[sources.Length]
		End If

		Local trim:TImageTrim = New TImageTrim
		trim.x = x; trim.y = y; trim.width = w; trim.height = h
		trims[index] = trim
	End Method

	Rem
	bbdoc: Total duration in milliseconds. Every frame must have positive timing.
	End Rem
	Method AnimationDuration:Long()
		Local total:Long
		For Local duration:Int = EachIn frameDuration
			If duration <= 0 Then
				Throw "Max2D: animation frame timing is unspecified"
			End If

			total :+ duration
		Next

		If total = 0 Then
			Throw "Max2D: animation has no frames"
		End If

		Return total
	End Method

	Rem
	bbdoc: Selects an animation frame using elapsed time in milliseconds.
	param: Elapsed animation time in milliseconds; negative values are treated as zero.
	param: Whether to wrap at the end; False holds the final frame.
	End Rem
	Method FrameAtTime:Int(elapsed:Long, loop:Int = True)
		Local total:Long = AnimationDuration()
		If elapsed < 0 Then
			elapsed = 0
		End If

		If loop Then
			elapsed = elapsed Mod total
		Else If elapsed >= total Then
			Return sources.Length - 1
		End If

		For Local i:Int = 0 Until frameDuration.Length
			If elapsed < frameDuration[i] Then
				Return i
			End If

			elapsed :- frameDuration[i]
		Next

		Return sources.Length - 1
	End Method

	Rem
	bbdoc: Creates an animation from image views and positive per-frame durations.
	param: Animation frame images in playback order.
	param: Positive duration of each animation frame in milliseconds.
	End Rem
	Function Animation:TImage(frames:TImage[], durations:Int[])
		If frames.Length = 0 Or frames.Length <> durations.Length Then
			Throw "Max2D: animation frames and durations must match"
		End If

		Local result:TImage = New TImage
		result.sources = New TImageSource[frames.Length]
		result.sourceX = New Int[frames.Length]; result.sourceY = New Int[frames.Length]
		result.frameDuration = durations[..]
		For Local i:Int = 0 Until frames.Length
			Local frame:TImage = frames[i]
			If Not frame Or frame.sources.Length <> 1 Then
				Throw "Max2D: animation requires single-frame images"
			End If

			If durations[i] < 0 Or frame.sources[0].renderTarget Then
				Throw "Max2D: invalid animation frame"
			End If

			If i = 0 Then
				result.width = frame.width; result.height = frame.height; result.flags = frame.flags
				result.handle_x = frame.handle_x; result.handle_y = frame.handle_y
			Else If frame.width <> result.width Or frame.height <> result.height Or frame.flags <> result.flags Or frame.handle_x <> result.handle_x Or frame.handle_y <> result.handle_y Then
				Throw "Max2D: animation frames must share canvas dimensions, flags and handles"
			End If

			result.sources[i] = frame.sources[0]; result.sourceX[i] = frame.sourceX[0]; result.sourceY[i] = frame.sourceY[0]
			Local trim:TImageTrim = frame.Trim()
			If trim Then
				result.SetTrim(i, trim.x, trim.y, trim.width, trim.height)
			End If
		Next

		Return result
	End Function

	' Validate first, so a failed update leaves both pixels and version unchanged.

	Rem
	bbdoc: Replaces a frame's pixels while preserving its logical size and trim placement.
	param: Source pixel data.
	param: Zero-based index.
	End Rem
	Method ReplacePixels(pixmap:TPixmap, index:Int = 0)
		CheckIndex(index)
		If sources[index].textureData Then
			Throw "Max2D: texture-data images are read-only; create a new image to replace their storage"
		End If

		If sources[index].locked Or sources[index].renderTarget Then
			Throw "Max2D: replacement requires unlocked CPU pixels"
		End If

		If Not pixmap Then
			Throw "Max2D: image pixels are null"
		End If

		If pixmap.width <> width Or pixmap.height <> height Then
			Throw "Max2D: image update dimensions must match"
		End If

		Local trim:TImageTrim = Trim(index)
		Local x:Int, y:Int, w:Int = width, h:Int = height
		If trim Then
			x = trim.x; y = trim.y; w = trim.width; h = trim.height
			For Local py:Int = 0 Until height
				For Local px:Int = 0 Until width
					If px >= x And px < x + w And py >= y And py < y + h Then
						Continue
					End If

					If pixmap.ReadPixel(px, py) Shr 24 Then
						Throw "Max2D: update exceeds the trimmed footprint; repack the image"
					End If
				Next
			Next
		End If

		If w = 0 Or h = 0 Then
			Return
		End If

		Local source:TImageSource = sources[index]
		Local pixels:TPixmap = pixmap.Window(x, y, w, h)
		If pixels.format <> source.pixmap.format Then
			pixels = pixels.Convert(source.pixmap.format)
		End If

		source.pixmap.Paste(pixels, sourceX[index], sourceY[index])
		source.Changed(sourceX[index], sourceY[index], w, h)
	End Method

	Rem
	bbdoc: Throws if the image frame index is out of range.
	param: Zero-based index.
	End Rem
	Method CheckIndex(index:Int)
		If index < 0 Or index >= sources.Length Then
			Throw "Max2D: image frame index out of range"
		End If
	End Method

	Rem
	bbdoc: Gets the native frame for the requested canvas, defaulting to the current canvas.
	param: Zero-based index.
	param: Canvas whose context will own the frame, or Null for the current canvas.
	End Rem
	Method Frame:TImageFrame(index:Int = 0, graphics:TMax2DGraphics = Null)
		CheckIndex(index)
		If Not graphics Then
			graphics = TMax2DGraphics.Current()
		End If

		Return sources[index].Frame(graphics.context)
	End Method

	Rem
	bbdoc: Locks a frame for CPU reading or writing until Unlock is called.
	param: Zero-based index.
	param: Whether the existing pixels are required for reading.
	param: Whether pixels will be modified before unlocking.
	End Rem
	Method Lock:TPixmap(index:Int = 0, read:Int = True, write:Int = True)
		CheckIndex(index)
		Local source:TImageSource = sources[index]
		If source.locked Then
			Throw "Max2D: image is already locked"
		End If

		If source.renderTarget Then
			If write Then
				Throw "Max2D: render images support explicit readback, not CPU write locks"
			End If

			If Not source.targetOwner Then
				Throw "Max2D: render image has not been created in a context"
			End If

			Local frame:TImageFrame = source.Frame(source.targetOwner)
			Return source.targetOwner.Read(frame, sourceX[index], sourceY[index], width, height)
		End If

		If write And source.textureData Then
			Throw "Max2D: texture-data images do not support write locks"
		End If

		If write And Not (flags & DYNAMICIMAGE) Then
			Throw "Max2D: write locks require DYNAMICIMAGE"
		End If

		Local pixels:TPixmap
		Local readable:TPixmap = source.ReadPixels()
		Local trim:TImageTrim = Trim(index)
		If trim Then
			pixels = CreatePixmap(width, height, readable.format)
			pixels.ClearPixels(0)
			If read And trim.width > 0 And trim.height > 0 Then
				pixels.Paste(readable.Window(sourceX[index], sourceY[index], trim.width, trim.height), trim.x, trim.y)
			End If
		Else
			pixels = readable.Window(sourceX[index], sourceY[index], width, height)
			If source.textureData Then
				pixels = pixels.Copy()
			End If
		End If

		source.locked = True; source.writing = write
		source.lockImage = Self; source.lockIndex = index
		If trim Then
			source.lockPixels = pixels
		End If

		Return pixels
	End Method

	Rem
	bbdoc: Releases a CPU lock and marks written pixels for upload.
	param: Zero-based index.
	End Rem
	Method Unlock(index:Int = 0)
		CheckIndex(index)
		Local source:TImageSource = sources[index]
		If source.renderTarget Then
			Return
		End If

		If Not source.locked Then
			Throw "Max2D: image is not locked"
		End If

		If source.lockImage <> Self Or source.lockIndex <> index Then
			Throw "Max2D: unlock the image frame used for the lock"
		End If

		Local pixels:TPixmap = source.lockPixels
		Local writing:Int = source.writing
		source.locked = False; source.writing = False; source.lockImage = Null; source.lockPixels = Null
		If writing Then
			If pixels Then
				ReplacePixels(pixels, index)
			Else
				source.Changed(sourceX[index], sourceY[index], width, height)
			End If
		End If
	End Method

	Rem
	bbdoc: Queues native image frames for release by their owning rendering contexts.
	End Rem
	Method ReleaseFrames()
		For Local source:TImageSource = EachIn sources
			source.ReleaseFrames()
		Next

		If samplingFrames Then
			For Local entry:TImageSamplingFrame = EachIn samplingFrames
				If entry And entry.image Then
					entry.image.ReleaseFrames()
				End If
			Next
		End If
	End Method

	Rem
	bbdoc: Creates an independent image, optionally storing alpha coverage only.
	param: Source pixel data.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	param: Pixel storage format from BRL.PixelFormat.
	about: pixelFormat may be PF_RGBA8888 (the default) or PF_A8. PF_A8 discards colour and draws white modulated by the drawing colour. Unsupported native formats are expanded during upload. Locks expose the selected CPU format.
	End Rem
	Function FromPixmap:TImage(pixmap:TPixmap, flags:Int = 0, pixelFormat:Int = PF_RGBA8888)
		If Not pixmap Then
			Return Null
		End If

		If pixelFormat <> PF_RGBA8888 And pixelFormat <> PF_A8 Then
			Throw "Max2D: unsupported image storage format"
		End If

		Local image:TImage = New TImage
		image.width = pixmap.width; image.height = pixmap.height; image.flags = flags
		image.sources = New TImageSource[1]
		image.sourceX = New Int[1]; image.sourceY = New Int[1]
		image.frameDuration = New Int[1]
		Local source:TImageSource = New TImageSource
		source.width = image.width; source.height = image.height; source.flags = flags
		If pixmap.format <> pixelFormat Then
			pixmap = pixmap.Convert(pixelFormat)
		End If

		source.pixmap = pixmap.Copy()
		image.sources[0] = source
		Return image
	End Function

	Rem
	bbdoc: Creates an image from an independent snapshot of owned texture data.
	param: Texture storage and mip levels to use.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	about: Accepts RGBA8888, A8, RGBA16F, RGBA32F, BC1_RGBA or BC3_RGBA data, subject to backend support. Multiple levels enable MIPMAPPEDIMAGE automatically and are uploaded unchanged, including partial chains. Supplied levels use straight alpha. DYNAMICIMAGE is rejected. Uncompressed byte formats support read-lock snapshots and collisions; floating-point and compressed formats do not expose pixmap operations. Write locks and ReplacePixels are unavailable. With a single level, MIPMAPPEDIMAGE requests backend-generated mipmaps only for supported byte formats. Use Max2DTextureDataSupport to check the data and flags. Unsupported formats fail explicitly without altering their bytes.
	End Rem
	Function FromTextureData:TImage(data:TTextureData, flags:Int = 0)
		If Not data Then
			Throw "Max2D: texture data is null"
		End If

		If data.LevelCount() > 1 Then
			flags :| MIPMAPPEDIMAGE
		End If

		If data.Format() <> PF_RGBA8888 And data.Format() <> PF_A8 And data.Format() <> PF_RGBA16F And data.Format() <> PF_RGBA32F And data.Format() <> PF_BC1_RGBA And data.Format() <> PF_BC3_RGBA Then
			Throw "Max2D: unsupported texture-data format"
		End If

		If flags & DYNAMICIMAGE Then
			Throw "Max2D: texture-data images are read-only"
		End If

		Local image:TImage = New TImage
		image.width = data.Width()
		image.height = data.Height()
		image.flags = flags
		image.sources = New TImageSource[1]
		image.sourceX = New Int[1]
		image.sourceY = New Int[1]
		image.frameDuration = New Int[1]
		Local source:TImageSource = New TImageSource
		source.width = image.width
		source.height = image.height
		source.flags = flags
		source.textureData = data.Copy()
		image.sources[0] = source
		Return image
	End Function

	Rem
	bbdoc: Creates a rectangular view sharing an existing image frame's storage.
	param: Image to operate on.
	param: Horizontal coordinate.
	param: Vertical coordinate.
	param: Width of the rectangle or drawing surface.
	param: Height of the rectangle or drawing surface.
	param: Zero-based image frame index.
	End Rem
	Function View:TImage(image:TImage, x:Int, y:Int, width:Int, height:Int, frame:Int = 0)
		image.CheckIndex(frame)
		If width <= 0 Or height <= 0 Or x < 0 Or y < 0 Or Long(x) + width > image.width Or Long(y) + height > image.height Then
			Throw "Max2D: image view out of bounds"
		End If

		Local result:TImage = New TImage
		result.width = width; result.height = height; result.flags = image.flags
		result.sources = New TImageSource[1]
		result.sourceX = New Int[1]; result.sourceY = New Int[1]
		result.frameDuration = New Int[1]
		result.sources[0] = image.sources[frame]
		result.sourceX[0] = image.sourceX[frame] + x
		result.sourceY[0] = image.sourceY[frame] + y
		result.frameDuration[0] = image.frameDuration[frame]
		Local trim:TImageTrim = image.Trim(frame)
		If trim Then
			Local left:Int = Max(x, trim.x), top:Int = Max(y, trim.y)
			Local right:Int = Min(x + width, trim.x + trim.width), bottom:Int = Min(y + height, trim.y + trim.height)
			If right <= left Or bottom <= top Then
				result.sourceX[0] = image.sourceX[frame]; result.sourceY[0] = image.sourceY[frame]
				result.SetTrim(0, 0, 0, 0, 0)
			Else
				result.sourceX[0] = image.sourceX[frame] + left - trim.x; result.sourceY[0] = image.sourceY[frame] + top - trim.y
				result.SetTrim(0, left - x, top - y, right - left, bottom - top)
			End If
		End If

		Return result
	End Function

End Type

Rem
bbdoc: An image that can receive drawing commands as a render target.
End Rem
Type TRenderImage Extends TImage

	Rem
	bbdoc: Creates a render-image description whose native storage is allocated on first use.
	param: Width of the rectangle or drawing surface.
	param: Height of the rectangle or drawing surface.
	param: Image flags controlling filtering, masking, mipmaps and CPU editing where supported.
	param: Pixel storage format from BRL.PixelFormat.
	End Rem
	Function Create:TRenderImage(width:Int, height:Int, flags:Int, pixelFormat:Int = PF_RGBA8888)
		If width <= 0 Or height <= 0 Then
			Throw "Max2D: image dimensions must be positive"
		End If

		Local image:TRenderImage = New TRenderImage
		image.width = width; image.height = height; image.flags = flags
		image.sources = New TImageSource[1]
		image.sourceX = New Int[1]; image.sourceY = New Int[1]
		image.frameDuration = New Int[1]
		Local source:TImageSource = New TImageSource
		source.width = width; source.height = height; source.flags = flags
		If pixelFormat <> PF_RGBA8888 And pixelFormat <> PF_RGBA16F And pixelFormat <> PF_RGBA32F Then
			Throw "Max2D: unsupported render-image format"
		End If

		source.targetFormat = pixelFormat
		source.renderTarget = True
		image.sources[0] = source
		Return image
	End Function

End Type

' Identity stamps keep cache slots independent of font, layout and texture lifetimes.
Type TTextGeometryIdentity
End Type

Global Max2DTextGeometryCache:TMax2DCacheCounter = New TMax2DCacheCounter

Type TTextGeometryPage
	Field identity:TTextGeometryIdentity
	Field version:Long
	Field first:Int, count:Int, page:Int
	Field following:TTextGeometryPage

	Method Source:TImageSource(layout:TTextLayout, atlas:TTextureAtlas)
		If Not atlas Then
			Return layout.glyphs[first].image.sources[0]
		End If

		If page >= atlas.pages.Length Then
			Return Null
		End If

		Return atlas.pages[page].sources[0]
	End Method
End Type

Type TTextGeometryRun
	Field identity:TTextGeometryIdentity
	Field x:Float, y:Float, sx:Float, sy:Float, hx:Float, hy:Float
	Field ox:Int, oy:Int, density:Int, aligned:Int
	Field xx:Double, xy:Double, yx:Double, yy:Double, tx:Double, ty:Double
	Field data:Float[]
	Field head:TTextGeometryPage, tail:TTextGeometryPage
	Field ready:Int, failed:Int, relative:Int, coloured:Int

	Method Record(ctx:TMax2DContext, i:Int, source:TImageSource, atlas:TTextureAtlas, gx:Float, gy:Float, w:Float, h:Float)
		If failed Then
			Return
		End If

		If Not source.geometryIdentity Then
			source.geometryIdentity = New TTextGeometryIdentity
		End If

		If Not tail Or tail.identity <> source.geometryIdentity Then
			Local span:TTextGeometryPage = New TTextGeometryPage
			If atlas Then
				While span.page < atlas.pages.Length And atlas.pages[span.page].sources[0] <> source
					span.page :+ 1
				Wend

				If span.page = atlas.pages.Length Then
					failed = True
					Return
				End If
			End If

			span.identity = source.geometryIdentity
			span.first = i
			If tail Then
				tail.following = span
			Else
				head = span
			End If

			tail = span
		End If

		tail.version = source.version
		tail.count :+ 1
		MemCopy(Varptr data[i * 16], Varptr ctx.batch[(ctx.batchCount - 1) * 16], 64)
		' Document records keep the unsnapped glyph box in the affine fields.
		' Re-evaluate the origin and fractional pixel alignment at replay.
		If relative Then
			data[i * 16] = gx
			data[i * 16 + 1] = gy
			data[i * 16 + 2] = w
			data[i * 16 + 3] = h
		End If
	End Method

	Method Discard()
		data = Null
		head = Null
		tail = Null
		ready = False
		failed = False
	End Method

	Method Commit(ctx:TMax2DContext)
		If failed Then
			Discard()
			Return
		End If

		ready = True
		ctx.textGeometry.usage.Change(1, Long(data.Length) * 4)
	End Method

	Method Replay:Int(layout:TTextLayout, canvas:TMax2DGraphics, atlas:TTextureAtlas, dx:Double, dy:Double, colors:TTextColorSpan[], colorOffset:Int)
		' Validate every page before submitting any part of the run.
		Local span:TTextGeometryPage = head
		While span
			Local source:TImageSource = span.Source(layout, atlas)
			If Not source Or source.geometryIdentity <> span.identity Or source.version <> span.version Then
				Return False
			End If

			span = span.following
		Wend

		Local ctx:TMax2DContext = canvas.context
		Local s:TMax2DState = canvas.state
		Local r:Float = s.red / 255.0, g:Float = s.green / 255.0, b:Float = s.blue / 255.0
		Local ax:Double = xx * sx, ay:Double = yy * sy
		Local snap:Int = relative And aligned And Abs(xy * sx) < 0.000001 And Abs(yx * sy) < 0.000001 And Abs(Abs(ax) - density) < 0.000001 And Abs(Abs(ay) - density) < 0.000001
		Local tint:Int = coloured Or data[12] <> r Or data[13] <> g Or data[14] <> b Or data[15] <> s.alpha
		span = head
		While span
			' Resolve the current frame even if the native texture was released.
			Local frame:TImageFrame = span.Source(layout, atlas).Frame(ctx)
			Local pos:Int = span.first, remaining:Int = span.count
			While remaining > 0
				ctx.BeginQuads(frame, s.blend)
				Local n:Int = Min(remaining, ctx.batch.Length / 16 - ctx.batchCount)
				Local start:Int = ctx.batchCount * 16
				MemCopy(Varptr ctx.batch[start], Varptr data[pos * 16], Size_T(n) * 64)
				If relative Or tint Or colors Then
					For Local k:Int = 0 Until n
						Local j:Int = start + k * 16
						If relative Then
							Local gx:Float = ctx.batch[j], gy:Float = ctx.batch[j + 1]
							If snap Then
								Local px:Double = ax * gx + (dx * sx + ox), py:Double = ay * gy + (dy * sy + oy)
								gx :+ Float((Floor(px + 0.5) - px) / ax)
								gy :+ Float((Floor(py + 0.5) - py) / ay)
							End If

							Local w:Float = (gx + ctx.batch[j + 2]) - gx, h:Float = (gy + ctx.batch[j + 3]) - gy
							ctx.batch[j] = Float(xx * gx + xy * gy + dx)
							ctx.batch[j + 1] = Float(yx * gx + yy * gy + dy)
							ctx.batch[j + 2] = Float(xx * w)
							ctx.batch[j + 3] = Float(yx * w)
							ctx.batch[j + 4] = Float(xy * h)
							ctx.batch[j + 5] = Float(yy * h)
						End If

						If tint Or colors Then
							Local color:TTextColorSpan
							If colors Then
								color = colors[colorOffset + pos + k]
							End If

							If color And Not color.inheritForegroundColor Then
								ctx.batch[j + 12] = color.red / 255.0
								ctx.batch[j + 13] = color.green / 255.0
								ctx.batch[j + 14] = color.blue / 255.0
							Else
								ctx.batch[j + 12] = r
								ctx.batch[j + 13] = g
								ctx.batch[j + 14] = b
							End If

							ctx.batch[j + 15] = s.alpha
							If color Then
								ctx.batch[j + 15] :* color.opacity
							End If
						End If
					Next
				End If

				ctx.batchCount :+ n
				pos :+ n
				remaining :- n
			Wend

			span = span.following
		Wend

		Return True
	End Method
End Type

' Fixed FIFO slots, up to 4 MiB of quad payload per context. Only capture
' after two identical placements outside documents. Documents capture on first use.
Type TTextGeometryCache
	Field slots:TTextGeometryRun[256]
	Field cursor:Int
	Field usage:TMax2DCacheUsage = New TMax2DCacheUsage(Max2DTextGeometryCache)

	Method Find:TTextGeometryRun(layout:TTextLayout, canvas:TMax2DGraphics, x:Float, y:Float, atlas:TTextureAtlas, density:Int, aligned:Int, colors:TTextColorSpan[], colorOffset:Int)
		Local ctx:TMax2DContext = canvas.context
		Local s:TMax2DState = canvas.state
		Local n:Int = layout.glyphs.Length
		Local relative:Int = ctx.documentText
		If Not ctx.compactQuads Or s.camera Or n < 1 Or (n = 1 And Not relative) Or n > 256 Then
			Return Null
		End If

		Local run:TTextGeometryRun = slots[layout.geometrySlot]
		If Not layout.geometryIdentity Or Not run Or run.identity <> layout.geometryIdentity Then
			If Not layout.geometryIdentity Then
				layout.geometryIdentity = New TTextGeometryIdentity
			End If

			If slots[cursor] And slots[cursor].ready Then
				usage.Change(-1, -Long(slots[cursor].data.Length) * 4)
			End If

			run = New TTextGeometryRun
			run.identity = layout.geometryIdentity
			layout.geometrySlot = cursor
			slots[cursor] = run
			cursor = (cursor + 1) Mod slots.Length
		End If

		x :+ s.originX
		y :+ s.originY
		Local xx:Double, xy:Double, yx:Double, yy:Double
		s.DrawingMatrix(xx, xy, yx, yy)
		Local tx:Double = s.coordXX * x + s.coordXY * y + s.coordTX
		Local ty:Double = s.coordYX * x + s.coordYY * y + s.coordTY
		Local same:Int = run.density = density And run.aligned = aligned And run.relative = relative And ..
			(relative Or (run.x = x And run.y = y And run.tx = tx And run.ty = ty)) And ..
			run.sx = ctx.pixelScaleX And run.sy = ctx.pixelScaleY And run.ox = ctx.pixelOffsetX And run.oy = ctx.pixelOffsetY And ..
			run.xx = xx And run.xy = xy And run.yx = yx And run.yy = yy And run.hx = s.handleX And run.hy = s.handleY
		If same And run.ready And run.data.Length = n * 16 And run.Replay(layout, canvas, atlas, tx, ty, colors, colorOffset) Then
			Max2DTextGeometryCache.Lookup(True)
			Return run
		End If

		Max2DTextGeometryCache.Lookup(False)
		If run.ready Then
			usage.Change(-1, -Long(run.data.Length) * 4)
		End If

		run.Discard()
		run.relative = relative
		run.coloured = colors <> Null
		run.density = density
		run.aligned = aligned
		run.x = x
		run.y = y
		run.sx = ctx.pixelScaleX
		run.sy = ctx.pixelScaleY
		run.ox = ctx.pixelOffsetX
		run.oy = ctx.pixelOffsetY
		run.xx = xx
		run.xy = xy
		run.yx = yx
		run.yy = yy
		run.tx = tx
		run.ty = ty
		run.hx = s.handleX
		run.hy = s.handleY
		If same Or relative Then
			run.data = New Float[n * 16]
			Return run
		End If

		Return Null
	End Method
End Type

Rem
bbdoc: Renderer features reported independently of their current settings.
End Rem
Enum EMax2DFeature
	Rem
	bbdoc: Drawing into an RGBA render image.
	End Rem
	RenderTargets
	Rem
	bbdoc: Alpha testing with MASKBLEND.
	End Rem
	MaskBlend
	Rem
	bbdoc: Compact rectangle records accepted from the canvas.
	End Rem
	CompactQuads
	Rem
	bbdoc: Shader-based rounded fills and borders.
	End Rem
	RoundedQuads
	Rem
	bbdoc: Rectangle expansion in a vertex shader.
	End Rem
	GPUExpansion
	Rem
	bbdoc: Sharing draws between solid shapes and textures.
	End Rem
	SolidBatching
	Rem
	bbdoc: Combining draws across compatible clipping rectangles.
	End Rem
	ClipBatching
	Rem
	bbdoc: Separate clip bounds within a single draw.
	End Rem
	InstanceClipping
	Rem
	bbdoc: General batching of different texture and sampler pairs.
	End Rem
	MultiTexture
	Rem
	bbdoc: Reusing vertex data across frames.
	End Rem
	RetainedGeometry
	Rem
	bbdoc: Bypassing unproductive geometry caches.
	End Rem
	AdaptiveGeometry
	Rem
	bbdoc: Replaying recorded custom shapes by revision.
	End Rem
	RetainedShapes
	Rem
	bbdoc: Replaying cached glyph geometry.
	End Rem
	RetainedText
End Enum

Rem
bbdoc: Optional groups of renderer counters. Core texture, submission, vertex and readback counters are always present.
End Rem
Enum EMax2DMetric
	Rem
	bbdoc: Native geometry draws.
	End Rem
	Draws
	Rem
	bbdoc: Vertex buffer writes and bytes.
	End Rem
	Geometry
	Rem
	bbdoc: Primary texture and target switches.
	End Rem
	Switches
	Rem
	bbdoc: Sampler binding commands.
	End Rem
	Bindings
	Rem
	bbdoc: Scissor commands.
	End Rem
	Scissors
	Rem
	bbdoc: Merged records and classified batch breaks.
	End Rem
	Batching
	Rem
	bbdoc: Shader clip draws and uploaded clip bytes.
	End Rem
	Clips
	Rem
	bbdoc: Multi-texture draws and occupied slots.
	End Rem
	Textures
	Rem
	bbdoc: Geometry reuse, bypasses and CPU mirror storage.
	End Rem
	Retention
	Rem
	bbdoc: Custom shape cache hits, bypasses and payload size.
	End Rem
	Shapes
	Rem
	bbdoc: Retained GPU vertex buffer storage.
	End Rem
	VertexBuffers
	Rem
	bbdoc: GPU-instanced rectangles.
	End Rem
	Instances
End Enum

Rem
bbdoc: A detached view of one context’s capabilities. Query again after changing renderer settings.
End Rem
Type TMax2DRendererCapabilities
	Rem
	bbdoc: Renderer family, for example sdlgpu or opengl.
	End Rem
	Field backend:String = "custom"
	Rem
	bbdoc: Native driver name, for example metal or vulkan.
	End Rem
	Field driver:String = "custom"
	Rem
	bbdoc: Maximum general texture and sampler pairs per batch, independent of the current setting.
	End Rem
	Field maxTextures:Int = 1

	Internal
	Field supportedMask:Int, enabledMask:Int
	Public

	Rem
	bbdoc: Declares a feature when implementing a renderer.
	param: Feature being described.
	param: Whether the renderer implements the feature on this device.
	param: Whether the current settings allow it.
	End Rem
	Method Define(feature:EMax2DFeature, available:Int, active:Int = True)
		Local bit:Int = 1 Shl Int(feature)
		supportedMask :& ~bit
		enabledMask :& ~bit
		If available Then
			supportedMask :| bit
		End If

		If available And active Then
			enabledMask :| bit
		End If
	End Method

	Rem
	bbdoc: Queries support independently of the current configuration.
	param: Feature to check.
	returns: True when the renderer can use the feature.
	End Rem
	Method Supports:Int(feature:EMax2DFeature)
		Return (supportedMask & (1 Shl Int(feature))) <> 0
	End Method

	Rem
	bbdoc: Queries the current configuration.
	param: Feature to check.
	returns: True when supported and enabled. Individual draws can still fall back.
	End Rem
	Method Enabled:Int(feature:EMax2DFeature)
		Return (enabledMask & (1 Shl Int(feature))) <> 0
	End Method
End Type

Rem
bbdoc: A renderer snapshot or interval with shared Max2D counters and optional native measurements.
about: Use Has before reading optional groups. Memory fields are current payload sizes and are never subtracted or summed.
End Rem
Type TMax2DRenderStats Extends TMax2DStats
	Internal
	Field origin:Object
	Field metrics:Int
	Field interval:Int
	Public
	Rem
	bbdoc: Native geometry draw calls.
	End Rem
	Field drawCalls:Long
	Rem
	bbdoc: Submitted records combined with preceding draws.
	End Rem
	Field mergedRecords:Long
	Rem
	bbdoc: Changes of the primary source texture.
	End Rem
	Field textureSwitches:Long
	Rem
	bbdoc: Primary sampler or texture table bindings.
	End Rem
	Field samplerBinds:Long
	Rem
	bbdoc: Scissor rectangle commands.
	End Rem
	Field scissorSets:Long
	Rem
	bbdoc: Uploaded bytes used for shader clipping.
	End Rem
	Field clipBytes:Long
	Rem
	bbdoc: Draws with per-instance clipping.
	End Rem
	Field clipDraws:Long
	Rem
	bbdoc: Draws using the multi-texture program.
	End Rem
	Field multiDraws:Long
	Rem
	bbdoc: Total occupied slots in multi-texture draws.
	End Rem
	Field textureSlots:Long
	Rem
	bbdoc: Geometry bytes reused without upload.
	End Rem
	Field reusedBytes:Long
	Rem
	bbdoc: Entire geometry uploads avoided.
	End Rem
	Field skippedUploads:Long
	Rem
	bbdoc: Geometry streams bypassing retention.
	End Rem
	Field geometryBypasses:Long
	Rem
	bbdoc: Custom drawings replayed from recorded shapes.
	End Rem
	Field shapeHits:Long
	Rem
	bbdoc: Custom drawings bypassing shape retention.
	End Rem
	Field shapeBypasses:Long
	Rem
	bbdoc: Current CPU geometry comparison and staging bytes.
	End Rem
	Field mirrorBytes:Long
	Rem
	bbdoc: Current recorded custom shape bytes.
	End Rem
	Field shapeBytes:Long
	Rem
	bbdoc: Changes of drawing destination.
	End Rem
	Field targetSwitches:Long
	Rem
	bbdoc: Geometry buffer writes.
	End Rem
	Field geometryUploads:Long
	Rem
	bbdoc: Application bytes written into geometry buffers.
	End Rem
	Field geometryBytes:Long
	Rem
	bbdoc: Breaks caused by target changes.
	End Rem
	Field targetBreaks:Long
	Rem
	bbdoc: Breaks caused by source changes.
	End Rem
	Field textureBreaks:Long
	Rem
	bbdoc: Breaks caused by blending.
	End Rem
	Field blendBreaks:Long
	Rem
	bbdoc: Breaks caused by clipping.
	End Rem
	Field clipBreaks:Long
	Rem
	bbdoc: Breaks caused by transforms.
	End Rem
	Field transformBreaks:Long
	Rem
	bbdoc: Breaks caused by geometry format changes.
	End Rem
	Field geometryBreaks:Long
	Rem
	bbdoc: Breaks caused by effects.
	End Rem
	Field effectBreaks:Long
	Rem
	bbdoc: Breaks caused by mipmap generation.
	End Rem
	Field mipmapBreaks:Long
	Rem
	bbdoc: Breaks caused by explicit flushes.
	End Rem
	Field flushBreaks:Long
	Rem
	bbdoc: Rectangles drawn with instanced vertex attributes.
	End Rem
	Field instancedQuads:Long
	Rem
	bbdoc: Current retained GPU vertex buffer bytes.
	End Rem
	Field gpuBytes:Long

	Rem
	bbdoc: Declares a group of measurements supplied by a backend.
	param: Counter group to mark as available.
	End Rem
	Method Provide(metric:EMax2DMetric)
		metrics :| 1 Shl Int(metric)
	End Method

	Rem
	bbdoc: Distinguishes an unavailable measurement from a measured zero.
	param: Counter group to check.
	returns: True when the group is available for the whole sample.
	End Rem
	Method Has:Int(metric:EMax2DMetric)
		Return (metrics & (1 Shl Int(metric))) <> 0
	End Method

	Rem
	bbdoc: Counts all classified native batch breaks.
	returns: Total breaks for renderers providing EMax2DMetric.Batching.
	End Rem
	Method BatchBreaks:Long()
		Return targetBreaks + textureBreaks + blendBreaks + clipBreaks + transformBreaks + geometryBreaks + effectBreaks + mipmapBreaks + flushBreaks
	End Method

	Rem
	bbdoc: Accumulates counters and takes the latest memory gauges.
	param: Sample to include. Only metrics common to all samples remain available.
	End Rem
	Method Add(other:TMax2DRenderStats)
		If Not interval And Not origin Then
			metrics = other.metrics
		End If

		metrics :& other.metrics
		interval = True
		textureCreations :+ other.textureCreations
		textureUpdates :+ other.textureUpdates
		uploadedPixels :+ other.uploadedPixels
		submissions :+ other.submissions
		vertices :+ other.vertices
		readbacks :+ other.readbacks
		mipmapGenerations :+ other.mipmapGenerations
		drawCalls :+ other.drawCalls
		mergedRecords :+ other.mergedRecords
		textureSwitches :+ other.textureSwitches
		samplerBinds :+ other.samplerBinds
		scissorSets :+ other.scissorSets
		clipBytes :+ other.clipBytes
		clipDraws :+ other.clipDraws
		multiDraws :+ other.multiDraws
		textureSlots :+ other.textureSlots
		reusedBytes :+ other.reusedBytes
		skippedUploads :+ other.skippedUploads
		geometryBypasses :+ other.geometryBypasses
		shapeHits :+ other.shapeHits
		shapeBypasses :+ other.shapeBypasses
		mirrorBytes = other.mirrorBytes
		shapeBytes = other.shapeBytes
		targetSwitches :+ other.targetSwitches
		geometryUploads :+ other.geometryUploads
		geometryBytes :+ other.geometryBytes
		targetBreaks :+ other.targetBreaks
		textureBreaks :+ other.textureBreaks
		blendBreaks :+ other.blendBreaks
		clipBreaks :+ other.clipBreaks
		transformBreaks :+ other.transformBreaks
		geometryBreaks :+ other.geometryBreaks
		effectBreaks :+ other.effectBreaks
		mipmapBreaks :+ other.mipmapBreaks
		flushBreaks :+ other.flushBreaks
		instancedQuads :+ other.instancedQuads
		gpuBytes = other.gpuBytes
	End Method

	Internal
	Method Finish(context:TMax2DContext, previous:TMax2DRenderStats)
		origin = context.stats
		generation = context.stats.generation
		textureCreations = context.stats.textureCreations
		textureUpdates = context.stats.textureUpdates
		uploadedPixels = context.stats.uploadedPixels
		submissions = context.stats.submissions
		vertices = context.stats.vertices
		readbacks = context.stats.readbacks
		mipmapGenerations = context.stats.mipmapGenerations
		If Not previous Then
			Return
		End If

		If previous.origin <> origin Or generation <> previous.generation Or previous.interval Then
			Throw "Max2D: expected a cumulative snapshot from this context since the last reset"
		End If

		interval = True
		metrics :& previous.metrics
		textureCreations :- previous.textureCreations
		textureUpdates :- previous.textureUpdates
		uploadedPixels :- previous.uploadedPixels
		submissions :- previous.submissions
		vertices :- previous.vertices
		readbacks :- previous.readbacks
		mipmapGenerations :- previous.mipmapGenerations
		drawCalls :- previous.drawCalls
		mergedRecords :- previous.mergedRecords
		textureSwitches :- previous.textureSwitches
		samplerBinds :- previous.samplerBinds
		scissorSets :- previous.scissorSets
		clipBytes :- previous.clipBytes
		clipDraws :- previous.clipDraws
		multiDraws :- previous.multiDraws
		textureSlots :- previous.textureSlots
		reusedBytes :- previous.reusedBytes
		skippedUploads :- previous.skippedUploads
		geometryBypasses :- previous.geometryBypasses
		shapeHits :- previous.shapeHits
		shapeBypasses :- previous.shapeBypasses
		targetSwitches :- previous.targetSwitches
		geometryUploads :- previous.geometryUploads
		geometryBytes :- previous.geometryBytes
		targetBreaks :- previous.targetBreaks
		textureBreaks :- previous.textureBreaks
		blendBreaks :- previous.blendBreaks
		clipBreaks :- previous.clipBreaks
		transformBreaks :- previous.transformBreaks
		geometryBreaks :- previous.geometryBreaks
		effectBreaks :- previous.effectBreaks
		mipmapBreaks :- previous.mipmapBreaks
		flushBreaks :- previous.flushBreaks
		instancedQuads :- previous.instancedQuads
	End Method
End Type

Rem
bbdoc: Queries the current canvas without flushing pending draws.
returns: Supported features and current settings on the selected renderer.
End Rem
Function Max2DRendererCapabilities:TMax2DRendererCapabilities()
	Return TMax2DGraphics.Current().context.RendererCapabilities()
End Function

Rem
bbdoc: Captures rendering counters without flushing batches or waiting for the GPU.
param: Optional cumulative baseline from this context since the last ResetMax2DStats.
returns: A cumulative snapshot, or the interval since the supplied baseline.
End Rem
Function CaptureMax2DRenderStats:TMax2DRenderStats(previous:TMax2DRenderStats = Null)
	Return TMax2DGraphics.Current().context.CaptureRenderStats(previous)
End Function

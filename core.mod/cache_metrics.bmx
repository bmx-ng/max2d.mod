Private
Extern "C"
	Function max2d_cache_pause(change:Int)
	Function max2d_cache_lookup(value:Long Ptr)
	Function max2d_cache_add(value:Long Ptr, delta:Long)
	Function max2d_cache_read:Long(value:Long Ptr)
End Extern

Public

Rem
bbdoc: Cumulative lookups and estimated current payload of a rendering cache.
End Rem
Type TMax2DCacheStats
	Field hits:Long, misses:Long, entries:Long, bytes:Long

	Method HitPercent:Double()
		If hits Or misses Then
			Return 100.0 * hits / (hits + misses)
		End If

		Return 0
	End Method
End Type

Type TMax2DCacheCounter
	Private
	Field hits:Long, misses:Long, entries:Long, bytes:Long
	Public
	' Scope diagnostic drawing to this thread. Storage gauges remain live.
	Function PauseLookups()
		max2d_cache_pause(1)
	End Function

	Function ResumeLookups()
		max2d_cache_pause(-1)
	End Function

	Method Lookup(found:Int)
		If found Then
			max2d_cache_lookup(Varptr hits)
		Else
			max2d_cache_lookup(Varptr misses)
		End If
	End Method

	Method Adjust(count:Long, size:Long)
		If count Then
			max2d_cache_add(Varptr entries, count)
		End If

		If size Then
			max2d_cache_add(Varptr bytes, size)
		End If
	End Method

	Method Snapshot:TMax2DCacheStats()
		Local result:TMax2DCacheStats = New TMax2DCacheStats
		result.hits = max2d_cache_read(Varptr hits)
		result.misses = max2d_cache_read(Varptr misses)
		result.entries = max2d_cache_read(Varptr entries)
		result.bytes = max2d_cache_read(Varptr bytes)
		Return result
	End Method
End Type

' One ticket per cache owner. The counter never retains the owner or its data.
Type TMax2DCacheUsage
	Private
	Field counter:TMax2DCacheCounter
	Field count:Long, size:Long
	Public
	Method New(counter:TMax2DCacheCounter)
		Self.counter = counter
	End Method

	Method Change(n:Long, payload:Long)
		counter.Adjust(n, payload)
		count :+ n
		size :+ payload
	End Method

	Method Clear()
		Change(-count, -size)
	End Method

	Method Delete()
		If counter Then
			counter.Adjust(-count, -size)
		End If
	End Method
End Type

Global Max2DLayoutCache:TMax2DCacheCounter = New TMax2DCacheCounter
Global Max2DGlyphCache:TMax2DCacheCounter = New TMax2DCacheCounter

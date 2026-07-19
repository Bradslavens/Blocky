class_name ChunkStreaming
extends RefCounted

## Pure streaming policy: which chunks should be loaded around a position, and
## what changes when that position moves. No Node, no scene tree — the manager
## node (src/world/chunk_manager.gd) applies these decisions, but makes none
## of them, so all the fiddly set math stays unit-testable headless.
##
## SHAPE: a cylinder, not a sphere. Terrain only ever spans
## [TerrainGenerator.MIN_HEIGHT, MAX_HEIGHT], so every column loads that full
## vertical range and the view radius applies horizontally only. A spherical
## radius would either clip terrain off above/below or waste work loading
## guaranteed-empty sky chunks.

## Vertical chunk range, derived from the terrain generator's height bounds so
## the two can't drift apart.
const Y_CHUNK_MIN := TerrainGenerator.MIN_HEIGHT / WorldCoords.CHUNK_SIZE
const Y_CHUNK_MAX := TerrainGenerator.MAX_HEIGHT / WorldCoords.CHUNK_SIZE


## The chunk containing a world-space position. Uses floor semantics via
## WorldCoords, so negative positions land in the correct chunk.
static func chunk_at(world_pos: Vector3) -> Vector3i:
	return WorldCoords.world_to_chunk(Vector3i(floori(world_pos.x), floori(world_pos.y), floori(world_pos.z)))


## Every chunk coordinate that should be loaded for a viewer at world_pos.
## Ordered nearest-first (by horizontal distance) so callers that load
## incrementally fill in around the player rather than from the outside in.
static func desired_chunks(world_pos: Vector3, view_radius_chunks: int) -> Array[Vector3i]:
	var center := chunk_at(world_pos)
	var columns: Array[Vector2i] = []
	for dx in range(-view_radius_chunks, view_radius_chunks + 1):
		for dz in range(-view_radius_chunks, view_radius_chunks + 1):
			columns.append(Vector2i(center.x + dx, center.z + dz))

	# Nearest-first, measured from the player's own column.
	columns.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := Vector2(a - Vector2i(center.x, center.z)).length_squared()
		var db := Vector2(b - Vector2i(center.x, center.z)).length_squared()
		return da < db
	)

	var result: Array[Vector3i] = []
	for column: Vector2i in columns:
		for y in range(Y_CHUNK_MIN, Y_CHUNK_MAX + 1):
			result.append(Vector3i(column.x, y, column.y))
	return result


## True if chunk_coord falls within view_radius_chunks of world_pos. Uses the
## same square-column test as desired_chunks, so the two always agree.
static func is_in_range(world_pos: Vector3, view_radius_chunks: int, chunk_coord: Vector3i) -> bool:
	if chunk_coord.y < Y_CHUNK_MIN or chunk_coord.y > Y_CHUNK_MAX:
		return false
	var center := chunk_at(world_pos)
	return (
		absi(chunk_coord.x - center.x) <= view_radius_chunks
		and absi(chunk_coord.z - center.z) <= view_radius_chunks
	)


## What to change to get from `loaded` to `desired`.
## Returns {"to_load": Array[Vector3i], "to_unload": Array[Vector3i]}.
## to_load preserves `desired`'s nearest-first ordering; the two lists are
## always disjoint, and applying them to `loaded` yields exactly `desired`.
static func compute_delta(loaded: Array, desired: Array) -> Dictionary:
	var loaded_set := {}
	for c: Vector3i in loaded:
		loaded_set[c] = true
	var desired_set := {}
	for c: Vector3i in desired:
		desired_set[c] = true

	var to_load: Array[Vector3i] = []
	for c: Vector3i in desired:
		if not loaded_set.has(c):
			to_load.append(c)

	var to_unload: Array[Vector3i] = []
	for c: Vector3i in loaded:
		if not desired_set.has(c):
			to_unload.append(c)

	return {"to_load": to_load, "to_unload": to_unload}

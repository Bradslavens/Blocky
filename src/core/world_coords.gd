class_name WorldCoords
extends RefCounted

## Pure chunk/world coordinate math. No Node, no scene tree, no engine
## singletons — must remain unit-testable headless per src/core/ rules.
##
## Chunks are CHUNK_SIZE^3 cubes. World voxel coordinates are integers that
## can be negative; GDScript's native `/` and `%` on ints truncate/round
## toward zero, which gives the wrong chunk/local values for negative
## inputs (e.g. -1 / 16 == 0, but chunk -1 is the correct home for world
## voxel -1). _floor_div_chunk / _floor_mod_chunk below implement true floor
## division so negative coordinates land in the chunk "below" zero instead
## of being incorrectly folded into chunk 0.

const CHUNK_SIZE := 16


## Floor division by CHUNK_SIZE (16), unlike GDScript's `/` which truncates
## toward zero. e.g. floor_div_chunk(-1) == -1, not 0.
static func _floor_div_chunk(a: int) -> int:
	var q := a / CHUNK_SIZE
	var r := a % CHUNK_SIZE
	if r < 0:
		q -= 1
	return q


## Floor modulo by CHUNK_SIZE (16), always returning a value in [0, 15].
## GDScript's `%` follows the sign of the dividend, so e.g. -1 % 16 == -1;
## this normalizes that back into [0, 15].
static func _floor_mod_chunk(a: int) -> int:
	var r := a % CHUNK_SIZE
	if r < 0:
		r += CHUNK_SIZE
	return r


## Which chunk a world voxel belongs to.
static func world_to_chunk(world_pos: Vector3i) -> Vector3i:
	return Vector3i(
		_floor_div_chunk(world_pos.x),
		_floor_div_chunk(world_pos.y),
		_floor_div_chunk(world_pos.z)
	)


## World position of a chunk's (0,0,0) corner.
static func chunk_origin_to_world(chunk_coord: Vector3i) -> Vector3i:
	return chunk_coord * CHUNK_SIZE


## Position within its chunk. Always in [0, CHUNK_SIZE - 1] per axis, even
## for negative world_pos.
static func world_to_local(world_pos: Vector3i) -> Vector3i:
	return Vector3i(
		_floor_mod_chunk(world_pos.x),
		_floor_mod_chunk(world_pos.y),
		_floor_mod_chunk(world_pos.z)
	)


## Flatten a local (in-chunk) position to a PackedByteArray index in
## [0, CHUNK_SIZE^3 - 1]. x is fastest-varying, then y, then z.
static func local_to_index(local_pos: Vector3i) -> int:
	return local_pos.x + local_pos.y * CHUNK_SIZE + local_pos.z * CHUNK_SIZE * CHUNK_SIZE


## Inverse of local_to_index.
static func index_to_local(index: int) -> Vector3i:
	var x := index % CHUNK_SIZE
	var y := (index / CHUNK_SIZE) % CHUNK_SIZE
	var z := index / (CHUNK_SIZE * CHUNK_SIZE)
	return Vector3i(x, y, z)


## True if local_pos is within [0, CHUNK_SIZE - 1] on every axis.
static func is_in_bounds(local_pos: Vector3i) -> bool:
	return (
		local_pos.x >= 0 and local_pos.x < CHUNK_SIZE
		and local_pos.y >= 0 and local_pos.y < CHUNK_SIZE
		and local_pos.z >= 0 and local_pos.z < CHUNK_SIZE
	)

extends GutTest

# M1: tests for src/core/world_coords.gd — the pure chunk/world coordinate
# math utility. Chunk size is 16^3. Negative-coordinate floor-division
# correctness is the whole point of this file: integer division in GDScript
# truncates toward zero, which gives the wrong chunk/local values for
# negative world positions, so these tests hammer that boundary hard.

const WorldCoords = preload("res://src/core/world_coords.gd")

var _sample_axis_values := [-17, -16, -1, 0, 15, 16, 17]


func test_chunk_size_is_16():
	assert_eq(WorldCoords.CHUNK_SIZE, 16)


# --- world_to_chunk -----------------------------------------------------

func test_world_to_chunk_axis_values():
	# expected = floor(v / 16.0), computed independently of implementation
	var expected := {
		-17: -2,
		-16: -1,
		-1: -1,
		0: 0,
		15: 0,
		16: 1,
		17: 1,
	}
	for v in _sample_axis_values:
		var chunk := WorldCoords.world_to_chunk(Vector3i(v, v, v))
		assert_eq(chunk, Vector3i(expected[v], expected[v], expected[v]),
			"world_to_chunk failed for v=%d" % v)


func test_world_to_chunk_mixed_axes():
	# Mix positive/negative/zero across axes independently to catch any
	# accidental coupling between x/y/z in the implementation.
	var chunk := WorldCoords.world_to_chunk(Vector3i(-17, 16, 0))
	assert_eq(chunk, Vector3i(-2, 1, 0))

	chunk = WorldCoords.world_to_chunk(Vector3i(15, -1, 17))
	assert_eq(chunk, Vector3i(0, -1, 1))


# --- chunk_origin_to_world -----------------------------------------------

func test_chunk_origin_to_world():
	assert_eq(WorldCoords.chunk_origin_to_world(Vector3i(0, 0, 0)), Vector3i(0, 0, 0))
	assert_eq(WorldCoords.chunk_origin_to_world(Vector3i(1, 0, 0)), Vector3i(16, 0, 0))
	assert_eq(WorldCoords.chunk_origin_to_world(Vector3i(-1, 0, 0)), Vector3i(-16, 0, 0))
	assert_eq(WorldCoords.chunk_origin_to_world(Vector3i(-2, 3, -4)), Vector3i(-32, 48, -64))


# --- world_to_local -------------------------------------------------------

func test_world_to_local_axis_values_always_in_range():
	var expected := {
		-17: 15,
		-16: 0,
		-1: 15,
		0: 0,
		15: 15,
		16: 0,
		17: 1,
	}
	for v in _sample_axis_values:
		var local := WorldCoords.world_to_local(Vector3i(v, v, v))
		assert_eq(local, Vector3i(expected[v], expected[v], expected[v]),
			"world_to_local failed for v=%d" % v)
		assert_true(local.x >= 0 and local.x < 16, "local.x in [0,15] for v=%d" % v)
		assert_true(local.y >= 0 and local.y < 16, "local.y in [0,15] for v=%d" % v)
		assert_true(local.z >= 0 and local.z < 16, "local.z in [0,15] for v=%d" % v)


func test_world_to_local_never_negative_for_wide_sweep():
	# Sweep a wide range including deeply negative coordinates and make sure
	# world_to_local never produces a negative or out-of-range component.
	for v in range(-50, 51):
		var local := WorldCoords.world_to_local(Vector3i(v, v, v))
		assert_true(local.x >= 0 and local.x < 16,
			"world_to_local(%d) produced out-of-range local %s" % [v, local])


# --- round-trip: chunk_origin_to_world(world_to_chunk(p)) + world_to_local(p) == p

func test_roundtrip_positive_and_negative_positions():
	var positions := [
		Vector3i(0, 0, 0),
		Vector3i(1, 2, 3),
		Vector3i(15, 15, 15),
		Vector3i(16, 16, 16),
		Vector3i(-1, -1, -1),
		Vector3i(-16, -16, -16),
		Vector3i(-17, -17, -17),
		Vector3i(-1, 5, -33),
		Vector3i(100, -100, 7),
		Vector3i(-200, 33, -1),
	]
	for p in positions:
		var chunk := WorldCoords.world_to_chunk(p)
		var local := WorldCoords.world_to_local(p)
		var rebuilt := WorldCoords.chunk_origin_to_world(chunk) + local
		assert_eq(rebuilt, p, "roundtrip failed for p=%s (chunk=%s local=%s)" % [p, chunk, local])


# --- local_to_index / index_to_local round-trip --------------------------

func test_index_roundtrip_full_range():
	for x in range(16):
		for y in range(16):
			for z in range(16):
				var local := Vector3i(x, y, z)
				var index := WorldCoords.local_to_index(local)
				assert_true(index >= 0 and index < 4096,
					"index out of [0,4095] for local=%s -> %d" % [local, index])
				var back := WorldCoords.index_to_local(index)
				assert_eq(back, local, "index roundtrip failed for local=%s" % local)


func test_index_covers_all_4096_values_uniquely():
	var seen := {}
	for x in range(16):
		for y in range(16):
			for z in range(16):
				var index := WorldCoords.local_to_index(Vector3i(x, y, z))
				assert_false(seen.has(index), "duplicate index %d" % index)
				seen[index] = true
	assert_eq(seen.size(), 4096)


func test_index_boundary_values():
	assert_eq(WorldCoords.local_to_index(Vector3i(0, 0, 0)), 0)
	assert_eq(WorldCoords.local_to_index(Vector3i(15, 15, 15)), 4095)


# --- is_in_bounds ----------------------------------------------------------

func test_is_in_bounds_true_cases():
	assert_true(WorldCoords.is_in_bounds(Vector3i(0, 0, 0)))
	assert_true(WorldCoords.is_in_bounds(Vector3i(15, 15, 15)))
	assert_true(WorldCoords.is_in_bounds(Vector3i(7, 0, 15)))


func test_is_in_bounds_false_cases():
	assert_false(WorldCoords.is_in_bounds(Vector3i(-1, 0, 0)))
	assert_false(WorldCoords.is_in_bounds(Vector3i(0, -1, 0)))
	assert_false(WorldCoords.is_in_bounds(Vector3i(0, 0, -1)))
	assert_false(WorldCoords.is_in_bounds(Vector3i(16, 0, 0)))
	assert_false(WorldCoords.is_in_bounds(Vector3i(0, 16, 0)))
	assert_false(WorldCoords.is_in_bounds(Vector3i(0, 0, 16)))
	assert_false(WorldCoords.is_in_bounds(Vector3i(16, 16, 16)))

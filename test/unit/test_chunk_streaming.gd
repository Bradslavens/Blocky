extends GutTest

# M7 (pure half) — chunk_streaming.gd: given a player position and a view
# radius, which chunks should be loaded, and what changes when they move.


func test_vertical_range_covers_terrain():
	# Streaming is a cylinder, not a sphere: terrain only spans
	# [MIN_HEIGHT, MAX_HEIGHT], so every column loads that full y range and
	# the radius only applies horizontally.
	assert_lte(ChunkStreaming.Y_CHUNK_MIN * WorldCoords.CHUNK_SIZE,
		TerrainGenerator.MIN_HEIGHT, "Vertical range must reach terrain floor")
	assert_gte((ChunkStreaming.Y_CHUNK_MAX + 1) * WorldCoords.CHUNK_SIZE - 1,
		TerrainGenerator.MAX_HEIGHT, "Vertical range must reach terrain ceiling")


func test_radius_zero_loads_only_the_player_column():
	var desired := ChunkStreaming.desired_chunks(Vector3.ZERO, 0)
	var expected_height := ChunkStreaming.Y_CHUNK_MAX - ChunkStreaming.Y_CHUNK_MIN + 1
	assert_eq(desired.size(), expected_height, "Radius 0 = one column of chunks")
	for c: Vector3i in desired:
		assert_eq(c.x, 0, "Column must be at chunk x 0")
		assert_eq(c.z, 0, "Column must be at chunk z 0")


func test_radius_one_loads_a_three_by_three_of_columns():
	var desired := ChunkStreaming.desired_chunks(Vector3.ZERO, 1)
	var columns := {}
	for c: Vector3i in desired:
		columns[Vector2i(c.x, c.z)] = true
	assert_eq(columns.size(), 9, "Radius 1 = 3x3 columns")


func test_desired_chunks_has_no_duplicates():
	var desired := ChunkStreaming.desired_chunks(Vector3(5, 40, -3), 2)
	var seen := {}
	for c: Vector3i in desired:
		assert_false(seen.has(c), "Duplicate chunk %s" % c)
		seen[c] = true


func test_centers_on_the_players_chunk():
	# Player deep in negative space must get chunks around themselves, not
	# around the origin — this is where truncating division would bite.
	var desired := ChunkStreaming.desired_chunks(Vector3(-40.0, 32.0, -40.0), 1)
	var columns := {}
	for c: Vector3i in desired:
		columns[Vector2i(c.x, c.z)] = true
	# world -40 -> chunk -3 (floor(-40/16) == -3)
	assert_true(columns.has(Vector2i(-3, -3)), "Must include the player's own column")
	assert_true(columns.has(Vector2i(-4, -4)), "Must include the -1 neighbor")
	assert_true(columns.has(Vector2i(-2, -2)), "Must include the +1 neighbor")
	assert_false(columns.has(Vector2i(0, 0)), "Must not be centered on the origin")


func test_fractional_position_maps_to_containing_chunk():
	var a := ChunkStreaming.desired_chunks(Vector3(-0.5, 32.0, -0.5), 0)
	assert_eq(a[0].x, -1, "world -0.5 is inside chunk -1, not chunk 0")
	assert_eq(a[0].z, -1, "world -0.5 is inside chunk -1, not chunk 0")


func test_delta_from_empty_loads_everything():
	var desired := ChunkStreaming.desired_chunks(Vector3.ZERO, 1)
	var delta := ChunkStreaming.compute_delta([], desired)
	assert_eq(delta["to_load"].size(), desired.size(), "All chunks are new")
	assert_eq(delta["to_unload"].size(), 0, "Nothing to unload yet")


func test_delta_with_no_movement_is_empty():
	var desired := ChunkStreaming.desired_chunks(Vector3.ZERO, 1)
	var delta := ChunkStreaming.compute_delta(desired, desired)
	assert_eq(delta["to_load"].size(), 0, "Standing still loads nothing")
	assert_eq(delta["to_unload"].size(), 0, "Standing still unloads nothing")


func test_delta_unloads_chunks_left_behind():
	var loaded := ChunkStreaming.desired_chunks(Vector3.ZERO, 1)
	# Move one full chunk along +x.
	var desired := ChunkStreaming.desired_chunks(Vector3(16, 0, 0), 1)
	var delta := ChunkStreaming.compute_delta(loaded, desired)
	assert_gt(delta["to_load"].size(), 0, "Moving reveals new chunks")
	assert_gt(delta["to_unload"].size(), 0, "Moving leaves chunks behind")
	# The trailing column (x = -1) is now out of range.
	for c: Vector3i in delta["to_unload"]:
		assert_eq(c.x, -1, "Only the trailing column should unload")
	# The leading column (x = 2) is newly in range.
	for c: Vector3i in delta["to_load"]:
		assert_eq(c.x, 2, "Only the leading column should load")


func test_delta_load_and_unload_are_disjoint():
	var loaded := ChunkStreaming.desired_chunks(Vector3.ZERO, 2)
	var desired := ChunkStreaming.desired_chunks(Vector3(32, 0, 16), 2)
	var delta := ChunkStreaming.compute_delta(loaded, desired)
	var load_set := {}
	for c: Vector3i in delta["to_load"]:
		load_set[c] = true
	for c: Vector3i in delta["to_unload"]:
		assert_false(load_set.has(c), "Chunk %s both loaded and unloaded" % c)


func test_delta_applied_reaches_the_desired_set():
	# The real invariant: loaded - to_unload + to_load == desired.
	var loaded := ChunkStreaming.desired_chunks(Vector3.ZERO, 1)
	var desired := ChunkStreaming.desired_chunks(Vector3(16, 0, 16), 1)
	var delta := ChunkStreaming.compute_delta(loaded, desired)
	var result := {}
	for c: Vector3i in loaded:
		result[c] = true
	for c: Vector3i in delta["to_unload"]:
		result.erase(c)
	for c: Vector3i in delta["to_load"]:
		result[c] = true
	assert_eq(result.size(), desired.size(), "Applied delta must match desired size")
	for c: Vector3i in desired:
		assert_true(result.has(c), "Applied delta is missing %s" % c)


func test_load_order_is_nearest_first():
	# Chunks under the player should appear before distant ones, or the world
	# visibly fills in from the outside.
	var desired := ChunkStreaming.desired_chunks(Vector3.ZERO, 3)
	var delta := ChunkStreaming.compute_delta([], desired)
	var to_load: Array = delta["to_load"]
	var previous := -1.0
	for c: Vector3i in to_load:
		var d := Vector2(c.x, c.z).length()
		assert_gte(d, previous - 0.001, "Load order must not jump outward then back")
		previous = d


func test_is_in_range_matches_desired_set():
	var center := Vector3(100, 30, -70)
	var desired := ChunkStreaming.desired_chunks(center, 2)
	for c: Vector3i in desired:
		assert_true(ChunkStreaming.is_in_range(center, 2, c),
			"%s is in the desired set so must be in range" % c)
	assert_false(ChunkStreaming.is_in_range(center, 2, Vector3i(999, 0, 999)),
		"Distant chunk must be out of range")

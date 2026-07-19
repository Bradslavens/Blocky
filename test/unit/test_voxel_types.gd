extends GutTest

# M3 — voxel_types.gd: block id table and per-block properties.


func test_air_is_zero():
	# Air must be 0 so a zeroed PackedByteArray is an empty chunk.
	assert_eq(VoxelTypes.AIR, 0, "AIR must be id 0")


func test_all_ids_are_distinct():
	var ids := [
		VoxelTypes.AIR, VoxelTypes.GRASS, VoxelTypes.DIRT, VoxelTypes.STONE,
		VoxelTypes.SAND, VoxelTypes.WATER, VoxelTypes.WOOD, VoxelTypes.LEAVES,
	]
	var seen := {}
	for id in ids:
		assert_false(seen.has(id), "Duplicate block id: %d" % id)
		seen[id] = true


func test_all_ids_fit_in_a_byte():
	# Chunk storage is a PackedByteArray, so ids must stay in [0, 255].
	for id in VoxelTypes.ALL_IDS:
		assert_between(id, 0, 255, "Block id %d must fit in a byte" % id)


func test_air_is_not_solid():
	assert_false(VoxelTypes.is_solid(VoxelTypes.AIR), "AIR must not be solid")


func test_water_is_not_solid():
	# Water is visible but walk-through — it must not generate collision.
	assert_false(VoxelTypes.is_solid(VoxelTypes.WATER), "WATER must not be solid")


func test_terrain_blocks_are_solid():
	for id in [VoxelTypes.GRASS, VoxelTypes.DIRT, VoxelTypes.STONE,
			VoxelTypes.SAND, VoxelTypes.WOOD, VoxelTypes.LEAVES]:
		assert_true(VoxelTypes.is_solid(id), "Block id %d should be solid" % id)


func test_is_solid_on_unknown_id_is_false():
	assert_false(VoxelTypes.is_solid(200), "Unknown ids must default to not solid")


func test_every_block_has_a_color():
	for id in VoxelTypes.ALL_IDS:
		var c := VoxelTypes.color(id)
		assert_typeof(c, TYPE_COLOR, "color(%d) must return a Color" % id)


func test_air_color_is_transparent():
	assert_eq(VoxelTypes.color(VoxelTypes.AIR).a, 0.0, "AIR must be fully transparent")


func test_solid_colors_are_opaque():
	for id in [VoxelTypes.GRASS, VoxelTypes.DIRT, VoxelTypes.STONE,
			VoxelTypes.SAND, VoxelTypes.WOOD, VoxelTypes.LEAVES]:
		assert_eq(VoxelTypes.color(id).a, 1.0, "Block id %d must be opaque" % id)


func test_solid_colors_are_distinct():
	# Culled meshing bakes color into vertices; identical colors would make
	# biomes indistinguishable in the render.
	var seen := {}
	for id in [VoxelTypes.GRASS, VoxelTypes.DIRT, VoxelTypes.STONE,
			VoxelTypes.SAND, VoxelTypes.WOOD, VoxelTypes.LEAVES]:
		var key := VoxelTypes.color(id).to_html()
		assert_false(seen.has(key), "Duplicate color %s on block id %d" % [key, id])
		seen[key] = true


func test_color_on_unknown_id_returns_fallback():
	var c := VoxelTypes.color(200)
	assert_typeof(c, TYPE_COLOR, "Unknown ids must still return a Color")

extends GutTest

# M4 — terrain_generator.gd: deterministic voxel terrain generation.
#
# height_at() is the single source of truth for column height; generate()
# must call it for every column so neighboring chunks agree at shared
# borders by construction. These tests lean on that: rather than hardcoding
# which chunk a given world height falls into, they use WorldCoords to
# derive chunk_coord/local from a world position and then generate exactly
# that chunk, mirroring how a real consumer (the mesher) would query blocks
# near a chunk border.

const _SEED_A := 1234
const _SEED_B := 5678


## Generates the chunk containing world_pos and returns the block id there.
func _block_at(world_seed: int, world_pos: Vector3i) -> int:
	var chunk_coord := WorldCoords.world_to_chunk(world_pos)
	var chunk := TerrainGenerator.generate(world_seed, chunk_coord)
	var local := WorldCoords.world_to_local(world_pos)
	return chunk.get_block(local)


func _chunk_all_blocks(chunk: ChunkData) -> Array:
	var blocks := []
	for i in range(ChunkData.VOLUME):
		blocks.append(chunk.get_block(WorldCoords.index_to_local(i)))
	return blocks


# --- 1. Determinism -------------------------------------------------------

func test_generate_is_deterministic():
	var coord := Vector3i(2, 1, -3)
	var chunk_a := TerrainGenerator.generate(_SEED_A, coord)
	var chunk_b := TerrainGenerator.generate(_SEED_A, coord)
	assert_eq(_chunk_all_blocks(chunk_a), _chunk_all_blocks(chunk_b),
		"generate() must be byte-identical across calls with the same seed/coord")


# --- 2. Different seeds ⇒ different terrain --------------------------------

func test_different_seeds_produce_different_terrain():
	var coord := Vector3i(0, 1, 0)
	var chunk_a := TerrainGenerator.generate(_SEED_A, coord)
	var chunk_b := TerrainGenerator.generate(_SEED_B, coord)
	assert_ne(_chunk_all_blocks(chunk_a), _chunk_all_blocks(chunk_b),
		"Different seeds must not produce identical terrain")


# --- 3. Different chunk coords, same seed ⇒ different terrain -------------

func test_different_coords_produce_different_terrain():
	var chunk_a := TerrainGenerator.generate(_SEED_A, Vector3i(0, 1, 0))
	var chunk_b := TerrainGenerator.generate(_SEED_A, Vector3i(5, 1, 0))
	assert_ne(_chunk_all_blocks(chunk_a), _chunk_all_blocks(chunk_b),
		"Different chunk coords must not produce identical terrain")


# --- 4. height_at determinism and range ------------------------------------

func test_height_at_is_deterministic():
	for x in [-1000, -33, -1, 0, 1, 33, 1000]:
		for z in [-500, -1, 0, 17, 500]:
			var h1 := TerrainGenerator.height_at(_SEED_A, x, z)
			var h2 := TerrainGenerator.height_at(_SEED_A, x, z)
			assert_eq(h1, h2, "height_at must be deterministic for (%d,%d)" % [x, z])


func test_height_at_always_within_range_wide_sweep():
	for x in range(-200, 201, 7):
		for z in range(-200, 201, 11):
			var h := TerrainGenerator.height_at(_SEED_A, x, z)
			assert_true(h >= TerrainGenerator.MIN_HEIGHT and h <= TerrainGenerator.MAX_HEIGHT,
				"height_at(%d,%d)=%d out of [%d,%d]" % [
					x, z, h, TerrainGenerator.MIN_HEIGHT, TerrainGenerator.MAX_HEIGHT])


# --- 5. Cross-chunk continuity ---------------------------------------------

func test_cross_chunk_continuity_positive_seam():
	# x=15 (chunk 0) is adjacent to x=16 (local x=0 of chunk 1).
	var z := 4
	var h15 := TerrainGenerator.height_at(_SEED_A, 15, z)
	var h16 := TerrainGenerator.height_at(_SEED_A, 16, z)
	# Both values must themselves be stable (sanity: not a fluke NaN/garbage).
	assert_eq(TerrainGenerator.height_at(_SEED_A, 15, z), h15)
	assert_eq(TerrainGenerator.height_at(_SEED_A, 16, z), h16)

	# The generated chunks must place their surface at exactly the height
	# height_at() reports for that world column, on both sides of the seam.
	var surface15 := _block_at(_SEED_A, Vector3i(15, h15, z))
	var surface16 := _block_at(_SEED_A, Vector3i(16, h16, z))
	assert_ne(surface15, VoxelTypes.AIR, "Surface block at seam x=15 must be solid")
	assert_ne(surface16, VoxelTypes.AIR, "Surface block at seam x=16 must be solid")
	# One above the reported surface must be air on both sides.
	assert_eq(_block_at(_SEED_A, Vector3i(15, h15 + 1, z)), VoxelTypes.AIR)
	assert_eq(_block_at(_SEED_A, Vector3i(16, h16 + 1, z)), VoxelTypes.AIR)


func test_cross_chunk_continuity_negative_seam():
	# x=-1 (chunk -1) is adjacent to x=0 (local x=0 of chunk 0).
	var z := -9
	var h_neg1 := TerrainGenerator.height_at(_SEED_A, -1, z)
	var h_0 := TerrainGenerator.height_at(_SEED_A, 0, z)

	var surface_neg1 := _block_at(_SEED_A, Vector3i(-1, h_neg1, z))
	var surface_0 := _block_at(_SEED_A, Vector3i(0, h_0, z))
	assert_ne(surface_neg1, VoxelTypes.AIR, "Surface block at seam x=-1 must be solid")
	assert_ne(surface_0, VoxelTypes.AIR, "Surface block at seam x=0 must be solid")
	assert_eq(_block_at(_SEED_A, Vector3i(-1, h_neg1 + 1, z)), VoxelTypes.AIR)
	assert_eq(_block_at(_SEED_A, Vector3i(0, h_0 + 1, z)), VoxelTypes.AIR)


# --- 6. Column composition ---------------------------------------------------

func test_column_composition_air_surface_soil_stone():
	for probe: Vector3i in [Vector3i(42, 0, 7), Vector3i(-88, 0, 130), Vector3i(303, 0, -55)]:
		var wx := probe.x
		var wz := probe.z
		var h := TerrainGenerator.height_at(_SEED_A, wx, wz)
		var biome := TerrainGenerator.biome_at(_SEED_A, wx, wz)
		var expected_surface := (
			VoxelTypes.SAND if biome == TerrainGenerator.BIOME_DESERT else VoxelTypes.GRASS
		)
		var expected_soil := (
			VoxelTypes.SAND if biome == TerrainGenerator.BIOME_DESERT else VoxelTypes.DIRT
		)

		# Above the surface: air.
		assert_eq(_block_at(_SEED_A, Vector3i(wx, h + 1, wz)), VoxelTypes.AIR,
			"Above surface must be air at (%d,%d) h=%d" % [wx, wz, h])
		assert_eq(_block_at(_SEED_A, Vector3i(wx, h + 5, wz)), VoxelTypes.AIR,
			"Well above surface must be air at (%d,%d) h=%d" % [wx, wz, h])

		# The surface voxel matches the biome's surface block.
		assert_eq(_block_at(_SEED_A, Vector3i(wx, h, wz)), expected_surface,
			"Surface block mismatch at (%d,%d) h=%d biome=%d" % [wx, wz, h, biome])

		# Immediately below the surface: non-stone soil.
		var below := _block_at(_SEED_A, Vector3i(wx, h - 1, wz))
		assert_eq(below, expected_soil,
			"Soil layer mismatch at (%d,%d) h=%d biome=%d" % [wx, wz, h, biome])
		assert_ne(below, VoxelTypes.STONE, "Soil layer must not be stone")

		# Deep down: stone.
		var deep := _block_at(_SEED_A, Vector3i(wx, h - TerrainGenerator.SOIL_DEPTH - 5, wz))
		assert_eq(deep, VoxelTypes.STONE,
			"Deep column must be stone at (%d,%d) h=%d" % [wx, wz, h])


# --- 7. Biome consistency ----------------------------------------------------

func test_biome_at_is_deterministic():
	for coord: Vector3i in [Vector3i(10, 0, 10), Vector3i(-40, 0, 250), Vector3i(0, 0, 0)]:
		var b1 := TerrainGenerator.biome_at(_SEED_A, coord.x, coord.z)
		var b2 := TerrainGenerator.biome_at(_SEED_A, coord.x, coord.z)
		assert_eq(b1, b2, "biome_at must be deterministic for %s" % coord)


func test_biome_governs_surface_block_desert_and_grassland():
	# Search a wide spread of columns for at least one desert and one
	# grassland column, and confirm generate() puts the matching surface
	# block on top for each.
	var found_desert := false
	var found_grassland := false
	for x in range(-400, 401, 13):
		if found_desert and found_grassland:
			break
		for z in range(-400, 401, 17):
			var biome := TerrainGenerator.biome_at(_SEED_A, x, z)
			var h := TerrainGenerator.height_at(_SEED_A, x, z)
			var surface := _block_at(_SEED_A, Vector3i(x, h, z))
			if biome == TerrainGenerator.BIOME_DESERT and not found_desert:
				found_desert = true
				assert_eq(surface, VoxelTypes.SAND, "Desert column must have SAND on top")
			elif biome == TerrainGenerator.BIOME_GRASSLAND and not found_grassland:
				found_grassland = true
				assert_eq(surface, VoxelTypes.GRASS, "Grassland column must have GRASS on top")
			if found_desert and found_grassland:
				break
	assert_true(found_desert, "Test sweep never found a desert column — widen the search")
	assert_true(found_grassland, "Test sweep never found a grassland column — widen the search")


# --- 8. Extreme chunks: all air / all stone ---------------------------------

func test_chunk_entirely_above_max_height_is_all_air():
	# world_y range must start strictly above MAX_HEIGHT so no column's
	# surface (clamped to MAX_HEIGHT) can reach into this chunk.
	var chunk_y := (TerrainGenerator.MAX_HEIGHT / WorldCoords.CHUNK_SIZE) + 1
	var chunk := TerrainGenerator.generate(_SEED_A, Vector3i(3, chunk_y, -2))
	assert_false(chunk.is_any_solid(), "Chunk fully above MAX_HEIGHT must be all air")
	for block in _chunk_all_blocks(chunk):
		assert_eq(block, VoxelTypes.AIR)


func test_chunk_entirely_below_min_height_is_all_stone():
	# world_y range must end well below MIN_HEIGHT - SOIL_DEPTH so no
	# column's soil layer (which starts at the clamped-minimum surface at
	# worst) can reach into this chunk — guaranteeing solid stone throughout.
	var margin := TerrainGenerator.SOIL_DEPTH + WorldCoords.CHUNK_SIZE
	var chunk_y := -((TerrainGenerator.MIN_HEIGHT + margin) / WorldCoords.CHUNK_SIZE) - 1
	var chunk := TerrainGenerator.generate(_SEED_A, Vector3i(-5, chunk_y, 9))
	for block in _chunk_all_blocks(chunk):
		assert_eq(block, VoxelTypes.STONE)
	assert_true(chunk.is_any_solid(), "Chunk fully below MIN_HEIGHT must be solid")

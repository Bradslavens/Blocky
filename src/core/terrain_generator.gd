class_name TerrainGenerator
extends RefCounted

## Deterministic voxel terrain generation. Pure — no Node, no scene tree.
## FastNoiseLite is a RefCounted Resource (not a Node), so it is allowed here
## per the src/core/ rule.
##
## height_at() is the single source of truth for a column's terrain height.
## generate() calls it for every column instead of sampling noise with any
## chunk-local phase, so neighboring chunks agree on height at shared
## borders by construction — there is no separate "seam-fixing" logic.
## biome_at() plays the same role for biome selection.

## World-height bounds. Terrain is clamped into this range; the noise
## parameters below are tuned to stay comfortably inside it on their own,
## with the clamp as a hard safety net (also gives well-defined "all air
## above" / "all stone below" extremes for tests and the mesher).
const MIN_HEIGHT := 0
const MAX_HEIGHT := 64

const _BASE_HEIGHT := 32
const _HEIGHT_AMPLITUDE := 16
const _HEIGHT_NOISE_FREQUENCY := 0.02

## Biome ids returned by biome_at().
const BIOME_GRASSLAND := 0
const BIOME_DESERT := 1

const _BIOME_NOISE_FREQUENCY := 0.01
## biome noise (roughly [-1, 1]) above this value selects desert.
const _DESERT_THRESHOLD := 0.0

## Offset added to world_seed to derive the biome noise's seed, so biome
## selection is independent of height (changing one doesn't imply the
## other) while both stay deterministic functions of world_seed alone.
## Value is arbitrary — just needs to decorrelate the two noise fields.
const _BIOME_SEED_OFFSET := 104729

## Number of soil (DIRT/SAND) blocks beneath the surface before STONE.
const SOIL_DEPTH := 4


static func _make_height_noise(world_seed: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = world_seed
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.frequency = _HEIGHT_NOISE_FREQUENCY
	return noise


static func _make_biome_noise(world_seed: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = world_seed + _BIOME_SEED_OFFSET
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.frequency = _BIOME_NOISE_FREQUENCY
	return noise


static func _sample_height(noise: FastNoiseLite, world_x: int, world_z: int) -> int:
	var n := noise.get_noise_2d(float(world_x), float(world_z))  # ~[-1, 1]
	var h := int(round(_BASE_HEIGHT + n * _HEIGHT_AMPLITUDE))
	return clampi(h, MIN_HEIGHT, MAX_HEIGHT)


static func _sample_biome(noise: FastNoiseLite, world_x: int, world_z: int) -> int:
	var n := noise.get_noise_2d(float(world_x), float(world_z))  # ~[-1, 1]
	if n > _DESERT_THRESHOLD:
		return BIOME_DESERT
	return BIOME_GRASSLAND


## The terrain height (world-space y of the topmost solid block) at a world
## column. Deterministic in world_seed/world_x/world_z; always within
## [MIN_HEIGHT, MAX_HEIGHT]. This is the single source of truth generate()
## uses, so chunks agree on height across shared borders.
static func height_at(world_seed: int, world_x: int, world_z: int) -> int:
	return _sample_height(_make_height_noise(world_seed), world_x, world_z)


## The biome id at a world column. Deterministic in world_seed/world_x/world_z.
static func biome_at(world_seed: int, world_x: int, world_z: int) -> int:
	return _sample_biome(_make_biome_noise(world_seed), world_x, world_z)


## Generate a full chunk of terrain for chunk_coord under world_seed.
## Every column samples height_at/biome_at's underlying noise at its world
## (not local) position, so this agrees with height_at()/biome_at() and
## with neighboring chunks by construction.
static func generate(world_seed: int, chunk_coord: Vector3i) -> ChunkData:
	var chunk := ChunkData.new()
	var origin := WorldCoords.chunk_origin_to_world(chunk_coord)
	var height_noise := _make_height_noise(world_seed)
	var biome_noise := _make_biome_noise(world_seed)

	for local_x in range(WorldCoords.CHUNK_SIZE):
		var world_x := origin.x + local_x
		for local_z in range(WorldCoords.CHUNK_SIZE):
			var world_z := origin.z + local_z
			var surface_height := _sample_height(height_noise, world_x, world_z)
			var biome := _sample_biome(biome_noise, world_x, world_z)
			var surface_block := VoxelTypes.GRASS
			var soil_block := VoxelTypes.DIRT
			if biome == BIOME_DESERT:
				surface_block = VoxelTypes.SAND
				soil_block = VoxelTypes.SAND

			for local_y in range(WorldCoords.CHUNK_SIZE):
				var world_y := origin.y + local_y
				var depth := surface_height - world_y
				if depth < 0:
					continue  # above the surface: leave as AIR (default fill)
				var block: int
				if depth == 0:
					block = surface_block
				elif depth <= SOIL_DEPTH:
					block = soil_block
				else:
					block = VoxelTypes.STONE
				chunk.set_block(Vector3i(local_x, local_y, local_z), block)

	return chunk

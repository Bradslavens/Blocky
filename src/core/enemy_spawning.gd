class_name EnemySpawning
extends RefCounted

## Deterministic spawn/despawn policy, riding on top of chunk streaming.
## Pure — the manager node (M18) applies these decisions but makes none of
## them, exactly as ChunkManager does with ChunkStreaming.
##
## DETERMINISM: a spawn point is a function of (world_seed, chunk column)
## alone — never of iteration order, wall-clock time, or how the player got
## here. So walking away and back finds the same enemy layout, and a test can
## assert on exact positions. Candidates are gathered per column and sorted by
## column coordinate before the population cap truncates them, so the cap
## takes a stable prefix rather than an arbitrary subset.
##
## DISTANCES ARE HORIZONTAL (XZ), like EnemyBrain's aggro: a player standing
## on a mountain must not stop spawning the valley below, and an enemy in a
## cave under the player's feet is "here", not "far away".

## Enemy type ids, chosen by the biome the spawn point stands in.
const ENEMY_SLIME := 0
const ENEMY_SCORPION := 1

## Spawn band around the player. The minimum keeps enemies from materializing
## in view; the maximum, together with DESPAWN_RADIUS, must stay inside the
## streamed region (view_radius 5 chunks == 80 blocks) or enemies would be
## asked to stand on chunks that do not exist yet.
const MIN_SPAWN_DISTANCE := 24.0
const MAX_SPAWN_DISTANCE := 56.0

## Must exceed MAX_SPAWN_DISTANCE, or an enemy could be spawned and culled on
## alternating frames; must stay under the streamed radius so a live enemy
## always has ground beneath it.
const DESPAWN_RADIUS := 72.0

## Global population ceiling. The manager passes its own, but this is the
## tuned default and documents the intended density.
const DEFAULT_POPULATION_CAP := 24

## Probability that a given chunk column hosts a spawn point at all. Keeping
## this well under 1 is what makes the world feel sparse rather than carpeted;
## at most one enemy per column regardless.
const SPAWN_CHANCE_PER_COLUMN := 0.35

## Odd 64-bit constants for the splitmix64-style mixer below. Arbitrary, but
## they must stay fixed: changing them re-rolls every world's enemy layout.
const _SEED_MIX_A := -7046029254386353131  # 0x9E3779B97F4A7C15 as int64
const _SEED_MIX_B := -4658895280553007687  # 0xBF58476D1CE4E5B9 as int64
const _SEED_MIX_C := -7723592293110705685  # 0x94D049BB133111EB as int64
const _COLUMN_X_PRIME := 73856093
const _COLUMN_Z_PRIME := 19349663


## The enemy that belongs in a biome. Total over TerrainGenerator's biome ids;
## anything unrecognized falls back to the grassland enemy rather than failing,
## so adding a biome can't crash spawning before its enemy exists.
static func enemy_type_for_biome(biome: int) -> int:
	if biome == TerrainGenerator.BIOME_DESERT:
		return ENEMY_SCORPION
	return ENEMY_SLIME


## Deterministic 64-bit mix of a world seed and a chunk column. Adjacent
## columns must not produce correlated streams (they would spawn in visible
## rows), hence a real avalanche mixer rather than a plain sum.
static func _column_seed(world_seed: int, chunk_x: int, chunk_z: int) -> int:
	var h := world_seed * _SEED_MIX_A
	h ^= chunk_x * _COLUMN_X_PRIME
	h ^= chunk_z * _COLUMN_Z_PRIME
	h = (h ^ (h >> 30)) * _SEED_MIX_B
	h = (h ^ (h >> 27)) * _SEED_MIX_C
	return h ^ (h >> 31)


## Horizontal distance between two world positions.
static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## The spawn point a column would host, or null if it hosts none. Split out
## so the roll and the placement stay one deterministic unit per column.
static func _column_candidate(world_seed: int, chunk_x: int, chunk_z: int) -> Variant:
	var rng := RandomNumberGenerator.new()
	rng.seed = _column_seed(world_seed, chunk_x, chunk_z)
	if rng.randf() > SPAWN_CHANCE_PER_COLUMN:
		return null

	var origin := WorldCoords.chunk_origin_to_world(Vector3i(chunk_x, 0, chunk_z))
	var world_x := origin.x + rng.randi_range(0, WorldCoords.CHUNK_SIZE - 1)
	var world_z := origin.z + rng.randi_range(0, WorldCoords.CHUNK_SIZE - 1)
	# +0.5 centers the enemy on its block; +1 puts its feet on the surface
	# rather than inside the topmost solid voxel.
	var surface := TerrainGenerator.height_at(world_seed, world_x, world_z)
	var position := Vector3(float(world_x) + 0.5, float(surface + 1), float(world_z) + 0.5)
	var biome := TerrainGenerator.biome_at(world_seed, world_x, world_z)
	return {"position": position, "type": enemy_type_for_biome(biome)}


## Spawn requests for the currently loaded world.
##
## `loaded_chunks` is the streamer's chunk set — it lists every vertical level
## of a column, so columns are de-duplicated here: a column hosts at most one
## enemy no matter how tall it is.
##
## Returns an Array of {"position": Vector3, "type": int}, at most
## `population_cap - current_population` entries, each inside the spawn band
## around `player_pos`.
static func compute_spawns(
	world_seed: int,
	loaded_chunks: Array,
	player_pos: Vector3,
	current_population: int,
	population_cap: int
) -> Array:
	var room := maxi(population_cap - current_population, 0)
	if room == 0:
		return []

	var columns := {}
	for c: Vector3i in loaded_chunks:
		columns[Vector2i(c.x, c.z)] = true

	# Sorted so the cap below truncates a stable prefix: without this the
	# result would depend on the order chunks happened to stream in.
	var sorted_columns := columns.keys()
	sorted_columns.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.x != b.x:
			return a.x < b.x
		return a.y < b.y
	)

	var spawns: Array = []
	for column: Vector2i in sorted_columns:
		var candidate: Variant = _column_candidate(world_seed, column.x, column.y)
		if candidate == null:
			continue
		var distance := _flat_distance(candidate["position"], player_pos)
		if distance < MIN_SPAWN_DISTANCE or distance > MAX_SPAWN_DISTANCE:
			continue
		spawns.append(candidate)
		if spawns.size() == room:
			break

	return spawns


## Indices into `enemy_positions` of the enemies that have fallen outside the
## despawn radius. Indices (not positions) so the caller can map straight back
## to its own node list, and duplicates at the same position stay distinct.
static func compute_despawns(enemy_positions: Array, player_pos: Vector3) -> Array:
	var doomed: Array = []
	for i in range(enemy_positions.size()):
		if _flat_distance(enemy_positions[i], player_pos) > DESPAWN_RADIUS:
			doomed.append(i)
	return doomed

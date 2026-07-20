extends GutTest

# M15 — deterministic spawn/despawn rules that piggyback on chunk streaming.
# Pure: given a seed, the loaded chunk set, the player position and the current
# population, it answers with spawn requests (surface position + biome-chosen
# type) inside a distance band around the player, under a global cap; plus the
# set of enemies that have drifted beyond the despawn radius.

const EPS := 0.0001

# Big enough that the ring straddles the whole spawn band whatever the seed.
const RING := 6


# Every chunk coord (all vertical levels, as the streamer really reports them)
# for columns in [-radius, radius] around the origin column.
func _chunk_ring(radius := RING) -> Array:
	var chunks := []
	for cx in range(-radius, radius + 1):
		for cz in range(-radius, radius + 1):
			for cy in range(ChunkStreaming.Y_CHUNK_MIN, ChunkStreaming.Y_CHUNK_MAX + 1):
				chunks.append(Vector3i(cx, cy, cz))
	return chunks


func _positions(spawns: Array) -> Array:
	var out := []
	for s: Dictionary in spawns:
		out.append(s["position"])
	return out


func test_no_chunks_loaded_yields_no_spawns():
	var spawns := EnemySpawning.compute_spawns(1, [], Vector3.ZERO, 0, 32)
	assert_eq(spawns.size(), 0, "With nothing streamed in there is nowhere to spawn")


func test_spawns_are_deterministic_for_the_same_inputs():
	var chunks := _chunk_ring()
	var a := EnemySpawning.compute_spawns(7, chunks, Vector3.ZERO, 0, 32)
	var b := EnemySpawning.compute_spawns(7, chunks, Vector3.ZERO, 0, 32)
	assert_gt(a.size(), 0, "The ring must produce spawns, or this test proves nothing")
	assert_eq(_positions(a), _positions(b), "Same seed and chunks must spawn identically")


func test_spawns_do_not_depend_on_chunk_list_order():
	var chunks := _chunk_ring()
	var shuffled := chunks.duplicate()
	shuffled.reverse()
	var a := EnemySpawning.compute_spawns(7, chunks, Vector3.ZERO, 0, 32)
	var b := EnemySpawning.compute_spawns(7, shuffled, Vector3.ZERO, 0, 32)
	assert_eq(_positions(a), _positions(b),
		"Spawn output must not depend on the order chunks were streamed in")


func test_different_seeds_give_different_spawns():
	var chunks := _chunk_ring()
	var a := EnemySpawning.compute_spawns(7, chunks, Vector3.ZERO, 0, 32)
	var b := EnemySpawning.compute_spawns(8, chunks, Vector3.ZERO, 0, 32)
	assert_ne(_positions(a), _positions(b), "A different world seed must lay out enemies differently")


func test_all_spawns_lie_within_the_distance_band():
	var spawns := EnemySpawning.compute_spawns(3, _chunk_ring(), Vector3.ZERO, 0, 64)
	assert_gt(spawns.size(), 0, "The ring must produce spawns, or this test proves nothing")
	for s: Dictionary in spawns:
		var pos: Vector3 = s["position"]
		var d := Vector2(pos.x, pos.z).length()
		assert_between(d, EnemySpawning.MIN_SPAWN_DISTANCE, EnemySpawning.MAX_SPAWN_DISTANCE,
			"Enemies must not pop in on top of the player nor out past the band")


func test_distance_band_is_measured_horizontally():
	# A player high above the terrain must still spawn enemies: a spherical
	# test would push every surface column out of the band.
	var high := Vector3(0, 200, 0)
	var spawns := EnemySpawning.compute_spawns(3, _chunk_ring(), high, 0, 64)
	assert_gt(spawns.size(), 0, "Spawn distance must ignore the player's height")


func test_chunks_under_the_player_do_not_spawn():
	var chunks := []
	for cy in range(ChunkStreaming.Y_CHUNK_MIN, ChunkStreaming.Y_CHUNK_MAX + 1):
		chunks.append(Vector3i(0, cy, 0))
	var spawns := EnemySpawning.compute_spawns(3, chunks, Vector3.ZERO, 0, 32)
	assert_eq(spawns.size(), 0, "The player's own chunk is inside the minimum distance")


func test_population_cap_limits_the_spawn_count():
	var spawns := EnemySpawning.compute_spawns(5, _chunk_ring(), Vector3.ZERO, 0, 3)
	assert_eq(spawns.size(), 3, "A cap of 3 with an empty field must ask for exactly 3")


func test_cap_accounts_for_the_existing_population():
	var spawns := EnemySpawning.compute_spawns(5, _chunk_ring(), Vector3.ZERO, 2, 3)
	assert_eq(spawns.size(), 1, "Two already alive under a cap of 3 leaves room for one")


func test_no_spawns_once_the_cap_is_reached():
	var spawns := EnemySpawning.compute_spawns(5, _chunk_ring(), Vector3.ZERO, 32, 32)
	assert_eq(spawns.size(), 0, "A full field must not ask for more enemies")


func test_population_over_the_cap_is_not_negative_room():
	var spawns := EnemySpawning.compute_spawns(5, _chunk_ring(), Vector3.ZERO, 99, 32)
	assert_eq(spawns.size(), 0, "Over-cap population must clamp to zero room, not wrap around")


func test_capped_spawns_are_a_prefix_of_the_uncapped_ones():
	var chunks := _chunk_ring()
	var full := EnemySpawning.compute_spawns(5, chunks, Vector3.ZERO, 0, 64)
	var capped := EnemySpawning.compute_spawns(5, chunks, Vector3.ZERO, 0, 4)
	assert_gt(full.size(), 4, "Need more candidates than the cap for this test to mean anything")
	assert_eq(_positions(capped), _positions(full).slice(0, 4),
		"Capping must deterministically take the same first candidates, not a fresh selection")


func test_at_most_one_spawn_per_chunk_column():
	var spawns := EnemySpawning.compute_spawns(11, _chunk_ring(), Vector3.ZERO, 0, 999)
	assert_gt(spawns.size(), 0, "The ring must produce spawns, or this test proves nothing")
	var columns := {}
	for s: Dictionary in spawns:
		var pos: Vector3 = s["position"]
		var chunk := WorldCoords.world_to_chunk(Vector3i(floori(pos.x), 0, floori(pos.z)))
		var column := Vector2i(chunk.x, chunk.z)
		assert_false(columns.has(column),
			"A chunk column loaded at several heights must still spawn at most once")
		columns[column] = true


func test_spawn_y_sits_on_the_surface():
	var spawns := EnemySpawning.compute_spawns(3, _chunk_ring(), Vector3.ZERO, 0, 64)
	assert_gt(spawns.size(), 0, "The ring must produce spawns, or this test proves nothing")
	for s: Dictionary in spawns:
		var pos: Vector3 = s["position"]
		var surface := TerrainGenerator.height_at(3, floori(pos.x), floori(pos.z))
		assert_almost_eq(pos.y, float(surface + 1), EPS,
			"Enemies must stand on the topmost solid block, not inside it or in the air")


func test_spawn_type_matches_the_biome_at_its_column():
	var spawns := EnemySpawning.compute_spawns(3, _chunk_ring(), Vector3.ZERO, 0, 64)
	assert_gt(spawns.size(), 0, "The ring must produce spawns, or this test proves nothing")
	for s: Dictionary in spawns:
		var pos: Vector3 = s["position"]
		var biome := TerrainGenerator.biome_at(3, floori(pos.x), floori(pos.z))
		assert_eq(s["type"], EnemySpawning.enemy_type_for_biome(biome),
			"Each enemy's type must match the biome it stands in")


func test_biome_to_enemy_type_mapping():
	assert_eq(EnemySpawning.enemy_type_for_biome(TerrainGenerator.BIOME_GRASSLAND),
		EnemySpawning.ENEMY_SLIME, "Grassland is slime country")
	assert_eq(EnemySpawning.enemy_type_for_biome(TerrainGenerator.BIOME_DESERT),
		EnemySpawning.ENEMY_SCORPION, "Desert is scorpion country")


func test_both_enemy_types_appear_across_a_wide_world():
	var spawns := EnemySpawning.compute_spawns(3, _chunk_ring(10), Vector3.ZERO, 0, 999)
	var seen := {}
	for s: Dictionary in spawns:
		seen[s["type"]] = true
	assert_true(seen.has(EnemySpawning.ENEMY_SLIME), "A wide world must contain grassland enemies")
	assert_true(seen.has(EnemySpawning.ENEMY_SCORPION), "A wide world must contain desert enemies")


func test_despawn_selects_only_the_distant_enemies():
	var near := Vector3(EnemySpawning.DESPAWN_RADIUS - 5.0, 40, 0)
	var far := Vector3(EnemySpawning.DESPAWN_RADIUS + 5.0, 40, 0)
	var indices := EnemySpawning.compute_despawns([near, far, near], Vector3.ZERO)
	assert_eq(indices, [1], "Only the enemy past the despawn radius may be removed")


func test_despawn_is_empty_when_everything_is_close():
	var indices := EnemySpawning.compute_despawns(
		[Vector3(10, 40, 0), Vector3(0, 40, -20)], Vector3.ZERO)
	assert_eq(indices.size(), 0, "Nearby enemies must survive")


func test_despawn_is_empty_for_no_enemies():
	assert_eq(EnemySpawning.compute_despawns([], Vector3.ZERO).size(), 0,
		"An empty field despawns nothing")


func test_despawn_distance_is_horizontal():
	# Directly below the player but very deep: still "here", must not despawn.
	var deep := Vector3(0, -EnemySpawning.DESPAWN_RADIUS - 50.0, 0)
	assert_eq(EnemySpawning.compute_despawns([deep], Vector3.ZERO).size(), 0,
		"Despawn must ignore vertical separation, like aggro does")


func test_despawn_radius_exceeds_the_spawn_band():
	assert_gt(EnemySpawning.DESPAWN_RADIUS, EnemySpawning.MAX_SPAWN_DISTANCE,
		"A despawn radius inside the spawn band would spawn and cull the same enemy forever")


func test_spawn_band_is_a_real_interval_clear_of_the_player():
	assert_gt(EnemySpawning.MIN_SPAWN_DISTANCE, 0.0, "Enemies must never spawn on the player")
	assert_gt(EnemySpawning.MAX_SPAWN_DISTANCE, EnemySpawning.MIN_SPAWN_DISTANCE,
		"The spawn band must be a real interval")

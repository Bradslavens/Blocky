extends GutTest

# M18 — the enemy manager: applies EnemySpawning's spawn/despawn decisions as
# chunks stream, budgeted per frame, and wires each enemy to the player. The
# spawn/despawn math is proven in test_enemy_spawning; this checks the node
# lifecycle and the combat wiring.

const SEED := 20260718
const RING := 6


# Stands in for the ChunkManager: all the manager needs is the loaded coords.
class FakeChunks extends Node:
	var coords: Array = []
	func loaded_chunk_coords() -> Array:
		return coords


func _ring(radius := RING) -> Array:
	var chunks: Array = []
	for cx in range(-radius, radius + 1):
		for cz in range(-radius, radius + 1):
			for cy in range(ChunkStreaming.Y_CHUNK_MIN, ChunkStreaming.Y_CHUNK_MAX + 1):
				chunks.append(Vector3i(cx, cy, cz))
	return chunks


func _player() -> Node3D:
	var p := Node3D.new()
	add_child_autofree(p)
	return p


func _combat_for(player: Node3D) -> PlayerCombat:
	# receive_attack needs a body with a velocity; a bare CharacterBody3D does.
	var body := CharacterBody3D.new()
	body.add_child(CollisionShape3D.new())
	add_child_autofree(body)
	var combat := PlayerCombat.new()
	combat.player = body
	body.add_child(combat)
	return combat


func _manager(player: Node3D, cap := 32, chunks := []) -> EnemyManager:
	var m := EnemyManager.new()
	m.world_seed = SEED
	m.population_cap = cap
	var source := FakeChunks.new()
	source.coords = chunks
	add_child_autofree(source)
	m.chunk_manager = source
	m.player = player
	add_child_autofree(m)
	return m


# --- spawning ---

func test_reevaluate_queues_spawns():
	var m := _manager(_player(), 32, _ring())
	m.reevaluate()
	assert_gt(m.queued_count(), 0, "A loaded ring around the player must queue spawns")


func test_no_chunks_means_no_spawns():
	var m := _manager(_player(), 32, [])
	m.reevaluate()
	m.apply_spawn_budget(10)
	assert_eq(m.enemy_count(), 0, "With nothing streamed there is nowhere to spawn")


func test_spawning_is_budgeted():
	var m := _manager(_player(), 32, _ring())
	m.reevaluate()
	assert_gt(m.queued_count(), 1, "Need several queued for this test to mean anything")
	m.apply_spawn_budget(1)
	assert_eq(m.enemy_count(), 1, "Only one enemy may be instanced per budgeted step")


func test_draining_the_queue_spawns_the_rest():
	var m := _manager(_player(), 32, _ring())
	m.reevaluate()
	var queued := m.queued_count()
	m.apply_spawn_budget(1000)
	assert_eq(m.enemy_count(), queued, "A large budget must instance the whole queue")


func test_population_cap_is_never_exceeded():
	var m := _manager(_player(), 3, _ring())
	# Several full cycles; the cap must hold across all of them.
	for i in range(5):
		m.reevaluate()
		m.apply_spawn_budget(1000)
	assert_lte(m.enemy_count(), 3, "The manager must never exceed its population cap")


func test_spawned_enemies_are_in_the_enemies_group():
	var m := _manager(_player(), 32, _ring())
	m.reevaluate()
	m.apply_spawn_budget(1)
	var enemy := m.enemies()[0]
	assert_true(enemy.is_in_group(EnemyNode.GROUP), "Spawned enemies must join the enemies group")


func test_spawn_positions_are_deterministic():
	var player := _player()
	var a := _manager(player, 32, _ring())
	a.reevaluate()
	a.apply_spawn_budget(1000)
	var b := _manager(player, 32, _ring())
	b.reevaluate()
	b.apply_spawn_budget(1000)
	var pa: Array = []
	for e in a.enemies():
		pa.append(e.global_position)
	var pb: Array = []
	for e in b.enemies():
		pb.append(e.global_position)
	assert_eq(pa, pb, "Same seed, chunks, and player must spawn enemies in the same places")


func test_enemy_spawned_signal_fires():
	var m := _manager(_player(), 32, _ring())
	watch_signals(m)
	m.reevaluate()
	m.apply_spawn_budget(2)
	assert_signal_emit_count(m, "enemy_spawned", 2, "Each spawn must announce itself for the HUD")


# --- wiring to the player ---

func test_spawned_enemies_target_the_player():
	var player := _player()
	var m := _manager(player, 32, _ring())
	m.reevaluate()
	m.apply_spawn_budget(1)
	assert_eq(m.enemies()[0].target, player, "Spawned enemies must chase the player")


func test_enemy_attack_damages_the_player():
	var player := _player()
	var m := _manager(player, 32, _ring())
	var combat := _combat_for(player)
	m.player_combat = combat
	m.reevaluate()
	m.apply_spawn_budget(1)
	var enemy := m.enemies()[0]
	var before := combat.stats.hp
	enemy.attacked.emit(enemy)  # the brain would emit this in melee range
	assert_lt(combat.stats.hp, before, "An enemy's attack must flow through to the player's HP")


# --- despawning ---

func test_distant_enemies_are_despawned():
	var player := _player()
	var m := _manager(player, 32, _ring())
	m.reevaluate()
	m.apply_spawn_budget(1000)
	var spawned := m.enemy_count()
	assert_gt(spawned, 0, "Need enemies before we can despawn them")
	# March the player far past the despawn radius of every enemy.
	player.global_position = Vector3(5000, 40, 5000)
	m.reevaluate()
	assert_eq(m.enemy_count(), 0, "Every enemy beyond the despawn radius must be removed")


func test_nearby_enemies_survive_reevaluation():
	var player := _player()
	var m := _manager(player, 32, _ring())
	m.reevaluate()
	m.apply_spawn_budget(1000)
	var before := m.enemy_count()
	m.reevaluate()  # player hasn't moved
	assert_eq(m.enemy_count(), before, "Enemies inside the despawn radius must not be culled")


# --- death tracking ---

func test_killed_enemies_leave_the_population():
	var m := _manager(_player(), 32, _ring())
	m.reevaluate()
	m.apply_spawn_budget(1)
	var before := m.enemy_count()
	var enemy := m.enemies()[0]
	enemy.take_damage(enemy.stats.max_hp)  # lethal
	assert_eq(m.enemy_count(), before - 1, "A killed enemy must drop out of the tracked population")


func test_killing_frees_room_under_the_cap():
	var m := _manager(_player(), 4, _ring())
	m.reevaluate()
	m.apply_spawn_budget(1000)
	assert_eq(m.enemy_count(), 4, "Should be at the cap")
	m.enemies()[0].take_damage(9999)  # kill one
	m.reevaluate()
	m.apply_spawn_budget(1000)
	assert_eq(m.enemy_count(), 4, "The freed slot must be refilled up to the cap")


# --- robustness ---

func test_safe_without_a_player():
	var m := EnemyManager.new()
	add_child_autofree(m)
	m.reevaluate()
	m.apply_spawn_budget(5)
	assert_eq(m.enemy_count(), 0, "No player wired must be a no-op, not a crash")

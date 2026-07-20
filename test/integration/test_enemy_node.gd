extends GutTest

# M16 — enemy_node.gd: the CharacterBody3D that owns a CombatStats and an
# EnemyBrain, wears a few colored BoxMesh parts, and turns brain output into
# actual motion. First engine milestone of the combat set; M17 (player combat)
# and M18 (manager + HUD) wire up its signals.

const DELTA := 1.0 / 60.0
const EPS := 0.0001


func _enemy(type := EnemySpawning.ENEMY_SLIME, home := Vector3.ZERO) -> EnemyNode:
	var e := EnemyNode.new()
	e.configure(type, 1, home)
	add_child_autofree(e)
	return e


# A stand-in for the player: any Node3D the enemy can be pointed at.
func _target_at(pos: Vector3) -> Node3D:
	var t := Node3D.new()
	add_child_autofree(t)
	t.global_position = pos
	return t


func test_enemy_is_a_character_body():
	assert_is(_enemy(), CharacterBody3D, "Enemies must be moved by move_and_slide")


func test_enemy_joins_the_enemies_group():
	# M17 resolves melee swings against this group.
	assert_true(_enemy().is_in_group(EnemyNode.GROUP),
		"Enemies must be findable as a group for attack resolution")


func test_enemy_collides_with_terrain_but_not_the_player():
	var e := _enemy()
	assert_eq(e.collision_layer, 4, "Enemies live on layer 3 (bit value 4), off the player's layer")
	assert_eq(e.collision_mask, 1, "Enemies mask only terrain, so they never shove the player or peers")


func test_enemy_has_a_collision_shape():
	var e := _enemy()
	assert_not_null(e.collision_shape, "Expected a CollisionShape3D child")
	assert_is(e.collision_shape.shape, BoxShape3D, "Voxel enemies use a box collider")


func test_collider_sits_above_the_origin():
	# Spawns put the origin at the enemy's feet (surface + 1), so the body has
	# to be raised or half of it would be buried in the ground.
	var e := _enemy()
	assert_gt(e.collision_shape.position.y, 0.0,
		"The collider must be lifted so the node origin is at the feet")


func test_enemy_builds_visual_box_parts():
	var e := _enemy()
	var meshes := 0
	for child in e.get_children():
		if child is MeshInstance3D and child.mesh is BoxMesh:
			meshes += 1
	assert_gt(meshes, 1, "Enemies are built from several BoxMesh parts")


func test_enemy_owns_stats_and_a_brain():
	var e := _enemy()
	assert_not_null(e.stats, "Enemy must own a CombatStats")
	assert_not_null(e.brain, "Enemy must own an EnemyBrain")
	assert_eq(e.stats.hp, e.stats.max_hp, "A fresh enemy starts at full health")


func test_every_spawnable_type_has_a_profile():
	for type: int in [EnemySpawning.ENEMY_SLIME, EnemySpawning.ENEMY_SCORPION]:
		var profile := EnemyNode.profile_for(type)
		for key: String in ["max_hp", "speed", "damage", "color", "size"]:
			assert_true(profile.has(key),
				"Type %d's profile is missing '%s'" % [type, key])
		assert_gt(profile["max_hp"], 0, "Type %d must have positive HP" % type)
		assert_gt(profile["speed"], 0.0, "Type %d must be able to move" % type)


func test_configure_applies_the_type_profile():
	var slime := _enemy(EnemySpawning.ENEMY_SLIME)
	var scorpion := _enemy(EnemySpawning.ENEMY_SCORPION)
	assert_eq(slime.stats.max_hp, EnemyNode.profile_for(EnemySpawning.ENEMY_SLIME)["max_hp"],
		"Slime HP must come from its profile")
	assert_eq(scorpion.stats.max_hp, EnemyNode.profile_for(EnemySpawning.ENEMY_SCORPION)["max_hp"],
		"Scorpion HP must come from its profile")
	assert_ne(slime.stats.max_hp, scorpion.stats.max_hp,
		"The two enemy types must actually differ, or the profile table is decorative")


func test_enemies_have_no_iframes():
	# Per CombatStats: i-frames are a player affordance. An enemy that shrugged
	# off follow-up swings would make melee feel dead.
	var e := _enemy()
	assert_eq(e.stats.iframe_duration, 0.0, "Enemies must not get invulnerability windows")
	e.take_damage(1)
	assert_eq(e.take_damage(1), CombatStats.Hit.DAMAGED,
		"A second hit in the same frame must still land on an enemy")


func test_take_damage_reduces_hp():
	var e := _enemy()
	var before := e.stats.hp
	e.take_damage(3)
	assert_eq(e.stats.hp, before - 3, "Damage must flow through to the owned stats")


func test_take_damage_emits_damaged():
	var e := _enemy()
	watch_signals(e)
	e.take_damage(3)
	assert_signal_emitted(e, "damaged", "A surviving hit must announce itself (M18's health bars)")


func test_lethal_damage_emits_died():
	var e := _enemy()
	watch_signals(e)
	e.take_damage(e.stats.max_hp)
	assert_signal_emitted(e, "died", "Death must be announced so the manager can drop its slot")


func test_died_is_emitted_before_the_node_goes_away():
	# The listener needs a live node to read position and type off.
	var e := _enemy()
	var seen_valid := [false]
	e.died.connect(func(enemy: EnemyNode) -> void:
		seen_valid[0] = is_instance_valid(enemy) and enemy.enemy_type == EnemySpawning.ENEMY_SLIME
	)
	e.take_damage(e.stats.max_hp)
	assert_true(seen_valid[0], "died must fire while the enemy is still readable")


func test_lethal_damage_frees_the_node():
	var e := _enemy()
	e.take_damage(e.stats.max_hp)
	await wait_physics_frames(2)
	assert_false(is_instance_valid(e), "A dead enemy must remove itself from the scene")


func test_death_puts_the_brain_in_its_dead_state():
	var e := _enemy()
	e.take_damage(e.stats.max_hp)
	assert_eq(e.brain.state, EnemyBrain.State.DEAD, "A dead enemy's brain must latch DEAD")


func test_damage_after_death_is_blocked():
	var e := _enemy()
	e.take_damage(e.stats.max_hp)
	assert_eq(e.take_damage(1), CombatStats.Hit.BLOCKED, "Corpses take no damage")


func test_death_is_announced_once():
	var e := _enemy()
	watch_signals(e)
	e.take_damage(e.stats.max_hp)
	e.take_damage(e.stats.max_hp)
	assert_signal_emit_count(e, "died", 1, "Death must not be announced twice")


func test_enemy_falls_under_gravity():
	var e := _enemy()
	var start := e.global_position.y
	for i in range(10):
		e._physics_process(DELTA)
	assert_lt(e.global_position.y, start, "An unsupported enemy must fall")


func test_enemy_survives_a_physics_step_with_no_target():
	# The manager assigns the target; the node must not crash before that.
	var e := _enemy()
	e._physics_process(DELTA)
	assert_almost_eq(e.velocity.x, 0.0, EPS, "With no target the enemy must not drift")
	assert_almost_eq(e.velocity.z, 0.0, EPS, "With no target the enemy must not drift")


func test_enemy_chases_a_nearby_target():
	var e := _enemy()
	e.target = _target_at(Vector3(5, 0, 0))
	e._physics_process(DELTA)
	assert_eq(e.brain.state, EnemyBrain.State.CHASE, "A close target must be chased")
	assert_gt(e.velocity.x, 0.0, "Chasing must drive velocity toward the target")


func test_chase_speed_comes_from_the_profile():
	var e := _enemy()
	e.target = _target_at(Vector3(5, 0, 0))
	e._physics_process(DELTA)
	var horizontal := Vector2(e.velocity.x, e.velocity.z).length()
	assert_almost_eq(horizontal, e.speed, EPS, "Chase speed must be the profile's speed")


func test_enemy_ignores_a_distant_target():
	var e := _enemy()
	e.target = _target_at(Vector3(500, 0, 0))
	e._physics_process(DELTA)
	assert_almost_eq(e.velocity.x, 0.0, EPS, "A target far outside aggro range must be ignored")


func test_chasing_moves_the_body():
	var e := _enemy()
	e.target = _target_at(Vector3(5, 0, 0))
	var start := e.global_position.x
	for i in range(10):
		e._physics_process(DELTA)
	assert_gt(e.global_position.x, start, "Brain state must translate into real movement")


func test_enemy_in_range_emits_an_attack_pulse():
	var e := _enemy()
	watch_signals(e)
	e.target = _target_at(Vector3(1.0, 0, 0))
	e._physics_process(DELTA)
	assert_eq(e.brain.state, EnemyBrain.State.ATTACK, "A target in melee range must be attacked")
	assert_signal_emitted(e, "attacked", "M17 listens for this to damage the player")


func test_attack_pulse_respects_the_brains_pause():
	var e := _enemy()
	e.target = _target_at(Vector3(1.0, 0, 0))
	e._physics_process(DELTA)
	watch_signals(e)
	# Immediately after the first swing the pause is still running.
	e._physics_process(DELTA)
	assert_signal_emit_count(e, "attacked", 0, "Enemies must not attack every frame")


func test_a_dead_enemy_stops_acting():
	var e := _enemy()
	e.target = _target_at(Vector3(5, 0, 0))
	e.stats.hp = 0
	e._physics_process(DELTA)
	assert_almost_eq(e.velocity.x, 0.0, EPS, "A dead enemy must not keep chasing")


func test_knockback_pushes_the_enemy_away():
	var e := _enemy()
	e.apply_knockback(Vector3.RIGHT)
	e._physics_process(DELTA)
	assert_gt(e.velocity.x, 0.0, "Knockback must move the enemy along the given direction")


func test_knockback_is_horizontal():
	var e := _enemy()
	e.apply_knockback(Vector3(1, 5, 0))
	assert_almost_eq(e.knockback.y, 0.0, EPS, "Knockback must never launch an enemy upward")


func test_knockback_decays_to_nothing():
	var e := _enemy()
	e.apply_knockback(Vector3.RIGHT)
	for i in range(120):
		e._physics_process(DELTA)
	assert_almost_eq(e.knockback.length(), 0.0, EPS, "Knockback must wear off, not persist")


func test_knockback_overrides_the_chase_briefly():
	# Hit an approaching enemy and it must lose ground, not walk through the blow.
	var e := _enemy()
	e.target = _target_at(Vector3(5, 0, 0))
	e.apply_knockback(Vector3.LEFT)
	e._physics_process(DELTA)
	assert_lt(e.velocity.x, 0.0, "A fresh knockback must beat the chase velocity")

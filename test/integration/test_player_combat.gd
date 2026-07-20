extends GutTest

# M17 — player combat: the engine wiring that lets the player swing at the
# enemies group (via AttackResolver), take damage from enemy attacks with
# knockback and i-frames (via CombatStats), and respawn on death. The hit math
# is covered in test_attack_resolver / test_combat_stats; this checks the node
# glue and the input action.

const EPS := 0.0001
const DELTA := 1.0 / 60.0


func _combat(spawn := Vector3.ZERO) -> PlayerCombat:
	var player := CharacterBody3D.new()
	player.add_child(CollisionShape3D.new())
	var mesh := MeshInstance3D.new()
	mesh.mesh = CapsuleMesh.new()
	player.add_child(mesh)
	var aim := Node3D.new()
	player.add_child(aim)
	add_child_autofree(player)

	var combat := PlayerCombat.new()
	combat.player = player
	combat.body_mesh = mesh
	combat.aim_pivot = aim
	combat.spawn_point = spawn
	player.add_child(combat)
	return combat


# The player sits at the origin looking down -Z (default basis), so "in front"
# is negative Z.
func _enemy_at(pos: Vector3, type := EnemySpawning.ENEMY_SLIME) -> EnemyNode:
	var e := EnemyNode.new()
	e.configure(type, 1, pos)
	add_child_autofree(e)
	e.global_position = pos
	return e


# --- input wiring ---

func test_attack_action_is_registered():
	assert_true(InputMap.has_action("attack"),
		"PlayerCombat reads the 'attack' action; it must exist in project.godot")


func test_attack_action_has_bindings():
	assert_gt(InputMap.action_get_events("attack").size(), 0,
		"'attack' must be bound to at least a mouse button")


func test_attack_is_bound_to_the_left_mouse_button():
	var found := false
	for event: InputEvent in InputMap.action_get_events("attack"):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			found = true
	assert_true(found, "Attack must be on the left mouse button")


# --- owned combat state ---

func test_player_starts_at_full_health():
	var c := _combat()
	assert_not_null(c.stats, "Combat must own a CombatStats")
	assert_eq(c.stats.hp, PlayerCombat.MAX_HP, "Player starts at full HP")
	assert_eq(c.stats.max_hp, PlayerCombat.MAX_HP)


func test_player_has_iframes_unlike_enemies():
	var c := _combat()
	assert_gt(c.stats.iframe_duration, 0.0,
		"The player gets an invulnerability window (enemies do not)")


# --- swinging ---

func test_swing_hits_an_enemy_in_front():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))
	var before := e.stats.hp
	var hits := c.try_swing()
	assert_eq(hits.size(), 1, "One enemy in the arc must be hit")
	assert_eq(e.stats.hp, before - PlayerCombat.ATTACK_DAMAGE,
		"A landed swing must reduce the enemy's HP by the attack damage")


func test_swing_misses_an_enemy_behind():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, 2))
	var before := e.stats.hp
	c.try_swing()
	assert_eq(e.stats.hp, before, "An enemy behind the player must not be hit")


func test_swing_misses_an_enemy_out_of_range():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -(PlayerCombat.ATTACK_RANGE + 3.0)))
	var before := e.stats.hp
	c.try_swing()
	assert_eq(e.stats.hp, before, "An enemy past the attack range must not be hit")


func test_swing_knocks_the_enemy_away():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))
	c.try_swing()
	assert_lt(e.knockback.z, 0.0, "The enemy must be shoved further from the player (-Z)")
	assert_almost_eq(e.knockback.y, 0.0, EPS, "Enemy knockback must stay horizontal")


func test_swing_hits_every_enemy_in_the_arc():
	var c := _combat()
	var a := _enemy_at(Vector3(-0.5, 0, -2))
	var b := _enemy_at(Vector3(0.5, 0, -2))
	var hits := c.try_swing()
	assert_eq(hits.size(), 2, "A wide swing must hit both enemies in the arc")
	assert_eq(a.stats.hp, a.stats.max_hp - PlayerCombat.ATTACK_DAMAGE)
	assert_eq(b.stats.hp, b.stats.max_hp - PlayerCombat.ATTACK_DAMAGE)


func test_swing_respects_the_cooldown():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))
	c.try_swing()
	var after_first := e.stats.hp
	var second := c.try_swing()
	assert_eq(second.size(), 0, "A second swing before the cooldown elapses must not connect")
	assert_eq(e.stats.hp, after_first, "The blocked swing must not damage the enemy again")


func test_cooldown_clears_after_ticking():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))
	c.try_swing()
	c.resolver.tick(PlayerCombat.ATTACK_COOLDOWN + 0.1)
	var hits := c.try_swing()
	assert_eq(hits.size(), 1, "Once the cooldown has elapsed the next swing must land")


func test_swing_aims_where_the_camera_faces():
	var c := _combat()
	# Turn the aim pivot 180 degrees: "front" is now +Z.
	c.aim_pivot.rotation.y = PI
	var behind := _enemy_at(Vector3(0, 0, -2))  # now behind the aim
	var ahead := _enemy_at(Vector3(0, 0, 2))    # now in front of the aim
	c.try_swing()
	assert_eq(behind.stats.hp, behind.stats.max_hp, "The enemy behind the aim must be missed")
	assert_eq(ahead.stats.hp, ahead.stats.max_hp - PlayerCombat.ATTACK_DAMAGE,
		"The enemy the camera faces must be hit")


func test_swing_at_nothing_still_consumes_the_cooldown():
	var c := _combat()
	c.try_swing()  # empty air
	var e := _enemy_at(Vector3(0, 0, -2))
	assert_false(c.resolver.is_ready(), "Whiffing must still start the cooldown")
	assert_eq(c.try_swing().size(), 0, "So an immediate follow-up whiff-then-hit is blocked")


# --- taking damage ---

func test_receive_attack_reduces_player_health():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))
	c.receive_attack(e)
	assert_eq(c.stats.hp, PlayerCombat.MAX_HP - e.attack_damage,
		"An enemy attack must reduce player HP by the enemy's damage")


func test_receive_attack_knocks_the_player_back():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))  # enemy in front (-Z)
	c.receive_attack(e)
	assert_gt(c.player.velocity.z, 0.0, "The player must be shoved away from the enemy (+Z)")
	assert_almost_eq(c.player.velocity.y, 0.0, EPS, "Player knockback must stay horizontal")


func test_iframes_block_a_second_hit():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))
	c.receive_attack(e)
	var after_first := c.stats.hp
	var result := c.receive_attack(e)
	assert_eq(result, CombatStats.Hit.BLOCKED, "A hit inside the i-frame window must be blocked")
	assert_eq(c.stats.hp, after_first, "Blocked hits must not reduce HP")


func test_iframes_expire_after_the_window():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))
	c.receive_attack(e)
	assert_true(c.stats.is_invulnerable(), "The hit must open the i-frame window")
	# Advance past the window a frame at a time, as the game would.
	var elapsed := 0.0
	while elapsed <= PlayerCombat.IFRAME_DURATION + DELTA:
		c._physics_process(DELTA)
		elapsed += DELTA
	assert_false(c.stats.is_invulnerable(), "The window must close after its duration")
	assert_true(c.body_mesh.visible, "The flash must leave the body visible once it ends")


func test_the_body_flashes_during_iframes():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))
	c.receive_attack(e)
	var went_invisible := false
	var elapsed := 0.0
	while elapsed < PlayerCombat.IFRAME_DURATION:
		c._physics_process(DELTA)
		if not c.body_mesh.visible:
			went_invisible = true
		elapsed += DELTA
	assert_true(went_invisible, "The body must blink off at least once while invulnerable")


func test_health_changed_fires_on_damage():
	var c := _combat()
	var e := _enemy_at(Vector3(0, 0, -2))
	watch_signals(c)
	c.receive_attack(e)
	assert_signal_emitted(c, "health_changed", "Taking damage must announce the new health (HUD)")


# --- death and respawn ---

func test_lethal_hit_respawns_the_player_at_full_health():
	var c := _combat(Vector3(10, 40, -5))
	var e := _enemy_at(Vector3(0, 0, -2))
	c.stats.hp = e.attack_damage  # one hit from death
	c.receive_attack(e)
	assert_eq(c.stats.hp, PlayerCombat.MAX_HP, "Respawn must restore full health")
	assert_false(c.stats.is_dead(), "The respawned player must be alive")


func test_lethal_hit_moves_the_player_to_the_spawn_point():
	var spawn := Vector3(10, 40, -5)
	var c := _combat(spawn)
	c.player.global_position = Vector3(100, 5, 100)
	var e := _enemy_at(Vector3(99, 5, 98))
	c.stats.hp = e.attack_damage
	c.receive_attack(e)
	assert_almost_eq(c.player.global_position.distance_to(spawn), 0.0, EPS,
		"Death must teleport the player back to the spawn point")


func test_death_emits_died_then_respawned():
	var c := _combat(Vector3(0, 40, 0))
	var e := _enemy_at(Vector3(0, 0, -2))
	c.stats.hp = e.attack_damage
	watch_signals(c)
	c.receive_attack(e)
	assert_signal_emitted(c, "died", "Death must be announced")
	assert_signal_emitted(c, "respawned", "Respawn must be announced")


func test_respawned_player_can_be_hurt_again():
	# Regression guard: CombatStats latches death, so a naive respawn that just
	# healed would leave the player permanently dead and undamageable.
	var c := _combat(Vector3(0, 40, 0))
	var e := _enemy_at(Vector3(0, 0, -2))
	c.stats.hp = e.attack_damage
	c.receive_attack(e)  # dies and respawns
	# Clear the fresh spawn's i-frames, then hit again.
	c.stats.tick(PlayerCombat.IFRAME_DURATION + 0.1)
	var result := c.receive_attack(e)
	assert_eq(result, CombatStats.Hit.DAMAGED, "A respawned player must take damage normally")


# --- robustness ---

func test_physics_step_is_safe_before_wiring():
	# The combat node may exist a frame before Main assigns its references.
	var c := PlayerCombat.new()
	add_child_autofree(c)
	c._physics_process(DELTA)
	assert_true(true, "A physics step with no player wired must not crash")

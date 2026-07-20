extends GutTest

# M14 — the per-enemy state machine. Pure: the owner feeds positions, its
# dead flag, and delta into tick(); the brain answers with state, a desired
# move direction, and a wants_attack pulse. Wander uses a seeded RNG so
# behaviour is deterministic under test.

const EPS := 0.0001
const DELTA := 1.0 / 30.0


func _brain(rng_seed := 1) -> EnemyBrain:
	var b := EnemyBrain.new(rng_seed, Vector3.ZERO)
	b.aggro_radius = 8.0
	b.deaggro_radius = 12.0
	b.attack_range = 1.5
	b.attack_pause = 0.8
	b.idle_duration = 1.0
	b.wander_radius = 6.0
	return b


func test_fresh_brain_is_idle_and_still():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(100, 0, 100), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.IDLE, "Far from the player, a fresh brain idles")
	assert_eq(b.move_direction, Vector3.ZERO, "Idle must not move")
	assert_false(b.wants_attack, "Idle must not attack")


func test_player_inside_aggro_radius_triggers_chase():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(5, 0, 0), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.CHASE, "Player inside aggro radius must be chased")
	assert_almost_eq(b.move_direction.x, 1.0, EPS, "Chase must head toward the player")
	assert_almost_eq(b.move_direction.length(), 1.0, EPS, "Chase direction must be unit")


func test_player_outside_aggro_radius_is_ignored():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(9, 0, 0), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.IDLE, "Player outside aggro radius must be ignored")


func test_chase_direction_is_horizontal_despite_height_difference():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(5, 4, 0), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.CHASE, "Aggro must use horizontal distance")
	assert_almost_eq(b.move_direction.y, 0.0, EPS, "Chase must not steer vertically")
	assert_almost_eq(b.move_direction.length(), 1.0, EPS, "Chase direction must be unit")


func test_hysteresis_keeps_chasing_between_the_radii():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(5, 0, 0), false, DELTA)
	b.tick(Vector3.ZERO, Vector3(10, 0, 0), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.CHASE,
		"Between aggro and de-aggro, an aggroed enemy must keep chasing")


func test_hysteresis_does_not_aggro_between_the_radii():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(10, 0, 0), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.IDLE,
		"Between aggro and de-aggro, a calm enemy must stay calm")


func test_player_beyond_deaggro_radius_ends_the_chase():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(5, 0, 0), false, DELTA)
	b.tick(Vector3.ZERO, Vector3(13, 0, 0), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.IDLE, "Escaping past de-aggro must end the chase")
	assert_eq(b.move_direction, Vector3.ZERO, "A de-aggroed enemy must stop")


func test_entering_attack_range_attacks_immediately():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(1.0, 0, 0), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.ATTACK, "Inside attack range must switch to ATTACK")
	assert_eq(b.move_direction, Vector3.ZERO, "Attacking must stand still")
	assert_true(b.wants_attack, "The first swing must come immediately")


func test_wants_attack_is_a_pulse_gated_by_the_pause():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(1.0, 0, 0), false, DELTA)
	b.tick(Vector3.ZERO, Vector3(1.0, 0, 0), false, DELTA)
	assert_false(b.wants_attack, "The tick after a swing must not swing again")
	# Sit in range until the pause elapses.
	var swung := false
	for i in range(60):
		b.tick(Vector3.ZERO, Vector3(1.0, 0, 0), false, DELTA)
		if b.wants_attack:
			swung = true
			break
	assert_true(swung, "After the pause, the enemy must swing again")


func test_leaving_attack_range_resumes_the_chase():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(1.0, 0, 0), false, DELTA)
	b.tick(Vector3.ZERO, Vector3(5, 0, 0), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.CHASE, "A retreating player must be chased again")
	assert_false(b.wants_attack, "No swinging outside attack range")


func test_dead_is_terminal():
	var b := _brain()
	b.tick(Vector3.ZERO, Vector3(1.0, 0, 0), false, DELTA)
	b.tick(Vector3.ZERO, Vector3(1.0, 0, 0), true, DELTA)
	assert_eq(b.state, EnemyBrain.State.DEAD, "The dead flag must move the brain to DEAD")
	assert_eq(b.move_direction, Vector3.ZERO, "The dead must not move")
	assert_false(b.wants_attack, "The dead must not attack")
	# Even if the owner's flag flips back (it shouldn't), DEAD stays.
	b.tick(Vector3.ZERO, Vector3(1.0, 0, 0), false, DELTA)
	assert_eq(b.state, EnemyBrain.State.DEAD, "DEAD must be terminal")


func test_idle_turns_into_wander_after_the_idle_duration():
	var b := _brain()
	var far := Vector3(1000, 0, 0)
	var ticks := int(ceil(b.idle_duration / DELTA)) + 1
	for i in range(ticks):
		b.tick(Vector3.ZERO, far, false, DELTA)
	assert_eq(b.state, EnemyBrain.State.WANDER, "Idling must eventually wander")
	assert_almost_eq(b.move_direction.length(), 1.0, EPS, "Wander direction must be unit")
	assert_almost_eq(b.move_direction.y, 0.0, EPS, "Wander must be horizontal")


func test_wander_is_deterministic_under_a_fixed_seed():
	var a := _brain(42)
	var b := _brain(42)
	var c := _brain(7)
	var far := Vector3(1000, 0, 0)
	var pos_a := Vector3.ZERO
	var pos_b := Vector3.ZERO
	var pos_c := Vector3.ZERO
	var c_diverged := false
	for i in range(300):
		a.tick(pos_a, far, false, DELTA)
		b.tick(pos_b, far, false, DELTA)
		c.tick(pos_c, far, false, DELTA)
		assert_eq(a.move_direction, b.move_direction,
			"Same seed must give identical wander (tick %d)" % i)
		if not a.move_direction.is_equal_approx(c.move_direction):
			c_diverged = true
		pos_a += a.move_direction * 3.0 * DELTA
		pos_b += b.move_direction * 3.0 * DELTA
		pos_c += c.move_direction * 3.0 * DELTA
	assert_true(c_diverged, "A different seed must wander differently")


func test_wander_stays_near_home():
	var b := _brain(9)
	var far := Vector3(100000, 0, 0)
	var pos := Vector3.ZERO
	for i in range(3000):
		b.tick(pos, far, false, DELTA)
		pos += b.move_direction * 3.0 * DELTA
		var dist := Vector2(pos.x, pos.z).length()
		assert_lte(dist, b.wander_radius + 0.5,
			"Wandering must stay within the radius of home (tick %d)" % i)


func test_wander_returns_to_idle_on_arrival():
	var b := _brain(5)
	var far := Vector3(100000, 0, 0)
	var pos := Vector3.ZERO
	var idled_after_wandering := false
	var wandered := false
	for i in range(3000):
		b.tick(pos, far, false, DELTA)
		pos += b.move_direction * 3.0 * DELTA
		if b.state == EnemyBrain.State.WANDER:
			wandered = true
		elif wandered and b.state == EnemyBrain.State.IDLE:
			idled_after_wandering = true
			break
	assert_true(wandered, "The enemy must wander at some point")
	assert_true(idled_after_wandering, "Reaching the wander target must return to IDLE")

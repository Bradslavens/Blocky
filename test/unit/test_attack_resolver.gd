extends GutTest

# M13 — melee hit resolution: who does a swing hit, which way does the hit
# knock them, and is the attacker allowed to swing yet. All pure; the arc
# test and knockback work on the horizontal plane so slopes and jump-attacks
# behave the same as flat ground.

const EPS := 0.0001


func _hits(attacker: Vector3, facing: Vector3, targets: Array[Vector3]) -> PackedInt32Array:
	# range 3, half-angle 60 degrees unless a test needs otherwise
	return AttackResolver.targets_hit(attacker, facing, 3.0, PI / 3.0, targets)


func test_target_straight_ahead_is_hit():
	var hit := _hits(Vector3.ZERO, Vector3.FORWARD, [Vector3(0, 0, -2)])
	assert_eq(hit, PackedInt32Array([0]), "A target dead ahead in range must be hit")


func test_target_behind_is_missed():
	var hit := _hits(Vector3.ZERO, Vector3.FORWARD, [Vector3(0, 0, 2)])
	assert_eq(hit.size(), 0, "A target behind the attacker must be missed")


func test_target_out_of_range_is_missed():
	var hit := _hits(Vector3.ZERO, Vector3.FORWARD, [Vector3(0, 0, -3.5)])
	assert_eq(hit.size(), 0, "A target past the range must be missed")


func test_target_exactly_at_range_is_hit():
	var hit := _hits(Vector3.ZERO, Vector3.FORWARD, [Vector3(0, 0, -3)])
	assert_eq(hit, PackedInt32Array([0]), "Range must be inclusive at the boundary")


func test_target_on_arc_edge_is_hit_and_just_past_is_missed():
	# Half-angle PI/3: a target at exactly 60 degrees off facing is in; 61 is out.
	var on_edge := Vector3(-sin(PI / 3.0), 0, -cos(PI / 3.0)) * 2.0
	var past_edge := Vector3(-sin(PI / 3.0 + 0.02), 0, -cos(PI / 3.0 + 0.02)) * 2.0
	assert_eq(_hits(Vector3.ZERO, Vector3.FORWARD, [on_edge]),
		PackedInt32Array([0]), "The arc edge must be inclusive")
	assert_eq(_hits(Vector3.ZERO, Vector3.FORWARD, [past_edge]).size(), 0,
		"Just past the arc edge must miss")


func test_multiple_targets_returns_only_the_hit_indices():
	var targets: Array[Vector3] = [
		Vector3(0, 0, -2),   # ahead, in range -> hit
		Vector3(0, 0, 5),    # behind -> miss
		Vector3(1, 0, -1),   # ahead-right within 60 degrees -> hit
		Vector3(0, 0, -9),   # ahead but far -> miss
	]
	var hit := _hits(Vector3.ZERO, Vector3.FORWARD, targets)
	assert_eq(hit, PackedInt32Array([0, 2]), "Exactly the in-arc, in-range targets must be hit")


func test_vertical_offset_does_not_affect_the_hit_test():
	# A swing shouldn't whiff because the enemy stands on a one-block bump.
	var hit := _hits(Vector3.ZERO, Vector3.FORWARD, [Vector3(0, 2, -2)])
	assert_eq(hit, PackedInt32Array([0]), "Height difference must be ignored")


func test_target_at_attacker_position_is_hit():
	# Degenerate: overlapping positions have no direction, but something
	# standing inside you is definitely in melee range.
	var hit := _hits(Vector3.ZERO, Vector3.FORWARD, [Vector3.ZERO])
	assert_eq(hit, PackedInt32Array([0]), "An overlapping target must count as hit")


func test_pitched_facing_is_flattened():
	# Looking down at a nearby enemy must not rotate the arc into the ground.
	var facing := Vector3(0, -1, -1).normalized()
	var hit := AttackResolver.targets_hit(Vector3.ZERO, facing, 3.0, PI / 3.0,
		[Vector3(0, 0, -2)])
	assert_eq(hit, PackedInt32Array([0]), "A pitched camera must not break the arc test")


func test_offset_attacker_position():
	# The math must work relative to the attacker, not the origin.
	var hit := _hits(Vector3(10, 5, 10), Vector3.RIGHT, [Vector3(12, 5, 10)])
	assert_eq(hit, PackedInt32Array([0]), "Hit test must be relative to the attacker")


func test_knockback_points_away_from_attacker_horizontally():
	var kb := AttackResolver.knockback_direction(Vector3.ZERO, Vector3(3, 2, 4))
	assert_almost_eq(kb.y, 0.0, EPS, "Knockback must be horizontal")
	assert_almost_eq(kb.length(), 1.0, EPS, "Knockback must be unit length")
	assert_almost_eq(kb.x, 0.6, EPS, "Knockback x must point away from the attacker")
	assert_almost_eq(kb.z, 0.8, EPS, "Knockback z must point away from the attacker")


func test_knockback_for_overlapping_positions_uses_the_fallback():
	var kb := AttackResolver.knockback_direction(
		Vector3(1, 0, 1), Vector3(1, 3, 1), Vector3(0, -1, -1)
	)
	assert_almost_eq(kb.y, 0.0, EPS, "Fallback knockback must still be horizontal")
	assert_almost_eq(kb.length(), 1.0, EPS, "Fallback knockback must be unit length")
	assert_almost_eq(kb.z, -1.0, EPS, "Fallback must be the flattened fallback direction")


func test_cooldown_first_swing_is_allowed_and_second_is_blocked():
	var resolver := AttackResolver.new(0.4)
	assert_true(resolver.try_attack(), "A fresh resolver must allow the first swing")
	assert_false(resolver.try_attack(), "An immediate second swing must be blocked")


func test_cooldown_elapses_with_tick():
	var resolver := AttackResolver.new(0.4)
	resolver.try_attack()
	resolver.tick(0.4)
	assert_true(resolver.is_ready(), "The cooldown must be over after its duration")
	assert_true(resolver.try_attack(), "A swing after the cooldown must be allowed")


func test_cooldown_partial_tick_still_blocks():
	var resolver := AttackResolver.new(0.4)
	resolver.try_attack()
	resolver.tick(0.2)
	assert_false(resolver.is_ready(), "Half the cooldown must not be enough")
	assert_false(resolver.try_attack(), "A swing mid-cooldown must be blocked")


func test_zero_cooldown_allows_back_to_back_swings():
	var resolver := AttackResolver.new(0.0)
	assert_true(resolver.try_attack(), "First swing must be allowed")
	assert_true(resolver.try_attack(), "Zero cooldown must never block")

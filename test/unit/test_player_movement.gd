extends GutTest

# M8 (pure half) — the camera-relative movement math, extracted so it can be
# unit-tested headless without a physics step.

const EPS := 0.0001


func _assert_vec_eq(actual: Vector3, expected: Vector3, msg: String) -> void:
	assert_almost_eq(actual.x, expected.x, EPS, msg + " (x)")
	assert_almost_eq(actual.y, expected.y, EPS, msg + " (y)")
	assert_almost_eq(actual.z, expected.z, EPS, msg + " (z)")


func test_no_input_is_no_movement():
	var dir := PlayerMovement.movement_direction(Vector2.ZERO, Basis.IDENTITY)
	_assert_vec_eq(dir, Vector3.ZERO, "Zero input must not move the player")


func test_forward_with_default_camera_is_negative_z():
	# Godot convention: -Z is forward.
	var dir := PlayerMovement.movement_direction(Vector2(0, -1), Basis.IDENTITY)
	_assert_vec_eq(dir, Vector3(0, 0, -1), "Forward must be -Z")


func test_right_with_default_camera_is_positive_x():
	var dir := PlayerMovement.movement_direction(Vector2(1, 0), Basis.IDENTITY)
	_assert_vec_eq(dir, Vector3(1, 0, 0), "Right must be +X")


func test_movement_is_relative_to_camera_yaw():
	# Camera turned 90 degrees left: pressing forward should now walk -X.
	var basis := Basis(Vector3.UP, PI / 2.0)
	var dir := PlayerMovement.movement_direction(Vector2(0, -1), basis)
	_assert_vec_eq(dir, Vector3(-1, 0, 0), "Forward must follow the camera yaw")


func test_direction_is_normalized():
	# Diagonal input must not be faster than cardinal input.
	var dir := PlayerMovement.movement_direction(Vector2(1, -1), Basis.IDENTITY)
	assert_almost_eq(dir.length(), 1.0, EPS, "Diagonal movement must not be faster")


func test_partial_input_is_not_scaled_up():
	# A half-deflected stick should stay at half speed, not snap to full.
	var dir := PlayerMovement.movement_direction(Vector2(0, -0.5), Basis.IDENTITY)
	assert_almost_eq(dir.length(), 0.5, EPS, "Analog input magnitude must survive")


func test_looking_down_does_not_drive_into_the_ground():
	# The classic bug: using the camera basis directly means a downward-pitched
	# camera pushes movement into the floor. Movement must stay horizontal.
	var basis := Basis(Vector3.RIGHT, -PI / 3.0)  # pitched steeply down
	var dir := PlayerMovement.movement_direction(Vector2(0, -1), basis)
	assert_almost_eq(dir.y, 0.0, EPS, "Movement must have no vertical component")
	assert_almost_eq(dir.length(), 1.0, EPS, "Pitch must not shorten movement")


func test_looking_up_does_not_drive_into_the_sky():
	var basis := Basis(Vector3.RIGHT, PI / 3.0)
	var dir := PlayerMovement.movement_direction(Vector2(0, -1), basis)
	assert_almost_eq(dir.y, 0.0, EPS, "Movement must have no vertical component")
	assert_almost_eq(dir.length(), 1.0, EPS, "Pitch must not shorten movement")


func test_straight_down_camera_still_yields_a_direction():
	# Degenerate case: camera looking straight down flattens its forward
	# vector to zero length. Must not produce NaN.
	var basis := Basis(Vector3.RIGHT, -PI / 2.0)
	var dir := PlayerMovement.movement_direction(Vector2(0, -1), basis)
	assert_false(is_nan(dir.x), "x must not be NaN")
	assert_false(is_nan(dir.y), "y must not be NaN")
	assert_false(is_nan(dir.z), "z must not be NaN")
	assert_almost_eq(dir.y, 0.0, EPS, "Still no vertical component")


func test_opposite_inputs_are_opposite_directions():
	var fwd := PlayerMovement.movement_direction(Vector2(0, -1), Basis.IDENTITY)
	var back := PlayerMovement.movement_direction(Vector2(0, 1), Basis.IDENTITY)
	_assert_vec_eq(fwd + back, Vector3.ZERO, "Forward and back must cancel")


func test_apply_gravity_accelerates_downward():
	var v := PlayerMovement.apply_gravity(Vector3.ZERO, 0.5, false)
	assert_lt(v.y, 0.0, "Gravity must pull down while airborne")


func test_apply_gravity_does_not_accumulate_on_floor():
	# Letting gravity run while grounded builds a huge downward velocity that
	# makes the first step off a ledge feel like a drop.
	var v := PlayerMovement.apply_gravity(Vector3(0, -100, 0), 0.5, true)
	assert_gte(v.y, -1.0, "Grounded vertical velocity must not accumulate")


func test_apply_gravity_preserves_horizontal_velocity():
	var v := PlayerMovement.apply_gravity(Vector3(3, 0, -4), 0.1, false)
	assert_almost_eq(v.x, 3.0, EPS, "Gravity must not touch x")
	assert_almost_eq(v.z, -4.0, EPS, "Gravity must not touch z")


func test_jump_velocity_is_upward():
	assert_gt(PlayerMovement.JUMP_VELOCITY, 0.0, "Jump must launch upward")


func test_step_horizontal_velocity_does_not_snap_to_full_speed():
	# The jerk fix: one frame of input must not instantly reach top speed.
	var v := PlayerMovement.step_horizontal_velocity(
		Vector3.ZERO, Vector3(0, 0, -1), 1.0 / 60.0
	)
	var speed := Vector2(v.x, v.z).length()
	assert_gt(speed, 0.0, "Input must start moving the player")
	assert_lt(speed, PlayerMovement.SPEED, "One frame must not reach full speed")


func test_step_horizontal_velocity_converges_to_full_speed():
	var v := Vector3.ZERO
	for i in range(120):
		v = PlayerMovement.step_horizontal_velocity(v, Vector3(0, 0, -1), 1.0 / 60.0)
	assert_almost_eq(Vector2(v.x, v.z).length(), PlayerMovement.SPEED, EPS,
		"Sustained input must reach exactly top speed")


func test_step_horizontal_velocity_decelerates_to_rest_without_overshoot():
	var v := Vector3(PlayerMovement.SPEED, 0, 0)
	var previous_speed := PlayerMovement.SPEED
	for i in range(120):
		v = PlayerMovement.step_horizontal_velocity(v, Vector3.ZERO, 1.0 / 60.0)
		var speed := Vector2(v.x, v.z).length()
		assert_lte(speed, previous_speed + EPS, "Deceleration must not overshoot")
		previous_speed = speed
	_assert_vec_eq(v, Vector3.ZERO, "Releasing input must come to a full stop")


func test_step_horizontal_velocity_release_does_not_stop_instantly():
	var v := PlayerMovement.step_horizontal_velocity(
		Vector3(PlayerMovement.SPEED, 0, 0), Vector3.ZERO, 1.0 / 60.0
	)
	assert_gt(Vector2(v.x, v.z).length(), 0.0,
		"One frame after release must still be moving")


func test_step_horizontal_velocity_preserves_vertical_velocity():
	var v := PlayerMovement.step_horizontal_velocity(
		Vector3(0, -7.5, 0), Vector3(1, 0, 0), 1.0 / 60.0
	)
	assert_almost_eq(v.y, -7.5, EPS, "Horizontal stepping must not touch y")


func test_step_horizontal_velocity_large_delta_lands_exactly_on_target():
	# move_toward semantics: a huge step clamps at the target, never past it.
	var v := PlayerMovement.step_horizontal_velocity(
		Vector3.ZERO, Vector3(0, 0, -1), 10.0
	)
	_assert_vec_eq(v, Vector3(0, 0, -PlayerMovement.SPEED),
		"A large delta must clamp at the target velocity")


func test_step_horizontal_velocity_scales_target_by_input_magnitude():
	# Analog: a half-deflected stick must converge to half speed.
	var v := Vector3.ZERO
	for i in range(120):
		v = PlayerMovement.step_horizontal_velocity(v, Vector3(0, 0, -0.5), 1.0 / 60.0)
	assert_almost_eq(Vector2(v.x, v.z).length(), PlayerMovement.SPEED * 0.5, EPS,
		"Half deflection must settle at half speed")

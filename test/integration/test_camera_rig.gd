extends GutTest

# M9 — camera_rig.gd: third-person SpringArm3D camera with mouse look.

const EPS := 0.0001


func _rig() -> CameraRig:
	var r := CameraRig.new()
	add_child_autofree(r)
	return r


func test_builds_spring_arm_and_camera():
	var r := _rig()
	assert_not_null(r.spring_arm, "Expected a SpringArm3D")
	assert_is(r.spring_arm, SpringArm3D)
	assert_not_null(r.camera, "Expected a Camera3D")
	assert_is(r.camera, Camera3D)


func test_camera_is_a_child_of_the_spring_arm():
	# The camera must hang off the arm, or wall pullback moves nothing.
	var r := _rig()
	assert_eq(r.camera.get_parent(), r.spring_arm,
		"Camera must be parented to the SpringArm3D")


func test_spring_arm_has_a_positive_length():
	var r := _rig()
	assert_gt(r.spring_arm.spring_length, 0.0,
		"Zero-length arm would put the camera inside the player")


func test_spring_arm_collides_with_terrain_layer():
	var r := _rig()
	assert_gt(r.spring_arm.collision_mask, 0,
		"SpringArm3D needs a collision mask to pull back from walls")


func test_pitch_clamps_at_the_bottom():
	var pitch := CameraRig.clamp_pitch(-10.0)
	assert_gte(pitch, CameraRig.MIN_PITCH - EPS, "Pitch must clamp at MIN_PITCH")


func test_pitch_clamps_at_the_top():
	var pitch := CameraRig.clamp_pitch(10.0)
	assert_lte(pitch, CameraRig.MAX_PITCH + EPS, "Pitch must clamp at MAX_PITCH")


func test_pitch_passes_through_in_range():
	assert_almost_eq(CameraRig.clamp_pitch(0.1), 0.1, EPS,
		"In-range pitch must be unchanged")


func test_pitch_limits_stay_short_of_vertical():
	# Reaching exactly +/- 90 degrees flattens the camera's forward vector,
	# which is the degenerate case PlayerMovement has to defend against.
	# Keeping the camera short of vertical avoids provoking it at all.
	assert_lt(CameraRig.MAX_PITCH, PI / 2.0, "Must not reach straight up")
	assert_gt(CameraRig.MIN_PITCH, -PI / 2.0, "Must not reach straight down")


func test_look_updates_yaw_and_pitch():
	var r := _rig()
	var start_yaw := r.rotation.y
	r.apply_look(Vector2(100, 0))
	assert_ne(r.rotation.y, start_yaw, "Horizontal mouse motion must change yaw")


func test_look_pitches_the_arm_not_the_rig():
	# Pitching the rig itself would tilt the player's movement frame.
	var r := _rig()
	r.apply_look(Vector2(0, 100))
	assert_almost_eq(r.rotation.x, 0.0, EPS, "Rig must stay level")
	assert_ne(r.spring_arm.rotation.x, 0.0, "Arm must carry the pitch")


func test_look_pitch_is_clamped_over_repeated_input():
	var r := _rig()
	for i in range(200):
		r.apply_look(Vector2(0, 100))
	assert_lte(r.spring_arm.rotation.x, CameraRig.MAX_PITCH + EPS,
		"Sustained input must not exceed the pitch limit")
	for i in range(400):
		r.apply_look(Vector2(0, -100))
	assert_gte(r.spring_arm.rotation.x, CameraRig.MIN_PITCH - EPS,
		"Sustained input must not exceed the pitch limit")


func test_yaw_is_unbounded():
	# Spinning in circles must keep working, unlike pitch.
	var r := _rig()
	for i in range(50):
		r.apply_look(Vector2(100, 0))
	assert_true(is_finite(r.rotation.y), "Yaw must stay finite")


func test_analog_look_updates_yaw():
	var r := _rig()
	var start_yaw := r.rotation.y
	r.apply_analog_look(Vector2(1, 0), 1.0 / 60.0)
	assert_ne(r.rotation.y, start_yaw, "Right stick must change yaw")


func test_analog_look_pitches_the_arm_not_the_rig():
	var r := _rig()
	r.apply_analog_look(Vector2(0, 1), 1.0 / 60.0)
	assert_almost_eq(r.rotation.x, 0.0, EPS, "Rig must stay level")
	assert_ne(r.spring_arm.rotation.x, 0.0, "Arm must carry the pitch")


func test_analog_look_pitch_is_clamped():
	var r := _rig()
	for i in range(1000):
		r.apply_analog_look(Vector2(0, 1), 1.0 / 60.0)
	assert_gte(r.spring_arm.rotation.x, CameraRig.MIN_PITCH - EPS,
		"Held stick must not exceed the pitch limit")
	assert_lte(r.spring_arm.rotation.x, CameraRig.MAX_PITCH + EPS,
		"Held stick must not exceed the pitch limit")


func test_analog_look_scales_with_delta():
	# Stick look is rate-based (radians/second), unlike mouse deltas — the same
	# deflection over twice the time must turn twice as far.
	var a := _rig()
	var b := _rig()
	a.apply_analog_look(Vector2(1, 0), 0.01)
	b.apply_analog_look(Vector2(1, 0), 0.02)
	assert_almost_eq(b.rotation.y, a.rotation.y * 2.0, EPS,
		"Analog look must scale linearly with delta")


func test_analog_look_zero_stick_does_nothing():
	var r := _rig()
	r.apply_analog_look(Vector2.ZERO, 1.0 / 60.0)
	assert_almost_eq(r.rotation.y, 0.0, EPS, "Neutral stick must not turn")
	assert_almost_eq(r.spring_arm.rotation.x, 0.0, EPS, "Neutral stick must not pitch")


func test_rig_opts_out_of_physics_interpolation():
	# The project interpolates physics transforms so the player's tick-rate
	# motion renders smoothly, but look rotation is applied per-frame — if the
	# rig were interpolated too, aiming would lag a tick behind the input.
	var r := _rig()
	assert_eq(r.physics_interpolation_mode, Node.PHYSICS_INTERPOLATION_MODE_OFF,
		"Rig must opt out so per-frame look stays immediate")

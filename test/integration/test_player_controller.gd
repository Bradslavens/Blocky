extends GutTest

# M8 (engine half) — player_controller.gd. The movement math is covered in
# test_player_movement.gd; this checks the node wiring and, importantly, that
# the input actions the controller asks for actually exist in the project.


func test_input_actions_are_registered():
	# PlayerController calls Input.get_vector with these names. If they're
	# missing from project.godot the player silently never moves, which is
	# painful to debug by hand.
	for action: String in ["move_forward", "move_back", "move_left", "move_right", "jump"]:
		assert_true(InputMap.has_action(action), "Missing input action: %s" % action)


func test_movement_actions_have_bindings():
	for action: String in ["move_forward", "move_back", "move_left", "move_right", "jump"]:
		assert_gt(InputMap.action_get_events(action).size(), 0,
			"Action %s has no key bound" % action)


func test_wasd_keys_are_bound_as_expected():
	var expected := {
		"move_forward": KEY_W,
		"move_back": KEY_S,
		"move_left": KEY_A,
		"move_right": KEY_D,
		"jump": KEY_SPACE,
	}
	for action: String in expected.keys():
		var found := false
		for event: InputEvent in InputMap.action_get_events(action):
			if event is InputEventKey and event.physical_keycode == expected[action]:
				found = true
		assert_true(found, "Action %s is not bound to its expected key" % action)


func test_controller_is_a_character_body():
	var p := PlayerController.new()
	add_child_autofree(p)
	assert_is(p, CharacterBody3D, "Player must be a CharacterBody3D")


func test_player_owns_its_own_collision_layer():
	var p := PlayerController.new()
	add_child_autofree(p)
	assert_eq(p.collision_layer, 2, "Player sits on layer 2 so enemies can't block or catch on it")
	assert_eq(p.collision_mask, 1, "Player still collides with terrain (layer 1)")


func test_controller_survives_a_physics_step_without_a_camera():
	# camera_pivot is assigned in main.tscn; the controller must not crash if
	# it's unset (it falls back to its own basis).
	var p := PlayerController.new()
	p.add_child(CollisionShape3D.new())
	add_child_autofree(p)
	p._physics_process(0.016)
	assert_eq(p.velocity.y < 0.0, true, "Gravity should apply while airborne")


func test_gravity_pulls_the_player_down_over_time():
	var p := PlayerController.new()
	p.add_child(CollisionShape3D.new())
	add_child_autofree(p)
	var start := p.global_position.y
	for i in range(10):
		p._physics_process(0.016)
	assert_lt(p.global_position.y, start, "Player must fall when unsupported")

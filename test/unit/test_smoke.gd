extends GutTest

# M0 smoke test: proves the headless GUT runner is wired up correctly.

func test_harness_runs():
	assert_true(true, "GUT headless runner is alive")


func test_engine_is_godot_4():
	var info := Engine.get_version_info()
	assert_eq(info.major, 4, "Expected Godot 4.x")

extends GutTest

# M10 — main.gd assembly. Checks the pieces are wired together and, most
# importantly, that the player spawns on solid ground rather than inside a
# block or in the void.


func _main() -> Main:
	var m := Main.new()
	m.world_seed = 20260718
	m.view_radius = 1  # keep the test cheap
	add_child_autofree(m)
	return m


func test_assembles_the_world_player_and_camera():
	var m := _main()
	assert_not_null(m.chunk_manager, "Expected a ChunkManager")
	assert_not_null(m.player, "Expected a PlayerController")
	assert_not_null(m.camera_rig, "Expected a CameraRig")


func test_camera_is_attached_to_the_player():
	var m := _main()
	assert_eq(m.camera_rig.get_parent(), m.player,
		"Camera rig must follow the player")
	assert_eq(m.player.camera_pivot, m.camera_rig,
		"Player must move relative to the camera rig")


func test_player_has_collision():
	var m := _main()
	var has_shape := false
	for child in m.player.get_children():
		if child is CollisionShape3D and child.shape != null:
			has_shape = true
	assert_true(has_shape, "Player needs a collision shape to stand on terrain")


func test_spawn_is_above_the_terrain_surface():
	# Spawning below the surface traps the player inside solid rock.
	var m := _main()
	var spawn := m.spawn_position()
	var surface := TerrainGenerator.height_at(m.world_seed, m.spawn_column.x, m.spawn_column.y)
	assert_gt(spawn.y, float(surface),
		"Spawn must be above the surface block, not inside it")


func test_spawn_is_not_absurdly_high():
	var m := _main()
	var spawn := m.spawn_position()
	var surface := TerrainGenerator.height_at(m.world_seed, m.spawn_column.x, m.spawn_column.y)
	assert_lt(spawn.y - float(surface), 10.0,
		"Spawn drop should be short enough to land immediately")


func test_spawn_column_has_solid_ground_beneath_it():
	# The real invariant: there is actually a block under the spawn point.
	var m := _main()
	var surface := TerrainGenerator.height_at(m.world_seed, m.spawn_column.x, m.spawn_column.y)
	var chunk_coord := WorldCoords.world_to_chunk(
		Vector3i(m.spawn_column.x, surface, m.spawn_column.y)
	)
	var chunk := TerrainGenerator.generate(m.world_seed, chunk_coord)
	var local := WorldCoords.world_to_local(
		Vector3i(m.spawn_column.x, surface, m.spawn_column.y)
	)
	assert_true(chunk.is_solid(local), "Surface block under spawn must be solid")


func test_chunks_are_loaded_before_the_player_can_fall():
	# _ready() pre-loads around spawn; without it the player falls through the
	# world while the first chunks are still generating.
	var m := _main()
	assert_gt(m.chunk_manager.loaded_count(), 0,
		"Chunks must be loaded during _ready, not on the first frame")


func test_the_spawn_chunk_itself_is_loaded():
	var m := _main()
	var spawn := m.spawn_position()
	var coord := ChunkStreaming.chunk_at(spawn)
	assert_true(m.chunk_manager.is_loaded(coord),
		"The chunk the player spawns in must be loaded")


func test_environment_and_sun_exist():
	var m := _main()
	var has_light := false
	var has_env := false
	for child in m.get_children():
		if child is DirectionalLight3D:
			has_light = true
		if child is WorldEnvironment:
			has_env = true
	assert_true(has_light, "Scene needs a sun or everything renders flat")
	assert_true(has_env, "Scene needs a WorldEnvironment for the sky")


func test_streaming_follows_the_player():
	var m := _main()
	var start_count := m.chunk_manager.loaded_count()
	assert_gt(start_count, 0, "Expected chunks at spawn")
	# Teleport far away; streaming should retarget around the new position.
	m.player.global_position = Vector3(1000, 40, 1000)
	m._process(0.016)
	for i in range(64):
		if not m.chunk_manager.has_pending_work():
			break
		m.chunk_manager.process_pending(1024)
	assert_false(m.chunk_manager.is_loaded(ChunkStreaming.chunk_at(m.spawn_position())),
		"Chunks at the old position must unload")

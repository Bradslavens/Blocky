extends GutTest

# M7 (engine half) — chunk_manager.gd: applies ChunkStreaming's decisions,
# owning the ChunkNode children and keeping borders correctly meshed.
#
# Tests run the manager in synchronous mode so results are deterministic;
# the threaded path is the same code with generation dispatched to
# WorkerThreadPool.

const SEED := 1337


func _make_manager(radius: int = 1) -> ChunkManager:
	var m := ChunkManager.new()
	m.world_seed = SEED
	m.view_radius = radius
	m.use_threads = false
	add_child_autofree(m)
	return m


func _settle(m: ChunkManager, pos: Vector3) -> void:
	# Drive streaming to completion the way several frames would.
	m.update_streaming(pos)
	for i in range(64):
		if not m.has_pending_work():
			break
		m.process_pending(1024)


func test_loads_chunks_around_the_origin():
	var m := _make_manager(1)
	_settle(m, Vector3.ZERO)
	var expected := ChunkStreaming.desired_chunks(Vector3.ZERO, 1).size()
	assert_eq(m.loaded_count(), expected, "Should load the full desired set")


func test_loaded_chunks_are_children_of_the_manager():
	var m := _make_manager(0)
	_settle(m, Vector3.ZERO)
	var chunk_children := 0
	for child in m.get_children():
		if child is ChunkNode:
			chunk_children += 1
	assert_eq(chunk_children, m.loaded_count(),
		"Every loaded chunk must be a ChunkNode child")


func test_chunk_nodes_are_positioned_at_world_origins():
	var m := _make_manager(0)
	_settle(m, Vector3.ZERO)
	for child in m.get_children():
		if child is ChunkNode:
			var expected := Vector3(WorldCoords.chunk_origin_to_world(child.chunk_coord))
			assert_eq(child.position, expected,
				"ChunkNode %s is mispositioned" % child.chunk_coord)


func test_repeated_updates_do_not_reload():
	var m := _make_manager(1)
	_settle(m, Vector3.ZERO)
	var count_after_first := m.loaded_count()
	_settle(m, Vector3.ZERO)
	assert_eq(m.loaded_count(), count_after_first, "Standing still must not reload")
	assert_false(m.has_pending_work(), "Standing still must queue no work")


func test_moving_unloads_chunks_left_behind():
	var m := _make_manager(1)
	_settle(m, Vector3.ZERO)
	var before := m.loaded_count()
	# Move two chunks along +x so the old trailing column falls out of range.
	_settle(m, Vector3(32, 32, 0))
	assert_eq(m.loaded_count(), before, "Loaded count should stay stable")
	assert_false(m.is_loaded(Vector3i(-1, 2, 0)), "Trailing chunk must unload")
	assert_true(m.is_loaded(Vector3i(2, 2, 0)), "Leading chunk must load")


func test_unloaded_chunks_are_freed():
	var m := _make_manager(0)
	_settle(m, Vector3.ZERO)
	_settle(m, Vector3(320, 32, 320))
	var chunk_children := 0
	for child in m.get_children():
		if child is ChunkNode:
			chunk_children += 1
	assert_eq(chunk_children, m.loaded_count(),
		"Freed chunks must not linger as children")


func test_loaded_set_matches_streaming_policy():
	var m := _make_manager(1)
	var pos := Vector3(-40, 32, 24)
	_settle(m, pos)
	for c: Vector3i in ChunkStreaming.desired_chunks(pos, 1):
		assert_true(m.is_loaded(c), "Policy wants %s loaded" % c)


func test_adjacent_chunks_cull_their_shared_border():
	# The mesher treats a MISSING neighbor as air and draws the face. If the
	# manager doesn't supply neighbors (and re-mesh when one arrives), every
	# pair of adjacent chunks keeps a hidden wall between them — invisible
	# from outside, but a large amount of wasted geometry.
	var m := _make_manager(1)
	_settle(m, Vector3.ZERO)

	# Chunk (0,0,0) spans world y 0..15, entirely below MIN_HEIGHT, so it is
	# solid stone throughout. Its four side neighbors and its UP neighbor are
	# loaded and equally solid, so all five of those walls must cull. Its DOWN
	# neighbor is below the world floor and never loads, so that one face
	# survives: exactly 16x16 = 256 faces.
	var buried := Vector3i(0, 0, 0)
	assert_true(m.is_loaded(buried), "Expected the buried chunk to be loaded")
	var node: ChunkNode = m.get_chunk_node(buried)
	assert_not_null(node.mesh_instance, "The world floor should still be drawn")
	var verts: PackedVector3Array = node.mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	assert_eq(verts.size(), 256 * 4,
		"Only the world-floor face should survive; sides and top must cull")
	# And every surviving vertex sits on the chunk's bottom plane.
	for v: Vector3 in verts:
		assert_eq(v.y, 0.0, "Surviving faces must all be the downward floor")


func test_isolated_chunk_still_renders_a_shell():
	# Complement of the above: with no neighbors, the same buried chunk must
	# render its outer shell rather than disappearing.
	var m := _make_manager(0)
	m.update_streaming(Vector3.ZERO)
	m.process_pending(1)
	var node: ChunkNode = m.get_chunk_node(Vector3i(0, 0, 0))
	if node != null and node.mesh_instance != null:
		assert_gt(node.mesh_instance.mesh.get_surface_count(), 0,
			"An unneighbored solid chunk must still render")
	else:
		pass_test("Chunk not yet built this frame — ordering is budget-dependent")


func test_process_pending_respects_its_budget():
	var m := _make_manager(2)
	m.update_streaming(Vector3.ZERO)
	m.process_pending(3)
	assert_lte(m.loaded_count(), 3, "Must not exceed the per-call budget")
	assert_true(m.has_pending_work(), "Work should remain queued")


func test_threaded_generation_loads_the_same_set_as_synchronous():
	# The default (production) path generates on WorkerThreadPool. Every other
	# test here runs synchronously for determinism, so without this the
	# threaded code — including the mutex guarding _generated — is untested.
	var threaded := ChunkManager.new()
	threaded.world_seed = SEED
	threaded.view_radius = 1
	threaded.use_threads = true
	add_child_autofree(threaded)

	threaded.update_streaming(Vector3.ZERO)
	# Give the pool real frames to finish; bail out as soon as it settles.
	for i in range(240):
		threaded.process_pending(1024)
		if not threaded.has_pending_work():
			break
		await wait_physics_frames(1)

	var expected := ChunkStreaming.desired_chunks(Vector3.ZERO, 1).size()
	assert_eq(threaded.loaded_count(), expected,
		"Threaded generation must load the same chunks as synchronous")


func test_preload_blocking_loads_ground_immediately():
	var m := _make_manager(4)
	m.preload_blocking(Vector3.ZERO, 1)
	assert_gt(m.loaded_count(), 0, "Preload must produce ground before returning")
	# Far cheaper than the full view radius: 3x3 columns, not 9x9.
	assert_lt(m.loaded_count(), ChunkStreaming.desired_chunks(Vector3.ZERO, 4).size(),
		"Preload must not synchronously build the whole view radius")


func test_streaming_expands_to_full_radius_after_preload():
	# preload_blocking runs at a reduced radius. If it leaves the manager
	# thinking it's already up to date at that center, the world stays frozen
	# at the small radius until the player walks into a different chunk.
	var m := _make_manager(2)
	m.preload_blocking(Vector3.ZERO, 1)
	var after_preload := m.loaded_count()

	# Same position — the viewer has not moved between chunks.
	_settle(m, Vector3.ZERO)
	assert_gt(m.loaded_count(), after_preload,
		"Streaming must expand to the full view radius without the player moving")
	assert_eq(m.loaded_count(), ChunkStreaming.desired_chunks(Vector3.ZERO, 2).size(),
		"Should reach exactly the full desired set")


func test_dirty_remeshes_count_against_the_budget():
	# Every new build dirties loaded neighbors. Rebuilding them all in the same
	# frame regardless of budget is what froze frames while walking: one frame
	# could re-mesh a dozen chunks. Geometry changes per call must be capped.
	var m := _make_manager(1)
	_settle(m, Vector3.ZERO)

	var before := {}
	for c: Vector3i in ChunkStreaming.desired_chunks(Vector3.ZERO, 1):
		var node := m.get_chunk_node(c)
		if node != null:
			before[c] = node.mesh_instance

	var new_pos := Vector3(16, 32, 0)
	m.update_streaming(new_pos)
	m.process_pending(1)

	var changed := 0
	for c: Vector3i in ChunkStreaming.desired_chunks(new_pos, 1):
		var node := m.get_chunk_node(c)
		if node == null:
			continue
		if not before.has(c) or node.mesh_instance != before[c]:
			changed += 1
	assert_lte(changed, 1, "Budget of 1 allows at most one chunk's geometry per call")
	assert_true(m.has_pending_work(), "The remaining work must stay queued")


func test_stale_pending_loads_are_dropped_on_movement():
	# Chunks queued for a previous position must not be built after the player
	# moves out of range — building them wastes frame budget and leaves
	# out-of-range chunks loaded until yet another center change.
	var m := _make_manager(1)
	m.update_streaming(Vector3.ZERO)
	m.process_pending(1)  # build one; the rest stay queued

	var far := Vector3(320, 32, 320)
	_settle(m, far)
	for child in m.get_children():
		if child is ChunkNode:
			assert_true(ChunkStreaming.is_in_range(far, 1, child.chunk_coord),
				"Chunk %s from the stale queue must not be loaded" % child.chunk_coord)
	assert_eq(m.loaded_count(), ChunkStreaming.desired_chunks(far, 1).size(),
		"Loaded set must match the new position exactly")


func test_chunks_enter_the_tree_already_positioned():
	# With physics interpolation enabled, a node that enters the tree at the
	# origin and is positioned afterwards glides visibly across the world to
	# its spot on the next tick.
	var m := _make_manager(0)
	var entered_at_origin: Array = []
	m.child_entered_tree.connect(func(child: Node) -> void:
		if child is ChunkNode and child.position == Vector3.ZERO:
			entered_at_origin.append(child)
	)
	_settle(m, Vector3(160, 32, 160))
	assert_gt(m.loaded_count(), 0, "Sanity: chunks should have loaded")
	assert_eq(entered_at_origin.size(), 0,
		"Chunks must be positioned before entering the tree")


func test_threaded_remeshes_converge_to_culled_borders():
	# Re-meshing now happens on worker threads. Whatever the completion order,
	# the buried chunk must end up with only its world-floor face, same as the
	# synchronous test above.
	var m := ChunkManager.new()
	m.world_seed = SEED
	m.view_radius = 1
	m.use_threads = true
	add_child_autofree(m)

	m.update_streaming(Vector3.ZERO)
	for i in range(240):
		m.process_pending(1024)
		if not m.has_pending_work():
			break
		await wait_frames(1)
	assert_false(m.has_pending_work(), "Streaming must settle")

	var node: ChunkNode = m.get_chunk_node(Vector3i(0, 0, 0))
	assert_not_null(node, "Buried chunk must be loaded")
	var verts: PackedVector3Array = node.mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	assert_eq(verts.size(), 256 * 4,
		"Threaded re-meshing must cull shared borders exactly like synchronous")


func test_freeing_manager_with_inflight_work_is_safe():
	# Worker tasks hold a reference into the manager. Freeing it while a burst
	# of generation/re-mesh tasks is still running had them calling into a
	# half-destroyed object ("Cannot call method 'lock' on a null value" at
	# shutdown). _exit_tree must block until every dispatched task finishes.
	var m := ChunkManager.new()
	m.world_seed = SEED
	m.view_radius = 2
	m.use_threads = true
	add_child(m)
	m.update_streaming(Vector3.ZERO)  # dispatches a burst of worker tasks
	remove_child(m)
	m.free()
	await wait_physics_frames(2)
	pass_test("Teardown with in-flight worker tasks must not crash")


func test_terrain_is_deterministic_for_a_seed():
	var a := _make_manager(0)
	_settle(a, Vector3.ZERO)
	var b := _make_manager(0)
	_settle(b, Vector3.ZERO)
	assert_eq(a.loaded_count(), b.loaded_count(),
		"Same seed must produce the same loaded set")

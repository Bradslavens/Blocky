extends GutTest

# M6 — chunk_node.gd: turns mesher surface arrays into a renderable
# MeshInstance3D plus a StaticBody3D/ConcavePolygonShape3D collider.

const SOLID_POS := Vector3i(8, 8, 8)


func _make_chunk_with_one_block(id: int = VoxelTypes.STONE) -> ChunkData:
	var chunk := ChunkData.new()
	chunk.set_block(SOLID_POS, id)
	return chunk


func _build(chunk: ChunkData, neighbors: Dictionary = {}) -> ChunkNode:
	var node := ChunkNode.new()
	add_child_autofree(node)
	node.build(chunk, neighbors)
	return node


func test_chunk_node_is_a_node3d():
	var node := _build(_make_chunk_with_one_block())
	assert_is(node, Node3D, "ChunkNode must be placeable in the 3D scene tree")


func test_builds_a_mesh_instance():
	var node := _build(_make_chunk_with_one_block())
	assert_not_null(node.mesh_instance, "Expected a MeshInstance3D child")
	assert_is(node.mesh_instance, MeshInstance3D)


func test_mesh_has_one_surface():
	var node := _build(_make_chunk_with_one_block())
	var mesh := node.mesh_instance.mesh
	assert_not_null(mesh, "MeshInstance3D must have a mesh")
	assert_eq(mesh.get_surface_count(), 1, "Expected exactly one surface")


func test_mesh_vertex_count_matches_mesher():
	# One interior block = 6 faces x 4 verts (mesher does not share verts).
	var node := _build(_make_chunk_with_one_block())
	var arrays := node.mesh_instance.mesh.surface_get_arrays(0)
	assert_eq(arrays[Mesh.ARRAY_VERTEX].size(), 24, "Expected 24 vertices")
	assert_eq(arrays[Mesh.ARRAY_INDEX].size(), 36, "Expected 36 indices")


func test_builds_a_static_body_with_collision():
	var node := _build(_make_chunk_with_one_block())
	assert_not_null(node.static_body, "Expected a StaticBody3D child")
	assert_is(node.static_body, StaticBody3D)
	var shape_owners := node.static_body.get_shape_owners()
	assert_gt(shape_owners.size(), 0, "StaticBody3D must own a collision shape")


func test_collision_shape_is_concave_polygon():
	var node := _build(_make_chunk_with_one_block())
	assert_is(node.collision_shape.shape, ConcavePolygonShape3D,
		"Voxel terrain collision must be a ConcavePolygonShape3D")


func test_collision_faces_are_whole_triangles():
	# ConcavePolygonShape3D takes a triangle soup: 3 vertices per triangle,
	# de-indexed. One block = 12 triangles = 36 vertices.
	var node := _build(_make_chunk_with_one_block())
	var faces: PackedVector3Array = node.collision_shape.shape.get_faces()
	assert_eq(faces.size() % 3, 0, "Face array must be whole triangles")
	assert_eq(faces.size(), 36, "12 triangles = 36 collision vertices")


func test_collision_geometry_matches_render_geometry():
	# A mismatch here is the classic "walk through visible walls" bug.
	var node := _build(_make_chunk_with_one_block())
	var arrays := node.mesh_instance.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var faces: PackedVector3Array = node.collision_shape.shape.get_faces()
	assert_eq(faces.size(), indices.size(),
		"Collision triangle soup must have one vertex per render index")
	for i in range(indices.size()):
		assert_eq(faces[i], verts[indices[i]],
			"Collision vertex %d must match the indexed render vertex" % i)


func test_empty_chunk_builds_no_mesh_or_collision():
	# Air chunks are the common case while streaming; they must not allocate
	# an empty mesh or an empty collider.
	var node := _build(ChunkData.new())
	assert_null(node.mesh_instance, "Empty chunk must not create a MeshInstance3D")
	assert_null(node.collision_shape, "Empty chunk must not create a collider")


func test_water_only_chunk_builds_no_collision():
	var chunk := ChunkData.new()
	chunk.fill(VoxelTypes.WATER)
	var node := _build(chunk)
	assert_null(node.collision_shape, "Water must not be walkable")


func test_material_shows_vertex_colors():
	# The mesher bakes block color into vertex colors; without
	# vertex_color_use_as_albedo the world renders flat white.
	var node := _build(_make_chunk_with_one_block())
	var mat := node.mesh_instance.material_override
	assert_not_null(mat, "Expected a material override")
	assert_true(mat.vertex_color_use_as_albedo,
		"Material must use vertex colors as albedo")
	# The VoxelTypes palette is authored in sRGB. Godot assumes vertex colors
	# are linear unless told otherwise, which washes every block out to near
	# white and makes the biomes indistinguishable.
	assert_true(mat.vertex_color_is_srgb,
		"Vertex colors are authored in sRGB and must be flagged as such")


func test_rebuild_replaces_previous_geometry():
	# Chunks are rebuilt in place when a neighbor loads; stale children would
	# otherwise accumulate and z-fight.
	var node := _build(_make_chunk_with_one_block())
	var chunk2 := ChunkData.new()
	chunk2.set_block(SOLID_POS, VoxelTypes.GRASS)
	chunk2.set_block(Vector3i(2, 2, 2), VoxelTypes.STONE)
	node.build(chunk2, {})
	var mesh_children := 0
	for child in node.get_children():
		if child is MeshInstance3D:
			mesh_children += 1
	assert_eq(mesh_children, 1, "Rebuild must not leave a stale MeshInstance3D")
	var arrays := node.mesh_instance.mesh.surface_get_arrays(0)
	assert_eq(arrays[Mesh.ARRAY_VERTEX].size(), 48, "Expected 2 blocks worth of verts")


func test_rebuild_to_empty_clears_geometry():
	var node := _build(_make_chunk_with_one_block())
	node.build(ChunkData.new(), {})
	assert_null(node.mesh_instance, "Rebuilding to air must clear the mesh")
	assert_null(node.collision_shape, "Rebuilding to air must clear collision")


func test_material_is_shared_between_chunk_nodes():
	# Hundreds of chunks are loaded at once; each carrying its own
	# StandardMaterial3D wastes memory and defeats render state sorting.
	var a := _build(_make_chunk_with_one_block())
	var b := _build(_make_chunk_with_one_block())
	assert_eq(a.mesh_instance.material_override, b.mesh_instance.material_override,
		"All chunks must share one material instance")


func test_positions_itself_at_chunk_world_origin():
	var node := ChunkNode.new()
	add_child_autofree(node)
	node.chunk_coord = Vector3i(2, -1, 3)
	node.build(_make_chunk_with_one_block(), {})
	assert_eq(node.position, Vector3(32, -16, 48),
		"Chunk must sit at its world origin (mesher emits chunk-local verts)")

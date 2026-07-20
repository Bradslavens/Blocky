extends GutTest

# M5 — chunk_mesher.gd: culled meshing of a ChunkData (+ neighbors) into a
# Godot surface array. Pure logic — no Node, no scene tree; the returned
# arrays are handed to ArrayMesh.add_surface_from_arrays() by M6, not here.


func _make_solid_chunk(local_pos: Vector3i, id: int) -> ChunkData:
	var chunk := ChunkData.new()
	chunk.set_block(local_pos, id)
	return chunk


func _index_count_ok(arrays: Array) -> void:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert_eq(indices.size() % 3, 0, "Index count must be a multiple of 3")
	for idx in indices:
		assert_between(idx, 0, vertices.size() - 1, "Index out of range of vertex array")


## Assert every triangle is front-facing as GODOT defines it.
##
## Godot uses CLOCKWISE winding for front faces. Viewed from outside the
## block — i.e. from the direction the stored normal points — a front-facing
## triangle therefore winds clockwise, which means (p1-p0) x (p2-p0) points
## AWAY from the viewer, opposite the stored normal.
##
## Getting this backwards is not a cosmetic bug: backface culling makes every
## surface invisible (you see straight through terrain into its interior) and
## ConcavePolygonShape3D, which collides only on its front side, lets the
## player fall through the world. Both of those actually happened before this
## assertion was corrected — the original version only checked that the
## winding was self-consistent with the stored normal, which an entirely
## inverted mesh satisfies just fine.
func _assert_triangles_wind_outward(arrays: Array, label: String) -> void:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var triangle_count := indices.size() / 3
	for t in range(triangle_count):
		var i0 := indices[t * 3]
		var i1 := indices[t * 3 + 1]
		var i2 := indices[t * 3 + 2]
		var p0 := vertices[i0]
		var p1 := vertices[i1]
		var p2 := vertices[i2]
		var geometric_normal := (p1 - p0).cross(p2 - p0).normalized()
		var stored_normal := normals[i0]
		assert_true(
			geometric_normal.is_equal_approx(-stored_normal),
			("%s: triangle %d is not front-facing under Godot's clockwise "
				+ "winding (geometric normal %s, stored normal %s)")
				% [label, t, geometric_normal, stored_normal]
		)


# --- 1. Empty chunk -----------------------------------------------------

func test_empty_chunk_has_no_geometry():
	var chunk := ChunkData.new()
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})
	assert_true(arrays.is_empty(), "Empty chunk must produce no geometry")


# --- 2. Single interior block --------------------------------------------

func test_single_interior_block_has_six_faces():
	var chunk := _make_solid_chunk(Vector3i(8, 8, 8), VoxelTypes.STONE)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})
	assert_false(arrays.is_empty(), "A solid block must produce geometry")

	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert_eq(vertices.size(), 24, "6 faces * 4 unshared vertices per face")
	assert_eq(indices.size(), 36, "6 faces * 6 indices per face (2 tris)")
	assert_eq(indices.size() / 3, 12, "6 faces * 2 triangles")
	_index_count_ok(arrays)


# --- 3. Two adjacent blocks cull the shared interior face ----------------

func test_two_adjacent_blocks_cull_shared_faces():
	var chunk := ChunkData.new()
	chunk.set_block(Vector3i(8, 8, 8), VoxelTypes.STONE)
	chunk.set_block(Vector3i(9, 8, 8), VoxelTypes.STONE)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})

	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var face_count := indices.size() / 6
	assert_eq(face_count, 10, "12 faces minus the 2 shared/culled faces")
	_index_count_ok(arrays)


# --- 4. Fully solid chunk emits only the outer shell ----------------------

func test_fully_solid_chunk_emits_only_outer_shell():
	var chunk := ChunkData.new()
	chunk.fill(VoxelTypes.STONE)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})

	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var expected_faces := 6 * 16 * 16
	assert_eq(indices.size() / 6, expected_faces,
		"Fully solid chunk must emit exactly the outer shell (interior culled)")
	assert_eq(vertices.size(), expected_faces * 4)
	assert_eq(indices.size(), expected_faces * 6)
	_index_count_ok(arrays)


# --- 5. Normals: all 6 axis-aligned directions, unit length, on the ------
# ---    correct side of the block. ----------------------------------------

func test_normals_cover_all_six_directions_and_are_unit_length():
	var chunk := _make_solid_chunk(Vector3i(8, 8, 8), VoxelTypes.STONE)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]

	var expected_dirs: Array[Vector3i] = [
		Vector3i.LEFT, Vector3i.RIGHT, Vector3i.UP,
		Vector3i.DOWN, Vector3i.FORWARD, Vector3i.BACK,
	]
	var seen := {}
	var center := Vector3(8.5, 8.5, 8.5)  # center of the block at (8,8,8)

	for i in range(normals.size()):
		var n: Vector3 = normals[i]
		assert_true(is_equal_approx(n.length(), 1.0), "Normal %s must be unit length" % n)
		seen[n] = true
		# The vertex must lie on the outward side of the block center along
		# its own normal — catches a normal that's correct in direction set
		# but attached to the wrong face's vertices.
		var offset: Vector3 = vertices[i] - center
		assert_true(offset.dot(n) > 0.0,
			"Vertex %s with normal %s must lie on the outward side of the block" % [vertices[i], n])

	assert_eq(seen.size(), 6, "Exactly the 6 axis-aligned normals must appear")
	for dir: Vector3i in expected_dirs:
		assert_true(seen.has(Vector3(dir)), "Missing expected normal for direction %s" % dir)


# --- 6. Winding: triangles must face outward ------------------------------

func test_single_block_winds_outward():
	var chunk := _make_solid_chunk(Vector3i(8, 8, 8), VoxelTypes.STONE)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})
	_assert_triangles_wind_outward(arrays, "single block")


func test_shell_winds_outward():
	var chunk := ChunkData.new()
	chunk.fill(VoxelTypes.STONE)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})
	_assert_triangles_wind_outward(arrays, "fully solid shell")


# --- 7. Vertex colors ------------------------------------------------------

func test_vertex_colors_match_block_id():
	var chunk := _make_solid_chunk(Vector3i(8, 8, 8), VoxelTypes.STONE)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]

	var expected := VoxelTypes.color(VoxelTypes.STONE)
	for c: Color in colors:
		assert_eq(c, expected, "All vertices of a single-type block must carry that block's color")


func test_two_block_types_produce_both_colors():
	var chunk := ChunkData.new()
	# Far apart so neither culls the other's faces.
	chunk.set_block(Vector3i(2, 2, 2), VoxelTypes.DIRT)
	chunk.set_block(Vector3i(10, 10, 10), VoxelTypes.STONE)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]

	var dirt_html := VoxelTypes.color(VoxelTypes.DIRT).to_html()
	var stone_html := VoxelTypes.color(VoxelTypes.STONE).to_html()
	var seen := {}
	for c: Color in colors:
		seen[c.to_html()] = true

	assert_true(seen.has(dirt_html), "DIRT color must appear")
	assert_true(seen.has(stone_html), "STONE color must appear")
	assert_eq(seen.size(), 2, "Only the two present block colors should appear")


# --- 8. Border faces resolved against neighbors, on more than one axis ----

func test_border_face_culled_by_solid_neighbor_on_x_axis():
	var chunk := _make_solid_chunk(Vector3i(15, 0, 0), VoxelTypes.STONE)
	var neighbor := _make_solid_chunk(Vector3i(0, 0, 0), VoxelTypes.STONE)
	var neighbors := {Vector3i.RIGHT: neighbor}
	assert_false(
		ChunkMesher.is_face_visible(chunk, neighbors, Vector3i(15, 0, 0), Vector3i.RIGHT),
		"Solid neighbor voxel across the +X border must cull the face"
	)


func test_border_face_emitted_with_air_neighbor_on_x_axis():
	var chunk := _make_solid_chunk(Vector3i(15, 0, 0), VoxelTypes.STONE)
	var neighbor := ChunkData.new()  # all air
	var neighbors := {Vector3i.RIGHT: neighbor}
	assert_true(
		ChunkMesher.is_face_visible(chunk, neighbors, Vector3i(15, 0, 0), Vector3i.RIGHT),
		"Air neighbor voxel across the +X border must emit the face"
	)


func test_border_face_emitted_with_missing_neighbor_on_x_axis():
	var chunk := _make_solid_chunk(Vector3i(15, 0, 0), VoxelTypes.STONE)
	assert_true(
		ChunkMesher.is_face_visible(chunk, {}, Vector3i(15, 0, 0), Vector3i.RIGHT),
		"No neighbor supplied must be treated as AIR (closed-shell default) -> face emitted"
	)


func test_border_face_emitted_with_explicit_null_neighbor_on_x_axis():
	var chunk := _make_solid_chunk(Vector3i(15, 0, 0), VoxelTypes.STONE)
	var neighbors := {Vector3i.RIGHT: null}
	assert_true(
		ChunkMesher.is_face_visible(chunk, neighbors, Vector3i(15, 0, 0), Vector3i.RIGHT),
		"An explicit null neighbor entry must be treated the same as a missing one"
	)


func test_border_face_culled_by_solid_neighbor_on_y_axis():
	var chunk := _make_solid_chunk(Vector3i(0, 15, 0), VoxelTypes.STONE)
	var neighbor := _make_solid_chunk(Vector3i(0, 0, 0), VoxelTypes.STONE)
	var neighbors := {Vector3i.UP: neighbor}
	assert_false(
		ChunkMesher.is_face_visible(chunk, neighbors, Vector3i(0, 15, 0), Vector3i.UP),
		"Solid neighbor voxel across the +Y border must cull the face"
	)


func test_border_face_emitted_with_air_neighbor_on_y_axis():
	var chunk := _make_solid_chunk(Vector3i(0, 15, 0), VoxelTypes.STONE)
	var neighbor := ChunkData.new()
	var neighbors := {Vector3i.UP: neighbor}
	assert_true(
		ChunkMesher.is_face_visible(chunk, neighbors, Vector3i(0, 15, 0), Vector3i.UP),
		"Air neighbor voxel across the +Y border must emit the face"
	)


func test_border_face_emitted_with_missing_neighbor_on_y_axis():
	var chunk := _make_solid_chunk(Vector3i(0, 15, 0), VoxelTypes.STONE)
	assert_true(
		ChunkMesher.is_face_visible(chunk, {}, Vector3i(0, 15, 0), Vector3i.UP),
		"No neighbor supplied must be treated as AIR -> face emitted"
	)


func test_border_wiring_end_to_end_via_build_surface_arrays():
	# Sanity-check that build_surface_arrays actually consults `neighbors`
	# (not just is_face_visible in isolation). A single edge voxel with a
	# fully solid neighbor on +X should have only 5 faces, not 6.
	var chunk := _make_solid_chunk(Vector3i(15, 8, 8), VoxelTypes.STONE)
	var neighbor := ChunkData.new()
	neighbor.fill(VoxelTypes.STONE)
	var neighbors := {Vector3i.RIGHT: neighbor}
	var arrays := ChunkMesher.build_surface_arrays(chunk, neighbors)
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert_eq(indices.size() / 6, 5, "The +X face must be culled by the solid neighbor")


# --- 9. WATER produces no solid geometry -----------------------------------

func test_water_only_chunk_has_no_solid_faces():
	var chunk := ChunkData.new()
	chunk.fill(VoxelTypes.WATER)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})
	assert_true(arrays.is_empty(), "A water-only chunk must yield no solid geometry")


# --- 10. Vertex positions within bounds, on integer voxel boundaries -------

func test_vertex_positions_are_within_bounds_and_on_integer_boundaries():
	var chunk := ChunkData.new()
	chunk.fill(VoxelTypes.STONE)
	var arrays := ChunkMesher.build_surface_arrays(chunk, {})
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]

	for p: Vector3 in vertices:
		assert_between(p.x, 0.0, 16.0, "Vertex x out of chunk bounds: %s" % p)
		assert_between(p.y, 0.0, 16.0, "Vertex y out of chunk bounds: %s" % p)
		assert_between(p.z, 0.0, 16.0, "Vertex z out of chunk bounds: %s" % p)
		assert_true(is_equal_approx(p.x, round(p.x)), "Vertex x not on an integer boundary: %s" % p)
		assert_true(is_equal_approx(p.y, round(p.y)), "Vertex y not on an integer boundary: %s" % p)
		assert_true(is_equal_approx(p.z, round(p.z)), "Vertex z not on an integer boundary: %s" % p)


# --- 11. Triangle soup for collision (moved here from ChunkNode so it can ---
# --- run on worker threads alongside the rest of the meshing)             ---

func test_to_triangle_soup_expands_indices_into_whole_triangles():
	var arrays := ChunkMesher.build_surface_arrays(
		_make_solid_chunk(Vector3i(8, 8, 8), VoxelTypes.STONE), {}
	)
	var soup := ChunkMesher.to_triangle_soup(arrays)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert_eq(soup.size(), indices.size(), "One soup vertex per render index")
	assert_eq(soup.size() % 3, 0, "Soup must be whole triangles")
	for i in range(indices.size()):
		assert_eq(soup[i], vertices[indices[i]],
			"Soup vertex %d must match the indexed render vertex" % i)

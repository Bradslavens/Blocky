class_name ChunkMesher
extends RefCounted

## Culled meshing: turns a ChunkData (+ optionally its 6 face-neighbors) into
## a Godot surface array. Pure — no Node, no scene tree, no MeshInstance3D.
## Turning the returned arrays into scene nodes / collision shapes is M6's
## job, not this file's.
##
## CULLING RULE: a face is emitted only when the voxel it would be seen
## through is NOT solid. WATER counts as not-solid (VoxelTypes.is_solid),
## so a water-only chunk yields no faces, same as an empty chunk.
##
## BORDER SEMANTICS (deliberate choice — read before touching neighbors):
## when a solid voxel sits on the chunk edge and `neighbors` has no entry
## (or a null entry) for that direction, the neighbor is treated as AIR and
## the face IS emitted. This means a chunk meshed alone (no neighbors known
## yet, e.g. while its neighbors haven't finished generating/loading) always
## renders as a closed, gap-free shell instead of leaking the chunk's guts
## through unresolved seams. Once a real neighbor chunk is supplied for a
## direction, its actual voxel data is consulted and shared solid faces are
## culled as normal.
##
## VERTEX SHARING: each visible face gets its own 4 fresh vertices (not
## shared with adjacent faces), so normals and vertex colors can be constant
## per-face ("flat shaded", no texturing in the MVP). A single interior block
## therefore produces 24 vertices / 36 indices for its 6 faces, not 8/36.
##
## WINDING: Godot treats CLOCKWISE-wound triangles as front-facing. Each
## face's quad corners are laid out counter-clockwise (v0..v3, from u x v ==
## outward normal), so the two triangles are emitted in reversed index order
## to flip them clockwise as seen from outside.
##
## This is worth stating loudly because getting it backwards is not a subtle
## visual artifact: every face becomes backfacing, so terrain renders
## invisible/see-through, AND ConcavePolygonShape3D — which collides on its
## front side only — stops catching the player, who falls through the world.
## Both happened. A test that only checks the winding is self-consistent with
## the stored normal will NOT catch it; see test_chunk_mesher.gd.

const _SIZE := WorldCoords.CHUNK_SIZE


## One entry per cube face: `dir` is the outward-facing direction (matches a
## key in the `neighbors` dictionary passed to build_surface_arrays/
## is_face_visible); `origin` is the corner of the unit voxel cube the face's
## quad starts at; `u`/`v` are the two edge vectors of the quad such that
## u x v == dir (this is what makes the winding come out outward-facing).
## A function (not a const) because Vector3i.RIGHT/.LEFT/etc are engine
## constants, not GDScript compile-time constant expressions.
static func _face_specs() -> Array:
	return [
		{"dir": Vector3i.RIGHT, "origin": Vector3i(1, 0, 0), "u": Vector3i(0, 1, 0), "v": Vector3i(0, 0, 1)},
		{"dir": Vector3i.LEFT, "origin": Vector3i(0, 0, 0), "u": Vector3i(0, 0, 1), "v": Vector3i(0, 1, 0)},
		{"dir": Vector3i.UP, "origin": Vector3i(0, 1, 0), "u": Vector3i(0, 0, 1), "v": Vector3i(1, 0, 0)},
		{"dir": Vector3i.DOWN, "origin": Vector3i(0, 0, 0), "u": Vector3i(1, 0, 0), "v": Vector3i(0, 0, 1)},
		{"dir": Vector3i.BACK, "origin": Vector3i(0, 0, 1), "u": Vector3i(1, 0, 0), "v": Vector3i(0, 1, 0)},
		{"dir": Vector3i.FORWARD, "origin": Vector3i(0, 0, 0), "u": Vector3i(0, 1, 0), "v": Vector3i(1, 0, 0)},
	]


## True if the face of the (assumed-solid) voxel at local_pos facing
## `direction` should be drawn, i.e. the voxel one step past it in that
## direction is not solid. Resolves across chunk borders using `neighbors`
## (direction -> ChunkData); a missing/null neighbor for that direction is
## treated as AIR (see file header BORDER SEMANTICS) so the face is emitted.
static func is_face_visible(
	chunk: ChunkData, neighbors: Dictionary, local_pos: Vector3i, direction: Vector3i
) -> bool:
	var neighbor_pos := local_pos + direction
	if WorldCoords.is_in_bounds(neighbor_pos):
		return not chunk.is_solid(neighbor_pos)

	var neighbor_chunk: ChunkData = neighbors.get(direction)
	if neighbor_chunk == null:
		return true  # no neighbor loaded -> treat as AIR -> emit the face

	# neighbor_pos overflowed exactly one axis (direction is axis-aligned and
	# local_pos was in-bounds), so wrapping it back into [0, SIZE-1] lands on
	# the correct voxel in the neighbor chunk.
	var wrapped := WorldCoords.world_to_local(neighbor_pos)
	return not neighbor_chunk.is_solid(wrapped)


## Build a culled-mesh surface array for `chunk`. `neighbors` maps a face
## direction (Vector3i, e.g. Vector3i.LEFT) to the adjacent ChunkData in that
## direction, or may omit/null a direction if that neighbor isn't loaded.
## Returns an Array sized Mesh.ARRAY_MAX with ARRAY_VERTEX / ARRAY_NORMAL /
## ARRAY_COLOR / ARRAY_INDEX populated, or an empty Array ([]) if the chunk
## produces no geometry (e.g. empty or water-only).
static func build_surface_arrays(chunk: ChunkData, neighbors: Dictionary) -> Array:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var face_specs := _face_specs()

	for x in range(_SIZE):
		for y in range(_SIZE):
			for z in range(_SIZE):
				var local_pos := Vector3i(x, y, z)
				var block_id := chunk.get_block(local_pos)
				if not VoxelTypes.is_solid(block_id):
					continue
				var block_color := VoxelTypes.color(block_id)

				for face: Dictionary in face_specs:
					var direction: Vector3i = face["dir"]
					if not is_face_visible(chunk, neighbors, local_pos, direction):
						continue

					var origin: Vector3i = local_pos + (face["origin"] as Vector3i)
					var u: Vector3i = face["u"]
					var v: Vector3i = face["v"]
					var v0 := Vector3(origin)
					var v1 := Vector3(origin + u)
					var v2 := Vector3(origin + u + v)
					var v3 := Vector3(origin + v)
					var normal := Vector3(direction)

					var base_index := vertices.size()
					vertices.append(v0)
					vertices.append(v1)
					vertices.append(v2)
					vertices.append(v3)
					for _i in range(4):
						normals.append(normal)
						colors.append(block_color)
					# Reversed order (0,2,1 / 0,3,2) so the quad winds CLOCKWISE
					# viewed from outside, which is what Godot treats as
					# front-facing. See the WINDING note in the file header.
					indices.append(base_index)
					indices.append(base_index + 2)
					indices.append(base_index + 1)
					indices.append(base_index)
					indices.append(base_index + 3)
					indices.append(base_index + 2)

	if vertices.is_empty():
		return []

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


## ConcavePolygonShape3D takes a de-indexed triangle soup (3 vertices per
## triangle) rather than the indexed arrays the renderer uses. Expanding from
## the same vertex/index data the mesh was built from is what guarantees
## collision matches what you can see. Lives here (pure) rather than in
## ChunkNode so it can run on worker threads with the rest of the meshing.
static func to_triangle_soup(arrays: Array) -> PackedVector3Array:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var faces := PackedVector3Array()
	faces.resize(indices.size())
	for i in range(indices.size()):
		faces[i] = vertices[indices[i]]
	return faces

class_name ChunkNode
extends Node3D

## Engine layer: turns the pure mesher's surface arrays into something the
## renderer and physics server can use — a MeshInstance3D plus a StaticBody3D
## carrying a ConcavePolygonShape3D.
##
## All the meshing decisions live in ChunkMesher (src/core/). This file does
## no culling or geometry math of its own; it only converts and parents the
## result. Keep it that way — the math belongs where it can be unit-tested
## headless.
##
## The mesher emits vertices in CHUNK-LOCAL space ([0, CHUNK_SIZE]), so this
## node positions itself at its chunk's world origin and lets the transform do
## the placement.

## Chunk this node renders. Set before calling build() so the node positions
## itself correctly.
var chunk_coord: Vector3i = Vector3i.ZERO

## Created on demand by build(); both stay null for chunks with no solid
## geometry (pure air, or water-only). Streaming spends most of its time on
## empty chunks, so allocating an empty mesh and collider for each would be
## pure waste.
var mesh_instance: MeshInstance3D = null
var static_body: StaticBody3D = null
var collision_shape: CollisionShape3D = null

## Face directions (Vector3i) whose neighbor DATA was available when this
## node's current mesh was computed. The manager uses it to decide whether a
## re-mesh is actually needed when a neighbor loads or unloads, instead of
## re-meshing every border chunk repeatedly.
var consulted_dirs: Array = []

static var _material: StandardMaterial3D = null


## Build (or rebuild) this chunk's geometry from voxel data, meshing on the
## calling thread. `neighbors` maps a face direction to the adjacent
## ChunkData, and is passed straight through to the mesher for border face
## culling. Streaming uses apply_mesh_arrays with worker-thread payloads
## instead; this stays as the direct path for standalone use and tests.
func build(chunk: ChunkData, neighbors: Dictionary) -> void:
	var arrays := ChunkMesher.build_surface_arrays(chunk, neighbors)
	var soup := PackedVector3Array()
	if not arrays.is_empty():
		soup = ChunkMesher.to_triangle_soup(arrays)
	consulted_dirs = neighbors.keys()
	apply_mesh_arrays(arrays, soup)


## Apply pre-computed mesher output (typically produced on a worker thread —
## this is the cheap main-thread half: node/mesh/shape assembly only).
func apply_mesh_arrays(arrays: Array, soup: PackedVector3Array) -> void:
	position = Vector3(WorldCoords.chunk_origin_to_world(chunk_coord))

	# Rebuilds happen when a neighbor finishes loading and border faces need
	# re-culling. Clear first so stale geometry can't accumulate or z-fight.
	_clear()
	if arrays.is_empty():
		return

	_build_mesh(arrays)
	_build_collision(soup)


## Free any existing geometry, returning the node to its empty state.
func _clear() -> void:
	# remove_child before queue_free: the free is deferred to end of frame, so
	# detaching first keeps the doomed node out of get_children() immediately.
	if mesh_instance != null:
		remove_child(mesh_instance)
		mesh_instance.queue_free()
		mesh_instance = null
	if static_body != null:
		remove_child(static_body)
		static_body.queue_free()
		static_body = null
	collision_shape = null


func _build_mesh(arrays: Array) -> void:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	mesh_instance = MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.material_override = _get_material()
	add_child(mesh_instance)


func _build_collision(soup: PackedVector3Array) -> void:
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(soup)

	collision_shape = CollisionShape3D.new()
	collision_shape.shape = shape

	static_body = StaticBody3D.new()
	static_body.add_child(collision_shape)
	add_child(static_body)


## Shared across every chunk — one material instance instead of thousands.
## vertex_color_use_as_albedo is what makes the mesher's baked per-block
## colors actually show; without it the whole world renders flat white.
static func _get_material() -> StandardMaterial3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.vertex_color_use_as_albedo = true
		# VoxelTypes' palette is authored in sRGB (the values you'd type into
		# a color picker). Godot treats vertex colors as LINEAR unless told
		# otherwise, which renders every block far too bright — sand came out
		# pure white and the biomes stopped being distinguishable.
		_material.vertex_color_is_srgb = true
	return _material

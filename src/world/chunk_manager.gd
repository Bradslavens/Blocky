class_name ChunkManager
extends Node3D

## Engine layer: owns the live ChunkNode children and applies the streaming
## decisions made by ChunkStreaming (pure). This file deliberately contains no
## streaming *policy* — only the mechanics of generating, building, and freeing
## chunks without hitching the main thread.
##
## THREADING: terrain generation is pure and self-contained, so it runs on
## WorkerThreadPool. Mesh/collision construction touches the scene tree, so it
## must happen on the main thread — process_pending() does that with a
## per-frame budget rather than building everything the moment it is ready.
##
## BORDERS: ChunkMesher treats a missing neighbor as air and emits the face.
## That is right for a lone chunk (it renders a closed shell) but wrong once
## the neighbor loads: both chunks would keep the now-hidden wall between them.
## So chunks are built with whatever neighbors exist, and loading a chunk marks
## its already-loaded neighbors dirty for a re-mesh.

@export var world_seed: int = 0
@export var view_radius: int = 4

## Set false in tests to generate on the calling thread, making results
## deterministic instead of depending on pool scheduling.
@export var use_threads: bool = true

## Chunks built per process_pending() call. Mesh + collision construction is
## the expensive main-thread step, so this caps frame cost.
@export var build_budget_per_frame: int = 2

var _nodes: Dictionary = {}          # Vector3i -> ChunkNode
var _generated: Dictionary = {}      # Vector3i -> ChunkData, ready to build
var _pending_load: Array[Vector3i] = []
var _pending_generation: Dictionary = {}  # Vector3i -> true, in flight
var _dirty: Dictionary = {}          # Vector3i -> true, needs a re-mesh
## Sentinel that can't be a real chunk coordinate, so the first
## update_streaming() always runs. _invalidate_center() restores it.
const _NO_CENTER := Vector3i(2147483647, 2147483647, 2147483647)

var _last_center: Vector3i = _NO_CENTER

## Guards _generated and _pending_generation, which worker threads write and
## the main thread reads. GDScript Dictionaries are not thread-safe; without
## this, a concurrent insert during a main-thread read can corrupt the hash
## table rather than merely returning stale data.
var _generation_mutex := Mutex.new()


func _process(_delta: float) -> void:
	process_pending(build_budget_per_frame)


## Recompute what should be loaded for a viewer at world_pos and queue the
## difference. Cheap to call every frame: it early-outs unless the viewer has
## crossed into a different chunk.
func update_streaming(world_pos: Vector3) -> void:
	var center := ChunkStreaming.chunk_at(world_pos)
	if center == _last_center:
		return
	_last_center = center

	var desired := ChunkStreaming.desired_chunks(world_pos, view_radius)
	var delta := ChunkStreaming.compute_delta(_nodes.keys(), desired)

	for coord: Vector3i in delta["to_unload"]:
		_unload(coord)

	for coord: Vector3i in delta["to_load"]:
		_generation_mutex.lock()
		var already := _pending_generation.has(coord) or _generated.has(coord)
		_generation_mutex.unlock()
		if already:
			continue
		_pending_load.append(coord)
		_start_generation(coord)


## True if any chunks are waiting to be generated or built.
func has_pending_work() -> bool:
	return not _pending_load.is_empty() or not _dirty.is_empty()


## Build up to `budget` chunks that have finished generating, plus re-mesh any
## chunks whose neighbors changed. Called every frame by _process; tests call
## it directly to step streaming deterministically.
func process_pending(budget: int) -> void:
	var built := 0
	while built < budget and not _pending_load.is_empty():
		var coord: Vector3i = _pending_load[0]
		if not _is_generated(coord):
			if use_threads:
				break  # still generating; try again next frame
			_generate_now(coord)
		_pending_load.remove_at(0)
		_build(coord)
		built += 1

	# Re-mesh borders after builds, so a chunk that just landed fixes up its
	# neighbors in the same pass.
	for coord: Vector3i in _dirty.keys():
		if _nodes.has(coord):
			_nodes[coord].build(_chunk_data_for(coord), _neighbors_of(coord))
	_dirty.clear()


## Load everything around world_pos right now, on the calling thread, before
## returning. Used at startup: the threaded path builds nothing on the frame
## it's queued, so without a blocking pre-load the player spawns into empty
## space and falls through the world while the first chunks generate.
## Blocking is correct here — there is nothing to play until there's ground.
## `radius` is deliberately much smaller than view_radius: the player only
## needs ground beneath them to not fall, and generating the full view radius
## synchronously means hundreds of chunks before the window even appears. The
## rest streams in threaded over the following frames.
func preload_blocking(world_pos: Vector3, radius: int = 1) -> void:
	var was_threaded := use_threads
	var was_radius := view_radius
	use_threads = false
	view_radius = mini(radius, was_radius)
	update_streaming(world_pos)
	while has_pending_work():
		process_pending(1024)
	use_threads = was_threaded
	view_radius = was_radius
	# update_streaming() early-outs while the viewer stays in the same chunk.
	# The preload just ran at a reduced radius, so without invalidating this
	# the world would stay frozen at that small radius until the player
	# happened to walk into a different chunk.
	_invalidate_center()


## Force the next update_streaming() to recompute even if the viewer hasn't
## moved between chunks.
func _invalidate_center() -> void:
	_last_center = _NO_CENTER


func loaded_count() -> int:
	return _nodes.size()


func is_loaded(coord: Vector3i) -> bool:
	return _nodes.has(coord)


func get_chunk_node(coord: Vector3i) -> ChunkNode:
	return _nodes.get(coord)


func _start_generation(coord: Vector3i) -> void:
	if not use_threads:
		return  # generated lazily in process_pending
	_generation_mutex.lock()
	_pending_generation[coord] = true
	_generation_mutex.unlock()
	WorkerThreadPool.add_task(_generate_task.bind(coord))


## Runs on a worker thread. TerrainGenerator is pure and static, so the only
## shared state touched is the two dictionaries below — and those are written
## under the mutex, since the main thread reads them concurrently.
func _generate_task(coord: Vector3i) -> void:
	var data := TerrainGenerator.generate(world_seed, coord)
	_generation_mutex.lock()
	_generated[coord] = data
	_pending_generation.erase(coord)
	_generation_mutex.unlock()


func _generate_now(coord: Vector3i) -> void:
	var data := TerrainGenerator.generate(world_seed, coord)
	_generation_mutex.lock()
	_generated[coord] = data
	_generation_mutex.unlock()


## Thread-safe read of generated voxel data. Returns null if the chunk hasn't
## finished generating.
func _take_generated(coord: Vector3i) -> ChunkData:
	_generation_mutex.lock()
	var data: ChunkData = _generated.get(coord)
	_generation_mutex.unlock()
	return data


func _is_generated(coord: Vector3i) -> bool:
	return _take_generated(coord) != null


func _build(coord: Vector3i) -> void:
	var data := _take_generated(coord)
	if data == null:
		return

	var node := ChunkNode.new()
	node.chunk_coord = coord
	add_child(node)
	node.build(data, _neighbors_of(coord))
	_nodes[coord] = node

	# This chunk now occludes its neighbors' facing walls — they must re-mesh.
	for direction: Vector3i in _face_directions():
		var neighbor := coord + direction
		if _nodes.has(neighbor):
			_dirty[neighbor] = true


func _unload(coord: Vector3i) -> void:
	var node: ChunkNode = _nodes.get(coord)
	if node != null:
		remove_child(node)
		node.queue_free()
	_nodes.erase(coord)
	_generation_mutex.lock()
	_generated.erase(coord)
	_generation_mutex.unlock()
	_dirty.erase(coord)

	# Neighbors lose an occluder and must re-expose their facing walls.
	for direction: Vector3i in _face_directions():
		var neighbor := coord + direction
		if _nodes.has(neighbor):
			_dirty[neighbor] = true


## Voxel data for a loaded chunk, used when re-meshing. Kept alongside the
## node so a rebuild doesn't have to regenerate terrain.
func _chunk_data_for(coord: Vector3i) -> ChunkData:
	var data := _take_generated(coord)
	if data == null:
		_generate_now(coord)
		data = _take_generated(coord)
	return data


## Neighbor voxel data by direction, for border face culling. Directions with
## no loaded neighbor are simply absent — the mesher reads that as air.
func _neighbors_of(coord: Vector3i) -> Dictionary:
	var result := {}
	for direction: Vector3i in _face_directions():
		var neighbor := coord + direction
		var data := _take_generated(neighbor)
		if data != null:
			result[direction] = data
	return result


static func _face_directions() -> Array:
	return [
		Vector3i.RIGHT, Vector3i.LEFT, Vector3i.UP,
		Vector3i.DOWN, Vector3i.BACK, Vector3i.FORWARD,
	]

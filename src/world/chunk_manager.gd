class_name ChunkManager
extends Node3D

## Engine layer: owns the live ChunkNode children and applies the streaming
## decisions made by ChunkStreaming (pure). This file deliberately contains no
## streaming *policy* — only the mechanics of generating, meshing, and freeing
## chunks without hitching the main thread.
##
## THREADING: both terrain generation AND meshing are pure, so they run on
## WorkerThreadPool. A worker produces a "payload" (surface arrays + collision
## triangle soup); the main thread's only job is the cheap assembly step —
## creating the node, the ArrayMesh, and the collision shape — and even that
## is budgeted per frame. Meshing on the main thread was measured at
## 20-900 ms per frame while walking across a chunk boundary; that IS the
## gameplay hitch this design exists to prevent.
##
## BORDERS: ChunkMesher treats a missing neighbor as air and emits the face.
## That is right for a lone chunk (it renders a closed shell) but wrong once
## the neighbor loads: both chunks would keep the now-hidden wall between
## them. Payloads therefore record which neighbors' data they consulted
## (ChunkNode.consulted_dirs), and a chunk is marked dirty for a re-mesh only
## when that record says its mesh predates a neighbor's data — not on every
## neighbor event, which previously re-meshed the same chunk up to six times.

@export var world_seed: int = 0
@export var view_radius: int = 4

## Set false in tests to generate and mesh on the calling thread, making
## results deterministic instead of depending on pool scheduling.
@export var use_threads: bool = true

## Chunk geometry applications (new builds + re-meshes) per process_pending()
## call. Applying a payload — ArrayMesh + collision shape construction — is
## the only expensive main-thread step left, so this caps frame cost.
@export var build_budget_per_frame: int = 2

var _nodes: Dictionary = {}          # Vector3i -> ChunkNode
var _pending_load: Array[Vector3i] = []  # desired, not yet applied; nearest-first
var _dirty: Dictionary = {}          # Vector3i -> true, needs a re-mesh

## Sentinel that can't be a real chunk coordinate, so the first
## update_streaming() always runs. _invalidate_center() restores it.
const _NO_CENTER := Vector3i(2147483647, 2147483647, 2147483647)

var _last_center: Vector3i = _NO_CENTER

## Guards every dictionary that worker threads touch: _generated, _payloads,
## _pending_generation, and _inflight_remesh. GDScript Dictionaries are not
## thread-safe; without this, a concurrent insert during a main-thread read
## can corrupt the hash table rather than merely returning stale data.
var _generation_mutex := Mutex.new()
var _generated: Dictionary = {}           # Vector3i -> ChunkData (immutable once stored)
var _payloads: Dictionary = {}            # Vector3i -> {"arrays","soup","dirs"}
var _pending_generation: Dictionary = {}  # Vector3i -> true, generation in flight
var _inflight_remesh: Dictionary = {}     # Vector3i -> true, re-mesh in flight

## Ids of dispatched worker tasks not yet known to be finished. Main thread
## only. _exit_tree blocks on these: every task holds a reference into this
## object, so letting the node free while one is mid-flight has it calling
## into a half-destroyed object (a dead mutex, concretely).
var _task_ids: Array[int] = []


func _process(_delta: float) -> void:
	process_pending(build_budget_per_frame)


func _exit_tree() -> void:
	for id: int in _task_ids:
		WorkerThreadPool.wait_for_task_completion(id)
	_task_ids.clear()


## Recompute what should be loaded for a viewer at world_pos and queue the
## difference. Cheap to call every frame: it early-outs unless the viewer has
## crossed into a different chunk.
func update_streaming(world_pos: Vector3) -> void:
	var center := ChunkStreaming.chunk_at(world_pos)
	if center == _last_center:
		return
	_last_center = center

	var desired := ChunkStreaming.desired_chunks(world_pos, view_radius)
	var desired_set := {}
	for c: Vector3i in desired:
		desired_set[c] = true

	var delta := ChunkStreaming.compute_delta(_nodes.keys(), desired)
	for coord: Vector3i in delta["to_unload"]:
		_unload(coord)

	# Drop queued loads the viewer has moved away from. Without this they are
	# still built (burning frame budget) and then linger loaded until the NEXT
	# center change notices them.
	var still_pending: Array[Vector3i] = []
	for coord: Vector3i in _pending_load:
		if desired_set.has(coord):
			still_pending.append(coord)
	_pending_load = still_pending

	_prune_stale_data(desired_set)

	var pending_set := {}
	for c: Vector3i in _pending_load:
		pending_set[c] = true
	for coord: Vector3i in delta["to_load"]:
		if pending_set.has(coord):
			continue
		_pending_load.append(coord)
		_generation_mutex.lock()
		var busy := _pending_generation.has(coord) or _payloads.has(coord)
		_generation_mutex.unlock()
		if not busy:
			_start_generation(coord)


## True if any chunks are waiting to be generated, meshed, or applied.
func has_pending_work() -> bool:
	if not _pending_load.is_empty() or not _dirty.is_empty():
		return true
	_generation_mutex.lock()
	var busy := (
		not _pending_generation.is_empty()
		or not _payloads.is_empty()
		or not _inflight_remesh.is_empty()
	)
	_generation_mutex.unlock()
	return busy


## Apply up to `budget` finished payloads (new chunks and re-meshes combined),
## and dispatch worker re-meshes for dirty chunks. Called every frame by
## _process; tests call it directly to step streaming deterministically.
func process_pending(budget: int) -> void:
	_reap_finished_tasks()
	var applied := 0

	# New chunks first — ground under the player beats cosmetic re-culls.
	while applied < budget and not _pending_load.is_empty():
		var coord: Vector3i = _pending_load[0]
		var payload := _take_payload(coord)
		if payload.is_empty():
			if use_threads:
				break  # nearest chunk still meshing; wait to preserve order
			payload = _compute_payload(coord)
		_pending_load.remove_at(0)
		_apply_build(coord, payload)
		applied += 1

	# Re-meshes. Threaded: dispatching is cheap, so all dirty chunks go to
	# workers immediately; only payload APPLICATION costs budget. Synchronous:
	# mesh inline, still budgeted.
	for coord: Vector3i in _dirty.keys():
		if not _nodes.has(coord):
			_dirty.erase(coord)
			continue
		if use_threads:
			# If a re-mesh is already in flight, leave the coord dirty: its
			# in-flight payload may predate whatever re-dirtied it, so it must
			# be dispatched again once that one lands.
			if _try_dispatch_remesh(coord):
				_dirty.erase(coord)
		else:
			if applied >= budget:
				break
			_dirty.erase(coord)
			_apply_remesh(coord, _compute_payload(coord))
			applied += 1

	# Apply finished worker payloads (re-meshes), and discard payloads for
	# chunks dropped since their dispatch.
	var pending_set := {}
	for c: Vector3i in _pending_load:
		pending_set[c] = true
	_generation_mutex.lock()
	var ready: Array = _payloads.keys()
	_generation_mutex.unlock()
	for coord: Vector3i in ready:
		if pending_set.has(coord):
			continue  # the build loop consumes this one when its turn comes
		if not _nodes.has(coord):
			_discard_stale(coord)
			continue
		if applied >= budget:
			break
		var payload := _take_payload(coord)
		if not payload.is_empty():
			_apply_remesh(coord, payload)
			applied += 1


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


## Coordinates of every currently loaded chunk. The enemy manager (M18) feeds
## this to EnemySpawning so spawns piggyback on the already-streamed world.
func loaded_chunk_coords() -> Array:
	return _nodes.keys()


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
	_dispatch_task(_generate_task.bind(coord))


## Runs on a worker thread: generate the voxel data, then mesh it with
## whatever neighbor data exists right now. Border corrections happen later
## via the dirty/consulted_dirs mechanism when neighbors land.
func _generate_task(coord: Vector3i) -> void:
	var data := TerrainGenerator.generate(world_seed, coord)
	_generation_mutex.lock()
	_generated[coord] = data
	_pending_generation.erase(coord)
	_generation_mutex.unlock()

	var payload := _compute_payload(coord)
	_generation_mutex.lock()
	_payloads[coord] = payload
	_generation_mutex.unlock()


## Runs on a worker thread.
func _remesh_task(coord: Vector3i) -> void:
	var payload := _compute_payload(coord)
	_generation_mutex.lock()
	_payloads[coord] = payload
	_inflight_remesh.erase(coord)
	_generation_mutex.unlock()


## Mesh a chunk into an applicable payload. Runs on worker threads AND on the
## main thread (synchronous mode): every shared read goes through the mutex,
## ChunkData is immutable once stored, and the mesher is pure.
func _compute_payload(coord: Vector3i) -> Dictionary:
	var data := _take_generated(coord)
	if data == null:
		_generate_now(coord)
		data = _take_generated(coord)
	var neighbors := _neighbors_of(coord)
	var arrays := ChunkMesher.build_surface_arrays(data, neighbors)
	var soup := PackedVector3Array()
	if not arrays.is_empty():
		soup = ChunkMesher.to_triangle_soup(arrays)
	return {"arrays": arrays, "soup": soup, "dirs": neighbors.keys()}


func _try_dispatch_remesh(coord: Vector3i) -> bool:
	_generation_mutex.lock()
	var already := _inflight_remesh.has(coord)
	if not already:
		_inflight_remesh[coord] = true
	_generation_mutex.unlock()
	if not already:
		_dispatch_task(_remesh_task.bind(coord))
	return not already


func _dispatch_task(callable: Callable) -> void:
	_task_ids.append(WorkerThreadPool.add_task(callable))


## Wait-and-drop task ids that have finished. Godot keeps a record per task
## until wait_for_task_completion is called, so every id must eventually be
## waited on — here, where the wait is a no-op because the task is done.
func _reap_finished_tasks() -> void:
	var still_running: Array[int] = []
	for id: int in _task_ids:
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
		else:
			still_running.append(id)
	_task_ids = still_running


func _take_payload(coord: Vector3i) -> Dictionary:
	_generation_mutex.lock()
	var payload: Dictionary = _payloads.get(coord, {})
	_payloads.erase(coord)
	_generation_mutex.unlock()
	return payload


func _apply_build(coord: Vector3i, payload: Dictionary) -> void:
	var node := ChunkNode.new()
	node.chunk_coord = coord
	node.consulted_dirs = payload["dirs"]
	# apply_mesh_arrays positions the node BEFORE it enters the tree: with
	# physics interpolation on, a node added at the origin and moved
	# afterwards glides visibly across the world to its spot.
	node.apply_mesh_arrays(payload["arrays"], payload["soup"])
	add_child(node)
	_nodes[coord] = node

	for direction: Vector3i in _face_directions():
		var neighbor: Vector3i = coord + direction
		var neighbor_node: ChunkNode = _nodes.get(neighbor)
		if neighbor_node == null:
			continue
		# The neighbor needs a re-cull only if its mesh predates this chunk's
		# data; if it already consulted it, its border is already correct.
		if not neighbor_node.consulted_dirs.has(-direction):
			_dirty[neighbor] = true
		# Symmetrically, this payload may predate the neighbor's data.
		if not node.consulted_dirs.has(direction):
			_dirty[coord] = true


func _apply_remesh(coord: Vector3i, payload: Dictionary) -> void:
	var node: ChunkNode = _nodes[coord]
	node.consulted_dirs = payload["dirs"]
	node.apply_mesh_arrays(payload["arrays"], payload["soup"])
	# A neighbor may have landed while this payload was in flight; if so the
	# mesh just applied predates it and one more re-mesh is needed.
	for direction: Vector3i in _face_directions():
		if _nodes.has(coord + direction) and not node.consulted_dirs.has(direction):
			_dirty[coord] = true


func _unload(coord: Vector3i) -> void:
	var node: ChunkNode = _nodes.get(coord)
	if node != null:
		remove_child(node)
		node.queue_free()
	_nodes.erase(coord)
	_generation_mutex.lock()
	_generated.erase(coord)
	_payloads.erase(coord)
	_generation_mutex.unlock()
	_dirty.erase(coord)

	# Neighbors that culled against this chunk lose their occluder and must
	# re-expose the shared wall.
	_mark_consulting_neighbors_dirty(coord)


## Voxel data (or payloads) kept for chunks that are neither loaded nor still
## wanted would accumulate forever as the player roams. Dropping the data also
## invalidates any loaded neighbor that culled a border against it — without
## the re-mesh, that neighbor keeps a missing wall and the terrain shows a
## hole.
func _prune_stale_data(desired_set: Dictionary) -> void:
	var stale: Array[Vector3i] = []
	_generation_mutex.lock()
	for coord: Vector3i in _generated.keys():
		if not desired_set.has(coord) and not _nodes.has(coord):
			stale.append(coord)
	for coord: Vector3i in stale:
		_generated.erase(coord)
		_payloads.erase(coord)
	_generation_mutex.unlock()
	for coord: Vector3i in stale:
		_mark_consulting_neighbors_dirty(coord)


## Discard the payload and data of a chunk that was dropped while its worker
## task was in flight.
func _discard_stale(coord: Vector3i) -> void:
	_generation_mutex.lock()
	_payloads.erase(coord)
	if not _pending_generation.has(coord):
		_generated.erase(coord)
	_generation_mutex.unlock()
	_mark_consulting_neighbors_dirty(coord)


## Mark loaded neighbors dirty if their current mesh consulted `coord`'s data
## (which is going or gone).
func _mark_consulting_neighbors_dirty(coord: Vector3i) -> void:
	for direction: Vector3i in _face_directions():
		var neighbor: Vector3i = coord + direction
		var node: ChunkNode = _nodes.get(neighbor)
		if node != null and node.consulted_dirs.has(-direction):
			_dirty[neighbor] = true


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


## Neighbor voxel data by direction, for border face culling. Directions with
## no generated neighbor are simply absent — the mesher reads that as air.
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

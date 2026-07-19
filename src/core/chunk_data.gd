class_name ChunkData
extends RefCounted

## Fixed-size CHUNK_SIZE^3 voxel storage, one byte per voxel. Pure — no Node,
## no scene tree.
##
## Out-of-bounds access is deliberately forgiving rather than an error: the
## mesher probes one voxel past each face to decide whether to emit it, so
## reads outside the chunk return AIR and writes outside are dropped.

const SIZE := WorldCoords.CHUNK_SIZE
const VOLUME := SIZE * SIZE * SIZE

var _voxels: PackedByteArray


func _init() -> void:
	# Allocated per instance — a buffer initialized at declaration would be
	# shared across ChunkData instances.
	_voxels = PackedByteArray()
	_voxels.resize(VOLUME)
	# resize() zero-fills, and AIR == 0, so the chunk starts empty.


## Block id at a local position, or AIR if outside the chunk.
func get_block(local_pos: Vector3i) -> int:
	if not WorldCoords.is_in_bounds(local_pos):
		return VoxelTypes.AIR
	return _voxels[WorldCoords.local_to_index(local_pos)]


## Write a block id at a local position. Out-of-bounds writes are ignored.
func set_block(local_pos: Vector3i, id: int) -> void:
	if not WorldCoords.is_in_bounds(local_pos):
		return
	_voxels[WorldCoords.local_to_index(local_pos)] = id


## True if the block at local_pos generates geometry/collision. Positions
## outside the chunk are not solid.
func is_solid(local_pos: Vector3i) -> bool:
	return VoxelTypes.is_solid(get_block(local_pos))


## Set every voxel in the chunk to a single block id.
func fill(id: int) -> void:
	_voxels.fill(id)


## True if the chunk contains at least one solid block. Used to skip meshing
## and collision for empty (or water-only) chunks.
func is_any_solid() -> bool:
	for i in range(VOLUME):
		if VoxelTypes.is_solid(_voxels[i]):
			return true
	return false

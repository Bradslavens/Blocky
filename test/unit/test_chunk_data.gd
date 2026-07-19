extends GutTest

# M2 — chunk_data.gd: fixed-size 16^3 voxel storage on a PackedByteArray.

var chunk: ChunkData


func before_each():
	chunk = ChunkData.new()


func test_new_chunk_is_all_air():
	for i in range(ChunkData.VOLUME):
		var p := WorldCoords.index_to_local(i)
		assert_eq(chunk.get_block(p), VoxelTypes.AIR,
			"Fresh chunk must be air at %s" % p)


func test_volume_matches_chunk_size_cubed():
	assert_eq(ChunkData.VOLUME, 16 * 16 * 16, "Volume must be CHUNK_SIZE^3")


func test_set_get_roundtrip():
	chunk.set_block(Vector3i(3, 7, 11), VoxelTypes.STONE)
	assert_eq(chunk.get_block(Vector3i(3, 7, 11)), VoxelTypes.STONE)


func test_set_block_does_not_disturb_neighbors():
	chunk.set_block(Vector3i(5, 5, 5), VoxelTypes.GRASS)
	assert_eq(chunk.get_block(Vector3i(4, 5, 5)), VoxelTypes.AIR)
	assert_eq(chunk.get_block(Vector3i(6, 5, 5)), VoxelTypes.AIR)
	assert_eq(chunk.get_block(Vector3i(5, 4, 5)), VoxelTypes.AIR)
	assert_eq(chunk.get_block(Vector3i(5, 6, 5)), VoxelTypes.AIR)
	assert_eq(chunk.get_block(Vector3i(5, 5, 4)), VoxelTypes.AIR)
	assert_eq(chunk.get_block(Vector3i(5, 5, 6)), VoxelTypes.AIR)


func test_set_block_overwrites():
	var p := Vector3i(1, 2, 3)
	chunk.set_block(p, VoxelTypes.DIRT)
	chunk.set_block(p, VoxelTypes.SAND)
	assert_eq(chunk.get_block(p), VoxelTypes.SAND)


func test_all_corners_are_addressable():
	# Every corner of the cube must round-trip independently — catches
	# index-flattening errors that alias one corner onto another.
	var corners := [
		Vector3i(0, 0, 0), Vector3i(15, 0, 0), Vector3i(0, 15, 0),
		Vector3i(0, 0, 15), Vector3i(15, 15, 0), Vector3i(15, 0, 15),
		Vector3i(0, 15, 15), Vector3i(15, 15, 15),
	]
	for i in range(corners.size()):
		chunk.set_block(corners[i], i + 1)
	for i in range(corners.size()):
		assert_eq(chunk.get_block(corners[i]), i + 1,
			"Corner %s aliased" % corners[i])


func test_get_out_of_bounds_returns_air():
	# Out-of-bounds reads must be safe: the mesher probes neighbors this way.
	for p in [Vector3i(-1, 0, 0), Vector3i(16, 0, 0), Vector3i(0, -1, 0),
			Vector3i(0, 16, 0), Vector3i(0, 0, -1), Vector3i(0, 0, 16)]:
		assert_eq(chunk.get_block(p), VoxelTypes.AIR,
			"Out-of-bounds read at %s must return AIR" % p)


func test_set_out_of_bounds_is_ignored():
	chunk.set_block(Vector3i(-1, 0, 0), VoxelTypes.STONE)
	chunk.set_block(Vector3i(16, 0, 0), VoxelTypes.STONE)
	# Nothing should have been written anywhere in the chunk.
	assert_false(chunk.is_any_solid(), "Out-of-bounds writes must be dropped")


func test_fill_sets_every_voxel():
	chunk.fill(VoxelTypes.STONE)
	for i in range(ChunkData.VOLUME):
		assert_eq(chunk.get_block(WorldCoords.index_to_local(i)), VoxelTypes.STONE)


func test_fill_air_clears_chunk():
	chunk.fill(VoxelTypes.STONE)
	chunk.fill(VoxelTypes.AIR)
	assert_false(chunk.is_any_solid(), "Filling with AIR must clear the chunk")


func test_is_solid_delegates_to_voxel_types():
	chunk.set_block(Vector3i(2, 2, 2), VoxelTypes.STONE)
	chunk.set_block(Vector3i(3, 3, 3), VoxelTypes.WATER)
	assert_true(chunk.is_solid(Vector3i(2, 2, 2)), "STONE is solid")
	assert_false(chunk.is_solid(Vector3i(3, 3, 3)), "WATER is not solid")
	assert_false(chunk.is_solid(Vector3i(4, 4, 4)), "AIR is not solid")


func test_is_solid_out_of_bounds_is_false():
	chunk.fill(VoxelTypes.STONE)
	assert_false(chunk.is_solid(Vector3i(-1, 0, 0)), "Outside the chunk is not solid")
	assert_false(chunk.is_solid(Vector3i(16, 0, 0)), "Outside the chunk is not solid")


func test_is_any_solid_false_on_empty_chunk():
	assert_false(chunk.is_any_solid(), "Empty chunk has no solids")


func test_is_any_solid_true_after_one_block():
	chunk.set_block(Vector3i(9, 9, 9), VoxelTypes.DIRT)
	assert_true(chunk.is_any_solid(), "One solid block makes the chunk non-empty")


func test_is_any_solid_false_for_water_only_chunk():
	# A water-only chunk generates no collision geometry.
	chunk.fill(VoxelTypes.WATER)
	assert_false(chunk.is_any_solid(), "Water alone is not solid")


func test_two_chunks_do_not_share_storage():
	# A PackedByteArray assigned at declaration could be shared between
	# instances; each ChunkData must own its buffer.
	var other := ChunkData.new()
	chunk.set_block(Vector3i(0, 0, 0), VoxelTypes.STONE)
	assert_eq(other.get_block(Vector3i(0, 0, 0)), VoxelTypes.AIR,
		"Chunks must not share their backing buffer")

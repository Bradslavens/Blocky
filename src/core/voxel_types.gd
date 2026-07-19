class_name VoxelTypes
extends RefCounted

## Block id table and per-block properties. Pure — no Node, no scene tree.
##
## Ids are stored one-byte-per-voxel in ChunkData's PackedByteArray, so they
## must stay in [0, 255]. AIR is deliberately 0 so a zero-filled buffer is an
## empty chunk with no extra initialization.

const AIR := 0
const GRASS := 1
const DIRT := 2
const STONE := 3
const SAND := 4
const WATER := 5
const WOOD := 6
const LEAVES := 7

const ALL_IDS: Array[int] = [AIR, GRASS, DIRT, STONE, SAND, WATER, WOOD, LEAVES]

## Blocks that generate geometry and collision. WATER is excluded: it renders
## but is walk-through, so the mesher and collider must skip it.
const _SOLID_IDS := {
	GRASS: true,
	DIRT: true,
	STONE: true,
	SAND: true,
	WOOD: true,
	LEAVES: true,
}

## Vertex colors baked into the mesh by chunk_mesher (culled meshing, no
## textures in MVP). Must stay visually distinct so biomes read clearly.
const _COLORS := {
	AIR: Color(0, 0, 0, 0),
	GRASS: Color(0.35, 0.62, 0.24, 1.0),
	DIRT: Color(0.45, 0.32, 0.20, 1.0),
	STONE: Color(0.50, 0.50, 0.53, 1.0),
	SAND: Color(0.85, 0.78, 0.55, 1.0),
	WATER: Color(0.20, 0.40, 0.75, 0.75),
	WOOD: Color(0.30, 0.21, 0.13, 1.0),
	LEAVES: Color(0.18, 0.44, 0.18, 1.0),
}

## Returned for ids outside the table, so bad data renders as an obvious
## magenta rather than crashing the mesher.
const _FALLBACK_COLOR := Color(1.0, 0.0, 1.0, 1.0)


## True if the block generates geometry and collision. Unknown ids are treated
## as not solid.
static func is_solid(id: int) -> bool:
	return _SOLID_IDS.has(id)


## Vertex color for a block id. Unknown ids return a magenta fallback.
static func color(id: int) -> Color:
	return _COLORS.get(id, _FALLBACK_COLOR)

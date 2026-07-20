class_name EnemyHealthBar
extends Node3D

## A small billboard health bar that floats over a damaged enemy. Built from two
## camera-facing quads — a dark backing and a colored fill — with the fill
## left-anchored so it drains rightward as HP drops.
##
## Hidden at full health: an untouched enemy shows no bar, so the HUD stays
## quiet until combat actually starts. Added as a child of the enemy node, so it
## tracks the body and frees with it automatically.

const WIDTH := 1.0
const HEIGHT := 0.14
## Sits above the tallest enemy part; enemies are ~1 m, origin at the feet.
const Y_OFFSET := 1.5

## Below this fraction the bar shows; at or above it the enemy reads as full.
const FULL_THRESHOLD := 0.999

var _fill: MeshInstance3D = null
var _ratio := 1.0


func _init() -> void:
	# Built here (not only _ready) so it is usable the moment it is constructed,
	# matching the rest of the engine layer (CameraRig does the same).
	_build()


func _build() -> void:
	if _fill != null:
		return
	position.y = Y_OFFSET
	# Backing first so the fill draws over it.
	add_child(_make_quad(Color(0.05, 0.05, 0.05, 0.7)))
	_fill = _make_quad(Color(0.30, 0.82, 0.35, 0.95))
	# Nudge the fill toward the camera so it never z-fights the backing.
	_fill.position.z = 0.002
	add_child(_fill)
	set_ratio(1.0)


## A left-anchored, camera-facing quad. center_offset puts the mesh's left edge
## at the node origin, so scaling x shrinks it from the right while the left
## edge stays put — the node itself sits at the bar's left edge.
func _make_quad(color: Color) -> MeshInstance3D:
	var mesh := QuadMesh.new()
	mesh.size = Vector2(WIDTH, HEIGHT)
	mesh.center_offset = Vector3(WIDTH * 0.5, 0.0, 0.0)

	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# Always readable — a bar hidden behind the enemy's own body is useless.
	material.no_depth_test = true
	mesh.material = material

	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	# Left edge of the bar, so both quads share an origin and drain together.
	instance.position.x = -WIDTH * 0.5
	return instance


## Set the fill to a 0..1 fraction of full health. Hides the whole bar at full.
func set_ratio(ratio: float) -> void:
	_ratio = clampf(ratio, 0.0, 1.0)
	visible = _ratio < FULL_THRESHOLD
	if _fill != null:
		# Never fully zero: a zero scale collapses the mesh and can warn.
		_fill.scale.x = maxf(_ratio, 0.0001)


func ratio() -> float:
	return _ratio

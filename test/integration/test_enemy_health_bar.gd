extends GutTest

# M18 — the billboard health bar that floats over a damaged enemy. Hidden at
# full health; drains as HP drops.

const EPS := 0.0001


func _bar() -> EnemyHealthBar:
	var b := EnemyHealthBar.new()
	add_child_autofree(b)
	return b


func test_is_a_node3d():
	assert_is(_bar(), Node3D, "The bar lives in 3D space above the enemy")


func test_builds_backing_and_fill_quads():
	var b := _bar()
	var quads := 0
	for child in b.get_children():
		if child is MeshInstance3D and child.mesh is QuadMesh:
			quads += 1
	assert_eq(quads, 2, "Expected a backing quad and a fill quad")


func test_sits_above_the_enemy_origin():
	assert_gt(_bar().position.y, 0.0, "The bar must float above the enemy's feet")


func test_hidden_at_full_health():
	var b := _bar()
	b.set_ratio(1.0)
	assert_false(b.visible, "A full-health enemy shows no bar")


func test_visible_once_damaged():
	var b := _bar()
	b.set_ratio(0.5)
	assert_true(b.visible, "A damaged enemy's bar must show")


func test_fill_scales_with_the_ratio():
	var b := _bar()
	b.set_ratio(0.25)
	var fill := _fill_of(b)
	assert_almost_eq(fill.scale.x, 0.25, EPS, "The fill width must track the health fraction")


func test_ratio_is_clamped():
	var b := _bar()
	b.set_ratio(-3.0)
	assert_eq(b.ratio(), 0.0, "A ratio below zero clamps to empty")
	b.set_ratio(5.0)
	assert_eq(b.ratio(), 1.0, "A ratio above one clamps to full")


func test_uses_billboard_unshaded_material():
	# So the bar always faces the camera and isn't darkened by world lighting.
	var fill := _fill_of(_bar())
	var mat: StandardMaterial3D = fill.mesh.material
	assert_eq(mat.billboard_mode, BaseMaterial3D.BILLBOARD_ENABLED, "Bar must face the camera")
	assert_eq(mat.shading_mode, BaseMaterial3D.SHADING_MODE_UNSHADED, "Bar must ignore lighting")


func _fill_of(b: EnemyHealthBar) -> MeshInstance3D:
	# The fill is the second quad added (drawn over the backing).
	var quads: Array = []
	for child in b.get_children():
		if child is MeshInstance3D:
			quads.append(child)
	return quads[1]

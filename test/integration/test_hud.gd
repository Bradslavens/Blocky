extends GutTest

# M18 — the combat HUD. Player health bar driven by PlayerCombat.health_changed;
# floating enemy bars attached when the manager announces a spawn.

const EPS := 0.0001


func _player_combat() -> PlayerCombat:
	var player := CharacterBody3D.new()
	player.add_child(CollisionShape3D.new())
	add_child_autofree(player)
	var combat := PlayerCombat.new()
	combat.player = player
	player.add_child(combat)
	return combat


func _hud(combat: PlayerCombat = null, manager: EnemyManager = null) -> Hud:
	var h := Hud.new()
	h.player_combat = combat
	h.enemy_manager = manager
	add_child_autofree(h)
	return h


func test_is_a_canvas_layer():
	assert_is(_hud(), CanvasLayer, "The HUD draws in screen space")


func test_builds_a_player_health_bar():
	var found := false
	for child in _hud().get_children():
		if child is ColorRect:
			found = true
	assert_true(found, "Expected a health bar drawn from ColorRects")


func test_full_health_reads_full():
	var h := _hud(_player_combat())
	assert_almost_eq(h.player_health_ratio(), 1.0, EPS, "A fresh player's bar is full")


func test_bar_tracks_health_changes():
	var combat := _player_combat()
	var h := _hud(combat)
	combat.stats.hp = combat.stats.max_hp / 4
	combat.health_changed.emit(combat.stats.hp, combat.stats.max_hp)
	assert_almost_eq(h.player_health_ratio(), 0.25, EPS,
		"The bar must follow the player's announced health")


func test_bar_updates_when_the_player_is_hit():
	# End to end: a real hit flows through to the HUD.
	var combat := _player_combat()
	var h := _hud(combat)
	var enemy := _enemy_at(Vector3(0, 0, -2))
	combat.receive_attack(enemy)
	assert_lt(h.player_health_ratio(), 1.0, "Taking damage must lower the HUD bar")


func test_ratio_never_goes_negative():
	var combat := _player_combat()
	var h := _hud(combat)
	combat.health_changed.emit(0, combat.stats.max_hp)
	assert_almost_eq(h.player_health_ratio(), 0.0, EPS, "An empty bar reads zero, not negative")


func test_new_enemy_gets_a_health_bar():
	var manager := _manager()
	var h := _hud(null, manager)
	var enemy := _enemy_at(Vector3(0, 0, 0))
	manager.enemy_spawned.emit(enemy)
	var has_bar := false
	for child in enemy.get_children():
		if child is EnemyHealthBar:
			has_bar = true
	assert_true(has_bar, "Each spawned enemy must get a floating health bar")


func test_enemy_bar_updates_on_damage():
	var manager := _manager()
	var h := _hud(null, manager)
	var enemy := _enemy_at(Vector3(0, 0, 0))
	manager.enemy_spawned.emit(enemy)
	enemy.take_damage(enemy.stats.max_hp / 2)
	var bar := _bar_of(enemy)
	assert_true(bar.visible, "A damaged enemy's bar must appear")
	assert_lt(bar.ratio(), 1.0, "The enemy bar must reflect the damage")


# --- helpers ---

func _manager() -> EnemyManager:
	var m := EnemyManager.new()
	add_child_autofree(m)
	return m


func _enemy_at(pos: Vector3) -> EnemyNode:
	var e := EnemyNode.new()
	e.configure(EnemySpawning.ENEMY_SLIME, 1, pos)
	add_child_autofree(e)
	e.global_position = pos
	return e


func _bar_of(enemy: EnemyNode) -> EnemyHealthBar:
	for child in enemy.get_children():
		if child is EnemyHealthBar:
			return child
	return null

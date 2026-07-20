class_name Hud
extends CanvasLayer

## The combat HUD: a player health bar in the corner, plus a floating health bar
## over each enemy once it takes damage. Both are driven by signals — the HUD
## holds no combat state, it just reflects what PlayerCombat and the enemies
## announce, so it can't drift out of sync with the real values.

const BAR_WIDTH := 260.0
const BAR_HEIGHT := 22.0
const MARGIN := 18.0
const BORDER := 2.0

## Player combat to read health from. Assigned by Main.
@export var player_combat: PlayerCombat = null
## Enemy manager to hear about new enemies from. Assigned by Main.
@export var enemy_manager: EnemyManager = null

var _fill: ColorRect = null
var _ratio := 1.0


func _ready() -> void:
	_build_player_bar()
	if player_combat != null:
		player_combat.health_changed.connect(set_player_health)
		set_player_health(player_combat.stats.hp, player_combat.stats.max_hp)
	if enemy_manager != null:
		enemy_manager.enemy_spawned.connect(_on_enemy_spawned)


func _build_player_bar() -> void:
	var backing := ColorRect.new()
	backing.color = Color(0.05, 0.05, 0.05, 0.6)
	backing.position = Vector2(MARGIN, MARGIN)
	backing.size = Vector2(BAR_WIDTH, BAR_HEIGHT)
	add_child(backing)

	_fill = ColorRect.new()
	_fill.color = Color(0.85, 0.25, 0.22)
	_fill.position = Vector2(MARGIN + BORDER, MARGIN + BORDER)
	_fill.size = Vector2(BAR_WIDTH - BORDER * 2.0, BAR_HEIGHT - BORDER * 2.0)
	add_child(_fill)


## Update the player bar to hp/max_hp. Connected to PlayerCombat.health_changed.
func set_player_health(hp: int, max_hp: int) -> void:
	_ratio = clampf(float(hp) / float(max_hp), 0.0, 1.0) if max_hp > 0 else 0.0
	if _fill != null:
		_fill.size.x = (BAR_WIDTH - BORDER * 2.0) * _ratio


func player_health_ratio() -> float:
	return _ratio


# Give each new enemy a floating health bar and keep it in sync with the
# enemy's damage. The bar is a child of the enemy, so it frees with it.
func _on_enemy_spawned(enemy: EnemyNode) -> void:
	var bar := EnemyHealthBar.new()
	enemy.add_child(bar)
	enemy.damaged.connect(func(hurt: EnemyNode, _amount: int, hp: int) -> void:
		bar.set_ratio(float(hp) / float(hurt.stats.max_hp))
	)

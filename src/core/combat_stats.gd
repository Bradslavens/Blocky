class_name CombatStats
extends RefCounted

## The health/damage model shared by the player and enemies. Pure: the owner
## drives the i-frame window with an explicit tick(delta), and take_damage
## returns what happened instead of emitting signals, so the engine-layer
## nodes decide how to react (flash, die, knock back) and the logic stays
## testable headless.

enum Hit {
	DAMAGED,  ## The hit landed and reduced HP.
	BLOCKED,  ## Rejected: i-frames were open, the target was already dead,
	          ## or the amount was not positive.
	DIED,     ## The hit landed and was lethal.
}

var max_hp: int
var hp: int

## Seconds of invulnerability granted by each landed hit. Zero disables
## i-frames entirely (enemies want that; the player doesn't).
var iframe_duration: float

var _iframe_timer := 0.0


func _init(p_max_hp: int, p_iframe_duration := 0.0) -> void:
	max_hp = p_max_hp
	hp = p_max_hp
	iframe_duration = p_iframe_duration


## Advance the i-frame window. Call once per frame with the frame's delta.
func tick(delta: float) -> void:
	_iframe_timer = maxf(_iframe_timer - delta, 0.0)


func take_damage(amount: int) -> Hit:
	if amount <= 0 or is_dead() or is_invulnerable():
		return Hit.BLOCKED
	hp = maxi(hp - amount, 0)
	_iframe_timer = iframe_duration
	return Hit.DIED if hp == 0 else Hit.DAMAGED


func heal(amount: int) -> void:
	# Death is latched: reviving is a respawn concern, not a healing one.
	if amount <= 0 or is_dead():
		return
	hp = mini(hp + amount, max_hp)


func is_dead() -> bool:
	return hp == 0


func is_invulnerable() -> bool:
	return _iframe_timer > 0.0

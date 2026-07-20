class_name AttackResolver
extends RefCounted

## Melee hit resolution: which targets a swing connects with, which way a hit
## knocks them, and whether the attacker may swing yet. The hit test and
## knockback are static and stateless; an instance only carries the swing
## cooldown, ticked by its owner like CombatStats' i-frame window.
##
## Everything works on the horizontal (XZ) plane: a pitched camera must not
## rotate the arc into the ground, and standing on a one-block bump must not
## make a swing whiff, so facing, distance, and knockback all ignore Y.

## Tolerance for the arc comparison so a target at exactly the half-angle
## counts as hit despite float error in acos.
const ARC_EPSILON := 0.0001

## Below this squared distance the attacker and target overlap: there is no
## meaningful direction, but something inside you is definitely in range.
const OVERLAP_EPSILON_SQ := 0.000001

var cooldown: float
var _timer := 0.0


func _init(p_cooldown := 0.0) -> void:
	cooldown = p_cooldown


## Advance the swing cooldown. Call once per frame with the frame's delta.
func tick(delta: float) -> void:
	_timer = maxf(_timer - delta, 0.0)


func is_ready() -> bool:
	return _timer <= 0.0


## Consume a swing if the cooldown allows it, starting the next cooldown.
func try_attack() -> bool:
	if not is_ready():
		return false
	_timer = cooldown
	return true


## Indices into target_positions that a swing from attacker_pos toward facing
## connects with: horizontal distance within attack_range (inclusive) and
## horizontal angle off facing within arc_half_angle (inclusive).
static func targets_hit(
	attacker_pos: Vector3,
	facing: Vector3,
	attack_range: float,
	arc_half_angle: float,
	target_positions: Array[Vector3],
) -> PackedInt32Array:
	var hit := PackedInt32Array()
	var flat_facing := Vector3(facing.x, 0.0, facing.z)
	var facing_valid := flat_facing.length_squared() > OVERLAP_EPSILON_SQ
	if facing_valid:
		flat_facing = flat_facing.normalized()

	for i in target_positions.size():
		var to_target := target_positions[i] - attacker_pos
		to_target.y = 0.0
		var dist := to_target.length()
		if dist > attack_range:
			continue
		# Overlapping target: no direction to test an angle against, but it
		# is unambiguously in melee range.
		if dist * dist <= OVERLAP_EPSILON_SQ:
			hit.append(i)
			continue
		# A facing with no horizontal component (straight up/down) gives the
		# arc no heading; only the overlap case above can hit.
		if not facing_valid:
			continue
		if flat_facing.angle_to(to_target / dist) <= arc_half_angle + ARC_EPSILON:
			hit.append(i)
	return hit


## Horizontal unit vector pushing target away from attacker. When the two
## overlap there is no away-direction, so the (flattened) fallback is used —
## callers pass something sensible like the attacker's facing.
static func knockback_direction(
	attacker_pos: Vector3,
	target_pos: Vector3,
	fallback := Vector3.FORWARD,
) -> Vector3:
	var away := target_pos - attacker_pos
	away.y = 0.0
	if away.length_squared() <= OVERLAP_EPSILON_SQ:
		away = Vector3(fallback.x, 0.0, fallback.z)
	if away.length_squared() <= OVERLAP_EPSILON_SQ:
		away = Vector3.FORWARD
	return away.normalized()

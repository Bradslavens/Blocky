class_name PlayerCombat
extends Node

## The engine wiring for player combat. Thin, like PlayerController: the hit
## math lives in AttackResolver and the health model in CombatStats (both pure,
## both tested headless); this node only reads input, gathers the enemies
## group, and applies the results to real nodes.
##
## It is a sibling component of the player body rather than logic baked into
## PlayerController, so the controller stays a pure movement node and combat
## can be tested without a camera or a physics floor.
##
## KNOCKBACK TO THE PLAYER is a one-shot impulse added straight to the body's
## velocity. The existing PlayerMovement smoothing (move_toward toward the
## input target) then decays it over the next frames, so the shove flows
## through the same movement code the player fights against — no separate
## knockback state to tick, and a player mashing toward the enemy recovers
## faster than one standing still, which reads correctly.

## Player health. Far above enemy HP: the player should survive several hits
## and the numbers exist mostly to give death/respawn something to hang on.
const MAX_HP := 100
## Invulnerability after a hit — the affordance enemies deliberately lack, so a
## crowd can't stunlock the player to death in a single frame.
const IFRAME_DURATION := 0.8

## Swing shape. A wide-ish arc and a reach a bit past the player's own size, so
## melee feels forgiving without auto-hitting things clearly to the side.
const ATTACK_DAMAGE := 10
const ATTACK_RANGE := 3.0
const ATTACK_ARC_HALF_ANGLE := PI / 3.0  # 60 degrees to each side
const ATTACK_COOLDOWN := 0.45

## Speed of the impulse an enemy hit imparts to the player. Tuned against
## PlayerMovement.DECELERATION so the shove is a readable stumble, not a launch.
const PLAYER_KNOCKBACK_SPEED := 7.0

## i-frame flash: one full on/off blink every FLASH_PERIOD seconds while
## invulnerable. Short enough to read as a rapid flicker.
const FLASH_PERIOD := 0.14

## The body this combat belongs to. Its velocity receives knockback and its
## position is reset on respawn. Assigned by Main; unset is safe (no-op).
@export var player: CharacterBody3D = null
## The mesh that blinks during i-frames. Assigned by Main.
@export var body_mesh: MeshInstance3D = null
## What the swing aims along — the camera rig, so you hit where you look. Falls
## back to the player's own basis, then world forward, if unset.
@export var aim_pivot: Node3D = null
## Where death returns the player. Assigned by Main from its spawn column.
@export var spawn_point: Vector3 = Vector3.ZERO

## HP changed (damage or respawn) — M18's HUD listens.
signal health_changed(hp: int, max_hp: int)
## The player's HP hit zero. Emitted just before the respawn that follows.
signal died()
## The player has been returned to the spawn point at full health.
signal respawned()

var stats: CombatStats = null
var resolver: AttackResolver = null

var _flash_accum := 0.0


func _init() -> void:
	stats = CombatStats.new(MAX_HP, IFRAME_DURATION)
	resolver = AttackResolver.new(ATTACK_COOLDOWN)


func _physics_process(delta: float) -> void:
	# Main may add this node a frame before it wires the references.
	if player == null:
		return

	stats.tick(delta)
	resolver.tick(delta)

	if Input.is_action_just_pressed("attack"):
		try_swing()

	_update_flash(delta)


## The horizontal direction a swing travels along: where the camera looks,
## flattened. Falls back sensibly so combat works without a rig (tests).
func facing() -> Vector3:
	var source: Node3D = aim_pivot if aim_pivot != null else player
	if source == null:
		return Vector3.FORWARD
	var forward := -source.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.000001:
		return Vector3.FORWARD
	return forward.normalized()


## Swing if the cooldown allows. Returns the indices (into the enemies group at
## call time) that were hit — empty if the swing was on cooldown or whiffed.
## A whiff still consumes the cooldown: swinging at air is a real commitment.
func try_swing() -> PackedInt32Array:
	if not resolver.try_attack():
		return PackedInt32Array()
	if player == null:
		return PackedInt32Array()

	var enemies := get_tree().get_nodes_in_group(EnemyNode.GROUP)
	var positions: Array[Vector3] = []
	for enemy: Node3D in enemies:
		positions.append(enemy.global_position)

	var origin := player.global_position
	var aim := facing()
	var hits := AttackResolver.targets_hit(
		origin, aim, ATTACK_RANGE, ATTACK_ARC_HALF_ANGLE, positions
	)
	for i in hits:
		var enemy: EnemyNode = enemies[i]
		enemy.take_damage(ATTACK_DAMAGE)
		enemy.apply_knockback(
			AttackResolver.knockback_direction(origin, enemy.global_position, aim)
		)
	return hits


## Take a hit from an enemy. Damage comes from the enemy's own profile, so a
## scorpion stings harder than a slime. Returns what CombatStats made of it.
func receive_attack(enemy: EnemyNode) -> CombatStats.Hit:
	var result := stats.take_damage(enemy.attack_damage)
	if result == CombatStats.Hit.BLOCKED:
		return result

	if player != null:
		var away := AttackResolver.knockback_direction(
			enemy.global_position, player.global_position, -facing()
		)
		player.velocity += away * PLAYER_KNOCKBACK_SPEED

	health_changed.emit(stats.hp, stats.max_hp)
	if result == CombatStats.Hit.DIED:
		_respawn()
	return result


func _respawn() -> void:
	died.emit()
	if player != null:
		player.global_position = spawn_point
		player.velocity = Vector3.ZERO
	# CombatStats latches death, so a fresh instance is the clean way back to
	# life — heal() deliberately refuses to revive the dead.
	stats = CombatStats.new(MAX_HP, IFRAME_DURATION)
	_flash_accum = 0.0
	if body_mesh != null:
		body_mesh.visible = true
	health_changed.emit(stats.hp, stats.max_hp)
	respawned.emit()


func _update_flash(delta: float) -> void:
	if body_mesh == null:
		return
	if stats.is_invulnerable():
		_flash_accum += delta
		body_mesh.visible = fmod(_flash_accum, FLASH_PERIOD) < FLASH_PERIOD * 0.5
	else:
		_flash_accum = 0.0
		body_mesh.visible = true

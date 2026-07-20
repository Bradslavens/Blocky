class_name EnemyNode
extends CharacterBody3D

## The engine half of an enemy: a CharacterBody3D that owns a CombatStats and
## an EnemyBrain and turns their output into motion. Deliberately thin, like
## PlayerController — the decisions live in src/core/ where they are tested
## headless; this node only reads positions, feeds them in, and applies the
## answer.
##
## Built from a few colored BoxMesh parts rather than voxels: an enemy is not
## terrain, so putting it through the chunk mesher would mean chunk rebuilds on
## every step. Boxes keep the look without touching the streaming path.
##
## The node origin is at the enemy's FEET, matching EnemySpawning's surface + 1
## positions, so the mesh and collider are lifted by half their height.

## Group M17 resolves melee swings against, and M18 counts population from.
const GROUP := "enemies"

## Emitted when a hit lands but is survived — M18's health bars listen.
signal damaged(enemy: EnemyNode, amount: int, hp: int)
## Emitted on the brain's attack pulse. M17 connects this to the player's
## damage path; the node itself has no idea what it is hitting.
signal attacked(enemy: EnemyNode)
## Emitted once, while the node is still valid, immediately before it frees
## itself, so listeners can read position/type off the corpse.
signal died(enemy: EnemyNode)

## Speed of the impulse a landed hit imparts, and how fast it bleeds off
## (m/s^2). The decay must outlast a frame or two, or knockback would be
## invisible; letting it run too long would make enemies feel like air hockey
## pucks.
const KNOCKBACK_SPEED := 9.0
const KNOCKBACK_DECAY := 22.0

## Where an unassigned enemy thinks the player is: far enough that the brain
## reads "nobody here" and wanders instead of chasing the world origin.
const NO_TARGET_DISTANCE := 1.0e6

## What the enemy chases. Assigned by M18's manager; unset is safe.
@export var target: Node3D = null

var enemy_type := EnemySpawning.ENEMY_SLIME
var stats: CombatStats = null
var brain: EnemyBrain = null
var speed := 0.0
var attack_damage := 0

## Current knockback impulse, horizontal, decaying toward zero. Read by tests
## and added on top of the brain's steering each frame.
var knockback := Vector3.ZERO

var collision_shape: CollisionShape3D = null

# Death is latched separately from stats.hp so the died signal and queue_free
# can't fire twice if something damages the corpse in the same frame.
var _death_announced := false


## Per-type tuning. A function rather than a const Dictionary so the values can
## reference other classes' constants and stay readable.
##
## COLORS CONTRAST WITH THE BIOME, they do not match it. Biome-matched colors
## were tried first and are camouflage: a green slime is invisible on grass and
## a sand-colored scorpion is invisible on sand. Teal and rust read clearly
## against both palettes while still looking like they belong in the world.
static func profile_for(type: int) -> Dictionary:
	if type == EnemySpawning.ENEMY_SCORPION:
		# Fast, fragile, hits hard, and notices you from further away.
		return {
			"max_hp": 14,
			"speed": 5.0,
			"damage": 8,
			"color": Color(0.55, 0.14, 0.12),
			"accent": Color(0.12, 0.05, 0.04),
			"size": Vector3(1.1, 0.6, 1.1),
			"aggro_radius": 10.0,
			"deaggro_radius": 15.0,
			"attack_pause": 0.7,
		}
	# Slime: the grassland default — slow, tanky, light hits.
	return {
		"max_hp": 20,
		"speed": 3.5,
		"damage": 5,
		"color": Color(0.16, 0.60, 0.62),
		"accent": Color(0.05, 0.16, 0.18),
		"size": Vector3(0.9, 0.9, 0.9),
		"aggro_radius": 8.0,
		"deaggro_radius": 12.0,
		"attack_pause": 0.9,
	}


## Build this enemy as `type`. Safe to call before the node enters the tree —
## the manager configures, then adds. `home` anchors the brain's wander.
func configure(type: int, rng_seed: int, home: Vector3) -> void:
	enemy_type = type
	var profile := profile_for(type)

	stats = CombatStats.new(profile["max_hp"])  # no i-frames: see test
	speed = profile["speed"]
	attack_damage = profile["damage"]

	brain = EnemyBrain.new(rng_seed, home)
	brain.aggro_radius = profile["aggro_radius"]
	brain.deaggro_radius = profile["deaggro_radius"]
	brain.attack_pause = profile["attack_pause"]

	# Collision layers (1 = terrain, 2 = player, 3 = enemies). Enemies mask only
	# terrain, so they stand and walk on the ground but pass through the player
	# and one another: combat is resolved by the attack system, not physics
	# shoving, so a swarm can never pin the player in place.
	collision_layer = 4   # layer 3
	collision_mask = 1    # terrain only

	_build_body(profile)


func _ready() -> void:
	add_to_group(GROUP)
	# Standalone use (and tests that skip configure) still get a valid enemy.
	if stats == null:
		configure(enemy_type, 0, global_position)


func _build_body(profile: Dictionary) -> void:
	for child in get_children():
		if child is MeshInstance3D or child is CollisionShape3D:
			child.queue_free()

	var size: Vector3 = profile["size"]
	# Lift by half the height so the origin sits at the feet.
	var center := Vector3(0.0, size.y * 0.5, 0.0)

	_add_box(size, center, profile["color"])
	# Two small eyes on the -Z face (Godot's forward), so the thing reads as
	# having a front even though the brain steers it by vector.
	var eye := Vector3.ONE * (size.y * 0.18)
	var eye_y := center.y + size.y * 0.15
	var eye_x := size.x * 0.22
	var eye_z := -(size.z * 0.5 + eye.z * 0.4)
	_add_box(eye, Vector3(-eye_x, eye_y, eye_z), profile["accent"])
	_add_box(eye, Vector3(eye_x, eye_y, eye_z), profile["accent"])

	collision_shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	collision_shape.shape = box
	collision_shape.position = center
	add_child(collision_shape)


func _add_box(size: Vector3, at: Vector3, color: Color) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	mesh.material = material
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = at
	add_child(instance)


func _physics_process(delta: float) -> void:
	if stats == null or brain == null:
		return

	stats.tick(delta)

	var player_pos := (
		target.global_position if target != null
		else global_position + Vector3(NO_TARGET_DISTANCE, 0.0, 0.0)
	)
	brain.tick(global_position, player_pos, stats.is_dead(), delta)

	if brain.wants_attack:
		attacked.emit(self)

	knockback = knockback.move_toward(Vector3.ZERO, KNOCKBACK_DECAY * delta)
	# Knockback is added to (not blended with) the brain's steering so a fresh
	# impulse always wins, then hands control back as it decays.
	var horizontal := brain.move_direction * speed + knockback
	velocity.x = horizontal.x
	velocity.z = horizontal.z
	velocity = PlayerMovement.apply_gravity(velocity, delta, is_on_floor())

	move_and_slide()


## Apply damage from a swing. Returns what CombatStats made of it so the
## attacker can react (hit spark, kill credit).
func take_damage(amount: int) -> CombatStats.Hit:
	if stats == null:
		return CombatStats.Hit.BLOCKED

	var result := stats.take_damage(amount)
	if result == CombatStats.Hit.DAMAGED:
		damaged.emit(self, amount, stats.hp)
	elif result == CombatStats.Hit.DIED:
		_die()
	return result


## Push this enemy along a horizontal direction. Overwrites any impulse still
## running rather than accumulating, so a flurry of hits can't fling anything
## across the map.
func apply_knockback(direction: Vector3) -> void:
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length_squared() <= 0.000001:
		return
	knockback = flat.normalized() * KNOCKBACK_SPEED


func _die() -> void:
	if _death_announced:
		return
	_death_announced = true
	# Latch the brain so a physics step already in flight can't steer a corpse.
	if brain != null:
		brain.state = EnemyBrain.State.DEAD
		brain.move_direction = Vector3.ZERO
	velocity = Vector3.ZERO
	knockback = Vector3.ZERO
	died.emit(self)
	queue_free()

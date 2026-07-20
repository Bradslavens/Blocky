class_name EnemyManager
extends Node3D

## Owns the live enemy population, applying EnemySpawning's pure spawn/despawn
## decisions (M15) as chunks stream. Mirrors ChunkManager's split: no policy
## here — where and what to spawn is decided by EnemySpawning; this node only
## instantiates, wires, and frees the bodies.
##
## SPAWNING IS BUDGETED, like chunk assembly, for the same reason: instancing an
## EnemyNode (meshes + collider + brain) is the frame cost, so at most
## `spawn_budget_per_frame` are created per frame. The set of *what* to spawn is
## recomputed only every `reevaluate_interval` seconds, not every frame — the
## RNG-per-column scan is cheap but pointless to run 60x a second.
##
## The population cap is never exceeded: reevaluate() asks EnemySpawning for at
## most (cap - alive) requests and replaces the queue, so alive + queued can
## never climb past the cap even mid-drain.

## Seeds the per-enemy wander RNG deterministically from its spawn point, so a
## given world lays out identical enemy behaviour. Arbitrary odd salt.
const _WANDER_SALT := 0x51ED2C3

@export var world_seed: int = 0
@export var population_cap: int = EnemySpawning.DEFAULT_POPULATION_CAP
## Enemies instanced per frame. One is plenty: the world fills in over a couple
## of seconds and no single frame pays for a crowd.
@export var spawn_budget_per_frame: int = 1
@export var reevaluate_interval: float = 0.5

## What enemies chase and measure spawn/despawn distance from. Assigned by Main.
@export var player: Node3D = null
## Anything exposing loaded_chunk_coords() — the ChunkManager in the game, a
## double in tests. Typed as Node so a test stub is accepted.
@export var chunk_manager: Node = null
## Enemy attacks are routed here. Assigned by Main.
@export var player_combat: PlayerCombat = null

## A new enemy entered the world. The HUD listens to attach its health bar.
signal enemy_spawned(enemy: EnemyNode)

var _enemies: Array[EnemyNode] = []
var _spawn_queue: Array = []
var _time_since_eval := 0.0


func _process(delta: float) -> void:
	_time_since_eval += delta
	if _time_since_eval >= reevaluate_interval:
		_time_since_eval = 0.0
		reevaluate()
	_apply_spawn_budget(spawn_budget_per_frame)


## Recompute the population: drop enemies that wandered too far, then refill the
## spawn queue up to the cap. Public so tests can step it deterministically.
func reevaluate() -> void:
	_prune_invalid()
	_despawn_distant()
	_refill_queue()


## Instance up to `budget` queued spawns. Public for tests.
func apply_spawn_budget(budget: int) -> void:
	_apply_spawn_budget(budget)


func enemy_count() -> int:
	return _enemies.size()


func enemies() -> Array[EnemyNode]:
	return _enemies


func queued_count() -> int:
	return _spawn_queue.size()


# An enemy that died via combat frees itself and is erased through the died
# signal, but guard against any stragglers before reading positions off them.
func _prune_invalid() -> void:
	var live: Array[EnemyNode] = []
	for enemy in _enemies:
		if is_instance_valid(enemy):
			live.append(enemy)
	_enemies = live


func _despawn_distant() -> void:
	if player == null:
		return
	var positions: Array = []
	for enemy in _enemies:
		positions.append(enemy.global_position)
	var doomed := EnemySpawning.compute_despawns(positions, player.global_position)
	# Highest index first so each removal leaves the lower indices valid.
	for k in range(doomed.size() - 1, -1, -1):
		var i: int = doomed[k]
		var enemy := _enemies[i]
		_enemies.remove_at(i)
		enemy.queue_free()


func _refill_queue() -> void:
	if player == null:
		return
	# current_population = alive only; replacing the queue each interval means
	# alive + (newly queued) can never exceed the cap.
	_spawn_queue = EnemySpawning.compute_spawns(
		world_seed, _loaded_chunks(), player.global_position, _enemies.size(), population_cap
	)


func _apply_spawn_budget(budget: int) -> void:
	var made := 0
	while made < budget and not _spawn_queue.is_empty():
		_spawn(_spawn_queue.pop_front())
		made += 1


func _spawn(request: Dictionary) -> void:
	var pos: Vector3 = request["position"]
	var enemy := EnemyNode.new()
	enemy.configure(request["type"], _wander_seed(pos), pos)
	add_child(enemy)
	enemy.global_position = pos
	enemy.target = player
	enemy.attacked.connect(_on_enemy_attacked)
	enemy.died.connect(_on_enemy_died)
	_enemies.append(enemy)
	enemy_spawned.emit(enemy)


func _on_enemy_attacked(enemy: EnemyNode) -> void:
	if player_combat != null:
		player_combat.receive_attack(enemy)


func _on_enemy_died(enemy: EnemyNode) -> void:
	_enemies.erase(enemy)


func _wander_seed(pos: Vector3) -> int:
	return hash(pos) ^ (world_seed * _WANDER_SALT)


func _loaded_chunks() -> Array:
	if chunk_manager != null and chunk_manager.has_method("loaded_chunk_coords"):
		return chunk_manager.loaded_chunk_coords()
	return []

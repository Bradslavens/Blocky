class_name EnemyBrain
extends RefCounted

## The per-enemy state machine. Pure: the owning node feeds positions, its
## dead flag, and delta into tick(); the brain answers through state,
## move_direction (unit or zero — speed is the owner's concern), and a
## one-tick wants_attack pulse. Wander runs on a seeded RNG so tests are
## deterministic and every enemy of a world seed behaves reproducibly.
##
## All distances and directions are horizontal (XZ): aggro must not depend
## on a height difference, and steering never asks the owner to fly.

enum State { IDLE, WANDER, CHASE, ATTACK, DEAD }

## De-aggro must exceed aggro (hysteresis): a player hovering exactly on one
## radius must not flip the enemy's mind every frame.
var aggro_radius := 8.0
var deaggro_radius := 12.0
var attack_range := 1.5
## Seconds between wants_attack pulses while in ATTACK. Entering aggro zeroes
## the timer so the first swing is immediate.
var attack_pause := 0.8
var idle_duration := 2.0
var wander_radius := 6.0

## Close enough to a wander target to count as arrived. Must exceed the
## distance covered in one tick at walking speed, or overshoot would orbit
## the target forever.
const ARRIVAL_DISTANCE := 0.3

var state := State.IDLE
var move_direction := Vector3.ZERO
var wants_attack := false

var _home: Vector3
var _rng := RandomNumberGenerator.new()
# -1 marks "not started": idle_duration is configured after construction, so
# the countdown can only be primed on the first IDLE tick.
var _idle_timer := -1.0
var _attack_timer := 0.0
var _wander_target := Vector3.ZERO


func _init(rng_seed: int, home: Vector3) -> void:
	_home = home
	_rng.seed = rng_seed


func tick(own_pos: Vector3, player_pos: Vector3, is_dead: bool, delta: float) -> void:
	wants_attack = false

	if is_dead or state == State.DEAD:
		state = State.DEAD
		move_direction = Vector3.ZERO
		return

	var to_player := player_pos - own_pos
	to_player.y = 0.0
	var player_distance := to_player.length()

	var aggroed := state == State.CHASE or state == State.ATTACK
	if not aggroed and player_distance <= aggro_radius:
		aggroed = true
		_attack_timer = 0.0
	elif aggroed and player_distance > deaggro_radius:
		state = State.IDLE
		_idle_timer = idle_duration
		move_direction = Vector3.ZERO
		return

	if aggroed:
		if player_distance <= attack_range:
			state = State.ATTACK
			move_direction = Vector3.ZERO
			_attack_timer -= delta
			if _attack_timer <= 0.0:
				wants_attack = true
				_attack_timer = attack_pause
		else:
			state = State.CHASE
			move_direction = to_player / player_distance
			_attack_timer = maxf(_attack_timer - delta, 0.0)
		return

	if state == State.IDLE:
		move_direction = Vector3.ZERO
		if _idle_timer < 0.0:
			_idle_timer = idle_duration
		_idle_timer -= delta
		if _idle_timer <= 0.0:
			_pick_wander_target()
			_steer_toward_wander_target(own_pos)
	else:
		_steer_toward_wander_target(own_pos)


func _pick_wander_target() -> void:
	var angle := _rng.randf_range(0.0, TAU)
	# Lower bound keeps the target outside the arrival threshold, so a picked
	# target always produces at least one tick of actual walking.
	var distance := _rng.randf_range(ARRIVAL_DISTANCE * 2.0, wander_radius)
	_wander_target = _home + Vector3(cos(angle), 0.0, sin(angle)) * distance


func _steer_toward_wander_target(own_pos: Vector3) -> void:
	var to_target := _wander_target - own_pos
	to_target.y = 0.0
	var distance := to_target.length()
	if distance <= ARRIVAL_DISTANCE:
		state = State.IDLE
		_idle_timer = idle_duration
		move_direction = Vector3.ZERO
	else:
		state = State.WANDER
		move_direction = to_target / distance

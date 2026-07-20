class_name CameraRig
extends Node3D

## Third-person camera: a SpringArm3D that carries the Camera3D and pulls in
## automatically when terrain would clip between it and the player.
##
## Yaw lives on this node; pitch lives on the spring arm. That split matters:
## PlayerController uses this rig's basis as its movement frame, so pitching
## the rig itself would tilt the player's sense of "forward". Keeping pitch on
## the arm means looking up and down never affects where walking takes you.

## Pitch limits, deliberately short of straight up/down. At exactly +/-90
## degrees the camera's forward vector flattens to zero length, which is the
## degenerate case PlayerMovement.movement_direction has to guard against —
## stopping short means we never provoke it in normal play.
const MIN_PITCH := -1.4   # ~-80 degrees
const MAX_PITCH := 1.4    # ~+80 degrees

const DEFAULT_ARM_LENGTH := 6.0

@export var mouse_sensitivity: float = 0.003

## Right-stick look rate at full deflection, radians per second. Stick look is
## rate-based where mouse look is delta-based, so this scales by frame time.
@export var controller_look_speed: float = 2.5

var spring_arm: SpringArm3D = null
var camera: Camera3D = null


func _ready() -> void:
	_build_if_needed()


func _init() -> void:
	# Built here as well as _ready so the rig is usable the moment it is
	# constructed (tests, and any code that configures it before adding it to
	# the tree).
	_build_if_needed()


func _build_if_needed() -> void:
	if spring_arm != null:
		return
	# The project interpolates physics transforms (smooths the player's
	# tick-rate motion), but look rotation is applied per-frame here — if this
	# subtree were interpolated too, aiming would lag a tick behind the input.
	# Opting out keeps rotation immediate while the rig still inherits the
	# player's interpolated position.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	spring_arm = SpringArm3D.new()
	spring_arm.spring_length = DEFAULT_ARM_LENGTH
	# Layer 1 is where chunk collision lives, so the arm pulls in rather than
	# letting the camera clip through terrain.
	spring_arm.collision_mask = 1
	# The arm casts backward along +Z; shape-cast with a small margin so the
	# camera doesn't sit flush against a wall.
	spring_arm.margin = 0.2
	add_child(spring_arm)

	camera = Camera3D.new()
	camera.position = Vector3.ZERO
	spring_arm.add_child(camera)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		apply_look(event.relative)


func _process(delta: float) -> void:
	# Controller look is polled rather than event-driven: a held stick emits no
	# further events, but should keep turning every frame.
	var stick := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	if stick != Vector2.ZERO:
		apply_analog_look(stick, delta)


## Apply a mouse motion delta to the rig: horizontal turns the whole rig
## (yaw), vertical pitches only the arm, clamped.
func apply_look(relative: Vector2) -> void:
	rotation.y -= relative.x * mouse_sensitivity
	spring_arm.rotation.x = clamp_pitch(
		spring_arm.rotation.x - relative.y * mouse_sensitivity
	)


## Apply one frame of right-stick look: same yaw/pitch split as apply_look,
## but rate-based — a full deflection turns controller_look_speed radians per
## second, so the result is framerate-independent.
func apply_analog_look(stick: Vector2, delta: float) -> void:
	var step := controller_look_speed * delta
	rotation.y -= stick.x * step
	spring_arm.rotation.x = clamp_pitch(spring_arm.rotation.x - stick.y * step)


## Clamp a pitch angle (radians) into the rig's allowed range.
static func clamp_pitch(pitch: float) -> float:
	return clampf(pitch, MIN_PITCH, MAX_PITCH)

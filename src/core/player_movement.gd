class_name PlayerMovement
extends RefCounted

## The pure half of the player controller: turning input plus a camera
## orientation into a movement direction, and integrating gravity. No Node, no
## physics step — so the parts that are easy to get subtly wrong are testable
## headless, while player_controller.gd stays a thin CharacterBody3D wrapper.

const SPEED := 6.0
const JUMP_VELOCITY := 8.0
const GRAVITY := 24.0

## Small downward velocity held while grounded. Zero would let the character
## drift off slopes before move_and_slide reasserts contact; a large
## accumulated value would make stepping off a ledge feel like a yank.
const GROUNDED_STICK_VELOCITY := -0.1


## Map a 2D input vector (x = strafe, y = forward, with -y meaning forward per
## Godot's -Z convention) into a world-space direction relative to
## camera_basis.
##
## The camera's forward/right vectors are FLATTENED onto the horizontal plane
## before use. Using them directly would make a downward-pitched camera drive
## the player into the floor and an upward one into the sky — and would also
## shorten movement as you pitch, so you'd walk slower while looking down.
static func movement_direction(input: Vector2, camera_basis: Basis) -> Vector3:
	if input == Vector2.ZERO:
		return Vector3.ZERO

	var forward := -camera_basis.z
	var right := camera_basis.x
	forward.y = 0.0
	right.y = 0.0

	# Looking straight up or down flattens the forward vector to zero length;
	# fall back to the camera's up/down axis, which is horizontal in that pose,
	# so the player keeps a sensible heading instead of getting NaN.
	if forward.length_squared() < 0.000001:
		forward = -camera_basis.y if camera_basis.z.y > 0.0 else camera_basis.y
		forward.y = 0.0
	if forward.length_squared() < 0.000001:
		forward = Vector3.FORWARD
	if right.length_squared() < 0.000001:
		right = Vector3.RIGHT

	forward = forward.normalized()
	right = right.normalized()

	# input.y is negative for "forward", matching Godot's -Z convention, so it
	# multiplies the forward vector directly.
	var direction := right * input.x + forward * -input.y
	# Preserve analog magnitude (a half-deflected stick stays at half speed)
	# but never exceed 1, so diagonals aren't faster than cardinals.
	var magnitude := minf(input.length(), 1.0)
	return direction.normalized() * magnitude


## Integrate gravity into a velocity for one step.
## While grounded, vertical velocity is clamped to a small stick value instead
## of being allowed to accumulate.
static func apply_gravity(velocity: Vector3, delta: float, on_floor: bool) -> Vector3:
	var result := velocity
	if on_floor:
		result.y = maxf(result.y, GROUNDED_STICK_VELOCITY)
	else:
		result.y -= GRAVITY * delta
	return result

class_name PlayerController
extends CharacterBody3D

## Thin engine wrapper around PlayerMovement (src/core/). Reads input, asks
## PlayerMovement what the velocity should be, and hands it to
## move_and_slide(). Deliberately holds no movement math of its own — that
## lives where it can be unit-tested headless.

## Node whose orientation movement is relative to. Assigned by main.tscn (M10)
## to the camera rig; falls back to this node's own basis if unset, so the
## controller still works standalone.
@export var camera_pivot: Node3D = null


func _physics_process(delta: float) -> void:
	var basis := camera_pivot.global_transform.basis if camera_pivot != null else global_transform.basis
	var input := Input.get_vector(
		"move_left", "move_right", "move_forward", "move_back"
	)

	var direction := PlayerMovement.movement_direction(input, basis)
	velocity.x = direction.x * PlayerMovement.SPEED
	velocity.z = direction.z * PlayerMovement.SPEED

	velocity = PlayerMovement.apply_gravity(velocity, delta, is_on_floor())
	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = PlayerMovement.JUMP_VELOCITY

	move_and_slide()

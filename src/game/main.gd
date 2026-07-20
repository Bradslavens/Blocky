class_name Main
extends Node3D

## M10 — assembles the game: chunk manager, player, camera rig, sun, and sky.
##
## Spawns the player above the generated surface at the spawn column (queried
## from TerrainGenerator, the same function the chunks are built from) and
## feeds their position to the streaming manager every frame.

@export var world_seed: int = 20260718
@export var view_radius: int = 5
@export var spawn_column := Vector2i(0, 0)

## Set false by the screenshot tool and by tests so they don't seize the
## user's cursor. Normal play leaves this on.
@export var capture_mouse: bool = true

## Height above the terrain surface to drop the player from. A small drop is
## safer than spawning exactly on the surface, where a rounding difference
## could leave the capsule embedded in a block.
const SPAWN_CLEARANCE := 3.0

var chunk_manager: ChunkManager = null
var player: PlayerController = null
var camera_rig: CameraRig = null
var player_combat: PlayerCombat = null
var enemy_manager: EnemyManager = null
var hud: Hud = null


func _ready() -> void:
	_build_world()
	_build_player()
	_build_environment()
	_build_enemies()
	_build_hud()

	# Load the chunks around the spawn point before the player starts falling,
	# so they land on terrain instead of dropping through a hole. This one has
	# to block; ordinary streaming is threaded and builds nothing this frame.
	chunk_manager.preload_blocking(player.global_position)

	if capture_mouse:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(_delta: float) -> void:
	if player != null:
		chunk_manager.update_streaming(player.global_position)


func _unhandled_input(event: InputEvent) -> void:
	# Escape releases the mouse so the window can be closed or alt-tabbed.
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _build_world() -> void:
	chunk_manager = ChunkManager.new()
	chunk_manager.world_seed = world_seed
	chunk_manager.view_radius = view_radius
	add_child(chunk_manager)


func _build_player() -> void:
	player = PlayerController.new()

	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.height = 1.8
	capsule.radius = 0.4
	shape.shape = capsule
	player.add_child(shape)

	# A visible body, so third-person actually has something to look at.
	var body := MeshInstance3D.new()
	var body_mesh := CapsuleMesh.new()
	body_mesh.height = 1.8
	body_mesh.radius = 0.4
	body.mesh = body_mesh
	var body_material := StandardMaterial3D.new()
	body_material.albedo_color = Color(0.85, 0.35, 0.25)
	body.material_override = body_material
	player.add_child(body)

	player.position = spawn_position()
	add_child(player)

	camera_rig = CameraRig.new()
	# Sit the camera at head height rather than the capsule's centre.
	camera_rig.position = Vector3(0, 1.6, 0)
	player.add_child(camera_rig)
	player.camera_pivot = camera_rig

	# Combat rides on the player: it swings where the camera looks, blinks the
	# body mesh during i-frames, and respawns at the spawn point. The enemy
	# manager (M18) connects each spawned enemy's `attacked` signal to
	# player_combat.receive_attack and sets the enemy's target to the player.
	player_combat = PlayerCombat.new()
	player_combat.player = player
	player_combat.body_mesh = body
	player_combat.aim_pivot = camera_rig
	player_combat.spawn_point = spawn_position()
	player.add_child(player_combat)


## Enemies: the manager spawns/despawns biome-appropriate enemies around the
## player as chunks stream, wires each one's attack back into the player's
## combat, and points it at the player. Depends on the player and its combat,
## so it is built after _build_player().
func _build_enemies() -> void:
	enemy_manager = EnemyManager.new()
	enemy_manager.world_seed = world_seed
	enemy_manager.player = player
	enemy_manager.chunk_manager = chunk_manager
	enemy_manager.player_combat = player_combat
	add_child(enemy_manager)


## HUD: the player's health bar plus the floating bars over damaged enemies.
## Reads the player's combat and listens to the enemy manager for new enemies.
func _build_hud() -> void:
	hud = Hud.new()
	hud.player_combat = player_combat
	hud.enemy_manager = enemy_manager
	add_child(hud)


## Where the player starts: above the terrain surface at the spawn column,
## queried from the same height function the chunks are generated from.
func spawn_position() -> Vector3:
	var surface := TerrainGenerator.height_at(world_seed, spawn_column.x, spawn_column.y)
	return Vector3(float(spawn_column.x), float(surface) + SPAWN_CLEARANCE, float(spawn_column.y))


func _build_environment() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -35, 0)
	sun.light_energy = 1.0
	sun.shadow_enabled = true
	add_child(sun)

	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.35, 0.55, 0.85)
	sky_material.sky_horizon_color = Color(0.75, 0.82, 0.90)
	sky_material.ground_bottom_color = Color(0.25, 0.24, 0.22)
	sky_material.ground_horizon_color = Color(0.62, 0.60, 0.55)

	var sky := Sky.new()
	sky.sky_material = sky_material

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	# Sky ambient stacks on top of the sun. At 0.6 the combined exposure blew
	# the block colors out to near-white and the biomes stopped reading as
	# distinct; filmic tonemapping plus a gentler ambient keeps them separable.
	env.ambient_light_energy = 0.3
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 1.2
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.80, 0.90)
	# Fog hides chunks popping in at the streaming boundary.
	env.fog_density = 0.006

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

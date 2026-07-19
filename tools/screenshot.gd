extends SceneTree

## Progress-check tool: renders main.tscn for a few seconds and writes a PNG,
## so the world can be eyeballed without sitting at the machine.
##
##   godot4 --path . --resolution 1280x720 -s tools/screenshot.gd -- <out.png>
##
## Needs a real display (it renders); it is not a --headless tool.

## Streaming builds only a couple of chunks per frame by design, so a full
## view radius takes a few hundred frames to fill in. The tool uses a reduced
## radius and a raised build budget to reach a settled view quickly — this is
## a look-at-it tool, not a performance measurement.
const WARMUP_FRAMES := 200
const TOOL_VIEW_RADIUS := 4
const TOOL_BUILD_BUDGET := 12

var _frames := 0
var _scene: Node = null
var _out_path := "/tmp/cuboria.png"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out_path = args[0]

	_scene = load("res://src/game/main.tscn").instantiate()
	# Set before add_child so _ready() sees them and leaves the cursor alone.
	_scene.capture_mouse = false
	_scene.view_radius = TOOL_VIEW_RADIUS
	root.add_child(_scene)


func _process(_delta: float) -> bool:
	_frames += 1
	# main.gd's _ready() has not run at _initialize() time, so chunk_manager
	# doesn't exist yet — raise the build budget on the first frame instead.
	if _frames == 1:
		_scene.chunk_manager.build_budget_per_frame = TOOL_BUILD_BUDGET
	if _frames < WARMUP_FRAMES:
		return false

	var image := root.get_texture().get_image()
	var error := image.save_png(_out_path)
	if error != OK:
		push_error("Failed to write %s (error %d)" % [_out_path, error])
	else:
		print("Wrote ", _out_path)
	return true  # quit

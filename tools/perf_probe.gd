extends SceneTree

## Perf probe: runs main.tscn, lets streaming settle, then measures frame
## times and memory in two phases — standing still, then auto-walking forward
## across chunk boundaries — and prints a summary. Frame spikes while walking
## but not while idle point at streaming; steady memory growth points at a
## leak.
##
##   godot4 --path . --resolution 1280x720 -s tools/perf_probe.gd
##
## Needs a real display (it renders); it is not a --headless tool.

const WARMUP_FRAMES := 400
const IDLE_FRAMES := 300
const WALK_FRAMES := 1200

var _scene: Node = null
var _frames := 0
var _phase := "warmup"
var _last_usec := 0

var _samples: Array[float] = []
var _idle_report := {}
var _mem_start := 0.0
var _objects_start := 0


func _initialize() -> void:
	# The compositor throttles unfocused/occluded windows to ~1 fps; with
	# vsync on, the whole loop stalls with it and the numbers measure the
	# window manager, not the game.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_scene = load("res://src/game/main.tscn").instantiate()
	_scene.capture_mouse = false
	root.add_child(_scene)
	_last_usec = Time.get_ticks_usec()


func _process(_delta: float) -> bool:
	var now := Time.get_ticks_usec()
	var frame_ms := float(now - _last_usec) / 1000.0
	_last_usec = now
	_frames += 1
	if _frames % 300 == 0:
		print("[heartbeat] phase=%s frame=%d last_frame_ms=%.1f" % [_phase, _frames, frame_ms])

	match _phase:
		"warmup":
			if _frames >= WARMUP_FRAMES:
				_begin_phase("idle")
		"idle":
			_samples.append(frame_ms)
			if _samples.size() >= IDLE_FRAMES:
				_idle_report = _report("idle")
				Input.action_press("move_forward")
				_begin_phase("walk")
		"walk":
			_samples.append(frame_ms)
			if _samples.size() >= WALK_FRAMES:
				Input.action_release("move_forward")
				var walk_report := _report("walk")
				_print_report(_idle_report)
				_print_report(walk_report)
				return true  # quit
	return false


func _begin_phase(phase: String) -> void:
	_phase = phase
	_samples.clear()
	_mem_start = Performance.get_monitor(Performance.MEMORY_STATIC)
	_objects_start = int(Performance.get_monitor(Performance.OBJECT_COUNT))


func _report(phase: String) -> Dictionary:
	var sorted := _samples.duplicate()
	sorted.sort()
	var total := 0.0
	for s in _samples:
		total += s
	var over_20 := 0
	var over_33 := 0
	for s in _samples:
		if s > 20.0:
			over_20 += 1
		if s > 33.0:
			over_33 += 1
	return {
		"phase": phase,
		"frames": _samples.size(),
		"avg_ms": total / _samples.size(),
		"p50_ms": sorted[sorted.size() / 2],
		"p99_ms": sorted[int(sorted.size() * 0.99)],
		"worst_ms": sorted[-1],
		"over_20ms": over_20,
		"over_33ms": over_33,
		"mem_start_mb": _mem_start / 1048576.0,
		"mem_end_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
		"objects_start": _objects_start,
		"objects_end": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"chunks": _scene.chunk_manager.loaded_count(),
		"player_pos": _scene.player.global_position,
	}


func _print_report(r: Dictionary) -> void:
	print("--- %s: %d frames ---" % [r["phase"], r["frames"]])
	print("  frame ms  avg %.2f  p50 %.2f  p99 %.2f  worst %.2f" % [
		r["avg_ms"], r["p50_ms"], r["p99_ms"], r["worst_ms"]])
	print("  spikes    >20ms: %d   >33ms: %d" % [r["over_20ms"], r["over_33ms"]])
	print("  memory    %.1f MB -> %.1f MB" % [r["mem_start_mb"], r["mem_end_mb"]])
	print("  objects   %d -> %d   orphan nodes: %d" % [
		r["objects_start"], r["objects_end"], r["orphans"]])
	print("  chunks loaded: %d   player at %v" % [r["chunks"], r["player_pos"]])

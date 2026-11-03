extends SceneTree
## Run: godot --path . -s tests/test_input.gd   (needs a window; keep hands off it)
## Drives the real game scene with synthetic keyboard/mouse events.

const KMath = preload("res://scripts/geometry/kmath.gd")

var main: Node
var frame := 0
var start_tile := 0
var start_foot := Vector4()
var start_fwd := Vector4()
var failures := 0
var peak_h := 0.0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)


func check(cond: bool, msg: String) -> void:
	print(("ok   " if cond else "FAIL ") + msg)
	if not cond:
		failures += 1


func _process(_delta: float) -> bool:
	frame += 1
	var p = main.player
	if frame >= 10 and frame < 74:
		peak_h = maxf(peak_h, p.h)
	match frame:
		10:
			key(KEY_SPACE, true)
		15:
			key(KEY_SPACE, false)
		74:
			check(peak_h > 0.15, "Space jumps (peak eye height %.3f)" % peak_h)
		75:
			check(absf(p.h - 0.12) < 1e-3, "lands again (eye height %.3f)" % p.h)
			start_foot = p.foot()
			key(KEY_W, true)
		120:
			key(KEY_W, false)
			check(KMath.dist(p.s, start_foot, p.foot()) > 0.1, "W walks forward (moved %.3f)" % KMath.dist(p.s, start_foot, p.foot()))
			# Turn with the mouse.
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			start_fwd = p.G.z
			var m := InputEventMouseMotion.new()
			m.relative = Vector2(300, 0)
			Input.parse_input_event(m)
		125:
			check(start_fwd.distance_to(p.G.z) > 0.3, "mouse turns the view")
		140:
			start_tile = main.regions[main.cur].world.center
			key(KEY_SHIFT, true)
			key(KEY_W, true)
		400:
			key(KEY_W, false)
			key(KEY_SHIFT, false)
			check(main.regions[main.cur].world.center != start_tile or main.cur != 0,
				"Shift+W runs across tiles (tile %d, region %d)" % [main.regions[main.cur].world.center, main.cur])
			key(KEY_3, true)
		405:
			key(KEY_3, false)
			check(main.cur == 2, "key 3 switches to the spherical region")
			print("input tests: %d failures" % failures)
			quit(1 if failures > 0 else 0)
	return false

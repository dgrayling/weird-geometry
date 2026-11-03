extends SceneTree
## Run: godot --headless --path . -s tests/test_player.gd

const KMath = preload("res://scripts/geometry/kmath.gd")
const Tiling = preload("res://scripts/geometry/tiling.gd")
const Builder = preload("res://scripts/world/region_builder.gd")
const Player = preload("res://scripts/player/player.gd")

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		printerr("FAIL: ", msg)


func _init() -> void:
	for cfg in [[-1, 5], [0, 4], [1, 3]]:
		var s: int = cfg[0]
		var tag := "s=%d " % s
		var tg := Tiling.new(s, cfg[1])
		# A long wall across the tile ahead of the player (player faces -z = +v).
		var blk := Builder.make_block(tg, Vector4(0.1, 0.62, 0.9, 0.68), 0.0, 0.5, Color.WHITE)
		var colliders := [{"funcs": blk.funcs, "h0": 0.0, "h1": 0.5, "kind": "solid"}]
		var p := Player.new()
		p.reset(s, 0.0)
		# Walk diagonally forward-right into the wall for 3 seconds.
		var start := p.foot()
		var min_clear := INF
		for i in 180:
			p.update(1.0 / 60.0, Vector3(1, 0, -1), false, false, colliders)
			var worst := -INF
			for f in blk.funcs:
				worst = maxf(worst, (f as Vector4).dot(p.foot()))
			min_clear = minf(min_clear, worst)
		var moved := KMath.dist(s, start, p.foot())
		check(min_clear > 0.0, tag + "penetrated wall (clearance %f)" % min_clear)
		# It must have slid sideways along the wall, well beyond the stop point.
		check(moved > 0.5, tag + "did not slide along wall, moved %f" % moved)
		check(absf(KMath.height_of(s, p.foot())) < 1e-5, tag + "left the ground plane")
		print(tag, "moved %.3f, clearance %.4f" % [moved, min_clear])
	print("player tests: %d failures" % failures)
	quit(1 if failures > 0 else 0)

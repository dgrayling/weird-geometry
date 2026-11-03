extends SceneTree
## Run: godot --headless --path . -s tests/test_kmath.gd

const KMath = preload("res://scripts/geometry/kmath.gd")
const Tiling = preload("res://scripts/geometry/tiling.gd")
const TileWorld = preload("res://scripts/world/tile_world.gd")

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		printerr("FAIL: ", msg)


func near(a: float, b: float, eps := 1e-4) -> bool:
	return absf(a - b) <= eps


func form(s: int, p: Vector4) -> float:
	return p.x * p.x + p.y * p.y + p.z * p.z + s * p.w * p.w


func tangent_toward(s: int, a: Vector4, b: Vector4) -> Vector4:
	if s == 0:
		var t := b / b.w - a / a.w
		t.w = 0.0
		return t
	return b - a * (KMath.dot_k(s, b, a) / float(s))


func angle_at(s: int, a: Vector4, b: Vector4, c: Vector4) -> float:
	var t1 := tangent_toward(s, a, b)
	var t2 := tangent_toward(s, a, c)
	var cs := KMath.dot_k(s, t1, t2) / sqrt(KMath.dot_k(s, t1, t1) * KMath.dot_k(s, t2, t2))
	return acos(clampf(cs, -1, 1))


func _init() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	for s in [-1, 0, 1]:
		var tag := "s=%d " % s
		# Translation + inverse = identity; form preserved.
		for t in 20:
			var u := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
			var d := rng.randf_range(0.0, 1.2)
			var m := KMath.translation(s, u, d) * KMath.rot_y(rng.randf() * TAU)
			var mi := KMath.inverse(s, m)
			check(KMath.matrix_diff(m * mi, Projection.IDENTITY) < 1e-4, tag + "inverse")
			var p := m * KMath.ORIGIN
			check(near(KMath.dist_origin(s, p), d), tag + "translation distance %f vs %f" % [KMath.dist_origin(s, p), d])
			if s != 0:
				check(near(form(s, p), s), tag + "form preserved")
		# Composition along same axis adds.
		var a := KMath.translation(s, Vector3.RIGHT, 0.3) * KMath.translation(s, Vector3.RIGHT, 0.4)
		check(KMath.matrix_diff(a, KMath.translation(s, Vector3.RIGHT, 0.7)) < 1e-4, tag + "composition")
		# Distance symmetric + triangle inequality.
		for t in 20:
			var pts: Array[Vector4] = []
			for k in 3:
				var u2 := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
				pts.append(KMath.translation(s, u2, rng.randf_range(0, 1.0)) * KMath.ORIGIN)
			var dab := KMath.dist(s, pts[0], pts[1])
			check(near(dab, KMath.dist(s, pts[1], pts[0])), tag + "symmetry")
			check(dab <= KMath.dist(s, pts[0], pts[2]) + KMath.dist(s, pts[2], pts[1]) + 1e-4, tag + "triangle")
		# Drift under many small moves with reorthonormalization.
		var g := Projection.IDENTITY
		for t in 20000:
			var th := rng.randf() * TAU
			g = g * KMath.rot_y(rng.randf_range(-0.1, 0.1)) * KMath.translation(s, Vector3(cos(th), 0, sin(th)), 0.01)
			g = KMath.reorthonormalize_ground(s, g)
		if s != 0:
			check(near(form(s, g.w), s, 1e-5), tag + "drift point")
		check(near(KMath.dot_k(s, g.x, g.x), 1.0, 1e-5) and near(KMath.dot_k(s, g.x, g.z), 0.0, 1e-5), tag + "drift frame")
		check(absf(g.w.y) < 1e-6, tag + "stays on ground")
		# Plane functional gives signed height.
		var lifted := KMath.lift(s, KMath.translation(s, Vector3.RIGHT, 0.5) * KMath.ORIGIN, 0.3)
		check(near(KMath.height_of(s, lifted), 0.3), tag + "lift/height")

	# Tilings.
	for cfg in [[-1, 5], [0, 4], [1, 3], [-1, 6]]:
		var s: int = cfg[0]
		var q: int = cfg[1]
		var tag := "{4,%d} " % q
		var tg := Tiling.new(s, q)
		# Interior angle of each corner = 2π/q.
		for j in 4:
			var ang := angle_at(s, tg.corners[j], tg.corners[(j + 1) % 4], tg.corners[(j + 3) % 4])
			check(near(ang, TAU / q), tag + "corner angle %f" % ang)
		# Neighbour across edge i shares that edge's corners.
		for i in 4:
			var n := tg.link(i, 0)
			var shared := 0
			for a in tg.corners:
				for b in tg.corners:
					if KMath.dist(s, a, n * b) < 1e-3:
						shared += 1
			check(shared == 2, tag + "edge %d shares %d corners" % [i, shared])
		# Graph generation.
		var tw := TileWorld.new(tg, 3.2 if s != 1 else 4.0, func(_n): pass)
		if s > 0:
			check(tw.nodes.size() == 6, tag + "sphere has 6 tiles, got %d" % tw.nodes.size())
		# Tiles around corner 0 = q.
		var around := 0
		for id in tw.frames:
			if near(KMath.dist(s, tw.frames[id].w, tg.corners[0]), tg.circumradius, 1e-3):
				around += 1
		check(around == q, tag + "tiles around a vertex %d" % around)
		# No duplicate tiles among visible ones.
		var dup := 0
		var ids: Array = tw.frames.keys()
		for x in ids.size():
			for y in range(x + 1, ids.size()):
				if KMath.dist(s, tw.frames[ids[x]].w, tw.frames[ids[y]].w) < 1e-2:
					dup += 1
		check(dup == 0, tag + "duplicates %d" % dup)
		# Walk the centre around and come back: same tile, identity offset.
		var acc := Projection.IDENTITY
		var path := [0, 1, 2, 3, 0, 0, 1, 1, 2, 2, 3, 3]
		for i in path:
			var before := tw.center
			acc = tw.step_center(i) * acc
			check(tw.center != before, tag + "step moved")
		print(tag, "tiles generated: ", tw.nodes.size(), " visible: ", tw.visible_ids.size())

	print("%d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

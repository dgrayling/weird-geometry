extends SceneTree
## Run: godot --headless --path . -s tests/test_raycast.gd

const KMath = preload("res://scripts/geometry/kmath.gd")
const Tiling = preload("res://scripts/geometry/tiling.gd")
const Builder = preload("res://scripts/world/region_builder.gd")
const Ray = preload("res://scripts/combat/raycast.gd")

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		printerr("FAIL: ", msg)


func near(a: float, b: float, eps := 2e-3) -> bool:
	return absf(a - b) <= eps


func _init() -> void:
	for cfg in [[-1, 5], [0, 4], [1, 3]]:
		var s: int = cfg[0]
		var tag := "s=%d " % s
		var tg := Tiling.new(s, cfg[1])
		var eye := KMath.lift(s, KMath.ORIGIN, 0.12)
		# Horizontal ray toward -z at eye height: tangent at eye along -z.
		var fwd := Ray.tangent(s, eye, Vector4(0, 0, -1, 0))
		check(near(KMath.dot_k(s, fwd, fwd), 1.0, 1e-5), tag + "unit tangent")

		# Wall across the tile ahead (v in [0.62, 0.68] -> -z side).
		var blk := Builder.make_block(tg, Vector4(0.1, 0.62, 0.9, 0.68), 0.0, 0.5, Color.WHITE)
		var cols := [{"funcs": blk.funcs, "h0": 0.0, "h1": 0.5, "kind": "solid"}]
		var t := Ray.cast(s, eye, fwd, 3.0, cols)
		# Expected: distance to the wall's near face measured along the ray.
		# Brute force: march until inside.
		var tb := INF
		for i in 30000:
			var tt := i * 0.0001
			var p := Ray.point_at(s, eye, fwd, tt)
			var inside := true
			for f in blk.funcs:
				if (f as Vector4).dot(p) > 0.0:
					inside = false
			if inside:
				tb = tt
				break
		check(near(t, tb), tag + "wall hit %f vs brute %f" % [t, tb])

		# Low wall below the ray is missed, the ground ahead is hit.
		var low := Builder.make_block(tg, Vector4(0.1, 0.62, 0.9, 0.68), 0.0, 0.05, Color.WHITE)
		var t_low := Ray.cast(s, eye, fwd, 3.0, [{"funcs": low.funcs, "h0": 0.0, "h1": 0.05, "kind": "solid"}])
		check(t_low == INF, tag + "ray passes over low wall (got %f)" % t_low)

		# Ray pitched down 30°: hits ground; check the hit point's height ≈ 0.
		var down := Ray.tangent(s, eye, Vector4(0, -sin(PI / 6), -cos(PI / 6), 0))
		var tg_hit := Ray.cast(s, eye, down, 3.0, [])
		check(tg_hit < INF and near(KMath.height_of(s, Ray.point_at(s, eye, down, tg_hit)), 0.0, 1e-4),
			tag + "ground hit at %f" % tg_hit)

		# Sphere straight ahead at distance 0.8, offset sideways by 0.02.
		var target := Ray.point_at(s, eye, fwd, 0.8)
		var side := Ray.tangent(s, target, Vector4(1, 0, 0, 0))
		var q := Ray.point_at(s, target, side, 0.02)
		var th := Ray.hit_sphere(s, eye, fwd, q, 0.04, 3.0)
		check(near(th, 0.8, 5e-3), tag + "sphere hit at %f" % th)
		check(Ray.hit_sphere(s, eye, fwd, q, 0.015, 3.0) == INF, tag + "narrow sphere missed")
		var behind := Ray.point_at(s, eye, fwd, -0.5)
		check(Ray.hit_sphere(s, eye, fwd, behind, 0.04, 3.0) == INF, tag + "sphere behind ignored")

		# direction_to reproduces the point.
		var b := Ray.point_at(s, eye, down, 0.7)
		var dl: Array = Ray.direction_to(s, eye, b)
		check(KMath.dist(s, Ray.point_at(s, eye, dl[0], dl[1]), b) < 1e-4, tag + "direction_to")
		print(tag, "wall %.4f ground %.4f sphere %.4f" % [t, tg_hit, th])
	print("raycast tests: %d failures" % failures)
	quit(1 if failures > 0 else 0)

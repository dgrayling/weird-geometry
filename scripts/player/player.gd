extends RefCounted
## First-person body living on equidistant surfaces above the ground plane.
## G: ground frame (an isometry preserving y = 0) in centre-tile coordinates,
## h: eye height along the plane normal, pitch: camera tilt.

const KMath = preload("res://scripts/geometry/kmath.gd")

const EYE := 0.12
const RADIUS := 0.035
const WALK := 0.35
const RUN := 0.9
const GRAVITY := 2.0
const JUMP := 0.75
const STEP := 0.03

var s := 0
var G := Projection.IDENTITY
var h := EYE
var vy := 0.0
var pitch := 0.0
var on_floor := true


func reset(curv_sign: int, yaw: float) -> void:
	s = curv_sign
	G = KMath.rot_y(yaw)
	h = EYE
	vy = 0.0
	pitch = 0.0


func yaw_by(a: float) -> void:
	G = G * KMath.rot_y(a)


func foot() -> Vector4:
	return G.w


func feet() -> float:
	return h - EYE


func apply_world_change(m: Projection) -> void:
	G = KMath.reorthonormalize_ground(s, m * G)


func view_matrix() -> Projection:
	var f := G * KMath.translation(s, Vector3.UP, h) * KMath.rot_x(pitch)
	return KMath.inverse(s, f)


func update(dt: float, move: Vector3, run: bool, jump: bool, colliders: Array) -> void:
	if move != Vector3.ZERO:
		var v := move.normalized() * (RUN if run else WALK) * dt
		# Up to two slides: each hit removes the motion into that face.
		for _i in 3:
			var len := v.length()
			if len < 1e-7:
				break
			var gn := KMath.reorthonormalize_ground(s, G * KMath.translation(s, v / len, len))
			var faces := _blocking_faces(gn.w, colliders)
			if faces.is_empty():
				G = gn
				break
			# Slide against the nearest face the motion actually pushes into.
			# Face normals are taken in the player's local tangent frame; face
			# values are negative inside a block, so inward = minus the gradient.
			var best_n := Vector3.ZERO
			var best_val := -INF
			for f in faces:
				var c := KMath.transform_functional(G, f)
				var n := -Vector3(c.x, 0.0, c.z).normalized()
				var val := (f as Vector4).dot(gn.w)
				if v.dot(n) > 0.0 and val > best_val:
					best_val = val
					best_n = n
			if best_n == Vector3.ZERO:
				break
			v -= best_n * v.dot(best_n)

	var ground := _ground_level(G.w, colliders)
	if jump and on_floor:
		vy = JUMP
	vy -= GRAVITY * dt
	h += vy * dt
	if feet() <= ground:
		h = ground + EYE
		vy = 0.0
		on_floor = true
	else:
		on_floor = false


func on_gate(colliders: Array) -> bool:
	if feet() > 0.05:
		return false
	for c in colliders:
		if c.kind == "gate" and _inside(c.funcs, G.w, 0.0):
			return true
	return false


func _inside(funcs: Array, p: Vector4, margin: float) -> bool:
	for f in funcs:
		if (f as Vector4).dot(p) > margin:
			return false
	return true


## Faces (functionals) of the first block the point penetrates; empty if free.
func _blocking_faces(p: Vector4, colliders: Array) -> Array:
	var m := KMath.sin_k(s, RADIUS)
	var lo := feet() + STEP
	var hi := h + 0.02
	for c in colliders:
		if c.kind == "gate" or c.h1 <= lo or c.h0 >= hi:
			continue
		if _inside(c.funcs, p, m):
			return c.funcs
	return []


func _ground_level(p: Vector4, colliders: Array) -> float:
	var g := 0.0
	var m := KMath.sin_k(s, RADIUS * 0.5)
	for c in colliders:
		if c.kind == "gate" or c.h1 > feet() + STEP + 0.001:
			continue
		if c.h1 > g and _inside(c.funcs, p, m):
			g = c.h1
	return g

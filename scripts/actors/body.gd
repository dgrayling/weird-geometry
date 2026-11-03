extends RefCounted
## A body walking on equidistant surfaces above the ground plane: shared by
## the player and the enemies.
## G: ground frame (an isometry preserving y = 0) in centre-tile coordinates,
## h: eye height along the plane normal.

const KMath = preload("res://scripts/geometry/kmath.gd")

const GRAVITY := 2.0
const STEP := 0.03
const NEAR_RANGE := 0.6  ## colliders kept in the body's near list
const NEAR_REFRESH := 0.25  ## rebuild near list after moving this far

var eye := 0.12
var radius := 0.035
var jump_speed := 0.75

var s := 0
var G := Projection.IDENTITY
var h := 0.12
var vy := 0.0
var on_floor := true

var _near: Array = []
var _near_ver := -1
var _near_origin := Vector4(0, 0, 0, 1)


func place(curv_sign: int, frame: Projection) -> void:
	s = curv_sign
	G = frame
	h = eye
	vy = 0.0
	_near_ver = -1


func yaw_by(a: float) -> void:
	G = G * KMath.rot_y(a)


func foot() -> Vector4:
	return G.w


## Eye point in centre coordinates.
func eye_point() -> Vector4:
	return KMath.lift(s, G.w, h)


func feet() -> float:
	return h - eye


func apply_world_change(m: Projection) -> void:
	G = KMath.reorthonormalize_ground(s, m * G)


## Local direction (in the body's tangent frame, -z forward) toward point q.
func local_dir_to(q: Vector4) -> Vector3:
	var l := KMath.inverse(s, G) * q
	var d := Vector3(l.x, 0.0, l.z)
	return d.normalized() if d.length() > 1e-9 else Vector3.FORWARD


## Signed yaw needed to face point q (positive = turn left).
func yaw_to(q: Vector4) -> float:
	var d := local_dir_to(q)
	return atan2(-d.x, -d.z)


## Keep a short list of colliders near this body. `ver` changes whenever the
## collider list (or the world frame) changes.
func update_near(colliders: Array, ver: int) -> void:
	if ver == _near_ver and KMath.dist(s, G.w, _near_origin) < NEAR_REFRESH:
		return
	_near_ver = ver
	_near_origin = G.w
	_near = []
	for c in colliders:
		if not c.has("center") or KMath.dist(s, G.w, c.center) < c.reach + NEAR_RANGE:
			_near.append(c)


func move_and_fall(dt: float, move: Vector3, speed: float, jump: bool, colliders: Array, ver := 0) -> void:
	update_near(colliders, ver)
	if move != Vector3.ZERO:
		var v := move.normalized() * speed * dt
		# Up to two slides: each hit removes the motion into that face.
		for _i in 3:
			var len := v.length()
			if len < 1e-7:
				break
			var gn := KMath.reorthonormalize_ground(s, G * KMath.translation(s, v / len, len))
			var faces := _blocking_faces(gn.w)
			if faces.is_empty():
				G = gn
				break
			# Slide against the nearest face the motion actually pushes into.
			# Face normals are taken in the body's local tangent frame; face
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

	var ground := _ground_level(G.w)
	if jump and on_floor:
		vy = jump_speed
	vy -= GRAVITY * dt
	h += vy * dt
	if feet() <= ground:
		h = ground + eye
		vy = 0.0
		on_floor = true
	else:
		on_floor = false


## True if a move of `dist` along local direction `dir` would hit a block.
func would_block(dir: Vector3, dist: float) -> bool:
	var gn := G * KMath.translation(s, dir.normalized(), dist)
	return not _blocking_faces(gn.w).is_empty()


func on_gate(colliders: Array) -> bool:
	if feet() > 0.05:
		return false
	for c in colliders:
		if c.kind == "gate" and _inside(c.funcs, G.w, 0.0):
			return true
	return false


static func _inside(funcs: Array, p: Vector4, margin: float) -> bool:
	for f in funcs:
		if (f as Vector4).dot(p) > margin:
			return false
	return true


## Faces (functionals) of the first block the point penetrates; empty if free.
func _blocking_faces(p: Vector4) -> Array:
	var m := KMath.sin_k(s, radius)
	var lo := feet() + STEP
	var hi := h + 0.02
	for c in _near:
		if c.kind == "gate" or c.h1 <= lo or c.h0 >= hi:
			continue
		if _inside(c.funcs, p, m):
			return c.funcs
	return []


func _ground_level(p: Vector4) -> float:
	var g := 0.0
	var m := KMath.sin_k(s, radius * 0.5)
	for c in _near:
		if c.kind == "gate" or c.h1 > feet() + STEP + 0.001:
			continue
		if c.h1 > g and _inside(c.funcs, p, m):
			g = c.h1
	return g

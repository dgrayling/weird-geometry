extends "res://scripts/actors/body.gd"
## First-person player: a Body plus camera pitch and health.

const EYE := 0.12
const RADIUS := 0.035
const WALK := 0.35
const RUN := 0.9
const MAX_HEALTH := 100

var pitch := 0.0
var health := MAX_HEALTH


func _init() -> void:
	eye = EYE
	radius = RADIUS


func reset(curv_sign: int, yaw: float) -> void:
	place(curv_sign, KMath.rot_y(yaw))
	pitch = 0.0
	health = MAX_HEALTH


## Camera frame in centre coordinates (local -z = view direction).
func camera_frame() -> Projection:
	return G * KMath.translation(s, Vector3.UP, h) * KMath.rot_x(pitch)


func view_matrix() -> Projection:
	return KMath.inverse(s, camera_frame())


func update(dt: float, move: Vector3, run: bool, jump: bool, colliders: Array, ver := 0) -> void:
	move_and_fall(dt, move, RUN if run else WALK, jump, colliders, ver)

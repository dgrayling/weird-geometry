extends "res://scripts/actors/body.gd"
## AI drone. States: WANDER (roam), FIGHT (has line of sight: face the player,
## hold a preferred range, strafe, shoot), SEARCH (lost sight: go to the last
## known position for a while). The combat manager does sight checks and
## resolves shots; this script only decides what to do.

enum State { WANDER, FIGHT, SEARCH, DEAD }

const MAX_HEALTH := 3
const WANDER_SPEED := 0.16
const FIGHT_SPEED := 0.3
const TURN_RATE := 3.0  ## rad/s
const SIGHT_RANGE := 3.2
const PREFERRED_MIN := 0.55
const PREFERRED_MAX := 1.4

var state := State.WANDER
var health := MAX_HEALTH
var rng := RandomNumberGenerator.new()
var mi: MeshInstance3D  ## render instance
var last_known := Vector4(0, 0, 0, 1)  ## player foot, centre coordinates
var can_see := false
var sight_timer := 0.0  ## next line-of-sight check
var lost_timer := 0.0
var fire_timer := 1.0
var wander_turn := 0.0  ## remaining yaw to turn while wandering
var wander_timer := 0.0
var strafe := 1.0
var strafe_timer := 0.0
var hit_flash := 0.0
var dead_timer := 0.0


func _init() -> void:
	eye = 0.13
	radius = 0.03
	rng.randomize()
	fire_timer = rng.randf_range(0.8, 1.6)


func spawn(curv_sign: int, frame: Projection) -> void:
	place(curv_sign, frame)
	state = State.WANDER
	health = MAX_HEALTH
	can_see = false
	hit_flash = 0.0
	fire_timer = rng.randf_range(0.8, 1.6)


func apply_world_change(m: Projection) -> void:
	super.apply_world_change(m)
	last_known = KMath.normalize_point(s, m * last_known)


func alive() -> bool:
	return state != State.DEAD


func damage(n: int) -> bool:
	health -= n
	hit_flash = 0.12
	if health <= 0:
		state = State.DEAD
		dead_timer = 0.0
		return true
	# Getting shot reveals the player's rough direction.
	if state == State.WANDER:
		state = State.SEARCH
		lost_timer = 3.0
	return false


## Called each frame with the player's foot point and the current visibility.
## Returns true when the enemy wants to fire this frame.
func think(dt: float, player_foot: Vector4, colliders: Array, ver: int) -> bool:
	hit_flash = maxf(0.0, hit_flash - dt)
	if state == State.DEAD:
		dead_timer += dt
		return false

	var dist_p := KMath.dist(s, G.w, player_foot)
	if can_see and dist_p < SIGHT_RANGE:
		state = State.FIGHT
		last_known = player_foot
		lost_timer = 3.0
	elif state == State.FIGHT:
		state = State.SEARCH

	var move := Vector3.ZERO
	var speed := WANDER_SPEED
	match state:
		State.WANDER:
			# Walk straight, now and then turning by a set amount (no
			# endless circling); turn away from walls.
			wander_timer -= dt
			if wander_timer <= 0.0:
				wander_timer = rng.randf_range(2.0, 4.0)
				wander_turn = rng.randf_range(-1.5, 1.5)
			if would_block(Vector3.FORWARD, 0.06) and absf(wander_turn) < 0.3:
				wander_turn = rng.randf_range(1.6, PI) * (1.0 if rng.randf() < 0.5 else -1.0)
			var step := clampf(wander_turn, -1.8 * dt, 1.8 * dt)
			yaw_by(step)
			wander_turn -= step
			if absf(wander_turn) < 0.3:
				move = Vector3.FORWARD
		State.FIGHT:
			_turn_toward(player_foot, dt)
			speed = FIGHT_SPEED
			strafe_timer -= dt
			if strafe_timer <= 0.0:
				strafe_timer = rng.randf_range(0.6, 1.6)
				strafe = -strafe if rng.randf() < 0.7 else strafe
			move = Vector3(strafe, 0, 0)
			if dist_p > PREFERRED_MAX:
				move.z = -1.0
			elif dist_p < PREFERRED_MIN:
				move.z = 1.0
			if would_block(move.normalized(), 0.05):
				strafe = -strafe
				move.x = strafe
		State.SEARCH:
			lost_timer -= dt
			_turn_toward(last_known, dt)
			speed = FIGHT_SPEED
			if KMath.dist(s, G.w, last_known) > 0.1:
				move = Vector3.FORWARD
			if lost_timer <= 0.0:
				state = State.WANDER

	move_and_fall(dt, move, speed, false, colliders, ver)

	if state == State.FIGHT:
		fire_timer -= dt
		var facing := absf(yaw_to(player_foot)) < 0.35
		if fire_timer <= 0.0 and facing:
			fire_timer = rng.randf_range(0.7, 1.4)
			return true
	return false


func _turn_toward(q: Vector4, dt: float) -> void:
	var a := yaw_to(q)
	yaw_by(clampf(a, -TURN_RATE * dt, TURN_RATE * dt))

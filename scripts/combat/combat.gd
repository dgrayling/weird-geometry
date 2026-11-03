extends Node3D
## FPS layer: player weapon, enemy drones, tracers and the combat HUD.
## All shots are geodesic rays (see raycast.gd), so lines of fire diverge in
## H³ and wrap in S³, and enemy accuracy falls with apparent size, which in
## H³ shrinks exponentially with distance.

const KMath = preload("res://scripts/geometry/kmath.gd")
const Ray = preload("res://scripts/combat/raycast.gd")
const Builder = preload("res://scripts/world/region_builder.gd")
const Enemy = preload("res://scripts/actors/enemy.gd")

const FIRE_INTERVAL := 0.11
const PLAYER_SPREAD := 0.006
const PLAYER_RANGE := 6.0
const ENEMY_SPREAD := 0.05
const ENEMY_DAMAGE := 8
const RESPAWN_DELAY := 3.0
const SINK_TIME := 0.6
## Hit spheres along an enemy's body: [height, radius].
const ENEMY_HITBOXES := [[0.04, 0.03], [0.085, 0.032], [0.128, 0.03]]
const PLAYER_HIT_RADIUS := 0.045

var main: Node  ## main.gd: player, regions, colliders, shaders
var enemies: Array = []
var tracers: Array = []  ## live: {mi, frame, life}
var _tracer_pool: Array = []  ## idle MeshInstance3Ds, reused (materials included)
var kills := 0
var _fire_cd := 0.0
var _enemy_meshes := {}  ## curvature sign -> ArrayMesh
var _rng := RandomNumberGenerator.new()
var _grace := 0.0  ## seconds after (re)spawning during which drones hold fire

# HUD
var _hud: CanvasLayer
var _crosshair: Label
var _hitmark: Label
var _status: Label
var _damage: ColorRect
var _gun: Node2D
var _flash: Polygon2D
var _hit_t := 0.0
var _dmg_t := 0.0
var _recoil := 0.0
var _banner: Label
var _banner_t := 0.0


func setup(main_node: Node) -> void:
	main = main_node
	_rng.randomize()
	_build_hud()


func enemy_count() -> int:
	return [6, 5, 4][main.REGIONS[main.cur].s + 1] if main.cur >= 0 else 0


# ---------------------------------------------------------------- lifecycle

func on_region_entered() -> void:
	for e in enemies:
		e.mi.queue_free()
	enemies.clear()
	for t in tracers:
		t.mi.queue_free()
	tracers.clear()
	for mi in _tracer_pool:
		mi.queue_free()  # far-pass setup depends on the region's curvature
	_tracer_pool.clear()
	var s: int = main.REGIONS[main.cur].s
	for i in enemy_count():
		var e := Enemy.new()
		e.mi = _make_instance(_enemy_mesh(s), s)
		enemies.append(e)
		_respawn(e, 1.8)
	_grace = 2.0


func on_world_change(m: Projection) -> void:
	for e in enemies:
		e.apply_world_change(m)
	for t in tracers:
		t.frame = m * t.frame
		_set_frame(t.mi, t.frame)


func tick(dt: float) -> void:
	var player = main.player
	var s: int = player.s
	var colliders: Array = main.colliders
	var ver: int = main.coll_ver
	var radius: float = main.REGIONS[main.cur].radius

	_grace -= dt
	# --- player weapon
	_fire_cd -= dt
	var trigger: bool = (Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)) \
		or main._args.has("autofire")
	if trigger and _fire_cd <= 0.0 and player.health > 0:
		_fire_cd = FIRE_INTERVAL
		_player_shoot(s, colliders)

	# --- enemies
	var pfoot: Vector4 = player.foot()
	var peye: Vector4 = player.eye_point()
	for e in enemies:
		if e.alive():
			e.sight_timer -= dt
			if e.sight_timer <= 0.0:
				e.sight_timer = 0.2 + _rng.randf() * 0.1
				e.can_see = _enemy_sees(e, peye, colliders)
			if e.think(dt, pfoot, colliders, ver) and _grace <= 0.0 and not main._args.has("peace"):
				_enemy_shoot(e, peye, colliders)
			# Wandered out of the simulated area: bring it back nearer.
			if KMath.dist(s, e.foot(), pfoot) > radius - 0.4:
				_respawn(e, 1.2)
		else:
			e.think(dt, pfoot, colliders, ver)
			if e.dead_timer > RESPAWN_DELAY:
				_respawn(e, 1.8)
		_place_enemy(e)

	# --- tracers
	for i in range(tracers.size() - 1, -1, -1):
		tracers[i].life -= dt
		if tracers[i].life <= 0.0:
			tracers[i].mi.visible = false
			_tracer_pool.append(tracers[i].mi)
			tracers.remove_at(i)

	_update_hud(dt)


# ---------------------------------------------------------------- shooting

func _player_shoot(s: int, colliders: Array) -> void:
	var f: Projection = main.player.camera_frame()
	var p0 := f.w
	var spread := Vector4(_rng.randfn(0, PLAYER_SPREAD), _rng.randfn(0, PLAYER_SPREAD), -1.0, 0.0)
	var d := Ray.tangent(s, p0, f * spread)
	var t_wall := Ray.cast(s, p0, d, PLAYER_RANGE, colliders)
	var best_t := t_wall
	var target = null
	for e in enemies:
		if not e.alive():
			continue
		for hb in ENEMY_HITBOXES:
			var t := Ray.hit_sphere(s, p0, d, KMath.lift(s, e.foot(), hb[0]), hb[1], PLAYER_RANGE)
			if t < best_t:
				best_t = t
				target = e
	if target != null:
		_hit_t = 0.15
		if target.damage(1):
			kills += 1
			_banner_show("drone down  ·  %d" % kills)
	var end_t := minf(best_t, Ray.max_range(s, PLAYER_RANGE))
	var muzzle := KMath.normalize_point(s, f * Vector4(0.03, -0.035, -0.06, 1.0))
	_add_tracer(s, muzzle, Ray.point_at(s, p0, d, end_t), Color(1.0, 0.92, 0.6), 0.06)
	_recoil = 1.0


func _enemy_eye(e) -> Vector4:
	return KMath.lift(e.s, e.foot(), 0.125)


func _enemy_sees(e, peye: Vector4, colliders: Array) -> bool:
	var s: int = e.s
	var a := _enemy_eye(e)
	var dl: Array = Ray.direction_to(s, a, peye)
	var L: float = dl[1]
	if L > Enemy.SIGHT_RANGE or L > Ray.max_range(s, 99.0):
		return false
	# Wandering drones only notice what is in front of them.
	if e.state == Enemy.State.WANDER and absf(e.yaw_to(peye)) > deg_to_rad(70):
		return false
	return Ray.cast(s, a, dl[0], L, colliders) >= L - 0.02


func _enemy_shoot(e, peye: Vector4, colliders: Array) -> void:
	var s: int = e.s
	var a := _enemy_eye(e)
	var dl: Array = Ray.direction_to(s, a, peye)
	var aim: Vector4 = dl[0]
	# Random angular spread: nudge the aim by a random tangent direction.
	var j := Ray.tangent(s, a, Vector4(_rng.randfn(0, 1), _rng.randfn(0, 1), _rng.randfn(0, 1), 0))
	var d := Ray.tangent(s, a, aim + j * (ENEMY_SPREAD * _rng.randfn(0, 1)))
	var t_wall := Ray.cast(s, a, d, Enemy.SIGHT_RANGE + 1.0, colliders)
	var t_hit := minf(
		Ray.hit_sphere(s, a, d, peye, PLAYER_HIT_RADIUS, Enemy.SIGHT_RANGE + 1.0),
		Ray.hit_sphere(s, a, d, KMath.lift(s, main.player.foot(), 0.06), PLAYER_HIT_RADIUS, Enemy.SIGHT_RANGE + 1.0))
	var end_t := minf(t_wall, Ray.max_range(s, Enemy.SIGHT_RANGE + 1.0))
	if t_hit < t_wall:
		end_t = t_hit
		_player_hurt(ENEMY_DAMAGE)
	_add_tracer(s, Ray.point_at(s, a, d, 0.04), Ray.point_at(s, a, d, end_t), Color(1.0, 0.35, 0.3), 0.09)


func _player_hurt(n: int) -> void:
	var player = main.player
	player.health -= n
	_dmg_t = 0.35
	if player.health <= 0:
		_banner_show("you were destroyed  ·  %d kills" % kills)
		kills = 0
		main.enter_region(main.cur, false)


# ---------------------------------------------------------------- enemies

func _enemy_mesh(s: int) -> ArrayMesh:
	if not _enemy_meshes.has(s):
		_enemy_meshes[s] = Builder.build_enemy_mesh(s)
	return _enemy_meshes[s]


## Put an enemy on a random free spot of a visible tile at least min_d away.
func _respawn(e, min_d: float) -> void:
	var st: Dictionary = main.regions[main.cur]
	var world = st.world
	var s: int = st.cfg.s
	var max_d: float = st.cfg.radius - 0.8
	var pfoot: Vector4 = main.player.foot()
	var ids: Array = world.visible_ids
	for attempt in 40:
		var id: int = ids[_rng.randi() % ids.size()]
		if id == 0 and attempt < 30:
			continue  # keep the gate plaza clear
		var local: Vector4 = st.tg.uv_point(_rng.randf_range(0.15, 0.85), _rng.randf_range(0.15, 0.85))
		var frame: Projection = world.frames[id]
		var p: Vector4 = frame * local
		var d := KMath.dist(s, p, pfoot)
		if d < min_d or d > max_d:
			continue
		var dl: Array = Ray.direction_to(s, KMath.ORIGIN, p)
		var g: Projection = KMath.translation(s, Vector3(dl[0].x, 0, dl[0].z).normalized(), dl[1]) \
			* KMath.rot_y(_rng.randf() * TAU)
		e.spawn(s, KMath.reorthonormalize_ground(s, g))
		e.update_near(main.colliders, -2)
		if e._blocking_faces(e.foot()).is_empty():
			return
	e.spawn(s, KMath.translation(s, Vector3.RIGHT, min_d))


func _place_enemy(e) -> void:
	var s: int = e.s
	var g: Projection = e.G
	var tint := Color(1, 1, 1, 0.0)
	if not e.alive():
		var k := clampf(e.dead_timer / SINK_TIME, 0.0, 1.0)
		e.mi.visible = k < 1.0
		g = g * KMath.translation(s, Vector3.UP, -0.16 * k)
		tint = Color(0.1, 0.1, 0.1, 0.6 * k)
	else:
		e.mi.visible = true
		if e.hit_flash > 0.0:
			tint = Color(1, 1, 1, 0.8)
		elif e.state == Enemy.State.FIGHT:
			tint = Color(1.0, 0.2, 0.15, 0.12)
	_set_frame(e.mi, g)
	var mat: ShaderMaterial = e.mi.material_override
	mat.set_shader_parameter("tint", tint)
	if mat.next_pass:
		(mat.next_pass as ShaderMaterial).set_shader_parameter("tint", tint)


func _make_instance(mesh: ArrayMesh, s: int) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16384.0
	var mat := ShaderMaterial.new()
	mat.shader = main.shader
	if s > 0:
		var far := ShaderMaterial.new()
		far.shader = main.far_shader
		mat.next_pass = far
	mi.material_override = mat
	add_child(mi)
	return mi


func _set_frame(mi: MeshInstance3D, f: Projection) -> void:
	var mat: ShaderMaterial = mi.material_override
	mat.set_shader_parameter("tile4", f)
	if mat.next_pass:
		(mat.next_pass as ShaderMaterial).set_shader_parameter("tile4", f)


func _add_tracer(s: int, a: Vector4, b: Vector4, col: Color, life: float) -> void:
	var mesh := Builder.build_tracer_mesh(s, a, b, col)
	var mi: MeshInstance3D
	if _tracer_pool.is_empty():
		mi = _make_instance(mesh, s)
	else:
		mi = _tracer_pool.pop_back()
		mi.mesh = mesh
		mi.visible = true
	var t := {"mi": mi, "frame": Projection.IDENTITY, "life": life}
	_set_frame(mi, t.frame)
	tracers.append(t)


# ---------------------------------------------------------------- HUD

func _build_hud() -> void:
	_hud = CanvasLayer.new()
	add_child(_hud)
	_damage = ColorRect.new()
	_damage.color = Color(0.8, 0.0, 0.0, 0.0)
	_damage.set_anchors_preset(Control.PRESET_FULL_RECT)
	_damage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(_damage)

	_crosshair = _label("+", 28, Control.PRESET_CENTER)
	_hitmark = _label("×", 40, Control.PRESET_CENTER)
	_hitmark.modulate = Color(1, 0.3, 0.2, 0.0)
	_status = _label("", 22, Control.PRESET_BOTTOM_LEFT)
	_status.position += Vector2(16, -44)
	_banner = _label("", 26, Control.PRESET_CENTER_TOP)
	_banner.position.y += 120
	_banner.modulate.a = 0.0

	_gun = Node2D.new()
	_hud.add_child(_gun)
	var body := Polygon2D.new()
	body.polygon = PackedVector2Array([Vector2(-40, 0), Vector2(30, -18), Vector2(70, -10), Vector2(80, 60),
		Vector2(10, 90), Vector2(-60, 90)])
	body.color = Color(0.18, 0.18, 0.22)
	var barrel := Polygon2D.new()
	barrel.polygon = PackedVector2Array([Vector2(-30, -6), Vector2(-120, -70), Vector2(-104, -80), Vector2(-10, -18)])
	barrel.color = Color(0.3, 0.3, 0.36)
	_flash = Polygon2D.new()
	var star := PackedVector2Array()
	for i in 12:
		var r := 34.0 if i % 2 == 0 else 12.0
		star.append(Vector2(-118, -78) + Vector2.from_angle(i * TAU / 12) * r)
	_flash.polygon = star
	_flash.color = Color(1.0, 0.9, 0.5)
	_flash.visible = false
	_gun.add_child(body)
	_gun.add_child(barrel)
	_gun.add_child(_flash)


func _label(text: String, size: int, preset: Control.LayoutPreset) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 5)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(l)
	return l


func _banner_show(text: String) -> void:
	_banner.text = text
	_banner_t = 1.6


func _update_hud(dt: float) -> void:
	_hit_t = maxf(0.0, _hit_t - dt)
	_dmg_t = maxf(0.0, _dmg_t - dt)
	_recoil = maxf(0.0, _recoil - dt * 9.0)
	_banner_t = maxf(0.0, _banner_t - dt)
	_hitmark.modulate.a = _hit_t / 0.15
	_damage.color.a = 0.45 * _dmg_t / 0.35
	_banner.modulate.a = clampf(_banner_t, 0.0, 1.0)
	var size := get_viewport().get_visible_rect().size
	_gun.position = size - Vector2(170, 90) + Vector2(18, 22) * _recoil
	_flash.visible = _recoil > 0.55
	var alive := 0
	for e in enemies:
		if e.alive():
			alive += 1
	_status.text = "♥ %d    kills %d    drones %d" % [maxi(main.player.health, 0), kills, alive]

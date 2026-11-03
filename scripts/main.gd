extends Node3D
## Orchestrates regions, the player and rendering globals.
##
## Controls: click to capture mouse, WASD move, Shift run, Space jump,
## 1/2/3 jump to a region, R respawn, V toggle vsync, F11 or Alt+Enter
## fullscreen, F12 screenshot,
## Esc release mouse. The HUD shows the worst frame of the last 2 seconds.
## Debug CLI (after `--`): --region=N --yaw=DEG --pitch=DEG --walk=SEC
##   --turn=DEG_PER_SEC --frames=N --shot=PATH (saves PNG then quits)
##   --profile (log slow frames + pipeline compiles; summary with --shot)
##   --novsync / --mailbox (vsync mode for profiling)
##   --autofire (hold the trigger) --peace (enemies never fire)
##   --fullscreen (start fullscreen)

const KMath = preload("res://scripts/geometry/kmath.gd")
const Tiling = preload("res://scripts/geometry/tiling.gd")
const TileWorld = preload("res://scripts/world/tile_world.gd")
const Builder = preload("res://scripts/world/region_builder.gd")
const Player = preload("res://scripts/player/player.gd")
const Combat = preload("res://scripts/combat/combat.gd")

const REGIONS := [
	{
		"name": "Hyperbolic plaza", "s": -1, "q": 5, "radius": 4.2, "slots": 2, "floor_div": 8,
		"fog_density": 0.7, "max_dist": 7.0, "height_scale": 1.0, "seed": 101,
		"sky": Color(0.96, 0.82, 0.70), "floor_color": Color(0.86, 0.74, 0.58),
		"palette": [Color(0.85, 0.42, 0.33), Color(0.95, 0.75, 0.40), Color(0.45, 0.62, 0.70), Color(0.92, 0.90, 0.84)],
		"gate_frame": Color(0.35, 0.3, 0.3), "gate_glow": Color(0.55, 0.95, 0.6),
	},
	{
		"name": "Flat garden", "s": 0, "q": 4, "radius": 8.0, "slots": 2, "floor_div": 6,
		"fog_density": 0.38, "max_dist": 14.0, "height_scale": 1.0, "seed": 202,
		"sky": Color(0.78, 0.88, 0.80), "floor_color": Color(0.55, 0.72, 0.48),
		"palette": [Color(0.92, 0.92, 0.88), Color(0.80, 0.55, 0.40), Color(0.50, 0.50, 0.58), Color(0.95, 0.85, 0.55)],
		"gate_frame": Color(0.3, 0.3, 0.35), "gate_glow": Color(0.6, 0.75, 1.0),
	},
	{
		"name": "Spherical moon", "s": 1, "q": 3, "radius": 4.0, "slots": 4, "floor_div": 20,
		"fog_density": 0.15, "max_dist": TAU + 0.3, "height_scale": 0.8, "seed": 303,
		"sky": Color(0.10, 0.10, 0.20), "floor_color": Color(0.62, 0.66, 0.80),
		"palette": [Color(0.85, 0.45, 0.85), Color(0.40, 0.85, 0.90), Color(0.95, 0.95, 1.0), Color(0.55, 0.45, 0.95)],
		"gate_frame": Color(0.9, 0.9, 0.95), "gate_glow": Color(1.0, 0.75, 0.5),
	},
]

var regions: Array = []  ## runtime state per region (lazy)
var cur := -1
var shader: Shader
var far_shader: Shader
var player: Player
var cam: Camera3D
var env: Environment
var hud: Label
var colliders: Array = []  ## blocks of nearby tiles, functionals in centre frame
var coll_ver := 0  ## bumped whenever colliders (or the centre frame) change
var combat: Node3D

var _fog_target := 0.0
var _transition_t := -1.0
var _transition_to := 0
var _args := {}
var _frame := 0
var _worst_frame := 0.0
var _recent_worst := 0.0  ## HUD: worst frame time in the last 2 s
var _recent_worst_until := 0
var _pending: Array = []  ## [dist, tile id] awaiting a mesh, nearest first


func _ready() -> void:
	shader = load("res://shaders/curved.gdshader")
	far_shader = load("res://shaders/curved_far.gdshader")
	for i in REGIONS.size():
		regions.append(null)
	cam = Camera3D.new()
	cam.fov = 80.0
	cam.near = 0.01
	cam.far = 100.0
	add_child(cam)
	cam.make_current()
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(12, 8)
	hud.add_theme_color_override("font_color", Color.WHITE)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_theme_constant_override("outline_size", 4)
	layer.add_child(hud)
	player = Player.new()
	_warm_pipelines()
	combat = Combat.new()
	combat.name = "Combat"
	add_child(combat)
	combat.setup(self)

	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if _args.has("fullscreen"):
		_set_fullscreen(true)
	# Build every region's starting area now (~0.15 s) so the first trip
	# through a gate doesn't stall mid-warp; then start in the chosen one.
	for i in REGIONS.size():
		enter_region(i, false)
	enter_region(int(_args.get("region", "0")), false)
	if _args.has("yaw"):
		player.yaw_by(deg_to_rad(float(_args.yaw)))
	if _args.has("pitch"):
		player.pitch = deg_to_rad(float(_args.pitch))


## Compile every pipeline the game uses at startup, instead of on first use.
## Tile meshes all share one vertex format, so one instance carrying the near
## material plus the S³ far pass covers them. tile4 stays the zero matrix, so
## every vertex collapses to a point and nothing is drawn.
func _warm_pipelines() -> void:
	var cfg: Dictionary = REGIONS[2]
	var tg := Tiling.new(cfg.s, cfg.q)
	var dummy := TileWorld.TileNode.new()
	dummy.generated = true
	var mi := MeshInstance3D.new()
	mi.mesh = Builder.build_mesh(cfg, tg, dummy)
	mi.extra_cull_margin = 16384.0
	var mat := ShaderMaterial.new()
	mat.shader = shader
	var far := ShaderMaterial.new()
	far.shader = far_shader
	mat.next_pass = far
	mi.material_override = mat
	add_child(mi)
	get_tree().create_timer(1.0).timeout.connect(mi.queue_free)


func region_state(i: int) -> Dictionary:
	if regions[i] == null:
		var cfg: Dictionary = REGIONS[i]
		var tg := Tiling.new(cfg.s, cfg.q)
		var root := Node3D.new()
		root.name = "Region%d" % i
		add_child(root)
		var gen := func(n):
			var rng := RandomNumberGenerator.new()
			rng.seed = hash([cfg.seed, n.id])
			Builder.gen_contents(cfg, tg, n, rng)
		var world := TileWorld.new(tg, cfg.radius, gen)
		regions[i] = {"cfg": cfg, "tg": tg, "world": world, "root": root, "inst": {}}
	return regions[i]


func enter_region(i: int, arriving := true) -> void:
	if cur >= 0:
		regions[cur].root.visible = false
	cur = i
	var st := region_state(i)
	var cfg: Dictionary = st.cfg
	st.root.visible = true
	var world: TileWorld = st.world
	world.center = 0
	world.refresh()
	player.reset(cfg.s, PI / 2.0 if arriving else -PI / 2.0)
	_set_sky(cfg.sky)
	RenderingServer.global_shader_parameter_set("curv", float(cfg.s))
	RenderingServer.global_shader_parameter_set("max_dist", cfg.max_dist)
	_fog_target = cfg.fog_density
	if _transition_t < 0.0:
		RenderingServer.global_shader_parameter_set("fog_density", _fog_target)
	sync_world(true)
	combat.on_region_entered()


## Place every visible tile. Meshes for tiles near the player are built now;
## far ones (always at the fog edge) are queued and built under a time budget.
func sync_world(build_all := false) -> void:
	var st: Dictionary = regions[cur]
	var world: TileWorld = st.world
	var inst: Dictionary = st.inst
	var near_r: float = 2.0 * st.tg.circumradius + 0.5
	var seen := {}
	_pending.clear()
	for id in world.visible_ids:
		seen[id] = true
		if not inst.has(id):
			var d := KMath.dist_origin(st.cfg.s, world.frames[id].w)
			if build_all or d < near_r:
				_make_instance(st, id)
			else:
				_pending.append([d, id])
				continue
		_place_instance(st, id)
	for id in inst:
		if not seen.has(id):
			inst[id].visible = false
	_pending.sort_custom(func(a, b): return a[0] < b[0])
	_update_colliders()


func _make_instance(st: Dictionary, id: int) -> void:
	var cfg: Dictionary = st.cfg
	var n = st.world.node(id)
	if n.mesh == null:
		n.mesh = Builder.build_mesh(cfg, st.tg, n)
	var mi := MeshInstance3D.new()
	mi.mesh = n.mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16384.0
	var mat := ShaderMaterial.new()
	mat.shader = shader
	if cfg.s > 0:
		var far := ShaderMaterial.new()
		far.shader = far_shader
		mat.next_pass = far
	mi.material_override = mat
	st.root.add_child(mi)
	st.inst[id] = mi


func _place_instance(st: Dictionary, id: int) -> void:
	var m: MeshInstance3D = st.inst[id]
	var f: Projection = st.world.frames[id]
	m.visible = true
	var mat: ShaderMaterial = m.material_override
	mat.set_shader_parameter("tile4", f)
	if mat.next_pass:
		(mat.next_pass as ShaderMaterial).set_shader_parameter("tile4", f)


func _build_pending(budget_usec: int) -> void:
	var st: Dictionary = regions[cur]
	var t0 := Time.get_ticks_usec()
	while not _pending.is_empty() and Time.get_ticks_usec() - t0 < budget_usec:
		var id: int = _pending.pop_front()[1]
		if not st.inst.has(id):
			_make_instance(st, id)
		_place_instance(st, id)


func _update_colliders() -> void:
	var st: Dictionary = regions[cur]
	var world: TileWorld = st.world
	var s: int = st.cfg.s
	# Shots and enemies need blocks well beyond the player's own tile; the
	# outermost ring (just created, deep in fog) is skipped so it stays lazy.
	var collide_r: float = minf(st.cfg.radius, 3.6)
	colliders = []
	coll_ver += 1
	for id in world.visible_ids:
		var f: Projection = world.frames[id]
		if KMath.dist_origin(s, f.w) > collide_r:
			continue
		var finv := KMath.inverse(s, f)
		for blk in world.node(id).blocks:
			var funcs: Array[Vector4] = []
			for c in blk.funcs:
				funcs.append(KMath.transform_functional(finv, c))
			colliders.append({"funcs": funcs, "h0": blk.h0, "h1": blk.h1, "kind": blk.kind,
				"center": f * blk.center, "reach": blk.reach})


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		player.yaw_by(-event.relative.x * 0.0025)
		player.pitch = clampf(player.pitch - event.relative.y * 0.0025, -1.5, 1.5)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			KEY_1, KEY_2, KEY_3:
				enter_region(event.keycode - KEY_1, false)
			KEY_R:
				enter_region(cur, false)
			KEY_V:
				var on := DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED
				DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED if on else DisplayServer.VSYNC_ENABLED)
				# Without vsync, pace frames at the display's refresh rate.
				Engine.max_fps = roundi(DisplayServer.screen_get_refresh_rate()) if on else 0
			KEY_F11:
				_set_fullscreen(not _is_fullscreen())
			KEY_ENTER, KEY_KP_ENTER:
				if event.alt_pressed:
					_set_fullscreen(not _is_fullscreen())
			KEY_F12:
				_screenshot("user://shot_%d.png" % Time.get_unix_time_from_system())


func _is_fullscreen() -> bool:
	var m := DisplayServer.window_get_mode()
	return m == DisplayServer.WINDOW_MODE_FULLSCREEN or m == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN


func _set_fullscreen(on: bool) -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if on else DisplayServer.WINDOW_MODE_WINDOWED)


func _process(delta: float) -> void:
	_frame += 1
	_recent_worst = delta if Time.get_ticks_msec() > _recent_worst_until or delta > _recent_worst else _recent_worst
	if delta == _recent_worst:
		_recent_worst_until = Time.get_ticks_msec() + 2000
	if _args.has("profile"):
		_profile_frame(delta)
	var st: Dictionary = regions[cur]
	var world: TileWorld = st.world
	var s: int = st.cfg.s

	var move := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): move.z -= 1
	if Input.is_key_pressed(KEY_S): move.z += 1
	if Input.is_key_pressed(KEY_A): move.x -= 1
	if Input.is_key_pressed(KEY_D): move.x += 1
	if _args.has("walk") and _frame * delta < float(_args.walk):
		move.z -= 1
	if _args.has("turn"):
		player.yaw_by(deg_to_rad(float(_args.turn)) * delta)
	var run := Input.is_key_pressed(KEY_SHIFT) or _args.has("walk")
	player.update(delta, move, run, Input.is_key_pressed(KEY_SPACE), colliders, coll_ver)

	# Recentre when the player's foot leaves the centre tile.
	var crossed := false
	for _i in 3:
		var e: int = st.tg.exit_edge(player.foot())
		if e < 0 or world.node(world.center).nb[e] < 0:
			break
		var m := world.step_center(e)
		player.apply_world_change(m)
		combat.on_world_change(m)
		sync_world()
		crossed = true

	# A crossing already spent this frame's budget on the refresh.
	if not crossed:
		_build_pending(4000)
	RenderingServer.global_shader_parameter_set("view4", player.view_matrix())

	if _transition_t < 0.0 and player.on_gate(colliders):
		_transition_t = 0.0
		_transition_to = (cur + 1) % REGIONS.size()
	_update_transition(delta)
	combat.tick(delta)

	hud.text = "%s   %s  {4,%d}\ntile %d   tiles visible %d / generated %d\nheight %.2f   %d fps   worst frame %.0f ms   vsync %s\nclick: mouse look · WASD · Shift run · Space jump · hold LMB fire · 1/2/3 regions · R respawn · V vsync · F11 fullscreen · glowing pad = next region" % [
		st.cfg.name, ["hyperbolic H³", "flat E³", "spherical S³"][s + 1],
		st.cfg.q, world.center, world.visible_ids.size(), world.nodes.size(), player.h, Engine.get_frames_per_second(),
		_recent_worst * 1000.0, "off" if DisplayServer.window_get_vsync_mode() == DisplayServer.VSYNC_DISABLED else "on"]

	if _args.has("shot") and _frame == int(_args.get("frames", "30")):
		_screenshot(_args.shot)
		if _args.has("profile"):
			print("worst frame after warm-up: %.1f ms; pipeline compiles total %s" % [_worst_frame * 1000.0, str(_pipeline_counts())])
		get_tree().quit()


## Gate warp: fog swells, the sky blends into the destination's colour and the
## field of view balloons; the region swaps at the peak, hidden by the fog.
func _update_transition(delta: float) -> void:
	if _transition_t < 0.0:
		return
	var half := 0.45
	var prev := _transition_t
	_transition_t += delta
	if prev < half and _transition_t >= half:
		enter_region(_transition_to, true)
	var t := clampf(_transition_t / (2.0 * half), 0.0, 1.0)
	var swell := sin(PI * t)
	if _transition_t < half:
		var a: Color = REGIONS[cur].sky
		var b: Color = REGIONS[_transition_to].sky
		_set_sky(a.lerp(b, _transition_t / half))
	RenderingServer.global_shader_parameter_set("fog_density", lerpf(_fog_target, 12.0, swell))
	cam.fov = 80.0 + 45.0 * swell
	if _transition_t >= 2.0 * half:
		_transition_t = -1.0
		cam.fov = 80.0
		RenderingServer.global_shader_parameter_set("fog_density", _fog_target)


func _set_sky(c: Color) -> void:
	env.background_color = c
	RenderingServer.global_shader_parameter_set("fog_color", Vector3(c.r, c.g, c.b))


const PIPELINE_MONITORS := {
	"canvas": Performance.PIPELINE_COMPILATIONS_CANVAS,
	"mesh": Performance.PIPELINE_COMPILATIONS_MESH,
	"surface": Performance.PIPELINE_COMPILATIONS_SURFACE,
	"draw": Performance.PIPELINE_COMPILATIONS_DRAW,
	"specialization": Performance.PIPELINE_COMPILATIONS_SPECIALIZATION,
}
var _prev_pipelines := {}


func _pipeline_counts() -> Dictionary:
	var d := {}
	for k in PIPELINE_MONITORS:
		d[k] = int(Performance.get_monitor(PIPELINE_MONITORS[k]))
	return d


## --profile: track the worst frame and report pipeline compiles that
## happened around each slow frame (> 30 ms).
func _profile_frame(delta: float) -> void:
	var now := _pipeline_counts()
	if _frame > 30:
		_worst_frame = maxf(_worst_frame, delta)
	var diff := {}
	for k in now:
		var dk: int = now[k] - _prev_pipelines.get(k, 0)
		if dk != 0:
			diff[k] = dk
	if _frame == 1 and _args.has("novsync"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 60
	if _frame == 1 and _args.has("mailbox"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_MAILBOX)
		print("vsync mode now: ", DisplayServer.window_get_vsync_mode())
	if _frame == 1:
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	if _frame > 1 and (delta > 0.03 or not diff.is_empty()):
		var vp := get_viewport().get_viewport_rid()
		print("frame %d  %.1f ms  new pipelines %s  render cpu %.1f gpu %.1f  process %.1f  physics %.1f" % [
			_frame, delta * 1000.0, str(diff),
			RenderingServer.viewport_get_measured_render_time_cpu(vp),
			RenderingServer.viewport_get_measured_render_time_gpu(vp),
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0])
	_prev_pipelines = now


func _screenshot(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("screenshot saved: ", ProjectSettings.globalize_path(path))

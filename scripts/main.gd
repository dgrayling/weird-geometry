extends Node3D
## Orchestrates regions, the player and rendering globals.
##
## Controls: click to capture mouse, WASD move, Shift run, Space jump,
## 1/2/3 jump to a region, R respawn, F12 screenshot, Esc release mouse.
## Debug CLI (after `--`): --region=N --yaw=DEG --pitch=DEG --walk=SEC
##   --turn=DEG_PER_SEC --frames=N --shot=PATH (saves PNG then quits)

const KMath = preload("res://scripts/geometry/kmath.gd")
const Tiling = preload("res://scripts/geometry/tiling.gd")
const TileWorld = preload("res://scripts/world/tile_world.gd")
const Builder = preload("res://scripts/world/region_builder.gd")
const Player = preload("res://scripts/player/player.gd")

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
var colliders: Array = []  ## blocks near the player, functionals in centre frame

var _fog_target := 0.0
var _transition_t := -1.0
var _transition_to := 0
var _args := {}
var _frame := 0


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

	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	enter_region(int(_args.get("region", "0")), false)
	if _args.has("yaw"):
		player.yaw_by(deg_to_rad(float(_args.yaw)))
	if _args.has("pitch"):
		player.pitch = deg_to_rad(float(_args.pitch))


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
	var sky: Color = cfg.sky
	env.background_color = sky
	RenderingServer.global_shader_parameter_set("curv", float(cfg.s))
	RenderingServer.global_shader_parameter_set("max_dist", cfg.max_dist)
	RenderingServer.global_shader_parameter_set("fog_color", Vector3(sky.r, sky.g, sky.b))
	_fog_target = cfg.fog_density
	if _transition_t < 0.0:
		RenderingServer.global_shader_parameter_set("fog_density", _fog_target)
	sync_world()


func sync_world() -> void:
	var st: Dictionary = regions[cur]
	var world: TileWorld = st.world
	var cfg: Dictionary = st.cfg
	var inst: Dictionary = st.inst
	var seen := {}
	for id in world.visible_ids:
		seen[id] = true
		var n = world.node(id)
		if not inst.has(id):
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
			inst[id] = mi
		var m: MeshInstance3D = inst[id]
		m.visible = true
		var mat2: ShaderMaterial = m.material_override
		mat2.set_shader_parameter("tile4", world.frames[id])
		if mat2.next_pass:
			(mat2.next_pass as ShaderMaterial).set_shader_parameter("tile4", world.frames[id])
	for id in inst:
		if not seen.has(id):
			inst[id].visible = false
	_update_colliders()


func _update_colliders() -> void:
	var st: Dictionary = regions[cur]
	var world: TileWorld = st.world
	var s: int = st.cfg.s
	var near_r: float = 2.0 * st.tg.circumradius + 0.2
	colliders = []
	for id in world.visible_ids:
		var f: Projection = world.frames[id]
		if KMath.dist_origin(s, f.w) > near_r:
			continue
		var finv := KMath.inverse(s, f)
		for blk in world.node(id).blocks:
			var funcs: Array[Vector4] = []
			for c in blk.funcs:
				funcs.append(KMath.transform_functional(finv, c))
			colliders.append({"funcs": funcs, "h0": blk.h0, "h1": blk.h1, "kind": blk.kind})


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
			KEY_F12:
				_screenshot("user://shot_%d.png" % Time.get_unix_time_from_system())


func _process(delta: float) -> void:
	_frame += 1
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
	player.update(delta, move, run, Input.is_key_pressed(KEY_SPACE), colliders)

	# Recentre when the player's foot leaves the centre tile.
	for _i in 3:
		var e: int = st.tg.exit_edge(player.foot())
		if e < 0 or world.node(world.center).nb[e] < 0:
			break
		player.apply_world_change(world.step_center(e))
		sync_world()

	RenderingServer.global_shader_parameter_set("view4", player.view_matrix())

	if _transition_t < 0.0 and player.on_gate(colliders):
		_transition_t = 0.0
		_transition_to = (cur + 1) % REGIONS.size()
	_update_transition(delta)

	hud.text = "%s   %s  {4,%d}\ntile %d   tiles visible %d / generated %d\nheight %.2f   %d fps\nclick: mouse look · WASD · Shift run · Space jump · 1/2/3 regions · R respawn · step on the glowing pad" % [
		st.cfg.name, ["hyperbolic H³", "flat E³", "spherical S³"][s + 1],
		st.cfg.q, world.center, world.visible_ids.size(), world.nodes.size(), player.h, Engine.get_frames_per_second()]

	if _args.has("shot") and _frame == int(_args.get("frames", "30")):
		_screenshot(_args.shot)
		get_tree().quit()


func _update_transition(delta: float) -> void:
	if _transition_t < 0.0:
		return
	var half := 0.45
	var prev := _transition_t
	_transition_t += delta
	var fog: float
	if _transition_t < half:
		fog = lerpf(_fog_target, 12.0, _transition_t / half)
	else:
		if prev < half:
			enter_region(_transition_to, true)
		fog = lerpf(12.0, _fog_target, clampf((_transition_t - half) / half, 0.0, 1.0))
		if _transition_t >= 2.0 * half:
			_transition_t = -1.0
			fog = _fog_target
	RenderingServer.global_shader_parameter_set("fog_density", fog)


func _screenshot(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("screenshot saved: ", ProjectSettings.globalize_path(path))

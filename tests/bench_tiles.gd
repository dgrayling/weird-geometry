extends SceneTree
## Run: godot --headless --path . -s tests/bench_tiles.gd
const Main = preload("res://scripts/main.gd")
const Tiling = preload("res://scripts/geometry/tiling.gd")
const TileWorld = preload("res://scripts/world/tile_world.gd")
const Builder = preload("res://scripts/world/region_builder.gd")

func _init() -> void:
	for cfg in Main.REGIONS:
		var tg := Tiling.new(cfg.s, cfg.q)
		var gen := func(n):
			var rng := RandomNumberGenerator.new()
			rng.seed = hash([cfg.seed, n.id])
			Builder.gen_contents(cfg, tg, n, rng)
		var t0 := Time.get_ticks_usec()
		var w := TileWorld.new(tg, cfg.radius, gen)
		var t1 := Time.get_ticks_usec()
		for id in w.visible_ids:
			w.node(id).mesh = Builder.build_mesh(cfg, tg, w.node(id))
		var t2 := Time.get_ticks_usec()
		var steps := 0
		var worst := 0
		for i in 12:
			var a := Time.get_ticks_usec()
			w.step_center([0, 1, 0, 1, 0, 0, 1, 1, 0, 3, 0, 0][i])
			worst = max(worst, Time.get_ticks_usec() - a)
			steps += 1
		print("%s: init %.1fms, %d meshes %.1fms (%.2fms each), worst refresh %.1fms" % [
			cfg.name, (t1 - t0) / 1000.0, w.visible_ids.size(), (t2 - t1) / 1000.0,
			(t2 - t1) / 1000.0 / w.visible_ids.size(), worst / 1000.0])
	quit()

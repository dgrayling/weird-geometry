extends RefCounted
## Procedural tile contents + baking tile meshes in tile-local 4D coordinates.
## Mesh layout: VERTEX = p.xyz, UV2 = (p.w, kind), UV = surface coords, COLOR.
## kind: 0 floor, 1 block, 2 glowing gate.

const KMath = preload("res://scripts/geometry/kmath.gd")
const Tiling = preload("res://scripts/geometry/tiling.gd")

const KIND_FLOOR := 0
const KIND_BLOCK := 1
const KIND_GATE := 2

const SIDE_SHADE := [0.86, 0.72, 0.62, 0.78]


## Block footprint is the geodesic quad spanned by uv rect (u0, v0, u1, v1).
static func make_block(tg: Tiling, rect: Vector4, h0: float, h1: float, color: Color, kind := "solid") -> Dictionary:
	var c: Array[Vector4] = [
		tg.uv_point(rect.x, rect.y), tg.uv_point(rect.z, rect.y),
		tg.uv_point(rect.z, rect.w), tg.uv_point(rect.x, rect.w),
	]
	var mid := tg.uv_point((rect.x + rect.z) * 0.5, (rect.y + rect.w) * 0.5)
	var funcs: Array[Vector4] = []
	for i in 4:
		var f := KMath.vertical_plane(tg.s, c[i], c[(i + 1) % 4])
		if f.dot(mid) > 0.0:
			f = -f
		funcs.append(f)
	var reach := 0.0
	for p in c:
		reach = maxf(reach, KMath.dist(tg.s, mid, p))
	return {"kind": kind, "rect": rect, "h0": h0, "h1": h1, "color": color, "corners": c, "funcs": funcs,
		"center": mid, "reach": reach}


static func gen_contents(cfg: Dictionary, tg: Tiling, node, rng: RandomNumberGenerator) -> void:
	var pal: Array = cfg.palette
	var fc: Color = cfg.floor_color
	node.color = fc.lightened(rng.randf_range(-0.06, 0.1)) if node.id % 2 == 0 else fc.darkened(rng.randf_range(0.0, 0.12))
	node.blocks = []
	if node.id == 0:
		_add_gate(cfg, tg, node)
		return
	var n: int = cfg.slots
	var hs: float = cfg.height_scale
	for a in n:
		for b in n:
			var u0 := float(a) / n
			var v0 := float(b) / n
			var w := 1.0 / n
			var r := rng.randf()
			var col: Color = pal[rng.randi() % pal.size()]
			if r < 0.16:  # pillar
				var sz := rng.randf_range(0.18, 0.34) * w
				var cu := u0 + w * 0.5
				var cv := v0 + w * 0.5
				node.blocks.append(make_block(tg, Vector4(cu - sz, cv - sz, cu + sz, cv + sz), 0.0, rng.randf_range(0.3, 0.9) * hs, col))
			elif r < 0.28:  # low platform
				var m := rng.randf_range(0.08, 0.2) * w
				node.blocks.append(make_block(tg, Vector4(u0 + m, v0 + m, u0 + w - m, v0 + w - m), 0.0, rng.randf_range(0.03, 0.12) * hs, col))
			elif r < 0.40:  # wall along a slot edge
				var t := 0.06 * w
				if rng.randf() < 0.5:
					node.blocks.append(make_block(tg, Vector4(u0, v0, u0 + w, v0 + t), 0.0, rng.randf_range(0.22, 0.45) * hs, col))
				else:
					node.blocks.append(make_block(tg, Vector4(u0, v0, u0 + t, v0 + w), 0.0, rng.randf_range(0.22, 0.45) * hs, col))
			elif r < 0.46:  # arch
				var t := 0.12 * w
				var lo := v0 + 0.15 * w
				var hi := v0 + 0.85 * w
				var cu := u0 + 0.5 * w
				var ht := rng.randf_range(0.3, 0.5) * hs
				node.blocks.append(make_block(tg, Vector4(cu - t, lo, cu + t, lo + 2 * t), 0.0, ht, col))
				node.blocks.append(make_block(tg, Vector4(cu - t, hi - 2 * t, cu + t, hi), 0.0, ht, col))
				node.blocks.append(make_block(tg, Vector4(cu - t, lo, cu + t, hi), ht, ht + 0.06 * hs, col.lightened(0.2)))
			elif r < 0.50:  # floating cube
				var sz := 0.15 * w
				var cu := u0 + w * 0.5
				var cv := v0 + w * 0.5
				var hb := rng.randf_range(0.25, 0.6) * hs
				node.blocks.append(make_block(tg, Vector4(cu - sz, cv - sz, cu + sz, cv + sz), hb, hb + 2 * sz * 1.2, col.lightened(0.3)))


static func _add_gate(cfg: Dictionary, tg: Tiling, node) -> void:
	var hs: float = cfg.height_scale
	var pc: Color = cfg.gate_frame
	var glow: Color = cfg.gate_glow
	node.blocks.append(make_block(tg, Vector4(0.74, 0.40, 0.84, 0.60), 0.0, 0.004, glow, "gate"))
	node.blocks.append(make_block(tg, Vector4(0.75, 0.33, 0.83, 0.40), 0.0, 0.36 * hs, pc))
	node.blocks.append(make_block(tg, Vector4(0.75, 0.60, 0.83, 0.67), 0.0, 0.36 * hs, pc))
	node.blocks.append(make_block(tg, Vector4(0.75, 0.33, 0.83, 0.67), 0.36 * hs, 0.42 * hs, pc.lightened(0.15)))


class MeshBuf:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var colors := PackedColorArray()
	var idx := PackedInt32Array()

	func add_grid(nu: int, nv: int, pos: Callable, uvf: Callable, color: Color, kind: int) -> void:
		var base := verts.size()
		for j in nv + 1:
			for i in nu + 1:
				var u := float(i) / nu
				var v := float(j) / nv
				var p: Vector4 = pos.call(u, v)
				verts.append(Vector3(p.x, p.y, p.z))
				uv2s.append(Vector2(p.w, kind))
				uvs.append(uvf.call(u, v))
				colors.append(color)
		for j in nv:
			for i in nu:
				var a := base + j * (nu + 1) + i
				var b := a + 1
				var c := a + nu + 1
				var d := c + 1
				idx.append_array([a, b, d, a, d, c])

	func to_mesh() -> ArrayMesh:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_TEX_UV] = uvs
		arr[Mesh.ARRAY_TEX_UV2] = uv2s
		arr[Mesh.ARRAY_COLOR] = colors
		arr[Mesh.ARRAY_INDEX] = idx
		var m := ArrayMesh.new()
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		m.custom_aabb = AABB(Vector3(-1e4, -1e4, -1e4), Vector3(2e4, 2e4, 2e4))
		return m


static func build_mesh(cfg: Dictionary, tg: Tiling, node) -> ArrayMesh:
	var s := tg.s
	var buf := MeshBuf.new()
	var nd: int = cfg.floor_div
	buf.add_grid(nd, nd, func(u, v): return tg.uv_point(u, v), func(u, v): return Vector2(u, v), node.color, KIND_FLOOR)

	for blk in node.blocks:
		add_prism(buf, s, blk.corners, blk.h0, blk.h1, blk.color, KIND_GATE if blk.kind == "gate" else KIND_BLOCK)
	return buf.to_mesh()


## A prism: footprint quad c (4 ground points, in order) extruded from h0 to h1.
static func add_prism(buf: MeshBuf, s: int, c: Array, h0: float, h1: float, col: Color, kind: int) -> void:
	var hn := clampi(ceili((h1 - h0) / 0.08), 1, 8)
	for i in 4:
		var a: Vector4 = c[i]
		var b: Vector4 = c[(i + 1) % 4]
		var en := clampi(ceili(KMath.dist(s, a, b) / 0.08), 1, 8)
		buf.add_grid(en, hn,
			func(t, hh): return KMath.lift(s, KMath.normalize_point(s, a.lerp(b, t)), lerpf(h0, h1, hh)),
			func(t, hh): return Vector2(t, hh),
			col * SIDE_SHADE[i] if kind != KIND_GATE else col, kind)
	var rn := clampi(ceili(KMath.dist(s, c[0], c[1]) / 0.08), 1, 8)
	var rm := clampi(ceili(KMath.dist(s, c[1], c[2]) / 0.08), 1, 8)
	var quad := func(u, v, hh):
		var p: Vector4 = c[0] * ((1.0 - u) * (1.0 - v)) + c[1] * (u * (1.0 - v)) + c[2] * (u * v) + c[3] * ((1.0 - u) * v)
		return KMath.lift(s, KMath.normalize_point(s, p), hh)
	buf.add_grid(rn, rm, func(u, v): return quad.call(u, v, h1), func(u, v): return Vector2(u, v), col, kind)
	if h0 > 0.005:
		buf.add_grid(rn, rm, func(u, v): return quad.call(u, v, h0), func(u, v): return Vector2(u, v), col * 0.5, kind)


## Footprint from a rectangle in the local frame's Klein/affine coordinates.
static func local_rect(s: int, x0: float, z0: float, x1: float, z1: float) -> Array:
	return [
		KMath.normalize_point(s, Vector4(x0, 0, z0, 1)), KMath.normalize_point(s, Vector4(x1, 0, z0, 1)),
		KMath.normalize_point(s, Vector4(x1, 0, z1, 1)), KMath.normalize_point(s, Vector4(x0, 0, z1, 1)),
	]


## Enemy drone in its own frame: -z is forward. Eye glows (gate kind).
static func build_enemy_mesh(s: int) -> ArrayMesh:
	var buf := MeshBuf.new()
	var body := Color(0.32, 0.30, 0.36)
	var head := Color(0.62, 0.60, 0.66)
	add_prism(buf, s, local_rect(s, -0.024, -0.016, 0.024, 0.016), 0.0, 0.10, body, KIND_BLOCK)
	add_prism(buf, s, local_rect(s, -0.034, -0.012, 0.034, 0.012), 0.07, 0.095, body.lightened(0.15), KIND_BLOCK)
	add_prism(buf, s, local_rect(s, -0.022, -0.022, 0.022, 0.022), 0.105, 0.15, head, KIND_BLOCK)
	add_prism(buf, s, local_rect(s, -0.017, -0.027, 0.017, -0.021), 0.118, 0.134, Color(1.0, 0.25, 0.2), KIND_GATE)
	add_prism(buf, s, local_rect(s, 0.034, -0.065, 0.044, -0.005), 0.072, 0.086, Color(0.12, 0.12, 0.14), KIND_BLOCK)
	return buf.to_mesh()


## A thin glowing ribbon along the geodesic from a to b (centre coordinates),
## doubled with a vertical and a sideways offset so it reads from any angle.
static func build_tracer_mesh(s: int, a: Vector4, b: Vector4, col: Color) -> ArrayMesh:
	var buf := MeshBuf.new()
	var w := 0.0035
	var d := b - a
	var side := Vector4(d.z, 0.0, -d.x, 0.0)
	side = side / maxf(Vector3(side.x, side.y, side.z).length(), 1e-9) * w
	var up := Vector4(0, w, 0, 0)
	for off in [up, side]:
		var a0 := KMath.normalize_point(s, a - off)
		var a1 := KMath.normalize_point(s, a + off)
		var b0 := KMath.normalize_point(s, b - off)
		var b1 := KMath.normalize_point(s, b + off)
		buf.add_grid(12, 1,
			func(t, k): return KMath.normalize_point(s, (a0.lerp(b0, t)).lerp(a1.lerp(b1, t), k)),
			func(t, k): return Vector2(t, k), col, KIND_GATE)
	return buf.to_mesh()

extends RefCounted
## A lazily generated graph of ground tiles for one region.
##
## Tiles are graph nodes linked across their 4 edges. Positions are never
## stored globally: on each recentre, frames of nearby tiles are recomputed
## relative to the current centre tile by composing exact link matrices, so
## numbers stay small even deep in hyperbolic space.

const KMath = preload("res://scripts/geometry/kmath.gd")
const Tiling = preload("res://scripts/geometry/tiling.gd")


class TileNode:
	var id: int
	var nb: Array[int] = [-1, -1, -1, -1]
	var nbk: Array[int] = [0, 0, 0, 0]
	var blocks: Array = []  ## Array of Dictionaries, see region_builder
	var color := Color.WHITE
	var mesh: ArrayMesh = null
	var generated := false  ## contents filled (lazily, see node())


var geom: Tiling
var s: int
var nodes: Array[TileNode] = []
var center := 0
var frames := {}  ## id -> Projection (tile frame -> centre frame), visible + margin
var visible_ids: Array[int] = []
var radius: float
var margin_tiles := 2.0  ## link-walk margin beyond radius, in circumradii (dedupe safety)
var on_new_tile: Callable  ## func(node: TileNode) to fill contents; called lazily


func _init(geom_: Tiling, radius_: float, new_tile_cb: Callable) -> void:
	geom = geom_
	s = geom.s
	radius = radius_
	on_new_tile = new_tile_cb
	_new_node()
	refresh()


func _new_node() -> TileNode:
	var n := TileNode.new()
	n.id = nodes.size()
	nodes.append(n)
	return n


## The tile with its contents. Contents are generated on first access, so
## tiles created at the fog edge cost nothing until they are meshed.
func node(id: int) -> TileNode:
	var n := nodes[id]
	if not n.generated:
		n.generated = true
		on_new_tile.call(n)
	return n


## Move the centre across edge i of the current centre tile.
## Returns the matrix M such that new_coords = M * old_coords.
func step_center(i: int) -> Projection:
	var c := nodes[center]
	var m := geom.link(i, c.nbk[i])
	center = c.nb[i]
	refresh()
	return KMath.inverse(s, m)


func _cell_key(p: Vector4) -> Vector3i:
	var h := geom.apothem
	return Vector3i(roundi(p.x / h), roundi(p.z / h), roundi(p.w / h))


func refresh() -> void:
	frames = {center: Projection.IDENTITY}
	var dists := {center: 0.0}
	var margin := margin_tiles * geom.circumradius
	# Phase 1: walk existing links.
	var queue: Array[int] = [center]
	var qi := 0
	while qi < queue.size():
		var id := queue[qi]
		qi += 1
		var n := nodes[id]
		for i in 4:
			var m := n.nb[i]
			if m < 0 or frames.has(m):
				continue
			var f: Projection = frames[id] * geom.link(i, n.nbk[i])
			var d := KMath.dist_origin(s, f.w)
			if d <= radius + margin:
				frames[m] = f
				dists[m] = d
				queue.append(m)

	# Spatial hash of known tile centres for dedupe.
	var grid := {}
	for id in frames:
		var key := _cell_key(frames[id].w)
		if not grid.has(key):
			grid[key] = []
		grid[key].append(id)

	# Phase 2: fill missing links for tiles inside the radius.
	queue = []
	for id in frames:
		if dists[id] <= radius:
			queue.append(id)
	qi = 0
	var tol := 0.25 * geom.apothem
	while qi < queue.size():
		var id := queue[qi]
		qi += 1
		var n := nodes[id]
		for i in 4:
			if n.nb[i] >= 0:
				continue
			var f: Projection = frames[id] * geom.link(i, 0)
			var c := f.w
			var d := KMath.dist_origin(s, c)
			var found := -1
			var key := _cell_key(c)
			for dx in range(-1, 2):
				for dy in range(-1, 2):
					for dz in range(-1, 2):
						var k2 := key + Vector3i(dx, dy, dz)
						if grid.has(k2):
							for other in grid[k2]:
								if KMath.dist(s, frames[other].w, c) < tol:
									found = other
			if found >= 0:
				_link_existing(id, i, found)
			elif d <= radius:
				var nn := _new_node()
				n.nb[i] = nn.id
				n.nbk[i] = 0
				nn.nb[2] = id
				nn.nbk[2] = (2 - i + 4) % 4
				frames[nn.id] = f
				dists[nn.id] = d
				if not grid.has(key):
					grid[key] = []
				grid[key].append(nn.id)
				queue.append(nn.id)

	visible_ids = []
	for id in frames:
		if dists[id] <= radius:
			visible_ids.append(id)


func _link_existing(a: int, i: int, b: int) -> void:
	var fa: Projection = frames[a]
	var fb: Projection = frames[b]
	var best_k := 0
	var best := INF
	for k in 4:
		var e := KMath.matrix_diff(fa * geom.link(i, k), fb)
		if e < best:
			best = e
			best_k = k
	var na := nodes[a]
	var nb_ := nodes[b]
	var j := (2 - best_k + 4) % 4
	na.nb[i] = b
	na.nbk[i] = best_k
	if nb_.nb[j] >= 0 and nb_.nb[j] != a:
		push_warning("tile link conflict %d/%d" % [b, j])
	nb_.nb[j] = a
	nb_.nbk[j] = (2 - i + 4) % 4

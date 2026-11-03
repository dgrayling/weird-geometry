extends RefCounted
## Geometry of a regular {4,q} square tiling of the ground plane y = 0.
## q = 3 lives on a great sphere of S³, q = 4 is flat, q >= 5 is hyperbolic.
##
## Tile-local frame: tile centre at the origin. Edge i has its midpoint in
## direction angle i·90° (direction(θ) = rot_y(θ)·(+x)). Corner j sits at
## angle 45° + j·90°, so edge i joins corner (i-1)%4 and corner i.
## The neighbour across edge i, rotated by k quarter turns, has frame
## L(i,k) = rot_y(i·90°) · T(+x, 2·apothem) · rot_y(k·90°).

const KMath = preload("res://scripts/geometry/kmath.gd")

var s: int
var q: int
var apothem: float
var circumradius: float
var corners: Array[Vector4] = []
var edge_funcs: Array[Vector4] = []  ## tile-local, interior is negative
var _links: Array = []  ## [i][k] -> Projection


func _init(curv_sign: int, q_: int, euclid_apothem := 0.53) -> void:
	s = curv_sign
	q = q_
	var c := sqrt(2.0) * cos(PI / q)
	var cr := 1.0 / tan(PI / q)
	if s < 0:
		apothem = acosh(c)
		circumradius = acosh(cr)
	elif s > 0:
		apothem = acos(c)
		circumradius = acos(cr)
	else:
		apothem = euclid_apothem
		circumradius = euclid_apothem * sqrt(2.0)

	for j in 4:
		var th := PI / 4.0 + j * PI / 2.0
		var sn := KMath.sin_k(s, circumradius)
		corners.append(Vector4(sn * cos(th), 0.0, -sn * sin(th), KMath.cos_k(s, circumradius)))
	for i in 4:
		var f := KMath.vertical_plane(s, corners[(i + 3) % 4], corners[i])
		if f.dot(KMath.ORIGIN) > 0.0:
			f = -f
		edge_funcs.append(f)

	var step := KMath.translation(s, Vector3.RIGHT, 2.0 * apothem)
	for i in 4:
		var row: Array[Projection] = []
		for k in 4:
			row.append(KMath.rot_y(i * PI / 2.0) * step * KMath.rot_y(k * PI / 2.0))
		_links.append(row)


func link(i: int, k: int) -> Projection:
	return _links[i][k]


static func direction(theta: float) -> Vector3:
	return Vector3(cos(theta), 0.0, -sin(theta))


## Point of the tile at parameters (u,v) in [0,1]²; u runs toward +x, v toward -z.
## Projective bilinear blend, so u=const and v=const curves are geodesics.
func uv_point(u: float, v: float) -> Vector4:
	var p := corners[2] * ((1.0 - u) * (1.0 - v)) + corners[3] * (u * (1.0 - v)) \
		+ corners[0] * (u * v) + corners[1] * ((1.0 - u) * v)
	return KMath.normalize_point(s, p)


## Index of the edge the point has crossed most, or -1 if inside the tile.
func exit_edge(p: Vector4) -> int:
	var best := -1
	var best_v := 0.0
	for i in 4:
		var v := edge_funcs[i].dot(p)
		if v > best_v:
			best_v = v
			best = i
	return best

extends RefCounted
## Unified math for constant-curvature 3D spaces embedded in R^4.
##
## `s` is the curvature sign:
##   +1  spherical  : points on the unit 3-sphere  x²+y²+z²+w² = 1
##   -1  hyperbolic : points on the hyperboloid    x²+y²+z²-w² = -1, w > 0
##    0  euclidean  : affine points with w = 1
##
## Isometries are 4x4 matrices (Godot `Projection`), acting on column vectors.
## The ground plane of every region is the totally geodesic plane y = 0.
## Planes are stored as covectors c (linear functionals p -> c·p); when
## normalized (see normalize_functional) c·p equals sin_k(signed distance).

const ORIGIN := Vector4(0, 0, 0, 1)
const E_Y := Vector4(0, 1, 0, 0)


static func cos_k(s: int, d: float) -> float:
	if s > 0:
		return cos(d)
	if s < 0:
		return cosh(d)
	return 1.0


static func sin_k(s: int, d: float) -> float:
	if s > 0:
		return sin(d)
	if s < 0:
		return sinh(d)
	return d


static func asin_k(s: int, x: float) -> float:
	if s > 0:
		return asin(clampf(x, -1.0, 1.0))
	if s < 0:
		return asinh(x)
	return x


## Bilinear form restricted so that tangent vectors get their true length.
static func dot_k(s: int, a: Vector4, b: Vector4) -> float:
	return a.x * b.x + a.y * b.y + a.z * b.z + s * a.w * b.w


static func normalize_point(s: int, p: Vector4) -> Vector4:
	if s > 0:
		return p / p.length()
	if s < 0:
		var n2 := p.w * p.w - (p.x * p.x + p.y * p.y + p.z * p.z)
		var r := p / sqrt(maxf(n2, 1e-12))
		return r if r.w > 0.0 else -r
	return p / p.w


static func dist(s: int, a: Vector4, b: Vector4) -> float:
	if s > 0:
		return acos(clampf(a.dot(b), -1.0, 1.0))
	if s < 0:
		return acosh(maxf(1.0, a.w * b.w - (a.x * b.x + a.y * b.y + a.z * b.z)))
	var ea := Vector3(a.x, a.y, a.z) / a.w
	var eb := Vector3(b.x, b.y, b.z) / b.w
	return ea.distance_to(eb)


static func dist_origin(s: int, p: Vector4) -> float:
	return dist(s, ORIGIN, p)


## Isometry translating the origin by distance d along unit direction u.
static func translation(s: int, u: Vector3, d: float) -> Projection:
	var c := cos_k(s, d)
	var sn := sin_k(s, d)
	var cols: Array[Vector4] = []
	for j in 3:
		var uj := u[j]
		var e := Vector3.ZERO
		e[j] = 1.0
		var v := e + (c - 1.0) * uj * u
		cols.append(Vector4(v.x, v.y, v.z, -s * sn * uj))
	cols.append(Vector4(sn * u.x, sn * u.y, sn * u.z, c))
	return Projection(cols[0], cols[1], cols[2], cols[3])


static func rot_y(theta: float) -> Projection:
	return Projection(Transform3D(Basis(Vector3.UP, theta), Vector3.ZERO))


static func rot_x(theta: float) -> Projection:
	return Projection(Transform3D(Basis(Vector3.RIGHT, theta), Vector3.ZERO))


## Inverse of an isometry. Exact (J Mᵀ J) for curved spaces.
static func inverse(s: int, m: Projection) -> Projection:
	if s == 0:
		return m.inverse()
	var cols: Array[Vector4] = []
	for c in 4:
		var col := Vector4()
		for r in 4:
			var v: float = m[r][c]
			if (r == 3) != (c == 3):
				v *= s
			col[r] = v
		cols.append(col)
	return Projection(cols[0], cols[1], cols[2], cols[3])


## Gram–Schmidt under the k-form so drift never accumulates.
static func reorthonormalize(s: int, m: Projection) -> Projection:
	var p := normalize_point(s, m.w)
	var e: Array[Vector4] = [m.x, m.y, m.z]
	for i in 3:
		var v := e[i]
		if s != 0:
			v -= p * (dot_k(s, v, p) / float(s))
		else:
			v.w = 0.0
		for j in i:
			v -= e[j] * dot_k(s, v, e[j])
		v /= sqrt(maxf(dot_k(s, v, v), 1e-20))
		e[i] = v
	return Projection(e[0], e[1], e[2], p)


## Reorthonormalize an isometry that must preserve the ground plane y = 0.
static func reorthonormalize_ground(s: int, m: Projection) -> Projection:
	var x := m.x
	var z := m.z
	var p := m.w
	x.y = 0.0
	z.y = 0.0
	p.y = 0.0
	return reorthonormalize(s, Projection(x, E_Y, z, p))


## Lift a point on the ground plane to signed height h along the plane normal.
static func lift(s: int, p: Vector4, h: float) -> Vector4:
	return p * cos_k(s, h) + E_Y * sin_k(s, h)


## Signed geodesic height of point p above the ground plane.
static func height_of(s: int, p: Vector4) -> float:
	return asin_k(s, p.y / (p.w if s == 0 else 1.0))


## Covector of the vertical geodesic plane through ground points a and b.
static func vertical_plane(s: int, a: Vector4, b: Vector4) -> Vector4:
	var A := Vector3(a.x, a.z, a.w)
	var B := Vector3(b.x, b.z, b.w)
	var X := A.cross(B)
	return normalize_functional(s, Vector4(X.x, 0.0, X.y, X.z))


static func normalize_functional(s: int, c: Vector4) -> Vector4:
	var n2 := c.x * c.x + c.y * c.y + c.z * c.z + s * c.w * c.w
	return c / sqrt(maxf(n2, 1e-20))


## Express functional c (defined in a frame) in the parent frame, given the
## frame's matrix m (frame -> parent) and its inverse.
static func transform_functional(m_inv: Projection, c: Vector4) -> Vector4:
	return Vector4(m_inv.x.dot(c), m_inv.y.dot(c), m_inv.z.dot(c), m_inv.w.dot(c))


static func matrix_diff(a: Projection, b: Projection) -> float:
	return (a.x - b.x).length() + (a.y - b.y).length() + (a.z - b.z).length() + (a.w - b.w).length()

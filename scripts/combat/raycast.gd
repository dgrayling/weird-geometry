extends RefCounted
## Geodesic rays in constant-curvature space.
##
## A ray starts at point P0 (on the model) with unit tangent D (dot_k(D,D)=1,
## dot_k(D,P0)=0). Its point at distance t is  cos_k(t)·P0 + sin_k(t)·D.
## Using τ = tan_k(t) = sin_k/cos_k, every point is ∝ P0 + τ·D, so a geodesic
## plane (linear functional f) is crossed where f·P0 + τ·f·D = 0. That makes
## ray-vs-wall tests exact and cheap. Valid while cos_k(t) > 0, i.e. always in
## H³/E³ and for t < π/2 in S³ (shot range is capped there).

const KMath = preload("res://scripts/geometry/kmath.gd")


static func point_at(s: int, p0: Vector4, d: Vector4, t: float) -> Vector4:
	return p0 * KMath.cos_k(s, t) + d * KMath.sin_k(s, t)


static func tan_k(s: int, t: float) -> float:
	if s > 0:
		return tan(t)
	if s < 0:
		return tanh(t)
	return t


static func atan_k(s: int, x: float) -> float:
	if s > 0:
		return atan(x)
	if s < 0:
		return atanh(clampf(x, -0.999999, 0.999999))
	return x


static func max_range(s: int, want: float) -> float:
	return minf(want, PI / 2.0 - 0.02) if s > 0 else want


## Project v onto the tangent space at p and normalize it.
static func tangent(s: int, p: Vector4, v: Vector4) -> Vector4:
	var t := v
	if s != 0:
		t -= p * (KMath.dot_k(s, t, p) / float(s))
	else:
		t.w = 0.0
	var n := sqrt(maxf(KMath.dot_k(s, t, t), 1e-20))
	return t / n


## Unit tangent at a pointing along the geodesic to b, plus the distance.
static func direction_to(s: int, a: Vector4, b: Vector4) -> Array:
	var L := KMath.dist(s, a, b)
	if L < 1e-7:
		return [tangent(s, a, Vector4(0, 0, -1, 0)), 0.0]
	var d := (b - a * KMath.cos_k(s, L)) / KMath.sin_k(s, L)
	return [tangent(s, a, d), L]


## Distance along the ray to the first block or the ground; INF if none
## within max_t. Blocks are colliders: {funcs, h0, h1, kind}.
static func cast(s: int, p0: Vector4, d: Vector4, max_t: float, colliders: Array) -> float:
	max_t = max_range(s, max_t)
	var tau_max := tan_k(s, max_t)
	var best := INF
	# Ground plane y = 0 (only when heading down).
	if d.y < 0.0 and p0.y > 0.0:
		var tau := -p0.y / d.y
		if tau <= tau_max:
			best = atan_k(s, tau)
	for c in colliders:
		if c.kind == "gate":
			continue
		var lo := 0.0
		var hi := tau_max
		for f in c.funcs:
			var a := (f as Vector4).dot(p0)
			var b := (f as Vector4).dot(d)
			if absf(b) < 1e-12:
				if a > 0.0:
					hi = -1.0
					break
			elif b > 0.0:
				hi = minf(hi, -a / b)
			else:
				lo = maxf(lo, -a / b)
			if lo > hi:
				break
		if lo > hi:
			continue
		# Inside the footprint prism for τ in [lo, hi]: find where the
		# height is within the block, sampling along the segment.
		var t0 := atan_k(s, lo)
		var t1 := atan_k(s, hi)
		if t0 >= best:
			continue
		var n := 8
		for i in n + 1:
			var t := lerpf(t0, t1, float(i) / n)
			if t >= best:
				break
			var hgt := KMath.height_of(s, point_at(s, p0, d, t))
			if hgt >= c.h0 and hgt <= c.h1:
				best = t
				break
	return best


## Distance along the ray to a sphere of radius r around point q; INF if missed.
static func hit_sphere(s: int, p0: Vector4, d: Vector4, q: Vector4, r: float, max_t: float) -> float:
	var t_c: float
	var perp2: float
	if s == 0:
		var v := Vector3(q.x, q.y, q.z) / q.w - Vector3(p0.x, p0.y, p0.z) / p0.w
		var dv := Vector3(d.x, d.y, d.z)
		t_c = v.dot(dv)
		perp2 = (v - dv * t_c).length_squared()
	else:
		var a := KMath.dot_k(s, q, p0) / float(s)  # coefficient on p0
		var b := KMath.dot_k(s, q, d)  # coefficient on d
		if a <= 0.0:
			return INF  # behind the ray's useful half
		var perp := q - p0 * a - d * b
		perp2 = KMath.dot_k(s, perp, perp)
		t_c = atan_k(s, b / a)
	if t_c <= 0.0 or t_c > max_range(s, max_t):
		return INF
	var sr := KMath.sin_k(s, r)
	if perp2 > sr * sr:
		return INF
	return t_c

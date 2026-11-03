// Shared curved-space rendering. Geometry lives in R^4 (see kmath.gd).
// The camera sits at the origin; view4 maps the current centre-tile frame to
// camera coordinates, tile4 maps this tile's local frame to centre frame.
// A geodesic from the camera to point v leaves in direction v.xyz, so that is
// where it is drawn; depth is the true geodesic distance.
render_mode skip_vertex_transform, unshaded, cull_disabled;

global uniform mat4 view4;
global uniform float curv;
global uniform float max_dist;
global uniform float fog_density;
global uniform vec3 fog_color;
uniform mat4 tile4;
uniform vec4 tint = vec4(0.0);  // rgb blended in by alpha (hit flashes etc.)

varying float vdist;
varying float vkind;

void vertex() {
	vec4 p = vec4(VERTEX, UV2.x);
	vec4 v = view4 * (tile4 * p);
	float r = length(v.xyz);
	float d;
	if (curv > 0.5) {
		d = atan(r, v.w);
	} else if (curv < -0.5) {
		d = asinh(r);
	} else {
		d = r / v.w;
	}
#ifdef FAR_PASS
	// S^3: the same point seen the long way round the great circle.
	v.xyz = -v.xyz;
	d = 2.0 * PI - d;
#endif
	vdist = d;
	vkind = UV2.y;
	vec4 clip = PROJECTION_MATRIX * vec4(v.xyz, 1.0);
	// Reverse-Z: 1 = near, 0 = far.
	clip.z = (1.0 - clamp(d / max_dist, 0.0, 1.0)) * clip.w;
	POSITION = clip;
}

void fragment() {
	vec3 col = COLOR.rgb;
	vec2 uv = UV;
	if (vkind < 0.5) {
		vec2 g4 = uv * 4.0;
		vec2 gl = abs(fract(g4 - 0.5) - 0.5) / max(fwidth(g4), vec2(1e-5));
		float sub = 1.0 - clamp(min(gl.x, gl.y), 0.0, 1.0);
		vec2 e = min(uv, 1.0 - uv) / max(fwidth(uv), vec2(1e-5));
		float border = 1.0 - clamp(min(e.x, e.y) - 1.0, 0.0, 1.0);
		col *= 1.0 - 0.12 * sub;
		col = mix(col, col * 0.35, border);
	} else if (vkind < 1.5) {
		vec2 e = min(uv, 1.0 - uv) / max(fwidth(uv), vec2(1e-5));
		float edge = 1.0 - clamp(min(e.x, e.y) - 0.5, 0.0, 1.0);
		col = mix(col, col * 0.45, edge);
	} else {
		col *= 1.25 + 0.35 * sin(TIME * 3.0 + vdist * 8.0);
	}
	col = mix(col, tint.rgb, tint.a);
	float f = exp(-fog_density * vdist);
	// Colours are authored in sRGB; unshaded ALBEDO is linear.
	ALBEDO = pow(mix(fog_color, col, f), vec3(2.2));
}

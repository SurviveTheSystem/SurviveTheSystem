extends Node3D
## Draws a terrain (EvoLand): its ground, coloured by what it holds (or by how
## much of one element: `show_element`), the water on it, and the brush's ring.
## The heights are read from a texture: a change costs only that texture's update.

const Land := preload("res://evo/core/evo_land.gd")
const SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D height_tex : filter_linear, repeat_enable;
uniform sampler2D units_tex : filter_nearest, repeat_disable;     // EvoLand.units
uniform float weights[12];                     // atoms of the element shown in a unit of each compound
uniform float most = 0.0;                      // atoms at the top of the colour scale (0: true colours)
uniform vec2 span = vec2(200.0);
uniform vec3 pal[12];                          // per compound
uniform vec4 salt_weight = vec4(0.0);          // atoms in a unit of what is dissolved
uniform float lines = 0.0;                     // m between height lines (0: none)
uniform vec4 brush = vec4(0.0);                // x, z, radius (0: none)
uniform vec3 brush_col = vec3(1.0);
#define N float(textureSize(height_tex, 0).x)
#define NI textureSize(height_tex, 0).x
varying vec2 at;                               // m, from the terrain's corner
varying float high;
float pond(ivec2 c) { vec4 o = texelFetch(units_tex, c % NI + ivec2(0, 3 * NI), 0) * 255.0; return floor(o.g + 0.5) * 256.0 + floor(o.b + 0.5); }
float h(vec2 uv) { return textureLod(height_tex, uv + 0.5 / N, 0.0).r; }
void vertex() {
	at = UV * span;
	high = h(UV) + pond(ivec2(round(UV * N))) / 200.0;                         // (the water lies on it)
	VERTEX.y = high;
}
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
float noise(vec2 p) {
	vec2 c = floor(p), f = smoothstep(0.0, 1.0, fract(p));
	return mix(mix(hash(c), hash(c + vec2(1.0, 0.0)), f.x), mix(hash(c + vec2(0.0, 1.0)), hash(c + 1.0), f.x), f.y);
}
vec3 ramp(float t) {
	t = clamp(t, 0.0, 1.0) * 4.0;
	if (t < 1.0) return mix(vec3(0.18, 0.04, 0.33), vec3(0.23, 0.32, 0.55), t);
	if (t < 2.0) return mix(vec3(0.23, 0.32, 0.55), vec3(0.13, 0.57, 0.55), t - 1.0);
	if (t < 3.0) return mix(vec3(0.13, 0.57, 0.55), vec3(0.37, 0.79, 0.38), t - 2.0);
	return mix(vec3(0.37, 0.79, 0.38), vec3(0.99, 0.91, 0.14), t - 3.0);
}
// The colour of point c; a: 1 if it is water
vec4 point(ivec2 c) {
	c = (c + NI) % NI;
	vec3 sum = vec3(0.0);
	float dry = 0.0, water = 0.0, v = 0.0, glass = 0.0;
	for (int k = 0; k < 3; k++) {
		vec4 u = texelFetch(units_tex, c + ivec2(0, NI * k), 0) * 255.0;
		for (int j = 0; j < 4; j++) {
			int s = k * 4 + j;
			v += u[j] * weights[s];
			if (s == 1) { water = u[j]; continue; }
			dry += u[j];
			if (s == 11) glass = u[j];
			sum += u[j] * pal[s];
		}
	}
	vec4 on = texelFetch(units_tex, c + ivec2(0, 3 * NI), 0) * 255.0;
	float over = on.r;                                    // (the water on it)
	v += dot(texelFetch(units_tex, c + ivec2(0, 4 * NI), 0) * 255.0, salt_weight);     // (what its water has dissolved)
	v += over * weights[1];
	if (most > 0.0) return vec4(pow(ramp(v / most), vec3(2.2)), 0.0);
	if (dry < 60.0 || over > 100.0) return vec4(pal[1], 1.0);
	sum = mix(sum / dry, vec3(0.13), 0.75 * smoothstep(165.0, 188.0, dry));                 // (dense: rock, as on the 3D planet)
	if (glass > 100.0) sum = pal[11];
	return vec4(sum * (1.0 - 0.45 * water / max(200.0 - dry, 20.0)), 0.0);     // (wet: darker)
}
void fragment() {
	vec2 uv = at / span;
	float d = 1.0 / N;
	vec3 n = normalize(vec3((h(uv - vec2(d, 0.0)) - h(uv + vec2(d, 0.0))) / (2.0 * d * span.x), 1.0,
			(h(uv - vec2(0.0, d)) - h(uv + vec2(0.0, d))) / (2.0 * d * span.y)));
	vec2 g = uv * N + (vec2(noise(at * 1.1), noise(at * 1.1 + 50.0)) - 0.5) * 1.4;                              // the four points around: they blend
	ivec2 c = ivec2(floor(g));
	vec2 f = fract(g);
	vec4 w = vec4((1.0 - f.x) * (1.0 - f.y), f.x * (1.0 - f.y), (1.0 - f.x) * f.y, f.x * f.y);
	vec4 mixed = point(c) * w.x + point(c + ivec2(1, 0)) * w.y + point(c + ivec2(0, 1)) * w.z + point(c + ivec2(1, 1)) * w.w;
	vec3 col = mixed.rgb;
	float wet = mixed.a;
	NORMAL = normalize((VIEW_MATRIX * vec4(mix(n, vec3(0.0, 1.0, 0.0), wet), 0.0)).xyz);
	if (most <= 0.0) col *= mix(0.92 + 0.16 * hash(floor(at * 2.0)), 1.0, wet);
	if (lines > 0.0) {
		float v = high / lines;
		float px = abs(fract(v + 0.5) - 0.5) / max(fwidth(v), 1e-5);
		col *= 1.0 - 0.5 * (1.0 - smoothstep(0.5, 1.5, px)) * step(1e-3, fwidth(v)) * (1.0 - smoothstep(0.15, 0.4, fwidth(v)));   // (none on flat ground, nor where they would touch)
	}
	if (brush.z > 0.0) {
		vec2 q = abs(at - brush.xy);
		q = min(q, abs(span - q));                // (through the world's edges)
		float r = length(q);
		float px = abs(r - brush.z) / max(fwidth(r), 1e-5);
		EMISSION = brush_col * (1.0 - smoothstep(1.0, 2.0, px));
	}
	ALBEDO = col;
	ROUGHNESS = mix(1.0, 0.5, wet);
	SPECULAR = mix(0.1, 0.2, wet);
}
"""

## Per compound of EvoLand: dead plants, water, living matter, limestone, sand, rust, dark rock, sulfide, phosphate, acid
const COLOURS := [Color(0.10, 0.08, 0.06), Color(0.10, 0.33, 0.55), Color(0.13, 0.09, 0.05), Color(0.90, 0.87, 0.76), Color(0.80, 0.69, 0.47),
		Color(0.58, 0.24, 0.13), Color(0.33, 0.32, 0.33), Color(0.55, 0.50, 0.24), Color(0.80, 0.55, 0.42), Color(0.75, 0.75, 0.30), Color.WHITE, Color(0.05, 0.04, 0.07)]

var element := -1                              # shown by colour: how much of it, -1: true colours
var land: RefCounted = null
var span := Vector2(200, 200)
var _ground := MeshInstance3D.new()
var _mat := ShaderMaterial.new()


func _init() -> void:
	_mat.shader = Shader.new()
	_mat.shader.code = SHADER
	var pal := PackedVector3Array()
	for k: Color in COLOURS:
		var c := k.srgb_to_linear()
		pal.append(Vector3(c.r, c.g, c.b))
	_mat.set_shader_parameter("pal", pal)
	var m := PlaneMesh.new()
	_ground.mesh = m
	_ground.material_override = _mat
	_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ground)


## Shows terrain l laid over `over` m, its corner at (0, 0). null: nothing.
func lay(l: RefCounted, over: Vector2) -> void:
	land = l
	visible = l != null
	span = over
	if l == null:
		return
	var m: PlaneMesh = _ground.mesh
	m.size = over
	if m.subdivide_width != l.N - 1:
		m.subdivide_width = l.N - 1
		m.subdivide_depth = l.N - 1
	_ground.position = Vector3(over.x * 0.5, 0.0, over.y * 0.5)
	_ground.custom_aabb = AABB(Vector3(-over.x * 0.5, Land.LOWEST, -over.y * 0.5),
			Vector3(over.x, Land.TOP, over.y))
	_mat.set_shader_parameter("span", over)
	_mat.set_shader_parameter("height_tex", l.height_tex())
	_mat.set_shader_parameter("units_tex", l.units_tex())
	show_element(element)


## Colours by how much of element e there is (-1: true colours). Returns the atoms at the scale's top.
func show_element(e: int) -> float:
	element = e
	var most_ := 0.0
	if e >= 0 and land != null:
		most_ = maxf(land.most(e), 1.0)
		_mat.set_shader_parameter("weights", Land.atoms_in(e))
		_mat.set_shader_parameter("salt_weight", Land.salt_atoms(e))
	_mat.set_shader_parameter("most", most_)
	return most_


func lines(every: float) -> void:
	_mat.set_shader_parameter("lines", every)


## The ring of a brush at `at` (radius 0: none).
func brush(at: Vector3, radius: float, col := Color.WHITE) -> void:
	_mat.set_shader_parameter("brush", Vector4(fposmod(at.x, span.x), fposmod(at.z, span.y), radius, 0.0))
	_mat.set_shader_parameter("brush_col", Vector3(col.r, col.g, col.b))

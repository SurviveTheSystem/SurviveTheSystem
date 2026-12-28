extends Node3D
## Draws a terrain (EvoLand): its ground, coloured by material, its sea, and the brush's ring.
## The heights are read from a texture: a change costs only that texture's update.

const Land := preload("res://evo/core/evo_land.gd")
const SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D height_tex : filter_linear, repeat_enable;
uniform sampler2D kind_tex : filter_nearest, repeat_enable;
uniform vec2 span = vec2(200.0);
uniform vec3 pal[6];
uniform float lines = 0.0;                     // m between height lines (0: none)
uniform vec4 brush = vec4(0.0);                // x, z, radius (0: none)
uniform vec3 brush_col = vec3(1.0);
const float N = 256.0;
varying vec2 at;                               // m, from the terrain's corner
varying float high;
float h(vec2 uv) { return textureLod(height_tex, uv + 0.5 / N, 0.0).r; }
void vertex() {
	at = UV * span;
	high = h(UV);
	VERTEX.y = high;
}
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
float noise(vec2 p) {
	vec2 c = floor(p), f = smoothstep(0.0, 1.0, fract(p));
	return mix(mix(hash(c), hash(c + vec2(1.0, 0.0)), f.x), mix(hash(c + vec2(0.0, 1.0)), hash(c + 1.0), f.x), f.y);
}
int kind(ivec2 c) { return int(texelFetch(kind_tex, (c + 256) % 256, 0).r * 255.0 + 0.5); }
void fragment() {
	vec2 uv = at / span;
	float d = 1.0 / N;
	vec3 n = normalize(vec3((h(uv - vec2(d, 0.0)) - h(uv + vec2(d, 0.0))) / (2.0 * d * span.x), 1.0,
			(h(uv - vec2(0.0, d)) - h(uv + vec2(0.0, d))) / (2.0 * d * span.y)));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	vec2 g = uv * N + (vec2(noise(at * 1.1), noise(at * 1.1 + 50.0)) - 0.5) * 1.4;                              // the four points around: their materials blend
	ivec2 c = ivec2(floor(g));
	vec2 f = fract(g);
	int a0 = kind(c), a1 = kind(c + ivec2(1, 0)), a2 = kind(c + ivec2(0, 1)), a3 = kind(c + ivec2(1, 1));
	vec4 w = vec4((1.0 - f.x) * (1.0 - f.y), f.x * (1.0 - f.y), (1.0 - f.x) * f.y, f.x * f.y);
	vec3 col = pal[a0] * w.x + pal[a1] * w.y + pal[a2] * w.z + pal[a3] * w.w;
	float wet = dot(w, vec4(a0 == 4 ? 1.0 : 0.0, a1 == 4 ? 1.0 : 0.0, a2 == 4 ? 1.0 : 0.0, a3 == 4 ? 1.0 : 0.0));
	col *= mix(0.92 + 0.16 * hash(floor(at * 2.0)), 1.0, wet);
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

var land: RefCounted = null
var span := Vector2(200, 200)
var _ground := MeshInstance3D.new()
var _sea := MeshInstance3D.new()
var _mat := ShaderMaterial.new()


func _init() -> void:
	_mat.shader = Shader.new()
	_mat.shader.code = SHADER
	var pal := PackedVector3Array()
	for k in Land.KINDS:
		var c: Color = k[1].srgb_to_linear()
		pal.append(Vector3(c.r, c.g, c.b))
	_mat.set_shader_parameter("pal", pal)
	var m := PlaneMesh.new()
	m.subdivide_width = Land.N - 1
	m.subdivide_depth = Land.N - 1
	_ground.mesh = m
	_ground.material_override = _mat
	_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ground)
	_sea.mesh = PlaneMesh.new()
	var w := StandardMaterial3D.new()
	w.albedo_color = Color(0.07, 0.3, 0.52, 0.8)
	w.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	w.cull_mode = BaseMaterial3D.CULL_DISABLED
	w.roughness = 0.5
	w.metallic_specular = 0.1
	_sea.material_override = w
	_sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_sea)


## Shows terrain l laid over `over` m, its corner at (0, 0). null: nothing.
func lay(l: RefCounted, over: Vector2) -> void:
	land = l
	visible = l != null
	if l == null:
		return
	span = over
	for m in [_ground, _sea]:
		(m.mesh as PlaneMesh).size = over
		m.position = Vector3(over.x * 0.5, 0.0, over.y * 0.5)
	_ground.custom_aabb = AABB(Vector3(-over.x * 0.5, Land.LOWEST, -over.y * 0.5),
			Vector3(over.x, Land.HIGHEST - Land.LOWEST, over.y))
	_mat.set_shader_parameter("span", over)
	_mat.set_shader_parameter("height_tex", l.height_tex())
	_mat.set_shader_parameter("kind_tex", l.kind_tex())
	sea_moved()


func sea_moved() -> void:
	_sea.visible = land.has_sea
	_sea.position.y = land.sea


func lines(every: float) -> void:
	_mat.set_shader_parameter("lines", every)


## The ring of a brush at `at` (radius 0: none).
func brush(at: Vector3, radius: float, col := Color.WHITE) -> void:
	_mat.set_shader_parameter("brush", Vector4(fposmod(at.x, span.x), fposmod(at.z, span.y), radius, 0.0))
	_mat.set_shader_parameter("brush_col", Vector3(col.r, col.g, col.b))

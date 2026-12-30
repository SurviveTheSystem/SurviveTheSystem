extends RefCounted
## Style 7, realistic: trees with branches and thousands of small leaves, blades of grass, rough bark,
## stone and earth, and a pond that mirrors the forest. All pictures are still made in code.

const Sprites := preload("res://test_rendering/tr_sprites.gd")
const LowPoly := preload("res://test_rendering/tr_low_poly.gd")
const CELL := 1024
const MORE_GRASS := 15000                      # tufts between the plants of the map
const PART := 8.0                              # metres, side of one patch of grass (hidden when not in view)
enum { T_OAK, T_PINE, T_BIRCH, T_MAPLE, T_BUSH, T_DAISY, T_VIOLET, T_YELLOW }

## Bark: UV in metres (around, along)
const BARK := """
shader_type spatial;
uniform sampler2D high : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D bumps : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D soft : repeat_enable, filter_linear_mipmap;
uniform vec3 dark : source_color;
uniform vec3 light : source_color;
uniform bool birch = false;
varying float up;
void vertex() { up = VERTEX.y; }
void fragment() {
	vec2 q = UV * (birch ? vec2(0.5, 1.1) : vec2(1.5, 0.2));
	float h = texture(high, q).r, s = texture(soft, UV * 0.35).r;
	vec3 c = mix(dark, light, (0.25 + 0.5 * smoothstep(0.1, 0.9, h)) * (0.4 + 0.9 * s));
	NORMAL_MAP_DEPTH = 1.2;
	if (birch) {
		float line = texture(soft, UV * vec2(0.55, 5.0) + 0.3).r;
		c = light * (0.8 + 0.3 * s);
		c = mix(c, dark, smoothstep(0.62, 0.70, line) * 0.85);
		c = mix(c, dark, smoothstep(1.1, 0.0, up + (s - 0.5)) * 0.8);        // (dark and cracked at the foot)
		NORMAL_MAP_DEPTH = 0.5;
	}
	float moss = smoothstep(1.3, 0.0, up + s * 1.6 - 0.6);
	c = mix(c, vec3(0.045, 0.075, 0.018), moss * 0.7);
	ALBEDO = c;
	NORMAL_MAP = texture(bumps, q).rgb;
	ROUGHNESS = 0.92;
	SPECULAR = 0.3;
	AO = mix(0.45, 1.0, smoothstep(0.2, 0.6, h));
	AO_LIGHT_AFFECT = 0.5;
}
"""
## Leaves. Colour: r light that reaches the place, g its own shade, b how much the wind moves it
const LEAF := """
shader_type spatial;
render_mode cull_disabled, alpha_to_coverage;
uniform sampler2D atlas : source_color, repeat_disable, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(1.0);
uniform float thick = 0.28;                    // keeps far leaves from getting thin
uniform float through = 0.5;                   // sun that shines through a leaf
varying vec3 n;
void vertex() {
	vec3 w = MODEL_MATRIX[3].xyz;
	float one = fract(sin(dot(floor(w.xz * 8.0), vec2(12.99, 78.23))) * 43758.5);       // (each plant its own colour)
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float gust = 0.6 + 0.4 * sin(TIME * 0.5 + w.x * 0.15);
	VERTEX += (vec3(sin(TIME * 1.1 + w.x), 0.0, cos(TIME * 0.9 + w.z)) * 0.03 * VERTEX.y * 0.3
			+ vec3(sin(TIME * 3.1 + at.x * 3.0 + at.y * 2.0), sin(TIME * 2.7 + at.z * 4.0), cos(TIME * 3.4 + at.z * 3.0)) * 0.022) * COLOR.b * gust;
	n = NORMAL;
	COLOR.rgb = vec3(COLOR.r, COLOR.g * 0.6 + one * 0.4, COLOR.b);
	n = normalize((MODELVIEW_MATRIX * vec4(n, 0.0)).xyz);
}
void fragment() {
	vec4 p = texture(atlas, UV);
	float lod = textureQueryLod(atlas, UV).x;
	ALPHA = clamp(p.a * (1.0 + max(0.0, lod) * thick), 0.0, 1.0);
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	vec3 c = p.rgb / max(p.a, 0.05) * tint;
	c *= mix(vec3(0.75, 0.86, 0.85), vec3(1.16, 1.14, 0.95), COLOR.g);
	ALBEDO = c * mix(0.6, 1.0, COLOR.r);
	NORMAL = normalize(n);
	BACKLIGHT = c * vec3(0.95, 1.2, 0.5) * through * COLOR.r;
	ROUGHNESS = 0.62;
	SPECULAR = 0.25;
	AO = COLOR.r;
	AO_LIGHT_AFFECT = 0.35;
}
"""
const LAND := """
float land(vec2 at, float patch_, float spots) { return clamp(patch_ * 0.9 + (spots - 0.5) * 0.9, 0.0, 1.0); }    // 0 lush .. 1 dry
"""
const GRASS := """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D field : filter_linear, repeat_disable;
uniform sampler2D soft : repeat_enable, filter_linear_mipmap;
varying vec3 c;
varying vec3 n;
""" + LAND + """
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float bend = UV.y * UV.y;
	float wave = sin(TIME * 1.3 + w.x * 0.5 + w.z * 0.35) * 0.6 + sin(TIME * 2.9 + w.x * 1.7) * 0.25;
	VERTEX.x += wave * bend * 0.06;
	VERTEX.z += wave * bend * 0.035;
	float dry = land(w.xz, texture(field, w.xz / 48.0 + 0.5).b, texture(soft, w.xz * 0.06).r);
	VERTEX += cross(NORMAL, vec3(0.0, 1.0, 0.0)) * (0.5 - UV.x) * 0.0016 * min(distance(w, CAMERA_POSITION_WORLD), 30.0);    // (thin blades would vanish far away)
	c = mix(vec3(0.045, 0.110, 0.020), vec3(0.120, 0.175, 0.042), dry);
	c = mix(c, vec3(0.30, 0.25, 0.11), step(0.93, COLOR.r));                 // (a dead blade)
	c *= (0.75 + 0.5 * COLOR.g) * mix(0.35, 1.15, UV.y);
	n = normalize((MODELVIEW_MATRIX * vec4(normalize(NORMAL * 0.55 + vec3(0.0, 1.0, 0.0)), 0.0)).xyz);
}
void fragment() {
	ALBEDO = c * (1.0 - 0.18 * smoothstep(0.35, 0.0, abs(UV.x - 0.5)));
	NORMAL = normalize(n);
	BACKLIGHT = c * vec3(0.8, 0.85, 0.4) * UV.y;
	ROUGHNESS = 0.6;
	SPECULAR = 0.25;
	AO = mix(0.35, 1.0, UV.y);
	AO_LIGHT_AFFECT = 0.4;
}
"""
const GROUND := """
shader_type spatial;
uniform sampler2D field : filter_linear, repeat_disable;
uniform sampler2D soft : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D stones : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D earth_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D stones_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 w;
varying vec3 up;
varying float side;
""" + LAND + """
void vertex() { w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; up = NORMAL; side = COLOR.r; }
void fragment() {
	vec4 f = texture(field, w.xz / 48.0 + 0.5);
	float big = texture(soft, w.xz * 0.06).r, mid = texture(soft, w.xz * 0.31 + 0.4).r, fine = texture(soft, w.xz * 1.7).r;
	float dry = land(w.xz, f.b, big);
	vec3 c = mix(vec3(0.030, 0.052, 0.013), vec3(0.085, 0.092, 0.028), dry) * (0.1 + 1.8 * fine);
	c = mix(c, vec3(0.055, 0.046, 0.024) * (0.5 + fine), smoothstep(0.52, 0.72, mid) * 0.8);       // (bare earth and old leaves)
	float rough = 0.95, wet = 0.0;
	vec2 bump = (texture(earth_n, w.xz * 0.9).xy * 2.0 - 1.0) * 0.9;
	float stone = texture(stones, w.xz * 0.55).r;
	float path = smoothstep(0.35, -0.35, f.r + (mid - 0.5) * 1.5);
	vec3 dirt = mix(vec3(0.165, 0.105, 0.060), vec3(0.285, 0.205, 0.130), mid * 0.7 + fine * 0.4);
	dirt = mix(dirt, vec3(0.30, 0.27, 0.23) * (0.6 + fine * 0.7), smoothstep(0.20, 0.12, stone) * 0.8);
	c = mix(c, dirt, path);
	bump = mix(bump, (texture(stones_n, w.xz * 0.55).xy * 2.0 - 1.0) * 0.8 + bump * 0.6, path);
	float beach = smoothstep(0.42, 0.18, f.g + (mid - 0.5) * 0.25);
	c = mix(c, vec3(0.30, 0.235, 0.155) * (0.7 + 0.5 * fine), beach);
	wet = smoothstep(0.17, 0.02, f.g + (fine - 0.5) * 0.06);
	c = mix(c, vec3(0.10, 0.085, 0.05), smoothstep(0.0, -0.6, f.g));
	c *= mix(1.0, 0.45, wet);
	rough = mix(rough, 0.35, wet * step(0.0, w.y));
	vec3 n = normalize(up);
	if (side > 0.5) {                                                        // (the cut side of the map: layers of earth)
		vec2 q = vec2(w.x + w.z, w.y);
		float a = texture(soft, q * vec2(0.05, 0.35)).r, b = texture(soft, q * 0.8).r;
		c = mix(vec3(0.075, 0.045, 0.028), vec3(0.22, 0.15, 0.09), a) * (0.6 + 0.7 * b);
		c = mix(c, vec3(0.03, 0.022, 0.014), smoothstep(-0.35, 0.0, w.y - f.g));
		n = normalize(n + vec3(0.0, texture(stones_n, q * 0.4).y * 2.0 - 1.0, 0.0));
		rough = 0.95;
	} else n = normalize(n + vec3(bump.x, 0.0, bump.y) * (1.0 - wet * 0.7));
	ALBEDO = c;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ROUGHNESS = rough;
	SPECULAR = 0.3;
}
"""
const ROCK := """
shader_type spatial;
uniform sampler2D soft : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D stones_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D earth_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 at;
varying vec3 face;
varying mat3 turn;
vec3 three(sampler2D t, vec3 p, vec3 k) { return texture(t, p.zy).rgb * k.x + texture(t, p.xz).rgb * k.y + texture(t, p.xy).rgb * k.z; }
void vertex() { at = VERTEX; face = NORMAL; turn = mat3(MODELVIEW_MATRIX); }
void fragment() {
	vec3 n = normalize(face), k = pow(abs(n), vec3(4.0));
	k /= k.x + k.y + k.z;
	float a = three(soft, at * 0.5, k).r, b = three(soft, at * 2.3 + 0.3, k).r;
	vec3 c = mix(vec3(0.13, 0.125, 0.115), vec3(0.34, 0.325, 0.30), a * 0.7 + b * 0.45);
	c = mix(c, vec3(0.42, 0.43, 0.34), smoothstep(0.62, 0.68, three(soft, at * 1.1 + 0.6, k).r) * 0.7);       // (lichen)
	vec3 e = (three(earth_n, at * 1.1, k) * 2.0 - 1.0) * 1.1;
	vec3 m = normalize(n + (vec3(0.0, e.y, e.x) * k.x + vec3(e.x, 0.0, e.y) * k.y + vec3(e.x, e.y, 0.0) * k.z));
	float moss = smoothstep(0.45, 0.85, n.y + (a - 0.5) * 1.3);
	c = mix(c, vec3(0.055, 0.085, 0.018) * (0.5 + b), moss);
	c *= smoothstep(-0.15, 0.35, at.y) * 0.5 + 0.5;
	ALBEDO = c;
	NORMAL = normalize(turn * m);
	ROUGHNESS = 0.9;
	SPECULAR = 0.35;
}
"""
## The pond: what lies below, tinted by depth, and a mirror of the forest found on the screen
const WATER := """
shader_type spatial;
render_mode ambient_light_disabled, shadows_disabled;
uniform sampler2D field : filter_linear, repeat_disable;
uniform sampler2D waves : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D screen : hint_screen_texture, repeat_disable, filter_linear;
uniform sampler2D scene : hint_depth_texture, repeat_disable, filter_nearest;
varying vec3 w;
vec3 place(vec2 uv, mat4 back) { vec4 p = back * vec4(uv * 2.0 - 1.0, texture(scene, uv).r, 1.0); return p.xyz / p.w; }
void vertex() { w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 a = texture(waves, w.xz * 0.11 + TIME * vec2(0.008, 0.005)).xy * 2.0 - 1.0;
	vec2 b = texture(waves, w.xz * 0.37 - TIME * vec2(0.012, -0.009)).xy * 2.0 - 1.0;
	vec3 n = normalize(vec3((a.x + b.x * 0.6) * 0.055, 1.0, (a.y + b.y * 0.6) * 0.055));
	vec3 view_n = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	vec3 eye = normalize(VERTEX);
	float depth = VERTEX.z - place(SCREEN_UV, INV_PROJECTION_MATRIX).z;
	vec2 uv = SCREEN_UV + n.xz * 0.5 * clamp(depth, 0.0, 1.0);
	vec3 low = place(uv, INV_PROJECTION_MATRIX);
	if (low.z > VERTEX.z) { uv = SCREEN_UV; low = place(uv, INV_PROJECTION_MATRIX); }
	float way = distance(low, VERTEX);
	vec3 below = textureLod(screen, uv, 0.0).rgb * exp(-way * vec3(1.5, 0.75, 0.95)) + vec3(0.010, 0.026, 0.020) * (1.0 - exp(-way * 1.2));
	vec3 r = reflect(eye, view_n);
	vec3 rw = (INV_VIEW_MATRIX * vec4(r, 0.0)).xyz;
	rw.y = abs(rw.y);
	vec3 mirror = mix(vec3(0.55, 0.66, 0.74), vec3(0.13, 0.27, 0.52), pow(clamp(rw.y, 0.0, 1.0), 0.6)) * 0.9;
	r = (VIEW_MATRIX * vec4(rw, 0.0)).xyz;
	float step_ = 0.25;
	vec3 p = VERTEX + r * step_ * fract(sin(dot(FRAGCOORD.xy, vec2(12.99, 78.23))) * 43758.5);
	for (int i = 0; i < 30; i++) {
		p += r * step_;
		vec4 s = PROJECTION_MATRIX * vec4(p, 1.0);
		vec2 q = s.xy / s.w * 0.5 + 0.5;
		if (s.w < 0.0 || q.x < 0.0 || q.x > 1.0 || q.y < 0.0 || q.y > 1.0) break;
		float behind = place(q, INV_PROJECTION_MATRIX).z - p.z;
		if (behind > 0.0 && behind < step_ * 2.5 + 0.3) {
			vec2 edge = smoothstep(vec2(0.0), vec2(0.12), q) * smoothstep(vec2(0.0), vec2(0.12), 1.0 - q);
			mirror = mix(mirror, textureLod(screen, q, 0.0).rgb, edge.x * edge.y);
			break;
		}
		step_ *= 1.13;
	}
	float f = 0.02 + 0.98 * pow(1.0 - clamp(dot(-eye, view_n), 0.0, 1.0), 5.0);
	ALBEDO = vec3(0.0);
	EMISSION = mix(below, mirror, clamp(f * 1.25, 0.0, 1.0));
	NORMAL = view_n;
	ROUGHNESS = 0.08;
	SPECULAR = 0.5;
	ALPHA = smoothstep(0.0, 0.06, depth);
}
"""

var _map: RefCounted
var _rng := RandomNumberGenerator.new()
var _v := PackedVector3Array()
var _n := PackedVector3Array()
var _uv := PackedVector2Array()
var _c := PackedColorArray()
var _i := PackedInt32Array()


func build(root: Node3D, map: RefCounted) -> void:
	_map = map
	_rng.seed = map.SEED
	var soft := _noise(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.012, FastNoiseLite.FRACTAL_FBM, 5)
	var ridges := _noise(FastNoiseLite.TYPE_SIMPLEX, 0.014, FastNoiseLite.FRACTAL_RIDGED, 4)
	var stones := _noise(FastNoiseLite.TYPE_CELLULAR, 0.05, FastNoiseLite.FRACTAL_NONE, 1)
	var maps := {soft = _texture(soft), high = _texture(ridges), stones = _texture(stones), bumps = _bumps(ridges, 7.0),
			earth_n = _bumps(soft, 9.0), stones_n = _bumps(stones, 5.0), waves = _bumps(_noise(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.012, FastNoiseLite.FRACTAL_FBM, 3), 10.0)}
	var img: Image = await Sprites.paint(root, Vector2i(CELL * 4, CELL * 2), _draw_twigs, true)
	img.generate_mipmaps()
	var atlas := ImageTexture.create_from_image(img)

	var ground := Sprites.ground(root, map, "")
	_code(ground, GROUND, maps)
	_code(Sprites.pond(root, map, ""), WATER, maps)
	for kind in map.KINDS:
		if kind == map.GRASS:
			continue
		var wood := ShaderMaterial.new()
		if kind == map.ROCK:
			_code(wood, ROCK, maps)
		else:
			_code(wood, BARK, maps)
			wood.set_shader_parameter("dark", [Color("3a2d24"), Color("3b2a20"), Color("28241f"), Color("34302b"), Color("3a2d24"), 0, 0, Color("4d6b2a")][kind])
			wood.set_shader_parameter("light", [Color("8b7a66"), Color("8f6a50"), Color("d9d5c8"), Color("857c70"), Color("7d6b58"), 0, 0, Color("5f8034")][kind])
			wood.set_shader_parameter("birch", kind == map.BIRCH)
		var leaf := ShaderMaterial.new()
		_code(leaf, LEAF, {atlas = atlas})
		if kind == map.PINE:
			leaf.set_shader_parameter("thick", 0.12)
		if kind == map.FLOWER:
			leaf.set_shader_parameter("through", 0.25)
		for v in 3:
			var spots: Array[Transform3D] = []
			for o: Dictionary in map.items:
				if o.kind == kind and o.v == v:
					var k: float = 0.93 + 0.14 * o.tint
					spots.append(Transform3D(Basis(Vector3.UP, o.turn).scaled(Vector3(k, k, k)), o.pos - Vector3(0, 0.05, 0)))
			match kind:
				map.ROCK:
					LowPoly.many(root, _rock(v), wood, spots, true)
				map.FLOWER:
					var both := _flower(v)
					LowPoly.many(root, both[0], wood, spots, false)
					LowPoly.many(root, both[1], leaf, spots, false)
				_:
					var both := _pine(v) if kind == map.PINE else _tree(kind, v)
					LowPoly.many(root, both[0], wood, spots, true)
					LowPoly.many(root, both[1], leaf, spots, true)
	_grass(root, maps)


func _code(mat: ShaderMaterial, code: String, values: Dictionary) -> void:
	var shader := Shader.new()
	shader.code = code
	mat.shader = shader
	mat.set_shader_parameter("field", _map.field)
	for key: String in values:
		mat.set_shader_parameter(key, values[key])


# --- Pictures of roughness

func _noise(type: int, often: float, fractal: int, octaves: int) -> Image:
	var n := FastNoiseLite.new()
	n.seed = _rng.randi() % 1000
	n.noise_type = type
	n.frequency = often
	n.fractal_type = fractal
	n.fractal_octaves = octaves
	return n.get_seamless_image(512, 512)


func _texture(img: Image) -> ImageTexture:
	var i := img.duplicate() as Image
	i.generate_mipmaps()
	return ImageTexture.create_from_image(i)


func _bumps(img: Image, strength: float) -> ImageTexture:
	var i := img.duplicate() as Image
	i.convert(Image.FORMAT_RGBA8)
	i.bump_map_to_normal_map(strength)
	return _texture(i)


# --- Shapes

func _mesh(tangents := false) -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = _v
	a[Mesh.ARRAY_NORMAL] = _n
	a[Mesh.ARRAY_TEX_UV] = _uv
	a[Mesh.ARRAY_COLOR] = _c
	a[Mesh.ARRAY_INDEX] = _i
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	_v = PackedVector3Array()
	_n = PackedVector3Array()
	_uv = PackedVector2Array()
	_c = PackedColorArray()
	_i = PackedInt32Array()
	if tangents:
		var tool := SurfaceTool.new()
		tool.create_from(mesh, 0)
		tool.generate_tangents()
		mesh = tool.commit()
	return mesh


func _any(by := 1.0) -> Vector3:
	return Vector3(_rng.randf_range(-by, by), _rng.randf_range(-by, by), _rng.randf_range(-by, by))


## A round branch along the points; thickness from r0 to r1, wider at the foot if it is a trunk
func _tube(at: Array[Vector3], r0: float, r1: float, sides: int, trunk := false) -> void:
	var first := _v.size()
	var along := 0.0
	var x := Vector3.RIGHT
	for i in at.size():
		var way := (at[mini(i + 1, at.size() - 1)] - at[maxi(i - 1, 0)]).normalized()
		x = (x - way * x.dot(way)).normalized()
		var y := way.cross(x)
		if i > 0:
			along += at[i].distance_to(at[i - 1])
		var r := lerpf(r0, r1, pow(float(i) / (at.size() - 1), 0.8))
		for k in sides + 1:
			var a := k * TAU / sides
			var out := x * cos(a) + y * sin(a)
			var wide := r
			if trunk:                              # (roots)
				wide *= 1.0 + 0.9 * exp(-along * 3.2 / (r0 * 5.0)) * (0.75 + 0.45 * sin(a * 5.0 + r0 * 40.0))
			_v.append(at[i] + out * wide)
			_n.append(out)
			_uv.append(Vector2(k / float(sides) * roundf(maxf(1.0, TAU * r0 * 1.7)) / 1.7, along))
			_c.append(Color.WHITE)
	for i in at.size() - 1:
		for k in sides:
			var a := first + i * (sides + 1) + k
			_i.append_array([a, a + sides + 1, a + 1, a + 1, a + sides + 1, a + sides + 2])


## A bent line from a to b
func _bent(a: Vector3, b: Vector3, parts: int, by: float, lift := 0.0) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var long := a.distance_to(b)
	for i in parts + 1:
		var t := float(i) / parts
		var p := a.lerp(b, t) + Vector3(0, -sin(t * PI) * lift * long, 0)
		if i > 0 and i < parts:
			p += _any(by * long)
		out.append(p)
	return out


## One twig picture, bent down along its length. `way`: from its foot to its tip; `out`: away from the crown
func _twig(cell: int, foot: Vector3, way: Vector3, face: Vector3, out: Vector3, size: Vector2, light: float, droop: float) -> void:
	var side := way.cross(face).normalized()
	face = side.cross(way).normalized()
	if face.dot(out) < 0.0:
		face = -face
	var normal := (out * 0.9 + face * 0.55).normalized()
	var shade := _rng.randf()
	var first := _v.size()
	var corner := Vector2(cell % 4, cell / 4)
	for i in 3:
		var t := i / 2.0
		var mid := foot + way * size.y * t + Vector3(0, -droop * size.y * t * t, 0)
		for s: float in [-0.5, 0.5]:
			_v.append(mid + side * s * size.x)
			_n.append(normal)
			_uv.append((corner + Vector2(0.5 + s * 0.99, 0.995 - t * 0.99)) / Vector2(4, 2))
			_c.append(Color(light, shade, 0.4 + 0.6 * t))
	for i in 2:
		var a := first + i * 2
		_i.append_array([a, a + 2, a + 1, a + 1, a + 2, a + 3])


func _tree(kind: int, v: int) -> Array[ArrayMesh]:
	var h: float = _map.TALL[kind][v]
	var list: Array[Vector4] = _map.blobs(kind, v)
	var bush: bool = kind == _map.BUSH
	var r: float = 0.02 if bush else _map.trunk_r(kind, v)
	var mids: Array[Vector3] = [Vector3(0, -0.3, 0)]
	if not bush:
		var top: float = h * [0.72, 0, 0.95, 0.7][kind]
		for i in 11:
			mids.append(Vector3(0, top * i / 10.0, 0) + _any(1.0) * Vector3(1, 0, 1) * h * (0.006 if i < 3 else 0.012))
		_tube(mids, r, r * 0.22, 14, true)
	for b in list:
		var at := Vector3(b.x, b.y, b.z)
		var from := Vector3.ZERO
		if not bush:                               # (limbs leave the trunk below their part of the crown)
			var y := clampf((b.y - Vector2(b.x, b.z).length() * 1.1) / h, 0.24, 0.66 if kind != _map.BIRCH else 0.9)
			var place: float = y / [0.72, 1, 0.95, 0.7][kind] * 10.0 + 1.0
			from = mids[int(place)].lerp(mids[mini(int(place) + 1, 11)], fposmod(place, 1.0))
		var thick := maxf(0.012, r * (0.5 if kind != _map.BIRCH else 0.3))
		var limb := _bent(from, at, 5, 0.05, 0.08)
		_tube(limb, thick, thick * 0.45, 7)
		for k in 4 if not bush else 3:
			var a := k * TAU / 4.0 + _rng.randf()
			var end := at + Vector3(cos(a), _rng.randf_range(-0.2, 0.8), sin(a)).normalized() * b.w * 0.8
			_tube(_bent(limb[_rng.randi_range(2, 4)], end, 3, 0.07), thick * 0.4, thick * 0.12, 5)
	var wood := _mesh(true)
	# leaves
	var size: float = [1.25, 0.0, 0.85, 1.15, 0.62][kind]
	var thick_: float = [15.0, 0.0, 30.0, 17.0, 60.0][kind]
	var core := Vector3(0, h * (0.6 if not bush else 0.25), 0)
	for b in list:
		var at := Vector3(b.x, b.y, b.z)
		var many := int(b.w * b.w * thick_) + 12
		for i in many:
			var y := 1.0 - 2.0 * (i + 0.5) / many
			var a := i * 2.39996
			var out := (Vector3(cos(a) * sqrt(1.0 - y * y), y, sin(a) * sqrt(1.0 - y * y)) + _any(0.25)).normalized()
			var far := _rng.randf_range(0.45, 1.0)
			var foot := at + out * maxf(b.w * far - size * 0.35, 0.05)
			var deep := false
			for q in list:                          # (none where another part of the crown hides it)
				if q != b and (foot + out * size * 0.4 - Vector3(q.x, q.y, q.z)).length() < q.w * 0.5:
					deep = true
			if deep or (bush and foot.y < -0.05):
				continue
			var way := (out + _any(0.75) + Vector3(0, 0.1, 0)).normalized()
			var face := (_any(1.0) + Vector3(0, 0.8, 0) + out * 0.3).normalized()
			var from_core := ((foot + way * size * 0.5) - core)
			var light := clampf(0.12 + 0.55 * from_core.length() / (h * (0.33 if not bush else 0.7)) + 0.3 * from_core.y / (h * 0.35), 0.12, 1.0) * lerpf(0.6, 1.0, far)
			_twig([T_OAK, 0, T_BIRCH, T_MAPLE, T_BUSH][kind], foot, way, face, (out * 0.6 + from_core.normalized() * 0.6).normalized(),
					Vector2(size, size) * _rng.randf_range(0.8, 1.2), light, _rng.randf_range(0.05, 0.35) * (1.8 if kind == _map.BIRCH else 1.0))
	return [wood, _mesh()]


func _pine(v: int) -> Array[ArrayMesh]:
	var h: float = _map.TALL[_map.PINE][v]
	var r: float = _map.trunk_r(_map.PINE, v)
	var mids: Array[Vector3] = [Vector3(0, -0.3, 0)]
	for i in 11:
		mids.append(Vector3(0, h * 0.97 * i / 10.0, 0) + _any(1.0) * Vector3(1, 0, 1) * h * 0.003)
	_tube(mids, r, 0.015, 12, true)
	var boughs := []
	var y := h * 0.12
	var turn := 0.0
	while y < h * 0.98:
		var t := y / h
		var long := (0.27 * pow(1.0 - t, 0.85) + 0.012) * h
		var many := 7 if t < 0.8 else 5
		turn += 0.5
		for k in many:
			var a := turn + (k + _rng.randf_range(-0.25, 0.25)) * TAU / many
			var l := long * _rng.randf_range(0.75, 1.12)
			var rise := lerpf(-0.12, 0.75, pow(t, 1.6))
			var way := Vector3(cos(a), rise + _rng.randf_range(-0.1, 0.1), sin(a)).normalized()
			var from := Vector3(0, y + _rng.randf_range(-0.1, 0.1), 0)
			boughs.append([from, way, l, t])
			if t < 0.85:
				_tube([from, from + way * l * 0.5 + Vector3(0, -0.02 * l, 0), from + way * l * 0.85 + Vector3(0, -0.1 * l, 0)] as Array[Vector3], maxf(0.012, r * 0.2 * (1.0 - t)), 0.006, 4)
		y += lerpf(0.42, 0.22, t)
	var wood := _mesh(true)
	for b: Array in boughs:
		var way: Vector3 = b[1]
		var out := Vector3(way.x, 0.35, way.z).normalized()
		var flat := way.cross(Vector3.UP).normalized()
		var above := flat.cross(way)
		var parts := clampi(int(b[2] / 0.32), 1, 7)
		for k in parts + 1:                        # (small twigs along the bough, the last one at its tip)
			var t := (k + 0.6) / (parts + 1.0)
			var s := 0.0 if k == parts else (1.0 if k % 2 else -1.0)
			var size := clampf(b[2] * (0.62 - 0.22 * t), 0.35, 1.05)
			var roll := _rng.randf_range(-0.6, 0.6)
			var turned := way.rotated(above, s * _rng.randf_range(0.5, 0.95))
			var from: Vector3 = b[0] + way * b[2] * (t if k < parts else 1.0 - size * 0.55 / b[2]) + Vector3(0, -0.12 * b[2] * t * t, 0)
			var light := clampf(0.25 + 0.6 * t + 0.25 * b[3], 0.0, 1.0)
			_twig(T_PINE, from, turned, above * cos(roll) + flat * sin(roll), out, Vector2(size * 0.8, size), light, _rng.randf_range(0.05, 0.3))
	for k in 3:
		_twig(T_PINE, Vector3(0, h * 0.93, 0), Vector3.UP, Vector3(cos(k * PI / 3.0), 0, sin(k * PI / 3.0)), Vector3.UP, Vector2(0.3, 0.6), 1.0, 0.0)
	return [wood, _mesh()]


## A ball cut by random planes, then roughened
func _rock(v: int) -> ArrayMesh:
	var rough := FastNoiseLite.new()
	rough.seed = v + 5
	rough.frequency = 1.1
	rough.fractal_octaves = 4
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_smooth_group(0)
	for b: Vector4 in _map.blobs(_map.ROCK, v):
		var cuts: Array[Vector4] = []
		for i in 13:
			var d := (_any() * Vector3(1, 0.8, 1)).normalized()
			cuts.append(Vector4(d.x, d.y, d.z, _rng.randf_range(0.62, 0.9)))
		var grid: Array[Vector3] = []
		for j in 21:
			for i in 32:
				var a := i * TAU / 32.0
				var e := j * PI / 20.0
				var p := Vector3(cos(a) * sin(e), cos(e), sin(a) * sin(e))
				if j == 0 or j == 20:
					p = Vector3(0, cos(e), 0)
				for c in cuts:
					var n := Vector3(c.x, c.y, c.z)
					var over := p.dot(n) - c.w
					if over > 0.0:
						p -= n * over
				p *= 1.12 + rough.get_noise_3dv(p * 1.3 + Vector3(b.x, 0, 0)) * 0.22
				grid.append(Vector3(b.x, b.y * 0.9, b.z) + p * b.w * Vector3(1.05, 0.95, 1.05))
		for j in 20:
			for i in 32:
				var q := [grid[j * 32 + i], grid[j * 32 + (i + 1) % 32], grid[(j + 1) * 32 + i], grid[(j + 1) * 32 + (i + 1) % 32]]
				for k: int in [0, 2, 1, 1, 2, 3]:
					tool.add_vertex(q[k])
	tool.generate_normals()
	return tool.commit()


func _flower(v: int) -> Array[ArrayMesh]:
	var heads := []
	for i in 5:
		var a := _rng.randf() * TAU
		var foot := Vector3(cos(a), 0, sin(a)) * _rng.randf_range(0.03, 0.25)
		var tall: float = _map.TALL[_map.FLOWER][v] * _rng.randf_range(0.65, 1.1)
		var top := foot * 1.25 + Vector3(0, tall, 0)
		_tube(_bent(foot, top, 3, 0.03), 0.006, 0.004, 4)
		heads.append(top)
	var stems := _mesh(true)
	for top: Vector3 in heads:
		var up := (Vector3.UP + _any(0.55)).normalized()
		var x := up.cross(Vector3(0.3, 0, 1)).normalized()
		var s := _rng.randf_range(0.055, 0.075) * [1.15, 0.9, 1.0][v] as float
		_twig(T_DAISY + v, top - x.cross(up) * s, x.cross(up), up, up, Vector2(s, s) * 2.0, 1.0, 0.0)
	return [stems, _mesh()]


## Tufts in patches, so the ones out of view cost nothing
func _grass(root: Node3D, maps: Dictionary) -> void:
	var mat := ShaderMaterial.new()
	_code(mat, GRASS, maps)
	var tufts: Array[ArrayMesh] = []
	for v in 3:
		for k in 11:
			var a := _rng.randf() * TAU
			var foot := Vector3(cos(a), 0, sin(a)) * sqrt(_rng.randf()) * 0.2
			var lean := Vector3(_rng.randfn(), 0, _rng.randfn()) * 0.11 + foot * 0.5
			var tall := _rng.randf_range(0.2, 0.46)
			var side := Vector3.RIGHT.rotated(Vector3.UP, _rng.randf() * TAU) * _rng.randf_range(0.006, 0.011)
			var first := _v.size()
			var colour := Color(_rng.randf(), _rng.randf(), 0)
			for t: float in [0.0, 0.45, 0.8, 1.0]:
				var mid := foot + Vector3(0, tall * (t - 0.12 * t * t), 0) + lean * t * t
				for s: float in ([-1.0, 1.0] if t < 1.0 else [0.0]):
					_v.append(mid + side * s * (1.0 - t * 0.55))
					_n.append(side.cross(Vector3.UP).normalized())
					_uv.append(Vector2(0.5 + s * 0.5, t))
					_c.append(colour)
			for i: int in [0, 2, 1, 1, 2, 3, 2, 4, 3, 3, 4, 5, 4, 6, 5]:
				_i.append(first + i)
		tufts.append(_mesh())
	var spots := {}
	var put := func(x: float, z: float, tall: float) -> void:
		var key := Vector3i(floori(x / PART), floori(z / PART), _rng.randi() % 3)
		if not spots.has(key):
			spots[key] = [] as Array[Transform3D]
		spots[key].append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(1.0, tall, 1.0)), Vector3(x, _map.height(x, z) - 0.02, z)))
	for o: Dictionary in _map.items:
		if o.kind == _map.GRASS:
			put.call(o.pos.x, o.pos.z, 1.15 + 0.4 * o.tint)
	var left := MORE_GRASS
	while left > 0:
		left -= 1
		var x := _rng.randf_range(-_map.HALF + 0.1, _map.HALF - 0.1)
		var z := _rng.randf_range(-_map.HALF + 0.1, _map.HALF - 0.1)
		var path: float = _map.path_away(x, z)
		if path < _rng.randf_range(-0.1, 0.35) or _map.height(x, z) < _rng.randf_range(0.12, 0.35):
			continue
		put.call(x, z, _rng.randf_range(0.55, 1.0) * lerpf(0.6, 1.0, clampf(path, 0.0, 1.0)))
	for key: Vector3i in spots:
		LowPoly.many(root, tufts[key.z], mat, spots[key], false)


# --- Pictures of twigs

func _draw_twigs(c: Node2D) -> void:
	for cell in 8:
		var at := Vector2(cell % 4, cell / 4) * CELL
		if cell == T_PINE:
			_needles(c, at)
		elif cell < T_DAISY:
			_leaves(c, at, cell)
		else:
			_bloom(c, at + Vector2(512, 512), cell)


func _leaves(c: Node2D, at: Vector2, kind: int) -> void:
	var foot := at + Vector2(512, 1016)
	var tip := at + Vector2(512 + _rng.randf_range(-40, 40), 170)
	var spots := []                                # place, direction
	var stem := Color("4a3a26") if kind != T_BUSH else Color("4f5a2a")
	c.draw_line(foot, tip, stem, 9.0)
	for i in 8:
		var t := 0.12 + i * 0.105
		var from := foot.lerp(tip, t)
		var s := 1.0 if i % 2 else -1.0
		var way := (tip - foot).normalized().rotated(s * _rng.randf_range(0.65, 1.05))
		var long := 380.0 * (1.0 - t * 0.6) * _rng.randf_range(0.8, 1.05)
		c.draw_line(from, from + way * long, stem, 5.0)
		var n := int(long / 62.0) + 1
		for k in n:
			var p := from + way * long * (k + 0.8) / n
			var q := (1.0 if k % 2 else -1.0) * _rng.randf_range(0.5, 1.1) if k < n - 1 else 0.0
			spots.append([p, way.rotated(q)])
	spots.append([tip, (tip - foot).normalized()])
	spots.shuffle()
	var size: float = [128.0, 0.0, 104.0, 132.0, 118.0][kind]
	for i in spots.size():
		var back := 1.0 - float(i) / spots.size()   # (the first ones lie below)
		_leaf(c, spots[i][0], spots[i][1], size * _rng.randf_range(0.75, 1.15), kind, back, at)


func _leaf(c: Node2D, foot: Vector2, way: Vector2, long: float, kind: int, back: float, at: Vector2) -> void:
	var half := PackedVector2Array()               # right half: along, across (parts of the length)
	match kind:
		T_OAK:
			half = [Vector2(0.0, 0.02), Vector2(0.12, 0.09), Vector2(0.2, 0.17), Vector2(0.28, 0.1), Vector2(0.38, 0.24), Vector2(0.47, 0.25), Vector2(0.51, 0.14), Vector2(0.61, 0.29), Vector2(0.7, 0.29), Vector2(0.73, 0.17), Vector2(0.83, 0.22), Vector2(0.93, 0.15), Vector2(1.0, 0.0)]
		T_MAPLE:
			half = [Vector2(0.0, 0.01), Vector2(0.16, 0.06), Vector2(0.1, 0.3), Vector2(0.22, 0.28), Vector2(0.3, 0.44), Vector2(0.4, 0.38), Vector2(0.53, 0.52), Vector2(0.55, 0.36), Vector2(0.5, 0.17), Vector2(0.68, 0.24), Vector2(0.76, 0.13), Vector2(1.0, 0.0)]
		_:
			var wide := 0.31 if kind == T_BIRCH else 0.24
			for i in 13:
				var t := i / 12.0
				half.append(Vector2(t, wide * pow(sin(pow(t, 0.72) * PI), 0.85) * (1.0 if i % 2 else 0.9)))
	var side := way.orthogonal()
	var squeeze := _rng.randf_range(0.6, 1.0)      # (seen a bit from the side)
	var base: Color = {T_OAK: Color("4d7d33"), T_BIRCH: Color("78a03c"), T_MAPLE: Color("c9592a"), T_BUSH: Color("4d7434")}[kind]
	var k := _rng.randf_range(0.8, 1.15) * lerpf(1.05, 0.62, back)
	base = Color(base.r * k * _rng.randf_range(0.88, 1.15), base.g * k, base.b * k * _rng.randf_range(0.8, 1.1))
	if kind == T_MAPLE:
		base = base.lerp(Color("d99a35") * k, _rng.randf() * 0.55)
	elif _rng.randf() < 0.05:
		base = base.lerp(Color("a8892f"), 0.6)
	base.a = 1.0
	var to := func(p: Vector2) -> Vector2:
		var q := foot + way * p.x * long + side * p.y * long * squeeze
		return q.clamp(at + Vector2(6, 6), at + Vector2(CELL - 6, CELL - 6))
	for s: float in [1.0, -1.0]:                   # two halves, one in more light
		var pts := PackedVector2Array()
		var colours := PackedColorArray()
		for p in half:
			pts.append(to.call(Vector2(p.x, p.y * s)))
			colours.append(base.lightened(0.07 if s > 0.0 else 0.0).darkened(0.06 + 0.22 * p.y / 0.3 * (1.0 if s < 0.0 else 0.4)))
		for i in range(1, half.size() - 1):        # (as a fan around the middle line: any shape works)
			var a := half[i]
			var b := half[i + 1]
			var m0: Vector2 = to.call(Vector2(a.x, 0.0))
			var m1: Vector2 = to.call(Vector2(b.x, 0.0))
			c.draw_primitive(PackedVector2Array([m0, pts[i], pts[i + 1]]), PackedColorArray([base, colours[i], colours[i + 1]]), PackedVector2Array())
			c.draw_primitive(PackedVector2Array([m0, pts[i + 1], m1]), PackedColorArray([base, colours[i + 1], base]), PackedVector2Array())
		for i in 5:
			var t := 0.18 + i * 0.14
			c.draw_line(to.call(Vector2(t, 0)), to.call(Vector2(t + 0.13, 0.15 * s)), base.lightened(0.16), 1.5)
	c.draw_line(to.call(Vector2(-0.12, 0)), to.call(Vector2(0.93, 0)), base.lightened(0.25), 2.5)


func _needles(c: Node2D, at: Vector2) -> void:
	var foot := at + Vector2(512, 1016)
	var tip := at + Vector2(512, 60)
	var twigs := [[foot, tip, 7.0]]
	for i in 12:
		var t := 0.06 + i * 0.074
		var from := foot.lerp(tip, t)
		var s := 1.0 if i % 2 else -1.0
		var way := Vector2.UP.rotated(s * _rng.randf_range(0.6, 0.85))
		var long := (400.0 * pow(1.0 - t, 0.75) + 40.0) * _rng.randf_range(0.8, 1.05)
		twigs.append([from, from + way * long, 4.0])
		for k in int(long / 220.0):
			var p: Vector2 = from + way * long * (0.3 + 0.22 * k)
			var w := way.rotated((1.0 if k % 2 else -1.0) * 0.65)
			twigs.append([p, p + w * long * 0.32, 3.0])
	for pass_ in 2:
		for t: Array in twigs:
			var a: Vector2 = t[0]
			var b: Vector2 = t[1]
			var way := (b - a).normalized()
			var long := a.distance_to(b)
			if pass_ == 0:
				c.draw_line(a, b, Color("4a3826"), t[2])
			var n := int(long / 4.0)
			for i in n:
				var p := a.lerp(b, float(i) / n)
				for s: float in [-1.0, 1.0]:
					var q := p + way.rotated(s * _rng.randf_range(0.45, 1.0)) * _rng.randf_range(20.0, 36.0)
					var k := _rng.randf_range(0.5, 0.85) if pass_ == 0 else _rng.randf_range(0.85, 1.3)
					var colour := Color(0.21 * k, 0.32 * k, 0.21 * k) if _rng.randf() < 0.985 else Color(0.34, 0.28, 0.15)
					c.draw_line(p, q.clamp(at + Vector2(5, 5), at + Vector2(CELL - 5, CELL - 5)), colour, 2.4)


func _bloom(c: Node2D, mid: Vector2, kind: int) -> void:
	var many: int = {T_DAISY: 21, T_VIOLET: 5, T_YELLOW: 6}[kind]
	var colour: Color = {T_DAISY: Color("f3f1ea"), T_VIOLET: Color("8a63c9"), T_YELLOW: Color("f2c21c")}[kind]
	var wide: float = {T_DAISY: 58.0, T_VIOLET: 200.0, T_YELLOW: 190.0}[kind]
	for layer in 2:
		for i in many:
			var way := Vector2.from_angle((i + layer * 0.5 + _rng.randf_range(-0.12, 0.12)) * TAU / many)
			var long := 480.0 * _rng.randf_range(0.88, 1.0)
			var side := way.orthogonal() * wide
			var k := (0.8 if layer == 0 else 1.0) * _rng.randf_range(0.93, 1.0)
			var edge := Color(colour.r * k, colour.g * k, colour.b * k)
			var heart := edge.darkened(0.3)
			var last := mid
			var last2 := mid
			for s in range(1, 13):                  # (a petal as a strip, dark near the heart)
				var t := s / 12.0
				var w := sin(pow(t, 0.8 if kind == T_DAISY else 1.2) * PI * 0.93) * 0.5 + 0.05
				var p := mid + way * long * t + side * w
				var q := mid + way * long * t - side * w
				var tone := heart.lerp(edge, minf(1.0, t * 1.8))
				c.draw_primitive(PackedVector2Array([last, p, q]), PackedColorArray([tone, tone, tone.darkened(0.08)]), PackedVector2Array())
				c.draw_primitive(PackedVector2Array([last, q, last2]), PackedColorArray([tone, tone.darkened(0.08), tone.darkened(0.08)]), PackedVector2Array())
				last = p
				last2 = q
			c.draw_line(mid, mid + way * long * 0.85, edge.darkened(0.12), 4.0)
	var r: float = {T_DAISY: 125.0, T_VIOLET: 60.0, T_YELLOW: 105.0}[kind]
	c.draw_circle(mid, r, Color("a8750f"))
	for i in 260:                                  # (the small grains of the heart)
		var p := Vector2.from_angle(i * 2.39996) * sqrt(i / 260.0) * r
		c.draw_circle(mid + p, r * 0.075, Color("e8b423").darkened(_rng.randf() * 0.35))

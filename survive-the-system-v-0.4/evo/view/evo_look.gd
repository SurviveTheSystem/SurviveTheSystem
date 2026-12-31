extends Node3D
## The plants of EvoView in a style of the test_rendering scene: 1 realistic, 2 pixel 3D. The shapes, twigs and
## pixel pictures are made by that scene's scripts (nothing is stored); this only fits them to the lab.
##
## A plant's body gives the shape's width and height, and which one it is (kind_of): herb, bush, slim
## tree, wide tree. Thousands of plants can't all be thousands of triangles, so only the close ones are (near); the
## others are one square each, with a picture of the same shape taken once from four heights (far).

const Land := preload("res://evo/core/evo_land.gd")
const FROM := "res://test_rendering/"
enum { REAL = 1, PIXEL = 2 }
enum { HERB, BUSH, SLIM, WIDE }
const KINDS := 4
const VIEWS := 4                               # pictures per kind: from the side, 30, 60 degrees up, from above
const FAR := [0, 256, 64]                      # their size in pixels, per style
const REACH := 7.0                             # near: closer than this many times its size...
const REACH_MIN := 8.0                         # ... and at least, at most (m)
const REACH_MAX := 70.0
const MOST := [2500, 500, 150, 150]            # near plants per kind, at most (a quarter of it per part)

## The kind of a body, the same on the CPU (kind_of) and in the shader of the far ones
const KIND := """
int kind_of(float w, float h) { return h < 0.9 ? 0 : (h > 2.0 * w ? 2 : (h < 3.2 ? 1 : 3)); }
"""
const PAINT := """
uniform int style = 1;
uniform float natural = 1.0;                   // 0: colours that mean something (species, a gene) stay pure
uniform vec3 to_sun = vec3(0.0, 1.0, 0.0);
uniform bool lit = true;
vec3 lin(vec3 c) { return pow(max(c, vec3(0.0)), vec3(2.2)); }
// Its colour: v is how light (realistic) or which of five steps, 0..4 (pixel)
vec3 paint(vec3 own, float v, float wood) {
	float alive = smoothstep(0.03, 0.12, max(own.r, max(own.g, own.b)) - min(own.r, min(own.g, own.b)));   // (dead: grey)
	if (style == 1) {
		vec3 leaf = mix(pow(own, vec3(1.8)), vec3(0.085, 0.155, 0.035), 0.6 * natural * alive);
		return mix(leaf, mix(vec3(0.16), vec3(0.17, 0.125, 0.085), alive), wood) * v;
	}
	vec3 c = mix(own, mix(vec3(0.45), vec3(0.42, 0.29, 0.22), alive), wood) * (0.46 + 0.19 * v);
	return lin(v < 1.5 ? mix(c, vec3(0.11, 0.14, 0.25), 0.22) : c);
}
"""
const LIGHT := """
void light() {                                 // (in the sun or not, nothing between)
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * (ATTENUATION > 0.5 ? 0.72 : 0.14);
}
"""
const PLACE := """
uniform float size_scale = 1.0;
uniform bool land_on = false;
uniform sampler2D land_tex : filter_linear, repeat_enable;
uniform vec2 land_span = vec2(200.0);
uniform bool land_blocks = false;
//SLOPE
float own_number(vec3 o) { return fract(sin(dot(floor(o.xz * 8.0), vec2(12.9898, 78.233))) * 43758.5453); }
vec4 lifted(vec4 o) {
	if (land_on) {
		vec2 m = o.xz / land_span;
		o.y += land_blocks ? ground_at(land_tex, m * wide_(land_tex)) : textureLod(land_tex, m + 0.5 / wide_(land_tex), 0.0).r;
	}
	return o;
}
"""
## Near. The mesh: 1 m wide and high, from the ground; UV2: light, how much the wind moves it. bake: for the pictures
const NEAR := """
shader_type spatial;
render_mode /*MODE*/;
uniform sampler2D atlas : /*FILTER*/, repeat_disable;
uniform sampler2D rough : repeat_enable, filter_linear_mipmap;
uniform bool bake = false;
uniform vec3 dims = vec3(1.0);
uniform int part = 0;                          // 0 leaves, 1 wood, 2 the line around leaves, 3 around wood, 4 blades of grass
varying vec3 at;
varying vec3 face;
varying float sun;
varying float one;
//PLACE
//PAINT
float hash(vec2 p) {
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	return float((n ^ (n >> 15u)) * 2246822519u >> 8u) / 16777216.0;
}
void vertex() {
	vec3 sc = dims;
	vec4 o = MODEL_MATRIX[3];
	mat3 turn = mat3(1.0);
	one = 0.5;
	if (!bake) {
		sc = vec3(MODEL_MATRIX[0].x, MODEL_MATRIX[1].y, MODEL_MATRIX[2].z) * size_scale;
		one = own_number(o.xyz);
		o = lifted(o);
		o.y -= 0.5 * MODEL_MATRIX[1].y + 0.03;
		float c = cos(one * 6.2831853), s = sin(one * 6.2831853);
		turn = mat3(vec3(c, 0.0, -s), vec3(0.0, 1.0, 0.0), vec3(s, 0.0, c));
	}
	at = VERTEX * sc;
	face = normalize(NORMAL / sc);
	sun = dot(turn * face, to_sun);
	if (!bake) {
		float t = style == 2 ? floor(TIME * 6.0) / 6.0 : TIME;           // (pixels: in steps, like drawn frames)
		vec3 v = at;
		v += vec3(sin(t * 1.3 + o.x * 0.7 + v.y), 0.0, cos(t * 1.1 + o.z * 0.8 + v.x)) * UV2.y * min(0.035, 0.05 * sc.y);
		if (part == 3) v += face * 0.05;
		mat4 mv = VIEW_MATRIX * mat4(vec4(turn[0], 0.0), vec4(turn[1], 0.0), vec4(turn[2], 0.0), o);
		if (part == 2) {                                               // away from the camera: hidden behind other leaves
			vec3 eye = (mv * vec4(v, 1.0)).xyz;
			eye *= 1.0 + 0.12 * sc.x / max(2.0, length(mv[3].xyz));
			v = (inverse(mv) * vec4(eye, 1.0)).xyz;
		}
		MODELVIEW_MATRIX = mv;
		MODELVIEW_NORMAL_MATRIX = mat3(mv);
		VERTEX = v;
		NORMAL = face;
	}
}
void fragment() {
	float v = 1.0, wood = 0.0;
	vec4 p = texture(atlas, UV);
	if (bake && at.y < 0.0) discard;                                   // (in the ground: else it hangs in the picture below)
	if (part == 3) {
		v = -1.0;
	} else if (style == 1) {
		if (part == 1) {
			wood = 1.0;
			v = (0.35 + 1.1 * texture(rough, UV * vec2(1.5, 0.2)).r) * (0.75 + 0.5 * texture(rough, UV * 0.23).r);
		} else if (part == 4) {
			v = mix(0.45, 1.35, UV.y) * (0.8 + 0.4 * UV2.x);
		} else {
			float far = max(0.0, textureQueryLod(atlas, UV).x);
			if (p.a * (1.0 + far * 0.28) < 0.45) discard;                  // (far leaves don't get thin)
			v = clamp(dot(p.rgb / max(p.a, 0.05), vec3(0.21, 0.72, 0.07)) / 0.15, 0.0, 2.0) * mix(0.45, 1.05, UV2.x);
		}
		v *= 0.88 + 0.24 * one;
	} else if (part == 1) {
		vec3 n = normalize(face);
		vec3 along = abs(n.y) > 0.95 ? vec3(1.0, 0.0, 0.0) : normalize(cross(vec3(0.0, 1.0, 0.0), n));
		vec2 q = floor(vec2(dot(at, along), dot(at, cross(n, along))) * 16.0 + 0.001);
		float seed = floor(dot(n, vec3(7.0, 13.0, 23.0)) * 3.0);
		float groove = hash(vec2(q.x + seed * 5.0, floor(q.y / 5.0 + hash(vec2(q.x, seed)) * 4.0)) + 200.0);
		wood = 1.0;
		v = 2.0 + (groove > 0.72 ? -1.2 : (groove < 0.25 ? 0.8 : 0.0));
		if (!bake) v += sun * 1.5;
	} else {
		if (p.a < 0.5 || (p.g > 0.5) != (part == 2)) discard;
		v = part == 2 ? -1.0 : UV2.x * 4.0 + (floor(p.r * 255.0 / 16.0 + 0.5) - 2.0) * 0.85;
		if (!bake && part != 2) v += sun * 1.3;
	}
	if (bake) {                                                        // the picture: v, wood
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
		EMISSION = lin(vec3(style == 1 ? v * 0.5 : clamp((v + 2.0) / 8.0, 0.0, 1.0), wood, 0.0));
	} else {
		vec3 c;
		if (style == 2) {
			c = v < -0.5 && part >= 2 ? lin(mix(COLOR.rgb * 0.25, vec3(0.11, 0.14, 0.25), 0.45)) : paint(COLOR.rgb, clamp(floor(v + 0.5), 0.0, 4.0), wood);
			LIGHT_VERTEX += (VIEW_MATRIX * vec4(to_sun, 0.0)).xyz * (part == 1 ? 0.15 : 2.2);      // (a crown puts no spots on itself)
		} else {
			c = paint(COLOR.rgb, v, wood);
			if (part != 1) {
				NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz * (part == 4 ? 1.5 : 0.25) + normalize(NORMAL) * (FRONT_FACING ? 1.0 : -1.0));
				BACKLIGHT = c * vec3(0.95, 1.2, 0.5) * 0.45 * UV2.x;
			}
			ROUGHNESS = 0.8;
			SPECULAR = 0.2;
			AO = part == 1 ? 1.0 : UV2.x;
			AO_LIGHT_AFFECT = 0.3;
		}
		ALBEDO = lit ? c : vec3(0.0);
		if (!lit) EMISSION = c;
	}
}
"""
## Far: a square turned to the camera, with the picture of its kind from about that height
const FAR_CODE := """
shader_type spatial;
render_mode cull_disabled/*MODE*/;
uniform sampler2D pictures : /*FILTER*/, repeat_disable;
varying flat vec2 cell;
varying flat float flip;
varying flat vec3 mine;
//PLACE
//PAINT
//KIND
void vertex() {
	float w = MODEL_MATRIX[0].x, h = MODEL_MATRIX[1].y;
	vec4 o = MODEL_MATRIX[3];
	flip = own_number(o.xyz) > 0.5 ? -1.0 : 1.0;
	mine = COLOR.rgb * (0.9 + 0.2 * own_number(o.zyx + 3.0));
	o = lifted(o);
	vec3 to = CAMERA_POSITION_WORLD - o.xyz;
	float away = max(length(to), 0.01);
	to /= away;
	float up = clamp(round(asin(clamp(to.y, 0.0, 1.0)) / 1.5707963 * 3.0), 0.0, 3.0);
	cell = vec2(up, float(kind_of(w, h)));
	vec3 right = abs(to.y) > 0.999 ? INV_VIEW_MATRIX[0].xyz : normalize(cross(vec3(0.0, 1.0, 0.0), to));
	float tall = h * cos(up * 0.5235988) + w * sin(up * 0.5235988);
	vec3 p = o.xyz + (right * VERTEX.x * w + cross(to, right) * VERTEX.y * tall) * size_scale;
	vec3 eye = (VIEW_MATRIX * vec4(p, 1.0)).xyz;
	VERTEX = eye * (1.0 - min(0.5 * w / away, 0.5));       // (closer, the same on the screen: its lower half stays out of the ground)
	MODELVIEW_MATRIX = mat4(1.0);
	MODELVIEW_NORMAL_MATRIX = mat3(1.0);
}
void fragment() {
	vec2 uv = vec2((UV.x - 0.5) * flip + 0.5, UV.y);
	vec4 p = texture(pictures, (cell + clamp(uv, 0.004, 0.996)) / 4.0);
	if (p.a < (style == 1 ? 0.35 : 0.5)) discard;
	vec2 q = UV * 2.0 - 1.0;
	if (style == 2) q = (floor(UV * 32.0) + 0.5) / 16.0 - 1.0;
	vec3 n = normalize(vec3(q.x * 0.9, -q.y * 0.8 + 0.2, 0.7));
	n = normalize(n + (VIEW_MATRIX * vec4(0.0, 0.5, 0.0, 0.0)).xyz);
	vec3 c;
	if (style == 1) {
		c = paint(mine, p.r / p.a * 1.25, clamp(p.g / p.a, 0.0, 1.0));      // (as dark as the near ones with their own shade)
		NORMAL = n;
		BACKLIGHT = c * vec3(0.95, 1.2, 0.5) * 0.25;
		ROUGHNESS = 0.85;
		SPECULAR = 0.15;
	} else if (p.b > 0.5) {
		c = lin(mix(mine * 0.25, vec3(0.11, 0.14, 0.25), 0.45));
	} else {
		c = paint(mine, clamp(floor(p.r * 8.0 - 2.0 + 1.3 * dot(n, (VIEW_MATRIX * vec4(to_sun, 0.0)).xyz) + 0.5), 0.0, 4.0), p.g);
	}
	ALBEDO = lit ? c : vec3(0.0);
	if (!lit) EMISSION = c;
}
"""

var style := 0
var done := false                              # made: can be drawn
var far := QuadMesh.new()                      # for the view's own layers of plants
var near_count := 0
var _mats: Array[ShaderMaterial] = []
var _near: Array[MultiMeshInstance3D] = []     # per kind
var _lines: Array[MultiMeshInstance3D] = []    # ... the dark line around them (pixel)
var _parts := []                               # per part of the plants, per kind: the near ones' instances
var _shapes := []                              # per kind: [[arrays, part, atlas or null] ...], its real size
var _sizes: Array[Vector3] = []


static func possible() -> bool:
	return ResourceLoader.exists(FROM + "tr_real.gd") and ResourceLoader.exists(FROM + "tr_pixel_3d.gd") and ResourceLoader.exists(FROM + "tr_map.gd")


static func kind_of(w: float, h: float) -> int:
	return HERB if h < 0.9 else (SLIM if h > 2.0 * w else (BUSH if h < 3.2 else WIDE))


## Makes the shapes and their pictures (a few frames). params: what the view's shaders already know.
func build(s: int, parts: int, params: Dictionary) -> void:
	style = s
	for k in parts:
		var a := []
		for i in KINDS:
			a.append(PackedFloat32Array())
		_parts.append(a)
	var map: RefCounted = load(FROM + "tr_map.gd").new()
	if style == REAL:
		await _real(map)
	else:
		_pixel(map)
	var bakes := []
	for kind in KINDS:
		var body := ArrayMesh.new()
		var line := ArrayMesh.new()
		var pics := []
		for p: Array in _shapes[kind]:
			var m: ArrayMesh = line if p[1] in [2, 3] else body
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, p[0])
			var mat := _near_mat(p[1], p[2])
			m.surface_set_material(m.get_surface_count() - 1, mat)
			if m == body:
				var b: ShaderMaterial = mat.duplicate()
				b.set_shader_parameter("bake", true)
				b.set_shader_parameter("dims", _sizes[kind])
				pics.append([p[0], b])
		bakes.append(pics)
		_near.append(_layer(body, true))
		_lines.append(_layer(line, false) if line.get_surface_count() > 0 else null)
		if _lines[kind] != null:
			_lines[kind].multimesh = _near[kind].multimesh.duplicate()
			_lines[kind].multimesh.mesh = line
	var img: Image = await _pictures(bakes)
	var f := ShaderMaterial.new()
	f.shader = Shader.new()
	f.shader.code = _fill_in(FAR_CODE).replace("//KIND", KIND)
	f.set_shader_parameter("style", style)
	if img != null:
		f.set_shader_parameter("pictures", ImageTexture.create_from_image(img))
	_mats.append(f)
	far.size = Vector2.ONE
	far.material = f
	_shapes.clear()
	for key: String in params:
		param(key, params[key])
	done = true


func param(name_: String, v: Variant) -> void:
	for m in _mats:
		m.set_shader_parameter(name_, v)


func show_near(on: bool) -> void:
	for m in _near + _lines:
		if m != null:
			m.visible = on


## Takes the close plants out of one part's instances (16 numbers each, n of them) and draws them as real shapes.
func split(k: int, data: PackedFloat32Array, n: int, eye: Vector3, ground: float) -> PackedFloat32Array:
	var mine: Array = _parts[k]
	var found := []                               # per kind: how near for its size, and where in data
	for i in KINDS:
		found.append(PackedVector2Array())
	var most := REACH_MAX * REACH_MAX
	var high := eye.y - ground
	var o := 0
	for i in n:
		var x := data[o + 3] - eye.x
		var z := data[o + 11] - eye.z
		var d := x * x + z * z + high * high
		if d < most:
			var w := data[o]
			var h := data[o + 5]
			var r := clampf(REACH * maxf(w, h), REACH_MIN, REACH_MAX)
			if d < r * r:
				found[kind_of(w, h)].append(Vector2(d / (r * r), i))
		o += 16
	for kind in KINDS:
		var list: PackedVector2Array = found[kind]
		var most_: int = MOST[kind] / _parts.size()
		if list.size() > most_:                    # (too many: the nearest ones)
			list.sort()
			list.resize(most_)
		var got := PackedFloat32Array()
		for q in list:
			o = int(q.y) * 16
			got.append_array(data.slice(o, o + 16))
			data[o] = 0.0                          # (its picture: no size, not drawn)
			data[o + 5] = 0.0
			data[o + 10] = 0.0
		mine[kind] = got
	return data


## Shows what split() found, once per frame.
func show_split() -> void:
	near_count = 0
	for kind in KINDS:
		var all := PackedFloat32Array()
		for p: Array in _parts:
			all.append_array(p[kind])
		var n := all.size() / 16
		near_count += n
		for m: MultiMeshInstance3D in [_near[kind], _lines[kind]]:
			if m == null:
				continue
			var mm := m.multimesh
			if mm.instance_count < n:
				mm.instance_count = maxi(n * 3 / 2, 16)
			if mm.instance_count > 0:
				var full := all.duplicate()
				full.resize(mm.instance_count * 16)
				mm.buffer = full
				mm.visible_instance_count = n


func _layer(mesh: Mesh, shadow: bool) -> MultiMeshInstance3D:
	var m := MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	m.multimesh = mm
	m.extra_cull_margin = 64.0                    # (the shader lifts them to the ground)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	return m


func _fill_in(code: String) -> String:
	if style == PIXEL:
		code += LIGHT
	return code.replace("//PLACE", PLACE.replace("//SLOPE", Land.SLOPE)).replace("//PAINT", PAINT) \
			.replace("/*FILTER*/", "source_color, filter_linear_mipmap_anisotropic" if style == REAL and code.begins_with(NEAR.left(40)) and code.contains("atlas") \
			else ("filter_linear_mipmap" if style == REAL else "filter_nearest"))


func _near_mat(part: int, atlas: Texture2D) -> ShaderMaterial:
	var mode := "cull_back" if part == 1 else ("cull_front, unshaded" if part == 3 else ("cull_disabled, unshaded" if part == 2 else "cull_disabled"))
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = _fill_in(NEAR).replace("/*MODE*/", mode + (", specular_disabled" if style == PIXEL and part < 2 else ""))
	mat.set_shader_parameter("style", style)
	mat.set_shader_parameter("part", part)
	mat.set_shader_parameter("rough", _rough)
	if atlas != null:
		mat.set_shader_parameter("atlas", atlas)
	_mats.append(mat)
	return mat


# --- The shapes, from the test scene

var _rough: Texture2D

func _real(map: RefCounted) -> void:
	var r: RefCounted = load(FROM + "tr_real.gd").new()
	r._map = map
	r._rng.seed = map.SEED
	_rough = r._texture(r._noise(FastNoiseLite.TYPE_SIMPLEX, 0.014, FastNoiseLite.FRACTAL_RIDGED, 4))
	var img: Image = null
	if DisplayServer.get_name() != "headless":
		img = await load(FROM + "tr_sprites.gd").paint(self, Vector2i(r.CELL * 4, r.CELL * 2), r._draw_twigs, true)
	if img == null:
		img = Image.create_empty(8, 4, false, Image.FORMAT_RGBA8)
	img.resize(img.get_width() / 2, img.get_height() / 2, Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps()
	var atlas := ImageTexture.create_from_image(img)
	_keep([[_tuft(r._rng), 4, null]])
	for m: Array in [r._tree(map.BUSH, 1), r._pine(1), r._tree(map.OAK, 1)]:
		_keep([[m[0].surface_get_arrays(0), 1, null], [m[1].surface_get_arrays(0), 0, atlas]])


func _pixel(map: RefCounted) -> void:
	var p: RefCounted = load(FROM + "tr_pixel_3d.gd").new()
	p._map = map
	p._rng.seed = map.SEED
	p._low = load(FROM + "tr_low_poly.gd").new()
	p._low._map = map
	p._low._rng.seed = map.SEED
	p._draw_all()
	var img := Image.create_empty(p._wide, p._tall, false, Image.FORMAT_RGBA8)
	for key: String in p._pictures:
		for q: Array in p._pictures[key]:
			img.blit_rect(q[0], Rect2i(Vector2i.ZERO, q[0].get_size()), Vector2i(q[1], 0))
	var atlas := ImageTexture.create_from_image(img)
	for kind: int in [map.GRASS, map.BUSH, map.PINE, map.OAK]:
		var leaves: Array = p._leaves(kind, 1).surface_get_arrays(0)
		var list := [[leaves, 0, atlas]]
		if kind != map.GRASS:
			list.append([leaves.duplicate(true), 2, atlas])
		if kind <= map.MAPLE:
			var wood: ArrayMesh = p._solid(kind, 1)
			list.append([wood.surface_get_arrays(0), 1, null])
			list.append([p._smooth(wood).surface_get_arrays(0), 3, null])
		_keep(list)


## Blades of grass from one foot
func _tuft(rng: RandomNumberGenerator) -> Array:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var c := PackedColorArray()
	for k in 22:
		var a := k * 2.39996
		var out := Vector3(cos(a), 0, sin(a))
		var far_ := sqrt((k + 0.5) / 22.0)
		var tall := rng.randf_range(0.7, 1.0) * (1.0 - 0.35 * far_)
		var side := out.cross(Vector3.UP).rotated(Vector3.UP, rng.randf_range(-0.7, 0.7)) * rng.randf_range(0.022, 0.035)
		var pts: Array[Vector3] = []
		for t: float in [0.0, 0.4, 0.75, 1.0]:
			pts.append(out * (0.12 * far_ + 0.38 * far_ * t * t) + Vector3(0, tall * t * (1.12 - 0.12 * t), 0))
		for i in 3:
			var t0: float = [0.0, 0.4, 0.75][i]
			var t1: float = [0.4, 0.75, 1.0][i]
			var s0 := side * (1.0 - 0.6 * t0)
			var s1 := side * (1.0 - 0.6 * t1) * (0.0 if i == 2 else 1.0)
			for q: Array in [[pts[i] - s0, t0], [pts[i] + s0, t0], [pts[i + 1] - s1, t1], [pts[i + 1] - s1, t1], [pts[i] + s0, t0], [pts[i + 1] + s1, t1]]:
				v.append(q[0])
				n.append((out * 0.4 + Vector3.UP).normalized())
				uv.append(Vector2(0.5, q[1]))
				c.append(Color(lerpf(0.5, 1.0, q[1]), 0.0, q[1]))
	var a_ := []
	a_.resize(Mesh.ARRAY_MAX)
	a_[Mesh.ARRAY_VERTEX] = v
	a_[Mesh.ARRAY_NORMAL] = n
	a_[Mesh.ARRAY_TEX_UV] = uv
	a_[Mesh.ARRAY_COLOR] = c
	return a_


## One kind, made 1 m wide and high; its vertex colours become UV2 (a MultiMesh mixes them with the plant's own colour).
func _keep(list: Array) -> void:
	var r := 0.001
	var top := 0.001
	for p: Array in list:
		for q: Vector3 in p[0][Mesh.ARRAY_VERTEX]:
			r = maxf(r, Vector2(q.x, q.z).length())
			top = maxf(top, q.y)
	var size := Vector3(2.0 * r, top, 2.0 * r)
	for p: Array in list:
		var a: Array = p[0]
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
		var two := PackedVector2Array()
		two.resize(v.size())
		for i in v.size():
			v[i] /= size
			n[i] = (n[i] * size).normalized()      # (the shader divides by the body's size)
			if p[1] in [0, 2, 4]:
				var c: Color = a[Mesh.ARRAY_COLOR][i]
				two[i] = Vector2(c.r, c.b)
		var b := []
		b.resize(Mesh.ARRAY_MAX)
		b[Mesh.ARRAY_VERTEX] = v
		b[Mesh.ARRAY_NORMAL] = n
		b[Mesh.ARRAY_TEX_UV] = a[Mesh.ARRAY_TEX_UV]
		b[Mesh.ARRAY_TEX_UV2] = two
		b[Mesh.ARRAY_INDEX] = a[Mesh.ARRAY_INDEX]
		p[0] = b
	_shapes.append(list)
	_sizes.append(size)


## Every kind (down) seen from four heights (across), each filling its square.
func _pictures(kinds: Array) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var px: int = FAR[style]
	var fine := 2 if style == REAL else 1
	var view := SubViewport.new()
	view.size = Vector2i(VIEWS, KINDS) * px * fine
	view.own_world_3d = true
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(view)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = KINDS
	cam.near = 0.1
	cam.far = 20.0
	cam.position = Vector3(VIEWS / 2.0, -KINDS / 2.0, 10.0)
	view.add_child(cam)
	cam.current = true
	var keep := 1.0 - 4.0 / px                      # (a free edge around each)
	for kind in KINDS:
		var size := _sizes[kind]
		for e in VIEWS:
			var up := e * PI / 6.0
			var tall := size.y * cos(up) + size.x * sin(up)
			var b := Basis.from_scale(Vector3(keep / size.x, keep / tall, 1.0 / (size.x + size.y))) * Basis(Vector3.RIGHT, up) * Basis.from_scale(size)
			var mid := b * Vector3(0, 0.5, 0)
			for p: Array in kinds[kind]:
				var m := MeshInstance3D.new()
				var mesh := ArrayMesh.new()
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, p[0])
				m.mesh = mesh
				m.material_override = p[1]
				m.transform = Transform3D(b, Vector3(e + 0.5, -kind - 0.5, 0.0) - mid)
				view.add_child(m)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := view.get_texture().get_image()
	view.queue_free()
	img.convert(Image.FORMAT_RGBA8)
	if style == REAL:
		img.resize(VIEWS * px, KINDS * px, Image.INTERPOLATE_BILINEAR)
		img.generate_mipmaps()
		return img
	var out := img.duplicate() as Image            # (the dark line around it)
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.5:
				continue
			for d: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var q := Vector2i(x, y) + d
				if q.x >= 0 and q.y >= 0 and q.x < img.get_width() and q.y < img.get_height() and img.get_pixelv(q).a > 0.5:
					out.set_pixel(x, y, Color(0, 0, 1, 1))
					break
	return out

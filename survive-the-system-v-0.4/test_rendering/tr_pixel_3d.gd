extends RefCounted
## Style 6, pixel 3D: trunks, branches and rocks are low poly shapes with pixels on them and a dark
## outline. Leaves are small pixel pictures on many quads that look in different directions.

const LowPoly := preload("res://test_rendering/tr_low_poly.gd")
const Sprites := preload("res://test_rendering/tr_sprites.gd")
const PixelArt := preload("res://test_rendering/tr_pixel.gd")
const PX := 16.0                               # pixels per metre, the same everywhere
const LINE := 0.05                             # width of the outline of trunks and rocks, metres
const INK := Color("1d2440")

const LIGHT := """
void light() {                                 // (in the sun or not, nothing between)
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * (ATTENUATION > 0.5 ? 0.72 : 0.14);
}
"""
## Trunks and rocks: pixels lie flat on each face
const SOLID := """
shader_type spatial;
render_mode specular_disabled;
uniform vec3 to_sun;
uniform vec3 colour;
uniform vec3 marks;
uniform int kind = 0;                          // 0 bark, 1 birch, 2 rock
varying vec3 at;
varying vec3 face;
varying float sun;
//NOISE
void vertex() {
	at = VERTEX;
	face = NORMAL;
	sun = dot(normalize(mat3(MODEL_MATRIX) * NORMAL), to_sun);
}
void fragment() {
	vec3 n = normalize(face);
	vec3 along = abs(n.y) > 0.95 ? vec3(1.0, 0.0, 0.0) : normalize(cross(vec3(0.0, 1.0, 0.0), n));
	vec3 up = cross(n, along);
	vec2 q = floor(vec2(dot(at, along), dot(at, up)) * 16.0 + 0.001);
	float seed = floor(dot(n, vec3(7.0, 13.0, 23.0)) * 3.0);      // (another pattern on each face)
	float level = 2.0 + sun * 1.5;
	if (kind == 0) {
		float groove = hash(vec2(q.x + seed * 5.0, floor(q.y / 5.0 + hash(vec2(q.x, seed)) * 4.0)) + 200.0);
		level += groove > 0.72 ? -1.2 : (groove < 0.25 ? 0.8 : 0.0);
	} else if (kind == 2) {
		float s = hash(floor(q / vec2(3.0, 2.0)) + 200.0 + seed);
		level += s > 0.8 ? -0.9 : (s < 0.16 ? 0.8 : 0.0);
		if (hash(q + 300.0 + seed) > 0.94) level -= 1.0;
	}
	level = clamp(floor(level + 0.5), 0.0, 4.0);
	vec3 c = colour * (0.46 + 0.19 * level);
	if (level < 1.5) c = mix(c, vec3(0.11, 0.14, 0.25), 0.22);
	if (kind == 1 && hash(vec2(floor(q.x / 3.0 + hash(vec2(q.y + 200.0, seed + 90.0)) * 3.0), q.y) + 200.0 + seed) > 0.86) c = marks;
	if (kind == 2 && n.y > 0.55 && hash(floor(q / 2.0) + 500.0) > 0.62) c = vec3(0.42, 0.56, 0.30) * (0.7 + 0.12 * level);   // (moss)
	ALBEDO = lin(c);
	LIGHT_VERTEX += NORMAL * 0.12;
}
""" + LIGHT
const OUTLINE := """
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform vec3 colour;
uniform float width = 0.05;
void vertex() { VERTEX += NORMAL * width; }
void fragment() { ALBEDO = pow(colour, vec3(2.2)); }
"""
## Leaves. The picture holds a shade (r) and the line around it (g). The lines are drawn apart, pushed
## back into the crown, so other leaves hide them and they show only around the whole crown.
const LEAF := """
shader_type spatial;
render_mode specular_disabled, cull_disabled;
uniform sampler2D atlas : filter_nearest, repeat_disable;
uniform sampler2D palette : filter_nearest, repeat_disable;
uniform vec3 to_sun;
uniform float sway = 0.03;
varying float tone;
varying flat float row;
//NOISE
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float s = dot(normalize(mat3(MODEL_MATRIX) * NORMAL), to_sun);
	tone = COLOR.r * 4.0 + s * 1.3;
	row = floor(COLOR.g * 255.0 + 0.5);
	float beat = floor(TIME * 6.0) / 6.0;        // (moves in steps, like drawn frames)
	VERTEX.x += sin(beat * 1.6 + w.x * 0.7 + w.z * 0.5 + VERTEX.y) * sway * COLOR.b;
	VERTEX.z += sin(beat * 1.3 + w.z * 0.8) * sway * COLOR.b;
	//PUSH
}
void fragment() {
	vec4 p = texture(atlas, UV);
	if (p.a < 0.5 || p.g > 0.5) discard;
	float shade = floor(p.r * 255.0 / 16.0 + 0.5);
	float level = shade > 4.5 ? shade : clamp(floor(tone + (shade - 2.0) * 0.85 + 0.5), 0.0, 4.0);
	vec3 c = texture(palette, (vec2(level, row) + 0.5) / vec2(8.0, 16.0)).rgb;
	ALBEDO = lin(c);
	LIGHT_VERTEX += (VIEW_MATRIX * vec4(to_sun, 0.0)).xyz * 2.2;      // (a crown puts no spots on itself)
}
""" + LIGHT

## Away from the camera, so the place on the screen stays the same
const PUSH := """
	vec3 eye = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	eye *= 1.0 + push / max(2.0, length(MODELVIEW_MATRIX[3].xyz));      // (one factor per plant: no gaps)
	VERTEX = (inverse(MODELVIEW_MATRIX) * vec4(eye, 1.0)).xyz;
"""
const LEAF_LINE := """
	if (texture(atlas, UV).g < 0.5) discard;
	vec3 c = mix(texture(palette, vec2(0.5 / 8.0, (row + 0.5) / 16.0)).rgb * 0.5, vec3(0.11, 0.14, 0.25), 0.45);
	ALBEDO = lin(c);
}
"""

var _map: RefCounted
var _rng := RandomNumberGenerator.new()
var _low: RefCounted                           # makes the faces
var _pictures := {}                            # name -> Array of [Image, x in the atlas]
var _wide := 0
var _tall := 0
var _v := PackedVector3Array()
var _n := PackedVector3Array()
var _uv := PackedVector2Array()
var _c := PackedColorArray()


func build(root: Node3D, map: RefCounted) -> void:
	_map = map
	_rng.seed = map.SEED
	_low = LowPoly.new()
	_low._map = map
	_low._rng.seed = map.SEED
	var sun: Vector3 = Basis.from_euler(Vector3(deg_to_rad(-48.0), deg_to_rad(-75.0), 0.0)).z
	_draw_all()
	var atlas := Image.create_empty(_wide, _tall, false, Image.FORMAT_RGBA8)
	for key: String in _pictures:
		for p: Array in _pictures[key]:
			atlas.blit_rect(p[0], Rect2i(Vector2i.ZERO, p[0].get_size()), Vector2i(p[1], 0))
	var atlas_tex := ImageTexture.create_from_image(atlas)
	var palette := ImageTexture.create_from_image(_palette())
	for kind in map.KINDS:
		var code := LEAF.replace("//NOISE", Sprites.NOISE)
		var leaf := LowPoly.shaded(code)
		var line := LowPoly.shaded(code.get_slice("void fragment() {", 0).replace("specular_disabled", "unshaded, shadows_disabled") \
				.replace("uniform float sway", "uniform float push = 1.0;\nuniform float sway").replace("//PUSH", PUSH) + "void fragment() {" + LEAF_LINE)
		for mat: ShaderMaterial in [leaf, line]:
			mat.set_shader_parameter("atlas", atlas_tex)
			mat.set_shader_parameter("palette", palette)
			mat.set_shader_parameter("to_sun", sun)
			mat.set_shader_parameter("sway", 0.06 if kind >= map.GRASS else 0.035)
		line.set_shader_parameter("push", [1.3, 0.7, 0.8, 1.1, 0.6, 0.0, 0.0, 0.0][kind])
		var solid := LowPoly.shaded(SOLID.replace("//NOISE", Sprites.NOISE))
		var ink := LowPoly.shaded(OUTLINE)
		if kind <= map.MAPLE or kind == map.ROCK:
			var c: Color = map.BARK[kind] if kind <= map.MAPLE else map.COLOURS[kind][1]
			solid.set_shader_parameter("to_sun", sun)
			solid.set_shader_parameter("colour", _rgb(c))
			solid.set_shader_parameter("marks", _rgb(map.BARK_MARK))
			solid.set_shader_parameter("kind", 1 if kind == map.BIRCH else (2 if kind == map.ROCK else 0))
			ink.set_shader_parameter("colour", _rgb(c.darkened(0.7).lerp(INK, 0.5)))
			ink.set_shader_parameter("width", LINE)
		for v in 3:
			var spots: Array[Transform3D] = []
			for o: Dictionary in map.items:
				if o.kind == kind and o.v == v:
					spots.append(Transform3D(Basis(Vector3.UP, o.turn), o.pos - Vector3(0, 0.06, 0)))
			if kind <= map.MAPLE or kind == map.ROCK:
				var mesh := _solid(kind, v)
				LowPoly.many(root, mesh, solid, spots, true)
				LowPoly.many(root, _smooth(mesh), ink, spots, false)
			if kind != map.ROCK:
				var leaves := _leaves(kind, v)
				LowPoly.many(root, leaves, leaf, spots, kind < map.GRASS)
				if kind < map.GRASS:
					LowPoly.many(root, leaves, line, spots, false)
	Sprites.ground(root, map, _finer(PixelArt.GROUND))
	Sprites.pond(root, map, _finer(PixelArt.WATER))


## The ground of the pixel art style in the pixel size of this one
func _finer(code: String) -> String:
	return code.replace("10.0", "16.0").replace("480.0", "768.0")


func _rgb(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)


# --- Trunks, branches, rocks

func _solid(kind: int, v: int) -> ArrayMesh:
	var h: float = _map.TALL[kind][v]
	if kind == _map.ROCK:
		for b: Vector4 in _map.blobs(kind, v):
			_low._blob(b, kind, h)
		return _low._done()
	_low._trunk(kind, v, h)
	var r: float = _map.trunk_r(kind, v)
	if kind == _map.OAK or kind == _map.MAPLE:
		var list: Array[Vector4] = _map.blobs(kind, v)
		for i in range(1, list.size() - 1):
			var b := list[i]
			var y := h * _rng.randf_range(0.27, 0.42)
			_branch(Vector3(0, y, 0), Vector3(b.x, b.y - b.w * 0.15, b.z), r * 0.5)
	elif kind == _map.BIRCH:
		for i in 4:
			var a := i * 2.4
			var y := h * (0.36 + 0.1 * i)
			_branch(Vector3(0, y, 0), Vector3(cos(a) * 0.1 * h, y + 0.1 * h, sin(a) * 0.1 * h), r * 0.4)
	return _low._done()


## Four sides, thinner at the end
func _branch(from: Vector3, to: Vector3, r: float) -> void:
	var way := (to - from).normalized()
	var x := way.cross(Vector3.UP).normalized()
	var y := x.cross(way)
	var mid := (from + to) / 2.0
	for k in 4:
		var a := x * cos(k * TAU / 4.0) + y * sin(k * TAU / 4.0)
		var b := x * cos((k + 1) * TAU / 4.0) + y * sin((k + 1) * TAU / 4.0)
		_low._tri(from + a * r, from + b * r, to + a * r * 0.4, mid, Color.WHITE)
		_low._tri(from + b * r, to + b * r * 0.4, to + a * r * 0.4, mid, Color.WHITE)


## The same shape with round normals, so it can swell without opening at the edges
func _smooth(mesh: ArrayMesh) -> ArrayMesh:
	var a := mesh.surface_get_arrays(0)
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var n: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
	var sum := {}
	for i in v.size():
		var key := v[i].snapped(Vector3.ONE * 0.002)
		sum[key] = sum.get(key, Vector3.ZERO) + n[i]
	for i in v.size():
		n[i] = (sum[v[i].snapped(Vector3.ONE * 0.002)] as Vector3).normalized()
	a[Mesh.ARRAY_NORMAL] = n
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return out


# --- Leaves

func _leaves(kind: int, v: int) -> ArrayMesh:
	var h: float = _map.TALL[kind][v]
	match kind:
		_map.PINE:
			_pine(v, h)
		_map.GRASS, _map.FLOWER:
			var turn := _rng.randf() * PI
			for k in 3:
				var side := Vector3(cos(turn + k * PI / 3.0), 0, sin(turn + k * PI / 3.0))
				var p: Array = _pick("grass" if kind == _map.GRASS else "flower")
				_quad(p, side * _rng.randf_range(-0.05, 0.05), side, Vector3.UP, Vector3.UP, 0.4, kind + (v if kind == _map.FLOWER else 0), true)
		_:
			var middle := Vector3(0, h * (0.6 if kind != _map.BUSH else 0.3), 0)
			for b: Vector4 in _map.blobs(kind, v):
				_crown_part(kind, b, middle, h)
	return _mesh()


## Quads spread over a ball, each turned its own way
func _crown_part(kind: int, b: Vector4, middle: Vector3, h: float) -> void:
	var at := Vector3(b.x, b.y, b.z)
	var many := clampi(int(b.w * b.w * [9.0, 0.0, 26.0, 11.0, 34.0][kind]) + 6, 7, 26)
	var name: String = ["oak", "", "birch", "maple", "bush"][kind]
	for i in many:
		var y := 1.0 - 2.0 * (i + 0.5) / many
		var a := i * 2.39996 + b.x * 9.0
		var out := Vector3(cos(a) * sqrt(1.0 - y * y), y, sin(a) * sqrt(1.0 - y * y))
		var p: Array = _pick(name)
		var reach := maxf(0.15, b.w - p[0].get_width() / PX * 0.32)
		var place := at + out * reach * _rng.randf_range(0.75, 1.05)
		var face := (out * 0.8 + Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()).normalized()).normalized()
		var side := Vector3.UP.cross(face)
		side = Vector3.RIGHT if side.length() < 0.1 else side.normalized()
		var up := face.cross(side)
		var round_ := (out * 0.55 + (place - middle).normalized() * 0.6).normalized()
		var tone := 0.36 + 0.13 * out.y + 0.3 * (place.y - middle.y) / (h * 0.4)
		_quad(p, place, side, up, round_, tone, kind)


func _pine(v: int, h: float) -> void:
	var list: Array[Vector3] = _map.tiers(v)
	for i in list.size():
		var t := list[i]
		var many := 9 if t.z > 1.2 else 7
		for k in many:
			var a := (k + 0.5 * (i % 2)) * TAU / many + _rng.randf_range(-0.12, 0.12)
			var out := Vector3(cos(a), 0, sin(a))
			var from := Vector3(0, lerpf(t.x, t.y, 0.5), 0)
			var to := out * t.z * _rng.randf_range(0.92, 1.1) + Vector3(0, t.x - 0.05, 0)
			var way := (to - from).normalized()
			var p := _bough(from.distance_to(to))
			var long: float = p[0].get_width() / PX
			var flat := way.cross(Vector3.UP).normalized()
			var above := flat.cross(way)
			for roll: float in [-0.6, 0.6]:           # two per branch, crossed
				var across := flat * cos(roll) + above * sin(roll)
				_quad(p, to - way * long * 0.5, way, across, (out + Vector3.UP * 0.45).normalized(), 0.32 + 0.24 * i / list.size(), 1)
	for k in 3:                                    # the tip
		var side := Vector3(cos(k * PI / 3.0), 0, sin(k * PI / 3.0))
		_quad(_bough(0.8), Vector3(0, h * 0.97, 0), Vector3.UP, side, Vector3.UP, 0.5, 1)


func _bough(long: float) -> Array:
	var best: Array = _pictures.bough[0]
	for p: Array in _pictures.bough:
		if absf(p[0].get_width() / PX - long) < absf(best[0].get_width() / PX - long):
			best = p
	return best


func _pick(name: String) -> Array:
	return _pictures[name][_rng.randi() % _pictures[name].size()]


## One picture in the world: x and y are the directions of its sides
func _quad(p: Array, at: Vector3, x: Vector3, y: Vector3, normal: Vector3, tone: float, row: int, foot := false) -> void:
	var size := Vector2(p[0].get_size())
	var a := x * size.x / PX / 2.0
	var b := y * size.y / PX / 2.0
	if foot:
		at += b
	var u0: float = p[1] / float(_wide)
	var u1: float = (p[1] + size.x) / float(_wide)
	var v1 := size.y / _tall
	for k: Array in [[-1, 1, u0, 0.0], [1, 1, u1, 0.0], [-1, -1, u0, v1], [1, 1, u1, 0.0], [1, -1, u1, v1], [-1, -1, u0, v1]]:
		_v.append(at + a * k[0] + b * k[1])
		_n.append(normal)
		_uv.append(Vector2(k[2], k[3]))
		_c.append(Color(clampf(tone, 0.0, 1.0), row / 255.0, 0.0 if foot and k[1] < 0 else 1.0))


func _mesh() -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = _v
	a[Mesh.ARRAY_NORMAL] = _n
	a[Mesh.ARRAY_TEX_UV] = _uv
	a[Mesh.ARRAY_COLOR] = _c
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	_v = PackedVector3Array()
	_n = PackedVector3Array()
	_uv = PackedVector2Array()
	_c = PackedColorArray()
	return mesh


# --- Pictures: r = shade x 16 (0..4 dark to light, 5..7 petals), g = the line around

func _draw_all() -> void:
	for i in 4:
		_keep("oak", _cluster(26, [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1), Vector2i(1, 2)]))
		_keep("maple", _cluster(24, [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1), Vector2i(0, 2), Vector2i(2, 2)]))
		_keep("birch", _cluster(17, [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 1)]))
		_keep("bush", _cluster(17, [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]))
		_keep("grass", _grass())
		_keep("flower", _flower())
	for long: int in [12, 18, 25, 32, 40]:
		_keep("bough", _needles(long))


func _keep(name: String, img: Image) -> void:
	if not _pictures.has(name):
		_pictures[name] = []
	_pictures[name].append([img, _wide])
	_wide += img.get_width() + 1
	_tall = maxi(_tall, img.get_height())


func _dot(img: Image, x: int, y: int, shade: int) -> void:
	if x > 0 and y > 0 and x < img.get_width() - 1 and y < img.get_height() - 1:
		img.set_pixel(x, y, Color8(shade * 16, 0, 0))


## A bunch of single leaves, the lower ones first, each light on top and dark below
func _cluster(size: int, leaf: Array) -> Image:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var spots: Array[Vector2] = []
	var lobes := _rng.randf() * TAU
	for i in int(size * size / float(leaf.size()) * 1.15):
		var a := _rng.randf() * TAU
		var far := (0.8 + 0.2 * sin(a * 5.0 + lobes)) * (size / 2.0 - 1.5)
		spots.append(Vector2(cos(a), sin(a)) * sqrt(_rng.randf()) * far + Vector2.ONE * (size / 2.0 - 1.0))
	spots.sort_custom(func(p: Vector2, q: Vector2) -> bool: return p.y > q.y)
	for p in spots:
		var shade := 2 + (1 if _rng.randf() < 0.3 else 0) - (1 if _rng.randf() < 0.3 else 0)
		var flip := _rng.randf() < 0.5
		for d: Vector2i in leaf:
			var x := 2 - d.x if flip else d.x
			_dot(img, int(p.x) + x, int(p.y) + d.y, clampi(shade + (1 if d.y == 0 else (-1 if d.y == 2 else 0)), 0, 4))
	return _lined(img)


## A pine branch from the left (at the trunk) to the right, needles pointing outward
func _needles(long: int) -> Image:
	var high := int(long * 0.62) / 2 * 2 + 5
	var img := Image.create_empty(long + 2, high, false, Image.FORMAT_RGBA8)
	var mid := high / 2
	for x in range(1, long + 1):
		var t := float(x) / long
		var half := (high / 2.0 - 1.0) * minf(1.0, 0.45 + t * 1.6) * minf(1.0, (1.0 - t) * 2.2 + 0.08)
		for y in range(-mid, mid + 1):
			var needle := posmod(x - absi(y), 4)
			if absf(y) > half - (2.0 if needle == 0 else (1.0 if needle == 3 else 0.0)):
				continue
			_dot(img, x, mid + y, 1 if needle == 0 else (3 if needle == 2 and absi(y) > 1 else 2) if y != 0 else 1)
	return _lined(img)


func _grass() -> Image:
	var img := Image.create_empty(14, 12, false, Image.FORMAT_RGBA8)
	for k in 6:
		var x := 2.0 + k * 1.9
		var lean := (k - 2.5) * 0.14 + _rng.randf_range(-0.1, 0.1)
		var high := _rng.randi_range(4, 10)
		for y in high:
			img.set_pixel(clampi(int(x + lean * y), 0, 13), 11 - y, Color8(clampi(1 + y * 4 / high, 0, 4) * 16, 0, 0))
	return img


func _flower() -> Image:
	var img := Image.create_empty(14, 14, false, Image.FORMAT_RGBA8)
	for f: Vector2i in [Vector2i(3, _rng.randi_range(4, 6)), Vector2i(9, _rng.randi_range(7, 10))]:
		for y in f.y:
			img.set_pixel(f.x, 13 - y, Color8(16, 0, 0))
		img.set_pixel(f.x + 1, 12, Color8(48, 0, 0))
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				if absi(dx) + absi(dy) < 2:
					img.set_pixel(f.x + dx, 13 - f.y + dy, Color8(96 if dy > 0 else 80, 0, 0))
		img.set_pixel(f.x, 13 - f.y, Color8(112, 0, 0))
	return img


func _lined(img: Image) -> Image:
	var out := img.duplicate() as Image
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.5:
				continue
			for d: Vector2i in [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0)]:
				var p := Vector2i(x, y) + d
				if p.x >= 0 and p.y >= 0 and p.x < img.get_width() and p.y < img.get_height() and img.get_pixelv(p).a > 0.5:
					out.set_pixel(x, y, Color8(0, 255, 0))
					break
	return out


## One row of 8 colours per kind; the three flowers have a row each
func _palette() -> Image:
	var img := Image.create_empty(8, 16, false, Image.FORMAT_RGB8)
	for row in _map.KINDS + 2:
		var kind := mini(row, _map.FLOWER)
		for i in 5:
			var c: Color = _map.tone(kind, [0.05, 0.28, 0.5, 0.75, 0.97][i])
			img.set_pixel(i, row, c.lerp(INK, 0.28) if i == 0 else c)
		var petal: Color = _map.PETALS[clampi(row - _map.FLOWER, 0, 2)]
		img.set_pixel(5, row, petal)
		img.set_pixel(6, row, petal.darkened(0.2))
		img.set_pixel(7, row, Color("e09632"))
	return img

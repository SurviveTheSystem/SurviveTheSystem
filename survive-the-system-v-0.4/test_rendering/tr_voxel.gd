extends RefCounted
## Style 5, voxel: ground and plants made of cubes of 25 cm (12.5 cm for grass and flowers), with the
## corners between cubes darkened.

const LowPoly := preload("res://test_rendering/tr_low_poly.gd")
const CUBE := 0.25
const TONES := 6
const TRUNK := 7                               # cell values: 0 empty, 1..6 tones, 7 bark, 8 bark mark, 9 petal, 10 heart
const WATER := """
shader_type spatial;
render_mode specular_disabled;
varying vec3 w;
float hash(vec2 p) {                           // (of whole numbers)
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	return float((n ^ (n >> 15u)) * 2246822519u >> 8u) / 16777216.0;
}
void vertex() { w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 c = floor(w.xz / 0.25);
	float t = TIME * 0.7 + hash(c) * 6.28;
	float s = 0.5 + 0.5 * sin(t + c.x * 0.35 + c.y * 0.22);
	ALBEDO = mix(vec3(0.05, 0.22, 0.34), vec3(0.16, 0.44, 0.56), floor(s * 4.0) / 4.0);
	ALPHA = 0.84;
}
"""

var _map: RefCounted
var _rng := RandomNumberGenerator.new()
var _v := PackedVector3Array()
var _n := PackedVector3Array()
var _c := PackedColorArray()
var _i := PackedInt32Array()


func build(root: Node3D, map: RefCounted) -> void:
	_map = map
	_rng.seed = map.SEED
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	var ground := MeshInstance3D.new()
	ground.mesh = _ground()
	ground.material_override = mat
	root.add_child(ground)
	for kind in map.KINDS:
		for v in 3:
			var spots: Array[Transform3D] = []
			for o: Dictionary in map.items:
				if o.kind == kind and o.v == v:
					var x := (floorf(o.pos.x / CUBE) + 0.5) * CUBE
					var z := (floorf(o.pos.z / CUBE) + 0.5) * CUBE
					spots.append(Transform3D(Basis(Vector3.UP, roundf(o.turn / TAU * 4.0) * TAU / 4.0),
							Vector3(x, _step(x, z) * CUBE, z)))
			LowPoly.many(root, _plant(kind, v), mat, spots, kind < map.GRASS)
	var pond := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(20, 20)
	pond.mesh = plane
	pond.position = Vector3(map.POND.x, map.WATER - 0.06, map.POND.y)
	pond.material_override = LowPoly.shaded(WATER)
	pond.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(pond)


## Cubes up to the ground's top there
func _step(x: float, z: float) -> int:
	return roundi(_map.height(x, z) / CUBE)


func _plant(kind: int, v: int) -> ArrayMesh:
	var s := CUBE if kind < _map.GRASS else CUBE / 2.0
	var h: float = _map.TALL[kind][v]
	var wide: float = _map.box(kind, v).x * (1.25 if kind == _map.ROCK else 1.0)
	var side := (ceili(wide / s / 2.0) + 2) * 2 + 1
	var n := Vector3i(side, ceili(h * 1.05 / s) + 4, side)
	var mid := side / 2
	var cells := PackedByteArray()
	cells.resize(n.x * n.y * n.z)
	var put := func(x: int, y: int, z: int, what: int) -> void:
		if x > 0 and y > 0 and z > 0 and x < n.x - 1 and y < n.y - 1 and z < n.z - 1:
			cells[x + n.x * (y + n.y * z)] = what
	if kind <= _map.MAPLE:
		var r: float = maxf(_map.trunk_r(kind, v) / s, 0.4)
		var top : float = h * [0.6, 0.85, 0.85, 0.55][kind] / s
		for y in range(1, int(top)):
			var w := ceili(r * lerpf(1.0, 0.5, y / top) + (0.6 if y < 3 and kind != _map.BIRCH else 0.0) - 0.5)
			for z in range(-w, w + 1):
				for x in range(-w, w + 1):
					if w < 2 or absi(x) + absi(z) < w * 2:
						put.call(mid + x, y, mid + z, TRUNK + (1 if kind == _map.BIRCH and _rng.randf() < 0.25 else 0))
	match kind:
		_map.PINE:
			for t: Vector3 in _map.tiers(v):
				for y in range(int(t.x / s), int(t.y / s) + 1):
					var r := t.z / s * (1.0 - (y * s - t.x) / (t.y - t.x)) + 0.35
					for z in range(-ceili(r), ceili(r) + 1):
						for x in range(-ceili(r), ceili(r) + 1):
							if Vector2(x, z).length() < r + _rng.randf_range(-0.7, 0.3):
								put.call(mid + x, y, mid + z, 1 + clampi(int(_rng.randf_range(0.8, 3.2) + 1.6 * Vector2(x, z).length() / r * (t.x / h + 0.3)), 0, 5))
		_map.GRASS:
			for k in 6:
				var x := _rng.randi_range(-2, 2)
				var z := _rng.randi_range(-2, 2)
				var tall := _rng.randi_range(1, int(h / s))
				for y in tall:
					put.call(mid + clampi(x, -mid + 1, mid - 1), y + 1, mid + clampi(z, -mid + 1, mid - 1), 2 + mini(y, 3))
		_map.FLOWER:
			for f: Vector2i in [Vector2i(-1, -1), Vector2i(2, 1)]:
				for y in 3:
					put.call(mid + f.x, y + 1, mid + f.y, 3)
				put.call(mid + f.x, 4, mid + f.y, 10)
				for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					put.call(mid + f.x + d.x, 4, mid + f.y + d.y, 9)
		_:
			var ragged := 0.1 if kind == _map.ROCK else 0.6
			for b: Vector4 in _map.blobs(kind, v):
				var r := b.w / s
				var c := Vector3(b.x, b.y, b.z) / s
				for z in range(floori(c.z - r), ceili(c.z + r) + 1):
					for y in range(maxi(1, floori(c.y - r)), ceili(c.y + r) + 1):
						for x in range(floori(c.x - r), ceili(c.x + r) + 1):
							if (Vector3(x, y, z) - c).length() < r + _rng.randf_range(-ragged, ragged * 0.5):
								var t := 0.3 + 0.3 * (y - c.y) / r + 0.3 * (y * s / h - 0.5) + _rng.randf_range(0.0, 0.4)
								put.call(mid + x, y, mid + z, 1 + clampi(int(t * TONES), 0, TONES - 1))
	var colours := PackedColorArray()
	for k in TONES:
		colours.append(_map.tone(kind, 0.1 + 0.75 * k / (TONES - 1)))
	colours.append(_map.BARK[mini(kind, 3)])
	colours.append(_map.BARK_MARK)
	colours.append(_map.PETALS[v])
	colours.append(Color("e8a33a") if v != 2 else Color("b8692c"))
	return _cubes(cells, n, colours, s)


## The faces between a full and an empty cell. The grid's outer cells must be empty.
func _cubes(cells: PackedByteArray, n: Vector3i, colours: PackedColorArray, s: float) -> ArrayMesh:
	var strides := [1, n.x, n.x * n.y]
	var axes := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	var origin := Vector3(-n.x / 2.0, -1.0, -n.z / 2.0)
	for z in range(1, n.z - 1):
		for y in range(1, n.y - 1):
			for x in range(1, n.x - 1):
				var i := x + n.x * (y + n.y * z)
				if cells[i] == 0:
					continue
				var mid := origin + Vector3(x + 0.5, y + 0.5, z + 0.5)
				for axis in 3:
					for way: int in [-1, 1]:
						var out: int = i + strides[axis] * way
						if cells[out] != 0:
							continue
						var du: int = strides[(axis + 1) % 3]
						var dv: int = strides[(axis + 2) % 3] * way
						var ao := PackedFloat32Array()
						for q: Vector2i in [Vector2i(-1, -1), Vector2i(1, -1), Vector2i(1, 1), Vector2i(-1, 1)]:
							var a := int(cells[out + q.x * du] != 0)
							var b := int(cells[out + q.y * dv] != 0)
							ao.append(0.0 if a + b == 2 else 1.0 - (a + b + int(cells[out + q.x * du + q.y * dv] != 0)) / 3.0)
						var face: Vector3 = axes[axis] * way
						_face(mid + face * 0.5, axes[(axis + 1) % 3] * 0.5, axes[(axis + 2) % 3] * 0.5 * way, face, s,
								colours[cells[i] - 1], ao)
	return _done()


func _face(mid: Vector3, u: Vector3, v: Vector3, face: Vector3, s: float, colour: Color, ao: PackedFloat32Array) -> void:
	var at := _v.size()
	_v.append_array([(mid - u - v) * s, (mid + u - v) * s, (mid + u + v) * s, (mid - u + v) * s])
	_n.append_array([face, face, face, face])
	for k in 4:
		var c := colour * lerpf(0.55, 1.0, ao[k])
		c.a = 1.0
		_c.append(c)
	if ao[0] + ao[2] >= ao[1] + ao[3]:
		_i.append_array([at, at + 2, at + 1, at, at + 3, at + 2])
	else:
		_i.append_array([at + 1, at + 3, at + 2, at + 1, at, at + 3])


func _done() -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = _v
	a[Mesh.ARRAY_NORMAL] = _n
	a[Mesh.ARRAY_COLOR] = _c
	a[Mesh.ARRAY_INDEX] = _i
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	_v = PackedVector3Array()
	_n = PackedVector3Array()
	_c = PackedColorArray()
	_i = PackedInt32Array()
	return mesh


func _ground() -> ArrayMesh:
	var n := roundi(_map.SIZE / CUBE)
	var low := roundi(_map.FLOOR / CUBE)
	var w := n + 2
	var tops := PackedInt32Array()               # (with a border of one)
	tops.resize(w * w)
	tops.fill(low)
	for j in n:
		for i in n:
			tops[(j + 1) * w + i + 1] = _step((i + 0.5) * CUBE - _map.HALF, (j + 0.5) * CUBE - _map.HALF)
	var free := PackedFloat32Array([1, 1, 1, 1])
	var ways := [[1, Vector3.RIGHT, Vector3.UP, Vector3.BACK], [-1, Vector3.LEFT, Vector3.BACK, Vector3.UP],
			[w, Vector3.BACK, Vector3.RIGHT, Vector3.UP], [-w, Vector3.FORWARD, Vector3.UP, Vector3.RIGHT]]
	for j in n:
		for i in n:
			var at := (j + 1) * w + i + 1
			var h := tops[at]
			var x: float = (i + 0.5) * CUBE - _map.HALF
			var z: float = (j + 0.5) * CUBE - _map.HALF
			var c: Color = _map.ground_colour(x, z)
			var k := _rng.randf_range(-0.035, 0.035)
			c = Color(c.r + k, c.g + k, c.b + k)
			var ao := PackedFloat32Array()
			for q: Vector2i in [Vector2i(-1, -1), Vector2i(-1, 1), Vector2i(1, 1), Vector2i(1, -1)]:
				var a := int(tops[at + q.x] > h)
				var b := int(tops[at + q.y * w] > h)
				ao.append(0.0 if a + b == 2 else 1.0 - (a + b + int(tops[at + q.x + q.y * w] > h)) / 3.0)
			var mid := Vector3(x / CUBE, h, z / CUBE)
			_face(mid, Vector3.BACK * 0.5, Vector3.RIGHT * 0.5, Vector3.UP, CUBE, c, ao)
			for way: Array in ways:
				for y in range(tops[at + way[0]], h):
					var e := _rng.randf_range(-0.03, 0.03)
					var earth := c.darkened(0.08) if y == h - 1 else Color(_map.EARTH.r + e, _map.EARTH.g + e, _map.EARTH.b + e)
					_face(mid + Vector3(0, y + 0.5 - h, 0) + way[1] * 0.5, way[2] * 0.5, way[3] * 0.5, way[1], CUBE, earth, free)
	return _done()

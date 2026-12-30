extends RefCounted
## Style 1, low poly: every shape is a few flat triangles, each with its own colour and one light.

const WATER := """
shader_type spatial;
render_mode specular_schlick_ggx, cull_disabled;
varying vec3 at;
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX.y += 0.07 * sin(w.x * 1.7 + TIME * 1.3) + 0.06 * sin(w.z * 2.1 - TIME * 1.1 + w.x);
	at = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	NORMAL = normalize(cross(dFdy(at), dFdx(at)));
	if (dot(NORMAL, VIEW) < 0.0) NORMAL = -NORMAL;
	vec3 n = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	ALBEDO = mix(vec3(0.05, 0.24, 0.30), vec3(0.22, 0.52, 0.55), clamp(0.5 + n.x * 3.5 + n.z * 2.0, 0.0, 1.0));
	ROUGHNESS = 0.35;
	ALPHA = 0.82;
}
"""

var _v := PackedVector3Array()
var _n := PackedVector3Array()
var _c := PackedColorArray()
var _rng := RandomNumberGenerator.new()
var _map: RefCounted


func build(root: Node3D, map: RefCounted) -> void:
	_map = map
	_rng.seed = map.SEED
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	var leaves := mat.duplicate() as StandardMaterial3D
	leaves.cull_mode = BaseMaterial3D.CULL_DISABLED
	var ground := MeshInstance3D.new()
	ground.mesh = _ground()
	ground.material_override = mat
	root.add_child(ground)
	for kind in map.KINDS:
		for v in 3:
			var spots: Array[Transform3D] = []
			for o: Dictionary in map.items:
				if o.kind == kind and o.v == v:
					spots.append(Transform3D(Basis(Vector3.UP, o.turn), o.pos - Vector3(0, 0.06, 0)))
			many(root, _plant(kind, v), leaves if kind >= map.GRASS else mat, spots, kind < map.GRASS)
	var pond := MeshInstance3D.new()
	pond.mesh = _pond()
	pond.material_override = shaded(WATER)
	pond.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(pond)


static func shaded(code: String) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = code
	return mat


static func many(root: Node3D, mesh: Mesh, mat: Material, spots: Array[Transform3D], shadow: bool) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = spots.size()
	for i in spots.size():
		mm.set_instance_transform(i, spots[i])
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = mat
	if not shadow:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(node)


## A triangle that faces away from `inside`
func _tri(a: Vector3, b: Vector3, c: Vector3, inside: Vector3, colour: Color) -> void:
	var n := (c - a).cross(b - a).normalized()
	if n.dot((a + b + c) / 3.0 - inside) < 0.0:
		var t := b
		b = c
		c = t
		n = -n
	_v.append_array([a, b, c])
	_n.append_array([n, n, n])
	_c.append_array([colour, colour, colour])


func _done() -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = _v
	a[Mesh.ARRAY_NORMAL] = _n
	a[Mesh.ARRAY_COLOR] = _c
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	_v = PackedVector3Array()
	_n = PackedVector3Array()
	_c = PackedColorArray()
	return mesh


func _shade(c: Color, by := 0.05) -> Color:
	var k := _rng.randf_range(-by, by)
	return Color(c.r + k, c.g + k, c.b + k * 0.6)


func _plant(kind: int, v: int) -> ArrayMesh:
	var h: float = _map.TALL[kind][v]
	if kind <= _map.MAPLE:
		_trunk(kind, v, h)
	match kind:
		_map.PINE:
			for t: Vector3 in _map.tiers(v):
				_skirt(t)
		_map.GRASS:
			for i in 7:
				_blade(Vector3(_rng.randf_range(-0.22, 0.22), 0, _rng.randf_range(-0.22, 0.22)), h * _rng.randf_range(0.6, 1.0),
						_map.tone(kind, _rng.randf_range(0.35, 0.9)))
		_map.FLOWER:
			for i in 3:
				var foot := Vector3(_rng.randf_range(-0.2, 0.2), 0, _rng.randf_range(-0.2, 0.2))
				var tall := h * _rng.randf_range(0.7, 1.0)
				_blade(foot, tall, _map.tone(kind, 0.4))
				var head := foot + Vector3(0, tall, 0)
				for k in 5:
					var a := k * TAU / 5.0
					var b := (k + 0.9) * TAU / 5.0
					_tri(head, head + Vector3(cos(a), 0.35, sin(a)) * 0.13, head + Vector3(cos(b), 0.35, sin(b)) * 0.13,
							head - Vector3.UP, _shade(_map.PETALS[v], 0.03))
					for n in range(_n.size() - 3, _n.size()):
						_n[n] = Vector3.UP
		_:
			for b: Vector4 in _map.blobs(kind, v):
				_blob(b, kind, h)
	return _done()


func _trunk(kind: int, v: int, h: float) -> void:
	var r: float = _map.trunk_r(kind, v)
	var top : float = h * [0.6, 0.3, 0.88, 0.55][kind]
	var cuts := 8 if kind == _map.BIRCH else 3
	for i in cuts:
		var y0 : float = top * i / cuts
		var y1 : float = top * (i + 1) / cuts
		var r0 := r * lerpf(1.0, 0.45, float(i) / cuts) * (1.45 if i == 0 else 1.0)
		var r1 := r * lerpf(1.0, 0.45, float(i + 1) / cuts)
		for k in 6:
			var a := Vector3(cos(k * TAU / 6.0), 0, sin(k * TAU / 6.0))
			var b := Vector3(cos((k + 1) * TAU / 6.0), 0, sin((k + 1) * TAU / 6.0))
			var c: Color = _map.BARK[kind]
			if kind == _map.BIRCH and _rng.randf() < 0.2:
				c = _map.BARK_MARK
			var mid := Vector3(0, (y0 + y1) / 2.0, 0)
			_tri(a * r0 + Vector3(0, y0, 0), b * r0 + Vector3(0, y0, 0), a * r1 + Vector3(0, y1, 0), mid, _shade(c, 0.03))
			_tri(b * r0 + Vector3(0, y0, 0), b * r1 + Vector3(0, y1, 0), a * r1 + Vector3(0, y1, 0), mid, _shade(c, 0.03))


func _skirt(t: Vector3) -> void:
	var tip := Vector3(0, t.y, 0)
	var ring: Array[Vector3] = []
	var turn := _rng.randf() * TAU
	for k in 9:
		var a := turn + k * TAU / 9.0
		var r := t.z * _rng.randf_range(0.85, 1.12)
		ring.append(Vector3(cos(a) * r, t.x - _rng.randf_range(0.0, 0.1) * t.z, sin(a) * r))
	var mid := Vector3(0, lerpf(t.x, t.y, 0.3), 0)
	for k in 9:
		_tri(ring[k], ring[(k + 1) % 9], tip, mid, _shade(_map.tone(_map.PINE, _rng.randf_range(0.4, 0.75))))
		_tri(ring[k], ring[(k + 1) % 9], Vector3(0, t.x + 0.1, 0), Vector3(0, t.y, 0), _map.tone(_map.PINE, 0.1))


## A ball of 80 triangles, a bit out of shape
func _blob(b: Vector4, kind: int, h: float) -> void:
	var g := (1.0 + sqrt(5.0)) / 2.0
	var p: Array[Vector3] = [Vector3(-1, g, 0), Vector3(1, g, 0), Vector3(-1, -g, 0), Vector3(1, -g, 0),
			Vector3(0, -1, g), Vector3(0, 1, g), Vector3(0, -1, -g), Vector3(0, 1, -g),
			Vector3(g, 0, -1), Vector3(g, 0, 1), Vector3(-g, 0, -1), Vector3(-g, 0, 1)]
	var faces := [0,11,5, 0,5,1, 0,1,7, 0,7,10, 0,10,11, 1,5,9, 5,11,4, 11,10,2, 10,7,6, 7,1,8,
			3,9,4, 3,4,2, 3,2,6, 3,6,8, 3,8,9, 4,9,5, 2,4,11, 6,2,10, 8,6,7, 9,8,1]
	var rock: bool = kind == _map.ROCK
	var moved := {}
	var spin := Basis(Vector3(_rng.randf(), 1, _rng.randf()).normalized(), _rng.randf() * TAU)
	var at := func(q: Vector3) -> Vector3:
		var key := q.normalized().snapped(Vector3.ONE * 0.01)
		if not moved.has(key):
			var s := _rng.randf_range(0.72, 1.12) if rock else _rng.randf_range(0.86, 1.1)
			moved[key] = Vector3(b.x, b.y, b.z) + spin * q.normalized() * b.w * s
		return moved[key]
	var mid := Vector3(b.x, b.y, b.z)
	for f in 20:
		var a := p[faces[f * 3]]
		var c := p[faces[f * 3 + 1]]
		var d := p[faces[f * 3 + 2]]
		var small := [[a, c, d]] if rock else [[a, a + c, a + d], [c, a + c, c + d], [d, a + d, c + d], [a + c, c + d, a + d]]
		for s: Array in small:
			var x: Vector3 = at.call(s[0])
			var y: Vector3 = at.call(s[1])
			var z: Vector3 = at.call(s[2])
			var up := ((x + y + z) / 3.0 - mid).y / b.w
			var t := 0.45 + 0.22 * up + 0.35 * ((x.y + y.y + z.y) / 3.0 / h - 0.6)
			_tri(x, y, z, mid, _shade(_map.tone(kind, t + (0.15 if rock else 0.0))))


func _blade(foot: Vector3, h: float, c: Color) -> void:
	var a := _rng.randf() * TAU
	var side := Vector3(cos(a), 0, sin(a)) * 0.045
	var tip := foot + Vector3(_rng.randf_range(-0.14, 0.14), h, _rng.randf_range(-0.14, 0.14))
	_v.append_array([foot - side, foot + side, tip])
	_n.append_array([Vector3.UP, Vector3.UP, Vector3.UP])                  # (lit as the ground is)
	_c.append_array([c.darkened(0.25), c.darkened(0.25), c])


func _ground() -> ArrayMesh:
	var n := int(_map.SIZE)
	var p: Array[Vector3] = []
	for j in n + 1:
		for i in n + 1:
			var x: float = i - _map.HALF
			var z: float = j - _map.HALF
			if i > 0 and i < n and j > 0 and j < n:
				x += _rng.randf_range(-0.22, 0.22)
				z += _rng.randf_range(-0.22, 0.22)
			p.append(Vector3(x, _map.height(x, z), z))
	for j in n:
		for i in n:
			var a := p[j * (n + 1) + i]
			var b := p[j * (n + 1) + i + 1]
			var c := p[(j + 1) * (n + 1) + i]
			var d := p[(j + 1) * (n + 1) + i + 1]
			for t: Array in ([[a, b, c], [b, d, c]] if (i + j) % 2 else [[a, b, d], [a, d, c]]):
				var m: Vector3 = (t[0] + t[1] + t[2]) / 3.0
				_tri(t[0], t[1], t[2], m - Vector3.UP, _shade(_map.ground_colour(m.x, m.z), 0.025))
	for side in 4:
		for i in n:
			var ij := [Vector2i(i, 0), Vector2i(i + 1, 0)]
			for k in 2:
				var q: Vector2i = ij[k]
				ij[k] = [q, Vector2i(q.x, n), Vector2i(0, q.x), Vector2i(n, q.x)][side]
			var a := p[ij[0].y * (n + 1) + ij[0].x]
			var b := p[ij[1].y * (n + 1) + ij[1].x]
			var a2 := Vector3(a.x, _map.FLOOR + _rng.randf() * 0.01, a.z)
			var b2 := Vector3(b.x, _map.FLOOR, b.z)
			_tri(a, b, a2, Vector3.ZERO, _shade(_map.EARTH, 0.03))
			_tri(b, b2, a2, Vector3.ZERO, _shade(_map.EARTH, 0.03))
	return _done()


func _pond() -> ArrayMesh:
	for j in 20:
		for i in 20:
			var a := Vector3(_map.POND.x - 10.0 + i, _map.WATER, _map.POND.y - 10.0 + j)
			var flip := (i + j) % 2 == 0
			_tri(a, a + Vector3(1, 0, 0), a + (Vector3(0, 0, 1) if flip else Vector3(1, 0, 1)), a - Vector3.UP, Color.WHITE)
			_tri(a + (Vector3(1, 0, 0) if flip else Vector3.ZERO), a + Vector3(1, 0, 1), a + Vector3(0, 0, 1), a - Vector3.UP, Color.WHITE)
	return _done()

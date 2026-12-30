extends RefCounted
## Style 2, 2D sprite: one flat picture per plant, painted with soft brush strokes, always turned to the
## camera. The ground is one big painted picture.

const Sprites := preload("res://test_rendering/tr_sprites.gd")
const CELL := 512
const GROUND_PX := 2048
const GROUND := """
	c = texture(paint, w.xz / 48.0 + 0.5).rgb;
	if (side > 0.5) {
		vec2 p = vec2(w.x + w.z, w.y);
		float n = noise(p * vec2(0.8, 3.0)) * 0.6 + noise(p * vec2(3.0, 9.0)) * 0.4;
		c = mix(vec3(0.36, 0.25, 0.20), vec3(0.62, 0.45, 0.33), n);
	}
"""
const WATER := """
	float h = texture(field, w.xz / 48.0 + 0.5).g;
	vec2 p = w.xz + vec2(noise(w.xz * 0.7 + TIME * 0.15), noise(w.xz * 0.7 + 9.0 - TIME * 0.12)) * 0.9;
	float s = noise(p * vec2(0.7, 2.6)) * 0.65 + noise(p * vec2(1.8, 6.0)) * 0.35;
	c = mix(vec3(0.17, 0.40, 0.46), vec3(0.55, 0.78, 0.78), smoothstep(0.25, 0.95, s));
	c = mix(c, vec3(0.83, 0.87, 0.74), smoothstep(-0.28, 0.0, h) * 0.75);
	ALPHA = mix(0.95, 0.35, smoothstep(-0.25, 0.0, h));
"""

var _map: RefCounted
var _rng := RandomNumberGenerator.new()
var _brush: ImageTexture
var _uv := {}                                  # kind * 3 + v -> [uv rect, size in metres]


func build(root: Node3D, map: RefCounted) -> void:
	_map = map
	_rng.seed = map.SEED
	_brush = _make_brush()
	var img: Image = await Sprites.paint(root, Vector2i(CELL * 4, CELL * 4), _draw_plants)
	img.generate_mipmaps()
	var mat := Sprites.card_material(ImageTexture.create_from_image(img), false)
	var big := []
	var small := []
	for o: Dictionary in map.items:
		var u: Array = _uv[o.kind * 3 + o.v]
		var rect: Rect2 = u[0]
		if o.turn > PI:                          # (half of them mirrored)
			rect = Rect2(rect.end.x, rect.position.y, -rect.size.x, rect.size.y)
		var k: float = 0.9 + 0.16 * o.tint
		(big if o.kind < map.GRASS else small).append([o.pos - Vector3(0, 0.08 * u[1].y ** 0.5, 0), u[1], rect, Color(k, k, k * 0.98), Vector3.ZERO])
	Sprites.cards(root, map, big, mat, true)
	Sprites.cards(root, map, small, mat, false)
	var earth: Image = await Sprites.paint(root, Vector2i(GROUND_PX, GROUND_PX), _draw_ground)
	earth.generate_mipmaps()
	Sprites.ground(root, map, GROUND).set_shader_parameter("paint", ImageTexture.create_from_image(earth))
	Sprites.pond(root, map, WATER)


## A soft stroke with a few bristle lines
func _make_brush() -> ImageTexture:
	var img := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
	var lines := PackedFloat32Array()
	for i in 64:
		lines.append(_rng.randf_range(0.55, 1.0))
	for y in 64:
		for x in 64:
			var p := Vector2(x - 31.5, y - 31.5) / 32.0
			var a := smoothstep(1.0, 0.62, p.length() + 0.12 * lines[y])
			img.set_pixel(x, y, Color(1, 1, 1, a * lerpf(1.0, lines[y], smoothstep(-0.3, 0.9, p.x))))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _dab(c: Node2D, at: Vector2, size: Vector2, turn: float, colour: Color) -> void:
	c.draw_set_transform(at, turn, Vector2.ONE)
	c.draw_texture_rect(_brush, Rect2(-size / 2.0, size), false, colour)


func _draw_plants(c: Node2D) -> void:
	for kind in _map.KINDS:
		for v in 3:
			var size := float(CELL)
			var at := Vector2(kind % 4, v) * CELL
			if kind >= _map.BUSH:
				size = CELL / 2.0
				var k: int = (kind - _map.BUSH) * 3 + v
				at = Vector2((k % 8) * size, CELL * 3 + (k / 8) * size)
			var box: Vector2 = _map.box(kind, v)
			var px := (size - 24.0) / maxf(box.x, box.y)
			var foot := at + Vector2(size / 2.0, size - 8.0)
			_uv[kind * 3 + v] = [Rect2((foot - Vector2(box.x / 2.0, box.y) * px) / (CELL * 4.0), box * px / (CELL * 4.0)), box]
			_plant(c, kind, v, foot, px)
	c.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _plant(c: Node2D, kind: int, v: int, foot: Vector2, px: float) -> void:
	var h: float = _map.TALL[kind][v]
	if kind <= _map.MAPLE:
		_trunk(c, kind, v, foot, px, h)
	match kind:
		_map.PINE:
			for t: Vector3 in _map.tiers(v):
				for k in 210:
					var f := sqrt(_rng.randf()) if k > 60 else _rng.randf_range(0.75, 1.0)      # 0 top, 1 foot
					var side := _rng.randf_range(-1.0, 1.0)
					var at := foot + Vector2(side * f * t.z, -lerpf(t.y, t.x, f) + absf(side) * 0.12 * t.z) * px
					var tone := 0.6 - 0.28 * side - 0.5 * (f - 0.5) + _rng.randf_range(-0.16, 0.16) + 0.15 * t.x / h
					tone = lerpf(0.05, tone, clampf(k / 90.0, 0.0, 1.0))
					_dab(c, at, Vector2(0.5, 0.16) * t.z * px * _rng.randf_range(0.6, 1.0), side * 0.9 + (PI if side < 0.0 else 0.0), _map.tone(kind, tone))
		_map.GRASS:
			for k in 26:
				_blade(c, foot, px, h, _map.tone(kind, k / 34.0 + _rng.randf_range(0.0, 0.25)))
		_map.FLOWER:
			for k in 12:
				_blade(c, foot, px, h * 0.7, _map.tone(kind, k / 20.0 + 0.1))
			for k in 4:
				var x: float = [-0.32, -0.08, 0.14, 0.36][k] * h
				var y := h * _rng.randf_range(0.65, 0.88)
				c.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
				c.draw_line(foot + Vector2(x * 0.4, 0) * px, foot + Vector2(x, -y) * px, _map.tone(kind, 0.4), 3.5, true)
				var petal: Color = _map.PETALS[v]
				for q in 7:
					var a := q * TAU / 7.0
					_dab(c, foot + Vector2(x + cos(a) * 0.05, -y + sin(a) * 0.038) * px, Vector2(0.09, 0.055) * px, a, petal.darkened(0.16 if sin(a) > 0.2 else 0.0))
				_dab(c, foot + Vector2(x, -y) * px, Vector2(0.05, 0.045) * px, 0.0, Color("d98e32"))
		_:
			var list: Array[Vector4] = _map.blobs(kind, v)
			list.sort_custom(func(a: Vector4, b: Vector4) -> bool: return a.z - a.y * 0.3 < b.z - b.y * 0.3)
			var rock: bool = kind == _map.ROCK
			for b in list:
				var mid := foot + Vector2(b.x, -b.y) * px
				var n := 60 if rock else 150
				if rock:
					c.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
					var edge := PackedVector2Array()
					for i in 8:
						var q := mid + Vector2.from_angle((i + _rng.randf_range(-0.25, 0.25)) * TAU / 8.0) * b.w * _rng.randf_range(0.88, 1.05) * px
						edge.append(Vector2(q.x, minf(q.y, foot.y - 2.0)))
					c.draw_colored_polygon(edge, _map.tone(kind, 0.35))
				for k in n:
					var late := float(k) / n
					var p := Vector2.from_angle(_rng.randf() * TAU) * sqrt(_rng.randf()) * (0.68 if rock else (0.85 if late < 0.35 else 0.96))
					if late > 0.6:                 # (the last strokes go to the lit side)
						p = p * 0.75 + Vector2(-0.16, -0.24)
					var tone := 0.36 - 0.26 * p.x - 0.36 * p.y + 0.3 * (b.y / h - 0.6) + _rng.randf_range(-0.12, 0.12) + 0.12 * late
					if rock:
						tone += 0.12
					var at := mid + p * b.w * px
					if at.y > foot.y - 4.0:
						at.y = foot.y - 4.0
					var size := Vector2(0.62, 0.4) if rock else Vector2(0.34, 0.2)
					_dab(c, at, size * b.w * px * _rng.randf_range(0.7, 1.15) * (1.25 - 0.5 * late),
							(-0.5 if rock else 0.0) + p.angle() * (0.15 if rock else 1.0) + _rng.randf_range(-0.7, 0.7), _map.tone(kind, tone))


func _trunk(c: Node2D, kind: int, v: int, foot: Vector2, px: float, h: float) -> void:
	var r: float = _map.trunk_r(kind, v)
	var top : float = h * [0.62, 0.4, 0.9, 0.6][kind]
	var bark: Color = _map.BARK[kind]
	c.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	c.draw_colored_polygon(PackedVector2Array([foot + Vector2(-r * 1.7, 0) * px, foot + Vector2(-r, -top * 0.08) * px, foot + Vector2(-r * 0.45, -top) * px,
			foot + Vector2(r * 0.45, -top) * px, foot + Vector2(r, -top * 0.08) * px, foot + Vector2(r * 1.7, 0) * px]), bark.darkened(0.15))
	for k in 220:
		var t := _rng.randf()
		var side := _rng.randf_range(-1.0, 1.0)
		var wide := r * lerpf(1.0, 0.45, t) * (1.0 + 0.7 * maxf(0.0, 1.0 - t * 14.0))
		var colour := bark.lightened(0.16 * maxf(0.0, -side)).darkened(maxf(0.0, side) * 0.38 + _rng.randf() * 0.12)
		_dab(c, foot + Vector2(side * wide * 0.82, -t * top - 0.06) * px, Vector2(0.6, r * 0.42) * px, PI / 2.0, colour)
	if kind == _map.BIRCH:
		for k in 15:
			var t := _rng.randf()
			_dab(c, foot + Vector2(_rng.randf_range(-0.6, 0.6) * r * lerpf(1.0, 0.5, t), -t * top) * px, Vector2(r * 1.1, 0.07) * px, 0.0, _map.BARK_MARK)
	if kind == _map.OAK or kind == _map.MAPLE:
		for side: float in [-1.0, 1.0]:
			for k in 9:
				_dab(c, foot + Vector2(side * k * 0.022 * h, -h * (0.27 + k * 0.022)) * px, Vector2(0.06 * h, r * 0.75) * px, -side * 0.8, bark.darkened(0.2))


func _blade(c: Node2D, foot: Vector2, px: float, h: float, colour: Color) -> void:
	var x := _rng.randf_range(-0.55, 0.55)
	var tall := h * _rng.randf_range(0.6, 1.0) * (1.0 - absf(x) * 0.6)
	var a := foot + Vector2(x * 0.45 * h, 0) * px
	var tip := foot + Vector2(x * 1.1 * h, -tall) * px
	var side := Vector2(0.045 * h * px * 1.3, 0)
	c.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	c.draw_polygon(PackedVector2Array([a - side, a + side, tip]), PackedColorArray([colour.darkened(0.3), colour.darkened(0.3), colour]))


func _draw_ground(c: Node2D) -> void:
	var px := GROUND_PX / float(_map.SIZE)
	c.draw_rect(Rect2(0, 0, GROUND_PX, GROUND_PX), _map.tone(_map.GRASS, 0.4))
	for k in 45000:
		var late := k / 45000.0
		var x := _rng.randf_range(-_map.HALF, _map.HALF)
		var z := _rng.randf_range(-_map.HALF, _map.HALF)
		var colour: Color = _map.ground_colour(x, z)
		var e := _rng.randf_range(-0.045, 0.045)
		var size := lerpf(1.5, 0.32, sqrt(late)) * _rng.randf_range(0.7, 1.2)
		var turn: float = _map.patch(x * 0.6, z * 0.6) * 5.0 + _rng.randf_range(-0.4, 0.4)
		_dab(c, Vector2(x + _map.HALF, z + _map.HALF) * px, Vector2(size, size * 0.42) * px, turn, Color(colour.r + e, colour.g + e, colour.b + e * 0.5))
	c.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

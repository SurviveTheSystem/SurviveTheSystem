extends RefCounted
## Style 3, 2D layered sprite: each plant is a stack of flat cut-paper sheets that stand at different
## depths, so they slide over each other when the camera moves. Leaves face the camera from all sides. The ground is in sheets of colour too.

const Sprites := preload("res://test_rendering/tr_sprites.gd")
const CELL := 256.0
enum { PUFF, SKIRT = 3, WOOD = 5, WHITE_WOOD, STONE, TUFT = 9, BLOOM = 11, CELLS }
const GROUND := """
	vec4 f = texture(field, w.xz / 48.0 + 0.5);
	float level = f.b * 5.0 + 0.3;
	float step_ = floor(level), in_ = fract(level);
	c = mix(vec3(0.30, 0.49, 0.29), vec3(0.62, 0.74, 0.40), step_ / 5.0);
	c *= mix(1.0, 0.86, smoothstep(0.22, 0.0, 1.0 - in_));              // (the next sheet's shadow)
	float edge = f.r;
	if (edge < 0.55) c = vec3(0.50, 0.63, 0.35);
	c *= mix(0.84, 1.0, smoothstep(0.0, 0.3, abs(edge - 0.55) + step(edge, 0.55)));
	if (edge < 0.0) c = vec3(0.80, 0.66, 0.46) * mix(0.86, 1.0, smoothstep(0.0, 0.35, -edge));
	if (edge < -0.7) c = vec3(0.87, 0.75, 0.55);
	if (f.g < 0.26) c = vec3(0.88, 0.79, 0.58);
	if (f.g < 0.10) c = vec3(0.78, 0.68, 0.49);
	if (side > 0.5) {
		float s = (w.y + 2.5) * 1.5 + 0.35 * sin((w.x + w.z) * 0.45) + 0.12 * sin((w.x - w.z) * 1.7);
		c = mix(vec3(0.38, 0.27, 0.24), vec3(0.70, 0.52, 0.39), floor(s) / 5.0) * mix(0.84, 1.0, smoothstep(0.0, 0.3, 1.0 - fract(s)));
	}
"""
const WATER := """
	float h = texture(field, w.xz / 48.0 + 0.5).g + 0.045 * sin(TIME * 0.9 + (w.x + w.z) * 0.8);
	float s = clamp(-h * 5.0, 0.0, 4.0);
	c = mix(vec3(0.66, 0.84, 0.82), vec3(0.17, 0.42, 0.52), floor(s) / 4.0) * mix(0.88, 1.0, smoothstep(0.0, 0.25, fract(s)));
"""

var _map: RefCounted
var _rng := RandomNumberGenerator.new()
var _list := []


func build(root: Node3D, map: RefCounted) -> void:
	_map = map
	_rng.seed = map.SEED
	var img: Image = await Sprites.paint(root, Vector2i(int(CELL) * 4, int(CELL) * 3), _draw_sheets, true)
	img.generate_mipmaps()
	var mat := Sprites.card_material(ImageTexture.create_from_image(img), false)
	mat.set_shader_parameter("depth_shade", 0.17)
	mat.set_shader_parameter("lean", 0.6)
	for o: Dictionary in map.items:
		if o.kind < map.GRASS:
			_plant(o)
	Sprites.cards(root, map, _list, mat, true)
	_list = []
	for o: Dictionary in map.items:
		if o.kind >= map.GRASS:
			_plant(o)
	Sprites.cards(root, map, _list, mat, false)
	Sprites.ground(root, map, GROUND)
	Sprites.pond(root, map, WATER)


## A sheet of the plant o: its middle bottom at `at` (from the plant's foot, metres)
func _sheet(o: Dictionary, cell: int, at: Vector3, size: Vector2, colour: Color) -> void:
	var off := (Basis(Vector3.UP, o.turn) * Vector3(at.x, 0, at.z))
	var uv := Rect2(Vector2(cell % 4, cell / 4) / Vector2(4, 3), Vector2(1.0 / 4.0, 1.0 / 3.0)).grow(-0.002)
	colour.a = 0.0 if cell < WOOD or cell == BLOOM else (0.5 if cell < STONE else 1.0)      # (how it turns)
	_list.append([o.pos + off + Vector3(0, at.y - 0.05, 0), size, uv, colour, off])


func _plant(o: Dictionary) -> void:
	var h: float = _map.TALL[o.kind][o.v]
	var k: int = o.kind
	var shift: float = (o.tint - 0.5) * 0.12
	if k <= _map.MAPLE:
		var r: float = _map.trunk_r(k, o.v)
		var top : float = h * [0.66, 0.5, 0.92, 0.62][k]
		_sheet(o, WHITE_WOOD if k == _map.BIRCH else WOOD, Vector3.ZERO, Vector2(r * (16.0 if k != _map.BIRCH else 11.0), top),
				Color.WHITE if k == _map.BIRCH else (_map.BARK[k] as Color).lightened(0.12))
	match k:
		_map.PINE:
			var list: Array[Vector3] = _map.tiers(o.v)
			for i in list.size():
				var t := list[i]
				var colour: Color = _map.tone(k, 0.22 + 0.6 * i / list.size() + shift)
				var deep := t.z * 0.5
				for s in 3:                      # back, middle, front
					_sheet(o, SKIRT + (i + s) % 2, Vector3(0, t.x - 0.1 * t.z, 0) + Vector3(cos(s * TAU / 3.0), 0, sin(s * TAU / 3.0)) * deep,
							Vector2(t.z * 1.9, (t.y - t.x) * 1.12), colour)
		_map.GRASS:
			_sheet(o, TUFT, Vector3(0, 0, -0.1), Vector2(h * 1.4, h * 1.1), _map.tone(k, 0.35 + shift))
			_sheet(o, TUFT + 1, Vector3(0.05, 0, 0.1), Vector2(h * 1.2, h * 0.75), _map.tone(k, 0.7 + shift))
		_map.FLOWER:
			_sheet(o, TUFT, Vector3(0, 0, -0.08), Vector2(h, h * 0.6), _map.tone(k, 0.4))
			for i in 3:
				var a := i * TAU / 3.0
				_sheet(o, BLOOM, Vector3(cos(a) * 0.17, h * (0.5 + 0.13 * i), sin(a) * 0.17), Vector2(0.24, 0.24), _map.PETALS[o.v])
		_:
			var n := 0
			for b: Vector4 in _map.blobs(k, o.v):
				var rock: bool = k == _map.ROCK
				var tone := 0.42 + 0.95 * (b.y / h - 0.6) + shift
				if k == _map.BUSH:
					tone = 0.25 + 0.6 * b.y / h + shift
				if rock:
					tone = 0.35 + 0.5 * b.y / h
				var wide := b.w * (2.5 if not rock else 2.3)
				var low := maxf(0.0, b.y - b.w * 1.02)
				_sheet(o, (STONE + n % 2) if rock else PUFF + n % 3, Vector3(b.x, low, b.z) * Vector3(1.05, 1, 1.05),
						Vector2(wide, b.y + b.w * 1.02 - low), _map.tone(k, tone))
				n += 1


func _draw_sheets(c: Node2D) -> void:
	for cell in CELLS:
		var at := Vector2(cell % 4, cell / 4) * CELL
		if cell < SKIRT:
			_puff(c, at, cell)
		elif cell < WOOD:
			_skirt(c, at)
		elif cell == WOOD or cell == WHITE_WOOD:
			_wood(c, at, cell == WHITE_WOOD)
		elif cell < TUFT:
			_stone(c, at, cell)
		elif cell < BLOOM:
			_tuft(c, at, cell)
		else:
			for i in 6:
				var p := Vector2.from_angle(i * TAU / 6.0) * 62.0
				c.draw_circle(at + Vector2(128, 128) + p + Vector2(0, 6), 52.0, Color(0.8, 0.8, 0.8))
				c.draw_circle(at + Vector2(128, 128) + p, 48.0, Color.WHITE)
			c.draw_circle(at + Vector2(128, 128), 34.0, Color(0.95, 0.62, 0.25))


## A cloud of leaves cut from paper: a dark lower sheet edge, the sheet, a light upper edge
func _puff(c: Node2D, at: Vector2, kind: int) -> void:
	var mid := at + Vector2(128, 128)
	var n := 9 + kind
	var ring: Array[Vector3] = []
	for i in n:
		var a := (i + _rng.randf_range(-0.2, 0.2)) * TAU / n
		var r := _rng.randf_range(34.0, 42.0)
		ring.append(Vector3(cos(a) * (121.0 - r), sin(a) * (121.0 - r), r))
	for pass_ in 3:
		var grey: float = [1.22, 0.86, 1.0][pass_]
		var shift := [Vector2.ZERO, Vector2(2.5, 5.0), Vector2(-1.0, -1.0)][pass_] as Vector2
		var thin: float = [0.0, 3.5, 8.0][pass_]
		var colour := Color(minf(grey, 1.0), minf(grey, 1.0), minf(grey, 1.0)) if pass_ else Color(1.0, 1.0, 1.0)
		if pass_ == 2:
			colour = Color(0.93, 0.93, 0.93)
		if pass_ == 1:
			colour = Color(0.8, 0.8, 0.8)
		c.draw_circle(mid + shift, 88.0 - thin, colour)
		for p in ring:
			c.draw_circle(mid + Vector2(p.x, p.y) + shift, p.z - thin, colour)
	for i in 9:                                 # (a few leaf cuts)
		var p := mid + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(10.0, 80.0)
		c.draw_arc(p, 13.0, 0.3, 2.6, 8, Color(0.78, 0.78, 0.78), 4.0, true)


func _skirt(c: Node2D, at: Vector2) -> void:
	for pass_ in 2:
		var pts := PackedVector2Array([at + Vector2(128, 6 + pass_ * 12)])
		var teeth := 7
		for i in teeth * 2 + 1:
			var t := i / (teeth * 2.0)
			var x := lerpf(249.0 - pass_ * 9.0, 7.0 + pass_ * 9.0, t)
			var low := 214.0 + 32.0 * sin(t * PI)
			pts.append(at + Vector2(x, (low if i % 2 == 0 else low - 30.0) - pass_ * 9.0))
		c.draw_colored_polygon(pts, Color(1, 1, 1) if pass_ == 0 else Color(0.87, 0.87, 0.87))
	for i in 5:
		var x := 60.0 + i * 34.0
		c.draw_line(at + Vector2(lerpf(x, 128.0, 0.45), 130), at + Vector2(x, 195), Color(0.74, 0.74, 0.74), 4.0, true)


func _wood(c: Node2D, at: Vector2, white: bool) -> void:
	var light := Color(1, 1, 1) if not white else Color("f1ede1")
	var dark := Color(0.78, 0.78, 0.78) if not white else Color("cfc8b8")
	c.draw_colored_polygon(PackedVector2Array([at + Vector2(100, 254), at + Vector2(112, 215), at + Vector2(119, 2), at + Vector2(137, 2), at + Vector2(144, 215), at + Vector2(156, 254)]), light)
	c.draw_colored_polygon(PackedVector2Array([at + Vector2(133, 254), at + Vector2(130, 215), at + Vector2(130, 2), at + Vector2(137, 2), at + Vector2(144, 215), at + Vector2(156, 254)]), dark)
	if white:
		for i in 9:
			var y := 24.0 + i * 25.0
			var x := 114.0 if i % 2 else 129.0
			c.draw_rect(Rect2(at + Vector2(x, y), Vector2(14, 5)), _map.BARK_MARK)
	else:
		for s: float in [-1.0, 1.0]:
			c.draw_line(at + Vector2(128, 125), at + Vector2(128 + s * 74, 48), light if s < 0 else dark, 9.0, true)


func _stone(c: Node2D, at: Vector2, kind: int) -> void:
	var flip := kind == STONE
	var shape := [Vector2(8, 252), Vector2(22, 140), Vector2(80, 38), Vector2(160, 12), Vector2(228, 96), Vector2(250, 252)]
	var lit := [Vector2(22, 140), Vector2(80, 38), Vector2(160, 12), Vector2(128, 98), Vector2(60, 160)]
	var dark := [Vector2(128, 98), Vector2(160, 12), Vector2(228, 96), Vector2(250, 252), Vector2(150, 252)]
	for k in 3:
		var pts := PackedVector2Array()
		for p: Vector2 in [shape, lit, dark][k]:
			pts.append(at + (p if flip else Vector2(p.x, p.y * 0.8 + 50.0)))
		c.draw_colored_polygon(pts, [Color(0.88, 0.88, 0.88), Color(1, 1, 1), Color(0.72, 0.72, 0.74)][k])


func _tuft(c: Node2D, at: Vector2, kind: int) -> void:
	var n := 7 if kind == TUFT else 5
	for i in n:
		var t := (i + 0.5) / n * 2.0 - 1.0
		var foot := at + Vector2(128 + t * 62, 254)
		var tip := at + Vector2(128 + t * 116, 20 + absf(t) * 100 + (i % 2) * 34)
		c.draw_colored_polygon(PackedVector2Array([foot - Vector2(20, 0), foot + Vector2(20, 0), tip]), Color(1, 1, 1) if i % 2 else Color(0.86, 0.86, 0.86))

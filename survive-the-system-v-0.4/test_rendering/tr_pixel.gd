extends RefCounted
## Style 4, pixel art sprite: small pictures of 10 pixels per metre with few colours, hard edges and a
## dark outline. Ground, pond and shadows are cut in the same pixels.

const Sprites := preload("res://test_rendering/tr_sprites.gd")
const PX := 10.0                               # pixels per metre
const BAYER := [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
const PIXELS := """
	vec3 snap_ = (floor(w * 10.0 - vec3(0.0, 0.001, 0.0)) + 0.5) / 10.0;
	LIGHT_VERTEX = (VIEW_MATRIX * vec4(snap_.x, w.y + 0.02, snap_.z, 1.0)).xyz;      // (shadows in pixels too)
	vec2 cell = floor(w.xz * 10.0);
	vec4 f = texture(field, (cell + 0.5) / 480.0 + 0.5);
	float grain = hash(cell);
	float dots = mod(cell.x + cell.y, 2.0) * 0.5 + 0.25;
"""
const GROUND := PIXELS + """
	NORMAL = normalize((VIEW_MATRIX * vec4(side > 0.5 ? (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz : vec3(0.0, 1.0, 0.0), 0.0)).xyz);
	float level = floor(f.b * 4.0 + dots * 0.45 - 0.1);
	c = level < 1.0 ? vec3(0.27, 0.46, 0.24) : (level < 2.0 ? vec3(0.34, 0.54, 0.26) : (level < 3.0 ? vec3(0.42, 0.61, 0.29) : vec3(0.52, 0.68, 0.33)));
	if (hash(floor(cell / vec2(1.0, 2.0)) + 5.0) > 0.955) c += vec3(0.09, 0.09, 0.03);
	if (hash(floor(cell / vec2(1.0, 2.0)) + 9.0) > 0.965) c -= vec3(0.07, 0.08, 0.04);
	float edge = f.r + (grain - 0.5) * 0.35;
	if (edge < 0.12) c = vec3(0.52, 0.40, 0.26);
	if (edge < 0.0) c = vec3(0.74, 0.58, 0.37);
	if (edge < -0.45) c = grain > 0.93 ? vec3(0.62, 0.48, 0.32) : vec3(0.80, 0.65, 0.43);
	float h = f.g + (grain - 0.5) * 0.08;
	if (h < 0.24) c = grain > 0.9 ? vec3(0.72, 0.60, 0.40) : vec3(0.84, 0.74, 0.50);
	if (side > 0.5) {
		vec2 q = floor(vec2(w.x + w.z, w.y) * 10.0);
		float s = noise(q * vec2(0.12, 0.35)) + (mod(q.x + q.y, 2.0) - 0.5) * 0.12;
		c = s > 0.66 ? vec3(0.62, 0.45, 0.33) : (s > 0.33 ? vec3(0.50, 0.35, 0.27) : vec3(0.38, 0.26, 0.23));
		if (hash(floor(q / vec2(3.0, 2.0))) > 0.965) c = vec3(0.60, 0.60, 0.60);
	}
"""
const WATER := PIXELS + """
	float beat = floor(TIME * 4.0);
	float h = f.g + (dots - 0.5) * 0.06 + 0.02 * sin(beat * 0.8 + cell.x * 0.1);
	c = h > -0.12 ? vec3(0.80, 0.90, 0.84) : (h > -0.42 ? vec3(0.33, 0.62, 0.66) : (h > -0.85 ? vec3(0.22, 0.47, 0.58) : vec3(0.16, 0.36, 0.50)));
	float wave = noise(vec2(cell.x * 0.10 + beat * 0.12, cell.y * 0.55));
	if (wave > 0.80 && h < -0.12) c = vec3(0.52, 0.77, 0.77);
	if (wave > 0.93 && h < -0.12) c = vec3(0.92, 0.97, 0.90);
"""

var _map: RefCounted
var _rng := RandomNumberGenerator.new()


func build(root: Node3D, map: RefCounted) -> void:
	_map = map
	_rng.seed = map.SEED
	var pictures := []
	var wide := 0
	var tall := 0
	for kind in map.KINDS:
		var row := 0
		for v in 3:
			var img := _picture(kind, v)
			pictures.append([img, Vector2i(wide, row)])
			row += img.get_height() + 2
			tall = maxi(tall, row)
		wide += maxi(maxi(pictures[-1][0].get_width(), pictures[-2][0].get_width()), pictures[-3][0].get_width()) + 2
	var atlas := Image.create_empty(wide, tall, false, Image.FORMAT_RGBA8)
	for p: Array in pictures:
		atlas.blit_rect(p[0], Rect2i(Vector2i.ZERO, p[0].get_size()), p[1])
	var mat := Sprites.card_material(ImageTexture.create_from_image(atlas), true)
	var big := []
	var small := []
	for o: Dictionary in map.items:
		var p: Array = pictures[o.kind * 3 + o.v]
		var size := Vector2(p[0].get_size())
		var rect := Rect2(Vector2(p[1]) / Vector2(wide, tall), size / Vector2(wide, tall))
		if o.turn > PI:
			rect = Rect2(rect.end.x, rect.position.y, -rect.size.x, rect.size.y)
		(big if o.kind < map.GRASS else small).append([o.pos - Vector3(0, 0.08, 0), size / PX, rect, Color.WHITE, Vector3.ZERO])
	Sprites.cards(root, map, big, mat, true)
	Sprites.cards(root, map, small, mat, false)
	Sprites.ground(root, map, GROUND)
	Sprites.pond(root, map, WATER)


## The few colours of a kind, dark to light
func _colours(kind: int) -> Array[Color]:
	var out: Array[Color] = []
	for t: float in [0.05, 0.3, 0.52, 0.76, 0.97]:
		out.append(_map.tone(kind, t))
	out[0] = out[0].lerp(Color("1d2440"), 0.3)
	return out


func _picture(kind: int, v: int) -> Image:
	var box: Vector2 = _map.box(kind, v)
	var h: float = _map.TALL[kind][v] * PX
	var w := int(box.x * PX / 2.0) * 2 + 5
	var img := Image.create_empty(w, int(box.y * PX) + 4, false, Image.FORMAT_RGBA8)
	var tall := img.get_height()
	var mid := w / 2
	var colours := _colours(kind)
	if kind <= _map.MAPLE:
		_trunk(img, kind, v, mid, h)
	match kind:
		_map.PINE:
			var list: Array[Vector3] = _map.tiers(v)
			for i in list.size():
				var t := list[i] * PX
				for y in range(int(t.x) - 1, int(t.y) + 1):
					var f := 1.0 - (y - t.x) / (t.y - t.x)     # 1 at the foot
					var r := t.z * f
					for x in range(-ceili(r), ceili(r) + 1):
						if absf(x) > r or (f > 0.86 and posmod(x + i, 4) == 0):
							continue
						var tone := 2.6 - 1.7 * x / maxf(r, 2.0) * 0.8 - 2.4 * maxf(0.0, f - 0.55) + 0.8 * i / list.size()
						_put(img, mid + x, tall - 1 - y, colours[_tone(tone + (_rng.randf() - 0.5) * 0.7, x, y)])
		_map.GRASS:
			for k in 5 + v:
				var x := mid + k - (5 + v) / 2
				for y in _rng.randi_range(2, int(h)):
					_put(img, x + (signi(k - 2) if y > 2 else 0), tall - 1 - y, colours[clampi(1 + y / 2 + k % 2, 1, 4)])
			return img
		_map.FLOWER:
			for f: Vector2i in [Vector2i(-2, 3), Vector2i(1, 5)]:
				for y in f.y:
					_put(img, mid + f.x, tall - 1 - y, colours[1])
				_put(img, mid + f.x + 1, tall - 2, colours[2])
				for d: Vector2i in [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0)]:
					_put(img, mid + f.x + d.x, tall - 1 - f.y + d.y, (_map.PETALS[v] as Color).darkened(0.18 if d.y > 0 else 0.0))
				_put(img, mid + f.x, tall - 1 - f.y, Color("e09632"))
			return img
		_:
			var list: Array[Vector4] = _map.blobs(kind, v)
			for y in tall:
				for x in range(-mid, mid + 1):
					var top := -99.0
					var tone := 0.0
					for b in list:
						var p := Vector2(x - b.x * PX, y - b.y * PX) / (b.w * PX)
						var cut := 1.0 - (0.16 * _rng.randf() if kind != _map.ROCK else 0.0)
						if p.length_squared() > cut:
							continue
						var z := sqrt(1.0 - p.length_squared())
						if b.z * PX + z * b.w * PX > top:
							top = b.z * PX + z * b.w * PX
							tone = 1.55 - 1.3 * p.x + 1.7 * p.y + 0.5 * z + 1.6 * (b.y * PX / h - 0.6)
					if top > -99.0:
						var clump := sin(x * 1.9 + y * 0.7) * sin(y * 1.7 - x * 0.6) * 0.75      # (clumps of leaves)
						if kind == _map.ROCK:
							clump = 0.5
						_put(img, mid + x, tall - 1 - y, colours[_tone(tone + clump, x, y)])
	return _outlined(img)


func _tone(t: float, x: int, y: int) -> int:
	return clampi(int(floorf(t + (float(BAYER[posmod(y, 4) * 4 + posmod(x, 4)]) / 16.0 - 0.5) * 0.7 + 0.5)), 0, 4)


func _put(img: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
		img.set_pixel(x, y, c)


func _trunk(img: Image, kind: int, v: int, mid: int, h: float) -> void:
	var r: float = maxf(_map.trunk_r(kind, v) * PX, 1.0)
	var bark: Color = _map.BARK[kind]
	var top := int(h * [0.6, 0.3, 0.9, 0.55][kind])
	for y in top:
		var w := int(roundf(r * lerpf(1.0, 0.5, float(y) / top))) + (1 if y < 2 else 0)
		for x in range(-w, w + 1):
			var c := bark.lightened(0.15) if x < 0 else (bark.darkened(0.3) if x == w else bark)
			if kind == _map.BIRCH and hash(Vector2i(x / 2, y)) % 6 == 0:
				c = _map.BARK_MARK
			elif kind != _map.BIRCH and hash(Vector2i(x, y / 3)) % 5 == 0:
				c = bark.darkened(0.3)
			_put(img, mid + x, img.get_height() - 1 - y, c)


## The same picture with a dark line around it
func _outlined(img: Image) -> Image:
	var out := img.duplicate() as Image
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.5:
				continue
			for d: Vector2i in [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0)]:
				var p := Vector2i(x, y) + d
				if p.x >= 0 and p.y >= 0 and p.x < img.get_width() and p.y < img.get_height() and img.get_pixelv(p).a > 0.5:
					out.set_pixel(x, y, img.get_pixelv(p).darkened(0.55).lerp(Color("1d2440"), 0.35))
					break
	return out

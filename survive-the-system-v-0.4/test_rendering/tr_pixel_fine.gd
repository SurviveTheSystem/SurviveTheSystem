extends RefCounted
## Style 8, detailed pixel art: like style 4 but with 24 pixels per metre. Crowns are built from hundreds
## of small clumps of drawn leaves, pines from sprays of needles, and there are more colours.

const Sprites := preload("res://test_rendering/tr_sprites.gd")
const PX := 24.0                               # pixels per metre
const TONES := 7
const INK := Color("1b2038")
const SUN := Vector3(-0.52, 0.70, 0.49)        # light on the pictures: upper left, a bit from the front
const GAP := 4                                 # empty pixels between two pictures
const PIXELS := """
	vec3 snap_ = (floor(w * 24.0 - vec3(0.0, 0.001, 0.0)) + 0.5) / 24.0;
	LIGHT_VERTEX = (VIEW_MATRIX * vec4(snap_.x, w.y + 0.02, snap_.z, 1.0)).xyz;      // (shadows in pixels too)
	vec2 cell = floor(w.xz * 24.0);
	vec4 f = texture(field, (cell + 0.5) / 1152.0 + 0.5);
	float grain = hash(cell);
	float dots = mod(cell.x + cell.y, 2.0);
	float rough = noise(cell * 0.11) - 0.5;
"""
const GROUND := PIXELS + """
	NORMAL = normalize((VIEW_MATRIX * vec4(side > 0.5 ? (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz : vec3(0.0, 1.0, 0.0), 0.0)).xyz);
	// grass: five greens, with short strokes lighter at the tip
	float level = floor(f.b * 4.4 + rough * 1.6 + dots * 0.35);
	vec2 blade = vec2(cell.x, floor((cell.y + floor(hash(vec2(cell.x, 7.0)) * 5.0)) / 5.0));
	float part = mod(cell.y + floor(hash(vec2(cell.x, 7.0)) * 5.0), 5.0);
	float b = hash(blade);
	if (b > 0.72) level += part < 2.0 ? 1.0 : 0.0;
	if (b < 0.20) level -= part > 1.0 ? 1.0 : 0.0;
	level = clamp(level, 0.0, 5.0);
	c = level < 1.0 ? vec3(0.20, 0.37, 0.24) : (level < 2.0 ? vec3(0.26, 0.45, 0.25) : (level < 3.0 ? vec3(0.33, 0.53, 0.26)
			: (level < 4.0 ? vec3(0.42, 0.60, 0.28) : (level < 5.0 ? vec3(0.52, 0.68, 0.32) : vec3(0.64, 0.76, 0.38)))));
	// path: earth with small stones, each with a light and a dark side
	float edge = f.r + rough * 0.55 + (grain - 0.5) * 0.12;
	if (edge < 0.16) c = vec3(0.38, 0.30, 0.21);
	if (edge < 0.08) c = vec3(0.53, 0.41, 0.27);
	if (edge < 0.0) {
		float d = noise(cell * vec2(0.07, 0.16)) + dots * 0.10 - f.r * 0.25;
		c = d > 0.85 ? vec3(0.83, 0.69, 0.47) : (d > 0.45 ? vec3(0.76, 0.61, 0.40) : vec3(0.67, 0.52, 0.34));
		if (grain > 0.965) c = vec3(0.58, 0.44, 0.29);
	}
	float h = f.g + rough * 0.10;
	if (h < 0.27) c = vec3(0.70, 0.60, 0.40);
	if (h < 0.24) c = grain > 0.93 ? vec3(0.74, 0.62, 0.42) : (h + dots * 0.03 > 0.15 ? vec3(0.87, 0.78, 0.55) : vec3(0.80, 0.70, 0.48));
	vec2 g = floor(cell / 9.0), q = mod(cell, 9.0) - 4.0 - floor(vec2(hash(g + 3.0), hash(g + 11.0)) * 5.0 - 2.0);
	float size = 1.2 + 1.6 * hash(g + 20.0), r = length(q * vec2(0.8, 1.15));
	if (hash(g + 31.0) > (edge < 0.1 || h < 0.24 ? 0.62 : 0.985) && side < 0.5) {
		if (r < size + 0.9) c *= 0.78;
		if (r < size) c = q.x + q.y < -0.6 ? vec3(0.80, 0.78, 0.72) : (q.x + q.y < 1.2 ? vec3(0.64, 0.62, 0.59) : vec3(0.47, 0.45, 0.47));
	}
	if (side > 0.5) {
		vec2 p = floor(vec2(w.x + w.z, w.y) * 24.0);
		float s = noise(p * vec2(0.05, 0.16)) + (mod(p.x + p.y, 2.0) - 0.5) * 0.08;
		c = s > 0.72 ? vec3(0.66, 0.49, 0.35) : (s > 0.5 ? vec3(0.56, 0.40, 0.30) : (s > 0.28 ? vec3(0.46, 0.32, 0.26) : vec3(0.35, 0.24, 0.22)));
		if (hash(floor(p / vec2(4.0, 3.0))) > 0.97) c = mod(p.y, 3.0) > 1.5 ? vec3(0.70, 0.69, 0.66) : vec3(0.52, 0.51, 0.52);
	}
"""
const WATER := PIXELS + """
	float beat = floor(TIME * 6.0);
	float h = f.g + rough * 0.10 + 0.02 * sin(beat * 0.6 + cell.x * 0.05) + (dots - 0.5) * 0.05;
	c = h > -0.09 ? vec3(0.86, 0.94, 0.88) : (h > -0.22 ? vec3(0.45, 0.72, 0.72) : (h > -0.45 ? vec3(0.31, 0.59, 0.65) : (h > -0.8 ? vec3(0.22, 0.47, 0.59) : vec3(0.16, 0.37, 0.52))));
	float wave = noise(vec2(cell.x * 0.05 + beat * 0.06, cell.y * 0.30 + sin(cell.x * 0.06) * 0.6));
	if (h < -0.12) {
		if (wave < 0.16) c *= 0.88;
		if (wave > 0.79) c = mix(c, vec3(0.62, 0.84, 0.84), 0.55);
		if (wave > 0.90) c = vec3(0.92, 0.98, 0.93);
	}
"""

var _map: RefCounted
var _rng := RandomNumberGenerator.new()


func build(root: Node3D, map: RefCounted) -> void:
	_map = map
	_rng.seed = map.SEED
	var pictures := []
	var wide := GAP
	var tall := 0
	for kind in map.KINDS:
		var row := GAP
		var most := 0
		for v in 3:
			var img := _picture(kind, v)
			pictures.append([img, Vector2i(wide, row)])
			row += img.get_height() + GAP
			most = maxi(most, img.get_width())
			tall = maxi(tall, row)
		wide += most + GAP
	var atlas := _empty(wide, tall)
	for p: Array in pictures:
		atlas.blit_rect(p[0], Rect2i(Vector2i.ZERO, p[0].get_size()), p[1])
	atlas.generate_mipmaps()
	var mat := Sprites.card_material(ImageTexture.create_from_image(atlas), true)
	mat.shader.code = mat.shader.code.replace("filter_nearest", "filter_nearest_mipmap")      # (calm from far away)
	var big := []
	var small := []
	for o: Dictionary in map.items:
		var p: Array = pictures[o.kind * 3 + o.v]
		var size := Vector2(p[0].get_size())
		var rect := Rect2(Vector2(p[1]) / Vector2(wide, tall), size / Vector2(wide, tall))
		if o.turn > PI:
			rect = Rect2(rect.end.x, rect.position.y, -rect.size.x, rect.size.y)
		var k: float = [0.93, 1.0, 1.05][int(o.tint * 2.99)]
		(big if o.kind < map.GRASS else small).append([o.pos - Vector3(0, 0.08, 0), size / PX, rect, Color(k, k, k), Vector3.ZERO])
	Sprites.cards(root, map, big, mat, true)
	Sprites.cards(root, map, small, mat, false)
	Sprites.ground(root, map, GROUND)
	Sprites.pond(root, map, WATER)


static func _empty(w: int, h: int) -> Image:
	return Image.create_empty(w, h, false, Image.FORMAT_RGBA8)


## Seven colours, dark and bluish to light and warm
func _colours(kind: int) -> Array[Color]:
	var out: Array[Color] = []
	for i in TONES:
		var t := i / (TONES - 1.0)
		var c: Color = _map.tone(kind, lerpf(-0.1, 0.98, t))
		if t < 0.4:
			c = c.lerp(Color("16283f"), (0.4 - t) * 1.1)
		if t > 0.8:
			c = c.lerp(Color("fff3a0"), (t - 0.8) * 0.9)
		out.append(c)
	return out


func _put(img: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
		img.set_pixel(x, y, c)


func _stamp(img: Image, s: Image, x: float, y: float) -> void:
	img.blend_rect(s, Rect2i(Vector2i.ZERO, s.get_size()), Vector2i(int(x) - s.get_width() / 2, int(y) - s.get_height() / 2))


func _picture(kind: int, v: int) -> Image:
	var box: Vector2 = _map.box(kind, v)
	var h: float = _map.TALL[kind][v] * PX
	var img := _empty(int(box.x * PX / 2.0) * 2 + 15, int(box.y * PX) + 10)
	var foot := Vector2(img.get_width() / 2, img.get_height() - 1)
	match kind:
		_map.GRASS:
			_tuft(img, foot, h, 9 + v, _colours(kind))
			return img
		_map.FLOWER:
			_flowers(img, foot, h, v)
			return img
		_map.ROCK:
			_rock(img, foot, v)
		_map.PINE:
			_trunk(img, foot, kind, v, h)
			_pine(img, foot, v, h)
		_:
			if kind != _map.BUSH:
				_trunk(img, foot, kind, v, h)
			_crown(img, foot, kind, v, h)
	return _outlined(img)


## A dark line around the picture
func _outlined(img: Image) -> Image:
	var ink := _empty(img.get_width(), img.get_height())
	ink.fill(Color("1d2a33"))
	var out := _empty(img.get_width(), img.get_height())
	var all := Rect2i(Vector2i.ZERO, img.get_size())
	for d: Vector2i in [Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 0), Vector2i(-1, 0)]:
		out.blit_rect_mask(ink, img, all, d)
	out.blend_rect(img, all, Vector2i.ZERO)
	return out


# --- Wood

## A limb with round shading, grooves and a dark right side
func _limb(img: Image, a: Vector2, b: Vector2, r0: float, r1: float, bark: Array[Color], birch: bool, flare := 0.0) -> void:
	var n := int(a.distance_to(b)) + 1
	var flat := absf(b.x - a.x) > absf(b.y - a.y)
	var seed_ := _rng.randi() % 1000
	for i in n + 1:
		var p := a.lerp(b, float(i) / n)
		var r := lerpf(r0, r1, float(i) / n) + flare * exp(-i / (r0 * 0.9))
		var w := int(roundf(r))
		for k in range(-w, w + 1):
			var t := k / maxf(r, 1.0)
			var tone := 2.6 - 1.7 * t - (0.8 if t > 0.55 else 0.0) + (_rng.randf() - 0.5) * 0.7
			var wave := k + int(sin(i * 0.13 + k) * 1.2)
			if birch:
				if hash(Vector3i(k / 4, i / 2, seed_)) % 11 == 0 or i < r0 * 2.0 and hash(Vector2i(k, i / 3)) % 3 == 0:
					tone = -1.0
			elif posmod(wave * 7 + seed_, 5) == 0 and hash(Vector2i(wave, i / 9)) % 4 != 0:
				tone -= 1.6                            # (a groove)
			var c := bark[clampi(roundi(tone), 0, 4)] if tone > -0.9 or not birch else Color(_map.BARK_MARK)
			_put(img, int(p.x) + (0 if flat else k), int(p.y) + (k if flat else 0), c)


func _barks(kind: int) -> Array[Color]:
	var c: Color = _map.BARK[kind]
	if kind == _map.BIRCH:
		return [Color("8d8b93"), Color("b9b6b4"), Color("dcd8cc"), Color("efeadd"), Color("fbf8ee")]
	return [c.darkened(0.5).lerp(INK, 0.3), c.darkened(0.25), c, c.lightened(0.16), c.lightened(0.32).lerp(Color("e0b080"), 0.2)]


func _trunk(img: Image, foot: Vector2, kind: int, v: int, h: float) -> void:
	var r: float = maxf(_map.trunk_r(kind, v) * PX, 2.0)
	var bark := _barks(kind)
	var top: float = h * [0.62, 0.9, 0.93, 0.6][kind]
	var tip := foot + Vector2(_rng.randf_range(-2, 2), -top)
	if kind != _map.PINE:
		for b: Vector4 in _map.blobs(kind, v):     # branches to the parts of the crown
			var end := foot + Vector2(b.x, -b.y) * PX
			var y := clampf((b.y * PX - absf(b.x) * PX * 1.2) / top, 0.35, 0.95)
			_limb(img, foot.lerp(tip, y), end, r * 0.45, 1.0, bark, kind == _map.BIRCH)
	_limb(img, foot, tip, r, r * 0.4, bark, kind == _map.BIRCH, r * 0.7 if kind != _map.BIRCH else 1.0)


# --- Leaves

## Small pictures of a clump of leaves, one per colour level and variant
func _clumps(kind: int) -> Array:
	var colours := _colours(kind)
	var leaf: Array = {_map.OAK: ["122", "0112", ".01"], _map.BIRCH: ["12", "01"], _map.MAPLE: [".2.1.", "12221", ".121.", "0..0."],
			_map.BUSH: [".22", "112", "01."]}[kind]
	var size: Vector2 = {_map.OAK: Vector2(7, 4.6), _map.BIRCH: Vector2(5, 4.2), _map.MAPLE: Vector2(7, 5), _map.BUSH: Vector2(5, 3.4)}[kind]
	var out := []
	for level in TONES:
		var row := []
		for v in 6:
			var img := _empty(int(size.x * 2) + 7, int(size.y * 2) + 7)
			var mid := Vector2(img.get_size()) / 2.0
			var many := 13
			for i in many:                         # (from the lowest leaf to the highest)
				var y := lerpf(1.0, -1.0, (i + _rng.randf()) / many)
				var x := _rng.randf_range(-1.0, 1.0) * sqrt(maxf(0.05, 1.0 - y * y))
				var at := mid + Vector2(x, y) * size
				var tone := level + (1 if y < -0.45 else (-1 if y > 0.35 else 0))
				var flip := _rng.randf() < 0.5
				for j in leaf.size():
					var line: String = leaf[j]
					for k in line.length():
						var what := line[k]
						if what != ".":
							_put(img, int(at.x) + ((line.length() - 1 - k) if flip else k) - 1, int(at.y) + j - 1,
									colours[clampi(tone + int(what) - 1, 0, TONES - 1)])
			row.append(img)
		out.append(row)
	return out


func _crown(img: Image, foot: Vector2, kind: int, v: int, h: float) -> void:
	var stamps := _clumps(kind)
	var list: Array[Vector4] = _map.blobs(kind, v)
	list.sort_custom(func(a: Vector4, b: Vector4) -> bool: return a.z < b.z)
	var step := Vector2(7, 4) if kind != _map.BIRCH and kind != _map.BUSH else Vector2(5, 3)
	var base := 0.35 if kind == _map.BUSH else 0.6
	for pass_ in 2:                                 # the dark inside first, then the parts from back to front
		for b in list:
			var r := b.w * PX * (0.86 if pass_ == 0 else 0.93)
			var mid := foot + Vector2(b.x, -b.y) * PX
			var y := r
			while y >= -r:
				var x := -r + _rng.randf() * step.x
				while x <= r:
					var p := Vector2(x, y) / r
					var d := p.length_squared()
					var open := d > 0.45 and _rng.randf() < 0.22      # (holes near the edge)
					if d < 1.0 and not open and mid.y + y < foot.y - 2.0:
						var n := Vector3(p.x, -p.y, sqrt(1.0 - d))
						var tone := 0.4 if pass_ == 0 else 0.9 + 4.6 * maxf(-0.1, n.dot(SUN)) + 2.6 * ((foot.y - mid.y - y) / h - base) + b.z / b.w * 0.5
						tone += _rng.randf_range(-0.45, 0.45)
						_stamp(img, stamps[clampi(int(tone), 0, TONES - 1)][_rng.randi() % 6], mid.x + x, mid.y + y)
					x += step.x * _rng.randf_range(0.75, 1.25) * (1.6 if pass_ == 0 else 1.0)
				y -= step.y * (1.6 if pass_ == 0 else 1.0)


## Sprays of needles that hang to the left (0), down (1) or right (2)
func _sprays() -> Array:
	var colours := _colours(_map.PINE)
	var out := []
	for level in TONES:
		var ways := []
		for way: int in [-1, 0, 1]:
			var row := []
			for v in 4:
				var img := _empty(19, 13)
				var from := Vector2(9 - way * 6, 2)
				var to := from + Vector2(way * 12 + _rng.randf_range(-1, 1), 6 if way else 8)
				for i in 13:
					var t := i / 12.0
					var p := from.lerp(to, t) - Vector2(0, sin(t * PI) * 1.6)
					for s: int in [-1, 1]:
						var long := int(lerpf(4.0, 1.5, t) + _rng.randf())
						for k in range(0, long + 1):
							var q := p + Vector2(way * k * 0.7 + (s * k * 0.7 if way == 0 else 0.0), s * k * 0.6 if way else k * 0.6)
							_put(img, int(q.x), int(q.y), colours[clampi(level + (1 if s < 0 and way or t > 0.75 else 0) - (1 if s > 0 and k == long else 0), 0, TONES - 1)])
				row.append(img)
			ways.append(row)
		out.append(ways)
	return out


func _pine(img: Image, foot: Vector2, v: int, h: float) -> void:
	var sprays := _sprays()
	var list: Array[Vector3] = _map.tiers(v)
	for i in list.size():
		var t := list[i] * PX
		var y := t.x - 2.0
		while y < t.y - 3.0:
			var f := clampf(1.0 - (y - t.x) / (t.y - t.x), 0.0, 1.0)     # 1 at the foot of the tier
			var r := t.z * pow(f, 0.9) * _rng.randf_range(0.9, 1.06)
			var order := []
			var x := -r
			while x <= r:
				order.append(x)
				x += 5.0
			order.append(r)
			for q: float in order:
				var side := q / maxf(r, 1.0)
				var tone := 2.7 - 1.7 * side + 1.0 * absf(side) + 0.9 * i / list.size() - 2.6 * maxf(0.0, 0.72 - f) * (1.0 if i < list.size() - 1 else 0.2) - (1.0 if f > 0.93 else 0.0)
				tone += _rng.randf_range(-0.6, 0.6)
				var way := 1 if absf(side) < 0.22 else (0 if side < 0.0 else 2)
				_stamp(img, sprays[clampi(roundi(tone), 0, TONES - 1)][way][_rng.randi() % 4], foot.x + q * 0.93, foot.y - y + absf(side) * 3.0)
			y += 4.0


# --- Stone and small plants

func _rock(img: Image, foot: Vector2, v: int) -> void:
	var greys := _colours(_map.ROCK)
	var moss := _colours(_map.GRASS)
	for b: Vector4 in _map.blobs(_map.ROCK, v):
		var faces: Array[Vector3] = []             # flat sides
		for i in 15:
			faces.append(Vector3(_rng.randfn(), _rng.randfn() + 0.2, absf(_rng.randfn()) + 0.2).normalized())
		var r := b.w * PX
		var mid := foot + Vector2(b.x, -b.y) * PX
		for y in range(-int(r * 1.05), int(r * 1.05) + 1):
			for x in range(-int(r * 1.1), int(r * 1.1) + 1):
				var p := Vector2(x, y) / r
				var bump := 1.0 + 0.07 * sin(p.angle() * 5.0 + v) + 0.05 * sin(p.angle() * 11.0 + b.x * 9.0)
				if p.length() > bump * 0.98 or mid.y + y > foot.y:
					continue
				var n := Vector3(p.x, -p.y, sqrt(maxf(0.0, 1.0 - p.length_squared())))
				var best := -1.0
				var next := -1.0
				var face := n
				for q in faces:
					var d := n.dot(q)
					if d > best:
						next = best
						best = d
						face = q
					elif d > next:
						next = d
				var tone := 2.2 + 3.0 * face.dot(SUN) + 0.8 * n.dot(SUN) + (0.35 if (x + y) % 2 else 0.0)
				if best - next < 0.018:                 # (an edge between two sides)
					tone += 1.0 if n.dot(SUN) > 0.35 else -1.3
				var speck := hash(Vector2i(x / 2 + v * 50, y)) % 23
				if speck == 0:
					tone -= 1.0
				elif speck == 1:
					tone += 0.8
				var c := greys[clampi(int(tone), 0, TONES - 1)]
				if n.y + 0.22 * sin(x * 0.45) + 0.12 * sin(x * 1.3 + 2.0) > 0.86:
					c = moss[clampi(int(tone) - 1 + hash(Vector2i(x, y)) % 2, 0, TONES - 1)]
				_put(img, int(mid.x) + x, int(mid.y) + y, c)
	var c := _colours(_map.GRASS)
	for i in int(img.get_width() * 0.35):          # some grass at its foot
		var x := _rng.randf_range(0.12, 0.88) * img.get_width()
		_blade(img, Vector2(x, foot.y), Vector2(x + _rng.randf_range(-3, 3), foot.y - _rng.randf_range(3, 8)), c, 0)


## One blade, light at its tip, two pixels wide at its foot
func _blade(img: Image, a: Vector2, b: Vector2, colours: Array[Color], shade: int) -> void:
	var n := maxi(1, int(absf(b.y - a.y)))
	for i in n + 1:
		var t := float(i) / n
		var x := lerpf(a.x, b.x, t * t)
		var c := clampi(int(1.0 + t * 4.4) + shade, 0, TONES - 1)
		_put(img, int(x), int(a.y) - i, colours[c])
		if t < 0.55:
			_put(img, int(x) + 1, int(a.y) - i, colours[maxi(0, c - 1)])


func _tuft(img: Image, foot: Vector2, h: float, many: int, colours: Array[Color]) -> void:
	var order := range(many)
	order.shuffle()
	for i: int in range(many):
		var t := (i + 0.5) / many * 2.0 - 1.0
		var tall := h * (1.0 - 0.45 * t * t) * _rng.randf_range(0.65, 1.0)
		_blade(img, foot + Vector2(t * h * 0.32, 0), foot + Vector2(t * h * 0.62 + _rng.randf_range(-1, 1), -tall), colours, -1 if i % 3 == 0 else 0)


func _flowers(img: Image, foot: Vector2, h: float, v: int) -> void:
	var green := _colours(_map.FLOWER)
	_tuft(img, foot, h * 0.5, 6, green)
	var petal: Color = _map.PETALS[v]
	var shapes := [[".121.", "12221", "22h22", "12221", ".010."], ["11.22", "11222", ".1h1.", "01.12", "00.01"], [".121.", "12221", "11h12", "01110", "..0.."]]
	for f: Vector2 in [Vector2(-0.34, 0.62), Vector2(0.04, 0.98), Vector2(0.36, 0.74)]:
		var top := foot + Vector2(f.x, -f.y) * h
		var n := int(foot.y - top.y)
		for i in n:
			var t := float(i) / n
			_put(img, int(lerpf(foot.x + f.x * 4.0, top.x, t)), int(foot.y) - i, green[1 if i % 3 else 2])
			if i == int(n * 0.45):
				for k in 3:
					_put(img, int(lerpf(foot.x + f.x * 4.0, top.x, t)) + (k + 1) * (1 if f.x > 0.0 else -1), int(foot.y) - i - k / 2, green[3 + k / 2])
		for j in 5:
			for k in 5:
				var what: String = shapes[v][j][k]
				if what == ".":
					continue
				var c := petal.darkened(0.32).lerp(Color("5a4a90"), 0.15) if what == "0" else (petal.darkened(0.12) if what == "1" else petal.lightened(0.12))
				_put(img, int(top.x) + k - 2, int(top.y) + j - 2, Color("e39a2c") if what == "h" else c)

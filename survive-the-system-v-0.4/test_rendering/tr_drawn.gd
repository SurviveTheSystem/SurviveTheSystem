extends RefCounted
## Style 9, drawn: ink lines and thin watercolour on paper. Shade is made with hatching, on the plants and
## in the shadows on the ground, and the lines tremble a little, as in a drawn film.

const Sprites := preload("res://test_rendering/tr_sprites.gd")
const BIG := 1024                              # pixels, side of a tree's picture
const SMALL := 512                             # the same for the other things
const INK := Color("2b2a3a")
const PAPER := Color("f6efdd")
## Lines that tremble: another small shift of the picture 5 times per second
const TREMBLE := """
	vec2 q = UV * 90.0 + floor(TIME * 5.0) * 7.3;
	vec4 c = texture(atlas, UV + vec2(sin(q.y + sin(q.x * 0.7)), sin(q.x * 1.1 + sin(q.y * 0.8))) * 0.00022);
"""
## What the ground and the pond share
const HAND := """
	float grain = noise(w.xz * 23.0) * 0.6 + noise(w.xz * 61.0) * 0.4;      // (paper)
	vec4 f = texture(field, w.xz / 48.0 + 0.5);
	vec2 bent = w.xz + (vec2(noise(w.xz * 1.7), noise(w.xz * 1.7 + 40.0)) - 0.5) * 0.35;      // (an unsteady hand)
	float wash = noise(bent * 0.55) * 0.6 + noise(bent * 1.6 + 9.0) * 0.4;
"""
const GROUND := HAND + """
	float level = f.b * 0.75 + wash * 0.45;
	c = mix(vec3(0.60, 0.73, 0.45), vec3(0.79, 0.85, 0.55), smoothstep(0.25, 0.85, level));
	c = mix(c, vec3(0.50, 0.66, 0.44), (1.0 - smoothstep(0.0, 0.035, abs(level - 0.52))) * 0.35);       // (colour gathers where a wash dried)
	float edge = f.r + (wash - 0.5) * 0.35;
	c = mix(c, vec3(0.92, 0.80, 0.60) * (0.90 + 0.18 * wash), smoothstep(0.06, -0.06, edge));
	float h = f.g + (wash - 0.5) * 0.06;
	c = mix(c, vec3(0.95, 0.88, 0.68), smoothstep(0.27, 0.23, h));
	float ink = 0.0;
	float gap = smoothstep(0.30, 0.42, noise(w.xz * 0.9 + 3.0));
	ink = max(ink, (1.0 - smoothstep(0.008, 0.024, abs(edge))) * gap * step(0.24, h));
	ink = max(ink, (1.0 - smoothstep(0.006, 0.016, abs(h - 0.24))) * 0.7 * smoothstep(0.35, 0.45, noise(w.xz * 1.1)));
	// small strokes: grass in threes, stones on the path
	vec2 g = floor(w.xz / 0.55), p = fract(w.xz / 0.55) * 0.55 - 0.275 - (vec2(hash(g + 60.0), hash(g + 90.0)) - 0.5) * 0.25;
	float pick = hash(g + 30.0);
	if (edge > 0.15 && h > 0.3 && pick > 0.55) {
		for (int i = -1; i < 2; i++) {
			float t = clamp((0.07 - p.y) / 0.15, 0.0, 1.0);
			float x = p.x - float(i) * (0.018 + 0.05 * t * t);
			float in_ = step(abs(p.y), 0.08);
			ink = max(ink, (1.0 - smoothstep(0.002, 0.004 + 0.008 * (1.0 - t), abs(x))) * in_ * 0.75);
		}
	}
	if (edge < -0.1 && pick > 0.45) {
		float r = length(p * vec2(1.0, 1.5)) - 0.03 - 0.05 * hash(g + 7.0);
		c = mix(c, vec3(0.86, 0.84, 0.80), step(r, 0.0));
		ink = max(ink, (1.0 - smoothstep(0.004, 0.013, abs(r))) * 0.8);
	}
	if (side > 0.5) {
		vec2 q = vec2(w.x + w.z, w.y);
		q.y += (noise(q * vec2(0.7, 2.0)) - 0.5) * 0.25;
		float s = q.y * 2.2;
		c = mix(vec3(0.62, 0.47, 0.38), vec3(0.88, 0.74, 0.58), fract(floor(s) * 0.37)) * (0.9 + 0.2 * noise(q * vec2(0.6, 3.0)));
		ink = (1.0 - smoothstep(0.02, 0.07, abs(fract(s) - 0.5))) * 0.7 * smoothstep(0.3, 0.45, noise(q * vec2(0.8, 3.0)));
	}
	c = mix(c, vec3(0.17, 0.16, 0.23), ink * 0.85);
	c *= 0.93 + 0.12 * grain;
"""
## In the shade: a blue wash and hatching
const LIGHT := """
void light() {
	float shade = 1.0 - smoothstep(0.35, 0.65, ATTENUATION);
	float a = (w.x * 0.8 + w.z + w.y) * 7.5 + noise(w.xz * 1.5) * 1.6;
	float line = 1.0 - smoothstep(0.10, 0.10 + fwidth(a) * 1.5 + 0.06, abs(fract(a) - 0.5));
	line *= smoothstep(0.22, 0.42, noise(w.xz * vec2(2.2, 1.4) + 17.0)) * clamp(1.4 - fwidth(a) * 1.6, 0.0, 1.0);
	vec3 dark = mix(vec3(0.42, 0.46, 0.60), vec3(0.06, 0.06, 0.12), line * 0.75);
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * mix(vec3(1.0), dark, shade) * 0.95;
}
"""
const WATER := HAND + """
	float beat = floor(TIME * 5.0);
	float h = f.g + (wash - 0.5) * 0.12;
	c = mix(vec3(0.80, 0.91, 0.90), vec3(0.45, 0.68, 0.78), smoothstep(0.0, -0.75, h));
	c = mix(c, vec3(0.36, 0.59, 0.72), (1.0 - smoothstep(0.0, 0.05, abs(h + 0.45))) * 0.35);
	float ink = 0.0;
	for (int i = 0; i < 3; i++) {                       // (lines that follow the shore)
		float at = -0.07 - 0.13 * float(i) - 0.012 * sin(TIME * 0.9 + float(i));
		ink = max(ink, (1.0 - smoothstep(0.008, 0.024, abs(h - at))) * smoothstep(0.38 + 0.08 * float(i), 0.52 + 0.08 * float(i), noise(w.xz * 1.3 + float(i) * 9.0 + beat * 0.03)) * (0.8 - 0.2 * float(i)));
	}
	vec2 g = floor(w.xz / vec2(1.5, 0.8)), p = (fract(w.xz / vec2(1.5, 0.8)) - 0.5) * vec2(1.5, 0.8);
	p -= (vec2(hash(g + 20.0), hash(g + 50.0)) - 0.5) * vec2(0.5, 0.35);
	if (h < -0.5 && hash(g + floor(TIME * 0.4 + hash(g) * 3.0)) > 0.5) {      // (short waves)
		float y = p.y - 0.035 * sin(p.x * 11.0 + beat * 0.6);
		ink = max(ink, (1.0 - smoothstep(0.006, 0.020, abs(y))) * step(abs(p.x), 0.32) * 0.65);
	}
	c = mix(c, vec3(0.14, 0.22, 0.36), ink * 0.8);
	c *= 0.93 + 0.12 * grain;
"""

var _map: RefCounted
var _rng := RandomNumberGenerator.new()
var _c: Node2D
var _px := 100.0                               # pixels per metre of the picture being drawn
var _wait := false                             # collect triangles, see _colour
var _pts := PackedVector2Array()
var _cols := PackedColorArray()
var _ids := PackedInt32Array()
var _uv := {}                                  # kind * 3 + v -> [uv rect, size in metres]


func build(root: Node3D, map: RefCounted) -> void:
	_map = map
	_rng.seed = map.SEED
	var img: Image = await Sprites.paint(root, Vector2i(BIG * 4, BIG * 4), _draw_all, true)
	img.generate_mipmaps()
	var mat := Sprites.card_material(ImageTexture.create_from_image(img), false)
	mat.shader.code = mat.shader.code.replace("	vec4 c = texture(atlas, UV);\n", TREMBLE)
	var big := []
	var small := []
	for o: Dictionary in map.items:
		var u: Array = _uv[o.kind * 3 + o.v]
		var rect: Rect2 = u[0]
		if o.turn > PI:
			rect = Rect2(rect.end.x, rect.position.y, -rect.size.x, rect.size.y)
		var k: float = 0.93 + 0.10 * o.tint
		(big if o.kind < map.GRASS else small).append([o.pos - Vector3(0, 0.07, 0), u[1], rect, Color(k, k, k), Vector3.ZERO])
	Sprites.cards(root, map, big, mat, true)
	Sprites.cards(root, map, small, mat, false)
	var ground := Sprites.ground(root, map, GROUND)
	ground.shader.code += LIGHT
	Sprites.pond(root, map, WATER)


func _draw_all(c: Node2D) -> void:
	_c = c
	_wait = true
	for kind in _map.KINDS:
		for v in 3:
			var cell := BIG if kind < _map.BUSH else SMALL
			var i: int = kind * 3 + v
			var at := Vector2(i % 4, i / 4) * BIG
			if kind >= _map.BUSH:
				i -= 12
				at = Vector2(i % 8 * SMALL, BIG * 3 + i / 8 * SMALL)
			var box: Vector2 = _map.box(kind, v) * Vector2(1.12, 1.08)
			_px = minf(cell / box.x, cell / box.y) * 0.97
			var size := box * _px
			var rect := Rect2(at + Vector2((cell - size.x) / 2.0, cell - size.y), size)
			_uv[kind * 3 + v] = [Rect2(rect.position / (BIG * 4.0), rect.size / (BIG * 4.0)), box]
			_plant(kind, v, at + Vector2(cell / 2.0, cell - 0.05 * _px), _map.TALL[kind][v])
	_flush()


## A thin watercolour: lighter than the other styles, a bit of paper shows through
func _wash(kind: int, t: float) -> Color:
	return (_map.tone(kind, t) as Color).lerp(PAPER, 0.20)


# --- Pen and brush

## A pen line: swells in the middle, thin at the ends, never quite straight. `wide` in metres.
func _line(pts: PackedVector2Array, wide: float, colour := INK, even := false) -> void:
	var n := pts.size()
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	var closed := pts[0].distance_to(pts[n - 1]) < 0.5
	for i in n:
		var way := pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]
		if closed and (i == 0 or i == n - 1):
			way = pts[1] - pts[n - 2]
		var side := way.orthogonal().normalized()
		var t := float(i) / (n - 1)
		var w := wide * _px * 0.5 * (1.0 if even or closed else 0.35 + 0.75 * sin(t * PI))
		w *= 0.8 + 0.4 * (0.5 + 0.5 * sin(i * 1.7 + pts[0].x)) if not closed or i % (n - 1) else 1.0
		left.append(pts[i] + side * w)
		right.append(pts[i] - side * w)
	var first := _pts.size()
	_pts.append_array(left)
	_pts.append_array(right)
	for i in n - 1:
		var a := first + i
		_ids.append_array([a, a + n, a + 1, a + n, a + n + 1, a + 1])
	_colour(colour)


func _curve(a: Vector2, b: Vector2, bend: float, n := 7) -> PackedVector2Array:
	var out := PackedVector2Array()
	var side := (b - a).orthogonal() * bend
	for i in n + 1:
		var t := float(i) / n
		out.append(a.lerp(b, t) + side * sin(t * PI))
	return out


func _fan(pts: PackedVector2Array, mid: Vector2, colour: Color) -> void:
	var first := _pts.size()
	_pts.append(mid)
	_pts.append_array(pts)
	for i in range(1, pts.size()):
		_ids.append_array([first, first + i, first + i + 1])
	_colour(colour)


func _dot(at: Vector2, r: float, colour: Color) -> void:
	var pts := PackedVector2Array()
	var n := clampi(int(r * 0.8), 10, 40)
	for i in n + 1:
		pts.append(at + Vector2.from_angle(i * TAU / n) * r)
	_fan(pts, at, colour)


## Gives the new points their colour. The triangles wait and go to the canvas in big packs: much faster.
func _colour(colour: Color) -> void:
	var from := _cols.size()
	_cols.resize(_pts.size())
	for i in range(from, _pts.size()):
		_cols[i] = colour
	if not _wait or _pts.size() > 40000:
		_flush()


func _flush() -> void:
	if _ids.size() > 0:
		RenderingServer.canvas_item_add_triangle_array(_c.get_canvas_item(), _ids, _pts, _cols)
	_pts.clear()
	_cols.clear()
	_ids.clear()


## A leaf with its outline and middle line; `long` in metres
func _leaf(at: Vector2, way: Vector2, long: float, wide: float, fill: Color, pen: float) -> void:
	var side := way.orthogonal()
	var pts := PackedVector2Array()
	var l := long * _px
	for i in 6:
		var t := i / 5.0
		pts.append(at + way * l * t + side * sin(pow(t, 0.8) * PI) * wide * l)
	for i in range(4, -1, -1):
		var t := i / 5.0
		pts.append(at + way * l * t - side * sin(pow(t, 0.8) * PI) * wide * l)
	_fan(pts, at + way * l * 0.5, fill)
	_line(pts, pen)
	_line(PackedVector2Array([at + way * l * 0.1, at + way * l * 0.7]), pen * 0.6, Color(INK, 0.55), true)


## Parallel pen strokes, `gap` pixels apart, over the dark (lower right) side of a round shape
func _hatch(mid: Vector2, r: float, gap: float, pen: float, squash := 1.0) -> void:
	var dir := Vector2(-0.64, 0.77)              # (of the strokes)
	var across := Vector2(0.77, 0.64)
	var d := r * 0.12
	while d < r * 0.93:
		var half := sqrt(r * r - d * d)
		var a := -half * lerpf(0.25, 0.75, d / r) * _rng.randf_range(0.8, 1.1)
		var b := half * _rng.randf_range(0.72, 0.9)
		var p := mid + across * d + dir * a
		var q := mid + across * d + dir * b
		p.y = mid.y + (p.y - mid.y) * squash
		q.y = mid.y + (q.y - mid.y) * squash
		_line(_curve(p, q, -0.05, 5), pen, Color(INK, 0.62))
		d += gap * _rng.randf_range(0.8, 1.25)


# --- Plants

func _plant(kind: int, v: int, foot: Vector2, h: float) -> void:
	match kind:
		_map.PINE:
			_pine(v, foot, h)
		_map.ROCK:
			_rock(v, foot)
		_map.GRASS:
			_grass(foot, h, 9 + v)
		_map.FLOWER:
			_flowers(v, foot, h)
		_:
			_tree(kind, v, foot, h)


## A limb: filled, its two sides in ink, some lines of bark and hatching on the right
func _limb(a: Vector2, b: Vector2, r0: float, r1: float, bark: Color, birch: bool, flare := 1.0) -> void:
	var n := 12
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	var side := (b - a).orthogonal().normalized()
	if side.x > 0.0:
		side = -side
	var bend := _rng.randf_range(-0.025, 0.025) * a.distance_to(b)
	for i in n + 1:
		var t := float(i) / n
		var p := a.lerp(b, t) + side * sin(t * PI * 1.5) * bend
		var r := lerpf(r0, r1, pow(t, 0.8)) * _px * (1.0 + (flare - 1.0) * exp(-t * 11.0)) * _rng.randf_range(0.94, 1.06)
		left.append(p + side * r)
		right.append(p - side * r)
	var light := bark.lerp(PAPER, 0.25)
	for i in n:
		for k: Array in [[0.0, 1.0, light], [0.52, 1.0, bark.lerp(INK, 0.22) if not birch else Color("cfccc6")]]:
			var q := PackedVector2Array([left[i].lerp(right[i], k[0]), left[i].lerp(right[i], k[1]), left[i + 1].lerp(right[i + 1], k[1]), left[i + 1].lerp(right[i + 1], k[0])])
			_fan(PackedVector2Array([q[1], q[2], q[3]]), q[0], k[2])
	var pen := 0.032
	_line(left, pen, INK, true)
	_line(right, pen * 1.4, INK, true)
	if r0 < 0.05:
		return
	if birch:
		for i in 26:
			var t := _rng.randf_range(0.02, 0.97)
			var p := a.lerp(b, t) + side * sin(t * PI * 1.5) * bend
			var r := lerpf(r0, r1, t) * _px
			var s := _rng.randf_range(-0.9, 0.3)
			_line(PackedVector2Array([p - side * r * s, p - side * r * (s + 0.35), p - side * r * (s + _rng.randf_range(0.4, 0.7))]), _rng.randf_range(0.02, 0.05), INK)
		return
	for i in 15:                                    # (bark: long broken strokes, closer together on the dark side)
		var k := pow(_rng.randf(), 0.6) * 0.88 + 0.06
		var i0 := _rng.randi_range(0, n - 4)
		var pts := PackedVector2Array()
		for q in 4:
			pts.append(left[i0 + q].lerp(right[i0 + q], k + 0.03 * sin(q * 2.0 + i)))
		_line(pts, 0.018, Color(INK, 0.7))


func _tree(kind: int, v: int, foot: Vector2, h: float) -> void:
	var list: Array[Vector4] = _map.blobs(kind, v)
	var bush: bool = kind == _map.BUSH
	var pen := 0.016 if bush else 0.026
	if not bush:
		var r: float = _map.trunk_r(kind, v)
		var tip := foot + Vector2(0, -h * [0.66, 0, 0.93, 0.62][kind] * _px)
		for b in list:
			var y := clampf((b.y - absf(b.x) * 1.2) / h / [0.66, 1, 0.93, 0.62][kind], 0.38, 0.92)
			_limb(foot.lerp(tip, y), foot + Vector2(b.x, -b.y) * _px, r * 0.42, r * 0.12, _map.BARK[kind], false)
		_limb(foot, tip, r, r * 0.4, _map.BARK[kind], kind == _map.BIRCH, 1.9 if kind != _map.BIRCH else 1.3)
	list.sort_custom(func(a: Vector4, b: Vector4) -> bool: return a.z < b.z)
	var leaf: Vector2 = {_map.OAK: Vector2(0.34, 0.27), _map.BIRCH: Vector2(0.22, 0.33), _map.MAPLE: Vector2(0.32, 0.36), _map.BUSH: Vector2(0.17, 0.24)}[kind]
	for b in list:
		var mid := foot + Vector2(b.x, -b.y) * _px
		var r := b.w * _px * 0.90
		var tone := 0.52 + 0.75 * (b.y / h - 0.6) + 0.12 * b.z / b.w if not bush else 0.42 + 0.35 * b.y / h
		var fill := _wash(kind, tone)
		# leaves around the edge, then the wash over their inner ends
		var many := int(TAU * b.w / (leaf.x * 0.42))
		var order := range(many)
		order.shuffle()
		for i: int in order:
			var a := (i + _rng.randf_range(-0.3, 0.3)) * TAU / many
			var out := Vector2.from_angle(a)
			var at := mid + out * r * _rng.randf_range(0.80, 0.90)
			if at.y > foot.y - leaf.x * _px * 0.5:
				continue
			var light := -out.dot(Vector2(0.6, 0.75))
			_leaf(at, out.rotated(_rng.randf_range(-0.7, 0.7)), leaf.x * _rng.randf_range(0.8, 1.15), leaf.y, _wash(kind, tone + 0.22 * light + _rng.randf_range(-0.06, 0.06)), pen)
		var ring := PackedVector2Array()
		for i in 41:
			var a := i * TAU / 40.0
			var p := mid + Vector2.from_angle(a) * r * (0.90 + 0.035 * sin(a * 7.0 + b.x * 9.0))
			ring.append(Vector2(p.x, minf(p.y, foot.y - 2.0)))
		_fan(ring, mid, fill)
		# lighter where the sun comes from, darker below: a few wet spots of colour
		for i in 9:
			var a := _rng.randf_range(-0.9, 0.9)
			_dot(mid + Vector2(-0.6, -0.75).rotated(a) * r * _rng.randf_range(0.25, 0.5), r * _rng.randf_range(0.16, 0.32), Color(_wash(kind, tone + 0.32), 0.30))
			_dot(mid + Vector2(0.6, 0.75).rotated(a * 1.3) * r * _rng.randf_range(0.35, 0.58), r * _rng.randf_range(0.14, 0.28), Color(_wash(kind, tone - 0.30), 0.30))
		_hatch(mid, r * 0.86, (0.12 if not bush else 0.07) * _px, pen * 0.62)
		for i in int(b.w * b.w * (11.0 if not bush else 60.0)) + 3:         # some leaves inside
			var p := Vector2.from_angle(_rng.randf() * TAU) * sqrt(_rng.randf()) * 0.72
			var light := -p.dot(Vector2(0.6, 0.75))
			if mid.y + p.y * r > foot.y - leaf.x * _px:
				continue
			for k: float in [-0.75, 0.75, 0.0]:
				_leaf(mid + p * r, Vector2(0.2, 1.0).normalized().rotated(k + p.x), leaf.x * 0.8, leaf.y, _wash(kind, tone + 0.25 * light + 0.08), pen * 0.8)
	if bush:
		for i in 7 if v == 1 else 0:                # (berries)
			var b := list[_rng.randi() % list.size()]
			var p := foot + Vector2(b.x + _rng.randf_range(-0.5, 0.5) * b.w, -b.y - _rng.randf_range(-0.2, 0.5) * b.w) * _px
			_dot(p, 0.034 * _px, INK)
			_dot(p, 0.025 * _px, Color("d9584a"))


func _pine(v: int, foot: Vector2, h: float) -> void:
	_limb(foot, foot + Vector2(0, -h * 0.5 * _px), _map.trunk_r(_map.PINE, v), 0.06, _map.BARK[_map.PINE], false, 1.7)
	var list: Array[Vector3] = _map.tiers(v)
	for i in list.size():
		var t := list[i]
		var top := foot + Vector2(0, -t.y * _px)
		var tone := 0.40 + 0.35 * i / list.size()
		var fingers := 11
		var pts := PackedVector2Array([top])
		var tips: Array[Vector2] = []
		for k in fingers + 1:                       # (hanging ends of the boughs, from right to left)
			var s := 1.0 - 2.0 * k / fingers
			var low := t.x - 0.16 * t.z * (1.0 - s * s) + _rng.randf_range(-0.04, 0.04) * t.z
			var tip := foot + Vector2(s * t.z * _rng.randf_range(0.95, 1.05), -low) * _px
			if k == 0:                                # (the sides hang in a curve)
				for q: float in [0.3, 0.6, 0.85]:
					pts.append(top.lerp(tip, q) + Vector2(-1, 1) * sin(q * PI) * 0.09 * t.z * _px)
			pts.append(tip)
			tips.append(tip)
			if k < fingers:
				var s2 := s - 1.0 / fingers
				pts.append(foot + Vector2(s2 * t.z * 0.97, -(t.x + 0.13 * t.z - 0.12 * t.z * (1.0 - s2 * s2))) * _px)
			else:
				for q: float in [0.85, 0.6, 0.3]:
					pts.append(top.lerp(tip, q) + Vector2(1, 1) * sin(q * PI) * 0.09 * t.z * _px)
		pts.append(top)
		var mid := top.lerp(foot + Vector2(0, -t.x * _px), 0.55)
		_fan(pts, mid, _wash(_map.PINE, tone))
		for k in 7:                                 # (wet spots)
			var s := _rng.randf_range(-0.62, 0.62)
			_dot(mid + Vector2(s * t.z, _rng.randf_range(0.0, 0.18) * t.z) * _px, 0.17 * t.z * _px,
					Color(_wash(_map.PINE, tone - 0.32 * s - 0.05), 0.35))
		# needles: short strokes along lines that fan out from the top
		for k in tips.size() * 2 - 1:
			var tip: Vector2 = tips[k / 2] if k % 2 == 0 else tips[k / 2].lerp(tips[k / 2 + 1], 0.5) - Vector2(0, 0.10 * t.z * _px)
			var s := (tip.x - foot.x) / (t.z * _px)
			var steps := int((t.y - t.x) / 0.17)
			for q in range(1, steps):
				var u := float(q) / steps
				if _rng.randf() < 0.35 - 0.25 * s:       # (fewer on the light side)
					continue
				var p := top.lerp(tip, u) + Vector2(-signf(s) * absf(s), 1) * sin(u * PI) * 0.06 * t.z * _px
				var l := 0.15 * _px
				var way := Vector2(s * 0.9, 1.0).normalized()
				_line(_curve(p, p + way.rotated(0.3 * signf(s + 0.01)) * l, 0.12, 3), 0.018, Color(INK, 0.72))
		_line(pts, 0.030)
		_line(_curve(top + Vector2(0.05, 0.1) * _px, tips[0] + Vector2(-0.06, -0.04) * _px, 0.05), 0.045)     # (heavier on the dark side)


func _rock(v: int, foot: Vector2) -> void:
	for b: Vector4 in _map.blobs(_map.ROCK, v):
		var mid := foot + Vector2(b.x, -b.y) * _px
		var r := b.w * _px
		var ring := PackedVector2Array()
		var n := 10
		for i in n:
			var a := (i + _rng.randf_range(-0.25, 0.25)) * TAU / n
			var p := mid + Vector2(cos(a) * 1.08, sin(a)) * r * _rng.randf_range(0.88, 1.05)
			ring.append(Vector2(p.x, minf(p.y, foot.y)))
		ring.append(ring[0])
		var ridge := mid + Vector2(-0.08, -0.22) * r
		_fan(ring, ridge, _wash(_map.ROCK, 0.72))
		for i in n:                                  # flat sides around the ridge: light, middle, hatched
			var p := ring[i]
			var q := ring[i + 1]
			var out := ((p + q) / 2.0 - ridge).normalized()
			var dark := out.dot(Vector2(0.62, 0.78))
			_fan(PackedVector2Array([p, q]), ridge, _wash(_map.ROCK, 0.72 - 0.38 * dark))
			if dark > 0.0:
				var lines := int(3 + 6 * dark)
				for k in lines:
					var t := (k + 0.7) / (lines + 0.7)
					_line(_curve(ridge.lerp(p, t), ridge.lerp(q, t), 0.02, 3), 0.011, Color(INK, 0.6))
		for i in range(0, n, 2):
			_line(_curve(ring[i], ridge.lerp(ring[i], _rng.randf_range(0.1, 0.4)), 0.04, 5), 0.016)
		for i in 12:                                  # (moss and dots on top)
			var p := mid + Vector2(_rng.randf_range(-0.6, 0.5), _rng.randf_range(-0.85, -0.45)) * r
			_dot(p, _rng.randf_range(0.02, 0.06) * r, Color(_wash(_map.GRASS, 0.5), 0.55))
			_dot(p + Vector2(4, 5), 0.007 * _px, Color(INK, 0.7))
		_line(ring, 0.024)
	for i in 9:
		var x: float = _rng.randf_range(-1.0, 1.1) * _map.blobs(_map.ROCK, v)[0].w
		_blade(foot + Vector2(x * _px, 0), Vector2(_rng.randf_range(-0.05, 0.05), -_rng.randf_range(0.08, 0.2)), 0.018, _wash(_map.GRASS, 0.55))


func _blade(foot: Vector2, way: Vector2, wide: float, fill: Color) -> void:
	var tip := foot + way * _px
	var mid := foot.lerp(tip, 0.5) + Vector2(-way.x * 0.35, 0) * _px
	var side := Vector2(wide * _px, 0)
	var pts := PackedVector2Array([foot - side, mid - side * 0.8, tip, mid + side * 0.8, foot + side])
	_fan(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[4], pts[0]]), mid, fill)
	_line(PackedVector2Array([pts[0], pts[0].lerp(pts[1], 0.5), pts[1], pts[1].lerp(pts[2], 0.5), pts[2]]), 0.005, INK, true)
	_line(PackedVector2Array([pts[4], pts[4].lerp(pts[3], 0.5), pts[3], pts[3].lerp(pts[2], 0.5), pts[2]]), 0.008, INK, true)


func _grass(foot: Vector2, h: float, many: int) -> void:
	var order := range(many)
	order.shuffle()
	for i: int in order:
		var t := (i + 0.5) / many * 2.0 - 1.0
		var tall := h * (1.0 - 0.4 * t * t) * _rng.randf_range(0.6, 0.98)
		_blade(foot + Vector2(t * 0.26 * h * _px, 0), Vector2(t * 0.30 * h + _rng.randf_range(-0.03, 0.03), -tall), 0.021, _wash(_map.GRASS, _rng.randf_range(0.42, 0.9)))


func _flowers(v: int, foot: Vector2, h: float) -> void:
	for i in 5:
		_blade(foot + Vector2((i - 2) * 0.07 * h * _px, 0), Vector2((i - 2) * 0.13 * h, -h * _rng.randf_range(0.3, 0.5)), 0.02, _wash(_map.FLOWER, _rng.randf_range(0.4, 0.75)))
	var petal := (_map.PETALS[v] as Color).lerp(PAPER, 0.12)
	for f: Vector2 in [Vector2(-0.32, 0.62), Vector2(0.03, 0.88), Vector2(0.34, 0.72)]:
		var top := foot + Vector2(f.x, -f.y) * h * _px
		var root_ := foot + Vector2(f.x * 0.25 * h * _px, 0)
		_line(_curve(root_, top, 0.06 * signf(f.x)), 0.026, INK, true)
		_line(_curve(root_, top, 0.06 * signf(f.x)), 0.012, _wash(_map.FLOWER, 0.6), true)
		_leaf(root_.lerp(top, 0.4), Vector2(signf(f.x + 0.01), -0.6).normalized(), 0.12, 0.25, _wash(_map.FLOWER, 0.6), 0.009)
		var many: int = [9, 5, 6][v]
		for k in many:
			var way := Vector2.from_angle((k + 0.3 * f.x) * TAU / many)
			_leaf(top + way * 0.015 * _px, way, [0.10, 0.10, 0.095][v], [0.20, 0.42, 0.34][v], petal.darkened(0.10 if way.y > 0.3 else 0.0), 0.009)
		_dot(top, 0.036 * _px, INK)
		_dot(top, 0.027 * _px, Color("eaa83a"))

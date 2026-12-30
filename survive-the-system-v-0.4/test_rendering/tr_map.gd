extends RefCounted
## The tiny map, the same for the five styles: ground heights, path, pond, the place of every plant and
## rock, and the shape of each kind in metres. A style only decides how to draw this.

enum { OAK, PINE, BIRCH, MAPLE, BUSH, ROCK, GRASS, FLOWER }
const KINDS := 8
const SEED := 7
const SIZE := 48.0                             # metres, square, centre at 0
const HALF := 24.0
const FLOOR := -2.5                            # bottom of the map's sides
const WATER := 0.0
const POND := Vector2(7.0, -7.0)
const POND_R := 6.5
const PATH_W := 1.1                            # half width
const FIELD_N := 193                           # points per side of the field picture (4 per metre)

## Height of the three sizes of each kind
const TALL := [[5.2, 6.6, 8.0], [6.0, 8.0, 10.0], [5.6, 7.0, 8.4], [4.4, 5.4, 6.4], [0.9, 1.2, 1.6],
		[0.5, 0.9, 1.5], [0.4, 0.5, 0.65], [0.45, 0.5, 0.6]]
## Dark, middle, light
const COLOURS := [
	[Color("28523a"), Color("4b8a3c"), Color("9cc455")],
	[Color("1b4342"), Color("2e6c53"), Color("6aa566")],
	[Color("5c8636"), Color("9dba48"), Color("e0e07c")],
	[Color("8a3426"), Color("d06a2c"), Color("f6b850")],
	[Color("28563f"), Color("478748"), Color("8fb95e")],
	[Color("565c69"), Color("8a9099"), Color("c3c6c4")],
	[Color("3f7038"), Color("6fa043"), Color("b2ce62")],
	[Color("3f7038"), Color("6fa043"), Color("b2ce62")]]
const BARK := [Color("5b4032"), Color("5a3d30"), Color("e9e4d6"), Color("4f3831")]
const BARK_MARK := Color("3a3534")
const PETALS := [Color("f7f2e4"), Color("b088e0"), Color("f6cc4c")]
const PATH := Color("c09c68")
const SAND := Color("d6bd85")
const MUD := Color("5d6a55")
const EARTH := Color("7a5540")

var items: Array[Dictionary] = []              # kind, v (size 0..2), pos, turn, tint (0..1)
var field: ImageTexture                        # r: metres from the path's edge, g: height, b: patches 0..1
var _hills := FastNoiseLite.new()
var _patch := FastNoiseLite.new()


func _init() -> void:
	_hills.seed = SEED
	_hills.frequency = 0.045
	_hills.fractal_octaves = 2
	_patch.seed = SEED + 1
	_patch.frequency = 0.07
	_patch.fractal_octaves = 2
	_plant()
	var img := Image.create_empty(FIELD_N, FIELD_N, false, Image.FORMAT_RGBAF)
	for j in FIELD_N:
		for i in FIELD_N:
			var x := i * SIZE / (FIELD_N - 1) - HALF
			var z := j * SIZE / (FIELD_N - 1) - HALF
			img.set_pixel(i, j, Color(path_away(x, z), height(x, z), patch(x, z), 1.0))
	img.convert(Image.FORMAT_RGBAH)
	field = ImageTexture.create_from_image(img)


func height(x: float, z: float) -> float:
	var h := 1.15 + _hills.get_noise_2d(x, z) * 1.5
	return lerpf(-1.1, maxf(h, 0.35), smoothstep(-2.6, 1.4, pond_away(x, z)))


## Metres from the pond's edge, below 0 inside
func pond_away(x: float, z: float) -> float:
	var d := Vector2(x, z) - POND
	return d.length() - POND_R - _hills.get_noise_2d(d.normalized().x * 30.0, d.normalized().y * 30.0) * 3.0


## Metres from the path's edge, below 0 on it
func path_away(x: float, z: float) -> float:
	var slope := 0.72 * cos(x * 0.12 + 0.5)
	return absf(z - 6.0 * sin(x * 0.12 + 0.5) - 5.0) / sqrt(1.0 + slope * slope) - PATH_W \
			+ _patch.get_noise_2d(x * 4.0, z * 4.0) * 0.4


func patch(x: float, z: float) -> float:
	return clampf(0.5 + _patch.get_noise_2d(x, z) * 1.1, 0.0, 1.0)


func ground_colour(x: float, z: float) -> Color:
	var h := height(x, z)
	if h < WATER:
		return SAND.lerp(MUD, clampf(-h * 1.6, 0.0, 1.0))
	if h < 0.22:
		return SAND
	if path_away(x, z) < 0.0:
		return PATH
	return tone(GRASS, 0.18 + 0.5 * patch(x, z))


static func tone(kind: int, t: float) -> Color:
	var c: Array = COLOURS[kind]
	t = clampf(t, 0.0, 1.0) * 2.0
	return (c[0] as Color).lerp(c[1], t) if t < 1.0 else (c[1] as Color).lerp(c[2], t - 1.0)


static func is_tree(kind: int) -> bool:
	return kind <= MAPLE


## Radius of the trunk at its foot
static func trunk_r(kind: int, v: int) -> float:
	return float(TALL[kind][v]) * [0.042, 0.026, 0.018, 0.034][kind]


## The round masses of a crown, bush or rock: x, y, z, radius
static func blobs(kind: int, v: int) -> Array[Vector4]:
	var out: Array[Vector4] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED * 100 + kind * 10 + v
	var h: float = TALL[kind][v]
	match kind:
		OAK:
			out.append(Vector4(0, 0.62, 0, 0.25))
			for i in 6:
				var a := (i + rng.randf_range(-0.2, 0.2)) * TAU / 6.0
				out.append(Vector4(cos(a) * 0.25, rng.randf_range(0.46, 0.62), sin(a) * 0.25, rng.randf_range(0.16, 0.2)))
			out.append(Vector4(rng.randf_range(-0.08, 0.08), 0.81, rng.randf_range(-0.08, 0.08), 0.19))
		MAPLE:
			out.append(Vector4(0, 0.62, 0, 0.3))
			for i in 4:
				var a := (i + rng.randf_range(-0.2, 0.2)) * TAU / 4.0
				out.append(Vector4(cos(a) * 0.22, rng.randf_range(0.48, 0.6), sin(a) * 0.22, 0.2))
			out.append(Vector4(0.03, 0.8, 0.02, 0.2))
		BIRCH:
			for i in 6:
				var a := i * 2.4 + rng.randf()
				out.append(Vector4(cos(a) * 0.085, 0.4 + 0.094 * i, sin(a) * 0.085, [0.13, 0.15, 0.15, 0.14, 0.12, 0.1][i]))
		BUSH:
			out.append(Vector4(0, 0.5, 0, 0.5))
			for i in 4:
				var a := (i + rng.randf_range(-0.2, 0.2)) * TAU / 4.0
				out.append(Vector4(cos(a) * 0.5, 0.32, sin(a) * 0.5, rng.randf_range(0.34, 0.44)))
		ROCK:
			out.append(Vector4(0, 0.35, 0, 0.65))
			out.append(Vector4(0.62, 0.15, 0.2, 0.42))
	for i in out.size():
		out[i] *= h
	return out


## The skirts of a pine, from the lowest: x = foot, y = top, z = radius at the foot (metres)
static func tiers(v: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var h: float = TALL[PINE][v]
	var n := 5 + v
	for i in n:
		var t := float(i) / n
		out.append(Vector3(0.15 + 0.85 * t, minf(0.15 + 0.85 * t + 1.7 / n, 1.0), lerpf(0.23, 0.07, t)) * h)
	return out


## Width and height that hold the whole shape
static func box(kind: int, v: int) -> Vector2:
	var h: float = TALL[kind][v]
	if kind == PINE:
		return Vector2(0.5 * h, h * 1.03)
	if kind >= GRASS:
		return Vector2(h * 1.3, h * 1.05)
	var w := 0.0
	var top := 0.0
	for b in blobs(kind, v):
		w = maxf(w, absf(b.x) + b.w)
		top = maxf(top, b.y + b.w)
	return Vector2(w * 2.15, top * 1.06)


func _plant() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var want := {OAK: 92, BUSH: 60, ROCK: 26, FLOWER: 170, GRASS: 2600}     # (OAK: all the trees)
	var room := {OAK: 2.7, BUSH: 1.5, ROCK: 1.6, FLOWER: 0.0, GRASS: 0.0}    # metres between two
	var big: Array[Dictionary] = []
	for group: int in want:
		var left: int = want[group]
		for attempt in left * 12:
			if left == 0:
				break
			var edge := HALF - (1.6 if group < GRASS else 0.4)
			var x := rng.randf_range(-edge, edge)
			var z := rng.randf_range(-edge, edge)
			var pond := pond_away(x, z)
			var path := path_away(x, z)
			if height(x, z) < 0.3 or path < (0.9 if group < ROCK else 0.15) or (group == OAK and pond < 1.8):
				continue
			if group == GRASS and patch(x, z) < rng.randf() * 0.75:
				continue
			if group == FLOWER and (path > 4.0 and pond > 4.0 or patch(x, z) < 0.45):
				continue
			var near := false
			if group < GRASS:
				for o in big:
					if Vector2(o.pos.x - x, o.pos.z - z).length() < minf(room[group], room[mini(o.kind, OAK) if o.kind < BUSH else o.kind]):
						near = true
						break
			if near:
				continue
			var kind := group
			if group == OAK:
				var p := _hills.get_noise_2d(x + 200.0, z) * 2.0 + rng.randf_range(-0.35, 0.35)
				kind = PINE if p < 0.0 else (BIRCH if rng.randf() < (0.6 if pond < 6.0 else 0.22) else (MAPLE if rng.randf() < 0.3 else OAK))
			var item := {kind = kind, v = rng.randi_range(0, 2), pos = Vector3(x, height(x, z), z),
					turn = rng.randf() * TAU, tint = rng.randf()}
			items.append(item)
			if group < GRASS:
				big.append(item)
			left -= 1

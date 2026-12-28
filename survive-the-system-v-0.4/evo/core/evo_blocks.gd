class_name EvoBlocks
## The ground of a small planet, in blocks: WIDE x WIDE m, HIGH m high, its edges meet. Each block
## holds amounts of the four elements (EvoMatter: carbon, water, nitrogen, mineral), FULL units in
## at most; 0: air. Under SOLID units of anything but water, a block is open: air, or water with what
## it carries. The ground's empty part is room for water. This is the copy that is drawn and walked on:
## EvoBlocksGpu runs the planet. On its own for now (screen evo_blocks.tscn): the simulation doesn't use it.
##
##   cubes    16 x 16 x 16 blocks each, one PackedInt32Array: a block is 4 bytes, one per element.
##            A cube of one single block kind (deep rock, sky) shares its array with all the others
##            like it (plain)

const Matter := preload("res://evo/core/evo_matter.gd")
const WIDE := 256.0                            # m
const HIGH := 64.0                             # m
const CUBE := 16                               # blocks per side of a cube
const FULL := 200                              # units of matter in a block, at most
const SOLID := 60                              # least units (without water) for ground
## name, units of carbon, water, nitrogen, mineral
const KINDS := [
	["Soil", 30, 25, 10, 100],
	["Rich soil", 60, 35, 24, 46],
	["Sand", 0, 8, 1, 150],
	["Rock", 0, 2, 0, 198],
	["Coal", 176, 4, 2, 18],
]
enum { SOIL, RICH, SAND, ROCK, COAL }

var size := 1.0                                # m, a block's side
var n := 256                                   # blocks per side of the planet
var high := 64                                 # blocks
var cubes_n := 16                              # cubes per side
var cubes_h := 4
var cubes: Array[PackedInt32Array] = []        # x + cubes_n (z + cubes_n y); inside: x + 16 (z + 16 y)
var plain := PackedByteArray()                 # per cube: 1: all the same block (shared array)
var sea := 16.0                                # m: open blocks under it start full of water

var blocks := PackedInt32Array()                # the block of each kind, then of the sea (another planet's: set before make)

var _shared := {}                              # block -> its plain cube
var _heights := PackedFloat32Array()           # blocks, per column (making only)
var _tops := PackedInt32Array()                # the kind on top (making only)


static func pack(c: int, w: int, ni: int, m: int) -> int:
	var v := c | w << 8 | ni << 16 | m << 24
	return v - (1 << 32) if v >= 1 << 31 else v     # (as the arrays keep it: signed)


static func kind(k: int) -> int:
	return pack(KINDS[k][1], KINDS[k][2], KINDS[k][3], KINDS[k][4])


## Units of each element in a block.
static func units(b: int) -> PackedInt32Array:
	return PackedInt32Array([b & 255, b >> 8 & 255, b >> 16 & 255, b >> 24 & 255])


## Its mix, as EvoMatter wants it.
static func mix(b: int) -> PackedFloat64Array:
	var u := units(b)
	var all := maxf(u[0] + u[1] + u[2] + u[3], 1.0)
	return PackedFloat64Array([u[0] / all, u[1] / all, u[2] / all, u[3] / all])


static func called(b: int) -> String:
	return called_units(units(b))


## By what is in it, dry: the closest kind of ground, or plant matter.
static func called_units(u: PackedInt32Array) -> String:
	var dry := maxf(u[0] + u[2] + u[3], 1.0)
	var best := 0.35
	var out := "Plant matter"
	for k in KINDS:
		var all: float = k[1] + k[3] + k[4]
		var d: float = 0.5 * (absf(u[0] / dry - k[1] / all) + absf(u[2] / dry - k[3] / all) + absf(u[3] / dry - k[4] / all))
		if k[0] == "Coal" and u[2] / dry > 0.03:       # (as rich in carbon, but it lived)
			continue
		if d < best:
			best = d
			out = k[0]
	return out


static func solid(b: int) -> bool:
	return (b & 255) + (b >> 16 & 255) + (b >> 24 & 255) >= SOLID


## Units of water, if the block is open.
static func water(b: int) -> int:
	return 0 if solid(b) else b >> 8 & 255


## Seconds to dig it by hand: the harder, the longer.
static func dig_time(b: int) -> float:
	return 0.15 + 0.12 * Matter.properties(mix(b))[0]


# --- Making ---------------------------------------------------------------------------------

## A new planet with blocks of `side` m (1 or 2). land: an EvoLand (its heights and materials,
## stretched over it), or null: hills from the seed. (On the thread that calls, and its helpers.)
## wet: the part of the planet under the sea.
func make(side: float, land: RefCounted, s := 1, wet := 0.3) -> void:
	size = side
	n = int(WIDE / size)
	high = int(HIGH / size)
	cubes_n = n / CUBE
	cubes_h = high / CUBE
	_shared.clear()
	if blocks.is_empty():
		for k in KINDS.size():
			blocks.append(kind(k))
		blocks.append(FULL << 8)
	_heights.resize(n * n)
	_tops.resize(n * n)
	if land != null:
		_from_land(land)
	else:
		_hills(s)
	var order := _heights.duplicate()
	order.sort()
	sea = floorf(order[int(clampf(wet, 0.0, 0.95) * (order.size() - 1))]) * size
	if wet <= 0.0:
		sea = 0.0
	for c in _tops.size():                         # sand on the shore and under the sea
		if _heights[c] * size < sea + 1.5 and land == null:
			_tops[c] = SAND
	cubes.clear()
	cubes.resize(cubes_n * cubes_n * cubes_h)
	plain.resize(cubes.size())
	for v in [0, blocks[ROCK]]:
		var a := PackedInt32Array()
		a.resize(CUBE * CUBE * CUBE)
		a.fill(v)
		_shared[v] = a
	var made: Array = []                           # (each thread writes its own place)
	made.resize(cubes.size())
	var t := WorkerThreadPool.add_group_task(func(i): made[i] = _make_cube(i), cubes.size())
	WorkerThreadPool.wait_for_group_task_completion(t)
	for i in cubes.size():
		plain[i] = int(made[i] is int)
		cubes[i] = _shared[made[i]] if made[i] is int else made[i]


## The terrain editor's: its lowest point 4 m up; too high a relief is flattened to fit.
func _from_land(land: RefCounted) -> void:
	var low: float = land.bottom()
	var squash := minf(1.0, (HIGH - 14.0) / maxf(land.top() - low, 1.0))
	var span := Vector2(n, n)
	var as_kind := [SOIL, RICH, SAND, ROCK, SAND, SAND]     # (its water and ice: no water here yet)
	for z in n:
		for x in n:
			_heights[x + n * z] = (4.0 + (land.height_at(x, z, span) - low) * squash) / size
			_tops[x + n * z] = as_kind[land.kinds[land.point_at(x, z, span)]]


## Sums of waves that fit a whole number of times: so the edges meet.
func _hills(s: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("blocks %d" % s)
	var waves: Array = []
	for k in 26:
		var f := Vector2i(rng.randi_range(-9, 9), rng.randi_range(-9, 9))
		if f == Vector2i.ZERO:
			f = Vector2i(1, 0)
		waves.append([Vector2(f) * TAU / n, rng.randf() * TAU, 11.0 / pow(Vector2(f).length(), 1.3)])
	var rows := func(z):
		for x in n:
			var h := 26.0
			for w in waves:
				h += w[2] * sin(w[0].x * x + w[0].y * z + w[1])
			h = clampf(h, 4.0, HIGH - 8.0)
			_heights[x + n * z] = h / size
			_tops[x + n * z] = (RICH if h < 30.0 else (SOIL if h < 40.0 else ROCK))
	for z in n:
		rows.call(z)


## One cube: its array, or a number if it is all that block.
func _make_cube(i: int) -> Variant:
	var x0 := i % cubes_n * CUBE
	var z0 := i / cubes_n % cubes_n * CUBE
	var y0 := i / (cubes_n * cubes_n) * CUBE
	var low := INF
	var top := 0.0
	for z in CUBE:
		for x in CUBE:
			var h := _heights[x0 + x + n * (z0 + z)]
			low = minf(low, h)
			top = maxf(top, h)
	var skin := 5.0 / size                         # what isn't plain rock, under the surface
	var wet := int(sea / size) - y0                # its first dry block
	if y0 >= top and wet <= 0:
		return 0
	var seam := 10.0 / size                        # a coal seam, this deep under the hills
	if y0 + CUBE < low - skin and (y0 > top - seam or y0 + CUBE < low - seam - 3.0 / size):
		return blocks[ROCK]
	var out := PackedInt32Array()
	out.resize(CUBE * CUBE * CUBE)
	var rock := blocks[ROCK]
	for z in CUBE:
		for x in CUBE:
			var c := x0 + x + n * (z0 + z)
			var h := int(ceilf(_heights[c])) - y0       # its first block of air
			var on := blocks[_tops[c]]
			var below := on if _tops[c] != RICH else blocks[SOIL]
			var deep := h - int(ceilf(4.0 / size))
			var coal := h - int(seam) if _tops[c] == RICH or _tops[c] == SOIL else -99
			for y in range(maxi(h, 0), mini(wet, CUBE)):
				out[x + CUBE * (z + CUBE * y)] = blocks[-1]
			for y in mini(h, CUBE):
				var b := rock
				if y == h - 1:
					b = on
				elif y >= deep:
					b = below
				elif y <= coal and y > coal - ceili(2.0 / size):
					b = blocks[COAL]
				out[x + CUBE * (z + CUBE * y)] = b
	return out


# --- Reading and changing -------------------------------------------------------------------

## The block at (x, y, z), in blocks: x and z go round; under the planet: rock, over it: air.
func at(x: int, y: int, z: int) -> int:
	if y < 0:
		return kind(ROCK)
	if y >= high:
		return 0
	x = posmod(x, n)
	z = posmod(z, n)
	return cubes[(x >> 4) + cubes_n * ((z >> 4) + cubes_n * (y >> 4))][(x & 15) + CUBE * ((z & 15) + CUBE * (y & 15))]


## Its bytes, for the graphics card (cube after cube).
func bytes() -> PackedByteArray:
	var out := PackedByteArray()
	for a in cubes:
		out.append_array(a.to_byte_array())
	return out


## First block of ground (wet: or of water) a ray meets within `reach` m: [met, block, the open block before it].
func hit(from: Vector3, dir: Vector3, reach: float, wet := false) -> Array:
	var o := from / size
	var p := Vector3i(o.floor())
	var before := p
	var step := Vector3i(dir.sign())
	var next := Vector3(INF, INF, INF)
	var each := Vector3(INF, INF, INF)
	for k in 3:
		if absf(dir[k]) > 1e-9:
			each[k] = 1.0 / absf(dir[k])
			next[k] = ((p[k] + 1 - o[k]) if dir[k] > 0.0 else (o[k] - p[k])) * each[k]
	while true:
		var b := at(p.x, p.y, p.z)
		if solid(b) or (wet and water(b) >= 12):
			return [true, p, before]
		var k := next.min_axis_index()
		if next[k] * size > reach:
			break
		before = p
		p[k] += step[k]
		next[k] += each[k]
	return [false, p, before]


# --- Drawing --------------------------------------------------------------------------------

## What faces() needs of cube i, as it is now: itself and the six around it; [] if nothing shows.
func around(i: int) -> Array:
	var cx := i % cubes_n
	var cz := i / cubes_n % cubes_n
	var cy := i / (cubes_n * cubes_n)
	if plain[i] and cubes[i][0] == 0:
		return []
	var out: Array = [cubes[i]]
	var hidden := plain[i] == 1
	for d in SIDES:
		var y: int = cy + d.y
		if y < 0 or y >= cubes_h:
			out.append(PackedInt32Array())
			hidden = hidden and y < 0
			continue
		var j := posmod(cx + d.x, cubes_n) + cubes_n * (posmod(cz + d.z, cubes_n) + cubes_n * y)
		out.append(cubes[j])
		hidden = hidden and plain[j] == 1 and cubes[j][0] != 0
	return [] if hidden else out


const SIDES := [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const CORNERS := [
	[Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(1, 1, 1), Vector3(1, 1, 0)],
	[Vector3(0, 0, 1), Vector3(0, 0, 0), Vector3(0, 1, 0), Vector3(0, 1, 1)],
	[Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(0, 1, 1)],
	[Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(1, 0, 0), Vector3(0, 0, 0)],
	[Vector3(1, 0, 1), Vector3(0, 0, 1), Vector3(0, 1, 1), Vector3(1, 1, 1)],
	[Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0)]]


## 0: air, 1: water worth drawing, 2: ground.
static func _class(b: int) -> int:
	if (b & 255) + (b >> 16 & 255) + (b >> 24 & 255) >= SOLID:
		return 2
	return int((b >> 8 & 255) >= 12)


## The faces that show, of the ground and of the water: two surfaces' arrays (in m, from the cube's
## corner; [] if none). from: around(). (On any thread.)
static func faces(from: Array, side: float) -> Array:
	if from.is_empty():
		return [[], []]
	var a: PackedInt32Array = from[0]
	var c := PackedByteArray()                     # classes, with one block of border: 18 x 18 x 18
	c.resize(5832)
	var k := -1
	var last := 0
	var last_c := 0
	for y in 16:
		for z in 16:
			var q := 1 + 18 * (z + 1 + 18 * (y + 1))
			for x in 16:
				k += 1
				var b := a[k]
				if b != last:
					last = b
					last_c = _class(b)
				if last_c:
					c[q + x] = last_c
	for f in 6:
		var o: PackedInt32Array = from[f + 1]
		for v in 16:
			for u in 16:
				var to: int
				var at_: int
				match f:
					0: to = 17 + 18 * (u + 1 + 18 * (v + 1)); at_ = 16 * (u + 16 * v)
					1: to = 18 * (u + 1 + 18 * (v + 1)); at_ = 15 + 16 * (u + 16 * v)
					2: to = u + 1 + 18 * (v + 1 + 18 * 17); at_ = u + 16 * v
					3: to = u + 1 + 18 * (v + 1); at_ = u + 16 * (v + 240)
					4: to = u + 1 + 18 * (17 + 18 * (v + 1)); at_ = u + 256 * v
					_: to = u + 1 + 18 * 18 * (v + 1); at_ = u + 16 * (15 + 16 * v)
				c[to] = _class(o[at_]) if not o.is_empty() else (2 if f == 3 else 0)
	const STEP := [1, -1, 324, -324, 18, -18]
	var sets: Array = []
	for w in 2:
		sets.append([PackedVector3Array(), PackedVector3Array(), PackedColorArray(), PackedInt32Array()])
	k = -1
	for y in 16:
		for z in 16:
			var q := 18 * (z + 1 + 18 * (y + 1))
			for x in 16:
				k += 1
				q += 1
				var me := c[q]
				if me == 0:
					continue
				if c[q + 1] == 2 and c[q - 1] == 2 and c[q + 324] == 2 and c[q - 324] == 2 and c[q + 18] == 2 and c[q - 18] == 2:
					continue
				if me == 1 and c[q + 1] and c[q - 1] and c[q + 324] and c[q - 324] and c[q + 18] and c[q - 18]:
					continue
				var b := a[k]
				var col := Color((b & 255) / 255.0, (b >> 8 & 255) / 255.0, (b >> 16 & 255) / 255.0, (b >> 24 & 255) / 255.0)
				var tall := Vector3.ONE
				if me == 1 and c[q + 324] == 0:
					tall.y = (b >> 8 & 255) / float(FULL)
				var s: Array = sets[2 - me]
				for f in 6:
					if c[q + STEP[f]] == 2 if me == 2 else c[q + STEP[f]] != 0:
						continue
					var v: int = s[0].size()
					var o := Vector3(x, y, z)
					for p in 4:
						s[0].append((o + CORNERS[f][p] * tall) * side)
						s[1].append(Vector3(SIDES[f]))
						s[2].append(col)
					s[3].append_array([v, v + 1, v + 2, v, v + 2, v + 3])
	var out: Array = []
	for s in sets:
		if s[0].is_empty():
			out.append([])
			continue
		var m := []
		m.resize(Mesh.ARRAY_MAX)
		m[Mesh.ARRAY_VERTEX] = s[0]
		m[Mesh.ARRAY_NORMAL] = s[1]
		m[Mesh.ARRAY_COLOR] = s[2]
		m[Mesh.ARRAY_INDEX] = s[3]
		out.append(m)
	return out

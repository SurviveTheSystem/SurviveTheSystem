extends RefCounted
## A terrain made by hand (the terrain editor): a height per point of a square grid, what the ground
## holds there, and the water standing on it. Saved in user://terrains/<name>.terrain. A world can carry one
## (EvoWorld.land): it is drawn under its life. Its edges meet, as the world's do.
## What the ground holds: units of Earth's compounds (EvoPlanetChemistry's slots 0-11), as a block of the 3D
## planet, FULL at most: `units`. Under SOLID units of anything but water it is open water.
## With `planet` it is the ground of a 3D planet in blocks (EvoPlanetView makes it and keeps its heights
## and units up to date): one height per block column, no slopes.
## It is stretched over whatever it is laid on (`span`, m): heights stay as they are.

const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const DIR := "user://terrains"
const VERSION := 5                            # (1: a material per point, instead of units; 2: no layer, pond or air; 3: 0 m was the usual ground, the obsidian at -30; 4: 200 units in a block)
const LAYER := 4.0                             # m: how deep the ground holds `units`, where nothing was added or taken; rock is below
const FILM := 1.0                              # m: water less deep than this doesn't spread over dry ground
const LOWEST := 0.0                            # m: the top of the obsidian, the same in every world. Bare, a point's layer is 1 m of it, under 0
const START := 30.0                            # m: a new terrain's flat ground
const HIGHEST := 60.0                          # m: of the ground. Its planet is 64 m high: 1 m of obsidian, this, and room for water
const TOP := 64.0
const OLD_FLOOR := -31.0                       # version 3's
const CREST := 15.0
const SLOTS := 12                              # compounds a block can hold
const FULL := 100
const SOLID := 30
const OLD := [0, 1, 2, 3, 5, 5]                # version 1's materials (soil, rich soil, sand, rock, water, ice) in EvoPlanetChemistry.EARTH_GROUND

## How far a planet's blocks are drawn as slopes: 0 steps, 1 slopes. Only a look: the blocks stay as they are.
static var slope := 1.0
## For the shaders that draw on a planet's ground: `high` is a texture of heights, one per block.
const SLOPE := """
uniform float slope = 1.0;
float wide_(sampler2D high) { return float(textureSize(high, 0).x); }
// The ground at this corner of four blocks: their average, and the lowest and highest of them (c: in blocks)
float corner_mean(sampler2D high, vec2 c) { return textureLod(high, c / wide_(high), 0.0).r; }
vec2 corner_ends(sampler2D high, vec2 c) {
	vec4 v = vec4(textureLod(high, (c + vec2(0.5, 0.5)) / wide_(high), 0.0).r, textureLod(high, (c + vec2(-0.5, 0.5)) / wide_(high), 0.0).r,
			textureLod(high, (c + vec2(0.5, -0.5)) / wide_(high), 0.0).r, textureLod(high, (c - vec2(0.5, 0.5)) / wide_(high), 0.0).r);
	return vec2(min(min(v.x, v.y), min(v.z, v.w)), max(max(v.x, v.y), max(v.z, v.w)));
}
// The ground as drawn at any place (in blocks)
float ground_at(sampler2D high, vec2 p) {
	vec2 c = floor(p), f = p - c;
	float flat_ = textureLod(high, (c + 0.5) / wide_(high), 0.0).r;
	if (slope <= 0.0) return flat_;
	return mix(flat_, mix(mix(corner_mean(high, c), corner_mean(high, c + vec2(1.0, 0.0)), f.x),
			mix(corner_mean(high, c + vec2(0.0, 1.0)), corner_mean(high, c + 1.0), f.x), f.y), slope);
}
"""

static var chosen: RefCounted = null           # from the editor to the main scene

var N := 256                                   # points per side: 256, or 128 (a planet has one per block, 1 m). Set by _init, from_dict and set_planet only
var name := ""
var size := 200.0                              # side (m)
var heights := PackedFloat32Array()            # m, N x N, point (x, z) at x + N z
var units := PackedByteArray()                 # per compound s and point k: at place(k, s)
var over := PackedByteArray()                  # a planet's: units of water in the block on it, 4 bytes per point ([]: not known)
var lying := PackedByteArray()                 # a planet's: units of dead matter lying on this point, 4 bytes per point: all of it, then only its water ([]: not known)
var whole := PackedByteArray()                 # a planet's: units in the whole column at this point, 2 bytes each: slots 0, 1 of every point, then 2, 3 ... then 20-23 ([]: not asked for)
var carried := PackedByteArray()               # a planet's: what the water of this point has dissolved, slots 20-23 of EvoPlanetChemistry, 4 bytes per point ([]: not known)
var layer := PackedFloat32Array()              # m, per point: how deep it holds `units` ([]: LAYER everywhere). Grows and shrinks with what is added and taken
var pond := PackedFloat32Array()               # m of water standing on the ground, per point ([]: none)
var air := PackedInt32Array()                  # units per slot of EvoPlanetChemistry in its planet's air ([]: as usual)
var nitrate := PackedInt32Array()              # units dissolved in the ground's water and the water on it, per point ([]: none)
var sun := 1.0                                 # how far its planet is from its sun (EvoPlanetChemistry.far)
var without := PackedInt32Array()              # elements taken out of all of it, the rock below too
var has_sea := false                           # a planet's only: its sea stands at `sea` (m). Made by hand, all water is in `pond`
var sea := 0.0

## The chemistry it is made of ({}: none), as EvoEarths has it
var chem := {}
var planet := {}                               # {}: none; else what it is made from: seed (hills), wet (part under the sea), from (a terrain's to_dict, or {}), low (EvoBlocks.low)

var _height_tex: ImageTexture = null
var _units_tex: ImageTexture = null


func _init(side := 256) -> void:
	N = side
	heights.resize(N * N)
	heights.fill(START)
	_fill(PackedByteArray())


# --- What the ground holds --------------------------------------------------------------------

## In `units`: three pictures of N x N points, 4 compounds each (so the graphics card takes it as it is).
func place(k: int, s: int) -> int:
	return ((s >> 2) * N * N + k) * 4 + (s & 3)


## Version 1's material of each point as units ([]: soil everywhere).
func _fill(kinds: PackedByteArray) -> void:
	units = PackedByteArray()
	var kinds_ := Stuff.grounds(PackedInt32Array())
	for part in 3:
		var of := PackedInt32Array()
		for m in OLD:
			var x: PackedInt32Array = kinds_[m]
			var v := 0
			for s in 4:
				if part * 4 + s < x.size():
					v |= int(x[part * 4 + s]) << (8 * s)
			of.append(v)
		var a := PackedInt32Array()
		a.resize(N * N)
		if kinds.is_empty():
			a.fill(of[0])
		else:
			for k in N * N:
				a[k] = of[kinds[k]]
		units.append_array(a.to_byte_array())


## Rock in place of the compounds that are asleep (EvoPlanetChemistry.ASLEEP), as much of it: the ground keeps its shape.
func _only_awake() -> void:
	var P := N * N * 4
	for s in SLOTS:
		if Stuff.asleep(s):
			var from := place(0, s)
			var to := place(0, Stuff.ROCK)
			for k in range(0, P, 4):
				if units[from + k] > 0:
					units[to + k] += units[from + k]
					units[from + k] = 0
	for s in air.size():
		if Stuff.asleep(s):
			air[s] = 0
	if Stuff.asleep(Stuff.NITRATE):
		nitrate = PackedInt32Array()


## The obsidian of older terrains was just under their lowest ground: all of it goes down to OLD_FLOOR. Where only
## rock was seen there is more of it now; a layer that would reach under it ends there. Then 0 m is the obsidian, and
## the relief as its planet had it (flattened, where it was too high).
func _on_floor() -> void:
	if not planet.is_empty():
		return
	var shows: bool = Stuff.grounds(without)[3][Stuff.GLASS] > 0
	for k in N * N:
		if shows:
			break
		shows = bare(k)
	if shows:
		var by := OLD_FLOOR - (low() - LAYER)
		if by != 0.0:
			for k in N * N:
				heights[k] = minf(heights[k] + by, 100.0)
	if low() - LAYER < OLD_FLOOR:
		if layer.is_empty():
			layer.resize(N * N)
			layer.fill(LAYER)
		for k in N * N:
			heights[k] = maxf(heights[k], OLD_FLOOR + 1.0)
			layer[k] = clampf(layer[k], 1.0, heights[k] - OLD_FLOOR)
	var base := _old_base()
	var flat := _old_flat()
	for k in N * N:
		var more := layer_at(k) - LAYER
		heights[k] = LOWEST if bare(k) else minf(LAYER + (heights[k] - more - base) * flat + more, HIGHEST)
		if bare(k) and not layer.is_empty():
			layer[k] = 1.0


## The height that was 5 m up on version 3's planets, and how much their relief was flattened.
func _old_base() -> float:
	return minf(low(), maxf(OLD_FLOOR + LAYER, top() - 50.0))


func _old_flat() -> float:
	return minf(1.0, 50.0 / maxf(top() - _old_base(), 1.0))


## The ground of its planet as it is now, as a terrain to work on.
func off_planet() -> void:
	planet = {}
	name = "Planet ground"
	layer.resize(N * N)
	for k in N * N:
		heights[k] = clampf(heights[k] - 1.0, LOWEST, HIGHEST)      # (block 0 is the obsidian)
		if bare(k) or heights[k] < 1.0:
			heights[k] = LOWEST
			for s in SLOTS:
				units[place(k, s)] = FULL if s == Stuff.GLASS else 0
		layer[k] = clampf(heights[k], 1.0, LAYER)
	pond = PackedFloat32Array()
	if has_sea:
		_drown(sea - 1.0)
	has_sea = false
	over = PackedByteArray()
	wet()


## The units at point k, per compound.
func at(k: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for s in SLOTS:
		out.append(units[place(k, s)])
	return out


func layer_at(k: int) -> float:
	return LAYER if layer.is_empty() else layer[k]


## Its part of the ground of a 256 x 256 m planet: as much of the air belongs to it (EvoPlanetChemistry.share).
func share() -> float:
	return N * N / 65536.0


func air_units() -> PackedInt32Array:
	if air.size() == Stuff.SLOTS:
		return air.duplicate()
	var a := PackedInt32Array()
	a.resize(Stuff.SLOTS)
	for s in Stuff.USUAL_AIR:
		a[s] = 0 if Stuff.asleep(s) else roundi(Stuff.USUAL_AIR[s] * share())
	return a


## Whether nothing lies on the obsidian here.
func bare(k: int) -> bool:
	return units[place(k, Stuff.GLASS)] > FULL / 2


## Takes element e out of the whole planet: every compound that has it, in the layer, the rock below, the
## water and the air. The layer sinks where it was. Rock with nothing left is obsidian.
func take_out(e: int) -> void:
	var no := without.duplicate()
	if not no.has(e):
		no.append(e)
	var kinds := Stuff.grounds(no)
	without = no
	var this := PackedInt32Array([e])
	var wet_ := Stuff.has_any(Stuff.SEA, this)
	if wet_:
		pond = PackedFloat32Array()
	if layer.is_empty():
		layer.resize(N * N)
		layer.fill(LAYER)
	var flat: bool = kinds[3][Stuff.GLASS] > 0     # (no rock is left either: all lies on the flat floor)
	var known := {}                                # (few different grounds: each worked out once)
	for k in N * N:
		var u := at(k)
		var key := [u, layer[k]]
		if not known.has(key):
			known[key] = _left(u, layer[k], this, wet_, kinds)
		var x: Array = known[key]
		if x[0] != u:
			for s in SLOTS:
				units[place(k, s)] = x[0][s]
		heights[k] = (LOWEST if bare(k) else x[1]) if flat else heights[k] - x[2]
		layer[k] = x[1]
	air = air_units()
	for s in Stuff.SLOTS:
		if Stuff.has_any(s, this):
			air[s] = 0
	if Stuff.has_any(Stuff.NITRATE, this):
		nitrate = PackedInt32Array()
	settle()
	wet()


## A flat world of obsidian: no element in it, no water, no air.
func empty() -> void:
	heights.fill(LOWEST)
	layer.resize(N * N)
	layer.fill(1.0)
	pond = PackedFloat32Array()
	over = PackedByteArray()
	nitrate = PackedInt32Array()
	units.fill(0)
	for k in N * N:
		units[place(k, Stuff.GLASS)] = FULL
	air.resize(Stuff.SLOTS)
	air.fill(0)
	without = PackedInt32Array(range(Stuff.EARTH.size()))


## [units, layer, how much it sinks] of a point without these elements.
static func _left(u: PackedInt32Array, deep: float, this: PackedInt32Array, wet_: bool, kinds: Array) -> Array:
	var v := u.duplicate()
	var sinks := 0.0
	if dry(u) < SOLID:
		if not wet_:
			return [u, deep, 0.0]
		v = kinds[2].duplicate()                     # (a pool on sand: the sand is left)
		return [v, LAYER - 2.0, 2.0]
	for s in SLOTS:
		if Stuff.has_any(s, this):
			v[s] = 0
	var left := dry(v)
	if left == dry(u):
		return [v, deep, 0.0]
	if left * deep < 50.0:                        # (nearly nothing: 1 m of the rock stays)
		return [kinds[3].duplicate(), 1.0, deep - 1.0]
	var now := maxf(minf(deep - (dry(u) - left) * deep / FULL, left * deep / 50.0), 1.0)
	var all := 0
	var most := 0
	for s in SLOTS:
		v[s] = roundi(v[s] * deep / now)
		all += v[s]
		if v[s] > v[most]:
			most = s
	if all > FULL:
		var w := mini(v[Stuff.SEA], all - FULL)
		v[Stuff.SEA] -= w
		v[most] -= all - FULL - w
	return [v, now, deep - now]


## The lowest rock under the layer, plus LAYER: what a planet puts LAYER m up.
func low() -> float:
	if layer.is_empty():
		return bottom()
	var t := INF
	for k in heights.size():
		t = minf(t, heights[k] - layer[k])
	return t + LAYER


## `over` from the ponds (all, or one point).
func wet(k := -1) -> void:
	if pond.is_empty():
		over = PackedByteArray()
		return
	if over.is_empty():
		over.resize(N * N * 4)
		k = -1
	for i in range(N * N) if k < 0 else [k]:
		var u := roundi(pond[i] * FULL)
		over[i * 4] = mini(u, 255)
		over[i * 4 + 1] = mini(u >> 8, 255)          # (all of it, for the picture)
		over[i * 4 + 2] = u & 255


## The ground, or the water on it, per point.
func surface() -> PackedFloat32Array:
	var out := heights.duplicate()
	if not pond.is_empty():
		for k in N * N:
			if pond[k] > 0.0:
				out[k] += pond[k]
	return out


## The sea level of older terrains, as water on the ground.
func _drown(level: float, part := 1.0) -> void:
	if pond.is_empty():
		pond.resize(N * N)
	for k in N * N:
		if heights[k] < level:
			pond[k] += (level - heights[k]) * part


## Lets the water run to the lowest place and lie flat. Only the waters where something changed since
## `h` and `p` (heights and pond before; none: all of them). No water is lost or made.
func settle(h := PackedFloat32Array(), p := PackedFloat32Array()) -> void:
	if pond.is_empty():
		return
	var state := PackedByteArray()                 # 1: looked at
	state.resize(N * N)
	var was := PackedByteArray()                   # 1: it was under water: it stays so with less than FILM
	was.resize(N * N)
	var pours := []
	for k in N * N:
		if not h.is_empty() and heights[k] == h[k] and pond[k] == (p[k] if not p.is_empty() else 0.0):
			continue
		for from: int in [k, _next(k, 0), _next(k, 1), _next(k, 2), _next(k, 3)]:
			if pond[from] <= 0.0 or state[from] == 1:
				continue
			var cells := PackedInt32Array([from])     # one water
			state[from] = 1
			var i := 0
			var much := 0.0
			var low_ := INF
			var high := -INF
			var shore := INF
			var deepest := from
			while i < cells.size():
				var c := cells[i]
				i += 1
				var s := heights[c] + pond[c]
				much += pond[c]
				low_ = minf(low_, s)
				high = maxf(high, s)
				if heights[c] < heights[deepest]:
					deepest = c
				for d in 4:
					var q := _next(c, d)
					if pond[q] <= 0.0:
						shore = minf(shore, heights[q])
					elif state[q] == 0:
						state[q] = 1
						cells.append(q)
			if high - low_ > 0.02 or shore + FILM <= high:
				pours.append([much, deepest])
				for c in cells:
					was[c] = 1
	for k in N * N:
		if was[k] == 1:
			pond[k] = 0.0
	for x in pours:
		_pour(x[0], x[1], was)


## The point beside k: d 0 to 3. (The edges meet.)
func _next(k: int, d: int) -> int:
	if d == 0:
		return k + 1 if k % N < N - 1 else k + 1 - N
	if d == 1:
		return k - 1 if k % N > 0 else k - 1 + N
	return (k + N) % (N * N) if d == 2 else (k - N + N * N) % (N * N)


## Pours `much` (m of water x points) on point `at_`: it fills the place, spills over its lowest edge, runs down,
## fills the next one... Dry ground needs FILM m of water to get wet, else a pool on flat ground would cover the world.
func _pour(much: float, at_: int, was: PackedByteArray) -> void:
	const BY := 20.0                               # places in order of height, 5 cm at a time, then the nearest first
	const FROM := 60.0
	const RINGS := 46                              # of 4 points
	var turn := 0
	var asked := PackedInt32Array()                # turn in which it was put in order
	asked.resize(N * N)
	while much > 1e-4:
		turn += 1
		var order := []
		order.resize(6000 * RINGS)
		var lowest := order.size()
		var cells := PackedInt32Array()
		var sum := 0.0
		var used := 0.0
		var most_ := -INF
		var spill := -1
		var b := at_
		asked[b] = turn
		while true:
			var e := heights[b] + pond[b]
			if not cells.is_empty():
				var need := (e + (0.0 if was[b] == 1 or pond[b] > 0.0 else FILM)) * cells.size() - sum - used
				if used + maxf(need, 0.0) >= much:
					used = much
					break
				if e < most_ - FILM - 0.02 and turn < 3000:
					spill = b
					break
				used += maxf(need, 0.0)
			cells.append(b)
			sum += e
			most_ = maxf(most_, e)
			for d in 4:
				var q := _next(b, d)
				if asked[q] != turn:
					asked[q] = turn
					var i := clampi(int((heights[q] + pond[q] + (0.0 if was[q] == 1 or pond[q] > 0.0 else FILM) + FROM) * BY), 0, 5999)
					var x := absi(q % N - at_ % N)
					var z := absi(q / N - at_ / N)
					i = i * RINGS + int(Vector2(mini(x, N - x), mini(z, N - z)).length() * 0.25)
					if order[i] == null:
						order[i] = [q]
					else:
						order[i].append(q)
					lowest = mini(lowest, i)
			while lowest < order.size() and (order[lowest] == null or order[lowest].is_empty()):
				lowest += 1
			if lowest >= order.size():                # (the whole world is under water)
				used = much
				break
			b = order[lowest].pop_back()
		if spill >= 0:                             # (it runs out down to the edge)
			var full := 0.0
			for c in cells:
				full += maxf(most_ - heights[c] - pond[c], 0.0)
			used = minf(used, full)
		if used > 0.0:
			var level := (sum + used) / cells.size()
			var all := 0.0
			for tries in 6:                            # (what stands out of it holds none)
				all = 0.0
				var under := 0
				for c in cells:
					var t := level - heights[c] - pond[c]
					if t > 0.0:
						all += t
						under += 1
				if absf(all - used) < 1e-4 * used:
					break
				level += (used - all) / maxi(under, 1)
			for c in cells:
				var t := level - heights[c] - pond[c]
				if t > 0.0:
					pond[c] += t * used / all
			much -= used
		if spill < 0:
			break
		at_ = spill


static func dry(u: PackedInt32Array) -> int:
	var v := 0
	for s in SLOTS:
		if s != Stuff.SEA:
			v += u[s]
	return v


## The nearest kind of EvoBlocks (0 soil, 2 sand, 3 rock), for planets that can't hold these units.
func kind_of(k: int) -> int:
	var u := at(k)
	var d := dry(u)
	return 2 if d < SOLID or u[Stuff.ROCK] * 4 > d * 3 else (3 if d >= 95 else 0)


## Atoms of element e (as in EvoPlanetChemistry.EARTH) in one unit of each compound.
static func atoms_in(e: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for s in SLOTS:
		var x: Array = Stuff.EARTH_HAS[s]
		out.append(x[e] if e < x.size() else 0)
	return out


## ...and in a unit of each thing water dissolves (slots 20-23).
static func salt_atoms(e: int) -> Vector4:
	var out := Vector4.ZERO
	for s in 4:
		var x: Array = Stuff.EARTH_HAS[Stuff.LOST + s]
		out[s] = x[e] if e < x.size() and not Stuff.asleep(Stuff.LOST + s) else 0
	return out


## Dissolved atoms of element e at point k.
func _dissolved(k: int, w: Vector4) -> float:
	if carried.is_empty():
		return salt_at(k) * w[2]
	return carried[k * 4] * w[0] + carried[k * 4 + 1] * w[1] + carried[k * 4 + 2] * w[2] + carried[k * 4 + 3] * w[3]


## Atoms of element e at point k: in its ground, and in the water on it.
func atoms(k: int, e: int) -> int:
	var w := atoms_in(e)
	var v := 0.0
	for s in SLOTS:
		if w[s] > 0.0:
			v += w[s] * units[place(k, s)]
	v += _dissolved(k, salt_atoms(e))
	return int(v + (w[Stuff.SEA] * over[k * 4] if not over.is_empty() else 0.0))


## In the whole column at point k: its units x `w` (slots 0-11, then 20-23).
func whole_at(k: int, w: PackedFloat32Array) -> float:
	var v := 0.0
	if not whole.is_empty():
		for s in w.size():
			if w[s] != 0.0:
				v += w[s] * whole.decode_u16(((s >> 1) * N * N + k) * 4 + (s & 1) * 2)
	return v


## Nitrate in one block at point k, about.
func salt_at(k: int) -> int:
	if nitrate.is_empty():                         # (a running planet's: in its top block)
		return 0 if over.is_empty() else over[k * 4 + 3]
	return mini(ceili(nitrate[k] / LAYER), 255)


## The most nitrate point k can hold: 255 units per block with water. 0: it is dry.
func salt_most(k: int) -> int:
	var on := 0.0 if pond.is_empty() else pond[k]
	var in_ := layer_at(k) if at(k)[Stuff.SEA] >= 5 and not bare(k) else 0.0
	return 255 * (int(on) + int(in_)) if on + in_ >= 1.0 else 0


## The most atoms of element e at a point (one point in 13 is looked at).
func most(e: int) -> float:
	var w := atoms_in(e)
	var from := []                                # [first place, atoms]
	for s in SLOTS:
		if w[s] > 0.0:
			from.append([place(0, s), w[s]])
	var top_ := 0.0
	var salty := salt_atoms(e)
	for k in range(0, N * N, 13):
		var v := 0.0
		for x in from:
			v += units[x[0] + k * 4] * x[1]
		if not over.is_empty():
			v += w[Stuff.SEA] * over[k * 4]
		v += _dissolved(k, salty)
		top_ = maxf(top_, v)
	return top_


func chem_name() -> String:
	return String(chem.get("name", "Earth"))


## Made of Earth's nine elements, with these properties (EvoEarths).
func use_earth(c: Dictionary) -> void:
	chem = c.duplicate(true)


## The ground's height at (x, z), the terrain laid over `span` m.
func height_at(x: float, z: float, span: Vector2) -> float:
	return _height(heights, x, z, span)


## ...as it is drawn: a planet's slopes.
func drawn_at(x: float, z: float, span: Vector2) -> float:
	return _drawn(heights, x, z, span)


## The average of the four blocks around corner (a, b).
func corner(h: PackedFloat32Array, a: int, b: int) -> float:
	var a0 := posmod(a - 1, N)
	var b0 := posmod(b - 1, N) * N
	a = posmod(a, N)
	b = posmod(b, N) * N
	return (h[a0 + b0] + h[a + b0] + h[a0 + b] + h[a + b]) * 0.25


func _drawn(h: PackedFloat32Array, x: float, z: float, span: Vector2) -> float:
	var y := _height(h, x, z, span)
	if planet.is_empty() or slope <= 0.0:
		return y
	var u := fposmod(x / span.x, 1.0) * N
	var v := fposmod(z / span.y, 1.0) * N
	var a := int(u)
	var b := int(v)
	return lerpf(y, lerpf(lerpf(corner(h, a, b), corner(h, a + 1, b), u - a), lerpf(corner(h, a, b + 1), corner(h, a + 1, b + 1), u - a), v - b), slope)


func _height(h: PackedFloat32Array, x: float, z: float, span: Vector2) -> float:
	var u := fposmod(x / span.x, 1.0) * N
	var v := fposmod(z / span.y, 1.0) * N
	var a := int(u)
	var b := int(v)
	if not planet.is_empty():
		return h[a % N + (b % N) * N]
	u -= a
	v -= b
	a %= N
	b = (b % N) * N
	var a2 := (a + 1) % N
	var b2 := (b + N) % (N * N)
	return lerpf(lerpf(h[a + b], h[a2 + b], u), lerpf(h[a + b2], h[a2 + b2], u), v)


## The nearest point to (x, z).
func point_at(x: float, z: float, span: Vector2) -> int:
	return posmod(roundi(x / span.x * N), N) + N * posmod(roundi(z / span.y * N), N)


## A 3D planet: hills number `s` with this part under the sea, or the ground and the sea of terrain `from`.
func set_planet(s: int, part_wet: float, from: RefCounted = null) -> void:
	if from != null:
		if from.N != N:
			_init(from.N)
		name = from.name
	size = float(N)
	planet = {"seed": s, "wet": part_wet, "from": from.to_dict() if from != null else {}, "low": true}


## New heights for a square of w x w columns (a planet's). Returns whether any changed.
func set_columns(x0: int, z0: int, w: int, h: PackedFloat32Array) -> bool:
	var moved := false
	for k in w * w:
		var c := x0 + k % w + N * (z0 + k / w)
		if heights[c] != h[k]:
			heights[c] = h[k]
			moved = true
	return moved


func top() -> float:
	var t := -INF
	for v in heights:
		t = maxf(t, v)
	return t


func bottom() -> float:
	var t := INF
	for v in heights:
		t = minf(t, v)
	return t


## Where a ray meets the ground: [met, the point (not met: where it passed closest), the crests
## it passed less than CREST m above on its way, nearest first].
## `on`: other heights to look at (the editor: those before the stroke).
func hit(from: Vector3, dir: Vector3, span: Vector2, on := PackedFloat32Array()) -> Array:
	var h := heights if on.is_empty() else on
	var least := minf(span.x, span.y) / N * 0.5
	var t := 0.0
	if from.y > TOP:                          # (nothing above that)
		if dir.y >= 0.0:
			return [false, from, []]
		t = (TOP - from.y) / dir.y
	var last := t
	var near := INF
	var closest := from
	var crests := []
	var gap0 := INF                               # the last step's gap, and whether it was shrinking
	var falling := false
	var before := from
	for k in 4000:
		var p := from + dir * t
		var gap := p.y - _drawn(h, p.x, p.z, span)
		if gap <= 0.0:
			for j in 16:
				var m := (last + t) * 0.5
				p = from + dir * m
				if p.y > _drawn(h, p.x, p.z, span):
					last = m
				else:
					t = m
			p = from + dir * t
			p.y = _drawn(h, p.x, p.z, span)
			return [true, p, crests]
		if gap > gap0 and falling and gap0 < CREST and crests.size() < 6:
			crests.append(before)
		falling = gap < gap0
		gap0 = gap
		before = p
		if gap < near:
			near = gap
			closest = p
		if t > 10000.0 or (dir.y >= 0.0 and p.y > TOP):
			break
		last = t
		t += clampf(gap * 0.4, least, 40.0)
	return [false, closest, crests]


# --- On the graphics card -------------------------------------------------------------------

func height_tex() -> ImageTexture:
	if _height_tex == null:
		refresh()
	return _height_tex


## N wide, 5 N high: see `units`; then `over`, then what is dissolved.
func units_tex() -> ImageTexture:
	if _units_tex == null:
		_units_tex = ImageTexture.create_from_image(_picture())
	return _units_tex


func _picture() -> Image:
	var bytes := units.duplicate()
	if over.is_empty():
		bytes.resize(N * N * 16)                   # (zeros)
	else:
		bytes.append_array(over)
	if not carried.is_empty():
		bytes.append_array(carried)
	else:
		bytes.resize(N * N * 20)                   # (zeros)
		for k in N * N if not nitrate.is_empty() else 0:
			if nitrate[k] > 0:
				bytes[N * N * 16 + k * 4 + 2] = salt_at(k)
	return Image.create_from_data(N, N * 5, false, Image.FORMAT_RGBA8, bytes)


## After a change of heights or units.
func refresh() -> void:
	var a := Image.create_from_data(N, N, false, Image.FORMAT_RF, heights.to_byte_array())
	if _height_tex == null:
		_height_tex = ImageTexture.create_from_image(a)
	elif _height_tex.get_width() != N:             # (another terrain in here)
		_height_tex.set_image(a)
	else:
		_height_tex.update(a)
	if _units_tex != null and _units_tex.get_width() != N:
		_units_tex.set_image(_picture())
	elif _units_tex != null:
		_units_tex.update(_picture())


# --- Files ----------------------------------------------------------------------------------

## (Copies: a packed array handed over is shared, its later changes too.)
func to_dict() -> Dictionary:
	return {"version": VERSION, "name": name, "size": size, "n": N, "heights": heights.duplicate(),
			"units": units.duplicate(), "layer": layer.duplicate(), "pond": pond.duplicate(), "air": air.duplicate(), "nitrate": nitrate.duplicate(), "sun": sun, "without": without.duplicate(), "has_sea": has_sea, "sea": sea,
			"chem": chem.duplicate(true), "planet": planet.duplicate(true)}


## Fills this terrain from to_dict() data. Returns "" or what is wrong with it.
func from_dict(d: Variant) -> String:
	if not d is Dictionary or not int(d.get("version", 0)) in [1, 2, 3, 4, VERSION] or not int(d.get("n", 0)) in [128, 256]:
		return "not a terrain file (or another version)"
	if int(d.n) != N:
		_init(int(d.n))
	var h = d.get("heights")
	var old: bool = d.version == 1
	var k = d.get("kinds" if old else "units")
	if not h is PackedFloat32Array or not k is PackedByteArray or h.size() != N * N or k.size() != N * N * (1 if old else SLOTS):
		return "this terrain file is damaged"
	if old:
		for v: int in k:
			if v >= OLD.size():
				return "this terrain has a material this version doesn't know"
	var more := []
	for x in ["layer", "pond"]:
		var a = d.get(x, PackedFloat32Array())
		if not a is PackedFloat32Array or not a.size() in [0, N * N]:
			return "this terrain file is damaged"
		more.append(a.duplicate())
	var gases = d.get("air", PackedInt32Array())
	if not gases is PackedInt32Array or not gases.size() in [0, Stuff.SLOTS]:
		return "this terrain file is damaged"
	var salts = d.get("nitrate", PackedInt32Array())
	if not salts is PackedInt32Array or not salts.size() in [0, N * N]:
		return "this terrain file is damaged"
	nitrate = salts.duplicate()
	layer = more[0]
	pond = more[1]
	air = gases.duplicate()
	sun = clampf(float(d.get("sun", 1.0)), 0.1, 10.0)
	without = PackedInt32Array()
	for e in d.get("without", PackedInt32Array()):
		if int(e) >= 0 and int(e) < Stuff.EARTH.size():
			without.append(int(e))
	name = String(d.get("name", ""))
	size = float(d.get("size", 200.0))
	heights = h.duplicate()
	if old:
		_fill(k)
	else:
		units = k.duplicate()
		if int(d.version) < 5:
			_halve()
		_only_awake()
	planet = d.get("planet", {}).duplicate(true)
	has_sea = bool(d.get("has_sea", true))
	sea = float(d.get("sea", -1.0))
	if has_sea and planet.is_empty():
		_drown(sea, _old_flat() if int(d.version) < 4 else 1.0)
		has_sea = false
	if int(d.version) < 4:
		_on_floor()
	wet()
	var c = d.get("chem", {})                     # (version 1 may have another chemistry: left out)
	chem = c.duplicate(true) if c is Dictionary and c.has("elements") else {}
	if not chem.is_empty() and not chem.get("real", false):      # (from before water froze and boiled where it really does: as warm, for life)
		chem.temperature += Stuff.USUAL - 250.0
		chem.real = true
	if _height_tex != null:
		refresh()
	return ""


## Units from when a block held 200: half of each (what one is short of, the next one gets).
func _halve() -> void:
	for k in N * N:
		var rest := 0
		for s in SLOTS:
			var p := place(k, s)
			var v := units[p] + rest
			units[p] = v >> 1
			rest = v & 1


static func names() -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(DIR)
	if da == null:
		return out
	for f in da.get_files():
		if f.ends_with(".terrain"):
			out.append(f.get_basename())
	out.sort()
	return out


## The name as its file will have it ("" if nothing is left of it).
static func clean(n: String) -> String:
	return n.strip_edges().validate_filename()


static func path_of(n: String) -> String:
	return "%s/%s.terrain" % [DIR, clean(n)]


static func remove(n: String) -> void:
	DirAccess.remove_absolute(path_of(n))


## Saves it under its name. Returns "" or what went wrong.
func save() -> String:
	name = clean(name)
	if name == "":
		return "give it a name first"
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open(path_of(name), FileAccess.WRITE)
	if f == null:
		return "can't write " + path_of(name)
	f.store_var(to_dict())
	f.close()
	return ""


func open(n: String) -> String:
	var f := FileAccess.open(path_of(n), FileAccess.READ)
	if f == null:
		return "can't open " + path_of(n)
	var d = f.get_var()
	f.close()
	var e := from_dict(d)
	if e == "":
		name = clean(n)                           # (a file copied or renamed: its new name)
	return e

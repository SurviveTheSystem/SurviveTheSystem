extends "res://evo/gpu/evo_blocks_gpu.gd"
class_name EvoPlanetRulesGpu
## The small living planet (EvoBlocksGpu) with real compounds instead of four elements (EvoPlanetChemistry):
## what blocks, plants and the air hold changes only by whole balanced reactions, so every atom is
## conserved. Water, rain, light, shade and genes follow the same rules as there; what differs:
##   energy     nothing but the store: light makes it, and living, growing and rotting use it up
##              with a gas of the air. When this gas is gone, plants and rot both stop
##   body       made from the air and water (dear), or taken ready from the ground (cheap)
##   shell      made from ore of the ground; when dead it slowly turns back into ore
## With Earth's ten cycles (EvoPlanetChemistry.earth), more:
##   phosphate  a plant's living matter needs 1 for 6; it only comes from rock and from what died
##   rock       rain washes ground away, it sinks in the sea; volcanoes melt the sea floor and bring it back
##   dissolved  water holds carbon gas, calcium, nitrate and silica (`salt`): they go where it goes, and stay when it dries (silica asleep for now: EvoPlanetChemistry.ROCK_CYCLE)
##   soil       things rot fastest where it is damp and warm, slowly where it is dry, soaked (no air gets in: peat) or cold, and
##              slower with depth. A part of it becomes humus, which rots much slower and helps the ground hold water. Humus is
##              slot 2 while nitrogen is asleep (living matter is sugar then, and nothing else uses it)
##   nitrogen   (asleep for now: EvoPlanetChemistry.ASLEEP) some plants fix it from the air as ammonia, at a price; rot makes ammonia too. It clings to the ground, where it
##              becomes nitrate if air gets in; roots take both, and soaked ground gives the nitrogen of nitrate back
##   sulfur     volcano gas burns to acid, which comes down as rain; bad air dims the light plants use
## The edits have 12 amounts.

const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const MAKE := 8
const VOLCANO := 9
const PEEK := 10
const LAY := 11
const TALLY := 12
const SLIDE := 14
const HAND := 15
const TRADE := 16
const MOIST := 17
const TIDY := 18
const WHOLE := 19
const WIND := 20
const DRIFT := 21                             # the air's water, tile by tile: it spreads and goes with the wind
const CLOUD := 22                             # ...it dries up into it, and rains out of it
const ADD_UP := 23
const HALVE := 25
const PUFFS := 24
const WARM := 8                                # numbers per place in `warm`
const DEEP_HALF := 2.0                         # blocks down: half of what the sun, shade and water do is left (as in the shader)
const AIR_CELL := 4                            # columns a side of a place of the air (as EvoSoil's patches)
const GIVEN := 64                              # in `air`: units put in (less those taken out) by hand, per slot, from here
enum { UP, DOWN, SMOOTH, FLATTEN, ADD, TAKE, GAS, MIX }      # what a hand does
const PARTS := 6                               # of a tally: open water, ground, dead matter, plants, air; and what came by hand
const KEPT := ["blocks", "salt", "seen", "air", "ground", "plants", "vapour", "warm", "foot"]      # (and `mist`) what a moment is made of
const COUNTS := 100                            # in `air`: how often each reaction was done, from here, and each move (RAIN ... SAND in the shader)
const COUNTED := 56
const FLOWS := {32: "flow_rain", 53: "flow_rain", 45: "flow_ground_dries", 46: "flow_sea_dries", 47: "flow_leaves", 48: "flow_roots", 49: "flow_soaks", 50: "flow_springs",
		51: "flow_dead_dry", 43: "flow_rot", 41: "flow_humus", 42: "flow_humus_rots", 37: "flow_gas_in", 38: "flow_gas_out"}      # per count: the world's rule that says how fast it goes, x its usual speed

const OXY_EARTH := 1400000                     # 100 % there: its water holds a good part of the carbon, so life makes less oxygen

var stuff: RefCounted                          # EvoPlanetChemistry
var volcanoes: Array[Vector2i] = []            # their columns
var warmth := 0.0                              # K, now: bare dry ground in the sun, as the sun and the air make it
var warm := PackedInt32Array()                 # per place of the air (AIR_CELL), WARM numbers: how warm it is (thousandths of K), (work), (not used), (work), is it frozen?, water going up per step (thousandths). As last read
var shade_cools := 8.0                         # K less where it is quite dark under the leaves
var dry_cools := 3.0                           # K less for each unit of water that goes up per step and place
var rises := 0.05                              # m per step: how much faster the air's water goes up than down
var high_cools := 20.0                         # K less in the air at the top of the world: there it holds less water (only that)
var deep_cools := 4.0                          # K less deep in the ground (EvoWorld.rules)
var boils := false                             # the sea boils everywhere: no rain
var rot := 1.0                                 # how fast dead matter rots on and in the ground, x this (a world of the lab: its rule rot_speed)
var wind := Vector2(0.09, 0.23)                # where the air goes, m per step
var vapour := PackedInt32Array()               # per place of the air (AIR_CELL), its 16 lowest tiles of air: water in them, how much they hold (thousandths of a unit); tiles of cloud over it (x 100), rain there per column in 4 steps, in thousandths. As last read
var _now := 0                                  # which half of `mist` is the air now
var humus := 0.1                               # part of what rots in the ground that becomes humus instead of gas (rule humus)
var _flows := PackedInt32Array()               # per count: its speed, in thousandths; and where they are in the book
var _flow_at := 0
var ice := false                               # everything is frozen, for now
var heat := 0.25                               # blocks brought up per step


func _init(w: RefCounted, bytes: PackedByteArray, mm: RID, s: RefCounted) -> void:
	stuff = s
	_kinds = Stuff.AIRY
	rounds = 2
	_flag = float(s.frozen)
	super(w, bytes, mm)
	var rng := RandomNumberGenerator.new()         # three volcanoes, far from each other
	rng.seed = hash("volcanoes %.1f" % w.sea)
	for turn in 200:
		var at_ := Vector2i(rng.randi() % w.n, rng.randi() % w.n)
		if volcanoes.size() < 3 and volcanoes.all(func(v): return Vector2(v - at_).length() > w.n * 0.3):
			volcanoes.append(at_)
	if error != "":
		return
	var cl := _begin()
	for k in ceili(w.high / 8.0):
		_go(cl, MAKE, k)
	rd.compute_list_end()


func _code() -> String:
	return STUFF


func _buffers(w: RefCounted, bytes: PackedByteArray) -> Array:
	var cols: int = w.n * w.n
	_make("blocks", bytes.size() * 3)
	_make("changed", w.cubes.size() * 4)
	air = stuff.air.duplicate()
	air.resize(160)
	warmth = stuff.t
	var now := _air_says()
	for k in 5:
		air[59 + k] = now[k]
	air[93] = now[5]
	air[94] = now[6]
	air[95] = now[7]
	_buf.air = rd.storage_buffer_create(640, air.to_byte_array())
	_make("ground", cols * 56)
	_make("plants", cols * SLOT * 4)
	_make("shape", cols * 16)
	_make("edits", EDITS * 64)
	var b: PackedByteArray = stuff.book()
	_flow_at = b.size()
	_flows.resize(COUNTED)
	_flows.fill(1000)
	b.append_array(_flows.to_byte_array())
	_buf.book = rd.storage_buffer_create(b.size(), b)
	_buf.seen = rd.storage_buffer_create(bytes.size(), bytes)
	_make("top", cols * 56)                        # (peek: 24, then whole: 32)
	_make("sums", PARTS * Stuff.ALL * 4)
	_make("salt", bytes.size())
	_make("owed", cols * 4)
	_make("roots", cols / 16 * 64)
	_make("vapour", cols / 16 * 16)
	_make("mist", cols * int(w.high) * 8)          # per tile of air: thousandths of a unit of water in it; twice (now, and the next)
	_make("foot", cols * 16)
	_make("puffs", cols / 16 * ceili(w.high / 16.0) * 4)
	_make("under", cols * 4 + cols / 16 * 12)
	warm = _first_warm(w.n / AIR_CELL, stuff.frozen)
	_buf.warm = rd.storage_buffer_create(warm.size() * 4, warm.to_byte_array())
	return ["blocks", "changed", "air", "ground", "plants", "shape", "edits", "drawn", "book", "seen", "top", "sums", "owed", "salt", "roots", "vapour", "under", "warm", "mist", "foot", "puffs"]


## How fast each step of the cycles goes: a world's rules (FLOWS).
func flow(rules: Dictionary) -> void:
	var now := _flows.duplicate()
	for k in FLOWS:
		now[k] = roundi(clampf(float(rules.get(FLOWS[k], 1.0)), 0.0, 1000.0) * 1000.0)
	if now != _flows:
		_flows = now
		rd.buffer_update(_buf.book, _flow_at, _flows.size() * 4, _flows.to_byte_array())


## (After each step's rain: a volcano, each in turn.)
func _step_more(cl: int) -> void:
	for axis in 3:                                 # (x, z, up and down; one tile far, then two: gas goes faster than water)
		_go(cl, DRIFT, axis + 4 * _now, 1 + (tick & 1), [wind.x, wind.y, rises][axis])
		_now = 1 - _now
	_go(cl, CLOUD, _now)
	_go(cl, ADD_UP)
	var w := (wind / AIR_CELL).clampf(-0.45, 0.45)      # (its warmth: part of a place's air that goes to the next one)
	for k in 3:
		_go(cl, WIND, _now if k == 2 else roundi(w.x * 1e6), k, w.y)
	if stuff.ten:
		_go(cl, SLIDE, tick >> 1 & 1, tick & 1)
	var rest := maxi(roundi(1.0 / stuff.share), 1)   # (a small planet: as much of them per m2)
	if Stuff.VOLCANOES and stuff.ten and stuff.life and not volcanoes.is_empty() and tick % rest == 0:
		var v := volcanoes[tick / rest % volcanoes.size()]
		_go(cl, VOLCANO, v.x, v.y)


## The carbon gas in the air and the sun say how warm the planet is. (Of the air as last read.) How warm each place is: blow, in the shader.
func _climate() -> void:
	var now := _air_says()
	rd.buffer_update(_buf.air, 59 * 4, 20, now.slice(0, 5).to_byte_array())
	rd.buffer_update(_buf.air, 93 * 4, 12, now.slice(5).to_byte_array())


## For the shader, in thousandths of K: how warm it is, less in the dark under leaves, less deep in the ground, less per unit that dries;
## where water melts (-1: what is frozen stays so) and boils; then thousandths of a unit of water a tile of air holds at USUAL; how much colder the air is at the top of the world.
func _air_says() -> PackedInt32Array:
	if not (stuff.ten and stuff.life):
		return PackedInt32Array([roundi(stuff.t * 1000.0), 0, 0, 0, -1, 2000000000, roundi(Stuff.AIR_HOLDS * 1000.0), roundi(high_cools * 1000.0)])
	warmth = stuff.warm(air[Stuff.CARBON])
	return PackedInt32Array([roundi(warmth * 1000.0), roundi(shade_cools * 1000.0), roundi(deep_cools * 1000.0), roundi(dry_cools * 1000.0),
			roundi(stuff.melts * 1000.0), roundi(stuff.boils * 1000.0), roundi(Stuff.AIR_HOLDS * 1000.0), roundi(high_cools * 1000.0)])


## How warm the places are before anything happened there: as bare ground.
func _first_warm(side: int, frozen: bool) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(side * side * WARM)
	for k in side * side:
		out[k * WARM] = roundi(warmth * 1000.0)
		out[k * WARM + 4] = int(frozen)
	return out


## The places' warmth, as read. Is all of it frozen, or boiling?
func take_warm(b: PackedByteArray) -> void:
	warm = b.to_int32_array()
	var cold := 0
	var hot := 0
	for k in range(0, warm.size(), WARM):
		cold += warm[k + 4]
		hot += int(warm[k] > stuff.boils * 1000.0)
	ice = cold == warm.size() / WARM
	boils = hot == warm.size() / WARM


## °C at this column.
func warm_at(x: int, z: int) -> float:
	return warm[(x / AIR_CELL + world.n / AIR_CELL * (z / AIR_CELL)) * WARM] * 0.001 - 273.15


## ...and in the ground, this many blocks down.
func deep_at(x: int, z: int, down: float) -> float:
	return lerpf(warmth - deep_cools - 273.15, warm_at(x, z), pow(2.0, -down / DEEP_HALF))


## The coldest and the warmest place, °C, and which part of the planet is frozen.
func range_() -> Vector3:
	var out := Vector3(INF, -INF, 0.0)
	for k in range(0, warm.size(), WARM):
		out.x = minf(out.x, warm[k] * 0.001 - 273.15)
		out.y = maxf(out.y, warm[k] * 0.001 - 273.15)
		out.z += warm[k + 4]
	out.z /= maxi(warm.size() / WARM, 1)
	return out


## The clouds as they are now (then: called with a byte per 4 x 4 x 4 tiles of air, x first, then z, then up: 0: no cloud; else how
## charged it is, 100: it starts to rain; + 128: it rains from there). Nothing if the last such question isn't back.
func ask_clouds(then: Callable) -> void:
	if _asked.has("puffs"):
		return
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipe)
	rd.compute_list_bind_uniform_set(cl, _set, 0)
	_go(cl, PUFFS, _now)
	rd.compute_list_end()
	ask("puffs", then)


## Does life stand still at this place of the air: frozen, or boiling?
func still(k: int) -> bool:
	return warm[k * WARM + 4] > 0 or warm[k * WARM] > stuff.boils * 1000.0


## (The columns' step is told how fast things rot at USUAL, and how much of it becomes humus.)
func _go(cl: int, op: int, a := 0, b := 0, part := 0.0) -> void:
	if op == COLUMNS:
		super(cl, op, a, roundi(humus * 1000.0), rot)
	else:
		super(cl, op, a, b, part)


func run(count: int, kill := false) -> void:
	if stuff.ten and stuff.life and count > 0:
		_climate()
	super(count, kill)


## The upper blocks of each column (EvoBlocks.laid) hold these units, before the first step.
func lay(units_: PackedByteArray) -> void:
	rd.buffer_update(_buf.top, 0, units_.size(), units_)
	var cl := _begin()
	_go(cl, COLUMNS, 1)                            # (every column: where its ground is)
	_go(cl, LAY)
	rd.compute_list_end()


## For a planet of hills, before its first step: its ground is moist.
func moisten() -> void:
	var cl := _begin()
	_go(cl, COLUMNS, 1)
	_go(cl, MOIST)
	rd.compute_list_end()


## What the ground's top block holds in each column (then: called with EvoLand's units, and the water of
## the block on it, 4 bytes per column, what water carries there: slots 20-23, a byte each, and the dead matter lying there: 4 bytes, all of it, then only its water). Nothing if the last such question isn't back.
func peek(then: Callable) -> void:
	if _asked.has("top"):
		return
	var cl := _begin()
	_go(cl, COLUMNS, 1)
	_go(cl, PEEK)
	rd.compute_list_end()
	_asked.top = true
	var part: int = world.n * world.n * 4
	rd.buffer_get_data_async(_buf.top, func(b: PackedByteArray):
		_asked.erase("top")
		if then.is_valid():
			then.call(b.slice(0, part * 3), b.slice(part * 3, part * 4), b.slice(part * 4, part * 5), b.slice(part * 5)), 0, part * 6)


## What each whole column holds, from the obsidian up to the water's surface (then: called with EvoLand.whole). Nothing if the
## last such question isn't back.
func whole(then: Callable) -> void:
	if _asked.has("whole"):
		return
	_asked.whole = true
	var cl := _begin()
	_go(cl, WHOLE)
	rd.compute_list_end()
	var part: int = world.n * world.n * 4
	rd.buffer_get_data_async(_buf.top, func(b: PackedByteArray):
		_asked.erase("whole")
		if then.is_valid():
			then.call(b), part * 6, part * 8)


## Units of everything there is now, per part of the planet (PARTS) and slot (then: called with them), all
## counted at the same moment. Nothing if the last such question isn't back.
func tally(then: Callable) -> void:
	if _asked.has("sums"):
		return
	var zero := PackedByteArray()
	zero.resize(PARTS * Stuff.ALL * 4)
	rd.buffer_update(_buf.sums, 0, zero.size(), zero)
	var cl := _begin()
	_go(cl, TALLY)
	rd.compute_list_end()
	ask("sums", func(b: PackedByteArray):
		if not then.is_valid():
			return
		var a := b.to_int32_array()
		var out: Array = []
		for k in PARTS:
			var u := PackedInt64Array()
			u.resize(Stuff.ALL)
			for s in Stuff.ALL:
				u[s] = a[k * Stuff.ALL + s]
			out.append(u)
		for s in [Stuff.STORE, Stuff.BODY]:           # (what lived is dead matter wherever it lies: in the ground and in water too)
			for k in 2:
				out[2][s] += out[k][s]
				out[k][s] = 0
		then.call(out))


## A new stroke of the brush: no part of a block is owed to any column, and nothing brought there.
func hand_start() -> void:
	rd.buffer_clear(_buf.owed, 0, world.n * world.n * 4)


## The ground's height (m) at a point, right now. (Waits for the card.)
func height_now(at_: Vector3) -> float:
	var c: int = posmod(int(at_.x), world.n) + world.n * posmod(int(at_.z), world.n)
	var one := _begin()
	_go(one, COLUMNS, 1)
	rd.compute_list_end()
	return rd.buffer_get_data(_buf.ground, (c * 14 + 12) * 4, 4).decode_s32(0) + 1.0


## Changes the planet by hand, now (also while it is paused). what: UP ... GAS; at: m; much: blocks (UP, DOWN), a part
## (SMOOTH, FLATTEN), how likely a column is (MIX) or units (ADD, TAKE per column in the whole stroke, GAS in all); slot: what is added; mask: the slots TAKE takes, as bits, or the
## units ADD puts in a block (0: as much as it can hold); level: the height FLATTEN wants, m, or how much less ADD and TAKE do at the edge (0: as much, 1: nothing).
func hand(what: int, at_: Vector3, radius: float, much: float, slot := 0, mask := 0, level := 0.0) -> void:
	var b := StreamPeerBuffer.new()
	for v in [what, slot, mask, maxi(int(radius / 6.0), 1)]:
		b.put_32(v)
	for v in [at_.x, at_.z, radius, much, level]:
		b.put_float(v)
	rd.buffer_update(_buf.edits, 0, b.data_array.size(), b.data_array)
	var cl := _begin()
	_go(cl, COLUMNS, 1)
	_go(cl, HAND)
	rd.compute_list_end()


## Life that isn't the planet's own (EvoPlanetLink) takes and gives back, per patch of 4 x 4 columns, 16 numbers:
## asks for carbon, water, nitrogen, rock; gives of the same; sugar, water let out, sugar made, do leaves work here (0/1:
## only there nitrogen is fixed); carbon of dead roots, how deep they went (tenths of a block). Returns for each what it got, 4 not
## used, which columns are under water (bits), sugar made, water let out, nitrogen fixed. fix: units of nitrogen per column that may come from the air,
## melt: units of rock roots may dissolve themselves.
## under: water the dead leave in the ground, per column, then what they let into the air, per patch, and what of them the roots there have already (to be counted), and how dark it is under the leaves there (thousandths; blow).
## (Waits for the card. Reads the air too.)
func trade_roots(ask_: PackedInt32Array, under: PackedInt32Array, fix: float, melt: float) -> PackedInt32Array:
	rd.buffer_update(_buf.roots, 0, ask_.size() * 4, ask_.to_byte_array())
	rd.buffer_update(_buf.under, 0, under.size() * 4, under.to_byte_array())
	var cl := _begin()
	_go(cl, COLUMNS, 1)
	_go(cl, TRADE, int(melt * 1000.0), 0, fix)
	rd.compute_list_end()
	var out := rd.buffer_get_data(_buf.roots).to_int32_array()
	air = rd.buffer_get_data(_buf.air).to_int32_array()
	vapour = rd.buffer_get_data(_buf.vapour).to_int32_array()
	take_warm(rd.buffer_get_data(_buf.warm))
	return out


# --- Moments --------------------------------------------------------------------------------

## All of the planet as it is now, to go on from later. (Waits for the card: about 0.1 s.)
func keep() -> Dictionary:
	var d := {"humus": true, "full": world.FULL, "steps": steps, "tick": tick, "life": life, "ice": ice, "volcanoes": volcanoes.duplicate()}
	for k in KEPT:
		d[k] = read(k)
	var half: int = world.n * world.n * world.high * 4
	d.mist = rd.buffer_get_data(_buf.mist, half * _now, half)
	return d


## Goes on from keep().
func restore(d: Dictionary) -> void:
	rd.buffer_clear(_buf.vapour, 0, world.n * world.n)
	rd.buffer_clear(_buf.foot, 0, world.n * world.n * 16)
	_now = 0
	if d.has("mist"):
		rd.buffer_update(_buf.mist, 0, d.mist.size(), d.mist)
	else:                                          # (from before the air had tiles: its water is spread evenly)
		rd.buffer_clear(_buf.mist, 0, world.n * world.n * world.high * 8)
	for k in KEPT:
		if d.has(k):
			rd.buffer_update(_buf[k], 0, d[k].size(), d[k])
	steps = d.steps
	tick = d.tick
	life = d.life
	ice = d.ice
	volcanoes.assign(d.volcanoes)
	air = d.air.to_int32_array()
	_climate()
	if not d.has("warm"):                          # (from before each place had its own)
		rd.buffer_update(_buf.warm, 0, warm.size() * 4, _first_warm(world.n / AIR_CELL, ice).to_byte_array())
	take_warm(rd.buffer_get_data(_buf.warm))
	var none := PackedByteArray()                  # (what came by hand before: counted from now on)
	none.resize(128)
	rd.buffer_update(_buf.air, GIVEN * 4, 128, none)
	var cl := _begin()
	if stuff.ten and Stuff.plain() and not d.has("humus"):   # (from before there was humus, or with nitrogen)
		_go(cl, TIDY)
	if int(d.get("full", 200)) > world.FULL:       # (from when a block held 200 units)
		_go(cl, HALVE)
	_go(cl, CLEAR)
	_go(cl, SETTLE, 1)
	rd.compute_list_end()


func heat_() -> float:
	return heat


func sow(part: float) -> void:
	if stuff.life:
		super(part)


func ask_cube(i: int, then: Callable) -> void:
	rd.buffer_get_data_async(_buf.seen, func(d: PackedByteArray):
		if then.is_valid():
			then.call(d.to_int32_array()), i * 16384, 16384)


## What is in a block (then: called with its 12 amounts). Nothing if the last such question isn't back.
func ask_block(p: Vector3i, then: Callable) -> void:
	if _asked.has("one"):
		return
	_asked.one = true
	var i := _index(p)
	rd.buffer_get_data_async(_buf.blocks, func(d: PackedByteArray):
		_asked.erase("one")
		if then.is_valid():
			then.call(PackedInt32Array(Array(d))), i * 12, 12)


## Block p and what is around it (then: called with {block: its 12 amounts, salt: the 4 its water carries; on, on_salt: the
## same of the block over it; dead: the 12 amounts lying on the ground there; ground: the ground's top block;
## water: units in this whole column, [open, in the ground's top block, the most that block holds, in the ground below]}).
## Nothing if the last such question isn't back.
func ask_tile(p: Vector3i, then: Callable) -> void:
	if _asked.has("tile"):
		return
	_asked.tile = true
	var got := {}
	var parts := [["block", "blocks", _index(p) * 12, 12], ["salt", "salt", _index(p) * 4, 4], ["dead", "ground", (p.x + world.n * p.z) * 56, 56]]
	if p.y + 1 < world.high:
		var up := _index(p + Vector3i(0, 1, 0))
		parts.append_array([["on", "blocks", up * 12, 12], ["on_salt", "salt", up * 4, 4]])
	for y in range(0, world.high, 16):               # (the whole column: a part of each cube)
		parts.append([y, "blocks", _index(Vector3i(p.x, y, p.z)) * 12, 15 * 3072 + 12])
	for x in parts:
		rd.buffer_get_data_async(_buf[x[1]], func(d: PackedByteArray):
			got[x[0]] = d if x[0] is int else PackedInt32Array(Array(d)) if x[1] != "ground" else d.to_int32_array()
			if got.size() < parts.size():
				return
			_asked.erase("tile")
			got.ground = got.dead[12]
			got.dead = got.dead.slice(0, 12)
			got.water = _column(got)
			if then.is_valid():
				then.call(got), x[2], x[3])


## The water of a column, from the parts ask_tile read.
func _column(got: Dictionary) -> Array:
	var out := [0, 0, 0, 0]
	var under := false                             # (from the top down: the ground is reached)
	for y in range(world.high - 1, -1, -1):
		var d: PackedByteArray = got[y & ~15]
		var o := (y & 15) * 3072
		var all := 0
		for s in 12:
			all += d[o + s]
		var w := d[o + 1]
		if all - w < 30:
			out[3 if under else 0] += w
		elif under:
			out[3] += w
		else:
			under = true
			out[1] = w
			out[2] = maxi(world.FULL - all + w, 0)
	return out


func _index(p: Vector3i) -> int:
	var c: int = (p.x >> 4) + world.cubes_n * ((p.z >> 4) + world.cubes_n * (p.y >> 4))
	return c * 4096 + (p.x & 15) + 16 * ((p.z & 15) + 16 * (p.y & 15))


## The gas one breathes, 1: a healthy planet. (Nothing to breathe with: always 1.)
func oxygen() -> float:
	return 1.0 if stuff.breath < 0 else float(air[stuff.breath]) / stuff.share / (OXY_EARTH if stuff.ten else OXY_FULL)


## Units of everything there is, per slot, without the bag. (Slow: for the tests.)
func units() -> PackedInt64Array:
	var out := PackedInt64Array()
	out.resize(Stuff.ALL)
	for v in read("salt").to_int32_array():
		if v != 0:
			for k in 4:
				out[Stuff.LOST + k] += v >> (8 * k) & 255
	var b := read("blocks").to_int32_array()
	for k in 3:
		for i in range(k, b.size(), 3):
			var v := b[i]
			if v != 0:
				out[k * 4] += v & 255
				out[k * 4 + 1] += v >> 8 & 255
				out[k * 4 + 2] += v >> 16 & 255
				out[k * 4 + 3] += v >> 24 & 255
	var a := read("air").to_int32_array()
	var g := read("ground").to_int32_array()
	var p := read("plants").to_int32_array()
	for s in Stuff.SLOTS:
		out[s] += a[s]
	for c in g.size() / 14:
		for s in Stuff.AIRY:
			out[s] += g[c * 14 + s]
		if p[c * SLOT] != 0:
			for s in 4:
				out[s] += p[c * SLOT + 4 + s]
			if stuff.ten:
				out[Stuff.PHOSPHATE] += p[c * SLOT + 18]
	return out


## Atoms of each element, everywhere.
func totals() -> PackedInt64Array:
	return stuff.atoms(units())


const STUFF := """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(push_constant, std430) uniform P { int op, n, high, cn, tick, a, b, strong; float size, part, frozen, f3; } p;
layout(set = 0, binding = 0, std430) coherent buffer B0 { uint blk[]; };     // three per block: slots 0-3, 4-7, 8-11
layout(set = 0, binding = 1, std430) buffer B1 { int changed[]; };
#define SHARE (float(p.n * p.n) / 65536.0)                 // of the ground of a 256 x 256 planet: as much of the air
layout(set = 0, binding = 2, std430) coherent buffer B2 { int air[]; };      // 20 slots, 15 numbers; 59-63, 93-95 the climate (_air_says); 64-87 given by hand; 88-90 sums of blow; from COUNT: how often things happened
layout(set = 0, binding = 3, std430) coherent buffer B3 { int ground[]; };   // per column: dead matter x 12, ground block, water on it
layout(set = 0, binding = 4, std430) coherent buffer B4 { int pl[]; };
layout(set = 0, binding = 5, std430) buffer B5 { vec4 shape[]; };            // top (m), crown radius (m), shade, foot (m)
layout(set = 0, binding = 6, std430) buffer B6 { int ed[]; };
layout(set = 0, binding = 7, std430) buffer B7 { float mm[]; };
layout(set = 0, binding = 8, std430) readonly buffer B8 { int book[]; };     // EvoPlanetChemistry.book: reactions x slots, then as ENERGY ... WEARS say
layout(set = 0, binding = 9, std430) buffer B9 { uint seen[]; };             // what is drawn, as EvoBlocks's blocks
layout(set = 0, binding = 10, std430) buffer B10 { uint tops[]; };            // per column, for reading: its top block (slots 0-3 of all, 4-7, 8-11), then the water on it
layout(set = 0, binding = 11, std430) coherent buffer B11 { int sums[]; };     // units, x 24 slots: open water, ground, dead matter, plants, air, given by hand
layout(set = 0, binding = 12, std430) buffer B12 { float owed[]; };          // by hand: parts of a block not done yet, or units brought or taken in this stroke, per column
layout(set = 0, binding = 14, std430) buffer B14 { int roots_[]; };          // per patch of 4 x 4 columns: trade_roots
layout(set = 0, binding = 16, std430) buffer B16 { int under_[]; };           // trade_roots: water of the dead, per column for the ground, then per patch for the air
layout(set = 0, binding = 17, std430) coherent buffer B17 { int warm[]; };     // per place of the air, 8 numbers: EvoPlanetRulesGpu.warm
layout(set = 0, binding = 15, std430) coherent buffer B15 { int sky[]; };      // per place of 4 x 4 columns: EvoPlanetRulesGpu.vapour. All of it together: air[1]
layout(set = 0, binding = 18, std430) coherent buffer B18 { int mist[]; };     // the air, tile by tile: thousandths of a unit of water, twice (EvoPlanetRulesGpu._now)
layout(set = 0, binding = 19, std430) coherent buffer B19 { int foot[]; };     // per column, thousandths of a unit: what goes up from it, what falls on it, what rained in this step, how much its lowest tile of air holds
layout(set = 0, binding = 20, std430) buffer B20 { uint puffs[]; };            // the clouds, for reading: a byte per 4 x 4 x 4 tiles
layout(set = 0, binding = 13, std430) coherent buffer B13 { uint salt[]; };    // per block: what its water has dissolved (slots 20-23), a byte each. It takes no room

const int FULL = 100;
const int S = 24;                             // a plant: 0 state (0 none, 1 lives, 2 new, 3 gone), 1 ground block, 2 age,
                                              // 4 store, sea, body, shell, 8 energy at hand, 9 mix x 4, 13 adult (units), 14 slender, 15 roots (m), 16 seed (units), 17 kin colour, 18 phosphate, 19 fixes nitrogen?
const int G = 14, NB = 12, NS = 24;             // numbers per column, slots of blocks, all slots (12-19 gases, 20-23 dissolved)
const int NR = 19;                            // reactions. Then in the book: their energies, 4 hardnesses, SAYS (shells?, what they are made from, light's gas, phosphate's slot, ten cycles?, obsidian?, one rock?)...
const int ENERGY = NR * NS, HARD = ENERGY + NR, SAYS = HARD + 4, KINDS_ = SAYS + 8, LOOKS = KINDS_ + 72, WEARS = LOOKS + 6, FLOW = WEARS + 12;
const int COUNT = 100, RAIN = 32, ROOTS = 33, DEATH = 34, WASH = 35, RISE = 36, SOAK = 37, FIZZ = 38, SAND = 39, LEACH = 40, HUMUS = 41, OLD = 42, ROTS = 43, DIES = 44, DRY_G = 45, DRY_W = 46, LEAF = 47, DRINK = 48, SOAK_IN = 49, SPRING = 50, DEAD_DRY = 51, DROP = 52, RAIN_G = 53;      // in air: how often each reaction, and these moves
const int LIGHT = 0, USE = 1, BUILD = 2, ROT = 3, HARDEN = 4, CRUMBLE = 5, WEATHER = 6, MELT = 7, FUME = 8, SMOKE = 9, SINK = 10, RUST = 11, FEED = 12, FREE = 13, FLASH = 14, DISSOLVE = 15, CRUST = 16, NITRIFY = 17, EAT = 18;
const int ACID = 9, AMMONIA = 10, H2S = 15, NITRATE = 22;
const float MAKING = 0.2;                     // store used up per unit of living matter made of sugar (plain)
const float FIXING = 0.85;                    // store used up per ammonia made from the air's nitrogen, besides what it is made with
const float KEEPING = 0.001;
const float SOIL_ROTS = 10.0;                  // how much faster things rot in the top block of the ground on an Earth (1: as in other worlds)
const float HUMUS_ROTS = 0.1;                  // humus rots this much as fast as fresh dead matter
const float SOAKED = 0.25;                     // where no air gets in, things rot this much as fast
const float DEEP_ROTS = 0.02;                  // the slowest: deep in the ground, x that of its top
const float SPREADS = 0.25;                    // part of a tile of air's water that goes to each side, per step and direction
const float DRIES = 0.5;                       // part of what the lowest tile of air still can take that dries up into it per step
const float CLOUDY = 0.8;                      // a tile of air this full is cloud
const float CHARGED = 8.0;                     // a cloud of this many full tiles, one over the other, starts to rain...
const float EMPTIED = 0.5;                     // ...its tiles until they are only this full...
const float USED_UP = 3.0;                     // ...and it stops when fewer (full) tiles than these are still a little fuller than that (ENDS)
const float ENDS = 0.6;
const float RAINS = 0.15;                      // part of a cloud's water that falls per step
const float ROT_K = 10.0;                      // K more: things rot twice as fast (as on Earth)
const float AIR_WARMS = 0.1;                   // part of the way to what the sun makes of it, per step
const float USUAL = 288.0;
const float WARM_MIX = 0.02;                   // part of a place's warmth that goes to each side without wind
const float DEEP_HALF = 2.0;                   // blocks down: half of what the sun, shade and water do is left
const int PER = 6;                            // living matter per phosphate in a plant
const ivec3 AROUND[6] = ivec3[](ivec3(1,0,0), ivec3(-1,0,0), ivec3(0,1,0), ivec3(0,-1,0), ivec3(0,0,1), ivec3(0,0,-1));

uint seed;
float rnd() {
	seed = seed * 747796405u + 2891336453u;
	uint w = ((seed >> ((seed >> 28) + 4u)) ^ seed) * 277803737u;
	return float((w >> 22) ^ w) / 4294967296.0;
}
void start(uint a, uint b) { seed = a * 1973u ^ (uint(p.tick) * 9277u + b * 26699u); rnd(); seed ^= a; rnd(); }
int some(float v) { return int(floor(v + rnd())); }          // a whole number, v on average

struct U { ivec4 a, b, c; };                   // a: store, sea, living matter, shell; b: rock, ore, two more; c: four more

ivec4 un(uint b) { return ivec4(b & 255u, b >> 8 & 255u, b >> 16 & 255u, b >> 24); }
uint pk(ivec4 u) { return uint(u.x) | uint(u.y) << 8 | uint(u.z) << 16 | uint(u.w) << 24; }
float speed(int k) { return float(book[FLOW + k]) * 0.001; }     // how fast move k goes, x its usual speed (EvoPlanetRulesGpu.flow)
int times(int n, int k) { return book[FLOW + k] == 1000 ? n : some(float(n) * speed(k)); }
void moved(int k, int n) { if (n != 0) atomicAdd(air[COUNT + k], n); }
int sum(ivec4 u) { return u.x + u.y + u.z + u.w; }
// How warm it is, per place of 4 x 4 columns. ice_, temp_: of the place at work (here); of ice_ also: of the block last read or written
bool ice_ = false;
float temp_ = 288.0;
int spot(ivec2 c) { return (c.x / 4 + p.n / 4 * (c.y / 4)) * 8; }
bool iced(ivec2 c) { return warm[spot(c) + 4] > 0; }
bool iced(int i) { int q = i >> 12; return iced(ivec2(q % p.cn * 16 + (i & 15), q / p.cn % p.cn * 16 + (i >> 4 & 15))); }
void here(ivec2 c) { c &= p.n - 1; ice_ = iced(c); temp_ = float(warm[spot(c)]) * 0.001; }
bool boils_() { return temp_ * 1000.0 > float(air[93]); }
float holds_gas() { return clamp(exp2((USUAL - temp_) / 20.0), 0.2, 4.0); }              // (cold water holds more)
float rots_warm() { return book[SAYS + 4] == 1 ? clamp(exp2((temp_ - USUAL) / ROT_K), 0.1, 4.0) : 1.0; }
float lives_() { if (air[63] < 0) return 1.0; float lo = float(air[63]) * 0.001, hi = min(lo + 50.0, float(air[93]) * 0.001); return clamp(min((temp_ - lo) / 12.0, (hi - temp_) / 10.0), 0.0, 1.0); }

U get(int i) { ice_ = iced(i); return U(un(blk[i * 3]), un(blk[i * 3 + 1]), un(blk[i * 3 + 2])); }
int bytes(uint v) { v = (v & 0xFF00FFu) + (v >> 8 & 0xFF00FFu); return int((v & 0xFFFFu) + (v >> 16)); }
int rawdry(int i) { return bytes(blk[i * 3] & 0xFFFF00FFu) + bytes(blk[i * 3 + 1]) + bytes(blk[i * 3 + 2]); }
int all(U u) { return sum(u.a) + sum(u.b) + sum(u.c); }
int dry(U u) { return all(u) - u.a.y; }
bool solid(U u) { return dry(u) >= 30 || (ice_ && all(u) >= 30); }
int cap(U u) { return FULL - dry(u); }                         // the most water it can hold
int hold(U u) { return int(float(cap(u)) * (u.a.x + (book[SAYS + 7] == 1 ? 3 * u.a.z : 0) > 5 ? 0.6 : 0.25)); }   // and against its weight: more with old plants in it, humus best
bool one_rock() { return book[SAYS + 6] > 0; }                    // (all rock is of one kind for now: EvoPlanetChemistry.ASLEEP)
bool rock_stays() { return book[SAYS + 6] == 2; }                  // water leaves the rock where it is (EvoPlanetChemistry.ROCK_CYCLE)
bool plain() { return book[SAYS + 7] == 1; }                      // living matter is sugar: no nitrogen for now (EvoPlanetChemistry.plain)
// How well things rot in this ground, 0-1: best where it is damp (two fifths to two thirds full of water), little where it is dry or soaked
float damp(U u) {
	float f = float(u.a.y) / float(max(cap(u), 5));
	return (0.15 + 0.85 * min(f / 0.4, 1.0)) * mix(1.0, SOAKED, smoothstep(0.65, 0.95, f));
}
bool glass(U u) { return book[SAYS + 5] == 1 && u.c.w > 50; }     // obsidian: nothing happens to it
int cube(ivec3 c) { return (c.x >> 4) + p.cn * ((c.z >> 4) + p.cn * (c.y >> 4)); }
int at(ivec3 c) { return cube(c) * 4096 + (c.x & 15) + 16 * ((c.z & 15) + 16 * (c.y & 15)); }
// What of it can be seen: a cube is drawn again when this changes. (The rock: its colour goes from sand to stone between 80 and 92 units)
int look(U u) { return solid(u) ? 1000 * clamp((u.a.w + sum(u.b) + sum(u.c) - 78) / 3, 0, 5) + 100 + u.a.y / 12 + 10 * ((u.a.x + (book[SAYS + 7] == 1 ? u.a.z : 0)) / 16) + 100 * (u.a.w / 16) : (u.a.y < 6 ? 0 : 1 + u.a.y / 10); }
// As EvoBlocks has it: store, sea, living matter (+ 64: much shell, + 128: ore), all the rest. Ice: 250 x 4
uint see(U u) {
	if (glass(u)) return pk(ivec4(0, u.a.y, 0, 255));
	int w = u.a.w + sum(u.b) + sum(u.c);
	if (dry(u) < 30 && solid(u)) return 0xFAFAFAFAu;
	int z = min(u.a.z, 63);
	if (dry(u) >= 30) z += (u.a.w * 4 > w ? 64 : 0) + ((u.b.y + (book[SAYS + 4] == 1 ? u.b.w : 0)) * 5 > w * 2 ? 128 : 0);
	return pk(ivec4(u.a.x, u.a.y, z, w));
}
void write(int i, U u) { ice_ = iced(i); blk[i * 3] = pk(u.a); blk[i * 3 + 1] = pk(u.b); blk[i * 3 + 2] = pk(u.c); seen[i] = see(u); }
void put(ivec3 c, int i, U was, U now) {
	write(i, now);
	if (look(was) != look(now)) changed[cube(c)] = p.tick;
}
bool same(U x, U y) { return x.a == y.a && x.b == y.b && x.c == y.c; }

// Moves t water from A to B, with its part of what is in it.
void carry(inout U A, inout U B, int t) {
	float f = float(t) / float(max(A.a.y, 1));
	A.a.y -= t; B.a.y += t;
	if (dry(A) == 0) return;
	for (int k = 0; k < 4; k++) {
		if (k != 1 && A.a[k] > 0) { int q = min(min(A.a[k], some(float(A.a[k]) * f)), FULL - all(B)); A.a[k] -= q; B.a[k] += q; }
		if (A.b[k] > 0) { int q = min(min(A.b[k], some(float(A.b[k]) * f)), FULL - all(B)); A.b[k] -= q; B.b[k] += q; }
		if (A.c[k] > 0) { int q = min(min(A.c[k], some(float(A.c[k]) * f)), FULL - all(B)); A.c[k] -= q; B.c[k] += q; }
	}
}

int part(U u, int s) { return s < 4 ? u.a[s] : (s < 8 ? u.b[s - 4] : u.c[s - 8]); }
void more(inout U u, int s, int v) { if (s < 4) u.a[s] += v; else if (s < 8) u.b[s - 4] += v; else u.c[s - 8] += v; }
bool melts_away(int s) { return s == 1 || (s == 2 && !plain()) || (book[SAYS + 5] == 1 && s == 11) || (book[SAYS + 4] == 1 && s == ACID); }     // (carried by water, never settles; or obsidian: never leaves)
// Two waters as strong: nothing to spread. (Looked at in a quarter of the places at each step: much faster)
bool even(uint a, uint b) { return a == b || ((gl_WorkGroupID.x + gl_WorkGroupID.y + uint(p.tick)) & 3u) != 0u || all(lessThan(abs(un(a) - un(b)), ivec4(2))); }
// The dissolved part of `t` of the w units of water in A goes along to B.
void wash(inout ivec4 a, inout ivec4 b, int t, int w) {
	if (t <= 0 || a == ivec4(0)) return;
	float f = min(float(t) / float(max(w, 1)), 1.0);
	for (int k = 0; k < 4; k++) if (a[k] > 0) { int q = min(min(a[k], some(float(a[k]) * f)), 255 - b[k]); a[k] -= q; b[k] += q; }
}
// It spreads between two waters that touch, until both are as strong.
void spread(inout ivec4 a, inout ivec4 b, int wa, int wb, float fast) {
	if (wa < 4 || wb < 4) return;
	for (int k = 0; k < 4; k++) {
		int all_ = a[k] + b[k];
		if (all_ == 0) continue;
		float off = float(all_) * float(wb) / float(wa + wb) - float(b[k]);
		if (abs(off) < 1.0) continue;
		int q = clamp(some(abs(off) * fast) * int(sign(off)), max(-b[k], a[k] - 255), min(a[k], 255 - b[k]));
		a[k] -= q; b[k] += q;
	}
}
// One unit of what is solid in it, by chance; -1: none. from: the first slot that counts
int grain(U u, int from) {
	int t = 0;
	for (int s = from; s < NB; s++) if (!melts_away(s)) t += part(u, s);
	int q = int(rnd() * float(t));
	for (int s = from; s < NB; s++) if (!melts_away(s)) { q -= part(u, s); if (q < 0) return s; }
	return -1;
}

// How fast rock wears, 1: common rock. The harder, the slower: quartz and iron ore last, limestone doesn't
float ease(U u) {
	if (one_rock()) return 1.0;
	float h = 0.0;
	for (int s = 0; s < NB; s++) if (s != 1) h += float(part(u, s)) * intBitsToFloat(book[WEARS + s]);
	return clamp(exp2(5.6 - h / float(max(dry(u), 1))), 0.1, 8.0);
}

void upright() {
	if (iced(ivec2(gl_GlobalInvocationID.xy))) return;
	ivec3 lo = ivec3(gl_GlobalInvocationID.x, gl_GlobalInvocationID.z * 2 + p.a, gl_GlobalInvocationID.y);
	ivec3 hi = lo + ivec3(0, 1, 0);
	if (hi.y >= p.high) return;
	int ia = at(hi), ib = at(lo);
	if ((blk[ia * 3] | blk[ia * 3 + 1] | blk[ia * 3 + 2]) == 0u) return;     // (most blocks are air or deep rock: out at once)
	if (rawdry(ia) >= 95 && rawdry(ib) >= 95) return;
	if (blk[ia * 3] == 0x6400u && blk[ib * 3] == 0x6400u && even(salt[ia], salt[ib])) return;     // (full of clear water, both: the deep sea)
	U A = get(ia), B = get(ib);
	bool again = p.part > 0.5;                            // (the second round of a step: open water only, and nothing that goes by chance)
	if (again && rawdry(ia) >= 30) return;
	start(uint(ia), again ? 65u : 1u);
	U A0 = A, B0 = B;
	bool sa = solid(A), sb = solid(B);
	int room = FULL - all(B);
	uint salt_a = salt[ia], salt_b = salt[ib];
	ivec4 WA = un(salt_a), WB = un(salt_b);
	if (!sa) {
		if (A.a.y == 0) {                                 // dry dust falls
			for (int k = 0; k < 4; k++) {
				int q = min(A.a[k], FULL - all(B)); A.a[k] -= q; B.a[k] += q;
				q = min(A.b[k], FULL - all(B)); A.b[k] -= q; B.b[k] += q;
				q = min(A.c[k], FULL - all(B)); A.c[k] -= q; B.c[k] += q;
			}
			wash(WA, WB, 1, 1);                          // (and what the water left when it dried)
		} else {
			int w = A.a.y;
			carry(A, B, min(A.a.y, sb ? min(room, times(3, SOAK_IN)) : room));
			if (sb) moved(SOAK_IN, w - A.a.y);
			wash(WA, WB, w - A.a.y, w);
			if (!again && sb && !plain() && A.a.y > 10 && B.a.z > 0 && rnd() < 0.0002 * float(B.a.z) && all(A) < FULL) { B.a.z--; A.a.z++; }
			if (!again && book[SAYS + 4] == 1 && sb && A.c.y > 0 && all(B) < FULL && rnd() < 0.03) { A.c.y--; B.c.y++; }     // acid goes into the mud
			if (!again && book[SAYS + 4] == 1) {               // mud: thin running water takes some, still water lets it sink
				bool thin = A.a.y < 60 && dry(A) * 3 < A.a.y;
				if (sb && thin && A.a.y > 4 && all(A) < FULL && rnd() < (dry(B) >= 95 ? 0.003 * min(ease(B), 4.0) : 0.012)) {
					int k = grain(B, 0);
					if (k == 4 && rock_stays()) k = -1;
					if (k >= 0) { more(B, k, -1); more(A, k, 1); atomicAdd(air[COUNT + WASH], 1); }
				} else if (!thin || A.a.y <= 4) for (int t = 0; t < 3 && dry(A) > 0; t++) {
					int k = grain(A, 0);
					if (k < 0 || dry(B) >= 92) break;
					if (all(B) < FULL) { more(A, k, -1); more(B, k, 1); }
					else if (B.a.y > 0) { more(A, k, -1); more(B, k, 1); B.a.y--; A.a.y++; }      // (it takes the place of water)
				}
			}
		}
	} else if (sb) {
		int t = A.a.y > hold(A) ? min(min(A.a.y - hold(A), room), 2) : 0;
		if (t > 0) {
			wash(WA, WB, t, A.a.y);
			A.a.y -= t; B.a.y += t;
			if (A.a.z > 0 && all(B) < FULL && rnd() < 0.0005 * float(A.a.z)) { A.a.z--; B.a.z++; }
		} else if (B.a.y > A.a.y + 3 && all(A) < FULL && rnd() < 0.03) { wash(WB, WA, 1, B.a.y); B.a.y--; A.a.y++; }
		if (dry(B) >= 95 && A.a.y > 2 && all(A) < FULL && rnd() < 1.6e-5 && rnd() < ease(B) / 8.0) {     // rock wears
			int k = grain(B, 3);
			if (k == 4 && rock_stays()) k = -1;
			if (k >= 0) { more(B, k, -1); more(A, k, 1); }
		}
	} else if (A.a.y > hold(A) && room > 0) {
		int t = min(min(times(1, SPRING), room), A.a.y - hold(A));
		wash(WA, WB, t, A.a.y); A.a.y -= t; B.a.y += t; moved(SPRING, t);
	}
	if (WA != WB) spread(WA, WB, A.a.y, B.a.y, !sa && !sb ? 0.5 : 0.05);
	if (!same(A, A0)) put(hi, ia, A0, A);
	if (!same(B, B0)) put(lo, ib, B0, B);
	if (pk(WA) != salt_a) salt[ia] = pk(WA);
	if (pk(WB) != salt_b) salt[ib] = pk(WB);
}

void side() {
	ivec3 c = ivec3(gl_GlobalInvocationID.x * 2 + p.b, gl_GlobalInvocationID.z, gl_GlobalInvocationID.y);
	ivec3 d = c + ivec3(1, 0, 0);
	if (p.a == 1) { c = c.zyx; d = d.zyx; }
	d.x &= p.n - 1; d.z &= p.n - 1;
	if (iced(c.xz) || iced(d.xz)) return;
	int ia = at(c), ib = at(d);
	if (rawdry(ia) >= 95 && rawdry(ib) >= 95) return;
	if (blk[ia * 3] == blk[ib * 3] && blk[ia * 3 + 1] == blk[ib * 3 + 1] && blk[ia * 3 + 2] == blk[ib * 3 + 2]
			&& (blk[ia * 3] == 0u || even(salt[ia], salt[ib]))) return;
	bool again = p.part > 0.5;
	if (again && (rawdry(ia) >= 30 || rawdry(ib) >= 30)) return;
	U A = get(ia), B = get(ib);
	U A0 = A, B0 = B;
	bool sa = solid(A), sb = solid(B);
	start(uint(ia), (again ? 66u : 2u) + uint(p.a));
	uint salt_a = salt[ia], salt_b = salt[ib];
	ivec4 WA = un(salt_a), WB = un(salt_b);
	int wa = A.a.y, wb = B.a.y;
	if (!sa && !sb) {
		int t = (A.a.y - B.a.y) / 2;
		if (t > 0) carry(A, B, min(t, FULL - all(B)));
		else if (t < 0) carry(B, A, min(-t, FULL - all(A)));
	} else if (sa && sb) {
		if (abs(A.a.y - B.a.y) > 5 && rnd() < 0.2) {
			if (A.a.y > B.a.y && all(B) < FULL) { A.a.y--; B.a.y++; }
			else if (B.a.y > A.a.y && all(A) < FULL) { B.a.y--; A.a.y++; }
		}
		if (book[SAYS + 4] == 1 && A.c.y + B.c.y > 0 && max(A.a.x, B.a.x) >= 9 && rnd() < 0.2) {     // what lives in mud rich in dead matter gathers the acid
			bool to_a = A.a.x > B.a.x;
			if (to_a ? (B.c.y > 0 && all(A) < FULL) : (A.c.y > 0 && all(B) < FULL)) { int v = to_a ? 1 : -1; A.c.y += v; B.c.y -= v; }
		}
	} else if (rnd() < 0.4) {
		if (sb) { U t = A; A = B; B = t; }                // A: the ground, B: open
		if (B.a.y > 0 && all(A) < FULL && A.a.y < cap(A) - 2) { int t = min(min(times(1, SOAK_IN), B.a.y), cap(A) - 2 - A.a.y); carry(B, A, t); moved(SOAK_IN, t); }
		else if (A.a.y >= cap(A) - 2 && A.a.y > max(B.a.y, 2) && all(B) < FULL) { int t = min(min(times(1, SPRING), FULL - all(B)), A.a.y - max(B.a.y, 2)); A.a.y -= t; B.a.y += t; moved(SPRING, t); }     // a spring
		if (sb) { U t = A; A = B; B = t; }
	}
	if (wa > A.a.y) wash(WA, WB, wa - A.a.y, wa);
	else if (wb > B.a.y) wash(WB, WA, wb - B.a.y, wb);
	if (WA != WB) spread(WA, WB, A.a.y, B.a.y, !sa && !sb ? 0.5 : 0.05);
	if (!same(A, A0)) put(c, ia, A0, A);
	if (!same(B, B0)) put(d, ib, B0, B);
	if (pk(WA) != salt_a) salt[ia] = pk(WA);
	if (pk(WB) != salt_b) salt[ib] = pk(WB);
}

int from_air(int e, int t) {
	if (t <= 0) return 0;
	int had = atomicAdd(air[e], -t);
	if (had >= t) return t;
	atomicAdd(air[e], t);
	return 0;
}

int above(ivec2 c) { return (c.x / 4 + p.n / 4 * (c.y / 4)) * 4; }     // its place of the air
// t units of water go up from this column.
void steam(ivec2 c, int t) { if (t > 0) { atomicAdd(air[1], t); atomicAdd(warm[spot(c) + 1], t); atomicAdd(foot[(c.x + p.n * c.y) * 4], t * 1000); } }
// What fell on this column, in whole units: it comes down now.
int falls(ivec2 c) {
	int o = (c.x + p.n * c.y) * 4 + 1, t = foot[o] / 1000;
	if (t <= 0) return 0;
	t = from_air(1, t);
	foot[o] -= t * 1000;
	return t;
}

int tile(ivec3 c) { return c.x + p.n * (c.z + p.n * c.y); }
bool airy(ivec3 c) { return seen[at(c)] == 0u; }
// How much water a tile of air holds here at height 0, in thousandths: twice as much for each 10 K more
float holds(ivec2 c) {
	float t = float(warm[spot(c)]);
	return t > float(air[93]) ? 1e6 : float(air[94]) * clamp(exp2((t * 0.001 - USUAL) / 10.0), 0.02, 8.0);
}
// ...and y tiles up, x that: the higher, the colder
float thin(int y) { return exp2(-float(air[95]) * 1e-4 * float(y) / float(p.high)); }
// How much of w goes from tile i to one beside it. (Both tiles work it out, and find the same.)
int goes(int w, float part_, int i) {
	if (w < 8) return 0;
	uint h = (uint(i) * 747796405u) ^ (uint(p.tick) * 2891336453u + uint(p.a) * 26699u);
	h = ((h >> ((h >> 28) + 4u)) ^ h) * 277803737u;
	return int(float(w) * part_ + float(h >> 8) / 16777216.0);
}

// The air's water spreads as a gas does, and goes with the wind: along one line (p.a & 3: x, z, up), p.b tiles far. From one half of `mist` to the other.
void drift() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int axis = p.a & 3, half_ = p.n * p.n * p.high, from = (p.a >> 2) * half_, to = half_ - from, s = p.b;
	float on = clamp(SPREADS + max(p.part, 0.0) / float(s), 0.0, 0.6), back = clamp(SPREADS + max(-p.part, 0.0) / float(s), 0.0, 0.6);
	ivec3 d = axis == 0 ? ivec3(s, 0, 0) : (axis == 1 ? ivec3(0, 0, s) : ivec3(0, s, 0));
	bool under = false;                                      // (the tile below is no air)
	for (int y = 0; y < p.high; y++) {
		ivec3 q = ivec3(c.x, y, c.y);
		int i = tile(q), w = mist[from + i], r = w;
		bool open_ = airy(q);
		if (open_) for (int k = 0; k < 2; k++) {
			ivec3 o = k == 0 ? q + d : q - d;
			o.x &= p.n - 1; o.z &= p.n - 1;
			if (o.y < 0 || o.y >= p.high || !airy(o)) continue;
			int j = tile(o);
			r += goes(mist[from + j], k == 0 ? back : on, j) - goes(w, k == 0 ? on : back, i);
		}
		if (axis == 2) {                                     // what is no air any more gives its water to the tile over it
			if (!open_ && y < p.high - 1) r -= w;
			if (under) r += mist[from + i - p.n * p.n];
			under = !open_;
		}
		mist[to + i] = r;
	}
}

void shed(ivec3 c);

// Over each column: does it rain? Then water dries up into its lowest tile of air.
void cloud() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int col = c.x + p.n * c.y, o = col * 4, here_ = p.a * p.n * p.n * p.high;
	start(uint(col), 33u);
	int low = clamp(ground[col * G + NB] + 1, 1, p.high);
	while (low < p.high && !airy(ivec3(c.x, low, c.y))) low++;
	while (low > 1 && airy(ivec3(c.x, low - 1, c.y))) low--;
	float most = holds(c);
	// (Water of the air that is in no tile, put there by hand: shared by all. Or there is too much in the tiles)
	float share_ = float(air[90]) * 1000.0 / float(p.n * p.n);
	int more_ = some(abs(share_)), n = p.high - low, total = 0;
	float thick = 0.0, rest = 0.0;                           // (in full tiles)
	if (share_ < 0.0) { int t = min(more_, foot[o + 1]); foot[o + 1] -= t; more_ -= t; }
	else if (n == 0) { foot[o] += more_; more_ = 0; }
	for (int y = low; y < p.high; y++) {
		int i = here_ + tile(ivec3(c.x, y, c.y)), w = mist[i];
		if (more_ > 0) {
			int t = (more_ + p.high - y - 1) / (p.high - y);
			if (share_ < 0.0) { t = min(t, w); w -= t; } else w += t;
			more_ -= t;
			mist[i] = w;
		}
		float full = float(w) / (most * thin(y));
		if (full > CLOUDY) thick += full;
		if (full > ENDS) rest += full;
	}
	bool rains = !ice_ && most < 1e6 && speed(RAIN) > 0.0 && (foot[o + 2] > 0 ? rest > USED_UP : thick > CHARGED);
	int fell = 0;
	if (rains) for (int y = low; y < p.high; y++) {
		int i = here_ + tile(ivec3(c.x, y, c.y)), w = mist[i];
		if (float(w) <= EMPTIED * most * thin(y)) continue;
		int t = min(some(float(w) * RAINS * speed(RAIN)), w);
		mist[i] = w - t; fell += t;
	}
	foot[o + 1] += fell;
	foot[o + 2] = rains ? max(fell, 1) : 0;
	foot[o + 3] = int(100.0 * thick);
	if (n > 0) {
		int i = here_ + tile(ivec3(c.x, low, c.y)), w = mist[i], up = foot[o];
		if (up > 0) { int t = min(max(up / 16, 20), up); foot[o] -= t; w += t; }      // (what leaves let out, and the dead)
		float room = most * thin(low) - float(w);
		ivec3 q = ivec3(c.x, low - 1, c.y);
		int j = at(q);
		U T = get(j);
		if (room > 0.0 && T.a.y > 0 && !ice_) {
			bool soil = solid(T);
			// (from ground: the less water it holds, the slower)
			int e = min(some(min(room * DRIES, 2000.0) * (soil ? float(T.a.y) / float(max(cap(T), 1)) : 1.0) * speed(soil ? DRY_G : DRY_W)), int(room) + 1);
			int t = min((max(e - foot[o + 1], 0) + 999) / 1000, T.a.y);
			if (t > 0) {                                     // (whole units leave the ground: the rest of one waits here)
				U T0 = T;
				T.a.y -= t;
				put(q, j, T0, T);
				atomicAdd(air[1], t); atomicAdd(warm[spot(c) + 1], t); moved(soil ? DRY_G : DRY_W, t);
				foot[o + 1] += t * 1000;
				if (T.a.y == 0 && !soil && salt[j] != 0u) shed(q);
			}
			e = min(e, foot[o + 1]);
			foot[o + 1] -= e; w += e;
		}
		mist[i] = w;
	}
	for (int y = 0; y < p.high; y++) total += mist[here_ + tile(ivec3(c.x, y, c.y))];
	total += foot[o] + foot[o + 1];
	atomicAdd(air[88], total / 1000); atomicAdd(air[89], total % 1000);
}

// Is there more in the air (air[1]) than in its tiles? It goes there at the next step.
void add_up() {
	air[90] = air[1] - air[88] - air[89] / 1000;
	air[88] = 0; air[89] = 0;
}

// The clouds, for reading.
void puff() {
	ivec2 k = ivec2(gl_GlobalInvocationID.xy);
	int side = p.n / 4, here_ = p.a * p.n * p.n * p.high;
	if (k.x >= side || k.y >= side) return;
	float most = holds(k * 4);
	bool rains = sky[(k.x + side * k.y) * 4 + 3] > 0;
	for (int l = 0; l < p.high / 4; l++) {
		float w = 0.0;
		int n = 0;
		for (int q = 0; q < 64; q++) {
			ivec3 c = ivec3(k.x * 4 + (q & 3), l * 4 + (q >> 4), k.y * 4 + (q >> 2 & 3));
			if (airy(c)) { w += float(mist[here_ + tile(c)]); n++; }
		}
		float full = n == 0 ? 0.0 : w / (float(n) * most * thin(l * 4 + 2));
		uint v = full > CLOUDY ? uint(clamp(float(sky[(k.x + side * k.y) * 4 + 2]) / CHARGED, 1.0, 100.0)) | (rains ? 128u : 0u) : 0u;
		int i = k.x + side * (k.y + side * l), sh = (i & 3) * 8;
		atomicAnd(puffs[i >> 2], ~(255u << sh));
		atomicOr(puffs[i >> 2], v << sh);
	}
}

// How warm each place of 4 x 4 columns is, and what its air says to the rest. b 0: water going up; 1: the wind brings the warmth of where it comes from; 2: all else
void blow() {
	int side = p.n / 4;
	ivec2 k = ivec2(gl_GlobalInvocationID.xy);
	if (k.x >= side || k.y >= side) return;
	int me = k.x + side * k.y, o = me * 4, w_ = me * 8;
	if (p.b == 0) {
		int up_ = atomicExchange(warm[w_ + 1], 0) * 1000;                 // (what went up here, over the last 20 steps or so)
		warm[w_ + 5] += int(float(up_ - warm[w_ + 5]) * 0.05);
	} else if (p.b == 1) {
		vec2 w = vec2(float(p.a) * 1e-6, p.part);
		float t0 = float(warm[w_]), t1 = t0;
		for (int d = 0; d < 4; d++) {
			ivec2 to = d == 0 ? ivec2(1, 0) : (d == 1 ? ivec2(-1, 0) : (d == 2 ? ivec2(0, 1) : ivec2(0, -1)));
			ivec2 q = (k + to + side) % side;
			t1 += (float(warm[(q.x + side * q.y) * 8]) - t0) * (max(-dot(vec2(to), w), 0.0) + WARM_MIX);
		}
		warm[w_ + 3] = int(round(t1));
	} else {
		// As bare ground in the sun, less in the shade of leaves, less where water goes into the air
		float cools = float(air[60]) * 0.001 * float(under_[p.n * p.n + 2 * side * side + me]) + min(float(air[62]) * 0.001 * float(warm[w_ + 5]), 8000.0);
		float base = float(warm[w_ + 3]);
		base += (float(air[59]) - cools - base) * AIR_WARMS;
		warm[w_] = int(round(base));
		here(k * 4);
		bool cold = air[63] < 0 ? ice_ : warm[w_] < air[63] + (ice_ ? 1000 : 0);
		if (cold != ice_) {                                   // it froze here, or melted: it looks different
			warm[w_ + 4] = int(cold);
			for (int q = 0; q < 16; q++) for (int y = 0; y < p.high; y++) {
				ivec3 c = ivec3(k.x * 4 + (q & 3), y, k.y * 4 + (q >> 2));
				int i = at(c);
				uint v_ = see(get(i));
				if (v_ != seen[i]) { seen[i] = v_; changed[cube(c)] = p.tick; }
			}
		}
		int fell = 0, thick = 0, near = 0;
		float can = 0.0, most = holds(k * 4);
		for (int q = 0; q < 16; q++) {
			ivec2 c = k * 4 + ivec2(q & 3, q >> 2);
			int f = (c.x + p.n * c.y) * 4, low = clamp(ground[(c.x + p.n * c.y) * G + NB] + 1, 1, p.high - 1);
			while (low < p.high - 1 && !airy(ivec3(c.x, low, c.y))) low++;
			fell += foot[f + 2]; thick += foot[f + 3];
			near += mist[p.a * p.n * p.n * p.high + tile(ivec3(c.x, low, c.y))];
			can += most * thin(low);
		}
		sky[o] = near; sky[o + 1] = max(int(can), 1); sky[o + 2] = thick / 16; sky[o + 3] = fell > 0 ? max(fell / 4, 1) : 0;
	}
}

float energy(int k) { return intBitsToFloat(book[ENERGY + k]); }    // in stores, > 0: given

// Reaction k, n times or as often as V (the slots of blocks) and W (what is dissolved) allow; gases from and
// to the air. Whole reactions only: atoms are conserved. How many were done.
int react(int k, int n, inout int V[12], inout ivec4 W) {
	int o = k * NS;
	for (int s = 0; s < NB; s++) if (book[o + s] < 0) n = min(n, V[s] / -book[o + s]);
	for (int s = 0; s < 4; s++) {
		int v = book[o + 20 + s];
		if (v < 0) n = min(n, W[s] / -v);
		else if (v > 0) n = min(n, (255 - W[s]) / v);
	}
	if (n <= 0 || energy(k) == 0.0) return 0;
	for (int s = NB; s < 20; s++) if (book[o + s] < 0 && from_air(s, -book[o + s] * n) == 0) {
		for (int q = NB; q < s; q++) if (book[o + q] < 0) atomicAdd(air[q], -book[o + q] * n);
		return 0;                                             // (none of that gas left)
	}
	for (int s = 0; s < NB; s++) V[s] += book[o + s] * n;
	for (int s = 0; s < 4; s++) W[s] += book[o + 20 + s] * n;
	for (int s = NB; s < 20; s++) if (book[o + s] > 0) atomicAdd(air[s], book[o + s] * n);
	atomicAdd(air[COUNT + k], n);
	return n;
}
int react(int k, int n, inout int V[12]) { ivec4 W = ivec4(0); return react(k, n, V, W); }     // (none that makes something dissolved)
int count(int u[12]) { int v = 0; for (int e = 0; e < NB; e++) v += u[e]; return v; }
int grows(int k) { int v = 0; for (int s = 0; s < NB; s++) v += book[k * NS + s]; return v; }
void open_(U u, out int V[12]) { for (int s = 0; s < 4; s++) { V[s] = u.a[s]; V[s + 4] = u.b[s]; V[s + 8] = u.c[s]; } }
U close_(int V[12]) { return U(ivec4(V[0], V[1], V[2], V[3]), ivec4(V[4], V[5], V[6], V[7]), ivec4(V[8], V[9], V[10], V[11])); }

// Dead matter rots: the same reaction as the living's, counted apart.
int rots_(int n, inout int V[12]) {
	n = times(n, ROTS);
	int did = react(USE, n, V);
	if (did > 0) { atomicAdd(air[COUNT + USE], -did); atomicAdd(air[COUNT + ROTS], did); }
	return did;
}
// What rots in a block of the ground. A part of it becomes humus, and humus rots too, much slower.
void rot_in(inout int V[12], float fast) {
	float keep = float(p.b) * 0.001;
	int did = rots_(min(some(0.0006 * SOIL_ROTS * float(V[0]) * fast), V[0]), V);
	int h = min(some(float(did) * keep / max(1.0 - keep, 0.05) * speed(HUMUS)), V[0]);
	if (h > 0) { V[0] -= h; V[2] += h; atomicAdd(air[COUNT + HUMUS], h); }
	int n = min(some(0.0006 * SOIL_ROTS * HUMUS_ROTS * float(V[2]) * fast * speed(OLD)), V[2]);
	if (n <= 0) return;
	V[2] -= n; V[0] += n;                                  // (the same atoms as sugar)
	did = react(USE, n, V);
	V[2] += n - did; V[0] -= n - did;
	atomicAdd(air[COUNT + USE], -did); atomicAdd(air[COUNT + OLD], did);
}

// The block here is no more: what was dissolved in it goes to those below, or above.
void shed(ivec3 c) {
	ivec4 W = un(salt[at(c)]);
	salt[at(c)] = 0u;
	for (int k = 1; k < 2 * p.high && W != ivec4(0); k++) {
		int y = k <= c.y ? c.y - k : k;
		if (y < 0 || y >= p.high) continue;
		int j = at(ivec3(c.x, y, c.z));
		ivec4 J = un(salt[j]), v = min(W, 255 - J);
		salt[j] = pk(J + v); W -= v;
	}
}

// Room for reaction k in a block: if it needs some, water dries up from it.
bool fits(int k, inout int V[12]) {
	for (int t = 0; t < 8 && count(V) + grows(k) > FULL && V[1] > 0; t++) { V[1]--; steam(ivec2(gl_GlobalInvocationID.xy), 1); moved(DRY_G, 1); }
	return count(V) + grows(k) <= FULL;
}

// Water and air trade carbon gas until they are even: cold water holds more. In the ground, where things rot, much more.
// And water takes limestone, the more carbon gas it holds; what is too much settles again. Silica settles as sand.
void trade(inout int V[12], inout ivec4 W, bool ground_, bool open_to_air) {
	float w = float(V[1]) / float(FULL);
	if (open_to_air) {
		float full = min(8.0 * float(max(air[13], 0)) / (3e6 * SHARE) * holds_gas() * (ground_ ? 8.0 : 1.0), 250.0) * w;
		int v = some(abs(full - float(W.x)) * 0.2 * speed(full > float(W.x) ? SOAK : FIZZ));
		if (full > float(W.x)) { v = from_air(13, min(v, 255 - W.x)); W.x += v; atomicAdd(air[COUNT + SOAK], v); }
		else { v = min(v, W.x); W.x -= v; atomicAdd(air[13], v); atomicAdd(air[COUNT + FIZZ], v); }
	}
	if (V[1] == 0) return;
	float lime = 0.5 * w + 0.1 * float(W.x);                      // (what this water can keep)
	if (float(W.y) > lime + 0.5 && rnd() < 0.05 * (float(W.y) - lime) && fits(CRUST, V)) react(CRUST, 1, V, W);
	else if (V[3] > 0 && float(W.y) < lime * 0.6 && rnd() < 0.0005 * float(V[3])) react(DISSOLVE, 1, V, W);
	// With one rock only, water takes it as it is: little, more when there is carbon gas in it
	if (one_rock() && !rock_stays() && V[4] > 0 && float(W.w) < 3.0 * w && rnd() < 0.00001 * float(V[4]) * w * (1.0 + 0.1 * float(W.x))) {
		V[4]--; W.w++; atomicAdd(air[COUNT + LEACH], 1);
	}
	if (W.w > 0 && rnd() < 0.01 * (float(W.w) - (rock_stays() ? 0.0 : 3.0 * w)) && (count(V) < FULL || V[1] > 0)) {
		if (count(V) >= FULL) { V[1]--; atomicAdd(air[1], 1); }
		V[4]++; W.w--; atomicAdd(air[COUNT + SAND], 1);
	}
}

// Rain, rotting: a quarter of the columns at each step.
void columns() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int col = c.x + p.n * c.y;
	if (p.a == 0 && ((c.x + 2 * c.y + p.tick) & 3) != 0) return;
	start(uint(col), 5u);
	int y = p.high - 1;
	while (y > 0 && seen[at(ivec3(c.x, y, c.y))] == 0u) y--;
	int g = y;
	while (g > 0 && !solid(get(at(ivec3(c.x, g, c.y))))) g--;
	int o = col * G;
	ground[o + NB] = g;
	ground[o + NB + 1] = g < p.high - 1 ? get(at(ivec3(c.x, g + 1, c.y))).a.y : 0;
	if (p.a == 1 || iced(c)) return;
	float rotting = p.part * rots_warm();
	ivec3 q = ivec3(c.x, y, c.y);
	int i = at(q);
	U T = get(i), T0 = T;
	ivec4 WT = un(salt[i]);
	// What lived and lies in the ground, or in the sea, reacts slowly
	bool ten = book[SAYS + 4] == 1;
	if (T.a.x + T.a.z + T.a.w > 0 || ten) {
		int V[12];
		open_(T, V);
		float wet = clamp(float(T.a.y) / 20.0, 0.0, 1.0);
		int full = all(T);
		// In the ground of an Earth all of it rots, slowly where it is dry or soaked: else the air runs out of carbon
		bool soil = ten && solid(T);
		float rots = soil ? SOIL_ROTS * rotting * damp(T) : wet;
		if (soil && plain()) rot_in(V, rotting * damp(T));
		else if (rnd() < 0.0006 * float(soil ? T.a.x : T.a.x - 4) * rots && full + grows(USE) <= FULL) full += grows(USE) * rots_(1, V);
		if (rnd() < (solid(T) ? 0.0004 : 0.005) * float(T.a.z) * rots && full + grows(ROT) <= FULL) full += grows(ROT) * react(ROT, 1, V, WT);
		if (rnd() < 0.0003 * float(T.a.w) && full + grows(CRUMBLE) <= FULL) react(CRUMBLE, 1, V);
		if (ten) {
			if (!solid(T) && V[AMMONIA] > 0) react(NITRIFY, some(float(V[AMMONIA]) * 0.02), V, WT);     // (in open water; in the ground: below)
			if (rnd() < 0.0001 * float(V[6]) * wet) {              // (dark rock, sulfide: EvoPlanetChemistry's slots)
				react(WEATHER, 1, V, WT);                  // (with the carbon gas in the water; what it makes is dissolved)
			}
			trade(V, WT, solid(T), true);
			if (rnd() < 0.002 * float(V[7]) && count(V) + grows(RUST) <= FULL) react(RUST, 1, V);     // (a block is never overfull)
			if (rnd() < 0.02 * float(V[ACID]) * min(wet * 3.0, 1.0)) {     // (the wetter, the more)
				int lack = max(-book[SINK * NS] - V[0], 0);        // dead matter lying on it helps
				if (lack <= ground[o]) {
					V[0] += lack;
					if (react(SINK, 1, V) > 0) {
						ground[o] -= lack;
						// The sulfide goes one block down, where no oxygen comes, and sand from there takes its place
						ivec3 dc = ivec3(c.x, g - 1, c.y);
						if (y == g && g > 0) {
							int id = at(dc);
							U D = get(id), D0 = D;
							int v = min(V[7], D.b.x);
							if (solid(D) && v > 0) { D.b.x -= v; D.b.w += v; V[4] += v; V[7] -= v; put(dc, id, D0, D); }
						}
					} else V[0] -= lack;
				}
			}
		}
		T = close_(V);
	}
	if (!same(T, T0)) put(q, i, T0, T);
	if (ten) salt[i] = pk(WT);
	if (T.a.y == 0 && !solid(T) && salt[i] != 0u) shed(q);          // (it dried up: what it held stays on the ground)
	if (ten && y > g) {                                   // the mud under the water
		ivec3 mc = ivec3(c.x, g, c.y);
		int im = at(mc);
		U M = get(im), M0 = M;
		int V[12];
		open_(M, V);
		ivec4 WM = un(salt[im]);
		if (M.c.y >= 6 && M.a.x >= 9 && rnd() < 0.02 * float(M.c.y)) react(SINK, 1, V);
		trade(V, WM, false, false);
		M = close_(V);
		if (!same(M, M0)) put(mc, im, M0, M);
		salt[im] = pk(WM);
	}
	// The ground below rots too, the deeper the slower, and so does the mud under water: the upper 8 blocks, and one of those under them
	if (ten && plain() && rnd() < 0.1) for (int k = y > g ? 0 : 1; k < 9; k++) {
		int d = k < 8 ? k : 8 + int(rnd() * float(g - 8));
		if (g - d < 1) break;
		ivec3 rc = ivec3(c.x, g - d, c.y);
		int ir = at(rc);
		U R = get(ir), R0 = R;
		if (R.a.x + R.a.z == 0 || !solid(R) || glass(R)) continue;
		int V[12];
		open_(R, V);
		float down = 1.0 - exp2(-float(d) / DEEP_HALF);     // (how warm it is there: steady deep down)
		rot_in(V, 10.0 * (k < 8 ? 1.0 : float(g - 8)) * exp2(clamp((float(air[59] - air[61]) * 0.001 - temp_) * down / ROT_K, -3.0, 3.0)) * rotting * damp(R) * max(exp2(-float(d)), DEEP_ROTS));
		R = close_(V);
		if (!same(R, R0)) put(rc, ir, R0, R);
	}
	// Where air gets in, ammonia becomes nitrate, faster when moist: the upper 8 blocks. The top of the mud under water
	// gets a little of it too
	if (ten && rnd() < 0.1) for (int d = 0; d < 8 && g - d > 0; d++) {
		ivec3 nc = ivec3(c.x, g - d, c.y);
		int in_ = at(nc);
		U N = get(in_), N0 = N;
		if (N.c.z == 0) continue;
		float full = float(N.a.y) / float(max(cap(N), 5));
		float airy = y > g ? (d == 0 ? 0.2 : 0.0) : clamp(1.5 - full * 2.5, 0.0, 1.0) * (0.15 + 0.85 * min(full * 4.0, 1.0));
		int V[12];
		open_(N, V);
		ivec4 WN = un(salt[in_]);
		if (react(NITRIFY, some(float(V[AMMONIA]) * 0.2 * airy), V, WN) == 0) continue;
		salt[in_] = pk(WN);
		N = close_(V);
		put(nc, in_, N0, N);
	}
	// Soaked ground, and the mud under water: no air gets in. What lives there takes the oxygen of nitrate instead, from
	// the upper 8 blocks, and nitrogen goes back to the air
	ivec3 mud = ivec3(c.x, g, c.y);
	if (ten && g > 0 && rnd() < 0.1) {
		int all_ = 0, need = -book[FREE * NS + NITRATE];
		for (int d = 0; d < 8 && g - d > 0; d++) all_ += int(salt[at(mud - ivec3(0, d, 0))] >> 16 & 255u);
		U S_ = get(at(mud));
		float soaked = y > g ? 1.0 : clamp(float(S_.a.y) / float(max(cap(S_), 5)) * 2.5 - 0.5, 0.0, 1.0);     // (from a fifth full of water to three fifths)
		if (all_ >= need && rnd() < 0.1 * float(all_) * soaked) {
			int im = at(mud), V[12];
			U M = get(im), M0 = M;
			open_(M, V);
			int lack = max(-book[FREE * NS] - V[0], 0);        // (dead matter lying on it helps)
			ivec4 W = ivec4(0, 0, need, 0);
			V[0] += lack;
			if (lack <= ground[o] && fits(FREE, V) && react(FREE, 1, V, W) > 0) {
				ground[o] -= lack;
				for (int d = 0; d < 8 && need > 0; d++) {
					int j = at(mud - ivec3(0, d, 0));
					int t = min(need, int(salt[j] >> 16 & 255u));
					salt[j] -= uint(t) << 16; need -= t;
				}
			} else V[0] -= lack;
			M = close_(V);
			if (!same(M, M0)) put(mud, im, M0, M);
		}
	}
	int r = falls(c);                                        // the rain (cloud)
	if (r > 0) {
		ivec3 k = q;                                          // (into the ground's own block. When it is full: no more, it falls elsewhere. Only rock and obsidian, which hold none, get it on them)
		int in_ = 0;
		ivec3 low = q;
		if (!solid(T) && y == g + 1 && T.a.y < 20) low.y = g;     // (a thin film isn't a lake yet: it doesn't grow)
		U Q = get(at(low));
		for (int up = 0; up < (solid(Q) && cap(Q) < 15 ? 2 : 1) && in_ < r && low.y + up < p.high; up++) {
			ivec3 to = low + ivec3(0, up, 0);
			int ik = at(to);
			U K = get(ik), K0 = K;
			int t = min(r - in_, FULL - all(K));
			if (t <= 0) continue;
			K.a.y += t; in_ += t; k = to;
			put(to, ik, K0, K);
			if (solid(K0)) moved(RAIN_G, t);
		}
		steam(c, r - in_);
		if (in_ > 0) {
			atomicAdd(air[COUNT + RAIN], in_);
			if (ten && air[ACID] > 0) {                          // acid rain: it takes its part of the acid in the air
				int v = from_air(ACID, some(float(air[ACID]) * float(in_) / (float(max(air[1], 0)) + 100000.0 * SHARE)));
				int ik = at(k);
				U K = get(ik);
				int go = min(v, FULL - all(K));
				if (go > 0) { more(K, ACID, go); write(ik, K); }
				if (go < v) atomicAdd(air[ACID], v - go);
			}
			if (ten && rnd() < 0.001) {            // lightning: it joins nitrogen and oxygen
				int ik = at(k), V[12];
				U K = get(ik);
				open_(K, V);
				ivec4 WK = un(salt[ik]);
				if (react(FLASH, 1, V, WK) > 0) { write(ik, close_(V)); salt[ik] = pk(WK); }
			}
		}
	}
	// Dead matter: a part goes into the ground as it is, the rest rots, fastest on damp ground
	int L[12];
	int left = 0;
	for (int k = 0; k < NB; k++) { L[k] = ground[o + k]; left += L[k]; }
	if (left == 0) return;
	ivec3 gc = ivec3(c.x, g, c.y);
	int ig = at(gc);
	U D = get(ig), D0 = D;
	ivec4 WD = un(salt[ig]);                               // (what is dissolved goes into the ground)
	int V[12];
	open_(D, V);
	float wet = clamp(float(D.a.y) / float(max(cap(D), 5)), 0.0, 1.0);
	float rate = min(0.025 * rotting * (0.15 + wet), 1.0);
	float airy = ten ? min(0.025 * rotting * (ground[o + NB + 1] >= 20 ? SOAKED : damp(D)), 1.0) : rate;     // (under water: hardly)
	rots_(some(float(L[0]) * airy * 0.85 / float(max(-book[USE * NS], 1))), L);
	react(ROT, some(float(L[2]) * rate * 0.5 / float(max(-book[ROT * NS + 2], 1))), L, WD);
	if (ten) salt[ig] = pk(WD);
	for (int k = 0; k < NB; k++) {
		if (k == 1) { int v = min(some(float(L[1]) * rate * 2.0 * speed(DEAD_DRY)), L[1]); L[1] -= v; steam(c, v); moved(DEAD_DRY, v); continue; }
		int v = min(some(float(L[k]) * rate * (k == 0 ? 0.15 : (k == 2 ? 0.5 : 1.0))), L[k]);
		int room = FULL;
		for (int s = 0; s < NB; s++) room -= V[s];
		int out_ = clamp(v - room, 0, V[1]);                  // (soaked ground: it takes the place of water)
		V[1] -= out_; steam(c, out_); moved(DRY_G, out_);
		v = min(v, room + out_);
		L[k] -= v; V[k] += v;
	}
	for (int k = 0; k < NB; k++) ground[o + k] = L[k];
	D = close_(V);
	if (!same(D, D0)) put(gc, ig, D0, D);
}

float pf(int s, int k) { return intBitsToFloat(pl[s * S + k]); }
void sf(int s, int k, float v) { pl[s * S + k] = floatBitsToInt(v); }
float M3() { return p.size * p.size * p.size / float(FULL); }                     // m3 per unit
float hardness(int k) { return intBitsToFloat(book[HARD + k]); }

// A plant's height, crown radius (m) from what is built.
vec2 body(float B, vec4 m, float slender) {
	float v = pow(max(B, 0.0) * M3(), 1.0 / 3.0);
	float h = 3.0 * v * slender;
	if (p.strong == 1) {                                    // the taller, the stronger it must be: how hard its solids are
		float st = (m.x * hardness(0) + m.z * hardness(2) + m.w * hardness(3)) * (1.0 - m.z) * (1.0 - m.z);
		h = min(h, 0.3 * st * st);
	}
	return vec2(h, min(v / sqrt(slender), 4.0));
}
float active_(vec4 m) { return min(25.0 * m.x * m.y * m.z, 1.0); }
bool shells() { return book[SAYS + 0] == 1; }

// How much is built, whole: every part of the mix there. (y: without the store)
vec2 built(ivec4 E, vec4 m) {
	vec4 q = vec4(E) / max(m, vec4(1e-4));
	float rest = min(q.y, q.z);
	if (shells()) rest = min(rest, q.w);
	return vec2(min(q.x, rest), rest);
}

// Up to `want` units of slot e from a block of the ground; 0 if there is none to spare.
int from_ground(int i, int e, int want) {
	int w = i * 3 + (e >> 2), f = e & 3;
	for (int k = 0; k < 4; k++) {
		U u = get(i);
		ivec4 v = e < 4 ? u.a : (e < 8 ? u.b : u.c);
		uint old = pk(v);
		if (!solid(u)) return 0;
		int d = dry(u);
		int have = e == 1 ? u.a.y - cap(u) / 10 : min(v[f], d - 50);
		if (e > 3 && d >= 95) have = v[f] > 0 && rnd() < 0.05 ? 1 : 0;
		int t = min(want, have);
		if (t <= 0) return 0;
		v[f] -= t;
		if (atomicCompSwap(blk[w], old, pk(v)) == old) {
			seen[i] = see(get(i));
			return t;
		}
	}
	return 0;
}

// n units of nitrate from the water of a block, if they are there.
bool draw(int i, uint n) {
	for (int k = 0; k < 4; k++) {
		uint old = salt[i];
		if ((old >> 16 & 255u) < n) return false;
		if (atomicCompSwap(salt[i], old, old - (n << 16)) == old) return true;
	}
	return false;
}
// 2 units from around a root: this block, or it and the one under it.
bool nitrate(ivec3 q) {
	int i = at(q);
	if (draw(i, 2u)) return true;
	if (q.y < 1 || !draw(i, 1u)) return false;
	if (draw(at(q - ivec3(0, 1, 0)), 1u)) return true;
	atomicAdd(salt[i], 0x10000u);
	return false;
}

void to_dead(int col, int k, int v) { if (v != 0 && (k == 0 || k == 2)) atomicAdd(air[COUNT + DIES], v); if (k == 1) moved(DROP, v); if (v != 0) atomicAdd(ground[col * G + (k == 2 && plain() ? 0 : k)], v); }

void life() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int s = c.x + p.n * c.y, o = s * S;
	if (pl[o] != 1) return;
	start(uint(s), 6u);
	int V[12];
	for (int k = 0; k < NB; k++) V[k] = k < 4 ? pl[o + 4 + k] : 0;
	int phos = pl[o + 18], ps = book[SAYS + 3];                   // (0: this universe has no phosphate)
	vec4 m = vec4(pf(s, 9), pf(s, 10), pf(s, 11), pf(s, 12));
	float charge = pf(s, 8), adult = pf(s, 13), slender = pf(s, 14), roots = pf(s, 15), seed_ = pf(s, 16);
	int g = ground[s * G + NB];
	int age = pl[o + 2] + 1;
	vec2 BB = built(ivec4(V[0], V[1], V[2], V[3]), m);
	float B = BB.x;
	bool dies = g != pl[o + 1] || p.a == 1 || (age > 1000 && rnd() < 0.002);
	if (iced(c)) {                                   // it sleeps under the ice; few last long
		if (!dies && rnd() >= 0.0007) return;
		dies = true;
	}
	if (!dies) {
		vec2 hr = body(B, m, slender);
		float act = active_(m), foot = float(g + 1) * p.size, top = foot + hr.x;
		// Light: what stands higher and over it takes its part
		float over = 0.0;
		int R = min(int(ceil((hr.y + 4.0) / p.size)), 6);
		for (int z = -R; z <= R; z++) for (int x = -R; x <= R; x++) {
			if (x == 0 && z == 0) continue;
			ivec2 q = (c + ivec2(x, z)) & (p.n - 1);
			vec4 t = shape[q.x + p.n * q.y];
			if (t.y <= 0.0 || t.x < foot) continue;
			float d = length(vec2(x, z)) * p.size;
			float r = min(t.y, hr.y);
			float lap = clamp((t.y + hr.y - d) / (2.0 * r), 0.0, 1.0) * min(1.0, t.y * t.y / (hr.y * hr.y));
			over += lap * t.z * smoothstep(-0.2, 0.2, (t.x - top) / max(hr.x, 0.1));
		}
		float area = 3.1416 * hr.y * hr.y;
		float light = ground[s * G + NB + 1] > 75 ? 0.0 : exp(-2.5 * over);
		light *= lives_();                       // (too cold or too hot)
		// The roots: water to breathe out (without it, no light is used), water, living matter and
		// shell ready to take, ore
		int far = max(int(ceil(hr.y / p.size)), 1), deep = max(int(roots / p.size), 1);
		float goal = min(B * 1.06 + 3.0, adult * 1.15 + seed_);
		ivec4 want = max(ivec4(ceil(m * goal)) - ivec4(V[0], V[1], V[2], V[3]), ivec4(0));
		if (!shells()) want.w = 0;
		int need_p = 0;
		if (ps > 0) {                                              // living matter needs its phosphate
			need_p = max((V[2] + want.z + PER - 1) / PER - phos, 0);
			want.z = min(want.z, max(phos * PER - V[2], 0));
		}
		int drink = 0;                                             // what its reactions will use
		if (want.z > 0) drink += max(-book[BUILD * NS + 1], 0);
		if (want.w > 0) drink += max(-book[HARDEN * NS + 1], 0);
		float shine = 1.15 / (M3() * float(FULL)) * area * act * light;
		drink += max(-book[LIGHT * NS + 1], 0) * (3 + int(shine * 1.5));
		int thirst = some(area * act * light * 0.04), drunk = 0;
		want.y += drink;
		int ore = book[SAYS + 1], ores = want.w > 0 ? -book[HARDEN * NS + ore] : 0;
		float work = 0.0;
		float purse = float(V[0]) - m.x * B + charge - 0.1 * B - 0.5;     // (never spends what keeps it alive)
		bool nitrates = energy(FEED) != 0.0;                       // (living matter from ammonia or nitrate: sugar goes into it)
		float feed = float(-book[FEED * NS]) - energy(FEED);
		for (int k = 0; k < 6; k++) {
			ivec3 q = ivec3((c.x + int(floor((rnd() * 2.0 - 1.0) * float(far) + 0.5))) & (p.n - 1), max(g - int(rnd() * float(deep)), 1),
					(c.y + int(floor((rnd() * 2.0 - 1.0) * float(far) + 0.5))) & (p.n - 1));
			int i = at(q);
			float dist = float(g - q.y) * p.size, each = 0.1 + 0.1 * dist;
			if (drunk < thirst) drunk += from_ground(i, 1, min(thirst - drunk, 6));
			if (want.y > 0) { int t = from_ground(i, 1, min(want.y, 12)); V[1] += t; want.y -= t; work += float(t) * 0.02; }
			for (int e = plain() ? 3 : 2; e < 4; e++) if (want[e] > 0 && purse - work > 3.0 * each) {
				int t = from_ground(i, e, min(want[e], 3));
				V[e] += t; want[e] -= t; work += float(t) * each;
			}
			if (nitrates && want.z - V[AMMONIA] > 0 && V[0] >= -book[EAT * NS] && purse - work > float(-book[EAT * NS]) + each) {     // (ammonia first: it is cheaper)
				int t = from_ground(i, AMMONIA, min(want.z - V[AMMONIA], 4));
				V[AMMONIA] += t; work += float(t) * 0.5 * each;
				int n = react(EAT, min(V[AMMONIA] / 2, int((purse - work) / float(-book[EAT * NS]))), V);
				want.z -= 2 * n; purse += float(book[EAT * NS] * n);
			}
			for (int e = 0; e < 3 && nitrates && want.z > 1 && purse - work > feed + each && V[0] >= -book[FEED * NS]; e++) {
				if (!nitrate(q)) break;
				ivec4 W = ivec4(0, 0, 2, 0);
				react(FEED, 1, V, W);
				want.z -= 2; work += each - min(energy(FEED), 0.0); purse += float(book[FEED * NS]);
			}
			if (need_p > 0 && purse - work > each) {
				int t = from_ground(i, ps, 1);
				phos += t; need_p -= t; work += float(t) * each;
				if (t > 0) atomicAdd(air[COUNT + ROOTS], t);
			}
			if (ores > V[ore] && want.w > 0 && (ps == 0 || rnd() < 0.05) && purse - work > float(ores) * each - energy(HARDEN)) {
				int t = from_ground(i, ore, ores - V[ore]);
				V[ore] += t; work += float(t) * each;
			}
		}
		atomicAdd(air[1], drunk); moved(LEAF, drunk);
		float fed = thirst == 0 ? 1.0 : float(drunk) / float(thirst);
		// What isn't there ready is made, and paid with the store
		if (plain() && want.z > 0) {                                // (its own sugar becomes living matter)
			int n = clamp(int((purse - work) / (1.0 + MAKING)), 0, min(want.z, V[0]));
			V[0] -= n; V[2] += n; want.z -= n;
			purse -= float(n); work += float(n) * MAKING;
		}
		if (want.z > 0 && energy(BUILD) != 0.0 && (!nitrates || pl[o + 19] == 1)) {      // (on an Earth only some can, and it is dear)
			int per = book[BUILD * NS + (nitrates ? AMMONIA : 2)];      // (an Earth: ammonia, then living matter from it)
			float dear = max(-energy(BUILD), 0.01) + (nitrates ? FIXING * float(per) : 0.0);
			float goes = float(max(-book[BUILD * NS], 0) + (nitrates ? per / 2 * -book[EAT * NS] : 0));
			int n = react(BUILD, min((want.z + per - 1) / per, int((purse - work) / (dear + goes))), V);
			if (nitrates && n > 0) react(EAT, V[AMMONIA] / 2, V);
			work += float(n) * dear; purse -= float(n) * goes;
		}
		if (want.w > 0 && purse - work > -energy(HARDEN)) work -= float(react(HARDEN, 1, V)) * min(energy(HARDEN), 0.0);
		// Light into the store
		int per = max(book[LIGHT * NS], 1), gas = book[SAYS + 2];
		if (float(V[0]) < m.x * goal + 0.5 * B + 8.0) {
			float rich = gas > 0 ? min(float(max(air[gas], 0)) / (2e6 * SHARE), 1.5) : 1.0;
			float clean = ps > 0 ? 1.0 / (1.0 + float(max(air[ACID], 0) + max(air[H2S], 0)) / (3e5 * SHARE)) : 1.0;     // (bad air)
			react(LIGHT, some(shine * fed * rich * clean / float(per)), V);
		}
		// Living: the store is used, with the gas it needs
		work += B * (0.001 + 0.003 * act) + 0.002 * roots * sqrt(B);
		if (nitrates && pl[o + 19] == 1) work += B * KEEPING;        // (what fixes nitrogen has to be fed, used or not)
		if (charge < work) {
			float one = max(energy(USE), 0.01) * 0.7;                 // (the rest is lost as heat)
			int can = int((float(V[0]) - 0.5 * m.x * BB.y) / float(max(-book[USE * NS], 1)));
			charge += float(react(USE, min(int(ceil((work - charge) / one)), can), V)) * one;
		}
		charge -= work;
		dies = charge < 0.0;
		// It wears out a little, and lets go of what it doesn't need
		for (int k = 0; k < 4; k++) {
			int v = min(some(float(V[k]) * 0.0006 * (0.5 + act)), V[k]);
			if (k == 1) { v = max(v, V[1] - int(ceil(m.y * max(goal, BB.y * 1.06 + 3.0))) - drink); atomicAdd(air[1], v); } else to_dead(s, k, v);
			V[k] -= v;
		}
		if (ps > 0 && phos > 0 && rnd() < float(V[2]) / float(PER) * 0.0006 * (0.5 + act)) { phos--; to_dead(s, ps, 1); atomicAdd(air[COUNT + DEATH], 1); }
		for (int k = 4; k < NB; k++) if (k != ore) { to_dead(s, k, V[k]); V[k] = 0; }
		if (V[ore] > 0) { to_dead(s, ore, V[ore]); V[ore] = 0; }
		// A seed
		int gift = int(ceil(seed_ * 0.6)) + 2;                      // (store to start with)
		if (!dies && B >= adult && float(V[0]) - m.x * B > float(gift)
				&& (ps == 0 || phos > 0)) {
			ivec4 child = ivec4(ceil(m * seed_));
			int cp = ps == 0 ? 0 : min((child.z + PER - 1) / PER, phos);
			phos -= cp;
			child.x += gift;
			if (!shells()) child.w = 0;
			for (int k = 0; k < 4; k++) { child[k] = min(child[k], V[k]); V[k] -= child[k]; }
			float a = rnd() * 6.2831853, r = rnd() < 0.05 ? 40.0 * rnd() : hr.y + (hr.x * 1.5 + 2.0) * rnd();
			ivec2 q = (c + ivec2(round(vec2(cos(a), sin(a)) * r / p.size))) & (p.n - 1);
			int to = q.x + p.n * q.y, ot = to * S;
			bool ok = ground[to * G + NB + 1] < 20 && ground[to * G + NB] > 0 && atomicCompSwap(pl[ot], 0, 2) == 0;
			if (ok) {
				for (int k = 0; k < 4; k++) pl[ot + 4 + k] = child[k];
				vec4 n = m;
				if (rnd() < 0.3) { int k = int(rnd() * 4.0) & 3; n[k] += (rnd() - rnd()) * 0.08; n = max(n, vec4(0.005)); if (!shells()) n.w = 0.0; n /= n.x + n.y + n.z + n.w; }
				for (int k = 0; k < 4; k++) sf(to, 9 + k, n[k]);
				pl[ot + 18] = cp;
				pl[ot + 19] = rnd() < 0.02 ? 1 - pl[o + 19] : pl[o + 19];
				sf(to, 8, 0.0);
				float ad = clamp(adult * (rnd() < 0.3 ? exp((rnd() - rnd()) * 0.3) : 1.0), 10.0, 3000.0);
				sf(to, 13, ad);
				sf(to, 14, clamp(slender * (rnd() < 0.3 ? exp((rnd() - rnd()) * 0.2) : 1.0), 0.4, 3.0));
				sf(to, 15, clamp(roots * (rnd() < 0.3 ? exp((rnd() - rnd()) * 0.2) : 1.0), 0.5, 8.0));
				sf(to, 16, clamp(seed_ * (rnd() < 0.3 ? exp((rnd() - rnd()) * 0.2) : 1.0), 5.0, min(ad * 0.6, 120.0)));
				sf(to, 17, fract(pf(s, 17) + (rnd() - rnd()) * 0.01));
				pl[ot + 1] = ground[to * G + NB];
				pl[ot + 2] = 0;
				atomicAdd(air[30], 1);
			} else {
				for (int k = 0; k < 4; k++) to_dead(to, k, child[k]);
				if (cp > 0) { to_dead(to, ps, cp); atomicAdd(air[COUNT + DEATH], cp); }
			}
		}
	}
	if (dies) {
		for (int k = 0; k < NB; k++) to_dead(s, k, V[k]);
		if (phos > 0) { to_dead(s, ps, phos); atomicAdd(air[COUNT + DEATH], phos); }
		pl[o] = 3;
		atomicAdd(air[31], 1);
		return;
	}
	for (int k = 0; k < 4; k++) pl[o + 4 + k] = V[k];
	pl[o + 2] = age;
	pl[o + 18] = phos;
	sf(s, 8, charge);
}

vec3 hue(float h) { return clamp(abs(fract(h + vec3(0.0, 0.667, 0.333)) * 6.0 - 3.0) - 1.0, 0.0, 1.0); }

// New ones start, gone ones leave their place; with a = 1: counted, and written for drawing.
void settle() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int s = c.x + p.n * c.y, o = s * S;
	if (pl[o] == 2) pl[o] = 1;
	if (pl[o] == 3) pl[o] = 0;
	bool here = pl[o] == 1;
	vec2 hr = vec2(0.0);
	vec4 m = vec4(0.0);
	float foot = 0.0;
	if (here) {
		m = vec4(pf(s, 9), pf(s, 10), pf(s, 11), pf(s, 12));
		hr = body(built(ivec4(pl[o + 4], pl[o + 5], pl[o + 6], pl[o + 7]), m).x, m, pf(s, 14));
		foot = float(pl[o + 1] + 1) * p.size;
	}
	shape[s] = here ? vec4(foot + hr.x, hr.y, 0.4 + 0.6 * active_(m), foot) : vec4(0.0);
	if (p.a == 0) return;
	if (here) {
		atomicAdd(air[20], 1);
		if (pl[o + 19] == 1) atomicAdd(air[34], 1);
		atomicAdd(air[21], pl[o + 4]);
		atomicAdd(air[22], pl[o + 4] + pl[o + 5] + pl[o + 6] + pl[o + 7]);
		atomicAdd(air[23], int(hr.x * 100.0));
		atomicAdd(air[24], int(active_(m) * 1000.0));
		for (int k = 0; k < 4; k++) atomicAdd(air[25 + k], int(m[k] * 1000.0));
		atomicMax(air[29], int(hr.x * 100.0));
	}
	atomicAdd(air[32], ground[s * G]);
	for (int k = 0; k < NB; k++) if (ground[s * G + k] > 0) atomicAdd(air[33], ground[s * G + k]);
	int d = s * 16;
	for (int k = 0; k < 16; k++) mm[d + k] = 0.0;
	mm[d + 3] = (float(c.x) + 0.5) * p.size;
	mm[d + 7] = foot;
	mm[d + 11] = (float(c.y) + 0.5) * p.size;
	if (here) {
		mm[d] = max(hr.y * 2.0, 0.08); mm[d + 5] = max(hr.x, 0.06); mm[d + 10] = max(hr.y * 2.0, 0.08);
		vec3 col = mix(vec3(0.42, 0.33, 0.16), vec3(0.22, 0.55, 0.13), clamp(active_(m) * 1.3, 0.0, 1.0));
		col = mix(col, hue(pf(s, 17)) * 0.6, 0.22);
		mm[d + 12] = col.x; mm[d + 13] = col.y; mm[d + 14] = col.z; mm[d + 15] = 1.0;
	}
}

// Seeds, made of the air, the ground and the reactions of life.
void sow() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int s = c.x + p.n * c.y, o = s * S;
	start(uint(s), 7u);
	int g = ground[s * G + NB];
	if (pl[o] != 0 || ground[s * G + NB + 1] > 10 || rnd() > p.part) return;
	int i = at(ivec3(c.x, g, c.y));
	if (dry(get(i)) >= 95) return;
	vec4 m = vec4(0.45, 0.35, 0.15, 0.05) + vec4(rnd(), rnd(), rnd() * 0.5, rnd() * 0.3) * 0.15;
	if (!shells()) m.w = 0.0;
	m /= m.x + m.y + m.z + m.w;
	ivec4 E = ivec4(ceil(m * 14.0));
	int V[12] = int[12](0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
	bool eats = energy(EAT) != 0.0;                                // (an Earth: ammonia, then living matter from it)
	int makes = max(book[BUILD * NS + (eats ? AMMONIA : 2)], 1), n2 = (E.z - 1) / makes + 1;
	int n0 = (E.x + 10 + (max(-book[BUILD * NS], 0) + (eats ? makes / 2 * -book[EAT * NS] : 0)) * n2 + (plain() ? E.z : 0)) / max(book[LIGHT * NS], 1) + 1, n3 = shells() ? E.w : 0;
	V[1] = from_air(1, E.y + max(-book[LIGHT * NS + 1], 0) * n0 + max(-book[BUILD * NS + 1], 0) * n2 + max(-book[HARDEN * NS + 1], 0) * n3);
	react(LIGHT, n0, V);
	react(BUILD, n2, V);
	if (eats) react(EAT, V[AMMONIA] / 2, V);
	if (plain()) { int t = min(E.z, V[0]); V[0] -= t; V[2] += t; }
	if (n3 > 0) { V[book[SAYS + 1]] += from_ground(i, book[SAYS + 1], -book[HARDEN * NS + book[SAYS + 1]] * n3); react(HARDEN, n3, V); }
	for (int k = 4; k < NB; k++) to_dead(s, k, V[k]);
	pl[o + 18] = book[SAYS + 3] > 0 ? from_ground(i, book[SAYS + 3], (E.z + PER - 1) / PER) : 0;
	atomicAdd(air[COUNT + ROOTS], pl[o + 18]);
	for (int k = 0; k < 4; k++) { pl[o + 4 + k] = V[k]; sf(s, 9 + k, m[k]); }
	sf(s, 8, 1.0);
	pl[o + 19] = int(rnd() < 0.5);
	sf(s, 13, 30.0 * exp(rnd() * 3.5));
	sf(s, 14, 0.7 + rnd());
	sf(s, 15, 1.0 + 3.0 * rnd());
	sf(s, 16, 8.0 + 10.0 * rnd());
	sf(s, 17, rnd());
	pl[o + 1] = g; pl[o + 2] = 0;
	pl[o] = 2;
}

// The ground of EvoBlocks (its bytes are in `seen`) with what this planet is made of.
void make() {
	for (int y = p.a * 8; y < p.a * 8 + 8; y++) {
		int i = at(ivec3(gl_GlobalInvocationID.x, y, gl_GlobalInvocationID.y));
		if (seen[i] == 0u) continue;
		if (book[SAYS + 5] == 1 && seen[i] == 0xFF000000u) { write(i, U(ivec4(0), ivec4(0), ivec4(0, 0, 0, FULL))); continue; }
		int k = 0;
		while (k < 5 && uint(book[LOOKS + k]) != seen[i]) k++;
		// (ground of another mix, painted: soil for now, lay() puts the real one. Else it would be sea)
		if (k == 5 && (seen[i] & 255u) + (seen[i] >> 16 & 63u) + (seen[i] >> 24) >= 60u) k = 0;
		int V[12];
		for (int s = 0; s < NB; s++) V[s] = book[KINDS_ + k * NB + s];
		write(i, close_(V));
	}
}

// The top block of the ground and the water on it, to be read.
void peek() {
	int col = int(gl_GlobalInvocationID.x) + p.n * int(gl_GlobalInvocationID.y), all_ = p.n * p.n;
	int i = at(ivec3(gl_GlobalInvocationID.x, ground[col * G + NB], gl_GlobalInvocationID.y));
	for (int k = 0; k < 3; k++) tops[col + k * all_] = blk[i * 3 + k];
	tops[col + 3 * all_] = uint(clamp(ground[col * G + NB + 1], 0, 255)) | uint(un(salt[i]).z) << 24;
	ivec4 W = un(salt[i]);                                   // what water carries here: the most, in the ground's top block or the water on it
	for (int y = ground[col * G + NB] + 1; y < p.high; y++) {
		int j = at(ivec3(gl_GlobalInvocationID.x, y, gl_GlobalInvocationID.y));
		if (seen[j] == 0u) break;
		W = max(W, un(salt[j]));
	}
	tops[col + 4 * all_] = pk(W);
	tops[col + 5 * all_] = uint(clamp(ground[col * G] + ground[col * G + 1] + ground[col * G + 2], 0, 255)) | uint(clamp(ground[col * G + 1], 0, 255)) << 8;      // (and the water of what died)
}

// All that each column holds: slots 0-11, then what is dissolved (20-23), two in a number.
void whole() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int v[16];
	for (int s = 0; s < 16; s++) v[s] = 0;
	for (int y = 0; y < p.high; y++) {
		int i = at(ivec3(c.x, y, c.y));
		if ((blk[i * 3] | blk[i * 3 + 1] | blk[i * 3 + 2] | salt[i]) == 0u) continue;
		U u = get(i);
		ivec4 W = un(salt[i]);
		for (int s = 0; s < 4; s++) { v[s] += u.a[s]; v[4 + s] += u.b[s]; v[8 + s] += u.c[s]; v[12 + s] += W[s]; }
	}
	int all_ = p.n * p.n, col = c.x + p.n * c.y;
	for (int k = 0; k < 8; k++) tops[col + (6 + k) * all_] = uint(min(v[2 * k], 65535)) | uint(min(v[2 * k + 1], 65535)) << 16;
}

// Everything, counted.
void tally() {
	int col = int(gl_GlobalInvocationID.x) + p.n * int(gl_GlobalInvocationID.y);
	int v[48];                                              // (open water, ground)
	for (int s = 0; s < 48; s++) v[s] = 0;
	for (int y = 0; y < p.high; y++) {
		int i = at(ivec3(gl_GlobalInvocationID.x, y, gl_GlobalInvocationID.y));
		if ((blk[i * 3] | blk[i * 3 + 1] | blk[i * 3 + 2] | salt[i]) == 0u) continue;
		U u = get(i);
		int o = dry(u) >= 30 || dry(u) > u.a.y ? NS : 0;        // (loose stuff with little water in it is ground too, not sea. Ice is water)
		ivec4 W = un(salt[i]);
		for (int s = 0; s < 4; s++) v[o + 20 + s] += W[s];
		for (int s = 0; s < 4; s++) { v[o + s] += u.a[s]; v[o + 4 + s] += u.b[s]; v[o + 8 + s] += u.c[s]; }
	}
	for (int s = 0; s < 48; s++) if (v[s] != 0) atomicAdd(sums[s], v[s]);
	for (int s = 0; s < NB; s++) if (ground[col * G + s] != 0) atomicAdd(sums[2 * NS + s], ground[col * G + s]);
	if (pl[col * S] != 0) {
		for (int s = 0; s < 4; s++) atomicAdd(sums[3 * NS + s], pl[col * S + 4 + s]);
		if (book[SAYS + 3] > 0) atomicAdd(sums[3 * NS + book[SAYS + 3]], pl[col * S + 18]);
	}
	if (col == 0) for (int s = 0; s < NS; s++) { if (s < 20) sums[4 * NS + s] = air[s]; sums[5 * NS + s] = air[64 + s]; }
}

// A new planet's ground has its water already: full under a sea, on land the more the deeper. Else its seas would sink into it.
void moisten() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int col = c.x + p.n * c.y, g = ground[col * G + NB];
	bool under = ground[col * G + NB + 1] >= 50;
	for (int d = 0; d < 8 && g - d >= 1; d++) {
		ivec3 q = ivec3(c.x, g - d, c.y);
		int i = at(q);
		U u = get(i), was = u;
		if (!solid(u) || glass(u) || dry(u) >= 95) continue;
		int want = int(float(cap(u)) * (under ? 1.0 : min(0.4 + 0.15 * float(d), 0.9)));
		if (u.a.y >= want) continue;
		u.a.y = want;
		put(q, i, was, u);
	}
}

// A moment from when nitrogen took part: what had it goes. Living matter in the ground is sugar, ammonia there is rock (the
// ground keeps its shape), nitrate and the gas are no more.
void tidy() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int col = c.x + p.n * c.y;
	for (int y = 0; y < p.high; y++) {
		ivec3 q = ivec3(c.x, y, c.y);
		int i = at(q);
		salt[i] &= 0xFF00FFFFu;
		U u = get(i), was = u;
		if (u.a.z == 0 && u.c.z == 0) continue;
		int t = min(u.a.z, 255 - u.a.x);
		u.a.x += t; u.b.x = min(u.b.x + u.c.z + u.a.z - t, 255); u.a.z = 0; u.c.z = 0;
		put(q, i, was, u);
	}
	ground[col * G] += ground[col * G + 2];
	ground[col * G + 2] = 0; ground[col * G + AMMONIA] = 0;
	if (col == 0) air[14] = 0;
}

// A moment from when a block held 200 units: half of everything in it (what one amount is short of, the next one gets).
void halve() {
	for (int y = 0; y < p.high; y++) {
		int i = at(ivec3(gl_GlobalInvocationID.x, y, gl_GlobalInvocationID.y)), rest = 0;
		if ((blk[i * 3] | blk[i * 3 + 1] | blk[i * 3 + 2]) == 0u) continue;
		U u = get(i);
		for (int s = 0; s < 12; s++) { int v = part(u, s) + rest; rest = v & 1; more(u, s, v / 2 - part(u, s)); }
		write(i, u);
		changed[cube(ivec3(gl_GlobalInvocationID.x, y, gl_GlobalInvocationID.y))] = p.tick;
	}
}

// The other way, for the upper blocks: as a terrain has them.
void lay() {
	int col = int(gl_GlobalInvocationID.x) + p.n * int(gl_GlobalInvocationID.y), all_ = p.n * p.n;
	U u = U(un(tops[col]), un(tops[col + all_]), un(tops[col + 2 * all_]));
	int g = ground[col * G + NB], n = int(tops[col + 3 * all_] & 255u), w = int(tops[col + 3 * all_] >> 8);
	if (dry(u) >= 30)                                        // (else water: already there)
		for (int y = g; y > g - n && y >= 1; y--) write(at(ivec3(gl_GlobalInvocationID.x, y, gl_GlobalInvocationID.y)), u);
	for (int y = g + 1; y < p.high && w > 0; y++) {          // the water standing on it
		ivec3 q = ivec3(gl_GlobalInvocationID.x, y, gl_GlobalInvocationID.y);
		int i = at(q);
		U o = get(i);
		int t = min(w, FULL - all(o));
		o.a.y += t; w -= t;
		if (t > 0) { write(i, o); changed[cube(q)] = p.tick; }
	}
	if (w > 0) atomicAdd(air[1], w);
	int v = int(tops[col + 4 * all_]);                       // its nitrate: where there is water, from the top; what is left, in the ground
	for (int k = 0; k < 2; k++) for (int y = k == 0 ? p.high - 1 : g; y > 0 && v > 0; y--) {
		int i = at(ivec3(gl_GlobalInvocationID.x, y, gl_GlobalInvocationID.y));
		U o = get(i);
		if (k == 0 ? o.a.y < 5 : (!solid(o) || glass(o))) continue;
		ivec4 W = un(salt[i]);
		int t = min(v, 255 - W.z);
		W.z += t; v -= t; salt[i] = pk(W);
	}
}

void mark(ivec3 c) {
	changed[cube(c)] = p.tick;
	for (int k = 0; k < 6; k++) {
		ivec3 q = c + AROUND[k];
		q.x &= p.n - 1; q.z &= p.n - 1;
		if (q.y >= 0 && q.y < p.high) changed[cube(q)] = p.tick;
	}
}


// Puts what fits of u in block q.
void fill(ivec3 q, inout int u[12]) {
	int j = at(q);
	int J[12];
	U was = get(j);
	open_(was, J);
	int room = FULL - all(was);
	for (int e = 0; e < NB; e++) { int t = min(u[e], room); u[e] -= t; J[e] += t; room -= t; }
	write(j, close_(J));
	mark(q);
}

void edit() {
	if (gl_LocalInvocationIndex != 0u) return;
	for (int k = 0; k < p.a; k++) {
		int o = k * 16;
		int u[12];
		for (int e = 0; e < NB; e++) { u[e] = ed[o + 4 + e]; }
		ivec3 c = ivec3(ed[o + 1] & (p.n - 1), ed[o + 2], ed[o + 3] & (p.n - 1));
		if (ed[o] == 1 || ed[o] == 4) {                          // dig, take water
			int i = at(c);
			U b = get(i);
			open_(b, u);
			if (ed[o] == 1 ? (c.y < 1 || !solid(b)) : (solid(b) || b.a.y == 0)) for (int e = 0; e < NB; e++) u[e] = 0;
			else { write(i, U(ivec4(0), ivec4(0), ivec4(0))); shed(c); mark(c); }
		} else if (ed[o] == 2) {                                 // build
			int i = at(c);
			U was = get(i);
			if (!solid(was)) {
				write(i, close_(u));
				mark(c);
				open_(was, u);                                      // what was there goes up, or into the air
				for (int y = c.y + 1; y < p.high; y++) {
					ivec3 q = ivec3(c.x, y, c.z);
					if (count(u) == 0) break;
					if (!solid(get(at(q)))) fill(q, u);
				}
				for (int e = 0; e < NB; e++) { if (e == 1) air[1] += u[1]; else to_dead(c.x + p.n * c.z, e, u[e]); u[e] = 0; }
			}
		} else if (ed[o] == 3) {                                 // cut
			int q = ed[o + 1] * S;
			for (int e = 0; e < NB; e++) u[e] = e < 4 && pl[q] == 1 ? pl[q + 4 + e] : 0;
			if (pl[q] == 1 && book[SAYS + 3] > 0) { u[book[SAYS + 3]] = pl[q + 18]; pl[q + 18] = 0; }
			if (pl[q] == 1) { pl[q] = 0; air[31]++; }
		} else if (ed[o] == 5) {                                 // pour
			for (int y = c.y; y < p.high; y++) {
				ivec3 q = ivec3(c.x, y, c.z);
				if (count(u) == 0 || solid(get(at(q)))) break;     // (not through a ceiling)
				fill(q, u);
			}
		}
		for (int e = 0; e < NB; e++) ed[o + 4 + e] = u[e];
	}
}

void swap_(int i, int j) { uint t = salt[i]; salt[i] = salt[j]; salt[j] = t; }
void given(int s, int v) { if (v != 0) atomicAdd(air[64 + s], v); }
void given(U u, int by) {
	for (int s = 0; s < NB; s++) given(s, part(u, s) * by);
}
void given_salt(int i, int by) { ivec4 W = un(salt[i]); for (int s = 0; s < 4; s++) given(20 + s, W[s] * by); }
void redrawn(ivec2 c) { for (int y = 0; y < p.high; y += 8) mark(ivec3(c.x, min(y, p.high - 1), c.y)); }

// The whole column goes 1 block up, on new rock (more of its lowest block, where no rock is left), or down: its
// lowest block goes. What stands on it goes along. The obsidian under it stays; bare, nothing changes.
void lift(ivec2 c, bool up, inout int g) {
	int col = c.x + p.n * c.y, top = at(ivec3(c.x, p.high - 1, c.y));
	if (up ? (g > p.high - 10 || seen[top] != 0u) : g < 1) return;
	int b = 1;
	while (b <= g && glass(get(at(ivec3(c.x, b, c.y))))) b++;
	if (b > g) return;
	U R = U(ivec4(0), ivec4(0), ivec4(0));
	if (up) {
		U M = get(at(ivec3(c.x, b, c.y)));
		for (int s = 0; s < NB; s++) more(R, s, book[KINDS_ + 3 * NB + s]);
		if (glass(R)) R = M;
		for (int y = p.high - 1; y > b; y--) { int i = at(ivec3(c.x, y, c.y)), j = at(ivec3(c.x, y - 1, c.y)); write(i, get(j)); salt[i] = salt[j]; }
		salt[at(ivec3(c.x, b, c.y))] = 0u;
		write(at(ivec3(c.x, b, c.y)), R);
		given(R, 1);
	} else {
		given(get(at(ivec3(c.x, b, c.y))), -1);
		given_salt(at(ivec3(c.x, b, c.y)), -1);
		for (int y = b; y < p.high - 1; y++) { int i = at(ivec3(c.x, y, c.y)), j = at(ivec3(c.x, y + 1, c.y)); write(i, get(j)); salt[i] = salt[j]; }
		salt[top] = 0u;
		write(top, R);
	}
	int by = up ? 1 : -1;
	g += by;
	ground[col * G + NB] = g;
	if (pl[col * S] != 0) pl[col * S + 1] += by;
	redrawn(c);
}

// Nitrate, into the water that stands here and in the upper 4 blocks. Dry ground takes none.
void steep_in(ivec2 c, int g, int q) {
	for (int y = p.high - 1; y > max(g - 4, 0) && q > 0; y--) {
		int i = at(ivec3(c.x, y, c.y));
		if (get(i).a.y < 5) continue;
		ivec4 W = un(salt[i]);
		int t = min(q, 255 - W.z);
		W.z += t; q -= t; salt[i] = pk(W); given(22, t);
	}
}

// Puts q units of slot s on the column, `per` in each block, from a new block on; on: first in the top one, if it is of the same
// and holds less. (Water: in all the room there is over the ground.) The water that was there makes way, upwards.
void heap(ivec2 c, int g, int s, int q, int per, bool on) {
	if (g > p.high - 10) return;
	int w = 0;
	for (int y = g; y < p.high && (q > 0 || w > 0); y++) {
		ivec3 h = ivec3(c.x, y, c.y);
		int i = at(h);
		U O = get(i), O0 = O;
		int has = part(O, s);
		if (y == g ? (y == 0 || !on || s == 1 || glass(O) || has != dry(O) || has >= per) : solid(O)) continue;
		int t = min(q, s == 1 ? FULL - all(O) : min(FULL - dry(O), max(per - has, 0)));
		more(O, s, t); q -= t; given(s, t);
		int over = all(O) - FULL;
		if (over > 0) { O.a.y -= over; w += over; }
		else if (y > g && w > 0) { t = min(w, -over); O.a.y += t; w -= t; }
		if (!same(O, O0)) put(h, i, O0, O);
	}
	if (w > 0) atomicAdd(air[1], w);
}

// Takes up to q units of the slots in `mask` out of the column: what stands and lies on it, then its upper 4
// blocks. A block with too little left is no ground any more: what is over it comes down.
void take(ivec2 c, int g, int mask, int q) {
	int col = c.x + p.n * c.y, deep = 0;
	for (int s = 0; s < NB; s++) if ((mask >> s & 1) == 1 && q > 0) {
		int t = min(q, ground[col * G + s]);
		ground[col * G + s] -= t; q -= t; given(s, -t);
	}
	for (int y = p.high - 1; y > 0 && q > 0 && deep < 4; y--) {
		ivec3 h = ivec3(c.x, y, c.y);
		int i = at(h);
		if (seen[i] == 0u) continue;
		U O = get(i), O0 = O;
		if (y <= g) deep++;
		ivec4 W = un(salt[i]);
		for (int s = 0; s < 4; s++) if ((mask >> (20 + s) & 1) == 1) { int t = min(q, W[s]); W[s] -= t; q -= t; given(20 + s, -t); }
		salt[i] = pk(W);
		int mine = 0;
		for (int s = 0; s < NB; s++) if ((mask >> s & 1) == 1) mine += part(O, s);
		if (mine == 0) continue;
		float f = min(float(q) / float(mine), 1.0);
		for (int s = 0; s < NB; s++) if ((mask >> s & 1) == 1) {
			int t = min(min(some(float(part(O, s)) * f), part(O, s)), q);
			more(O, s, -t); q -= t; given(s, -t);
		}
		if (!same(O, O0)) put(h, i, O0, O);
	}
	bool fell = false;
	for (int turn = 0; turn < 4; turn++) for (int y = 1; y < g; y++) {
		int i = at(ivec3(c.x, y, c.y)), j = at(ivec3(c.x, y + 1, c.y));
		U A = get(i), B = get(j);
		if (!solid(A) && solid(B)) { write(i, B); write(j, A); swap_(i, j); fell = true; }
	}
	int now = g;
	while (now > 0 && !solid(get(at(ivec3(c.x, now, c.y))))) now--;
	if (now != g) {
		ground[col * G + NB] = now;
		if (pl[col * S] != 0) pl[col * S + 1] = now;
	}
	if (fell || now != g) redrawn(c);
}

int high_at(ivec2 c) { c &= p.n - 1; return ground[(c.x + p.n * c.y) * G + NB]; }

// The upper 4 blocks of the ground become one mix. Nothing comes or goes.
void mix_up(ivec2 c, int g) {
	int n = 0, V[12];
	for (int s = 0; s < NB; s++) V[s] = 0;
	for (; n < 4 && g - n >= 1; n++) {
		U u = get(at(ivec3(c.x, g - n, c.y)));
		if (!solid(u) || glass(u)) break;
		for (int s = 0; s < NB; s++) V[s] += part(u, s);
	}
	if (n < 2) return;
	int next = 0;                                            // (who gets the units that are left over: each in turn, so no block is overfull)
	U R[4];
	for (int k = 0; k < 4; k++) R[k] = U(ivec4(0), ivec4(0), ivec4(0));
	for (int s = 0; s < NB; s++) {
		for (int k = 0; k < n; k++) more(R[k], s, V[s] / n);
		for (int k = 0; k < V[s] % n; k++) { more(R[next], s, 1); next = (next + 1) % n; }
	}
	for (int k = 0; k < n; k++) {
		ivec3 q = ivec3(c.x, g - k, c.y);
		int i = at(q);
		U was = get(i);
		if (!same(was, R[k])) put(q, i, was, R[k]);
	}
}

// The brush of the terrain editor, on the living planet.
void hand() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int what = ed[0], s = ed[1], col = c.x + p.n * c.y;
	float r = intBitsToFloat(ed[6]), much = intBitsToFloat(ed[7]);
	if (what == 6) {                                         // a gas
		if (col != 0) return;
		int v = int(much);
		if (v < 0) v = -min(-v, max(air[s], 0));
		atomicAdd(air[s], v); given(s, v);
		return;
	}
	vec2 d = abs(vec2(c) + 0.5 - vec2(intBitsToFloat(ed[4]), intBitsToFloat(ed[5])));
	d = min(d, float(p.n) - d);
	float far = length(d) / max(r, 0.71);
	if (far >= 1.0) return;
	start(uint(col), 13u);
	int g = ground[col * G + NB];
	if (what == 4 || what == 5) {                            // all this stroke is to bring here, or take, less what it did
		float slope = clamp(intBitsToFloat(ed[8]), 0.0, 1.0);
		int goal = int(round(much * (1.0 - slope * smoothstep(0.0, 1.0, far)))), did = int(owed[col]);
		if (goal <= did) return;
		owed[col] = float(goal);
		int per = ed[2] > 0 ? min(ed[2], FULL) : FULL;
		if (what == 5) take(c, g, ed[2], goal - did);
		else if (s == 22) steep_in(c, g, goal - did);
		else heap(c, g, s, goal - did, per, slope > 0.0 || did % per != 0);
		return;
	}
	float w = 1.0 - far * far;
	if (what == 7) { if (rnd() < much * w) mix_up(c, g); return; }
	w *= w;
	float by = 0.0;
	if (what == 0) by = much * w;
	else if (what == 1) by = -much * w;
	else {
		int o = ed[3];
		float to = what == 3 ? intBitsToFloat(ed[8]) - 1.0
				: 0.25 * float(high_at(c + ivec2(o, 0)) + high_at(c - ivec2(o, 0)) + high_at(c + ivec2(0, o)) + high_at(c - ivec2(0, o)));
		float off = to - float(g);
		if (abs(off) < 0.6) { owed[col] = 0.0; return; }
		by = off * min(much * (what == 3 ? min(w * 2.0, 1.0) : w), 1.0);
	}
	float v = owed[col] + by;
	for (int k = 0; k < 3 && abs(v) >= 1.0; k++) { lift(c, v > 0.0, g); v -= sign(v); }
	owed[col] = clamp(v, -1.0, 1.0);
}

// Steep ground slides: sand when it is more than 1 block higher than the next, soil more than 3. Rock
// stays, and so does what roots hold.
void slide() {
	if (int(gl_GlobalInvocationID.x) >= p.n / 2) return;
	ivec2 h = ivec2(gl_GlobalInvocationID.x * 2 + p.b, gl_GlobalInvocationID.y), l = h + ivec2(1, 0);
	if (p.a == 1) { h = h.yx; l = l.yx; }
	h &= p.n - 1; l &= p.n - 1;
	if (iced(h) || iced(l)) return;
	int gh = ground[(h.x + p.n * h.y) * G + NB], gl = ground[(l.x + p.n * l.y) * G + NB];
	if (abs(gh - gl) < 2) return;
	if (gh < gl) { ivec2 t = h; h = l; l = t; int k = gh; gh = gl; gl = k; }
	int ch = h.x + p.n * h.y, cl = l.x + p.n * l.y;
	if (pl[ch * S] != 0 || gh >= p.high - 1) return;
	ivec3 from = ivec3(h.x, gh, h.y), to = ivec3(l.x, gl + 1, l.y);
	int i = at(from), j = at(to);
	U T = get(i), O = get(j);
	int d = dry(T);
	bool sand = T.b.x * 4 > d * 3 && !one_rock();           // (else soil would be sand too)
	if (!solid(T) || solid(O) || (!sand && (d >= 95 || gh - gl < 4))) return;
	if (solid(get(at(from + ivec3(0, 1, 0)))) || !solid(get(at(to - ivec3(0, 1, 0))))) return;     // (it changed since)
	start(uint(ch), 11u);
	if (rnd() > (sand ? 0.15 : 0.03)) return;
	write(j, T); write(i, O); swap_(i, j);
	mark(to); mark(from);
	ground[ch * G + NB] = gh - 1;
	ground[cl * G + NB] = gl + 1;
}

// The heat inside: now and then the top of the sea floor goes down, melts, and comes up at a volcano as
// new rock and gases. And the volcano's gas burns in the air.
void volcano() {
	if (gl_LocalInvocationIndex != 0u || book[SAYS + 4] != 1) return;
	start(7u, 9u);
	int V[12];
	for (int k = 0; k < NB; k++) V[k] = 0;
	react(SMOKE, some(float(max(air[H2S], 0)) * 0.003), V);
	for (int k = 0; k < NB; k++) if (V[k] > 0) atomicAdd(air[k], V[k]);
	// It also melts the limestone it reaches, in the upper 4 blocks of the ground, anywhere: the more
	// there is, the more melts. Its gas comes out here.
	for (int t = some(p.f3 * 40.0); t > 0; t--) {
		ivec2 c = ivec2(rnd() * float(p.n), rnd() * float(p.n)) & (p.n - 1);
		ivec3 q = ivec3(c.x, max(ground[(c.x + p.n * c.y) * G + NB] - int(rnd() * 4.0), 0), c.y);
		int i = at(q);
		U M = get(i), M0 = M;
		if (!solid(M) || M.a.w == 0) continue;
		open_(M, V);
		react(MELT, FULL, V);
		M = close_(V);
		if (!same(M, M0)) put(q, i, M0, M);
	}
	if (rnd() > p.f3) return;
	ivec2 to = ivec2(0);
	int gt = 0;
	float low = 1e9;
	for (int k = 0; k < 12; k++) {                          // (where the cone lacks most)
		vec2 d = (vec2(rnd(), rnd()) + vec2(rnd(), rnd()) - 1.0) * 14.0;
		ivec2 c = (ivec2(p.a, p.b) + ivec2(round(d))) & (p.n - 1);
		int g = ground[(c.x + p.n * c.y) * G + NB];
		while (g < p.high - 1 && solid(get(at(ivec3(c.x, g + 1, c.y))))) g++;
		float v = float(g) + length(d) * 0.9;
		if (v < low) { low = v; to = c; gt = g; }
	}
	if (gt > p.high - 9) return;
	ivec2 deep = ivec2(-1);
	int most = -1;
	for (int k = 0; k < 24; k++) {
		ivec2 c = ivec2(rnd() * float(p.n), rnd() * float(p.n)) & (p.n - 1);
		int g = ground[(c.x + p.n * c.y) * G + NB];
		if (g < 3 || ground[(c.x + p.n * c.y) * G + NB + 1] < 50 || distance(vec2(c), vec2(to)) < 14.0) continue;
		U t = get(at(ivec3(c.x, g, c.y)));
		int v = t.a.w + t.b.w * 3 + t.a.x;                       // (what melts first: limestone, sulfide, old dead matter)
		if (solid(t) && !glass(t) && v > most) { most = v; deep = c; }
	}
	if (most >= 0) {
		ivec3 from = ivec3(deep.x, ground[(deep.x + p.n * deep.y) * G + NB], deep.y), up = ivec3(to.x, gt + 1, to.y);
		U M = get(at(from)), O = get(at(up));
		open_(M, V);
		react(MELT, FULL, V);
		react(FUME, FULL, V);
		react(USE, FULL, V);
		atomicAdd(air[1], V[1]); V[1] = 0;                       // steam
		atomicAdd(air[ACID], V[ACID]); V[ACID] = 0;
		write(at(up), close_(V)); mark(up);
		write(at(from), O); swap_(at(from), at(up)); mark(from);                        // (what was over the volcano fills the place: air, or water)
		atomicAdd(air[COUNT + RISE], 1);
	}
}

// The roots of the world's own plants, per patch: 4 x 4 columns, 4 blocks deep. Whole reactions of the planet, so its
// thirst: water the leaves could use (what they take is `damp`); it comes back as the water within the roots' reach, up to that.
// ask < 0, of water: the roots have too much ready, it goes back into the ground. drank: what went into bodies, to be counted.
// cycles count them: carbon is caught as in its own plants, nitrogen comes from ammonia first, then from nitrate.
// t units of water go into the ground of this column; what finds no room there lies on it.
void sink(ivec2 c, int t) {
	moved(DROP, t);
	for (int y = max(ground[(c.x + p.n * c.y) * G + NB], 0); y < p.high && t > 0; y++) {
		ivec3 b = ivec3(c.x, y, c.y);
		int i = at(b);
		U u = get(i), u0 = u;
		int v = min(t, FULL - all(u));
		if (v > 0) { u.a.y += v; t -= v; put(b, i, u0, u); }
	}
	steam(c, t);
}

void trade_roots() {
	int side = p.n / 4;
	ivec2 k = ivec2(gl_GlobalInvocationID.xy);
	if (k.x >= side || k.y >= side) return;
	int o = (k.x + side * k.y) * 16, wet = 0, deep = roots_[(k.x + side * k.y) * 16 + 12];
	float reach = 1.0 + 0.1 * float(roots_[o + 13]);
	start(uint(k.x + side * k.y), 11u);
	int got[4] = int[](0, 0, 0, 0), ask[4], give[4];
	for (int e = 0; e < 4; e++) { ask[e] = roots_[o + e]; give[e] = roots_[o + 4 + e]; roots_[o + e] = 0; roots_[o + 4 + e] = 0; }
	int first = int(rnd() * 16.0) & 15, land = 0;
	if (give[2] > 1) atomicAdd(air[COUNT + ROT], give[2] / 2);
	int mist = under_[p.n * p.n + k.x + side * k.y];
	steam(k * 4, mist); moved(DEAD_DRY, mist);
	moved(DROP, under_[p.n * p.n + side * side + k.x + side * k.y]);
	for (int q = 0; q < 16; q++) {                          // what died: spread over the patch
		int h = (first + q) & 15, left = 16 - q;
		ivec2 c = k * 4 + ivec2(h & 3, h >> 2);
		int col = c.x + p.n * c.y;
		if (ground[col * G + NB + 1] >= 20) wet |= 1 << h; else land++;
		if (under_[col] > 0) sink(c, under_[col]);
		int v = (give[0] + left - 1) / left; to_dead(col, 0, v); give[0] -= v;
		v = (deep + left - 1) / left; deep -= v;             // (dead roots: in the ground, down to where they reached)
		ivec3 rc = ivec3(c.x, ground[col * G + NB] - int(rnd() * reach), c.y);
		if (v > 0 && rc.y >= 1) {
			int i = at(rc);
			U u = get(i), u0 = u;
			if (solid(u) && !glass(u) && dry(u) + v <= 95) {
				int over = max(all(u) + v - FULL, 0);         // (it takes the place of water)
				u.a.y -= over; u.a.x += v; steam(c, over); moved(DRY_G, over);
				put(rc, i, u0, u);
				atomicAdd(air[COUNT + DIES], v);
				v = 0;
			}
		}
		to_dead(col, 0, v);
		v = (give[1] + left - 1) / left; to_dead(col, 1, v); give[1] -= v;
		v = (give[2] + left - 1) / left; to_dead(col, AMMONIA, v); give[2] -= v;
		v = (give[3] + left - 1) / left; give[3] -= v;
		if (v > 0) {                                         // (what plants made of rock is soft: water dissolves it)
			int i = at(ivec3(c.x, max(ground[col * G + NB], 0), c.y));
			ivec4 W = un(salt[i]);
			int t = get(i).a.y >= 5 ? min(v, 255 - W.w) : 0;
			W.w += t; salt[i] = pk(W);
			to_dead(col, 4, v - t);
		}
	}
	int fix = roots_[o + 11] > 0 ? some(p.part * float(land) / 4.0) : 0, fixed_ = 0;   // (four at a time)
	int melt = some(float(p.a) * 0.001 * float(land));
	int sugar = roots_[o + 8], damp = roots_[o + 9], gross = roots_[o + 10], made = 0, wetted = 0;
	int thirst = roots_[o + 14], found = 0;
	moved(DRINK, roots_[o + 15]);
	int spare = max(-ask[1], 0);
	ask[1] = max(ask[1], 0);
	for (int q = 0; q < 16 && spare > 0; q++) {
		int h = (first + q) & 15, left = 16 - q;
		ivec2 c = k * 4 + ivec2(h & 3, h >> 2);
		ivec3 b = ivec3(c.x, ground[(c.x + p.n * c.y) * G + NB], c.y);
		int i = at(b);
		U u = get(i), u0 = u;
		int t = b.y < 1 || !solid(u) || glass(u) ? 0 : clamp((spare + left - 1) / left, 0, FULL - all(u));
		if (t > 0) { u.a.y += t; spare -= t; put(b, i, u0, u); }
	}
	if (spare > 0) atomicAdd(ground[(k.x * 4 + p.n * k.y * 4) * G + 1], spare);      // (no room: it lies there, and dries)
	if (sugar < 0) {                                         // the living burnt it: CH2O + O2 -> CO2 + H2O, breathed out
		int t = from_air(12, -sugar);
		atomicAdd(air[13], t); atomicAdd(air[1], t); atomicAdd(air[COUNT + USE], t);
		made = -t; sugar = 0;
	}
	for (int d = 0; d < 4; d++) for (int q = 0; q < 16; q++) {
		if (ask[0] + ask[1] + ask[2] + ask[3] + sugar + damp <= 0 && found >= thirst) break;
		int h = (first + q * 5) & 15;
		ivec2 c = k * 4 + ivec2(h & 3, h >> 2);
		ivec3 b = ivec3(c.x, ground[(c.x + p.n * c.y) * G + NB] - d, c.y);
		if (b.y < 1) continue;
		int i = at(b);
		U u = get(i), u0 = u;
		if (!solid(u) || glass(u)) continue;
		int V[12];
		open_(u, V);
		ivec4 W = un(salt[i]);
		int keep = max((FULL - dry(u)) / 10, 1);             // (water it holds too tightly)
		found += max(V[1] - keep, 0);
		int part = 1 + (ask[0] + ask[1] + sugar + damp) / 8;  // (not all from one block)
		int t = min(ask[2], V[AMMONIA]);
		if (t > 0) { V[AMMONIA] -= t; got[2] += t; ask[2] -= t; atomicAdd(air[COUNT + EAT], some(float(t) * 0.5)); }
		t = min(min(ask[2], W.z), V[1] - keep);
		if (t > 0) {                                         // HNO3 + H2O -> NH3 + 2 O2
			W.z -= t; V[1] -= t; atomicAdd(air[12], 2 * t); got[2] += t; ask[2] -= t;
			atomicAdd(air[COUNT + FEED], some(float(t) * 0.5));
		}
		t = V[1] > keep ? min(ask[3], W.w) : 0;
		if (t > 0) { W.w -= t; got[3] += t; ask[3] -= t; }
		t = V[1] > keep ? min(min(ask[3], melt), min(V[4], 4)) : 0;   // acids of the roots dissolve rock
		if (t > 0) { V[4] -= t; melt -= t; got[3] += t; ask[3] -= t; }
		t = min(min(ask[1], part), V[1] - keep);
		if (t > 0) { V[1] -= t; got[1] += t; ask[1] -= t; }
		t = min(min(sugar, part), V[1] - keep);
		if (t > 0) { t = react(LIGHT, t, V); V[0] -= t; made += t; sugar -= t; }      // (the leaves have it)
		t = min(min(damp, part), V[1] - keep);
		if (t > 0) { V[1] -= t; steam(c, t); moved(LEAF, t); wetted += t; damp -= t; }
		t = min(min(ask[0], part), V[1] - keep);
		if (t > 0) { t = react(LIGHT, t, V); V[0] -= t; got[0] += t; ask[0] -= t; }
		if (ask[2] >= 4 && fix > 0 && V[1] - keep >= 6) {    // what lives on the roots takes it from the air, for sugar: the plants
			// burn as much of theirs when they take it (EvoPlanetLink), so this LIGHT and that burning are none
			t = min(min(fix, ask[2] / 4), (V[1] - keep) / 6);
			int s = react(LIGHT, 3 * t, V);
			int n = react(BUILD, s / 3, V);
			V[0] -= s - 3 * n; got[0] += s - 3 * n;
			V[AMMONIA] -= 4 * n; got[2] += 4 * n; ask[2] -= 4 * n; fix -= n; fixed_ += 4 * n;
			atomicAdd(air[COUNT + LIGHT], -3 * n); atomicAdd(air[COUNT + USE], -3 * n);
		}
		u = close_(V);
		if (!same(u, u0)) put(b, i, u0, u);
		salt[i] = pk(W);
	}
	for (int e = 0; e < 4; e++) roots_[o + e] = got[e];
	roots_[o + 8] = wet; roots_[o + 9] = made; roots_[o + 10] = wetted; roots_[o + 11] = fixed_; roots_[o + 14] = min(found, thirst);
	gross -= max(made, 0);                                   // (made and burnt again since: both count)
	if (gross > 0) { atomicAdd(air[COUNT + LIGHT], gross); atomicAdd(air[COUNT + USE], gross); }
}

void main() {
	here(ivec2(gl_GlobalInvocationID.xy) * (p.op == 16 ? 4 : 1));
	switch (p.op) {
		case 0: upright(); break;
		case 1: side(); break;
		case 2: columns(); break;
		case 3: life(); break;
		case 4: settle(); break;
		case 5: edit(); break;
		case 6: if (gl_LocalInvocationIndex == 0u) { for (int k = 20; k < 30; k++) air[k] = 0; air[32] = 0; air[33] = 0; air[34] = 0; } break;
		case 7: sow(); break;
		case 8: make(); break;
		case 9: volcano(); break;
		case 10: peek(); break;
		case 11: lay(); break;
		case 12: tally(); break;
		case 14: slide(); break;
		case 15: hand(); break;
		case 16: trade_roots(); break;
		case 17: moisten(); break;
		case 18: tidy(); break;
		case 19: whole(); break;
		case 20: blow(); break;
		case 21: drift(); break;
		case 22: cloud(); break;
		case 23: if (gl_LocalInvocationIndex == 0u) add_up(); break;
		case 24: puff(); break;
		case 25: halve(); break;
	}
}
"""

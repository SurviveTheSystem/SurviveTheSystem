class_name EvoGenesis
## From a few elements to a world, step by step (screen evo_genesis.tscn). On its own: the
## simulation doesn't use it.
##   1  elements: rolled within limits (one family each, FAMILIES), from a preset, or typed in
##   2  loops: reactions that go both ways. Down gives energy, by itself where it is hot enough; up
##      stores it, and needs sunlight (or life). The world's compounds: what its elements have
##      settled into, and what the loops make of that
##   3  the fill: how much of each compound a tile gets at the start (the world: EvoGenesisGpu)
##   4  life: each living thing its own ways up and down the loops (later)

const Chem := preload("res://evo/core/evo_chemistry.gd")
const Elements := preload("res://evo/core/evo_elements.gd")
const MOST := 60                               # elements: the bits of a number, one each
## name, what it is like, then least and most: weight, bonds, pull, strength, part of all atoms;
## then the elements of Earth like it, and what these make there
const FAMILIES := [
	["Light", "tiny, one bond: makes gases and seas", [1.0, 3.0], [1, 1], [2.0, 2.4], [380.0, 450.0], [0.15, 0.45],
			"hydrogen (H)", "water H₂O, hydrogen gas H₂"],
	["Taker", "pulls hard on electrons: burns the others", [14.0, 20.0], [2, 2], [3.4, 3.7], [200.0, 270.0], [0.35, 0.6],
			"oxygen (O)", "breathable air O₂, water H₂O, most rocks"],
	["Rock", "makes hard nets", [24.0, 36.0], [4, 4], [1.75, 2.1], [190.0, 240.0], [0.08, 0.2],
			"silicon (Si)", "sand and quartz SiO₂"],
	["Builder", "many bonds: complex molecules", [9.0, 15.0], [4, 4], [2.4, 2.8], [300.0, 380.0], [0.03, 0.15],
			"carbon (C)", "coal C, carbon dioxide CO₂, all living matter"],
	["Metal", "holds its electrons loosely: rock with the taker, metal alone", [24.0, 70.0], [2, 3], [0.9, 1.65], [180.0, 300.0], [0.08, 0.2],
			"iron (Fe), magnesium (Mg), aluminium (Al)", "rust and ore Fe₂O₃, iron Fe"],
	["Quiet", "strong bonds with itself: an air that hardly reacts", [13.0, 19.0], [3, 3], [2.9, 3.2], [270.0, 310.0], [0.04, 0.15],
			"nitrogen (N)", "most of the air N₂, ammonia NH₃"],
]
const LEAST := 3                               # elements: fewer make no ground
const FIRM := 900.0                            # K: rock must melt above this
const LOOPS := 3                               # if nothing else is asked
const THERE := 0.001                           # part of all atoms that counts as "there is some"
const YIELD := [40.0, 700.0]                   # kJ per unit made that light can store

var chem: RefCounted
var picked := PackedInt32Array()               # the compounds of the world, the heaviest first: slot -> compound
var used := PackedInt32Array()                 # its loops (their number in the chemistry: written downwards)
var can := PackedInt32Array()                  # all the loops there could be


static func of(c: RefCounted, loops := LOOPS) -> RefCounted:
	var g = new()
	g.chem = c
	g._find()
	g.choose(loops)
	return g


## Hydrogen, carbon, oxygen and silicon, with more carbon than Earth has (or one would hardly see it).
static func small_earth() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for x in Elements.REAL:
		var share: float = {"H": 0.17, "C": 0.02, "O": 0.59, "Si": 0.22}.get(x[0], 0.0)
		if share > 0.0:
			out.append({"name": x[0], "weight": x[1], "bonds": x[2], "pull": x[3], "strength": x[4], "share": share})
	return out


# --- 1: elements ----------------------------------------------------------------------------

## `count` elements, one per family, in the order of FAMILIES: not fully random. With more elements
## than families: heavier cousins with weaker bonds, as down a column of the periodic table.
static func roll(count: int, rng: RandomNumberGenerator) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k in clampi(count, LEAST, MOST):
		var f: Array = FAMILIES[k % FAMILIES.size()]
		var down := k / FAMILIES.size()
		out.append({"weight": snappedf(minf(rng.randf_range(f[2][0], f[2][1]) * pow(2.2, down), 250.0), 0.1),
				"bonds": rng.randi_range(f[3][0], f[3][1]), "pull": snappedf(rng.randf_range(f[4][0], f[4][1]), 0.01),
				"strength": roundf(rng.randf_range(f[5][0], f[5][1]) * pow(0.85, down)), "share": rng.randf_range(f[6][0], f[6][1]) * pow(0.4, down)})
	out.sort_custom(func(a, b): return a.weight < b.weight)
	var sum := 0.0
	for x in out:
		sum += x.share
	for k in out.size():
		out[k].name = char(65 + k % 26) + ("" if k < 26 else char(96 + k / 26))
		out[k].share /= sum
	return out


## Rolled again until the planet has a gas, a liquid, firm rock and enough loops, one of them with
## something a body can be made of (at most 40 times: then the one that had the most of these).
static func roll_world(count: int, rng: RandomNumberGenerator) -> RefCounted:
	var best: RefCounted
	var most := -1
	for turn in 40:
		var c := Chem.from_elements(roll(count, rng), kept(count))
		if Chem.halt:
			return c
		var g := of(c)
		var ok := int(rock(c) >= FIRM) + mini(g.can.size(), LOOPS) + int(not g.used.is_empty() and g.stores(g.used[0]))
		for x in c.checks(c.temperature).slice(0, 3):
			ok += 2 * int(x[1])
		if ok > most:
			most = ok
			best = c
		if ok == 8 + LOOPS:
			break
	return best


## Compounds looked for with this many elements: about one for each two of them.
static func kept(count: int) -> int:
	return maxi(Chem.KEEP, count + count * (count - 1) / 2)


## Where its most common solid melts, K (0: it has none).
static func rock(c: RefCounted) -> float:
	var best := {}
	for x in c.compounds:
		if x.share > 0.05 and c.state(x, c.temperature) == Chem.SOLID and (best.is_empty() or x.share > best.share):
			best = x
	return best.get("melts", 0.0)


## The family an element is in, or the closest one (its place in FAMILIES).
static func family(x: Dictionary) -> int:
	var best := 0
	var least := INF
	for k in FAMILIES.size():
		var f: Array = FAMILIES[k]
		var d := _away(x.pull, f[4]) / 0.5 + _away(x.bonds, f[3]) + _away(x.strength, f[5]) / 150.0 \
				+ _away(log(x.weight), [log(f[2][0]), log(f[2][1])])
		if d < least:
			least = d
			best = k
	return best


static func _away(v: float, lim: Array) -> float:
	return maxf(maxf(lim[0] - v, v - lim[1]), 0.0)


# --- 2: the loops ---------------------------------------------------------------------------

## Compounds on the low side of a loop (where it has given its energy), or on the high one.
func side(q: int, high: bool) -> Array:
	var c: Dictionary = chem.reactions[q].c
	return c.keys().filter(func(i): return (c[i] < 0) == high)


## What the elements have settled into: there from the start.
func settled() -> Dictionary:
	var out := {}
	for i in chem.compounds.size():
		if chem.compounds[i].share > THERE:
			out[i] = true
	return out


## All loops: up from what is there or what another loop makes, in the air or the sea, to something
## that keeps the energy (it would take over a year to go down by itself).
func _find() -> void:
	can.clear()
	var t: float = chem.temperature
	var left: Array = []
	for q in chem.reactions.size():
		var r: Dictionary = chem.reactions[q]
		var made := 0
		for i in side(q, true):
			made -= r.c[i]
		var per: float = r.gives / maxi(made, 1)
		if per > YIELD[0] and per < YIELD[1] and chem.speed(r, t) < 0.69 / Chem.YEAR \
				and side(q, false).all(func(i): return chem.state(chem.compounds[i], t) != Chem.SOLID):
			left.append(q)
	var have := settled()
	while true:
		var now := left.filter(func(q): return have.has_all(side(q, false)))
		if now.is_empty():
			return
		for q in now:
			can.append(q)
			for i in side(q, true):
				have[i] = true
		left = _without(left, now)


static func _without(a: Array, b: Array) -> Array:
	var out := {}
	for q in b:
		out[q] = true
	return a.filter(func(q): return not out.has(q))


## Whether a loop makes something a body can be made of: not a gas, around an element with 3 or 4 bonds.
func stores(q: int) -> bool:
	return side(q, true).any(func(i):
		var x: Dictionary = chem.compounds[i]
		return not x.crystal and chem.state(x, chem.temperature) != Chem.GAS \
				and Array(x.atoms).any(func(a): return int(chem.elements[a].bonds) >= 3))


## `count` loops: first one that can feed a body, then the simplest that bring something new.
func choose(count: int) -> void:
	used.clear()
	var there := settled()
	var have := there.duplicate()
	var in_ := {}
	while used.size() < mini(count, can.size()):
		var best := -1
		var least := INF
		for q in can:
			if in_.has(q) or not have.has_all(side(q, false)):
				continue
			var fresh := side(q, true).filter(func(i): return not have.has(i)).size()
			var v: float = chem.reactions[q].size + 3.0 * fresh + (100.0 if fresh == 0 else 0.0)
			v += 2.0 * side(q, false).filter(func(i): return not there.has(i)).size()
			if used.is_empty() and stores(q):
				v -= 50.0
			if v < least:
				least = v
				best = q
		if best < 0:
			break
		in_[best] = true
		used.append(best)
		for i in side(best, true):
			have[i] = true
	_take()


func toggle_loop(q: int, on: bool) -> void:
	var k := used.find(q)
	if on and k < 0:
		used.append(q)
	elif not on and k >= 0:
		used.remove_at(k)
	_take()


## The compounds that go with the loops.
func _take() -> void:
	var in_ := settled()
	for q in used:
		for i in chem.reactions[q].c:
			in_[i] = true
	var list := in_.keys()
	list.sort_custom(func(a, b): return chem.compounds[a].weight > chem.compounds[b].weight)
	picked = PackedInt32Array(list)


## What a unit of this compound gives when it goes down a loop of this world, kJ (0: nothing). The
## taker's part (the one that pulls the most) isn't counted: it is what the others burn with.
func stored(i: int) -> float:
	var out := 0.0
	for q in used:
		var up := side(q, true)
		if up.has(i) and (up.size() == 1 or not up.all(func(k): return _pull(k) <= _pull(i))):
			out = maxf(out, chem.reactions[q].gives / -chem.reactions[q].c[i])
	return out


func _pull(i: int) -> float:
	var v := 0.0
	for a in chem.compounds[i].atoms:
		v += chem.elements[a].pull
	return v / chem.compounds[i].atoms.size()


# --- 3: the fill ----------------------------------------------------------------------------

## Part of a tile's units per slot (sums to 1): what the elements have settled into.
func fill() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var sum := 0.0
	for i in picked:
		var x: Dictionary = chem.compounds[i]
		out.append(x.share / x.atoms.size() if x.share > THERE else 0.0)
		sum += out[-1]
	for s in out.size():
		out[s] /= sum
	return out


## Atoms of each element in these units (per slot).
func atoms(units: PackedInt64Array) -> PackedInt64Array:
	var out := PackedInt64Array()
	out.resize(chem.elements.size())
	for s in picked.size():
		for e in out.size():
			out[e] += units[s] * int(chem.compounds[picked[s]].n[e])
	return out

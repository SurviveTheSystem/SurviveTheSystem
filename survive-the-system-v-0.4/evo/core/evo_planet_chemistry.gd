class_name EvoPlanetChemistry
## What a small planet of a universe (EvoUniverse) holds, ready for the graphics card (EvoPlanetRulesGpu):
## which compounds, in what state at its temperature, and the reactions of life with them.
## On its own for now (screen evo_living_planet.tscn): the simulation doesn't use it.
##
##   slots     0-11: what blocks hold (store, sea, living matter, shell, rock, ore, six more);
##             12-19: gases, all in the one air of the planet
##   a unit    one molecule (of a crystal: one formula). In a block, any unit takes the same room
##   energy    counted in stores: what one unit of the store gives when it is used
##   earth()   Earth's ten cycles: water, carbon, oxygen, nitrogen, iron, calcium, silicon, sulfur,
##             phosphorus, rock. Its compounds and reactions are chosen, as Earth has them; their energies and
##             melting points are those measured on Earth (EARTH_IS), their hardness is worked out by EvoChemistry.
##             Its slots 20-23 are what water has dissolved
##             Iron sulfide is Fe2S3 there: with these bonds FeS2 (fool's gold) can't be
##   ASLEEP    the elements of an Earth that don't take part for now: none of their compounds is in its world, and
##             the reactions that need one don't happen. The lists still show them, in grey. Silicon is all of the
##             rock meanwhile (SiO2), and that rock doesn't move (ROCK_CYCLE). To wake one: take it out of ASLEEP
##             Without nitrogen, living matter is sugar too (plain): plants need carbon gas and water only

const Blocks := preload("res://evo/core/evo_blocks.gd")
const Universe := preload("res://evo/core/evo_universe.gd")
const Mat := preload("res://evo/core/evo_material.gd")
const Chem := preload("res://evo/core/evo_chemistry.gd")
enum { STORE, SEA, BODY, SHELL, ROCK, ORE }
enum { LIGHT, USE, BUILD, ROT, HARDEN, CRUMBLE, WEATHER, MELT, FUME, SMOKE, SINK, RUST,
		FEED, FREE, FLASH, DISSOLVE, CRUST, NITRIFY, EAT }     # the reactions of the planet (from FEED on: an Earth's only)
const DARK := 6                                # more slots, on an Earth: dark rock, sulfide, phosphate, acid
const SULFIDE := 7
const PHOSPHATE := 8
const ACID := 9
const AMMONIA := 10                            # it clings to the ground: water doesn't carry it, as it does nitrate
const GLASS := 11                              # obsidian: the planet's floor. No element is in it, nothing happens to it
const BLACK := 255 << 24                       # how a block of it looks (EvoBlocks)
const AIRY := 12                               # the first gas
const SLOTS := 20
const LOST := 20                               # the first of what is dissolved in water: carbon gas, calcium (with carbon), nitrate, silica.
const ALL := 24                                # It takes no room in a block, and moves with its water
const NITRATE := 22
const DOES := ["Catch light", "Use the store", "Fix nitrogen", "Rot makes ammonia", "Make shells", "Shells crumble",
		"Water wears dark rock", "Volcano: limestone melts", "Volcano: sulfide melts", "Volcano gas burns", "Mud buries sulfur", "Sulfide rusts",
		"Roots take nitrate", "Wet mud frees nitrogen", "Lightning", "Water takes limestone", "Limestone settles",
		"Ammonia becomes nitrate", "Plants use ammonia"]
const JOBS := ["store", "sea", "living matter", "shell", "rock", "ore"]
## Hydrogen, carbon, nitrogen, oxygen, silicon, iron, calcium, sulfur, phosphorus: as EvoElements.REAL;
## calcium and sulfur's strengths as measured, phosphorus's too
const EARTH := [["H", 1.0, 1, 2.2, 436.0], ["C", 12.0, 4, 2.55, 346.0], ["N", 14.0, 3, 3.2, 295.0],
		["O", 16.0, 2, 3.44, 239.0], ["Si", 28.1, 4, 1.9, 222.0], ["Fe", 55.8, 3, 1.83, 275.0],
		["Ca", 40.1, 2, 1.0, 105.0], ["S", 32.1, 2, 2.58, 265.0], ["P", 31.0, 3, 2.19, 201.0]]
## Per slot: its atoms (as in EARTH), once all are awake; and for now
const EARTH_OWN := [[2, 1, 0, 1], [2, 0, 0, 1], [5, 2, 1, 2], [0, 1, 0, 3, 0, 0, 1], [0, 0, 0, 2, 1], [0, 0, 0, 3, 0, 2],
		[0, 0, 0, 3, 1, 0, 1], [0, 0, 0, 0, 0, 2, 0, 3], [0, 0, 0, 4, 0, 1, 0, 0, 1], [0, 0, 0, 2, 0, 0, 0, 1], [3, 0, 1], [],
		[0, 0, 0, 2], [0, 1, 0, 2], [0, 0, 2], [2, 0, 0, 0, 0, 0, 0, 1], [], [], [], [],
		[0, 1, 0, 2], [2, 2, 0, 6, 0, 0, 1], [1, 0, 1, 3], [0, 0, 0, 2, 1]]
static var EARTH_HAS := _has()
## Per slot, as measured on Earth: melts (K), boils or falls apart (K), heat of making it from its elements
## (kJ/mol). EvoChemistry's own numbers are near, not equal (its water boils at 281 K): they only say how much a
## changed element changes these. Sugar is counted per carbon; living matter is an amino acid (glycine),
## and ammonia is in water, as the ground holds it
const EARTH_IS := {0: [419.0, 520.0, -212.0], 1: [273.15, 373.15, -285.8], 2: [506.0, 560.0, -528.0], 3: [1612.0, 1900.0, -1207.0],
		4: [1986.0, 3223.0, -911.0], 5: [1838.0, 3300.0, -824.0], 6: [1813.0, 3200.0, -1634.0], 7: [1450.0, 2100.0, -280.0],
		8: [1520.0, 2300.0, -1297.0], 9: [200.8, 263.1, -296.8], 10: [195.4, 239.8, -80.3], 12: [54.4, 90.2, 0.0], 13: [194.6, 194.7, -393.5],
		14: [63.2, 77.4, 0.0], 15: [187.7, 212.9, -20.6], 21: [373.0, 1100.0, -1926.8], 22: [231.6, 356.0, -207.4]}
const ASLEEP: PackedInt32Array = [2, 5, 6, 7, 8]   # nitrogen, iron, calcium, sulfur, phosphorus (as in EARTH)
const VOLCANOES := false                       # asleep too: nothing brings the sea floor back up. true wakes them
const ROCK_CYCLE := false                      # asleep too, the silicon cycle: rock stays where it is, water neither carries nor dissolves it. true wakes it
const LATER := "Not used for now: it comes back later"
const SAME := {20: 13, 23: 4}                  # dissolved, they are still the compound of this slot
## Names, and the bonds of those EvoChemistry can't find by itself: atoms in the order of EARTH, [atom, atom, order]
const EARTH_NAMES := {0: "CH₂O", 2: "C₂H₅NO₂", 10: "NH₃", 21: "Ca(HCO₃)₂", 22: "HNO₃"}
const LINKS := {2: [[0, 7, 1], [1, 7, 1], [5, 7, 1], [2, 5, 1], [3, 5, 1], [5, 6, 1], [6, 8, 2], [6, 9, 1], [4, 9, 1]],
		21: [[2, 4, 2], [2, 5, 1], [2, 6, 1], [0, 5, 1], [6, 10, 1], [3, 7, 2], [3, 8, 1], [3, 9, 1], [1, 8, 1], [9, 10, 1]],
		22: [[0, 2, 1], [1, 2, 1], [1, 3, 2], [1, 4, 1]]}
## Per reaction: slot -> units made (< 0: used)
const EARTH_DOES := [{13: -1, 1: -1, 0: 1, 12: 1}, {0: -1, 12: -1, 13: 1, 1: 1}, {14: -2, 0: -3, 1: -3, 10: 4, 13: 3}, {2: -2, 12: -3, 10: 2, 13: 4, 1: 2},
		{6: -1, 13: -1, 3: 1, 4: 1}, {}, {6: -1, 20: -2, 1: -1, 21: 1, 23: 1}, {3: -1, 4: -1, 6: 1, 13: 1},
		{7: -1, 1: -3, 5: 1, 15: 3}, {15: -2, 12: -3, 9: 2, 1: 2}, {5: -2, 9: -6, 0: -9, 7: 2, 13: 9, 1: 9}, {7: -2, 12: -9, 5: 2, 9: 6},
		{22: -2, 0: -4, 2: 2, 12: 3}, {22: -4, 0: -5, 14: 2, 13: 5, 1: 7}, {14: -2, 12: -5, 1: -2, 22: 4},
		{3: -1, 20: -1, 1: -1, 21: 1}, {21: -1, 3: 1, 20: 1, 1: 1},
		{10: -1, 12: -2, 22: 1, 1: 1}, {10: -2, 0: -4, 12: -1, 2: 2, 1: 2}]
## Units per block at the start (slots 0-8: store, sea, living matter, shell, rock, ore, dark rock,
## sulfide, phosphate): soil, rich soil, sand, rock, ore; then the sea
const EARTH_GROUND := [[0, 12, 0, 0, 45, 10, 22, 0, 1], [0, 17, 0, 0, 40, 10, 21, 0, 1], [0, 4, 0, 3, 63, 3, 5, 2, 0],
		[0, 1, 0, 0, 60, 6, 30, 3, 0], [0, 1, 0, 0, 19, 60, 0, 20, 0], [0, 100]]
const MUCH := 3000000                          # units in the air at the start: what life takes
const LITTLE := 300000                         # what life must make: the gas one breathes
const VAPOUR := 200000
const USUAL_AIR := {1: VAPOUR, 12: LITTLE, 13: MUCH, 14: MUCH}      # an Earth's, per slot
const CARBON := 13                             # its gas that keeps the warmth in
const USUAL := 288.0                           # K: an Earth, 15 °C
const WOOD := 9.0                              # how strong the store makes a plant: it is its wood, not loose sugar
const AIR_HOLDS := 0.1                         # units of water a tile of air (1 m3) holds at most, at USUAL
const HOLDS_K := 10.0                          # K more: it holds twice as much
const SETTLES := 800000                        # units of carbon gas left in the air once life has taken its part: with these it is as warm as it says
const WARMTH := 3.0                            # K more for twice as much of it

var uni: RefCounted
var t := 0.0
var slots := PackedInt32Array()                # per slot: a compound, -1: none
var recipes: Array = []                        # per reaction: {} or r, back
var frozen := false                            # the sea is ice
var life := false
var melts := 0.0                               # K, the sea (ten)
var boils := 0.0
var why := ""                                  # there can't be life
var breath := -1                               # slot of the gas that is breathed, -1: none
var energies := PackedFloat32Array()           # per reaction, in stores: > 0 given
var hard := PackedFloat32Array()               # of store, sea, living matter, shell (0-10)
var air := PackedInt32Array()                  # units at the start, per slot
var share := 1.0                               # of the ground of a 256 x 256 m planet: units of gas mean as much more (EvoLand.share)
const NEAR := 0.5                              # `far` at least, and at most
const FAR := 2.0
const SUN_TIP := "1: as Earth. Nearer: hotter, farther: colder"
var far := 1.0                                 # from its sun, 1: where it is `t` once the air has settled
var without := PackedInt32Array()              # elements (as in EARTH) taken out of all its ground
var ten := false                               # Earth's ten cycles

static var _worked := {}                       # per slot of an Earth: [melts, boils, energy] as EvoChemistry has them


static func of(u: RefCounted, temp: float) -> RefCounted:
	var s = new()
	s.uni = u
	s.t = temp
	s._sort()
	return s


## Earth's ten cycles, at temp K.
static func earth(temp: float, elements := []) -> RefCounted:
	var s = new()
	s.t = temp
	s.ten = true
	var c := Chem.new()
	for k in EARTH.size():
		var e: Array = EARTH[k]
		var x := {"name": e[0], "weight": e[1], "bonds": e[2], "pull": e[3], "strength": e[4]}
		if not elements.is_empty():                  # (changed ones: EvoEarths)
			x = elements[k].duplicate()
		x["share"] = 1.0 / EARTH.size()
		c.elements.append(x)
	c.temperature = temp
	s.uni = Universe.new()
	s.uni.chem = c
	s.uni.world = c
	s.slots.resize(ALL)
	s.slots.fill(-1)
	if _worked.is_empty() and not elements.is_empty():
		earth(USUAL)
	var worked := {}
	for k in EARTH_IS:
		var x := _compound_of(c, k)
		worked[k] = [x.melts, x.boils, x.energy]
		var was: Array = _worked.get(k, worked[k])
		x.melts = EARTH_IS[k][0] * x.melts / was[0]
		x.boils = EARTH_IS[k][1] * x.boils / was[1]
		x.heat = -EARTH_IS[k][2] + x.energy - was[2]
		s.slots[k] = c.compounds.size()
		c.compounds.append(x)
	for k in SAME:
		s.slots[k] = s.slots[SAME[k]]
	if _worked.is_empty():
		_worked = worked
	for x in EARTH_DOES:
		var r := {}
		if not x.is_empty():
			r = {"c": {}, "gives": 0.0}
			for k in x:
				r.c[s.slots[k]] = x[k]
				r.gives += x[k] * float(c.compounds[s.slots[k]].heat)
		s.recipes.append({"r": r, "back": false} if not r.is_empty() else {})
	var sea: int = c.state(c.compounds[s.slots[SEA]], temp)
	s.frozen = sea == Chem.SOLID
	s.melts = c.compounds[s.slots[SEA]].melts
	s.boils = c.compounds[s.slots[SEA]].boils
	s.life = sea == Chem.LIQUID and c.state(c.compounds[s.slots[BODY]], temp) != Chem.GAS
	if not s.life:
		s.why = "%s is frozen" % s.name_of(SEA) if s.frozen else ("nothing is liquid" if sea == Chem.GAS else "%s is a gas" % s.name_of(BODY))
		s.recipes[LIGHT] = {}                        # (then nothing lives, rots or weathers either)
	s._numbers(c)
	if plain():                                     # (last: the grey lists show the reactions with the real one)
		s.slots[BODY] = s.slots[STORE]
	return s


## Whether living matter is sugar, for now: nitrogen is asleep.
static func plain() -> bool:
	return ASLEEP.has(2)


static func _has() -> Array:
	var out := EARTH_OWN.duplicate()
	if plain():
		out[BODY] = out[STORE]
	return out


## The compound of slot k of an Earth, by EvoChemistry's rules.
static func _compound_of(c: RefCounted, k: int) -> Dictionary:
	var n := PackedInt32Array(EARTH_OWN[k])
	n.resize(EARTH.size())
	var x: Dictionary = c._compound(n) if not LINKS.has(k) else {}
	if x.is_empty():                                # (its bonds are given, or don't fit any more: elements were changed)
		var atoms := PackedInt32Array()
		var weight := 0.0
		var mask := 0
		for e in n.size():
			for i in n[e]:
				atoms.append(e)
				weight += c.elements[e].weight
				mask |= 1 << e
		var links: Array = LINKS.get(k, [])
		if links.is_empty():
			for i in atoms.size() - 1:
				links.append([i, i + 1, 1])
		var energy := 0.0
		for l in links:
			energy += c.bond(atoms[l[0]], atoms[l[1]], l[2])
		x = {"n": n, "atoms": atoms, "links": links, "crystal": false, "energy": energy, "weight": weight, "mask": mask,
				"pure": false, "polar": c._polar(atoms, links), "share": 0.0, "form": 0.0, "name": c.formula(n)}
		x.boils = 14.0 * pow(weight, 0.6) + 115.0 * x.polar
		x.melts = 0.75 * x.boils
	x.name = EARTH_NAMES.get(k, x.name)
	return x


## How well plants live at k kelvins, 0 to 1: from where water melts to 50 K more, best in between.
func lives(k: float) -> float:
	return clampf(minf((k - melts) / 12.0, (minf(melts + 50.0, boils) - k) / 10.0), 0.0, 1.0)


## K: with this much carbon gas in the air. `t` is with SETTLES: before life takes the gas it is warmer.
func warm(units_: int) -> float:
	var units := units_ / share
	return t / sqrt(far) + WARMTH * log((maxf(units, 0.0) + 5000.0) / (SETTLES + 5000.0)) / log(2.0)


func _sort() -> void:
	slots.resize(SLOTS)
	slots.fill(-1)
	var w: RefCounted = uni.world
	var list: Array = uni.list
	var works: Array = uni.on(w, t)
	for k in DOES.size():
		recipes.append({})
	# The sea: the most common thing that is, or could be, liquid
	var sea := -1
	for i in w.compounds.size():
		var c: Dictionary = w.compounds[i]
		if not c.crystal and w.state(c, t) != Chem.GAS and c.share > Universe.LEAST and (sea < 0 or c.share > w.compounds[sea].share):
			sea = i
	slots[SEA] = sea
	frozen = sea >= 0 and w.state(w.compounds[sea], t) == Chem.SOLID
	why = _no_life(works, sea)
	life = why == ""
	if life:
		slots[STORE] = list[Universe.LIGHT].main
		slots[BODY] = list[Universe.BODY].main
		for x in [[LIGHT, Universe.LIGHT], [USE, Universe.USE], [BUILD, Universe.BODY], [ROT, Universe.ROT]]:
			recipes[x[0]] = list[x[1]]
	var solids: Array = []
	for i in w.compounds.size():
		if w.compounds[i].share > Universe.LEAST and w.state(w.compounds[i], t) == Chem.SOLID and not slots.has(i):
			solids.append(i)
	solids.sort_custom(func(a, b): return w.compounds[a].share > w.compounds[b].share)
	var h: Dictionary = list[Universe.ROCK]
	if life and works[Universe.ROCK][0] == Universe.YES and not slots.has(h.main) and w.state(w.compounds[h.main], t) != Chem.GAS:
		var from: Array = h.r.c.keys().filter(func(i): return (h.r.c[i] < 0) != h.back and solids.has(i))
		if from.size() == 1:                          # (one solid, and what the roots drink)
			slots[SHELL] = h.main
			slots[ORE] = from[0]
			recipes[HARDEN] = h
			if uni.energy(Universe.ROCK) < 0.0:
				recipes[CRUMBLE] = {"r": h.r, "back": not h.back}
	for i in solids:
		if slots[ROCK] < 0 and not slots.has(i):
			slots[ROCK] = i
	if slots[ORE] < 0:                             # no shells: the ore of the metal, or the second rock
		var m: Dictionary = list[Universe.METAL]
		for i in solids:
			if not slots.has(i) and (slots[ORE] < 0 or (not m.is_empty() and not m.r.is_empty() and m.r.c.has(i))):
				slots[ORE] = i
	if slots[ROCK] < 0:
		slots[ROCK] = slots[ORE]
		slots[ORE] = -1
	# The rest of what the reactions need, then the gases found there
	for k in recipes.size():
		if not recipes[k].is_empty():
			for i in recipes[k].r.c:
				if not _place(i):
					recipes[k] = {}
					if k <= ROT:
						life = false
						why = "too many compounds for one planet"
					break
	for i in w.compounds.size():
		if w.compounds[i].share > Universe.LEAST and w.state(w.compounds[i], t) == Chem.GAS:
			_place(i)
	_numbers(w)


func _no_life(works: Array, sea: int) -> String:
	var list: Array = uni.list
	for k in [Universe.LIGHT, Universe.BODY]:
		if list[k].is_empty():
			return "\"%s\" isn't possible in this universe" % Universe.ROLES[k][0]
		if works[k][0] != Universe.YES:
			return works[k][1].trim_prefix("no life: ")
		if uni.world.state(uni.world.compounds[list[k].main], t) == Chem.GAS:
			return "%s is a gas" % uni.world.compounds[list[k].main].name
	if sea in [list[Universe.LIGHT].main, list[Universe.BODY].main] or list[Universe.LIGHT].main == list[Universe.BODY].main:
		return "living matter would be the sea itself"
	return ""


## A slot for this compound; false if they are all taken.
func _place(i: int) -> bool:
	if slots.has(i):
		return true
	var gas: bool = uni.world.state(uni.world.compounds[i], t) == Chem.GAS
	for s in range(AIRY, SLOTS) if gas else range(6, AIRY):
		if slots[s] < 0:
			slots[s] = i
			return true
	return false


func _numbers(w: RefCounted) -> void:
	energies.resize(DOES.size())
	var one := 1.0
	if life:
		var x: Dictionary = recipes[USE]
		one = (-x.r.gives if x.back else x.r.gives) / absi(x.r.c[slots[STORE]])
	for k in energies.size():
		var x: Dictionary = recipes[k]
		energies[k] = 0.0 if x.is_empty() else (-x.r.gives if x.back else x.r.gives) / one
	for s in 4:
		hard.append(Mat.of(w, slots[s]).hard if slots[s] >= 0 else 0.0)
	air.resize(SLOTS)
	if ten:
		air[AIRY] = LITTLE
		air[AIRY + 1] = MUCH
		air[AIRY + 2] = 0 if asleep(AIRY + 2) else MUCH
		breath = AIRY if life else -1
		if not frozen:
			air[SEA] = VAPOUR
		return
	var sum := 0.0
	for s in range(AIRY, SLOTS):
		if slots[s] >= 0:
			sum += w.compounds[slots[s]].share / w.compounds[slots[s]].atoms.size()
	for s in range(AIRY, SLOTS):
		if slots[s] < 0:
			continue
		var c: Dictionary = w.compounds[slots[s]]
		air[s] = int(MUCH * c.share / c.atoms.size() / maxf(sum, 1e-9))
		if life:
			if amount(USE, s) < 0:
				air[s] = LITTLE
				breath = s
			elif amount(LIGHT, s) < 0 or amount(BUILD, s) < 0:
				air[s] = MUCH
	if slots[SEA] >= 0 and not frozen:
		air[SEA] = VAPOUR


## How many units of a slot reaction k makes (< 0: uses).
func amount(k: int, s: int) -> int:
	if recipes[k].is_empty() or s >= slots.size() or slots[s] < 0:
		return 0
	if ten:                                         # (two slots may be the same compound)
		return EARTH_DOES[k].get(s, 0)
	var v: int = recipes[k].r.c.get(slots[s], 0)
	return -v if recipes[k].back else v


func name_of(s: int) -> String:
	return uni.world.compounds[slots[s]].name if s < slots.size() and slots[s] >= 0 else ""


func equation(k: int) -> String:
	return uni.chem.equation(recipes[k].r, recipes[k].back) if not recipes[k].is_empty() else ""


## What the ground is made of at the start, per kind of EvoBlocks (soil, rich, sand, rock, coal), then
## the sea: units per slot. Nothing has lived there: bare ground, and ore where the others have coal.
## EARTH_GROUND without the compounds that have these elements: what is left takes their place; obsidian
## if nothing is left of the rock.
static func grounds(no: PackedInt32Array) -> Array:
	var out: Array = []
	no = no + ASLEEP
	for x in EARTH_GROUND:
		var u := PackedInt32Array(x)
		u.resize(AIRY)
		out.append(u)
	if no.is_empty():
		return out
	for k in [3, 0, 1, 2, 4, 5]:                   # (the rock first: it fills in where nothing is left)
		var u: PackedInt32Array = out[k]
		var full := 0
		var left := 0
		for s in AIRY:
			full += u[s] if s != SEA else 0
			if has_any(s, no):
				u[s] = 0
			left += u[s] if s != SEA else 0
		if full > 0:
			var from: PackedInt32Array = u if left > 0 else out[3]
			var all := 0
			for s in AIRY:
				all += from[s] if s != SEA else 0
			if all == 0 or from[GLASS] > 0:
				out[k] = glass()
				continue
			var sum := 0
			var most := 0
			var v := PackedInt32Array()
			v.resize(AIRY)
			for s in AIRY:
				if s != SEA:
					v[s] = from[s] * full / all
					sum += v[s]
					if v[s] > v[most]:
						most = s
			v[most] += full - sum
			v[SEA] = u[SEA]
			u = v
		out[k] = u
	return out


static func glass() -> PackedInt32Array:
	var u := PackedInt32Array()
	u.resize(AIRY)
	u[GLASS] = Blocks.FULL
	return u


## Whether the compound of this slot of an Earth is of an element that is asleep.
static func asleep(s: int) -> bool:
	return has_any(s, ASLEEP)


## ...or compound i of its list.
func waits(i: int) -> bool:
	return ten and Array(ASLEEP).any(func(e): return uni.world.compounds[i].n[e] > 0)


## Whether reaction k of an Earth needs or makes such a compound: it doesn't happen.
static func idle(k: int) -> bool:
	return EARTH_DOES[k].keys().any(func(s): return asleep(s))


static func has_any(s: int, no: PackedInt32Array) -> bool:
	if s < EARTH_HAS.size():
		for e in no:
			if e < EARTH_HAS[s].size() and EARTH_HAS[s][e] > 0:
				return true
	return false


func ground() -> Array:
	var out: Array = []
	if ten:
		for u: PackedInt32Array in grounds(without):
			if uni.world.state(uni.world.compounds[slots[SEA]], t) == Chem.GAS:
				u[SEA] = 0
			for k in out.size():                     # (two that look the same: one kind)
				if seen(out[k]) == seen(u):
					u = out[k].duplicate()
					break
			out.append(u)
		return out
	for x in [[60, 17, 13], [50, 22, 18], [74, 2, 4], [99, 0, 1], [19, 80, 1], [0, 0, 100]]:
		var u := PackedInt32Array()
		u.resize(AIRY)
		u[ROCK] = x[0]
		u[ORE if slots[ORE] >= 0 else ROCK] += x[1]
		if slots[SEA] >= 0:
			u[SEA] = x[2]
		if slots[ROCK] < 0:
			u[ROCK] = 0
		out.append(u)
	return out


## Units of slots 0-11 as a block that is drawn and walked on (EvoBlocks's four bytes): store, sea,
## living matter (+ 64: much shell, + 128: ore), all the rest. (As the shader's see().)
func seen(u: PackedInt32Array) -> int:
	if ten and u[GLASS] * 2 > Blocks.FULL:
		return Blocks.pack(0, u[SEA], 0, 255)
	var w := u[SHELL]
	for s in range(4, AIRY):
		w += u[s]
	var z := mini(u[BODY], 63)
	if u[STORE] + u[BODY] + w < Blocks.SOLID:
		var ice: bool = frozen and u[STORE] + u[SEA] + u[BODY] + w >= Blocks.SOLID
		return Blocks.pack(250, 250, 250, 250) if ice else Blocks.pack(u[STORE], u[SEA], z, w)
	return Blocks.pack(u[STORE], u[SEA], z + (64 if u[SHELL] * 4 > w else 0) + (128 if (u[ORE] + (u[SULFIDE] if ten else 0)) * 5 > w * 2 else 0), w)


## Units of water a tile of air holds at temperature k. The nearer to it, the slower water dries.
static func holds(k: float) -> float:
	return AIR_HOLDS * pow(2.0, (k - USUAL) / HOLDS_K)


## All that for the shader: see `book` there.
func book() -> PackedByteArray:
	var out := StreamPeerBuffer.new()
	for k in DOES.size():
		for s in ALL:
			out.put_32(0 if ten and idle(k) else amount(k, s))
	for k in energies.size():
		out.put_float(0.0 if ten and idle(k) else energies[k])
	for s in hard.size():
		out.put_float(WOOD if ten and s == STORE else hard[s])
	var gas := 0                                   # the gas light needs, 0: none
	for s in range(AIRY, SLOTS):
		if amount(LIGHT, s) < 0:
			gas = s
	for v in [int(not recipes[HARDEN].is_empty() and not (ten and idle(HARDEN))), DARK if ten else ORE, gas, PHOSPHATE if ten and not asleep(PHOSPHATE) else 0, int(ten and life), int(ten), int(ten and asleep(DARK)) * (1 if ROCK_CYCLE else 2), int(ten and plain())]:
		out.put_32(v)
	for u in ground():
		for v in u:
			out.put_32(v)
	for u in ground():
		out.put_32(seen(u))
	for s in AIRY:                                 # how hard each is: what wears slowly
		out.put_float(Mat.of(uni.world, slots[s]).hard if slots[s] >= 0 else 0.0)
	return out.data_array


## Atoms of each element in these units.
func atoms(units: PackedInt64Array) -> PackedInt64Array:
	var out := PackedInt64Array()
	out.resize(uni.chem.elements.size())
	for s in mini(units.size(), slots.size()):
		if slots[s] >= 0:
			for e in out.size():
				out[e] += units[s] * int(uni.world.compounds[slots[s]].n[e])
	return out

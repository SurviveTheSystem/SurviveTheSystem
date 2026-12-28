class_name EvoSpheres
## The four spheres: air, water, soil and rock, what they pass on to each other, and simple
## test plants (sow): no individuals, just a mass of plants per cell. Built from a chemistry (EvoChemistry) and a land (EvoTerrain). On its own for now
## (screen evo_spheres.tscn): the simulation doesn't use it.
##
##   stores   AIR and SEA: one tank each. RIVER (dissolved in the water of the ground and the
##            rivers), SOIL, ROCK: one per 4 x 4 m cell
##   flows    rock -> soil (weathering), soil -> river (washing out), river -> sea, sea -> rock
##            (sediment), soil and sea -> air (gases), air -> soil and sea (rain, dust), now
##            and then a volcano (deep rock -> air and the soil around), and rock pushed up
##            (each element back to where the land had it: or all would end under the sea)
##   water    counted apart, in m over a cell: vapour, ground and rivers, sea
##
##   plants   grow (x e every GROW s) until they cover the cell (FULL), each element taken from
##            the soil under them in fixed proportions (recipe): the scarcest one stops them.
##            They die (renewal: a plant's life) and rot: back to the soil
##
##   compounds (metabolic, before setup) the stores hold compounds instead of elements, and life
##            is three kinds that live from reactions (_reactions_of_life picks them from the
##            chemistry). All bodies are made of one compound, the fuel:
##              light users   what the air and soil hold + light -> fuel + waste
##              breathers     fuel (dead bodies) + waste -> back, and energy: part of what they
##                            eat becomes their body
##              rock eaters   a reaction that gives energy pays for making fuel without light.
##                            Its food comes from the heat below: volcanoes and warm springs
##                            split compounds (and from the light users' waste, if it burns that)
##
## What sets the speeds: RENEW, how long each store takes to replace what it holds (total /
## what leaves per second). Each store loses dt x k / (1 + dt x k) per step, with k = 1 / that
## time: never below 0, and the same balance with small or big steps.
## Matter is conserved: every flow takes from one store what it gives to another.

const YEAR := 120.0                            # s
const CELL := 4.0                              # m
const EVERY := {"fast": 1.0, "soil": 1.6, "rock": 10.0}   # s between two updates (x coarse)
enum { AIR, RIVER, SEA, SOIL, ROCK, PLANTS, DEAD }
const STORES := ["Air", "Rivers", "Sea", "Soil", "Rock", "Plants", "Dead matter"]
const RENEW := [2.0 * YEAR, 0.1 * YEAR, 10.0 * YEAR, 5.0 * YEAR, 200.0 * YEAR,
		5.0 * YEAR, YEAR / 6.0]               # (the lab's: 600 s at aging speed 0.8; rule decay_rate)
const GROW := 10.0                             # s for plants to grow x e, with all they need
const FULL := 8.0                              # plants per m² when they cover it (Tall_tree: 96 on 12.6 m²)
const ROOTS := 10.0                            # s for roots to take most of what the soil holds
const SEEDS := 0.01                            # sown: part of a full cover
enum { LIGHT, BREATHE, EAT }
const LIVES := ["Light users", "Breathers", "Rock eaters"]
const LIFE_FULL := [8.0, 2.0, 2.0]             # most of each per m²
const LIFE_GROW := [10.0, 10.0, 15.0]          # s to grow x e with all they need
const LIFE_LONG := [5.0 * YEAR, 1.0 * YEAR, 2.0 * YEAR]   # how long they live
const KEPT := 0.4                              # part of what a breather eats that becomes its body
const USED := 0.3                              # part of a rock eater's energy that makes fuel
const SPREAD := 0.02                           # part of the young that land anywhere
const SPLIT := 0.3                             # part of what comes up hot that the heat has split
const SPRINGS := 0.001 / YEAR                  # part of all rock that warm springs bring up, per s
const RECIPES := ["By the chemistry", "Equal parts", "Like the planet"]
const VAPOUR := 0.1 * YEAR                     # the vapour's own renewal
const LAND_EVAP := 0.4 * YEAR                  # the ground's water back to the air
const UPLIFT := 20.0 * YEAR                    # rock is pushed up again
const VOLCANO_SIZE := 0.005                    # part of all rock, each time
const WATER := 2.0                             # m of water, spread over the world
enum { WEATHER, WASH, RUNOFF, SEDIMENT, SOIL_GAS, SEA_GAS, RAIN_SOIL, RAIN_SEA, LAVA_AIR, LAVA_SOIL,
		UPTAKE, DEATH, DECAY, FROM_AIR, TO_AIR, TO_SOIL }
const FLOWS := ["weathering", "washing out", "river to sea", "sediment", "gas from soil", "gas from sea",
		"rain on land", "rain on sea", "volcano to air", "volcano to soil",
		"uptake", "death", "decay", "from the air", "to the air", "to the soil"]
const FROM := [ROCK, SOIL, RIVER, SEA, SOIL, SEA, AIR, AIR, ROCK, ROCK, SOIL, PLANTS, DEAD, AIR, PLANTS, PLANTS]
const TO := [SOIL, RIVER, SEA, ROCK, AIR, AIR, SOIL, SEA, AIR, SOIL, PLANTS, DEAD, SOIL, PLANTS, AIR, SOIL]

var N := 6                                     # what is counted: elements, or compounds (kinds)
var metabolic := false                         # count compounds, three kinds of life (before setup)
var kinds := PackedInt32Array()                # metabolic: the compounds counted (their number in the chemistry)
var names: Array[String] = []                  # of what is counted
var part_of := PackedFloat64Array()            # the planet's part of each
var chem: RefCounted
var land: RefCounted
var n := 50                                    # cells per side
var time := 0.0                                # s
var volcano_every := 20.0 * YEAR               # on average (before setup)
var summer := 8.0                              # K, summer above the mean (before setup)
var matter := 1000.0                           # per m² of world, all elements (before setup)
var recipe := 0                                # what plants are made of: RECIPES (before the first sow)
var coarse := 1.0                              # x the time between updates (1: as planned)
var gas := PackedFloat64Array()                # per element: part of it found in gases (at most 0.9)
var mobile := PackedFloat64Array()             # per element: how easily soil lets it go (about 1)

var air := PackedFloat64Array()                # N
var sea := PackedFloat64Array()                # N
var river := PackedFloat64Array()              # N per cell
var soil := PackedFloat64Array()               # N per cell
var rock := PackedFloat64Array()               # N per cell
var plants := PackedFloat64Array()             # per cell, all elements (in the proportions comp)
var dead := PackedFloat64Array()               # per cell, the same
var comp := PackedFloat64Array()               # part of each element in plants (sums to 1)
var limit := PackedInt32Array()                # per cell: the element that stops its plants (N: space; -1: none there)
var sown_at := -1.0                            # s; < 0: never
var vapour := 0.0                              # m x cells
var sea_water := 0.0                           # m x cells
var ground := PackedFloat64Array()             # m, per cell

var flow := PackedFloat64Array()               # N per flow: moved since the last sample
var history: Array[Dictionary] = []            # once a year: t, stores (N per store), flow (N per flow, per s), water
var volcanoes: Array[Dictionary] = []          # t, cell

var _home := PackedFloat64Array()              # N per cell: its part of each element's rock (sums to 1)
var light := 1.0                               # x Earth's: how fast light users grow (before setup)
var sown := [true, true, true]                 # the kinds of life sow() sows
var body := -1                                 # the fuel: what bodies are made of (-1: no light users here)
var makes := {}                                # the light reaction, per atom of fuel: kind -> amount (< 0 used, > 0 made)
var burns := {}                                # the rock eaters' reaction, per atom used
var eats := {}                                 # both together: a rock eater's whole life, per atom of fuel
var makes_text := ""
var burns_text := ""
var makes_needs := 0.0                         # kJ/mol, as written
var burns_gives := 0.0
var breathers := PackedFloat64Array()          # per cell
var eaters := PackedFloat64Array()             # per cell
var air_before := PackedFloat64Array()         # the air just before life
var _quota := PackedFloat64Array()             # what each cell may take from the air this step
var _in_rivers := PackedFloat64Array()         # N: what the rivers hold now,
var _river_mean := PackedFloat64Array()        # and x time, since the last sample
var _order := PackedInt32Array()               # land cells, each before the one it drains to
var _to := PackedInt32Array()
var _is_sea := PackedByteArray()
var _seas := 0                                 # sea cells
var _w_rock := PackedFloat64Array()            # per cell, about 1: how fast its rock breaks up,
var _w_soil := PackedFloat64Array()            # its soil washes out,
var _w_rain := PackedFloat64Array()            # and how much rain it gets
var _river_k := 1.0
var _year_mean := 1.0                          # of what the seasons change in the weathering
var _due := {}
var _last := {}
var _next_volcano := INF
var _next_sample := YEAR
var _last_sample := 0.0
var _high := PackedInt32Array()                # where volcanoes open
var _rng := RandomNumberGenerator.new()


## c: an EvoChemistry. l: an EvoTerrain made with CELL-sized cells (land_params) and this chemistry.
func setup(c: RefCounted, l: RefCounted) -> void:
	chem = c
	land = l
	n = land.n
	_count()
	_rng.seed = hash("spheres %d %d" % [chem.seed_value, int(land.p.seed)])
	_traits()
	_places()
	_year_mean = 0.0
	for k in 48:
		_year_mean += pow(2.0, summer * sin(TAU * k / 48.0) / 10.0) / 48.0
	# A new planet: all its matter in the rock, all its water in the sea
	air.resize(N)
	sea.resize(N)
	river.resize(n * n * N)
	soil.resize(n * n * N)
	rock.resize(n * n * N)
	ground.resize(n * n)
	plants.resize(n * n)
	dead.resize(n * n)
	breathers.resize(n * n)
	eaters.resize(n * n)
	limit.resize(n * n)
	limit.fill(-1)
	flow.resize(FLOWS.size() * N)
	_in_rivers.resize(N)
	_river_mean.resize(N)
	_home.resize(n * n * N)
	var all := PackedFloat64Array()
	all.resize(N)
	for i in n * n:
		var part: PackedFloat64Array = _rock_parts(i)
		for e in N:
			rock[i * N + e] = matter * CELL * CELL * part[e]
			all[e] += part[e]
	for i in n * n:
		for e in N:
			# (not in the rock at the start, made later by life: pushed up everywhere the same)
			_home[i * N + e] = rock[i * N + e] / (matter * CELL * CELL * all[e]) if all[e] > 1e-12 else 1.0 / (n * n)
	sea_water = WATER * n * n
	for k in EVERY:
		_due[k] = _gap(k)
		_last[k] = 0.0
	_next_volcano = _rng.randf_range(0.5, 1.5) * volcano_every
	_sample()


## The land's params: its cells are the simulation's soil cells, its sea at the temperature
## of the chemistry (its main liquid must be one).
static func land_params(params: Dictionary, c: RefCounted) -> Dictionary:
	var out := params.duplicate()
	out.n = int(float(params.get("size", 200.0)) / CELL)
	out.sea_temp = c.temperature
	return out


## What is counted: the elements, or each compound that is there or that life can make.
func _count() -> void:
	names.clear()
	part_of.clear()
	kinds.clear()
	if not metabolic:
		N = chem.elements.size()
		for el in chem.elements:
			names.append(str(el.name))
			part_of.append(el.share)
		return
	var need := _reactions_of_life()
	for c in chem.compounds.size():
		if chem.compounds[c].share > 1e-6 or need.has(c):
			kinds.append(c)
			names.append(str(chem.compounds[c].name))
			part_of.append(chem.compounds[c].share)
	N = kinds.size()
	var by := func(r: Dictionary) -> Dictionary:   # (compound numbers -> kinds)
		var out := {}
		for c in r:
			out[kinds.find(c)] = r[c]
		return out
	makes = by.call(makes)
	burns = by.call(burns)
	body = kinds.find(body) if body >= 0 else -1
	eats = {}
	if body >= 0 and not burns.is_empty():
		eats = makes.duplicate()
		for c in burns:
			eats[c] = eats.get(c, 0.0) + burns[c] * _per_fuel
		for c in eats.keys():
			if absf(eats[c]) < 1e-9:
				eats.erase(c)


var _per_fuel := 0.0                            # atoms a rock eater burns per atom of fuel made


## Picks the reactions life lives from. Returns the compounds they need (as keys).
func _reactions_of_life() -> Dictionary:
	var t: float = chem.temperature
	var need := {}
	makes = {}
	burns = {}
	body = -1
	# Light: pushes a reaction back up. Its fuel holds a body builder (3 or 4 bonds) and isn't a
	# gas; best if the rest leaves as a gas, and if what it starts from is common
	var best := -INF
	var pick := {}
	for r in chem.light_reactions(t):
		var common := INF
		for c in r.c:
			if r.c[c] > 0:
				common = minf(common, chem.compounds[c].share)
		for f in r.c:
			if r.c[f] > 0:
				continue
			var x: Dictionary = chem.compounds[f]
			var builds := false
			for e in x.n.size():
				builds = builds or (x.n[e] > 0 and int(chem.elements[e].bonds) >= 3)
			if not builds or chem.state(x, t) == 2:
				continue
			var score: float = log(common) - 0.15 * r.size - (3.0 if x.share > 0.01 else 0.0)
			for c in r.c:
				if r.c[c] < 0 and c != f and chem.state(chem.compounds[c], t) != 2:
					score -= 2.0
			if score > best:
				best = score
				pick = r
				body = f
	if pick.is_empty():
		return need
	var per: float = -pick.c[body] * chem.compounds[body].atoms.size()
	for c in pick.c:
		makes[c] = -pick.c[c] * chem.compounds[c].atoms.size() / per
		need[c] = true
	makes_text = chem.equation(pick, true)
	makes_needs = pick.gives
	# Rock eaters: another reaction that gives energy, too slow by itself. What it makes is
	# common (so the heat below splits much of it back), and it doesn't use the fuel
	best = -INF
	var burn := {}
	for r in chem.reactions:
		if r == pick or r.c.has(body) or chem.speed(r, t) > 0.69 / chem.YEAR:
			continue
		var common := INF
		var atoms := 0.0
		for c in r.c:
			if r.c[c] > 0:
				common = minf(common, chem.compounds[c].share)
				atoms += r.c[c] * chem.compounds[c].atoms.size()
		if common < 0.001 or r.gives / atoms < 10.0:
			continue
		var score: float = log(common) + 0.5 * log(r.gives / atoms) - 0.15 * r.size
		if score > best:
			best = score
			burn = r
	if not burn.is_empty():
		var atoms := 0.0
		for c in burn.c:
			if burn.c[c] > 0:
				atoms += burn.c[c] * chem.compounds[c].atoms.size()
		for c in burn.c:
			burns[c] = burn.c[c] * chem.compounds[c].atoms.size() / atoms
			need[c] = true
		burns_text = chem.equation(burn)
		burns_gives = burn.gives
		_per_fuel = (pick.gives / per) / (USED * burn.gives / atoms)
	return need


## A cell's rock at the start: part of each element or compound.
func _rock_parts(i: int) -> PackedFloat64Array:
	if not metabolic:
		return land.elements_at(i)
	var r: PackedFloat64Array = land.rock_at(i)
	var out := PackedFloat64Array()
	for c in kinds:
		out.append(r[c])
	return out


## What the chemistry says of each element: how much of it is in gases (these go to the air),
## how much in solids (these wash out slowly).
func _traits() -> void:
	gas.resize(N)
	mobile.resize(N)
	var solid := PackedFloat64Array()
	solid.resize(N)
	for k in kinds.size():                         # (a compound: all gas, or a liquid that dries a little, or solid)
		var s: int = chem.state(chem.compounds[kinds[k]], chem.temperature)
		gas[k] = [0.0, 0.2, 0.9][s]
		solid[k] = float(s == 0)
	for c in chem.compounds if not metabolic else []:
		var s: int = chem.state(c, chem.temperature)
		for e in N:
			var part: float = c.share * c.n[e] / c.atoms.size() / maxf(chem.elements[e].share, 1e-9)
			if s == 2:
				gas[e] += part
			elif s == 0:
				solid[e] += part
	var sum := 0.0
	for e in N:
		gas[e] = clampf(gas[e], 0.0, 0.9)
		mobile[e] = 1.0 - 0.7 * clampf(solid[e], 0.0, 1.0)
		sum += part_of[e] / mobile[e]
	for e in N:                                   # (their mean renewal: RENEW's)
		mobile[e] *= sum


func _places() -> void:
	var m := n * n
	_to = land.drains_to
	_is_sea.resize(m)
	_w_rock.resize(m)
	_w_soil.resize(m)
	_w_rain.resize(m)
	_order.clear()
	var passed := 0.0                             # land cells a drop goes through, on average
	var rocks := 0.0
	var rains := 0.0
	var top := maxf(float(land.p.relief), 0.1)
	_seas = 0
	for q in range(m - 1, -1, -1):
		var i: int = land._order[q]
		_is_sea[i] = int(land.is_sea(i) or _to[i] == i)
		_w_rain[i] = 1.0 + maxf(land.height[i], 0.0) / top      # (more rain on the heights)
		rains += _w_rain[i]
		if _is_sea[i]:
			_seas += 1
			continue
		_order.append(i)
		passed += land.flow[i] * m
		# Rock breaks up faster where it is warm (x 2 per 10 K) and wet
		_w_rock[i] = pow(2.0, (land.temp[i] - float(land.p.sea_temp)) / 10.0) * (0.5 + land.wet[i])
		rocks += _w_rock[i]
		# Soil washes out faster where it is steep and wet
		_w_soil[i] = clampf((0.3 + land.steep[i]) * (0.3 + land.wet[i]), 0.1, 2.0)
	var lands := maxi(_order.size(), 1)
	_river_k = (passed / lands) / RENEW[RIVER]    # (per cell: a drop's whole way takes RENEW)
	var stay := 0.0                               # (its soil comes from its rock and from the rain)
	var fed := 0.0
	for i in m:
		_w_rain[i] /= rains                        # (sums to 1)
		_w_rock[i] *= m / maxf(rocks, 1e-9)        # (mean 1 over all the world's rock)
		if not _is_sea[i]:
			fed += 0.5 * _w_rock[i] / m + 0.5 * _w_rain[i]
			stay += (0.5 * _w_rock[i] / m + 0.5 * _w_rain[i]) / _w_soil[i]
	for i in m:
		_w_soil[i] *= stay / maxf(fed, 1e-9)
	var by := Array(_order)
	by.sort_custom(func(a, b): return land.height[a] > land.height[b])
	_high = land.vents if not land.vents.is_empty() else PackedInt32Array(by.slice(0, maxi(by.size() / 50, 1)))


# --- Time -----------------------------------------------------------------------------------

## Goes to the next update, whichever comes first.
func step() -> void:
	var what := ""
	for k in _due:
		if what == "" or _due[k] < _due[what]:
			what = k
	time = _due[what]
	var dt: float = time - _last[what]
	_last[what] = time
	_due[what] = time + _gap(what)
	match what:
		"fast": _fast(dt)
		"soil":
			_soil(dt)
			if sown_at >= 0.0:
				if metabolic:
					_live(dt)
				else:
					_grow(dt)
			if not burns.is_empty():
				_springs(dt)
		"rock": _rock(dt)
	if time >= _next_volcano:
		erupt()
		_next_volcano = time - log(maxf(_rng.randf(), 1e-6)) * volcano_every
	if time >= _next_sample:
		_sample()
		_next_sample += YEAR


func _gap(what: String) -> float:               # (at most a quarter of a year: the seasons count)
	return maxf(minf(EVERY[what] * coarse, YEAR / 4.0), EVERY[what])


func season() -> float:                         # -1 mid-winter .. 1 mid-summer
	return sin(TAU * time / YEAR)


## Air, water and sea.
func _fast(dt: float) -> void:
	var m := n * n
	# Evaporation, then rain
	var warm := 1.0 + 0.4 * season()
	var x := dt * warm / RENEW[SEA]
	var up := sea_water * x / (1.0 + x)
	sea_water -= up
	vapour += up
	x = dt / VAPOUR
	var rain := vapour * x / (1.0 + x)
	vapour -= rain
	# What the air loses with the rain
	x = dt / RENEW[AIR]
	var down := PackedFloat64Array()
	for e in N:
		var v := air[e] * x / (1.0 + x)
		air[e] -= v
		down.append(v)
	var on_land := 0.0
	# From the heights to the sea, in one pass
	x = dt * _river_k
	var run := x / (1.0 + x)
	x = dt * warm / LAND_EVAP
	var dry := x / (1.0 + x)
	var ran := PackedFloat64Array()
	ran.resize(N)
	for i in _order:
		var w := _w_rain[i]
		on_land += w
		var to := _to[i]
		var g := ground[i] + rain * w
		var up_g := g * dry
		vapour += up_g
		g -= up_g
		var out := g * run
		ground[i] = g - out
		var o := i * N
		if _is_sea[to]:
			sea_water += out
			for e in N:
				var v := river[o + e] * run
				river[o + e] -= v
				ran[e] += v
		else:
			ground[to] += out
			var t := to * N
			for e in N:
				var v := river[o + e] * run
				river[o + e] -= v
				river[t + e] += v
		for e in N:
			soil[o + e] += down[e] * w
	sea_water += rain * (1.0 - on_land)
	# The sea gives its gases back, and lets the rest sink to the rock under it
	x = dt / RENEW[SEA]
	for e in N:
		var on_sea := down[e] * (1.0 - on_land)
		sea[e] += on_sea + ran[e]
		_in_rivers[e] -= ran[e]
		_river_mean[e] += _in_rivers[e] * dt
		var out := sea[e] * x / (1.0 + x)
		sea[e] -= out
		var g := out * gas[e]
		air[e] += g
		var each := (out - g) / maxi(_seas, 1)
		for i in m:
			if _is_sea[i]:
				rock[i * N + e] += each
		flow[RAIN_SOIL * N + e] += down[e] * on_land
		flow[RAIN_SEA * N + e] += on_sea
		flow[RUNOFF * N + e] += ran[e]
		flow[SEA_GAS * N + e] += g
		flow[SEDIMENT * N + e] += out - g


## The soil gives gases to the air, the rest to the water.
func _soil(dt: float) -> void:
	for e in N:
		var k := dt * mobile[e] / RENEW[SOIL]
		var g := gas[e] * 0.5
		var sum := 0.0
		for i in _order:
			var x := k * _w_soil[i]
			var o := i * N + e
			var out := soil[o] * x / (1.0 + x)
			soil[o] -= out
			river[o] += out * (1.0 - g)
			sum += out
		air[e] += sum * g
		_in_rivers[e] += sum * (1.0 - g)
		flow[SOIL_GAS * N + e] += sum * g
		flow[WASH * N + e] += sum * (1.0 - g)


## Rock breaks up into soil; what sank to the sea floor is slowly pushed up where it came from.
func _rock(dt: float) -> void:
	var m := n * n
	var k := dt / RENEW[ROCK] * pow(2.0, summer * season() / 10.0) / _year_mean
	var u := dt / UPLIFT
	u = u / (1.0 + u)
	for e in N:
		var sum := 0.0
		var all := 0.0
		for i in _order:
			var x := k * _w_rock[i]
			var o := i * N + e
			var out := rock[o] * x / (1.0 + x)
			rock[o] -= out
			soil[o] += out
			sum += out
		for i in m:
			all += rock[i * N + e]
		for i in m:
			var o := i * N + e
			rock[o] += (all * _home[o] - rock[o]) * u
		flow[WEATHER * N + e] += sum


## A volcano: a part of all deep rock comes up; its gases to the air, the rest on the soil
## around (or in the sea).
func erupt() -> void:
	var at := _high[_rng.randi_range(0, _high.size() - 1)]
	var near := PackedInt32Array()
	for z in range(-4, 5):
		for x in range(-4, 5):
			var i := posmod(at % n + x, n) + n * posmod(at / n + z, n)
			if x * x + z * z <= 16 and not _is_sea[i]:
				near.append(i)
	if near.is_empty():
		near.append(_order[-1])                      # (it stands in the sea: the last shore)
	_come_up(near, VOLCANO_SIZE)
	volcanoes.append({"t": time, "cell": at})


# --- Plants ---------------------------------------------------------------------------------

## Seeds everywhere on land, made of the soil under them.
func sow() -> void:
	if metabolic:
		_sow_life()
		return
	if sown_at < 0.0:
		_recipe()
		sown_at = time
	for i in _order:
		_feed(i, SEEDS * FULL * CELL * CELL, 1.0)


## All plants die (and rot).
func kill() -> void:
	if metabolic:
		if body >= 0 and sown_at >= 0.0:
			for i in _order:
				var all := plants[i] + breathers[i] + eaters[i]
				dead[i] += all
				flow[DEATH * N + body] += all
				plants[i] = 0.0
				breathers[i] = 0.0
				eaters[i] = 0.0
				limit[i] = -1
		return
	for i in _order:
		for e in N:
			flow[DEATH * N + e] += plants[i] * comp[e]
		dead[i] += plants[i]
		plants[i] = 0.0
		limit[i] = -1


## By the chemistry: mostly elements that can build a body (3 or 4 bonds) and move (found in
## a gas or a liquid), some of those that only move, little of the rest.
func _recipe() -> void:
	comp.resize(N)
	var sum := 0.0
	for e in N:
		var moves := 0.0
		for c in chem.compounds:
			if c.n[e] > 0 and c.share > 0.001 and chem.state(c, chem.temperature) != 0:
				moves = 1.0
		comp[e] = 1.0
		if recipe == 0:
			comp[e] = (8.0 if int(chem.elements[e].bonds) >= 3 else 4.0) if moves > 0.0 else 1.0
		elif recipe == 2:
			comp[e] = chem.elements[e].share
		sum += comp[e]
	for e in N:
		comp[e] /= sum


## Plants of cell i take up to `want` from its soil (at most this part of each element).
func _feed(i: int, want: float, part: float) -> void:
	var o := i * N
	var can := want
	var by := N
	for e in N:
		var most := soil[o + e] * part / comp[e]
		if most < can:
			can = most
			by = e
	limit[i] = by
	plants[i] += can
	for e in N:
		var v := can * comp[e]
		soil[o + e] -= v
		flow[UPTAKE * N + e] += v


func _grow(dt: float) -> void:
	var full := FULL * CELL * CELL
	var slow := exp(-dt / GROW)
	var x := dt / RENEW[PLANTS]
	var die := x / (1.0 + x)
	x = dt / RENEW[DEAD]
	var rot := x / (1.0 + x)
	x = dt / ROOTS
	var part := x / (1.0 + x)
	var died := 0.0
	var rotted := 0.0
	for i in _order:
		var b := plants[i]
		if b > 1e-9:
			_feed(i, full / (1.0 + (full / b - 1.0) * slow) - b, part)
			var d := plants[i] * die
			plants[i] -= d
			dead[i] += d
			died += d
		if dead[i] > 0.0:
			var r := dead[i] * rot
			dead[i] -= r
			rotted += r
			for e in N:
				soil[i * N + e] += r * comp[e]
	for e in N:
		flow[DEATH * N + e] += died * comp[e]
		flow[DECAY * N + e] += rotted * comp[e]


# --- Three kinds of life ----------------------------------------------------------------------

func _sow_life() -> void:
	if body < 0:
		return
	if sown_at < 0.0:
		sown_at = time
		air_before = air.duplicate()
		comp.resize(N)
		comp.fill(0.0)
		comp[body] = 1.0
	_open_air(1.0)
	var all := [plants, breathers, eaters]
	for i in _order:                               # (their seeds: fuel made from what is there)
		for k in 3:
			if sown[k] and (k != EAT or not eats.is_empty()):
				all[k][i] += _react(i, makes, SEEDS * LIFE_FULL[k] * CELL * CELL, 1.0)


## What each cell may take from the air this step: the same for all, this part of it in total.
func _open_air(part: float) -> void:
	_left_for = -1
	_quota.resize(N)
	for c in N:
		_quota[c] = air[c] * part / _order.size()


## Runs a reaction (amounts per atom of fuel; the fuel itself is left to the caller) in cell i,
## up to `want`: takes from the air's quota, then from the soil (at most `part` of it); what it
## makes goes to the air if a gas, else to the soil. Returns how much.
func _react(i: int, r: Dictionary, want: float, part: float) -> float:
	var o := i * N
	var can := want
	_stop = N
	for c in r:
		if r[c] < 0.0 and c != body:
			var most: float = (_left[c] + soil[o + c] * part) / -r[c] if _left_for == i else (_quota[c] + soil[o + c] * part) / -r[c]
			if most < can:
				can = most
				_stop = c
	if can <= 0.0:
		return 0.0
	if _left_for != i:
		_left = _quota.duplicate()
		_left_for = i
	for c in r:
		if c == body:
			continue
		var v: float = r[c] * can
		if v < 0.0:
			var a := minf(_left[c], -v)
			_left[c] -= a
			air[c] -= a
			soil[o + c] = maxf(soil[o + c] + v + a, 0.0)
			flow[FROM_AIR * N + c] += a
			flow[UPTAKE * N + c] += -v - a
		elif gas[c] > 0.5:
			air[c] += v
			flow[TO_AIR * N + c] += v
		else:
			soil[o + c] += v
			flow[TO_SOIL * N + c] += v
	return can


var _stop := 0                                  # what stopped the last reaction (N: nothing)
var _left := PackedFloat64Array()               # of the air's quota, for cell _left_for
var _left_for := -1


func _live(dt: float) -> void:
	if body < 0:
		return
	var x := dt / ROOTS
	var part := x / (1.0 + x)
	_open_air(part)
	var back := {}                                 # breathing: the light reaction the other way
	for c in makes:
		back[c] = -makes[c]
	var all := [plants, breathers, eaters]
	var young := [0.0, 0.0, 0.0]
	var slow: Array = []
	var die: Array = []
	for k in 3:
		slow.append(exp(-dt / LIFE_GROW[k] * (clampf(light, 0.1, 2.0) if k == LIGHT else 1.0)))
		x = dt / LIFE_LONG[k]
		die.append(x / (1.0 + x))
	x = dt / RENEW[DEAD]
	var rot := x / (1.0 + x)
	var died := 0.0
	var rotted := 0.0
	var eaten := 0.0
	var burnt := 0.0
	for i in _order:
		for k in 3:
			var b: float = all[k][i]
			if b < 1e-9:
				if k == LIGHT:
					limit[i] = -1
				continue
			var full: float = LIFE_FULL[k] * CELL * CELL
			var want := maxf(full / (1.0 + (full / b - 1.0) * slow[k]) - b, 0.0)
			var got := 0.0
			if k == LIGHT:
				got = _react(i, makes, want, part)
				limit[i] = _stop
			elif k == EAT:
				got = _react(i, eats, want, part)
			else:
				# Eats fuel from the soil: burns a part, keeps the rest
				var food := minf(want / KEPT, soil[i * N + body] * part)
				var burn := _react(i, back, food * (1.0 - KEPT), part)
				food = burn / (1.0 - KEPT)
				soil[i * N + body] -= food
				got = food - burn
				eaten += food
				burnt += burn
			var out := got * SPREAD
			young[k] += out
			b += got - out
			var d: float = b * die[k]
			all[k][i] = b - d
			dead[i] += d
			died += d
		var r := dead[i] * rot
		dead[i] -= r
		soil[i * N + body] += r
		rotted += r
	for k in 3:
		for i in _order:
			all[k][i] += young[k] / _order.size()
	flow[DEATH * N + body] += died
	flow[DECAY * N + body] += rotted
	flow[UPTAKE * N + body] += eaten


## Warm springs, where the volcanoes are: a little deep rock comes up all the time.
func _springs(dt: float) -> void:
	var on_land := PackedInt32Array()
	for at in _high:
		if not _is_sea[at]:
			on_land.append(at)
	if on_land.is_empty():
		on_land.append(_order[-1])                   # (a shore: every volcano stands in the sea)
	_come_up(on_land, SPRINGS * dt)


## A part of all deep rock comes up on these cells: gases to the air, the rest to the soil (the
## heat has split some of it: food for rock eaters).
func _come_up(cells: PackedInt32Array, part: float) -> void:
	var m := n * n
	var up := PackedFloat64Array()
	for e in N:
		var sum := 0.0
		for i in m:
			var v := rock[i * N + e] * part
			rock[i * N + e] -= v
			sum += v
		up.append(sum)
	var can := INF
	for c in burns:
		if burns[c] > 0.0:
			can = minf(can, up[c] / burns[c])
	if can < INF:
		for c in burns:
			up[c] = maxf(up[c] - burns[c] * can * SPLIT, 0.0)
	for e in N:
		air[e] += up[e] * gas[e]
		var rest := up[e] * (1.0 - gas[e])
		for i in cells:
			soil[i * N + e] += rest / cells.size()
		flow[LAVA_AIR * N + e] += up[e] * gas[e]
		flow[LAVA_SOIL * N + e] += rest


## How much of each kind of life there is, per m² of land.
func life() -> PackedFloat64Array:
	var out := PackedFloat64Array([0.0, 0.0, 0.0])
	for i in _order:
		out[0] += plants[i]
		out[1] += breathers[i]
		out[2] += eaters[i]
	for k in 3:
		out[k] /= _order.size() * CELL * CELL
	return out


## Part of a full cover the plants reach, and the part of the land each limit stops (N: space).
func plant_facts() -> Dictionary:
	var out := {"cover": 0.0, "limits": PackedFloat64Array()}
	out.limits.resize(N + 1)
	for i in _order:
		out.cover += plants[i] / (FULL * CELL * CELL * _order.size())
		if limit[i] >= 0:
			out.limits[limit[i]] += 1.0 / _order.size()
	return out


# --- Reading it -----------------------------------------------------------------------------

## What each store holds now, N per store.
func totals() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(STORES.size() * N)
	for e in N:
		out[AIR * N + e] = air[e]
		out[SEA * N + e] = sea[e]
	for i in n * n:
		for e in N:
			var o := i * N + e
			out[RIVER * N + e] += river[o]
			out[SOIL * N + e] += soil[o]
			out[ROCK * N + e] += rock[o]
			if sown_at >= 0.0:
				out[PLANTS * N + e] += (plants[i] + breathers[i] + eaters[i]) * comp[e]
				out[DEAD * N + e] += dead[i] * comp[e]
	return out


func water() -> PackedFloat64Array:              # vapour, ground and rivers, sea (m x cells)
	var g := 0.0
	for v in ground:
		g += v
	return PackedFloat64Array([vapour, g, sea_water])


func _sample() -> void:
	var span := maxf(time - _last_sample, 1e-9)
	var f := flow.duplicate()
	for k in f.size():
		f[k] /= span
	# (the rivers empty within weeks: their mean over the year, not what they hold today)
	var s := totals()
	for e in N:
		s[RIVER * N + e] = _river_mean[e] / span
	_river_mean.fill(0.0)
	history.append({"t": time, "stores": s, "flow": f, "water": water(), "life": life()})
	flow.fill(0.0)
	_last_sample = time


## Mean over the last `years` samples, ending `ago` samples back: {stores, flow}, of one
## element (e) or all of them (-1).
func mean(e: int, years: int, ago := 0) -> Dictionary:
	var s := PackedFloat64Array()
	var f := PackedFloat64Array()
	s.resize(STORES.size())
	f.resize(FLOWS.size())
	var last := history.size() - ago
	var first := maxi(last - years, 1 if last > 1 else 0)
	for q in range(first, last):
		for x in N:
			if e < 0 or e == x:
				for k in s.size():
					s[k] += history[q].stores[k * N + x] / (last - first)
				for k in f.size():
					f[k] += history[q].flow[k * N + x] / (last - first)
	return {"stores": s, "flow": f}


## How long each store takes to replace what it holds (s), measured.
func renewal(e: int, years: int) -> PackedFloat64Array:
	var m := mean(e, years)
	var out := PackedFloat64Array()
	for k in STORES.size():
		var lost := 0.0
		for q in FLOWS.size():
			if FROM[q] == k:
				lost += m.flow[q]
		out.append(m.stores[k] / lost if lost > 1e-12 else INF)
	return out

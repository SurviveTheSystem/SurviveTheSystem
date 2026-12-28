class_name EvoCycles
## Five of Earth's cycles on a small world seen from the side (screen evo_cycles.tscn): water, carbon,
## oxygen, nitrogen, phosphorus. On its own: the simulation doesn't use it.
##
##   columns   WIDE of them, their ends meet. Each is land or sea, and has rock, soil (or sea water),
##             life (land plants, or plankton) and dead matter. The air is one tank for all
##   move      every process takes an amount from one place and puts it in another (_flow writes it
##             down): nothing is made or lost (totals)
##   amounts   mol per m²; water in m. Real rates where they are known, but a small world: the air holds
##             35 times less oxygen than Earth's, or life would need a million years to change it
##   oxygen    counted as O2, and as what CO2 holds: burning moves it from one to the other
##   climate   more CO2 is warmer. Warm rain turns CO2 into limestone faster, volcanoes give it back
##             at their own pace: so over thousands of years it comes back to about the same
##   life      grows by a recipe (LAND, SEA: nitrogen and phosphorus per carbon). What it has
##             least of sets its growth (limit)
##   rock      `rock_speed` times faster than on Earth. Rain wears the land down into the sea; the
##             ground comes back up towards its first shape (home), with what it holds

enum { WATER, CARBON, OXYGEN, NITROGEN, PHOSPHORUS }
enum { AIR, SEA, SOIL, LIFE, ROCK }
enum { NOTHING, COLD, DRY, CO2, NITRO, PHOS, DARK }                  # what limits growth
const ELEMENTS := ["Water", "Carbon", "Oxygen", "Nitrogen", "Phosphorus"]
const PLACES := ["Air", "Water", "Soil", "Life", "Rock"]
const LIMITS := ["nothing", "cold or heat", "dry", "CO₂", "nitrogen", "phosphorus", "too deep: little light"]
## What makes each move: element, from, to
const WHY := {
	[WATER, SEA, AIR]: "evaporation", [WATER, SOIL, AIR]: "evaporation, leaves", [WATER, AIR, SEA]: "rain", [WATER, AIR, SOIL]: "rain",
	[WATER, SOIL, SEA]: "rivers", [WATER, SOIL, LIFE]: "drinking", [WATER, LIFE, SOIL]: "death", [WATER, LIFE, AIR]: "fire",
	[CARBON, AIR, LIFE]: "photosynthesis", [CARBON, SEA, LIFE]: "photosynthesis", [CARBON, LIFE, AIR]: "breathing, fire", [CARBON, LIFE, SEA]: "breathing, death",
	[CARBON, LIFE, SOIL]: "death", [CARBON, SOIL, AIR]: "rot", [CARBON, SOIL, SEA]: "soil washed away", [CARBON, SEA, SOIL]: "the sea leaves", [CARBON, AIR, SEA]: "dissolves", [CARBON, SEA, AIR]: "bubbles out",
	[CARBON, SEA, ROCK]: "burial", [CARBON, ROCK, AIR]: "volcanoes, worn rock", [CARBON, AIR, ROCK]: "limestone",
	[OXYGEN, LIFE, AIR]: "photosynthesis", [OXYGEN, LIFE, SEA]: "photosynthesis", [OXYGEN, AIR, LIFE]: "breathing, fire", [OXYGEN, SEA, LIFE]: "breathing",
	[OXYGEN, AIR, SOIL]: "rot", [OXYGEN, AIR, SEA]: "dissolves", [OXYGEN, SEA, AIR]: "bubbles out", [OXYGEN, AIR, ROCK]: "burnt by old carbon",
	[NITROGEN, AIR, SOIL]: "taken from the air", [NITROGEN, AIR, SEA]: "taken from the air", [NITROGEN, SOIL, AIR]: "given back", [NITROGEN, SEA, AIR]: "given back",
	[NITROGEN, SOIL, LIFE]: "roots", [NITROGEN, SEA, LIFE]: "plankton", [NITROGEN, LIFE, SOIL]: "death", [NITROGEN, LIFE, SEA]: "death", [NITROGEN, SOIL, SEA]: "washed away", [NITROGEN, LIFE, AIR]: "fire", [NITROGEN, SEA, SOIL]: "the sea leaves",
	[PHOSPHORUS, ROCK, SOIL]: "worn rock", [PHOSPHORUS, SOIL, LIFE]: "roots", [PHOSPHORUS, SEA, LIFE]: "plankton", [PHOSPHORUS, LIFE, SOIL]: "death", [PHOSPHORUS, LIFE, SEA]: "death",
	[PHOSPHORUS, SOIL, SEA]: "washed away", [PHOSPHORUS, SEA, ROCK]: "burial", [PHOSPHORUS, ROCK, SEA]: "mining", [PHOSPHORUS, SEA, SOIL]: "the sea leaves",
}
const WIDE := 160
const DT := 0.05                               # years per step
const DEEP := 300.0                            # m of rock counted under the mean sea level
const LAND := [0.04, 0.0025]                   # nitrogen and phosphorus per carbon
const PLANKTON := [0.15, 0.0094]
const SAP := 5.0e-5                            # m of water per mol of carbon in a body
const HOLDS := 0.3                             # m of water the soil can hold
const CO2_NOW := 140.0                         # in the air per m²: 420 parts per million
const O2_NOW := 2000.0                         # 21 %

# Rules
var sun := 15.0                                # °C, mean temperature with today's CO2
var rock_speed := 20.0
var rain := 1.0                                # evaporation, and so rain
var alive := true                              # false: nothing grows any more

var years := 0.0
var steps := 0
var flows := PackedFloat64Array()              # since the start: element x 25 + from x 5 + to
var co2 := 0.0                                 # the air: all columns together
var o2 := 0.0
var n2 := 0.0
var vapour := 0.0
var lime := 0.0                                # CO2 held in limestone, all columns together
var sea := 0.0                                 # m of sea water, all columns together
var level := 0.0                               # of the sea, m

var ground := PackedFloat64Array()             # height, m
var home := PackedFloat64Array()
var depth := PackedFloat64Array()              # of the sea there, m; 0: land
var wet := PackedFloat64Array()                # water in the soil, m
var life_c := PackedFloat64Array()
var life_n := PackedFloat64Array()
var life_p := PackedFloat64Array()
var dead_c := PackedFloat64Array()             # in the soil, or in the sea
var dead_n := PackedFloat64Array()
var dead_p := PackedFloat64Array()
var free_n := PackedFloat64Array()             # what life can take up: in the soil, or in the sea
var free_p := PackedFloat64Array()
var sea_c := PackedFloat64Array()              # CO2 in the sea
var sea_o := PackedFloat64Array()
var rock_c := PackedFloat64Array()             # old dead matter (coal, oil)
var rock_p := PackedFloat64Array()
var limit := PackedInt32Array()
var growth := PackedFloat64Array()             # mol of carbon per year

var _mouth := PackedInt32Array()               # where the rivers of a land column end
var _share := PackedFloat64Array()             # part of the rain


func _init(s := 1) -> void:
	flows.resize(125)
	for a in [ground, home, depth, wet, life_c, life_n, life_p, dead_c, dead_n, dead_p, free_n, free_p, sea_c, sea_o, rock_c, rock_p, growth, _share]:
		a.resize(WIDE)
	limit.resize(WIDE)
	_mouth.resize(WIDE)
	var noise := FastNoiseLite.new()
	noise.seed = s
	noise.frequency = 0.016
	noise.fractal_octaves = 4
	var list: Array = []
	for x in WIDE:
		var a := TAU * x / WIDE
		ground[x] = noise.get_noise_2d(cos(a) * WIDE / TAU, sin(a) * WIDE / TAU)
		list.append(ground[x])
	list.sort()
	var coast: float = list[int(WIDE * 0.55)]
	for x in WIDE:
		var v := ground[x] - coast                    # 0: the coast; the highest at 300 m, the deepest at -160
		ground[x] = v / (list[-1] - coast) * 300.0 if v > 0.0 else v / (coast - list[0]) * 160.0
	for x in WIDE:
		home[x] = ground[x]
		sea += maxf(-ground[x], 0.0)
	_shape()
	co2 = CO2_NOW * WIDE
	o2 = O2_NOW * WIDE
	n2 = 5000.0 * WIDE
	lime = 3000.0 * WIDE
	vapour = 0.025 * WIDE
	for x in WIDE:
		var thick := ground[x] + DEEP
		rock_c[x] = 100.0 * thick
		rock_p[x] = 5.0 * thick
		if depth[x] > 0.0:
			sea_c[x] = 2.0 * depth[x]
			sea_o[x] = 0.25 * depth[x]
			free_n[x] = 0.02 * depth[x]
			free_p[x] = 0.0015 * depth[x]
		else:
			wet[x] = 0.15
			free_n[x] = 0.5
			free_p[x] = 0.1


func _flow(e: int, from: int, to: int, v: float) -> void:
	flows[e * 25 + from * 5 + to] += v


## The sea finds its level; a column it covers or leaves changes hands, with all it holds.
func _shape() -> void:
	var lo := -DEEP
	var hi := 1000.0
	for k in 40:
		level = 0.5 * (lo + hi)
		var v := 0.0
		for x in WIDE:
			v += maxf(level - ground[x], 0.0)
		if v > sea:
			hi = level
		else:
			lo = level
	var sum := 0.0
	for x in WIDE:
		var was := depth[x] > 0.0
		depth[x] = maxf(level - ground[x], 0.0)
		if depth[x] < (0.05 if was else 0.5):         # (not back and forth every year)
			depth[x] = 0.0
		var now := depth[x] > 0.0
		if was != now and steps > 0:
			_die(x, 1.0, was)
			var a := SEA if was else SOIL
			var b := SEA if now else SOIL
			_flow(CARBON, a, b, dead_c[x])
			_flow(NITROGEN, a, b, dead_n[x] + free_n[x])
			_flow(PHOSPHORUS, a, b, dead_p[x] + free_p[x])
			if now:
				sea += wet[x]
				_flow(WATER, SOIL, SEA, wet[x])
				wet[x] = 0.0
			else:
				co2 += sea_c[x]
				o2 += sea_o[x]
				_flow(CARBON, SEA, AIR, sea_c[x])
				_flow(OXYGEN, SEA, AIR, sea_o[x])
				sea_c[x] = 0.0
				sea_o[x] = 0.0
		_share[x] = 1.0 + maxf(ground[x] - level, 0.0) / 150.0      # (more rain on high ground)
		sum += _share[x]
	for x in WIDE:
		_share[x] /= sum
		_mouth[x] = x
		if depth[x] == 0.0:                            # down the slope; from a hollow, to the closest sea
			var at := x
			for k in WIDE:
				var l := (at + WIDE - 1) % WIDE
				var r := (at + 1) % WIDE
				var next := l if ground[l] < ground[r] else r
				if ground[next] >= ground[at]:
					break
				at = next
				if depth[at] > 0.0:
					break
			for k in WIDE:
				if depth[at] > 0.0:
					break
				for y in [(x + k) % WIDE, (x + WIDE - k) % WIDE]:
					if depth[y] > 0.0:
						at = y
			_mouth[x] = at


func temperature() -> float:
	return sun + 4.0 * log(maxf(co2 / (CO2_NOW * WIDE), 0.01)) / log(2.0)


## Part of what lives in column x dies.
func _die(x: int, part: float, wet_: bool) -> void:
	var to := SEA if wet_ else SOIL
	var c := life_c[x] * part
	var n := life_n[x] * part
	var p := life_p[x] * part
	life_c[x] -= c
	life_n[x] -= n
	life_p[x] -= p
	dead_c[x] += c
	dead_n[x] += n
	dead_p[x] += p
	_flow(CARBON, LIFE, to, c)
	_flow(NITROGEN, LIFE, to, n)
	_flow(PHOSPHORUS, LIFE, to, p)
	if not wet_:
		wet[x] += c * SAP
		_flow(WATER, LIFE, SOIL, c * SAP)


func step() -> void:
	if steps % 20 == 0:
		_shape()
		_rise()
	steps += 1
	years += DT
	var t := temperature()
	var dry := exp(0.06 * (t - 15.0)) * rain * DT
	var fall := vapour * (1.0 - exp(-DT / 0.03))
	vapour -= fall
	var air_c := co2 / WIDE
	var air_o := o2 / WIDE
	var food_c := minf(air_c / (air_c + 60.0) * 1.43, 1.3)             # what CO2 allows
	for x in WIDE:
		var deep := depth[x]
		var is_sea := deep > 0.0
		var here := SEA if is_sea else SOIL
		var warm := t - 0.02 * maxf(ground[x] - level, 0.0)              # °C there
		var mild := exp(-pow((warm - 20.0) / 13.0, 2.0))
		var got := fall * _share[x]
		var cover := 1.0 - exp(-life_c[x] / 60.0)
		_flow(WATER, AIR, here, got)
		# --- Water, and what it washes away
		if is_sea:
			sea += got
			var up := minf(1.2 * dry, deep * 0.5)
			sea -= up
			vapour += up
			_flow(WATER, SEA, AIR, up)
		else:
			wet[x] += got
			var up := minf((0.15 + 0.65 * cover) * dry * minf(wet[x] / HOLDS, 1.0), wet[x])
			wet[x] -= up
			vapour += up
			_flow(WATER, SOIL, AIR, up)
			var run := maxf(wet[x] - HOLDS, 0.0) + 0.2 * wet[x] * DT
			wet[x] -= run
			sea += run
			_flow(WATER, SOIL, SEA, run)
			var m := _mouth[x]
			var n := free_n[x] * (1.0 - exp(-run / 0.8))
			var p := free_p[x] * (1.0 - exp(-run / 20.0))
			var part := 1.0 - exp(-run * (0.003 + 0.05 * (1.0 - cover)))      # soil: roots hold it
			free_n[x] -= n
			free_p[x] -= p
			free_n[m] += n
			free_p[m] += p
			var dc := dead_c[x] * part
			var dn := dead_n[x] * part
			var dp := dead_p[x] * part
			dead_c[x] -= dc
			dead_n[x] -= dn
			dead_p[x] -= dp
			dead_c[m] += dc
			dead_n[m] += dn
			dead_p[m] += dp
			_flow(CARBON, SOIL, SEA, dc)
			_flow(NITROGEN, SOIL, SEA, n + dn)
			_flow(PHOSPHORUS, SOIL, SEA, p + dp)
			# Rock: some dissolves where it is, some goes down the river as sand
			var thick := ground[x] + DEEP
			var worn := rock_speed * 4.0e-5 * run * (0.3 + mild) / thick
			var rp := rock_p[x] * worn
			var rc := minf(rock_c[x] * worn, o2 * 0.001)
			rock_p[x] -= rp
			free_p[x] += rp
			rock_c[x] -= rc
			o2 -= rc
			co2 += rc
			_flow(PHOSPHORUS, ROCK, SOIL, rp)
			_flow(CARBON, ROCK, AIR, rc)
			_flow(OXYGEN, AIR, ROCK, rc)
			var sand := minf(rock_speed * 1.0e-6 * run * (ground[x] - level) * (1.3 - cover), 0.5)
			_carry(x, m, sand)
		# --- Life
		var recipe: Array = PLANKTON if is_sea else LAND
		var c := life_c[x]
		var most := (60.0 * (1.0 - exp(-(c + 0.02) / 2.0)) * minf(1.0, 40.0 / deep) if is_sea else 160.0 * (1.0 - exp(-(c + 0.1) / 60.0))) * DT
		var moist := 1.0 if is_sea else minf(2.0 * wet[x] / HOLDS, 1.0)
		var fit := minf(minf(mild, moist), food_c)
		var why := NOTHING
		if fit < 0.6:
			why = COLD if fit == mild else (DRY if fit == moist else CO2)
		elif is_sea and deep > 80.0:
			why = DARK
		var want := most * fit if alive else 0.0
		var by_n: float = 0.5 * free_n[x] / recipe[0]
		var by_p: float = 0.5 * free_p[x] / recipe[1]
		if by_n < want and by_n < by_p:
			# Some take nitrogen from the air: slow, and it needs all the rest
			var fix := (0.25 if is_sea else 1.5 * cover + 0.3) * DT * fit * (1.0 - by_n / minf(want, by_p))
			fix = minf(fix, n2 * 0.001)
			n2 -= fix
			free_n[x] += fix
			_flow(NITROGEN, AIR, here, fix)
			why = NITRO if by_n < 0.6 * by_p or by_p > want else PHOS     # (when both lack: nitrogen can come from the air, phosphorus can't)
		elif by_p < want:
			why = PHOS
		var g := minf(minf(want, minf(by_n, by_p)), (sea_c[x] if is_sea else co2) * 0.2)
		if not is_sea:
			g = minf(g, wet[x] * 0.5 / SAP)
		limit[x] = why
		growth[x] = lerpf(growth[x], g / DT, 0.05)
		# Breathing gives back a part, nutrients included; death takes another
		var burn := minf((3.0 if is_sea else 0.12) * (0.4 + 0.6 * mild) * DT * c, sea_o[x] * 0.3 if is_sea else o2 * 0.001)
		var net := g - burn
		life_c[x] += net
		life_n[x] += net * recipe[0]
		life_p[x] += net * recipe[1]
		free_n[x] -= net * recipe[0]
		free_p[x] -= net * recipe[1]
		_flow(NITROGEN, here, LIFE, g * recipe[0])
		_flow(NITROGEN, LIFE, here, burn * recipe[0])
		_flow(PHOSPHORUS, here, LIFE, g * recipe[1])
		_flow(PHOSPHORUS, LIFE, here, burn * recipe[1])
		var gas := SEA if is_sea else AIR
		_flow(CARBON, gas, LIFE, g)
		_flow(CARBON, LIFE, gas, burn)
		_flow(OXYGEN, gas, LIFE, burn)
		if is_sea:
			sea_c[x] -= net
			var off := 0.7 * g                            # made at the surface: most of it leaves
			sea_o[x] += net - off
			o2 += off
			_flow(OXYGEN, LIFE, AIR, off)
			_flow(OXYGEN, LIFE, SEA, g - off)
		else:
			co2 -= net
			o2 += net
			_flow(OXYGEN, LIFE, AIR, g)
			wet[x] -= net * SAP
			_flow(WATER, SOIL, LIFE, net * SAP)
		_die(x, (5.0 if is_sea else 0.1 + 0.4 * (1.0 - moist)) * DT, is_sea)
		# --- Rot: needs oxygen. Without it, slower, and with nitrogen instead (which leaves as a gas)
		var air := sea_o[x] / (sea_o[x] + 0.05 * deep) if is_sea else air_o / (air_o + 200.0)
		var rot := dead_c[x] * minf((2.5 if is_sea else 0.12 * minf(2.0 * wet[x] / HOLDS, 1.0)) * (0.2 + 1.2 * mild) * air * DT, 0.5)
		rot = minf(rot, sea_o[x] * 0.5 if is_sea else o2 * 0.001)
		if rot > 0.0:
			var part := rot / dead_c[x]
			var rn := dead_n[x] * part
			var rp := dead_p[x] * part
			dead_c[x] -= rot
			dead_n[x] -= rn
			dead_p[x] -= rp
			free_n[x] += rn
			free_p[x] += rp
			if is_sea:
				sea_o[x] -= rot
				sea_c[x] += rot
				_flow(OXYGEN, SEA, SEA, rot)
				_flow(CARBON, SEA, SEA, rot)
			else:
				o2 -= rot
				co2 += rot
				_flow(OXYGEN, AIR, SOIL, rot)
				_flow(CARBON, SOIL, AIR, rot)
		var lost := free_n[x] * (0.03 + 2.0 * (1.0 - air) if is_sea else 0.1 * minf(wet[x] / HOLDS, 1.0)) * DT
		free_n[x] -= lost
		n2 += lost
		_flow(NITROGEN, here, AIR, lost)
		if is_sea:
			_sea(x, deep, t, air_c, air_o)
	_mix()


## Gases between sea and air, and what is buried under the sea.
func _sea(x: int, deep: float, t: float, air_c: float, air_o: float) -> void:
	var reach := minf(1.0, 30.0 / deep)            # (a deep sea takes longer)
	var c := (2.0 * pow(air_c / CO2_NOW, 0.1) * exp(-0.01 * (t - 15.0)) * deep - sea_c[x]) * 1.0 * reach * DT
	c = clampf(c, -sea_c[x] * 0.5, co2 * 0.005)
	sea_c[x] += c
	co2 -= c
	_flow(CARBON, AIR if c > 0.0 else SEA, SEA if c > 0.0 else AIR, absf(c))
	var o := (0.25 * air_o / O2_NOW * exp(-0.015 * (t - 15.0)) * deep - sea_o[x]) * minf(40.0 / deep * DT, 0.5)      # (40 m of water renewed per year)
	o = clampf(o, -sea_o[x] * 0.5, o2 * 0.005)
	sea_o[x] += o
	o2 -= o
	_flow(OXYGEN, AIR if o > 0.0 else SEA, SEA if o > 0.0 else AIR, absf(o))
	var part := minf(rock_speed * 5.0e-4 * DT, 0.2)
	var bc := dead_c[x] * part
	var bp := dead_p[x] * part + free_p[x] * minf(rock_speed * 1.0e-4 * DT, 0.2)
	var bn := dead_n[x] * part                     # (nitrogen doesn't stay in the mud)
	dead_c[x] -= bc
	dead_p[x] -= dead_p[x] * part
	free_p[x] -= free_p[x] * minf(rock_speed * 1.0e-4 * DT, 0.2)
	dead_n[x] -= bn
	free_n[x] += bn
	rock_c[x] += bc
	rock_p[x] += bp
	_flow(CARBON, SEA, ROCK, bc)
	_flow(PHOSPHORUS, SEA, ROCK, bp)


## The sea evens out from column to column.
func _mix() -> void:
	for x in WIDE:
		var y := (x + 1) % WIDE
		var a := depth[x]
		var b := depth[y]
		if a <= 0.0 or b <= 0.0:
			continue
		var k := 0.25 * minf(a, b)
		var v := (free_n[x] / a - free_n[y] / b) * k
		free_n[x] -= v
		free_n[y] += v
		v = (free_p[x] / a - free_p[y] / b) * k
		free_p[x] -= v
		free_p[y] += v
		v = (sea_c[x] / a - sea_c[y] / b) * k
		sea_c[x] -= v
		sea_c[y] += v
		v = (sea_o[x] / a - sea_o[y] / b) * k
		sea_o[x] -= v
		sea_o[y] += v


## `high` m of ground from one column to another, with what it holds.
func _carry(from: int, to: int, high: float) -> void:
	var part := high / (ground[from] + DEEP)
	ground[from] -= high
	ground[to] += high
	var c := rock_c[from] * part
	var p := rock_p[from] * part
	rock_c[from] -= c
	rock_p[from] -= p
	rock_c[to] += c
	rock_p[to] += p


## Once a year: the ground moves back towards its first shape, and volcanoes give old carbon back.
func _rise() -> void:
	var k := minf(rock_speed * 2.0e-5, 0.5)
	var c := 0.0
	var p := 0.0
	var all := 0.0
	for x in WIDE:
		var d := (ground[x] - home[x]) * k
		if d > 0.0:
			var part := d / (ground[x] + DEEP)
			c += rock_c[x] * part
			p += rock_p[x] * part
			rock_c[x] -= rock_c[x] * part
			rock_p[x] -= rock_p[x] * part
			ground[x] -= d
			all += d
	if all > 0.0:
		var need := 0.0
		for x in WIDE:
			need += maxf(home[x] - ground[x], 0.0)
		for x in WIDE:
			var part := maxf(home[x] - ground[x], 0.0) / need
			ground[x] += all * part
			rock_c[x] += c * part
			rock_p[x] += p * part
	for x in WIDE:
		_erupt(x, rock_c[x] * minf(rock_speed * 1.6e-7, 0.01))
	var out := lime * minf(rock_speed * 5.0e-6, 0.01)
	var into := minf(0.015 * rock_speed * WIDE * exp(0.1 * (temperature() - 14.0)) * co2 / (CO2_NOW * WIDE), co2 * 0.05)
	lime += into - out
	co2 += out - into
	_flow(CARBON, ROCK, AIR, out)
	_flow(CARBON, AIR, ROCK, into)


func _erupt(x: int, v: float) -> void:
	v = minf(minf(v, rock_c[x]), o2 * 0.1)
	rock_c[x] -= v
	o2 -= v
	co2 += v
	_flow(CARBON, ROCK, AIR, v)
	_flow(OXYGEN, AIR, ROCK, v)


# --- What a player can do -------------------------------------------------------------------

func cut(x: int) -> void:
	_die(x, 0.95, depth[x] > 0.0)


func burn(x: int) -> void:
	if depth[x] > 0.0:
		return
	var c := minf(life_c[x] * 0.9, o2 * 0.5)
	if c <= 0.0:
		return
	var part := c / life_c[x]
	var n := life_n[x] * part
	var p := life_p[x] * part
	life_c[x] -= c
	life_n[x] -= n
	life_p[x] -= p
	co2 += c
	o2 -= c
	n2 += n
	free_p[x] += p                                 # (ash)
	vapour += c * SAP
	_flow(CARBON, LIFE, AIR, c)
	_flow(OXYGEN, AIR, LIFE, c)
	_flow(NITROGEN, LIFE, AIR, n)
	_flow(PHOSPHORUS, LIFE, SOIL, p)
	_flow(WATER, LIFE, AIR, c * SAP)


## Nitrogen from the air and phosphorus from the rock, as our factories and mines do.
func fertilise(x: int) -> void:
	var here := SEA if depth[x] > 0.0 else SOIL
	var n := minf(4.0, n2 * 0.01)
	var p := minf(0.25, rock_p[x] * 0.1)
	n2 -= n
	free_n[x] += n
	rock_p[x] -= p
	free_p[x] += p
	_flow(NITROGEN, AIR, here, n)
	_flow(PHOSPHORUS, ROCK, here, p)


func volcano(x: int) -> void:
	_erupt(x, 500.0)


# --- Reading it -----------------------------------------------------------------------------

static func _sum(a: PackedFloat64Array) -> float:
	var v := 0.0
	for k in a:
		v += k
	return v


## How much there is: element x 5 + place, all columns together. Oxygen in CO2 counts where the CO2 is.
func stores() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(25)
	out[WATER * 5 + AIR] = vapour
	out[WATER * 5 + SEA] = sea
	out[CARBON * 5 + AIR] = co2
	out[CARBON * 5 + ROCK] = lime
	out[OXYGEN * 5 + AIR] = o2
	out[NITROGEN * 5 + AIR] = n2
	for x in WIDE:
		var here := SEA if depth[x] > 0.0 else SOIL
		out[WATER * 5 + SOIL] += wet[x]
		if here == SOIL:
			out[WATER * 5 + LIFE] += life_c[x] * SAP
		out[CARBON * 5 + SEA] += sea_c[x]
		out[CARBON * 5 + here] += dead_c[x]
		out[CARBON * 5 + LIFE] += life_c[x]
		out[CARBON * 5 + ROCK] += rock_c[x]
		out[OXYGEN * 5 + SEA] += sea_o[x]
		out[NITROGEN * 5 + here] += dead_n[x] + free_n[x]
		out[NITROGEN * 5 + LIFE] += life_n[x]
		out[PHOSPHORUS * 5 + here] += dead_p[x] + free_p[x]
		out[PHOSPHORUS * 5 + LIFE] += life_p[x]
		out[PHOSPHORUS * 5 + ROCK] += rock_p[x]
	return out


## Oxygen bound in CO2: in the air, the sea and limestone.
func bound() -> float:
	return co2 + _sum(sea_c) + lime


## All there is of each element: these never change.
func totals() -> PackedFloat64Array:
	var s := stores()
	var out := PackedFloat64Array()
	for e in 5:
		var v := 0.0
		for p in 5:
			v += s[e * 5 + p]
		out.append(v + (bound() if e == OXYGEN else 0.0))
	return out


## Life on land and in the sea, mol of carbon per m² of each.
func living() -> Array:
	var v := [0.0, 0.0]
	var n := [0, 0]
	for x in WIDE:
		var k := int(depth[x] > 0.0)
		v[k] += life_c[x]
		n[k] += 1
	return [v[0] / maxi(n[0], 1), v[1] / maxi(n[1], 1)]


func ppm() -> float:
	return 420.0 * co2 / (CO2_NOW * WIDE)


func oxygen() -> float:
	return 21.0 * o2 / (O2_NOW * WIDE)

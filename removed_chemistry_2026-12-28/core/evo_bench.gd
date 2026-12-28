class_name EvoBench
## A workbench for a chemistry (EvoChemistry): a box of 1 m³ to put compounds in, heat, close or
## leave open to the planet's air. No recipes: every reaction of the chemistry may happen.
## Used by the chemistry screen only.
##
##   amounts    in mol (weights in g/mol)
##   gas        each compound fills the box up to its vapour pressure (1 bar where it boils);
##              the rest is liquid or solid
##   which way  a reaction goes down until its balance: the energy it gives against the gas it
##              makes, which counts more the hotter it is (so heat splits things, and smelts)
##   how fast   the chemistry's speed at the box's temperature; back: it has its energy to climb too
##   heat       HEAT per mol of atoms and K, whatever they are in: what reactions give warms the box
##   melting    takes FUSE x R x melting point per mol: the box stays there until all is melted
##   boiling    takes TROUTON x R x boiling point per mol (from solid to gas): so a wet box stays
##              near the boiling point, and drying cools. Both are given back on the way down.
##              The box's heat is what is counted (heat); its temperature follows (_settle)
##   oven       the walls are held at its temperature (OVEN); off: the box slowly cools (LEAK)
##   open       the box's gas is replaced by the planet's air at 1 bar, in about DRAFT s;
##              what is over 1 bar leaves at once
## Matter and energy are conserved: what comes in and goes out is counted (from_air, to_air, put,
## heat_in). Left out: mixtures and solutions, the size of pieces.

const Material_ := preload("res://evo/core/evo_material.gd")
const VOLUME := 1.0                            # m³
const GAS_R := 8.314e-5                        # bar m³/mol/K
const HEAT := 0.025                            # kJ/mol of atoms/K
const WALLS := 2.0                             # kJ/K, the box itself
const OVEN := 1.0                              # kJ/s/K, what a lit oven gives
const LEAK := 0.05                             # kJ/s/K, what is lost to the outside when it is off
const DRAFT := 5.0                             # s
const LEAST := 1e-9                            # mol: less than this doesn't react
const JUMP := 40.0                             # K: most that one reaction changes in one step
const T_MIN := 20.0
const FUSE := 1.3                              # (iron 1.0, water 2.6)

var chem: RefCounted
var air: Array = []                            # [compound, part]
var outside := 290.0                           # K
var temp := 290.0
var heat := 0.0                                # kJ, from all solid at 0 K
var melting := -1                              # the compound melting or freezing now (-1: none),
var melted := 0.0                              # and the part of it that is liquid
var oven := 0.0                                # K; 0: off
var open := true
var time := 0.0
var n := PackedFloat64Array()                  # mol per compound
var put := PackedFloat64Array()                # put in by hand (taken out: < 0)
var from_air := PackedFloat64Array()
var to_air := PackedFloat64Array()
var heat_in := 0.0                             # kJ from the walls, the air and what was put in
var made_heat := 0.0                           # kJ given by the reactions
var going := {}                                # reaction number -> mol/s in the last step (< 0: back)

var _gives := PackedFloat64Array()              # per reaction: what it gives (kJ/mol)
var _ids: Array = []                           # per reaction: its compounds
var _co: Array = []                            # and their coefficients
var _sat := PackedFloat64Array()               # mol of gas that fill the box, at _sat_t
var _sat_t := -1.0
var _flip := false


func setup(c: RefCounted) -> void:
	chem = c
	air = Material_.air(c)
	outside = c.temperature
	temp = outside
	for a in [n, put, from_air, to_air, _sat]:
		a.resize(c.compounds.size())
	for r in c.reactions:
		_ids.append(PackedInt32Array(r.c.keys()))
		_co.append(PackedInt32Array(r.c.values()))
		_gives.append(r.gives)
	heat = WALLS * temp
	for x in air:                                 # full of air at first
		n[x[0]] = x[1] * VOLUME / (GAS_R * temp)
		from_air[x[0]] = n[x[0]]
		heat += n[x[0]] * _holds(x[0], temp, 1.0, 0.0)
	heat_in = heat
	_settle()


## Puts `kg` of compound i in (at the outside's temperature), or takes it out (< 0).
func add(i: int, kg: float) -> void:
	var v := maxf(kg * 1000.0 / float(chem.compounds[i].weight), -n[i])
	if v > 0.0:
		_move(i, v, _holds(i, outside, float(outside >= chem.compounds[i].boils), float(outside > chem.compounds[i].melts)))
	elif v < 0.0:
		_move(i, v, _holds(i, temp, gas(i) / n[i], liquid(i)))
	put[i] += v
	_settle()


## v mol come in (or leave), each with this heat. (Then: _settle)
func _move(i: int, v: float, each: float) -> void:
	n[i] = maxf(n[i] + v, 0.0)
	heat += v * each
	heat_in += v * each


## The heat in a mol of compound i (kJ), this part of it gas, and this part of the rest liquid.
func _holds(i: int, t: float, as_gas: float, as_liquid: float) -> float:
	var c: Dictionary = chem.compounds[i]
	return HEAT * c.atoms.size() * t + chem.R * (as_gas * Material_.TROUTON * c.boils
			+ (1.0 - as_gas) * as_liquid * FUSE * c.melts)


## Part of compound i that is liquid, of what isn't gas.
func liquid(i: int) -> float:
	return melted if i == melting else float(temp > chem.compounds[i].melts)


## The temperature that goes with the box's heat. More heat always means hotter, but for the
## jumps where something melts: there the temperature stays, and part of it is liquid.
func _settle() -> void:
	var there := PackedInt32Array()
	for i in n.size():
		if n[i] > 0.0:
			there.append(i)
	var c := capacity()
	var lo := 1.0
	var hi := maxf(heat / c, 1.0) + 1.0             # (all solid: it can't be hotter)
	var t := clampf(temp, lo, hi)
	for turn in 60:
		var h := c * t
		var slope := c
		for i in there:
			var x: Dictionary = chem.compounds[i]
			var g := Material_.vapour(x, t) * VOLUME / (GAS_R * t)
			var up: float = chem.R * Material_.TROUTON * x.boils
			var melt: float = chem.R * FUSE * x.melts if t > x.melts else 0.0
			if g < n[i]:
				h += g * up + (n[i] - g) * melt
				slope += g * (Material_.TROUTON * x.boils / t - 1.0) / t * (up - melt)
			else:
				h += n[i] * up
		if h > heat:
			hi = t
		else:
			lo = t
		if absf(h - heat) < 1e-6 * c or hi - lo < 1e-6:
			break
		t -= (h - heat) / slope
		if turn % 3 == 2 or t <= lo or t >= hi:       # (a jump in the way: halve instead)
			t = (lo + hi) * 0.5
	temp = t
	melting = -1
	for i in there:                               # stopped on a jump: how far through it?
		var x: Dictionary = chem.compounds[i]
		if x.melts >= lo - 1e-6 and x.melts <= hi + 1e-6 and hi - lo < 1e-5:
			melting = i
			melted = 0.0
			temp = x.melts
			var rest: float = (n[i] - gas(i)) * chem.R * FUSE * x.melts
			melted = clampf((heat - content()) / maxf(rest, 1e-12), 0.0, 1.0)
			break


## The heat of what is in the box, added up again (the same as `heat`: for the tests).
func content() -> float:
	var h := WALLS * temp
	for i in n.size():
		if n[i] > 0.0:
			h += n[i] * _holds(i, temp, gas(i) / n[i], liquid(i))
	return h


func capacity() -> float:                       # kJ/K
	var c := WALLS
	for i in n.size():
		c += n[i] * HEAT * chem.compounds[i].atoms.size()
	return c


## Mol of compound i that are gas now.
func gas(i: int) -> float:
	_vapours()
	return minf(n[i], _sat[i])


func pressure() -> float:                       # bar
	var g := 0.0
	for i in n.size():
		g += gas(i)
	return g * GAS_R * temp / VOLUME


func kg(i: int) -> float:
	return n[i] * chem.compounds[i].weight / 1000.0


## Atoms of each element in these amounts.
func atoms(a: PackedFloat64Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(chem.elements.size())
	for i in a.size():
		for e in out.size():
			out[e] += a[i] * chem.compounds[i].n[e]
	return out


func _vapours() -> void:
	if absf(temp - _sat_t) < 0.01:
		return
	_sat_t = temp
	for i in n.size():
		_sat[i] = Material_.vapour(chem.compounds[i], temp) * VOLUME / (GAS_R * temp)


# --- Time -----------------------------------------------------------------------------------

func step(dt: float) -> void:
	time += dt
	# The walls
	var c := capacity()
	var walls := oven if oven > 0.0 else outside
	var q := (walls - temp) * (1.0 - exp(-dt * (OVEN if oven > 0.0 else LEAK) / c)) * c
	heat += q
	heat_in += q
	_settle()
	if open:
		_draft(dt)
	c = capacity()                                # (reactions keep the atoms: it stays the same)
	going.clear()
	var m := _ids.size()
	for k in m:                                   # (one way, then the other: none always comes first)
		_react(m - 1 - k if _flip else k, dt, c)
	_flip = not _flip
	if not going.is_empty():
		_settle()                                   # (while they react: without melting and boiling)


func _draft(dt: float) -> void:
	# What is over 1 bar leaves at once; what boils then cools the rest, and so on
	for turn in 4:
		var over := pressure()
		if over < 1.001:
			break
		_leave(1.0 - 1.0 / over)
		_settle()
	var f := 1.0 - exp(-dt / DRAFT)
	var full := VOLUME / (GAS_R * temp)
	_leave(f)
	for x in air:
		var v: float = x[1] * full * f
		_move(x[0], v, _holds(x[0], outside, 1.0, 0.0))
		from_air[x[0]] += v
	_settle()


## This part of all the gas goes out.
func _leave(part: float) -> void:
	_vapours()
	for i in n.size():
		var v := minf(n[i], _sat[i]) * part
		if v > 0.0:
			_move(i, -v, _holds(i, temp, 1.0, 0.0))
			to_air[i] += v


func _react(k: int, dt: float, c: float) -> void:
	var ids: PackedInt32Array = _ids[k]
	var co: PackedInt32Array = _co[k]
	var fore := INF                               # how far it can go each way (mol)
	var back := INF
	for j in ids.size():
		var v := n[ids[j]] / absi(co[j])
		if co[j] < 0:
			fore = minf(fore, v)
		else:
			back = minf(back, v)
	if fore < LEAST and back < LEAST:
		return
	var r: Dictionary = chem.reactions[k]
	var fast: float = chem.speed(r, temp) * dt    # (the way back is always slower)
	if fast < 1e-9:
		return
	_vapours()
	var way := 1.0 if _push(k, 0.0) > 0.0 else -1.0
	var most := fore if way > 0.0 else back
	if most < LEAST:
		return
	if way < 0.0:
		fast = chem.speed(r, temp, true) * dt
		if fast < 1e-9:
			return
	# Its balance: where nothing pushes it any more, or where something has run out
	var x := most
	if _push(k, way * most * 0.999999) * way < 0.0:
		var lo := 0.0
		for turn in 24:
			x = (lo + most) * 0.5
			if _push(k, way * x) * way > 0.0:
				lo = x
			else:
				most = x
		x = lo
	x *= 1.0 - exp(-fast)
	x = minf(x, JUMP * c / maxf(r.gives, 1e-6))
	if way < 0.0:                                 # (it cools the box: never below T_MIN)
		x = minf(x, maxf(temp - T_MIN, 0.0) * c / maxf(r.gives, 1e-6))
	if x < 1e-15:
		return
	x *= way
	for j in ids.size():
		n[ids[j]] = maxf(n[ids[j]] + co[j] * x, 0.0)
	temp += r.gives * x / c
	heat += r.gives * x
	made_heat += r.gives * x
	going[k] = x / dt


## What pushes reaction k on once x mol of it are done (> 0: forward).
func _push(k: int, x: float) -> float:
	var ids: PackedInt32Array = _ids[k]
	var co: PackedInt32Array = _co[k]
	var p: float = _gives[k] / (chem.R * temp)
	for j in ids.size():
		var i := ids[j]
		var part := (n[i] + co[j] * x) / _sat[i]     # (1: there is some liquid or solid)
		if part < 1.0:
			p -= co[j] * log(maxf(part, 1e-60))
	return p

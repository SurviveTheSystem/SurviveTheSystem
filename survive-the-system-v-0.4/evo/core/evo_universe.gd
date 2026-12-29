class_name EvoUniverse
## A universe: one chemistry (EvoChemistry), and the few reactions of it that count, one per role,
## chosen once. All its planets share them; a planet has its own temperature and its own part of
## each element, so some of them can't happen there (on). Used by the living planet with real
## reactions (EvoPlanetChemistry); the simulation doesn't use it.
##
## What a planet is made of has settled: whatever could react and give energy has. So nearly all
## that is worth making costs energy, and somebody pays: light, a living thing or a machine.

const Chem := preload("res://evo/core/evo_chemistry.gd")
const Mat := preload("res://evo/core/evo_material.gd")
enum { NO, BRING, YES }                        # what on() says: BRING: if something is brought from elsewhere
enum { LIGHT, USE, BODY, ROT, ROCK, FUEL, BURN, METAL }
## name, who pays or gets the energy, what it is for
const ROLES := [
	["Catch light", "light", "Plants keep light in a store"],
	["Use the store", "gives", "Breathing, eating, fire"],
	["Build a body", "life", "Living matter, from the air and the sea"],
	["Rot", "gives", "Dead matter goes back"],
	["Take from rock", "life", "Shells, and elements only rock has"],
	["Make a strong fuel", "machine", "More energy per gram than the store"],
	["Burn the strong fuel", "gives", "Engines"],
	["Make metal", "machine", "From ore: tools, machines"],
]
const LEAST := 0.001                           # part of all atoms that counts as "there is some"
const EVEN := [1.0, 0.5, 0.25, 0.0]            # how much the mix it is chosen on is evened out, tried in turn

var chem: RefCounted
var world: RefCounted                          # the planet they were chosen on
var list: Array[Dictionary] = []               # per role: {} if there is none, else r, back, main (the compound it is about)


static func of(c: RefCounted) -> RefCounted:
	var best: RefCounted = null
	for p in EVEN:                                 # (a cloud of nearly pure hydrogen says little of what it can do)
		var u = new()
		u.chem = c
		if p == 1.0:
			u.world = c
		else:
			var parts := PackedFloat64Array()
			for e in c.elements:
				parts.append(pow(e.share, p) if e.share > 0.0 else 0.0)
			u.world = c.with_parts(parts)
			u.world.temperature = u.world.find_temperature()
		u._choose()
		if best == null or u.count() > best.count():
			best = u
	return best


func count() -> int:
	return list.filter(func(x): return not x.is_empty()).size()


# --- Choosing -------------------------------------------------------------------------------

func _choose() -> void:
	list.clear()
	for k in ROLES.size():
		list.append({})
	var t: float = world.temperature
	var hand := _there(world)
	var rock := {}                                 # the solids there
	var free := 0                                  # the elements in the air and the sea
	for i in hand:
		if world.state(world.compounds[i], t) == Chem.SOLID:
			rock[i] = true
		else:
			free |= world.compounds[i].mask
	# Light: best kept in something that isn't a gas, the simplest way
	var most := 0.0
	for r in world.light_reactions(t):
		var v: float = 1.0 / r.size
		var main := -1
		for i in r.c:
			if r.c[i] < 0 and (main < 0 or _better_store(i, main, t)):
				main = i
		if world.state(world.compounds[main], t) != Chem.GAS:
			v += 1.0
		if v > most:
			most = v
			list[LIGHT] = {"r": r, "back": true, "main": main}
	if list[LIGHT].is_empty():
		return                                       # (no life: nobody to pay for the rest)
	list[USE] = {"r": list[LIGHT].r, "back": false, "main": list[LIGHT].main}
	for i in list[LIGHT].r.c:
		hand[i] = true
	var air := _air(world, t, hand)
	var burnt: int = -list[USE].r.c[list[USE].main]
	var store: float = list[USE].r.gives / (burnt * world.compounds[list[USE].main].weight)     # (kJ/g)
	var top := {BODY: -INF, ROCK: -INF, FUEL: -INF, METAL: -INF}
	for r in world.reactions:
		for back in [false, true]:
			var used: Array = r.c.keys().filter(func(i): return (r.c[i] < 0) != back)
			if not used.all(func(i): return hand.has(i)):
				continue
			var from_rock := used.any(func(i): return rock.has(i))
			var flows := used.any(func(i): return world.state(world.compounds[i], t) != Chem.SOLID)     # (life can't use solids alone)
			for i in r.c:
				if used.has(i) or hand.has(i):
					continue
				var c: Dictionary = world.compounds[i]
				var state: int = world.state(c, t)
				var cost: float = (r.gives if back else -r.gives) / absi(r.c[i])       # (kJ per mole of it)
				var x := {"r": r, "back": back, "main": i}
				var easy: float = -cost / c.atoms.size() / 100.0
				if flows and _count(c.mask) >= 2 and not c.crystal and state != Chem.GAS:
					if (c.mask & ~free) == 0 and _builder(c) and not from_rock and cost > 0.0:
						_try(BODY, x, _count(c.mask) * 2.0 + easy, top)
					elif from_rock and state == Chem.SOLID:
						_try(ROCK, x, easy, top)
				var metal: bool = Mat.of(world, i).metal
				if metal and state == Chem.SOLID and from_rock:
					_try(METAL, x, -cost / c.atoms.size() / 100.0, top)
				if not metal:
					var f := Mat.fuel(world, i, air)
					if f.get("value", 0.0) > store * 1.1:
						_try(FUEL, x, f.value / store - maxf(cost, 0.0) / 500.0, top)
	if not list[BODY].is_empty():
		list[ROT] = {"r": list[BODY].r, "back": not list[BODY].back, "main": list[BODY].main}
	if not list[FUEL].is_empty():
		list[BURN] = {"r": Mat.fuel(world, list[FUEL].main, air).reaction, "back": false, "main": list[FUEL].main}
	for i in rock:                                 # metal lying there: nothing to make
		if Mat.of(world, i).metal:
			list[METAL] = {"r": {}, "back": false, "main": i}


func _try(role: int, x: Dictionary, v: float, top: Dictionary) -> void:
	if v > top[role]:
		top[role] = v
		list[role] = x


## Which of two products of light is the store: not a gas, else what burns with the other (the
## one that pulls less on electrons).
func _better_store(a: int, b: int, t: float) -> bool:
	var ga: bool = world.state(world.compounds[a], t) == Chem.GAS
	var gb: bool = world.state(world.compounds[b], t) == Chem.GAS
	return gb if ga != gb else _pull(a) < _pull(b)


func _pull(i: int) -> float:
	var v := 0.0
	for a in world.compounds[i].atoms:
		v += world.elements[a].pull
	return v / world.compounds[i].atoms.size()


static func _count(mask: int) -> int:
	var n := 0
	while mask:
		n += mask & 1
		mask >>= 1
	return n


## Holds an element with 3 or 4 bonds: big molecules can be made around it.
func _builder(c: Dictionary) -> bool:
	for a in c.atoms:
		if int(world.elements[a].bonds) >= 3:
			return true
	return false


static func _there(w: RefCounted) -> Dictionary:
	var out := {}
	for i in w.compounds.size():
		if w.compounds[i].share > LEAST:
			out[i] = true
	return out


## The gases one can have, for EvoMaterial.fuel.
static func _air(w: RefCounted, t: float, hand: Dictionary) -> Array:
	var out: Array = []
	for i in hand:
		if w.state(w.compounds[i], t) == Chem.GAS:
			out.append([i, 1.0])
	return out


# --- On a planet ----------------------------------------------------------------------------

## The energy of a role's reaction, kJ: > 0 given, < 0 needed.
func energy(k: int) -> float:
	var x := list[k]
	return 0.0 if x.is_empty() or x.r.is_empty() else (-x.r.gives if x.back else x.r.gives)


func equation(k: int) -> String:
	var x := list[k]
	if x.is_empty():
		return "none in this universe"
	if x.r.is_empty():
		return "%s lies in the rock" % chem.compounds[x.main].name
	return chem.equation(x.r, x.back)


## What works on a planet (w: the same chemistry with its parts, EvoChemistry.with_parts) at
## temperature t: per role [NO, BRING or YES, why].
func on(w: RefCounted, t: float) -> Array:
	var out: Array = []
	out.resize(ROLES.size())
	var hand := _there(w)
	var sea := ""
	var frozen := ""
	for i in hand:
		var c: Dictionary = w.compounds[i]
		if w.state(c, t) == Chem.LIQUID and not Mat.of(w, i).metal and c.boils < 1000.0:
			sea = c.name
		elif w.state(c, t) == Chem.SOLID and not c.crystal:
			frozen = c.name
	var order := [LIGHT, USE, BODY, ROT, ROCK, FUEL, BURN, METAL]
	for k in order:
		var x := list[k]
		if x.is_empty():
			out[k] = [NO, "none in this universe"]
			continue
		var main: Dictionary = w.compounds[x.main]
		if x.r.is_empty():
			out[k] = [YES, "found as it is"] if hand.has(x.main) else [BRING, "bring " + str(main.name)]
			continue
		var missing := PackedStringArray()
		var hard := PackedStringArray()                # solids, for life
		var flows := false
		for i in x.r.c:
			if (x.r.c[i] < 0) != x.back:
				if not hand.has(i):
					missing.append(w.compounds[i].name)
				elif w.state(w.compounds[i], t) == Chem.SOLID:
					hard.append(w.compounds[i].name)
				else:
					flows = true
		var by: String = ROLES[k][1]
		if (by == "light" or by == "life") and sea == "":
			out[k] = [NO, "no life: %s is frozen" % frozen if frozen != "" else "no life: nothing is liquid"]
		elif not missing.is_empty():
			out[k] = [BRING, "bring " + ", ".join(missing)]
		elif (by == "light" and not hard.is_empty()) or (by == "life" and not flows):
			out[k] = [NO, "%s is solid: out of reach" % ", ".join(hard)]
		elif by == "light" and w.speed(x.r, t) > 0.69 / Chem.YEAR:
			out[k] = [NO, "too hot: %s burns by itself" % main.name]
		elif by == "gives":
			var at: float = x.r.barrier / (w.R * log(w.SPEED / Mat.CATCH))
			if k == ROT:
				out[k] = [YES, "with %s around" % sea] if sea != "" else [NO, "too dry or too cold"]
			else:
				out[k] = [YES, "burns by itself" if t >= at else "catches fire at %d K" % at]
		elif by == "machine":
			out[k] = [YES, "costs %d kJ" % -energy(k) if energy(k) < 0.0 else "heat starts it"]
		else:
			out[k] = [YES, "in the sea of %s" % sea]
		if out[k][0] == YES:
			for i in x.r.c:
				hand[i] = true
	return out

class_name EvoMaterial
## What a compound of a chemistry (EvoChemistry) is good for, as a material: all worked out from
## its atoms and bonds, nothing set by hand. Used by EvoUniverse and EvoPlanetChemistry.
##
##   metal      a crystal whose atoms all hold their electrons loosely (pull < EvoChemistry's LOOSE)
##   density    g/cm³: heavier atoms are a little bigger; metals pack tightly, molecules loosely
##   hard       0-10, about Mohs' scale (talc 1, quartz 7, diamond 10): bond energy per volume.
##              Molecules only stick to each other: soft
##   tough      0-10, bends instead of breaking: metals; other crystals crack, charged ones most
##   electric   0-10: metals; a little for crystals that nearly are
##   warmth     0-10, how well heat goes through: metals, and hard crystals of light atoms
##   fuel       kJ/g when it burns in the planet's air (wood: about 16), and where it catches fire
## Constants set so that the numbers of iron, carbon, quartz and salt land near the real ones.

const CATCH := 0.1                             # burning speed that counts as "on fire", per s
const TRIES := 4                               # ways to make metal tried on the workbench at most
const SMELT_MAX := 2000.0                      # K, the hottest oven considered
const TROUTON := 10.5                          # boiling: the same disorder gained by all liquids (x R)


static func of(chem: RefCounted, i: int) -> Dictionary:
	var c: Dictionary = chem.compounds[i]
	var lo := INF
	var hi := 0.0
	var room := 0.0
	for a in c.atoms:
		var el: Dictionary = chem.elements[a]
		lo = minf(lo, el.pull)
		hi = maxf(hi, el.pull)
		room += pow(0.35 + 0.2 * log(maxf(el.weight, 1.0)), 3.0)   # (radius in Å)
	var metal: bool = c.crystal and hi < chem.LOOSE
	var charged := clampf((hi - lo) / 3.0, 0.0, 0.8)
	room *= 0.602 * (8.0 if metal else (12.0 if c.crystal else 28.0))   # cm³/mol
	var out := {"metal": metal, "density": c.weight / room}
	if not c.crystal:
		out.hard = clampf(0.3 + c.boils / 300.0, 0.3, 2.5)
		out.tough = out.hard * 0.2
		out.electric = 0.0
		out.warmth = 0.3
		return out
	var held: float = c.energy / room                # kJ/cm³
	out.hard = clampf(10.0 * sqrt(held / 200.0) * (0.75 if metal else 1.0), 0.3, 10.0)
	out.tough = clampf(out.hard * (1.6 if metal else 0.35 * (1.0 - charged)), 0.0, 10.0)
	out.electric = 10.0 - 2.5 * hi if metal else 3.0 * exp(-4.0 * (hi - chem.LOOSE)) * (1.0 - charged)
	out.warmth = 0.8 * out.electric if metal else \
			clampf(held / 20.0 * sqrt(12.0 / maxf(c.weight / c.atoms.size(), 1.0)) * (1.0 - charged), 0.3, 10.0)
	return out


## The planet's air: [compound, part of its molecules], at its own temperature.
static func air(chem: RefCounted) -> Array:
	var out: Array = []
	var sum := 0.0
	for i in chem.compounds.size():
		var c: Dictionary = chem.compounds[i]
		if c.share > 0.001 and chem.state(c, chem.temperature) == 2:
			out.append([i, c.share / c.atoms.size()])
			sum += c.share / c.atoms.size()
	for x in out:
		x[1] /= sum
	return out


## How compound i burns in the air: {} if it doesn't, else value (kJ/g), at (K), reaction.
static func fuel(chem: RefCounted, i: int, in_air := []) -> Dictionary:
	if in_air.is_empty():
		in_air = air(chem)
	var gases: Array = in_air.map(func(x): return x[0])
	var best := {}
	if gases.has(i):
		return best
	for r in chem.reactions:
		if int(r.c.get(i, 0)) >= 0:
			continue
		var ok := false
		for k in r.c:
			if r.c[k] < 0 and k != i:
				ok = gases.has(k)
				if not ok:
					break
		var value: float = r.gives / (-r.c[i] * chem.compounds[i].weight)
		if ok and value > best.get("value", 0.5):
			best = {"value": value, "at": _hot_enough(chem, r.barrier, CATCH), "reaction": r}
	return best


## The temperature where a reaction with this barrier goes at this speed (per s).
static func _hot_enough(chem: RefCounted, barrier: float, speed: float) -> float:
	return barrier / (chem.R * log(chem.SPEED / speed))


## The pressure (bar) where c's gas and its liquid or solid are in balance at t: 1 where it boils.
static func vapour(c: Dictionary, t: float) -> float:
	return exp(clampf(TROUTON * (1.0 - c.boils / t), -200.0, TROUTON))


## The coolest oven (K) where reaction r goes (back: from right to left) at 1 bar, faster than
## 1 part in 1000 per second; INF: none up to SMELT_MAX.
static func oven(chem: RefCounted, r: Dictionary, back: bool) -> float:
	var t: float = chem.temperature
	while t <= SMELT_MAX:
		if chem.speed(r, t, back) > 0.001:
			var push: float = (-r.gives if back else r.gives) / (chem.R * t)
			for i in r.c:                              # (making gas gets easier the hotter it is)
				push += (-r.c[i] if back else r.c[i]) * maxf(log(vapour(chem.compounds[i], t)), 0.0)
			if push > 0.0:
				return t
		t += 50.0
	return INF


## What crafting needs: [name, ok, what was found]. Metal is really tried on the workbench: other
## reactions may use the ingredients up first. (Up to a second: not every frame.)
static func checks(chem: RefCounted) -> Array:
	var t: float = chem.temperature
	var a := air(chem)
	var there := {}                                # what can be had: found there,
	for i in chem.compounds.size():
		if chem.compounds[i].share > 0.001:
			there[i] = true
	var hand := there.duplicate()
	for r in chem.light_reactions(t):              # or made by life with light
		for i in r.c:
			if r.c[i] < 0:
				hand[i] = true
	var fire := ""
	var most := 0.0
	var stone := ""
	var hardest := 5.0
	var metals := {}
	var metal := ""
	for i in chem.compounds.size():
		var c: Dictionary = chem.compounds[i]
		var m := of(chem, i)
		if hand.has(i) and chem.state(c, t) != 2:
			var f := fuel(chem, i, a)
			if not f.is_empty() and f.at > t + 50.0 and f.at < 1500.0 and f.value > most:
				most = f.value
				fire = "%s: %d kJ/g, catches fire at %d K" % [c.name, f.value, f.at]
		if there.has(i) and chem.state(c, t) == 0 and m.hard >= hardest:
			hardest = m.hard
			stone = "%s: hardness %.1f" % [c.name, m.hard]
		if m.metal and chem.state(c, t) == 0:
			metals[i] = true
			if there.has(i):
				metal = "%s: found as it is" % c.name
	var tries: Array = []                          # [oven, reaction, back, metal]
	if metal == "" and not metals.is_empty():
		for r in chem.reactions:
			for back in [false, true]:
				var made := -1
				var ok := true
				for i in r.c:
					if (r.c[i] < 0) != back:
						ok = ok and hand.has(i)
					elif metals.has(i):
						made = i
				if ok and made >= 0:
					var o := oven(chem, r, back)
					if o < INF:
						tries.append([o, r, back, made])
	tries.sort_custom(func(x, y): return x[0] < y[0])
	for x in tries.slice(0, TRIES):
		for more in [0.0, 300.0]:
			if metal == "" and _smelts(chem, x[1], x[2], x[3], x[0] + more):
				metal = "%s, at %d K, closed" % [chem.equation(x[1], x[2]), x[0] + more]
	return [["Fire: something that burns in the air", fire != "", fire],
			["Tool stone: hardness 5 or more", stone != "", stone],
			["Metal: found, or made in an oven", metal != "", metal if metal != "" else
			("no metal in this chemistry" if metals.is_empty() else
			("its ore turns into something else first" if not tries.is_empty() else "only with something rarer"))]]


## Tries it on the workbench, closed, for 50 s: at least 10 % of the metal expected, at some moment.
static func _smelts(chem: RefCounted, r: Dictionary, back: bool, metal: int, at: float) -> bool:
	var b = load("res://evo/core/evo_bench.gd").new()
	b.setup(chem)
	b.open = false
	for i in r.c:
		if (r.c[i] < 0) != back:
			b.add(i, absi(r.c[i]) * chem.compounds[i].weight * 0.01)      # (10 mol of each)
	b.oven = at
	for k in 100:
		b.step(0.5)
		if b.n[metal] > absi(r.c[metal]):
			return true
	return false

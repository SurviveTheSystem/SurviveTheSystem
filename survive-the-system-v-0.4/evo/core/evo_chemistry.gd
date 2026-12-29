class_name EvoChemistry
## An artificial chemistry: elements, what they combine into, and how these react. The base of the
## living planet (EvoPlanetChemistry) and of the planet screens; the simulation doesn't use it.
##
##   element    weight, bonds (how many it makes, 1-4), pull (on electrons), strength (of a
##              bond with itself, kJ/mol)
##   bond       a-b: sqrt(strength_a x strength_b) + PULL_K x (pull_a - pull_b)²; double and
##              triple bonds: x order^p, p high for light elements, low for heavy ones
##   compound   up to MAX_ATOMS atoms, every bond used, the strongest way to join them. Or a
##              crystal (every atom in one endless net) where this binds more
##   metal      atoms that all hold their electrons loosely (pull < LOOSE) share them with all their
##              neighbours: a crystal however few bonds they make, and stronger than these bonds
##              alone. (Three bonds between two light atoms can still win: a molecule)
##   melts, boils   molecules: heavier and more lopsided (polar) ones stick more; crystals:
##              their bonds have to break
##   reaction   whole numbers of compounds, atoms conserved; energy = bonds made - broken
##   speed      SPEED x exp(-barrier / (R x temperature))
## The constants are near real ones: with the numbers of hydrogen, carbon, nitrogen, oxygen,
## silicon and chlorine it finds water, carbon dioxide, ammonia and quartz (but water boils at
## 281 K, not 373). So temperatures are in kelvins and energies in kJ/mol, roughly.

const N := 6                                   # elements in a preset (EvoElements)
const MAX_ATOMS := 5
const KEEP := 26                               # compounds kept (the pure elements included), if nothing else is asked (keep)
const ALONE := 30                              # compounds: with more, reactions are looked for on several threads
const PULL_K := 96.0
const R := 0.008314                            # kJ/mol/K
const SPEED := 1.0e10                          # per second
const BARRIER := 0.15                          # part of the weakest bonds that must stretch first
const LOOSE := 2.0                             # pull: below it, electrons are shared by all (metals)
const MAX_COEF := 8
const YEAR := 3.15e7
enum { SOLID, LIQUID, GAS }
const STATE_NAMES := ["solid", "liquid", "gas"]

var seed_value := 0
var label := ""                                # the preset it was made from (EvoElements)
var temperature := 290.0                       # best one found for life (find_temperature)
var elements: Array[Dictionary] = []           # name, weight, bonds, pull, strength, share (of all atoms)
var compounds: Array[Dictionary] = []          # name, n (atoms per element), atoms, links, energy, form, weight, crystal, polar, melts, boils, pure, share
var reactions: Array[Dictionary] = []          # c ({compound: coefficient}, < 0 used, > 0 made), gives (kJ/mol, > 0), barrier

var keep := KEEP                               # compounds kept, before _build

static var halt := false                       # set to true: whatever is being built stops (and is of no use)
static var progress := 0.0                     # of the search for reactions, 0-1

var _best_e := 0.0
var _best_links: Array = []


## From its elements (weight, bonds, pull, strength, share).
static func from_elements(list: Array[Dictionary], keep_ := KEEP) -> RefCounted:
	var c = new()
	c.keep = keep_
	c.elements = list
	c._build()
	return c


## The same elements and compounds, with other parts of each element (any unit).
func with_parts(parts: PackedFloat64Array) -> RefCounted:
	var c = new_empty()
	c.seed_value = seed_value
	c.label = label
	c.temperature = temperature
	var sum := 0.0
	for x in parts:
		sum += x
	for e in elements.size():
		var el := elements[e].duplicate()
		el.share = parts[e] / sum
		c.elements.append(el)
	for x in compounds:
		c.compounds.append(x.duplicate())
	c.reactions = reactions
	c._settle()
	return c


static func new_empty() -> RefCounted:
	return new()


func _build() -> void:
	progress = 0.0
	_make_compounds()
	if halt:
		return
	_make_reactions()
	if halt:
		return
	_settle()
	temperature = find_temperature()


# --- Elements -------------------------------------------------------------------------------

## Energy of a bond of this order (1, 2, 3) between elements a and b.
func bond(a: int, b: int, order := 1) -> float:
	var x := elements[a]
	var y := elements[b]
	var d: float = x.pull - y.pull
	var one := sqrt(float(x.strength) * float(y.strength)) + PULL_K * d * d
	if order == 1:
		return one
	var w := 0.5 * (log(x.weight) + log(y.weight))
	return one * pow(order, lerpf(1.06, 0.6, clampf(inverse_lerp(log(14.0), log(40.0), w), 0.0, 1.0)))


# --- Compounds ------------------------------------------------------------------------------

func _make_compounds() -> void:
	var all: Array[Dictionary] = []
	var n := PackedInt32Array()
	n.resize(elements.size())
	_combine(0, MAX_ATOMS, n, all)
	if halt:
		return
	# Each element's own best form: where energies are counted from
	var ref: Array[Dictionary] = []
	for e in elements.size():
		var best := {}
		for c in all:
			if c.n[e] == c.atoms.size() and (best.is_empty()
					or c.energy / c.atoms.size() > best.energy / best.atoms.size()):
				best = c
		best.pure = true
		ref.append(best)
	for c in all:
		var f: float = -c.energy
		for e in elements.size():
			f += c.n[e] * ref[e].energy / ref[e].atoms.size()
		c.form = f                                # made from its pure elements: < 0 gives energy
	# Kept: the pure ones, then the best compound of each two elements, then the best ones
	# left (one per choice of elements)
	all.sort_custom(func(a, b): return a.form / a.atoms.size() < b.form / b.atoms.size())
	compounds.assign(ref)
	var taken := {}
	for most in [2, elements.size()]:
		for c in all:
			var kinds := 0
			for k in c.n:
				kinds += int(k > 0)
			if compounds.size() < keep and kinds > 1 and kinds <= most and not taken.has(c.mask) \
					and c.form < -1.0 * c.atoms.size():
				taken[c.mask] = true
				compounds.append(c)

## Every choice of up to `left` atoms, element after element.
func _combine(e: int, left: int, n: PackedInt32Array, out: Array[Dictionary]) -> void:
	if halt:
		return
	if e == elements.size():
		if left < MAX_ATOMS:
			var c := _compound(n)
			if not c.is_empty():
				out.append(c)
		return
	for k in left + 1:
		n[e] = k
		_combine(e + 1, left - k, n, out)
	n[e] = 0


func _compound(n: PackedInt32Array) -> Dictionary:
	var atoms := PackedInt32Array()
	var ends := 0                                 # bond ends to pair up
	var weight := 0.0
	var mask := 0
	var div := 0                                  # A2B2 = 2 x AB
	for e in n.size():
		if n[e] == 0:
			continue
		mask |= 1 << e
		div = _gcd(div, n[e])
		ends += n[e] * int(elements[e].bonds)
		weight += n[e] * float(elements[e].weight)
		for k in n[e]:
			atoms.append(e)
	var count := atoms.size()
	# As a molecule: the strongest way to join its atoms, no bond left free
	_best_e = -1.0
	_best_links = []
	if ends % 2 == 0 and ends >= 2 * (count - 1) and count > 1:
		var free := PackedInt32Array()
		for a in atoms:
			free.append(int(elements[a].bonds))
		_join(atoms, 0, 1, free, [], 0.0)
	# As a crystal: single bonds only, no bent rings; the strongest bonds first
	var net := 0.0
	var spread := 0.0
	var left := PackedFloat32Array()
	for e in n.size():
		left.append(n[e] * float(elements[e].bonds))
	var pairs: Array = []
	for a in n.size():
		for b in range(a, n.size()):
			if n[a] > 0 and n[b] > 0:
				pairs.append([bond(a, b), a, b])
				spread = maxf(spread, absf(elements[a].pull - elements[b].pull))
	pairs.sort_custom(func(x, y): return x[0] > y[0])
	var joined := 0                                # (elements held together, as bits)
	var own := false                               # an element bound to itself
	for p in pairs:
		var k := left[p[1]] * 0.5 if p[1] == p[2] else minf(left[p[1]], left[p[2]])
		net += k * p[0]
		if k > 0.0:
			var both: int = (1 << p[1]) | (1 << p[2])
			own = own or p[1] == p[2]
			joined = both if joined == 0 or joined & both else joined
			joined |= both
		left[p[1]] -= k
		left[p[2]] -= k                            # (the same element: 2 ends per bond)
	var is_net := float(ends) / count > 2.0        # enough bonds to go on in every direction
	if spread > 1.7 and _best_e > 0.0:             # or charged: every atom holds all those around it
		is_net = true
		net *= 1.2
	var loose := true
	for a in atoms:
		loose = loose and elements[a].pull < LOOSE
	if loose:                                     # a metal: as strong as with 2 bonds (for 1), 2.5 (for 2)
		is_net = true
		net *= maxf(0.5 + 1.5 * count / ends, 1.0)
	# (a true compound: not two crystals side by side, nor one with a rest of pure element)
	if own and atoms[0] != atoms[count - 1] or joined != mask:
		is_net = false
	var crystal := is_net and net > 1.03 * _best_e    # (about as strong: free molecules win)
	if crystal and div > 1:
		return {}                                   # (already there, in its simplest formula)
	if not crystal and _best_e <= 0.0:
		return {}
	var c := {"n": n.duplicate(), "atoms": atoms, "links": _best_links, "crystal": crystal,
			"energy": net if crystal else _best_e, "weight": weight, "mask": mask, "pure": false,
			"polar": 0.0, "share": 0.0, "form": 0.0}
	if crystal:
		c.melts = 3.3 * net / count
		c.boils = 1.5 * c.melts
	else:
		c.polar = _polar(atoms, _best_links)
		c.boils = 14.0 * pow(weight, 0.6) + 115.0 * c.polar
		c.melts = 0.75 * c.boils
	c.name = formula(c.n)
	return c


## Tries every bond order between atoms i and j, then the next pair; keeps the strongest whole.
func _join(atoms: PackedInt32Array, i: int, j: int, free: PackedInt32Array, links: Array, e: float) -> void:
	var count := atoms.size()
	if i == count - 1:
		if free[i] == 0:
			e -= _strain(links, count, e)
			if e > _best_e and _connected(links, count):
				_best_e = e
				_best_links = links.duplicate()
		return
	if j == count:
		if free[i] == 0:
			_join(atoms, i + 1, i + 2, free, links, e)
		return
	for o in mini(mini(free[i], free[j]), 3) + 1:
		if o > 0:
			free[i] -= o
			free[j] -= o
			links.append([i, j, o])
			_join(atoms, i, j + 1, free, links, e + bond(atoms[i], atoms[j], o))
			links.pop_back()
			free[i] += o
			free[j] += o
		else:
			_join(atoms, i, j + 1, free, links, e)


## Bent bonds of small rings are weaker: 20 % of a triangle's bonds, 10 % of all for the others.
func _strain(links: Array, count: int, e: float) -> float:
	var rings := links.size() - count + 1
	if rings <= 0:
		return 0.0
	var on := {}
	for l in links:
		on[l[0] * 8 + l[1]] = true
	var tri := 0
	for a in count:
		for b in range(a + 1, count):
			for c in range(b + 1, count):
				if on.has(a * 8 + b) and on.has(b * 8 + c) and on.has(a * 8 + c):
					tri += 1
	var lost := 0.2 * e * minf(3.0 * tri / links.size(), 2.0)
	return lost + (0.1 * e if rings > tri else 0.0)


func _connected(links: Array, count: int) -> bool:
	var seen := 1
	for turn in count:
		for l in links:
			if (seen >> l[0]) & 1 or (seen >> l[1]) & 1:
				seen |= (1 << l[0]) | (1 << l[1])
	return seen == (1 << count) - 1


## How lopsided its charges are (0: even all around). A centre with 4 bonds and the same
## atoms around it is even (methane); with fewer it has free electrons and is bent (water).
func _polar(atoms: PackedInt32Array, links: Array) -> float:
	var sum := 0.0
	var ends := {}
	for l in links:
		sum += absf(elements[atoms[l[0]]].pull - elements[atoms[l[1]]].pull)
		for k in 2:
			ends[l[k]] = ends.get(l[k], []) + [atoms[l[1 - k]]]
	for a in ends:
		if ends[a].size() == atoms.size() - 1 and ends[a].size() > 1 and int(elements[atoms[a]].bonds) == 4:
			var same := true
			for x in ends[a]:
				same = same and x == ends[a][0]
			if same:
				return 0.0
	return sum / links.size() * sqrt(links.size())


func formula(n: PackedInt32Array) -> String:
	var order := range(n.size())
	order.sort_custom(func(a, b): return elements[a].pull < elements[b].pull)
	var s := ""
	for e in order:
		if n[e] > 0:
			s += str(elements[e].name) + (char(0x2080 + n[e]) if n[e] > 1 else "")
	return s


static func _gcd(a: int, b: int) -> int:
	while b != 0:
		var t := a % b
		a = b
		b = t
	return a


# --- Reactions ------------------------------------------------------------------------------

## Every set of 2 to 4 compounds with one single way to balance them.
func _make_reactions() -> void:
	var m := compounds.size()
	var found: Array = []                          # per first compound: its reactions
	found.resize(m)
	if m <= ALONE:
		for a in m:
			found[a] = _with_first(a)
	else:
		var turn := [0]                              # the next one to do
		var lock := Mutex.new()
		var threads: Array[Thread] = []
		for k in clampi(OS.get_processor_count() / 2, 1, 8):
			var t := Thread.new()
			t.start(func():
				while true:
					lock.lock()
					var a: int = turn[0]
					turn[0] += 1
					lock.unlock()
					if a >= m or halt:
						return
					var got := _with_first(a)
					lock.lock()
					found[a] = got
					progress = maxf(progress, 1.0 - pow(1.0 - float(a) / m, 4.0))
					lock.unlock())
			threads.append(t)
		for t in threads:
			t.wait_to_finish()
	if halt:
		return
	for x in found:
		reactions.append_array(x)
	reactions.sort_custom(func(x, y): return x.size < y.size if x.size != y.size else x.gives > y.gives)


## All reactions whose first compound (the lowest number) is a.
func _with_first(a: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var m := compounds.size()
	var masks := PackedInt64Array()
	for c in compounds:
		masks.append(c.mask)
	var ma := masks[a]
	for b in range(a + 1, m):
		if halt:
			return out
		var mb := masks[b]
		var on2 := ma | mb
		var tw2 := ma & mb
		if on2 == tw2:                               # (an element in only one of them can't balance)
			_balance([a, b], out)
		for c in range(b + 1, m):
			var mc := masks[c]
			var on3 := on2 | mc
			var tw3 := tw2 | (on2 & mc)
			if on3 == tw3:
				_balance([a, b, c], out)
			for d in range(c + 1, m):
				var md := masks[d]
				if on3 | md == tw3 | (on3 & md):
					_balance([a, b, c, d], out)
	return out


func _balance(set_: Array, out: Array[Dictionary]) -> void:
	# An element in only one of them can't balance
	var once := 0
	var twice := 0
	for i in set_:
		var mk: int = compounds[i].mask
		twice |= once & mk
		once |= mk
	if once != twice:
		return
	var k := set_.size()
	var rows: Array = []
	for e in elements.size():
		if (once >> e) & 1:
			var row := PackedFloat64Array()
			for i in set_:
				row.append(compounds[i].n[e])
			rows.append(row)
	# Gauss-Jordan: exactly one free column, or it isn't one reaction
	var pivots := PackedInt32Array()
	var free := -1
	var r := 0
	for col in k:
		var p := -1
		for q in range(r, rows.size()):
			if absf(rows[q][col]) > 1e-9:
				p = q
				break
		if p < 0:
			if free >= 0:
				return
			free = col
			continue
		var t: PackedFloat64Array = rows[p]
		rows[p] = rows[r]
		var f := t[col]
		for x in k:
			t[x] /= f
		rows[r] = t
		for q in rows.size():
			if q != r and absf(rows[q][col]) > 1e-9:
				var u: PackedFloat64Array = rows[q]
				var g := u[col]
				for x in k:
					u[x] -= g * t[x]
				rows[q] = u
		pivots.append(col)
		r += 1
	if free < 0:
		return
	var v := PackedFloat64Array()
	v.resize(k)
	v[free] = 1.0
	for q in pivots.size():
		v[pivots[q]] = -rows[q][free]
		if absf(v[pivots[q]]) < 1e-9:
			return                                   # (one isn't needed: found as a smaller set)
	for mul in range(1, 61):
		var whole := true
		for x in v:
			whole = whole and absf(x * mul - roundf(x * mul)) < 1e-6
		if whole:
			var co := {}
			var gives := 0.0
			var size := 0
			for q in k:
				var n := int(roundf(v[q] * mul))
				if absi(n) > MAX_COEF:
					return
				co[set_[q]] = n
				gives += n * float(compounds[set_[q]].energy)
				size += absi(n)
			if gives < 0.0:                          # written in the direction that gives energy
				gives = -gives
				for i in co:
					co[i] = -co[i]
			var bar := 0.0
			for i in co:
				if co[i] < 0:
					bar += BARRIER * weakest(compounds[i])
			out.append({"c": co, "gives": gives, "barrier": bar, "size": size})
			return


## The weakest bond that holds it together.
func weakest(c: Dictionary) -> float:
	if c.crystal:
		return 2.0 * c.energy / c.atoms.size()        # (a net: several at once)
	var w := INF
	for l in c.links:
		w = minf(w, bond(c.atoms[l[0]], c.atoms[l[1]], l[2]))
	return w


## Times per second, forward (gives energy) or back (needs it: `gives` more to climb).
func speed(r: Dictionary, t: float, back := false) -> float:
	return SPEED * exp(-(float(r.barrier) + (float(r.gives) if back else 0.0)) / (R * t))


func equation(r: Dictionary, back := false) -> String:
	var sides := [[], []]
	for i in r.c:
		var n: int = -r.c[i] if back else r.c[i]
		sides[0 if n < 0 else 1].append(("%d " % absi(n) if absi(n) > 1 else "") + str(compounds[i].name))
	return " + ".join(sides[0]) + "  →  " + " + ".join(sides[1])


# --- What a planet of it is made of ---------------------------------------------------------

## The elements left together for very long: from the pure ones, each time the reaction that
## gives the most energy, until none is left. Shares: part of all atoms in each compound.
func _settle() -> void:
	var parts := PackedFloat64Array()
	for el in elements:
		parts.append(el.share)
	parts = combine(parts)
	for i in compounds.size():
		compounds[i].share = parts[i]


## What these elements (part of each, sum 1) become together: part of the atoms per compound.
func combine(parts: PackedFloat64Array) -> PackedFloat64Array:
	var have := PackedFloat64Array()
	have.resize(compounds.size())
	for e in elements.size():
		have[e] = parts[e] / compounds[e].atoms.size()   # (compounds[e]: e pure)
	for turn in 400:
		if halt:
			break
		var best := -1
		var best_v := 1e-5
		var best_k := 0.0
		for q in reactions.size():
			var r := reactions[q]
			var k := INF
			for i in r.c:
				if r.c[i] < 0:
					k = minf(k, have[i] / -r.c[i])
			if k * r.gives > best_v:
				best_v = k * r.gives
				best = q
				best_k = k
		if best < 0:
			break
		for i in reactions[best].c:
			have[i] = maxf(have[i] + reactions[best].c[i] * best_k, 0.0)
	for i in compounds.size():
		have[i] *= compounds[i].atoms.size()
	return have


func state(c: Dictionary, t: float) -> int:
	return SOLID if t < c.melts else (LIQUID if t < c.boils else GAS)


## What life needs, at this temperature: [name, ok, what was found].
func checks(t: float) -> Array:
	var by: Array = [[], [], []]                   # what there is, per state
	for i in compounds.size():
		if compounds[i].share > 0.001:
			by[state(compounds[i], t)].append(i)
	var out: Array = []
	out.append(["Air: a gas", by[GAS].size() > 0, _names(by[GAS])])
	var wide: Array = by[LIQUID].filter(func(i): return compounds[i].boils - compounds[i].melts >= 40.0)
	out.append(["Sea: a liquid over at least 40 K", wide.size() > 0, _names(wide)])
	out.append(["Rock: a solid", by[SOLID].size() > 0, _names(by[SOLID])])
	var moving := 0
	var builder: Array = []
	for e in elements.size():
		for i in by[GAS] + by[LIQUID]:
			if compounds[i].n[e] > 0:
				moving |= 1 << e
	for e in elements.size():
		if (moving >> e) & 1 and int(elements[e].bonds) >= 3:
			builder.append(str(elements[e].name))
	out.append(["Body builder: 3 or 4 bonds, in the air or the sea", builder.size() > 0, ", ".join(builder)])
	var lr := light_reactions(t)
	out.append(["Light can be stored", lr.size() > 0, equation(lr[0], true) if lr.size() > 0 else ""])
	return out


func _names(list: Array) -> String:
	list = list.duplicate()
	list.sort_custom(func(a, b): return compounds[a].share > compounds[b].share)
	return ", ".join(list.map(func(i): return compounds[i].name))


## Reactions light can push back up: from what is there, in the air or the sea, to compounds
## that keep the energy (they'd take over a year to burn by themselves). Best stores first.
func light_reactions(t: float) -> Array:
	var out: Array = []
	for r in reactions:
		var ok := true
		var made := 0
		for i in r.c:
			if r.c[i] > 0:                           # (made when it gives energy: what light starts from)
				ok = ok and compounds[i].share > 0.001 and state(compounds[i], t) != SOLID
			else:
				made -= r.c[i]
		var per: float = r.gives / maxi(made, 1)
		if ok and per > 40.0 and per < 700.0 and speed(r, t) < 0.69 / YEAR:
			out.append(r)
	return out


func livable() -> bool:
	return checks(temperature).all(func(c): return c[1])


## The temperature (150 to 500 K) with the most checks met, in the middle of its range.
func find_temperature() -> float:
	var best := -1
	var from := 0
	var to := 0
	for t in range(150, 501, 10):
		if halt:
			break
		var ok := 0
		for c in checks(t):
			ok += int(c[1])
		if ok > best:
			best = ok
			from = t
			to = t
		elif ok == best and to == t - 10:
			to = t
	return 0.5 * (from + to)

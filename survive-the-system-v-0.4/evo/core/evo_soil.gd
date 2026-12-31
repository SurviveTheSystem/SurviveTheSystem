class_name EvoSoil
## What lies between a world's life and its planet (EvoPlanetLink moves it): per patch of ground,
## what the roots there have ready, and what died there and still has to go into the ground. All of it
## came out of the planet's blocks and air, or goes back to them: matter is conserved.
## W x H patches, each over 4 x 4 of the planet's columns (SIDE x SIDE: a planet of 256 x 256).
##
##   carbon     CH2O: only what died (plants make their own, EvoBody)
##   water      H2O
##   nitrogen   NH3
##   rock       SiO2 (no body has any for now)
## And the sugar of the living, which is their energy: what leaves made here, what became body or came out of
## food, and how much of it the air and the water here let them make.

const N := EvoRegistry.ELEMENTS
const SIDE := 64
const PLENTY := 1e6

var size := Vector2(256, 256)                  # world size (x, z)
var cell := 4.0                                # a patch's side (m)
var W := SIDE
var H := SIDE
var amount := PackedFloat32Array()             # ready for the roots: N per patch
var litter := PackedFloat32Array()             # on its way to the ground: N per patch
var wet := PackedInt32Array()                  # per patch: which of its 16 columns are under water, as bits
var made := PackedFloat32Array()               # per patch: sugar its leaves made since the last trade (units)
var moved := PackedFloat32Array()              # ...sugar that came out of food, less what was built into bodies
var power := PackedFloat32Array()              # ...what leaves make here, x this (EvoPlanetLink)
var price := PackedFloat32Array()              # ...sugar a unit of the nitrogen ready here costs (what lives on the roots fixed part of it)
var deep := PackedFloat32Array()               # ...carbon that died since the last trade x how deep its roots went (m)
var mist := PackedFloat32Array()               # without carbon (EvoBody.CARBON): ...water of the dead that went into the air since the last trade
var drying := PackedFloat32Array()             # ...how fast the dead dry up here, x rule decay_rate: 1 in dry air, 0 in air full of water (EvoPlanetLink)
var sunk := PackedFloat32Array()               # ...of what the dead left, the parts of a unit that went to the roots' store there, since then (a count: it is in `amount`)
var under := PackedInt32Array()                # per column (16 per patch, 4 W a row): whole units of water that the dead left in the ground there, since then
var breath := 1.0                              # what bodies spend, x this (EvoBody.breath)
var light := 1.0                               # 0..1 (day / night)
var plenty := false                            # no planet, all there ever is to take (the designer's bench)


func setup(world_size: Vector2) -> void:
	size = world_size
	cell = maxf(size.x, size.y) / W
	amount = PackedFloat32Array()
	amount.resize(W * H * N)
	litter = amount.duplicate()
	wet = PackedInt32Array()
	wet.resize(W * H)
	made = PackedFloat32Array()
	made.resize(W * H)
	moved = made.duplicate()
	power = made.duplicate()
	price = made.duplicate()
	deep = made.duplicate()
	mist = made.duplicate()
	drying = made.duplicate()
	sunk = made.duplicate()
	drying.fill(1.0)
	under = PackedInt32Array()
	under.resize(W * H * 16)
	power.fill(1.0)
	breath = 1.0
	if plenty:
		amount.fill(PLENTY)


func cell_at(p: Vector3) -> int:
	var x := clampi(int(p.x / cell), 0, W - 1)
	var z := clampi(int(p.z / cell), 0, H - 1)
	return x + W * z


## Is this place under water?
func under_water(p: Vector3) -> bool:
	var x := clampi(int(p.x / cell * 4.0), 0, W * 4 - 1)
	var z := clampi(int(p.z / cell * 4.0), 0, H * 4 - 1)
	return wet[(x >> 2) + W * (z >> 2)] >> ((x & 3) + 4 * (z & 3)) & 1 == 1


## Growth of mass g from patch c, in the proportions comp (fractions summing to 1): limited
## by the scarcest element. The elements go into elem[base .. base + N). Returns the mass
## actually grown. (Done in here: reading `soil.amount` from outside while this writes it
## would copy the whole array.)
func grow_into(c: int, comp: PackedFloat32Array, g: float, elem: Array[float], base: int) -> float:
	var o := c * N
	for k in N:
		if comp[k] > 1e-6:
			g = minf(g, amount[o + k] / comp[k])
	if g <= 1e-6:
		return 0.0
	for k in N:
		var v := minf(amount[o + k], comp[k] * g)
		if not plenty:
			amount[o + k] -= v
		elem[base + k] += v
	return g


## Its leaves made this much sugar; this much came out of food (< 0: went into a body).
func sugar(c: int, made_: float, moved_: float) -> void:
	made[c] += made_
	moved[c] += moved_


## Dead matter and droppings.
func give(c: int, e: int, v: float) -> void:
	litter[c * N + e] += v


## Total of each element here (for the conservation check).
func totals() -> PackedFloat32Array:
	var t := PackedFloat32Array()
	t.resize(N)
	if plenty:
		return t
	for c in W * H:
		for e in N:
			t[e] += amount[c * N + e] + litter[c * N + e]
		t[0] += moved[c]
		t[1] += mist[c]
	for v in under:
		t[1] += v
	return t


## A dead body is gone, with v of water left: whole units go into the ground of the columns it covers (r: how far, m), as much
## in each; the rest (under a unit) is for the roots there.
func sink(p: Vector3, r: float, v: float) -> void:
	var n := int(v)
	amount[cell_at(p) * N + 1] += v - n
	sunk[cell_at(p)] += v - n
	if n == 0:
		return
	var to := PackedInt32Array()
	var side := cell / 4.0
	var at := Vector2(p.x, p.z) / side
	r /= side
	for z in range(floori(at.y - r), floori(at.y + r) + 1):
		for x in range(floori(at.x - r), floori(at.x + r) + 1):
			if (Vector2(x + 0.5, z + 0.5) - at).length() <= r or (x == floori(at.x) and z == floori(at.y)):
				to.append(posmod(x, W * 4) + W * 4 * posmod(z, H * 4))
	for k in to.size():
		under[to[k]] += n / to.size() + int(k < n % to.size())

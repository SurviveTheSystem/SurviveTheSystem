class_name EvoSoil
## The ground: a 2D grid (x, z) holding an amount of each element per cell, plus light.
## Plants take elements from it, dead bodies give them back: matter is conserved.

const N := EvoRegistry.ELEMENTS

var size := Vector2(200, 200)                  # world size (x, z)
var cell := 4.0                                # cell size
var W := 0
var H := 0
var amount := PackedFloat32Array()             # N per cell
var light := 1.0                               # 0..1 (day / night later)


func setup(world_size: Vector2, cell_size: float, per_cell: PackedFloat32Array) -> void:
	size = world_size
	cell = cell_size
	W = maxi(int(ceil(size.x / cell)), 1)
	H = maxi(int(ceil(size.y / cell)), 1)
	amount.resize(W * H * N)
	for c in W * H:
		for e in N:
			amount[c * N + e] = per_cell[e]


func cell_at(p: Vector3) -> int:
	var x := clampi(int(p.x / cell), 0, W - 1)
	var z := clampi(int(p.z / cell), 0, H - 1)
	return x + W * z


## Takes up to `want` of element e from cell c; returns what it got.
func take(c: int, e: int, want: float) -> float:
	var k := c * N + e
	var got := minf(amount[k], maxf(want, 0.0))
	amount[k] -= got
	return got


## Growth of mass g from cell c, in the proportions comp (fractions summing to 1): limited
## by the scarcest element. The elements go into elem[base .. base + N). Returns the mass
## actually grown. (Done in here: reading `soil.amount` from outside while take() writes it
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
		amount[o + k] -= v
		elem[base + k] += v
	return g


func give(c: int, e: int, v: float) -> void:
	amount[c * N + e] += v


## Total of each element in the soil (for the graphs and the conservation check).
func totals() -> PackedFloat32Array:
	var t := PackedFloat32Array()
	t.resize(N)
	for c in W * H:
		for e in N:
			t[e] += amount[c * N + e]
	return t

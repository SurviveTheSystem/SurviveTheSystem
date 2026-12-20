class_name EvoSpatial
extends RefCounted
## Contact grid (x, z): which agents are in which cell, rebuilt every step (counting sort:
## no allocation). Brains look for food, danger and family in the cells around them.
##   items[cell_start[c] .. cell_start[c + 1]) = the slots of the agents in cell c
## A world has two: one for movers (alive, tier 1: rebuilt every step) and one for what
## stays still (plants and corpses: many; rebuilt every few steps, looked at nearest first).

var cell := 8.0
var W := 1
var H := 1
var cell_start := PackedInt32Array()
var items := PackedInt32Array()
var _cell_of := PackedInt32Array()            # per slot: its cell (-1 = not in the grid)
var _fill := PackedInt32Array()


func setup(world_size: Vector2, cell_size: float) -> void:
	cell = cell_size
	W = maxi(int(ceil(world_size.x / cell)), 1)
	H = maxi(int(ceil(world_size.y / cell)), 1)
	cell_start.resize(W * H + 1)
	_fill.resize(W * H)


func cell_of(p: Vector3) -> int:
	return clampi(int(p.x / cell), 0, W - 1) + W * clampi(int(p.z / cell), 0, H - 1)


var _list := PackedInt32Array()                # build_still: the slots to sort


## The alive movers (pop.movers) into their cells.
func build_movers(pop: EvoPopulation) -> void:
	_sort(pop, pop.movers, pop.movers.size())


## Plants (alive, tier 0) and corpses into their cells. The world calls this only every
## few steps: users check that a slot is still a plant or a corpse.
func build_still(pop: EvoPopulation) -> void:
	var state := pop.state
	var tier := pop.tier
	if _list.size() < pop.count:
		_list.resize(pop.capacity)
	var n := 0
	for i in pop.count:
		var st := state[i]
		if st == EvoPopulation.CORPSE or (st == EvoPopulation.ALIVE and tier[i] == 0):
			_list[n] = i
			n += 1
	_sort(pop, _list, n)


## Counting sort of the first n slots of `list` by cell (no allocation once warmed up).
func _sort(pop: EvoPopulation, list: PackedInt32Array, n: int) -> void:
	var pos := pop.pos
	var inv := 1.0 / cell
	if _cell_of.size() < n:
		_cell_of.resize(maxi(n, 64) * 2)
	if items.size() < n:
		items.resize(maxi(n, 64) * 2)
	cell_start.fill(0)
	for k in n:
		var q := pos[list[k]]
		var c := clampi(int(q.x * inv), 0, W - 1) + W * clampi(int(q.z * inv), 0, H - 1)
		_cell_of[k] = c
		cell_start[c + 1] += 1
	for c in W * H:
		cell_start[c + 1] += cell_start[c]
	for c in W * H:
		_fill[c] = cell_start[c]
	for k in n:
		var c := _cell_of[k]
		items[_fill[c]] = list[k]
		_fill[c] += 1


## The cells within `radius` of p (wrapping), ring by ring from the nearest: into `around`.
## ring_end[r] = how many cells up to and with ring r (ring 0 = p's own cell). Returns the
## count. (Packed arrays are copied when passed to a function: results stay in members.)
## One world = one thread: only that world's systems call this.
var around := PackedInt32Array()
var ring_end := PackedInt32Array()
var rings := 0

func cells_around(p: Vector3, radius: float) -> int:
	var r := mini(int(ceil(radius / cell)), (mini(W, H) - 1) / 2)
	var cx := clampi(int(p.x / cell), 0, W - 1)
	var cz := clampi(int(p.z / cell), 0, H - 1)
	var need := (2 * r + 1) * (2 * r + 1)
	if around.size() < need:
		around.resize(need)
	rings = r + 1
	if ring_end.size() < rings:
		ring_end.resize(rings)
	around[0] = cx + W * cz
	ring_end[0] = 1
	var n := 1
	for k in range(1, r + 1):
		var z0 := W * posmod(cz - k, H)
		var z1 := W * posmod(cz + k, H)
		for dx in range(-k, k + 1):
			var x := posmod(cx + dx, W)
			around[n] = x + z0
			around[n + 1] = x + z1
			n += 2
		var x0 := posmod(cx - k, W)
		var x1 := posmod(cx + k, W)
		for dz in range(-k + 1, k):
			var z := W * posmod(cz + dz, H)
			around[n] = x0 + z
			around[n + 1] = x1 + z
			n += 2
		ring_end[k] = n
	return n

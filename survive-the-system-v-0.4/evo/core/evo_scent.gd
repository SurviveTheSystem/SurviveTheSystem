class_name EvoScent
extends RefCounted
## Scent fields on a coarse grid (x, z): one channel per element (every body smells of what
## it's made of, stronger when bigger) + ROT (corpses). Every step, 1/`every` of the bodies
## lay their scent (deposit_part: the cost is spread over the steps); every `every` steps
## the old scent fades and spreads to the neighbour cells, and the new scent is added.
## An agent smells food as: sum over channels of (its diet for that element) x scent,
## plus rot x its scavenge gene. The gradient of that = where food is.

const N := EvoRegistry.ELEMENTS
const C := N + 1                               # channels: elements + rot
const ROT := N

var cell := 10.0
var W := 1
var H := 1
var field := PackedFloat32Array()              # C per cell (the scent)
var _tmp := PackedFloat32Array()
var _dep := PackedFloat32Array()              # scent laid since the last update
var every := 10                                # steps between updates
var fade := 0.6                                # part of the old scent kept per update
var spread := 0.15                             # part given to each of the 4 neighbours


func setup(world_size: Vector2, cell_size: float) -> void:
	cell = cell_size
	W = maxi(int(ceil(world_size.x / cell)), 1)
	H = maxi(int(ceil(world_size.y / cell)), 1)
	field.resize(W * H * C)
	_tmp.resize(W * H * C)
	_dep.resize(W * H * C)
	_dep.fill(0.0)
	field.fill(0.0)


func cell_of(p: Vector3) -> int:
	return clampi(int(p.x / cell), 0, W - 1) + W * clampi(int(p.z / cell), 0, H - 1)


## This step's share of the bodies (one in `every`, each on its own step) lay their scent.
func deposit_part(pop: EvoPopulation, tick: int) -> void:
	var state := pop.state
	var pos := pop.pos
	var elem := pop.elem
	var biomass := pop.biomass
	var inv := 1.0 / cell
	for i in range(tick % every, pop.count, every):
		var st := state[i]
		if st == EvoPopulation.FREE:
			continue
		var q := pos[i]
		var c := (clampi(int(q.x * inv), 0, W - 1) + W * clampi(int(q.z * inv), 0, H - 1)) * C
		if st == EvoPopulation.CORPSE:
			_dep[c + ROT] += biomass[i]
		else:
			for k in N:
				_dep[c + k] += elem[i * N + k]


func update(_pop: EvoPopulation) -> void:
	# Fade + spread (wrapping), into _tmp
	var keep := fade * (1.0 - 4.0 * spread)
	for z in H:
		for x in W:
			var c := x + W * z
			var l := posmod(x - 1, W) + W * z
			var r := posmod(x + 1, W) + W * z
			var u := x + W * posmod(z - 1, H)
			var d := x + W * posmod(z + 1, H)
			for k in C:
				_tmp[c * C + k] = field[c * C + k] * keep + fade * spread * (field[l * C + k] \
						+ field[r * C + k] + field[u * C + k] + field[d * C + k])
	# The scent laid since the last update
	for k in W * H * C:
		_tmp[k] += _dep[k]
	_dep.fill(0.0)
	var t := field
	field = _tmp
	_tmp = t


## Food smell for an agent with this diet (N values) and scavenge gene, at p:
## Vector4(gradient x, 0, gradient z, strength here).
func food_smell(p: Vector3, diet: PackedFloat32Array, scavenge: float) -> Vector4:
	var x := clampi(int(p.x / cell), 0, W - 1)
	var z := clampi(int(p.z / cell), 0, H - 1)
	var here := _value(x, z, diet, scavenge)
	var gx := _value(posmod(x + 1, W), z, diet, scavenge) - _value(posmod(x - 1, W), z, diet, scavenge)
	var gz := _value(x, posmod(z + 1, H), diet, scavenge) - _value(x, posmod(z - 1, H), diet, scavenge)
	return Vector4(gx, 0.0, gz, here)


func _value(x: int, z: int, diet: PackedFloat32Array, scavenge: float) -> float:
	var o := (x + W * z) * C
	var v := field[o + ROT] * scavenge
	for k in N:
		v += field[o + k] * diet[k]
	return v

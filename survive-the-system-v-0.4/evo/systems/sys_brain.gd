extends EvoSystem
## Senses + utility AI, for agents that move (tier 1), each every `think_every` steps (its
## own gene; staggered so they don't all think on the same step).
##
## SENSE (contact grid, within sense_range, wrapping):
##   food    the best thing it can eat: value = how much of the target's body it digests
##           (diet genes x the target's elements), per distance. Plants: any. Living movers:
##           only if not much bigger than itself. Corpses: only scavengers (scavenge gene).
##   threat  the closest mover that could eat IT (its diet values my body) and isn't smaller
##   kin     same lineage around (count, and their centre)
##   crowd   other movers around
## Two grids (EvoWorld): movers are all looked at; plants and corpses (many) nearest first,
## stopping after FOOD_ENOUGH candidates once food is found (or FOOD_MAX in all).
##   smell   no food in sight: the food scent's gradient (EvoScent), x its smell gene
## THINK: inputs (EvoBrainDefs.INPUTS, 0..1) -> each action's score -> the best one = mode.

const NI := EvoPopulation.NI
const FOOD_ENOUGH := 12                      # plants/corpses looked at, once food is found
const FOOD_MAX := 40                         # plants/corpses looked at, at most
const MOVERS_MAX := 32                       # movers looked at (then the ring is finished)

var _thk := EvoRegistry.index_of("think_every")
var _range := EvoRegistry.index_of("sense_range")
var _smell := EvoRegistry.index_of("smell")
var _bite := EvoRegistry.index_of("bite")
var _scav := EvoRegistry.index_of("scavenge")
var _diet := EvoRegistry.index_of("diet_0")
var _maxs := EvoRegistry.index_of("max_size")
var _wid := EvoRegistry.index_of("width")
var _aging := EvoRegistry.index_of("aging")
var _commit := EvoRegistry.index_of("commitment")
# Index of each input in EvoBrainDefs.INPUTS (a new input: one line here, one in sense())
var _i_hunger := EvoBrainDefs.input_index("hunger")
var _i_grown := EvoBrainDefs.input_index("grown")
var _i_food_near := EvoBrainDefs.input_index("food_near")
var _i_food_quality := EvoBrainDefs.input_index("food_quality")
var _i_food_scent := EvoBrainDefs.input_index("food_scent")
var _i_food_any := EvoBrainDefs.input_index("food_any")
var _i_threat_near := EvoBrainDefs.input_index("threat_near")
var _i_kin_near := EvoBrainDefs.input_index("kin_near")
var _i_crowd := EvoBrainDefs.input_index("crowd")
var _i_light := EvoBrainDefs.input_index("light")
var _i_age := EvoBrainDefs.input_index("age")
var _diet_v := PackedFloat32Array()


func _init() -> void:
	name = "brain"
	every_label = "Brains: think every (x the think_every gene)"
	_diet_v.resize(EvoRegistry.ELEMENTS)


# This step's arrays (looked up once per step: reading `p.x` from another object costs a
# lookup each time). Shared, not copied; the packed ones are let go after the step.
var _G := 0
var _gen := PackedFloat32Array()
var _tier := PackedByteArray()
var _lineage := PackedInt32Array()
var _state: Array[int] = []
var _pos: Array[Vector3] = []
var _size: Array[float] = []
var _elem: Array[float] = []
var _biomass: Array[float] = []
var _energy: Array[float] = []
var _age: Array[float] = []
var _food: Array[int] = []
var _threat: Array[int] = []
var _kin_off: Array[Vector3] = []
var _scent_dir: Array[Vector3] = []
var _inputs: Array[float] = []


func tick(w: EvoWorld, _dt: float) -> void:
	var p: EvoPopulation = w.pop
	_G = p.genes
	_gen = p.genome
	_tier = p.tier
	_lineage = p.lineage
	_state = p.state
	_pos = p.pos
	_size = p.size
	_elem = p.elem
	_biomass = p.biomass
	_energy = p.energy
	_age = p.age
	_food = p.food
	_threat = p.threat
	_kin_off = p.kin_off
	_scent_dir = p.scent_dir
	_inputs = p.inputs
	var mode := p.mode
	var list := p.movers
	for i: int in list:
		if _state[i] != EvoPopulation.ALIVE:
			continue
		var think := maxi(int(_gen[i * _G + _thk]) * every, 1)
		if (i + w.tick) % think != 0:
			continue
		sense(w, i)
		mode[i] = choose(w, i)
	_gen = PackedFloat32Array()                   # let go (see EvoWorld.queue_birth)
	_tier = PackedByteArray()
	_lineage = PackedInt32Array()


## What agent i perceives -> its food / threat targets and its input values.
## (Called by tick: uses the arrays it looked up.)
func sense(w: EvoWorld, i: int) -> void:
	var G := _G
	var N := EvoRegistry.ELEMENTS
	var o := i * G
	var me := _pos[i]
	var my_size := _size[i]
	var rng: float = _gen[o + _range]
	var r2 := rng * rng
	var bite: float = _gen[o + _bite]
	var scav: float = _gen[o + _scav]
	for k in N:
		_diet_v[k] = _gen[o + _diet + k]
	var best_food := -1
	var best_score := 0.0
	var food_d := INF
	var food_v := 0.0
	var thr := -1
	var thr_d := INF
	var kin := 0
	var kin_sum := Vector3.ZERO
	var crowd := 0
	var sx := w.size.x
	var sz := w.size.y
	var my_line := _lineage[i]
	var my_mass := maxf(_biomass[i], 1e-6)

	# 1) Movers around: nearest cells first, up to MOVERS_MAX. Threat, kin, crowd, prey.
	var mg: EvoSpatial = w.grid_movers
	var nc := mg.cells_around(me, rng)
	var around := mg.around                       # (locals: no lookup per item)
	var start := mg.cell_start
	var items := mg.items
	var ring_end := mg.ring_end
	var seen := 0
	var ring := 0
	for ci in nc:
		if ci == ring_end[ring]:                  # a ring done: enough?
			ring += 1
			if seen >= MOVERS_MAX:
				break
		var c := around[ci]
		for k in range(start[c], start[c + 1]):
			var j := items[k]
			if j == i:
				continue
			var q := _pos[j]
			var dx := q.x - me.x
			dx -= sx * roundf(dx / sx)
			var dz := q.z - me.z
			dz -= sz * roundf(dz / sz)
			var d2 := dx * dx + dz * dz
			if d2 > r2:
				continue
			seen += 1
			crowd += 1
			if seen > MOVERS_MAX * 2:                 # a dense herd: enough
				break
			var sj := _size[j]
			# Prey: not much bigger than me
			if bite > 0.05 and my_size >= sj * 0.8:
				var v := _value(j)
				if v > 0.12:
					var dist := sqrt(d2)
					var s := v * minf(_biomass[j], 1.0) / (1.0 + dist)
					if s > best_score:
						best_score = s
						best_food = j
						food_d = dist
						food_v = v
			# Kin
			if _lineage[j] == my_line:
				kin += 1
				kin_sum += Vector3(dx, q.y - me.y, dz)
			# Threat: it could eat me, and isn't smaller
			var jo := j * G
			if sj >= my_size * 0.8 and _gen[jo + _bite] > 0.05 and d2 < thr_d * thr_d:
				var tv := 0.0
				for e in N:
					tv += _gen[jo + _diet + e] * _elem[i * N + e]
				if tv / my_mass > 0.25:
					thr = j
					thr_d = sqrt(d2)

	# 2) Plants and corpses (many): nearest cells first; stop once enough were looked at
	#    (FOOD_ENOUGH after finding food, FOOD_MAX in all). Only for agents that bite.
	if bite > 0.05:
		var sg: EvoSpatial = w.grid_still
		nc = sg.cells_around(me, rng)
		around = sg.around
		start = sg.cell_start
		items = sg.items
		ring_end = sg.ring_end
		var checks := 0
		ring = 0
		for ci in nc:
			if ci == ring_end[ring]:              # a ring done: enough?
				ring += 1
				if checks >= FOOD_MAX or (best_food >= 0 and checks >= FOOD_ENOUGH):
					break
			var c := around[ci]
			for k in range(start[c], start[c + 1]):
				var j := items[k]
				# (this grid is rebuilt every few steps: is it still a plant or a corpse?)
				var st := _state[j]
				if st == EvoPopulation.FREE or (st == EvoPopulation.ALIVE and _tier[j] != 0):
					continue
				var q := _pos[j]
				var dx := q.x - me.x
				dx -= sx * roundf(dx / sx)
				var dz := q.z - me.z
				dz -= sz * roundf(dz / sz)
				var d2 := dx * dx + dz * dz
				if d2 > r2:
					continue
				var v := 0.0
				if st == EvoPopulation.CORPSE:
					if scav <= 0.01:
						continue
					v = scav * (0.5 + 0.5 * _value(j))
				else:
					v = _value(j)
				checks += 1
				if v > 0.12:
					var dist := sqrt(d2)
					var s := v * minf(_biomass[j], 1.0) / (1.0 + dist)
					if s > best_score:
						best_score = s
						best_food = j
						food_d = dist
						food_v = v
				if checks >= FOOD_MAX:                # dense plants: don't finish the cell
					break
			if checks >= FOOD_MAX:
				break
	_food[i] = best_food
	_threat[i] = thr
	_kin_off[i] = kin_sum / kin if kin > 0 else Vector3.ZERO

	# Smell (food out of sight)
	var smell: float = _gen[o + _smell]
	var scent := 0.0
	_scent_dir[i] = Vector3.ZERO
	if smell > 0.01 and bite > 0.05:
		var sm: Vector4 = w.scent.food_smell(me, _diet_v, scav)
		scent = clampf(sm.w * smell * w.rules.scent_scale, 0.0, 1.0)
		var g := Vector3(sm.x, 0.0, sm.z)
		if g.length_squared() > 1e-8:
			_scent_dir[i] = g.normalized()

	# Inputs (0..1). A new input: compute it here (its id from EvoBrainDefs.INPUTS)
	var cap: float = maxf(_biomass[i] * w.rules.energy_cap, 1e-6)
	var b := i * NI
	_inputs[b + _i_hunger] = clampf(1.0 - _energy[i] / cap, 0.0, 1.0)
	_inputs[b + _i_grown] = clampf(_biomass[i] / maxf(EvoLight.adult_mass(_gen, o, w.light.stem, w.light.lme), 1e-6), 0.0, 1.0)
	var near := 1.0 - food_d / rng if best_food >= 0 else 0.0
	_inputs[b + _i_food_near] = clampf(near, 0.0, 1.0)
	_inputs[b + _i_food_quality] = clampf(food_v, 0.0, 1.0)
	_inputs[b + _i_food_scent] = scent
	_inputs[b + _i_food_any] = maxf(1.0 if best_food >= 0 else 0.0, scent)
	_inputs[b + _i_threat_near] = clampf(1.0 - thr_d / rng, 0.0, 1.0) if thr >= 0 else 0.0
	_inputs[b + _i_kin_near] = clampf(kin / 5.0, 0.0, 1.0)
	_inputs[b + _i_crowd] = clampf(crowd / 12.0, 0.0, 1.0)
	_inputs[b + _i_light] = w.soil.light
	_inputs[b + _i_age] = clampf(_age[i] * _gen[o + _aging] * float(w.rules.get("aging_speed", 0.05)), 0.0, 1.0)   # its wear


## How much of agent j's body this agent digests (diet x j's element fractions), 0..1.
func _value(j: int) -> float:
	var N := EvoRegistry.ELEMENTS
	var v := 0.0
	for k in N:
		v += _diet_v[k] * _elem[j * N + k]
	return v / maxf(_biomass[j], 1e-6)


## The best action for agent i now (from its last inputs).
func choose(w: EvoWorld, i: int) -> int:
	var scores := score_all(w.pop, i)
	var best := 0
	for a in scores.size():
		if scores[a] > scores[best]:
			best = a
	return best


## Every action's score for agent i (also shown by the inspector).
static var _w_idx := PackedInt32Array()        # per action: gene index of its weight
static var _c_idx := PackedInt32Array()        # per action x consideration: its input gene
static var _commit_idx := -1

static func score_all(p: EvoPopulation, i: int) -> PackedFloat32Array:
	var na := EvoBrainDefs.ACTIONS.size()
	var nc := EvoBrainDefs.CONSIDERATIONS
	if _w_idx.size() != na:
		_w_idx.resize(na)
		_c_idx.resize(na * nc)
		for a in na:
			_w_idx[a] = EvoRegistry.action_weight_index(a)
			for c in nc:
				_c_idx[a * nc + c] = EvoRegistry.consideration_index(a, c)
		_commit_idx = EvoRegistry.index_of("commitment")
	var o := i * p.genes
	var b := i * NI
	var out := PackedFloat32Array()
	out.resize(na)
	for a in na:
		var s: float = p.genome[o + _w_idx[a]]
		if s > 0.0:
			for c in nc:
				var ci := o + _c_idx[a * nc + c]
				var inp := int(p.genome[ci])
				if inp <= 0 or inp >= NI:
					continue
				s *= EvoBrainDefs.curve(int(p.genome[ci + 1]), p.inputs[b + inp],
						p.genome[ci + 2], p.genome[ci + 3], p.genome[ci + 4] > 0.5)
			if a == p.mode[i]:
				s *= p.genome[o + _commit_idx]
		out[a] = s
	return out

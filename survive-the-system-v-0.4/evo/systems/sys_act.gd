extends EvoSystem
## Does what each mover's brain chose (its mode), every step: a desired velocity per action,
## steering towards it, then moving (wrapping). Flyers keep an altitude (flight gene) and
## come down to eat. FORAGE also eats: next to its food, it bites every step.
##
## TO ADD AN ACTION: its movement in _desired_velocity (match on its id).
##
## Eating (matter is conserved): a bite moves elements from the food's body:
##   energy  = each element bitten x how well it digests it (diet) x digest x food_energy
##   growth  = the bitten elements build its own body (in its proportions) if it's growing
##   the rest goes back to the soil (droppings)
## A plant bitten down to nothing dies; a living mover dies once it lost too much mass.

var _mob := EvoRegistry.index_of("mobility")
var _fly := EvoRegistry.index_of("flight")
var _bite := EvoRegistry.index_of("bite")
var _dig := EvoRegistry.index_of("digest")
var _diet := EvoRegistry.index_of("diet_0")
var _scav := EvoRegistry.index_of("scavenge")
var _comp := EvoRegistry.index_of("comp_0")
var _maxs := EvoRegistry.index_of("max_size")
var _wid := EvoRegistry.index_of("width")
var _seeds := EvoRegistry.index_of("seeds")
var _litter := EvoRegistry.index_of("litter")
var _growth := EvoRegistry.index_of("growth")
var _store: Array[float] = []
var _ids: Array = []                           # action index -> id


func _init() -> void:
	name = "act"
	for a in EvoBrainDefs.ACTIONS:
		_ids.append(a["id"])


# This step's arrays (looked up once per step). Shared, not copied; packed ones let go after.
var _G := 0
var _gen := PackedFloat32Array()
var _tier := PackedByteArray()
var _state: Array[int] = []
var _pos: Array[Vector3] = []
var _vel: Array[Vector3] = []
var _size: Array[float] = []
var _elem: Array[float] = []
var _biomass: Array[float] = []
var _energy: Array[float] = []
var _stage: Array[int] = []
var _mode: Array[int] = []
var _food: Array[int] = []
var _threat: Array[int] = []
var _kin_off: Array[Vector3] = []
var _scent_dir: Array[Vector3] = []
var _wand: Array[float] = []


func tick(w: EvoWorld, dt: float) -> void:
	var p: EvoPopulation = w.pop
	_G = p.genes
	_gen = p.genome
	_tier = p.tier
	_state = p.state
	_pos = p.pos
	_vel = p.vel
	_size = p.size
	_elem = p.elem
	_biomass = p.biomass
	_energy = p.energy
	_store = p.seed_store
	_stage = p.stage
	_mode = p.mode
	_food = p.food
	_threat = p.threat
	_kin_off = p.kin_off
	_scent_dir = p.scent_dir
	_wand = p.wander
	var r: Dictionary = w.rules
	var G := _G
	var list := p.movers
	for i: int in list:
		if _state[i] != EvoPopulation.ALIVE:
			continue
		var o := i * G
		var speed: float = _gen[o + _mob] * r.max_speed
		var flyer: float = _gen[o + _fly]
		if flyer > 0.05:
			speed = maxf(speed, flyer * r.max_speed)      # flying is moving too
		var want: Vector3
		if i == w.controlled:                     # the player's keys (EvoPlay), not its brain
			want = Vector3(w.control.x, 0.0, w.control.y) * speed
		else:
			want = _desired_velocity(w, i, speed, dt)
		# Steering: velocity moves towards the wanted one (acceleration ~ speed)
		var v := _vel[i]
		var flat := Vector3(v.x, 0.0, v.z).move_toward(Vector3(want.x, 0.0, want.z), maxf(speed, 0.5) * 3.0 * dt)
		var q := _pos[i] + flat * dt
		# Altitude: flyers cruise at their height, land to eat or rest
		var alt := 0.0
		if flyer > 0.05:
			alt = flyer * r.fly_height
			var mode_id: String = _ids[_mode[i]]
			if mode_id == "rest" or (mode_id == "forage" and _food[i] >= 0 \
					and w.delta(_pos[i], _pos[_food[i]]).length() < 6.0):
				alt = 0.0
		var y0 := _pos[i].y
		q.y = move_toward(y0, alt, maxf(speed, 1.0) * 0.8 * dt)
		_vel[i] = Vector3(flat.x, (q.y - y0) / maxf(dt, 1e-6), flat.z)
		_pos[i] = w.wrap_pos(q)
	_gen = PackedFloat32Array()                   # let go (see EvoWorld.queue_birth)
	_tier = PackedByteArray()


## Where agent i wants to go, for its current action.
func _desired_velocity(w: EvoWorld, i: int, speed: float, dt: float) -> Vector3:
	match _ids[_mode[i]]:
		"forage":
			var f := _food[i]
			if f >= 0 and _state[f] != EvoPopulation.FREE:
				var d: Vector3 = w.delta(_pos[i], _pos[f])
				d.y = 0.0
				var reach := (_size[i] + _size[f]) * 0.5 + 0.3
				if d.length() <= reach:
					_bite_food(w, i, f, dt)
					return Vector3.ZERO
				return d.normalized() * speed
			if _scent_dir[i] != Vector3.ZERO:
				return _scent_dir[i] * speed            # follows the smell
			return _wander(w, i, speed * 0.6, dt)
		"flee":
			var t := _threat[i]
			if t >= 0 and _state[t] == EvoPopulation.ALIVE:
				var d: Vector3 = w.delta(_pos[t], _pos[i])
				d.y = 0.0
				if d.length_squared() > 1e-6:
					return d.normalized() * speed
			return _wander(w, i, speed, dt)
		"flock":
			var k := _kin_off[i]
			k.y = 0.0
			var to_kin := k.normalized() * speed * 0.6 if k.length() > 2.0 else Vector3.ZERO
			return to_kin + _wander(w, i, speed * 0.3, dt)
		"rest":
			return Vector3.ZERO
	return _wander(w, i, speed * 0.5, dt)               # "wander", and any unknown action


func _wander(w: EvoWorld, i: int, speed: float, dt: float) -> Vector3:
	var a := _wand[i] + w.rng.randf_range(-2.0, 2.0) * dt
	_wand[i] = a
	return Vector3(cos(a), 0.0, sin(a)) * speed


## Agent i bites food f.
func _bite_food(w: EvoWorld, i: int, f: int, dt: float) -> void:
	var r: Dictionary = w.rules
	var G := _G
	var N := EvoRegistry.ELEMENTS
	var o := i * G
	var have := _biomass[f]
	if have <= 1e-6:
		return
	var amount := minf(_gen[o + _bite] * r.bite_rate * maxf(_size[i], 0.2) * dt, have)
	var share := amount / have
	var corpse := _state[f] == EvoPopulation.CORPSE
	var digest: float = _gen[o + _dig]
	var scav: float = _gen[o + _scav]
	var gained := 0.0
	var got := PackedFloat32Array()
	got.resize(N)
	for k in N:
		var v := _elem[f * N + k] * share
		_elem[f * N + k] -= v
		got[k] = v
		var d: float = _gen[o + _diet + k]
		if corpse:
			d *= scav                                  # rotten: only scavengers get much
		gained += v * d
	_biomass[f] = have - amount
	if _tier[f] != 0 or _state[f] != EvoPopulation.ALIVE:   # (a living plant keeps its shape)
		_size[f] = EvoPopulation.size_of(_biomass[f])
	var cap: float = _biomass[i] * r.energy_cap
	_energy[i] = minf(_energy[i] + gained * digest * r.food_energy, maxf(cap, _energy[i]))

	# Healing from food: the bitten elements build its own body back to its life stage's
	var target := EvoLight.adult_mass(_gen, o, w.light.lme)
	var mass := _biomass[i]
	if mass < target and _energy[i] > 0.0:
		var total := 0.0
		for k in N:
			total += _gen[o + _comp + k]
		var g := minf(target - mass, _energy[i] / r.grow_cost)
		for k in N:
			var c: float = _gen[o + _comp + k] / maxf(total, 1e-6)
			if c > 1e-6:
				g = minf(g, got[k] / c)
		if g > 1e-6:
			for k in N:
				var c: float = _gen[o + _comp + k] / maxf(total, 1e-6)
				_elem[i * N + k] += c * g
				got[k] -= c * g
			_biomass[i] = mass + g
			_size[i] = EvoPopulation.size_of(mass + g)
			_energy[i] -= g * r.grow_cost
	# Its building store (its next life stage's extra matter, paid at the jump:
	# sys_lifecycle): what it eats beyond its body fills it, in its proportions, at its growth
	# rate at most (growth x grow_rate x its mass per s)
	var p: EvoPopulation = w.pop
	var whole := _biomass[i] >= target * 0.999
	if whole and _stage[i] < p.nstages[i] - 1:
		var need := p.stage_mass(i, _stage[i] + 1, w.light.lme) - _biomass[i] - p.build[i]
		var put := minf(_gen[o + _growth] * float(r.grow_rate) * _biomass[i] * dt, need)
		var total := 0.0
		for k in N:
			total += _gen[o + _comp + k]
		for k in N:
			var c: float = _gen[o + _comp + k] / maxf(total, 1e-6)
			if c > 1e-6:
				put = minf(put, got[k] / c)
		if put > 1e-6:
			for k in N:
				var c: float = _gen[o + _comp + k] / maxf(total, 1e-6)
				_elem[i * N + k] += c * put
				got[k] -= c * put
			p.build[i] += put
	# In a stage that makes seeds: what it eats beyond that fills its litter, in its
	# proportions, at its growth rate at most (as a plant's seeds; grow_cost + child_energy
	# per unit). A child: a newborn with its first stage's body.
	if whole and _gen[o + _seeds] >= 0.5:
		var lit := p.stage_mass(i, 0, w.light.lme) * maxi(int(_gen[o + _litter]), 1)
		var put := minf(_gen[o + _growth] * float(r.grow_rate) * lit * dt, 2.0 * lit - _store[i])
		var total := 0.0
		for k in N:
			total += _gen[o + _comp + k]
		for k in N:
			var c: float = _gen[o + _comp + k] / maxf(total, 1e-6)
			if c > 1e-6:
				put = minf(put, got[k] / c)
		if put > 1e-6:
			for k in N:
				var c: float = _gen[o + _comp + k] / maxf(total, 1e-6)
				_elem[i * N + k] += c * put
				got[k] -= c * put
			_store[i] += put
			_energy[i] -= put * (float(r.grow_cost) + float(r.child_energy))
	# The rest: droppings, back to the soil
	var cell: int = w.soil.cell_at(_pos[i])
	for k in N:
		if got[k] > 0.0:
			w.soil.give(cell, k, got[k])

	# The food: a plant bitten down to nothing dies; a mover dies once it's down to 60 % of
	# its life stage's body (it can't lose more and live)
	if not corpse:
		if _biomass[f] < 0.005:
			w.kill(f, "eaten")
		elif _tier[f] == 1:
			var fo := f * G
			var adult := EvoLight.adult_mass(_gen, fo, w.light.lme)
			if _biomass[f] < adult * 0.6:
				w.kill(f, "eaten")

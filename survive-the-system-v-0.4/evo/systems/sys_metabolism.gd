extends EvoSystem
## Energy in (photosynthesis), energy out (upkeep), and growth: building body mass from
## soil elements, in the body's own proportions (composition genes). Out of energy: dies.
## Movers are ticked every step; plants (tier 0) every `every` steps (with
## that much more time): they cost a fraction of a moving agent.

# Gene indices (looked up once: string lookups are slow in the loop)
var _photo := EvoRegistry.index_of("photo")
var _lo := EvoRegistry.index_of("light_opt")
var _wid := EvoRegistry.index_of("width")
var _side := 1.0                                  # rule side_light
var _fall := 1.0                                  # rule light_falloff
var _lcexp := 0.5                                 # rule leaf_cost_exp
var _uptake := EvoRegistry.index_of("uptake")
var _mob := EvoRegistry.index_of("mobility")
var _fly := EvoRegistry.index_of("flight")
var _def := EvoRegistry.index_of("defence")
var _maxs := EvoRegistry.index_of("max_size")
var _seeds := EvoRegistry.index_of("seeds")
var _sres := EvoRegistry.index_of("stage_reserve")
var _growth := EvoRegistry.index_of("growth")
var _comp := EvoRegistry.index_of("comp_0")      # comp_0 .. comp_N-1 follow each other
var _litter := EvoRegistry.index_of("litter")
var _aging := EvoRegistry.index_of("aging")


func _init() -> void:
	name = "metabolism"
	every = 8
	every_label = "Plant metabolism (movers: every step)"


# This step's world, rules and arrays: looked up once per step (reading `p.x` from another
# object, or a rule from the rules Dictionary, costs a lookup each time). Arrays are shared.
var _w: EvoWorld
var _soil: EvoSoil
var _gen := PackedFloat32Array()
var _tier := PackedByteArray()
var _state: Array[int] = []
var _pos: Array[Vector3] = []
var _vel: Array[Vector3] = []
var _energy: Array[float] = []
var _elem: Array[float] = []
var _biomass: Array[float] = []
var _size: Array[float] = []
var _stage: Array[int] = []
var _build: Array[float] = []                    # per agent: its building store (next stage's matter)
var _pop: EvoPopulation
var _comp_v := PackedFloat32Array()
var _shade: Array[float] = []                    # per agent: canopy shade (EvoLight)
var _share: Array[float] = []                    # per agent: its share of its layer (EvoLight)
var _reserve: Array[float] = []                  # per agent: its seed reserve
var _lightgrid: EvoLight
# rules
var _sun := 0.0                                  # sky light (day / night), 0..1
var _rate := 0.0                                 # photo_rate
var _upkeep := 0.0
var _gup := 0.3                                   # growth_upkeep
var _lup := 0.4                                   # life_upkeep
var _lhalf := 2000.0                              # life_half
var _bsup := 0.08                                 # branch_support
var _bexp := 1.0                                  # branch_height_exp
var _hcost := 0.2                                 # crown_height_cost
var _agesp := 0.05                                # aging_speed
var _child_e := 6.0                               # child_energy
var _store: Array[float] = []
var _lme := 0.5                                   # leaf_mass_exp
var _excl := false                                # plants take room (EvoWorld.solid)
var _move_c := 0.0
var _fly_c := 0.0
var _def_c := 0.0
var _photo_c := 0.0
var _grow_rate := 0.0
var _uptake_rate := 0.0
var _grow_cost := 1.0
var _cap := 0.0
var _keep := 0.5                                 # seed_keep: share of its store an adult plant keeps
var _inv_speed := 0.0


func tick(w: EvoWorld, dt: float) -> void:
	var p: EvoPopulation = w.pop
	var r: Dictionary = w.rules
	_w = w
	_soil = w.soil
	_gen = p.genome
	_tier = p.tier
	_state = p.state
	_pos = p.pos
	_vel = p.vel
	_energy = p.energy
	_elem = p.elem
	_biomass = p.biomass
	_size = p.size
	_stage = p.stage
	_build = p.build
	_pop = p
	_comp_v.resize(EvoRegistry.ELEMENTS)
	_sun = w.soil.light
	_rate = r.photo_rate
	_shade = p.light
	_share = p.share
	_reserve = p.reserve
	_lightgrid = w.light
	_upkeep = r.upkeep_base
	_gup = float(r.get("growth_upkeep", 0.3))
	_side = float(r.get("side_light", 1.0))
	_fall = maxf(float(r.get("light_falloff", 1.0)), 0.05)
	_lcexp = float(r.get("leaf_cost_exp", 0.5))
	_lup = float(r.get("life_upkeep", 0.4))
	_lhalf = float(r.get("life_half", 2000.0))
	_bsup = float(r.get("branch_support", 0.08))
	_bexp = float(r.get("branch_height_exp", 1.0))
	_hcost = float(r.get("crown_height_cost", 0.2))
	_agesp = float(r.get("aging_speed", 0.05))
	_child_e = float(r.child_energy)
	_store = p.seed_store
	_move_c = r.move_cost
	_fly_c = r.flight_cost
	_def_c = r.defence_cost
	_photo_c = r.photo_cost
	_lme = w.light.lme
	_excl = w.solid
	_grow_rate = r.grow_rate
	_uptake_rate = r.uptake_rate
	_grow_cost = maxf(r.grow_cost, 1e-6)
	_cap = r.energy_cap
	_keep = float(r.get("seed_keep", 0.5))
	_inv_speed = 1.0 / maxf(r.max_speed, 0.01)
	var G := p.genes

	# Movers: every step (a function per agent: there are few)
	var list := p.movers
	for i: int in list:
		if _state[i] == EvoPopulation.ALIVE:
			_mover(i, i * G, dt)

	# Plants: every `every` steps, each on its own step. Written out in the loop (no
	# function call per plant); growth only for those still growing.
	var S := maxi(every, 1)
	var step := dt * S
	var gen := _gen
	var tier := _tier
	var state := _state
	var energy := _energy
	var biomass := _biomass
	var size := _size
	var sun := _sun
	var rate_step := _rate * step
	var shade := _shade
	var share := _share
	var reserve := _reserve
	var upkeep_step := _upkeep * step
	var def_step := _def_c * step
	var mob_step := _move_c * 0.3 * step               # legs/wings only cost a little at rest
	var fly_step := _fly_c * 0.3 * step
	var photo_c_step := _photo_c * step
	var cap := _cap
	for i in range(w.tick % S, p.count, S):
		if state[i] != EvoPopulation.ALIVE or tier[i] != 0:
			continue
		var o := i * G
		var mass := biomass[i]
		var s := size[i]
		var photo := gen[o + _photo]
		# Its body (EvoLight.body, written out: no function call per plant): its crown's
		# width now -> its leaf area (a disc, what its crown costs)
		var W := gen[o + _wid]
		var dens := 1.0                               # EvoLight.leaf_density: thin shade leaves weigh less
		if _lme > 0.0:
			dens = 1.0 - clampf(photo * 2.0, 0.0, 1.0) * (1.0 - pow(clampf(gen[o + _lo], 1e-4, 1.0), _lme))
		var adult := maxf(gen[o + _maxs] * W * W * dens, 1e-6)
		var f := s / pow(adult, 1.0 / 3.0)
		var d := W * f                                # its crown's width now
		var hc := gen[o + _maxs] * f                  # its height now
		# its leaves (EvoLight.leaf_volume): leaf = its volume (what they cost), work = its
		# top area + side_light x its side area (what works)
		var top_a := 0.7853982 * d * d
		var work := top_a + _side * PI * d * hc        # (top + side x side area)
		var leaf := top_a * hc
		var lc := pow(maxf(gen[o + _lo], 1e-3), _lcexp)   # its leaves cost x best light^leaf_cost_exp
		var side := (_gup * gen[o + _growth] + _lup / (1.0 + _lhalf * gen[o + _aging] * _agesp)) * leaf \
				* lc
				# its growth capacity (rule growth_upkeep); its life's length (rule life_upkeep x
				# lifespan / (lifespan + life_half): EvoCosts.life_share);
				# x best light^leaf_cost_exp (shade leaves are thin, cheaper to build and keep)
		# its shape (EvoCosts.shape_cost): branches / its height now (1 cm or more), its height;
		# x its best light (shade plants are thin, cheap to build)
		side += (_bsup * d * d * d / pow(maxf(hc, 0.01), _bexp) + _hcost * hc * hc) * gen[o + _lo]
		var um := mass - clampf(photo * 2.0, 0.0, 1.0) * mass   # (EvoLight.upkeep_mass: a plant pays none)
		# Light it gets (sky x canopy shade) -> its leaves' light curve (EvoLight.response,
		# written out: 0.5 x x exp((1 - x^k) / k), x = L / best light), x its share of its layer
		# Its leaves' capacity is their best light: they make and cost x light_opt
		var lo := maxf(gen[o + _lo], 1e-3)
		var L := sun * shade[i]
		var pr := 0.0
		if L > 0.0:
			var x := L / lo
			pr = 0.5 * x * exp((1.0 - pow(x, _fall)) / _fall) * share[i]
		var e := energy[i] + photo * (work * lo * pr * rate_step - leaf * lc * photo_c_step) - um * upkeep_step - side * step \
				- mass * (def_step * gen[o + _def]
					+ mob_step * gen[o + _mob] + fly_step * gen[o + _fly])
		# Its body is its life stage's (it changes only at a stage jump: sys_lifecycle). Below
		# it (bitten): it heals back to it, continuously. Then: its building store fills (the
		# next stage's extra matter) and, in a stage that makes seeds, its seeds, paid from its
		# spare energy: what it has above seed_keep x its store's size (energy_cap x its mass)
		# goes into seed mass, at most its growth gene x grow_rate x its mass per s and as the
		# soil under it gives the elements. Each unit costs grow_cost + child_energy (the
		# energy each seed carries): a plant that earns more makes more seeds, and seeds never
		# put it in debt. A litter's worth in its store: it breeds (sys_reproduction). A seed
		# is a newborn with its first stage's body.
		if e > 0.0 and gen[o + _uptake] > 0.0:
			e = _grow(i, o, mass, s * s, e, step, adult)
		var jump_e := _fill_build(i, o, mass, adult, s * s, step)
		if mass >= adult * 0.999 and gen[o + _seeds] >= 0.5:   # seeds: once healed, in a seeding stage
			var per := _grow_cost + _child_e
			var lit := _pop.stage_mass(i, 0, _lme) * maxi(int(gen[o + _litter]), 1)
			var spare := e - _keep * biomass[i] * cap
			# (up to 20 litters held: it releases every whole litter it holds, sys_reproduction)
			var want := minf(minf(gen[o + _growth] * _grow_rate * mass * step, spare / per), 20.0 * lit - _store[i])
			if want > 1e-6:
				var built := _build_seed(i, o, want)
				_store[i] += built
				e -= built * per
		if e < 0.0 and reserve[i] > 0.0:              # short: its seed reserve pays
			var take := minf(reserve[i], -e)
			e += take
			reserve[i] -= take
		e = minf(e, maxf(biomass[i] * cap, jump_e))   # a full belly holds no more (or what its next jump needs)
		energy[i] = e
		if e < 0.0:
			if i == w.immortal:
				e = 0.0                           # (the Play entity: never starves)
			else:
				w.kill(i, "starved")

	_gen = PackedFloat32Array()                   # let go of the shared arrays
	_shade = []
	_tier = PackedByteArray()


## A mover's energy for one step (its legs and wings cost more when used).
func _mover(i: int, o: int, step: float) -> void:
	var mass := _biomass[i]
	var s := _size[i]
	var bd := EvoLight.body(_gen, o, s, _lme)
	var lv := EvoLight.leaf_volume(bd, _side)
	var leaf := lv.x
	var work := lv.y
	var photo := _gen[o + _photo]
	var um := EvoLight.upkeep_mass(mass, photo)
	var moving := clampf(_vel[i].length() * _inv_speed, 0.0, 1.0)
	var pr := 0.0
	if photo > 0.0:                               # its shade (EvoLight: in the canopy if photo > 0.05)
		if photo <= 0.05:
			_shade[i] = _lightgrid.shade_at(_pos[i], bd.w)
			_share[i] = 1.0
		var L := _sun * _shade[i]
		pr = EvoLight.response(L, _gen[o + _lo], _fall) * _share[i]
	var e := _energy[i] + photo * (work * _gen[o + _lo] * pr * _rate - leaf * pow(maxf(_gen[o + _lo], 1e-3), _lcexp) * _photo_c) * step \
			- um * _upkeep * step - mass * (_def_c * _gen[o + _def]
				+ (_move_c * _gen[o + _mob] + _fly_c * _gen[o + _fly]) * (0.3 + moving)) * step
	var adult := EvoLight.adult_mass(_gen, o, _lme)
	if e > 0.0 and _gen[o + _uptake] > 0.0:
		e = _grow(i, o, mass, s * s, e, step, adult)
	var jump_e := _fill_build(i, o, mass, adult, s * s, step)
	# In a stage that makes seeds: its litter fills at its growth rate, as a plant's, here
	# from the soil if it has roots (and from what it eats: sys_act), at grow_cost +
	# child_energy per unit
	if _gen[o + _uptake] > 0.0 and mass >= adult * 0.999 and _gen[o + _seeds] >= 0.5:
		var lit := _pop.stage_mass(i, 0, _lme) * maxi(int(_gen[o + _litter]), 1)
		var want := minf(_gen[o + _growth] * _grow_rate * lit * step, 2.0 * lit - _store[i])
		if want > 1e-6:
			var built := _build_seed(i, o, want)
			_store[i] += built
			e -= built * (_grow_cost + _child_e)
	if e < 0.0 and _reserve[i] > 0.0:               # short: its reserve pays
		var take := minf(_reserve[i], -e)
		e += take
		_reserve[i] -= take
	e = minf(e, maxf(_biomass[i] * _cap, jump_e))
	_energy[i] = e
	if e < 0.0:
		if i == _w.immortal:
			e = 0.0
			_energy[i] = e
		else:
			_w.kill(i, "starved")


## Growth with elements from the soil under it, in the body's proportions (composition
## genes): a plant towards its adult mass (its life stages come with age), a mover towards
## this stage's. Exclusion (rule): a plant only grows if its new body touches no other
## plant (EvoWorld.fits); if it would, it stays as it is. Returns the energy left.
## Seed mass built into a plant's seed store: elements from the soil under it, in its body's
## proportions (they join its elements: its seeds take them when it breeds). Returns how much.
func _build_seed(i: int, o: int, want: float) -> float:
	var N := EvoRegistry.ELEMENTS
	var total := 0.0
	for k in N:
		_comp_v[k] = _gen[o + _comp + k]
		total += _comp_v[k]
	total = maxf(total, 1e-6)
	for k in N:
		_comp_v[k] /= total
	return _soil.grow_into(_soil.cell_at(_pos[i]), _comp_v, want, _elem, i * N)


## Its building store: once its body is whole, matter for its next life stage's extra mass
## (if bigger) comes in from the soil under it, through its roots (uptake x uptake_rate x
## size² per s), at most its growth gene x grow_rate x its mass per s, in its body's
## proportions (no energy now: it pays grow_cost per unit at the jump). A mover without
## roots fills it from food (sys_act). Returns the energy its next jump needs (its cost +
## stage_reserve x the next body's store), 0 if none: its store can hold that much.
func _fill_build(i: int, o: int, mass: float, adult: float, leaf: float, step: float) -> float:
	var s := _stage[i]
	if s >= _pop.nstages[i] - 1:
		return 0.0
	var m2 := _pop.stage_mass(i, s + 1, _lme)
	var need := m2 - mass
	var jump_e := maxf(need, 0.0) * _grow_cost + _gen[o + _sres] * _cap * m2
	need -= _build[i]
	if need <= 1e-6 or mass < adult * 0.999 or _gen[o + _uptake] <= 0.0:
		return jump_e
	var want := minf(minf(_gen[o + _growth] * _grow_rate * mass * step, need),
			_gen[o + _uptake] * _uptake_rate * leaf * step)
	if want > 1e-6:
		_build[i] += _build_seed(i, o, want)
	return jump_e


## Healing: a body below its life stage's (bitten) grows back to it, with elements from the
## soil, at most its growth rate and what its roots take, grow_cost per unit. Returns the energy left.
func _grow(i: int, o: int, mass: float, leaf: float, e: float, step: float, adult: float, keep := 0.0) -> float:   # leaf: size² (roots); keep: energy it leaves (unused: 0)
	var target := adult
	if mass >= target:
		return e                                  # grown for this stage: nothing to do
	var g := minf(_gen[o + _growth] * _grow_rate * mass * step, target - mass)
	g = minf(g, _gen[o + _uptake] * _uptake_rate * leaf * step)   # roots limit it
	g = minf(g, maxf(e - keep, 0.0) / _grow_cost)                 # energy limits it (above its reserve, if mature)
	if g <= 1e-6:
		return e
	var ns := EvoPopulation.size_of(mass + g)
	if _excl and _tier[i] == 0 and ns > _size[i] and not _w.fits(i, _pos[i],
			EvoLight.body(_gen, o, ns, _lme), false):
		return e                                  # no room to grow (a stem in the way; crowns may overlap)
	var N := EvoRegistry.ELEMENTS
	var total := 0.0
	for k in N:
		var v := _gen[o + _comp + k]
		_comp_v[k] = v
		total += v
	total = maxf(total, 1e-6)
	for k in N:
		_comp_v[k] /= total
	g = _soil.grow_into(_soil.cell_at(_pos[i]), _comp_v, g, _elem, i * N)
	if g > 0.0:
		_biomass[i] = mass + g
		var ns2 := EvoPopulation.size_of(mass + g)
		if ns2 > _size[i]:                        # (a plant's shape never shrinks)
			_size[i] = ns2
			if _tier[i] == 0:
				_w.body_moved(i, EvoLight.body(_gen, o, ns2, _lme))
		e -= g * _grow_cost
	return e

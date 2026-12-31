extends EvoSystem
## Energy in (photosynthesis), energy out (upkeep), and growth: building body mass from
## its own sugar (its energy: EvoBody) and the water and nitrogen of the ground. Out of energy: dies.
## Movers are ticked every step; plants (tier 0) every `every` steps (with
## that much more time): they cost a fraction of a moving agent.

# Gene indices (looked up once: string lookups are slow in the loop)
var _photo := EvoRegistry.index_of("photo")
var _lo := EvoRegistry.index_of("light_opt")
var _spec := EvoRegistry.index_of("specialisation")
var _wid := EvoRegistry.index_of("width")
var _side := 1.0                                  # rule side_light
var _spread := 0.25                               # rule light_spread
var _lcexp := 0.5                                 # rule leaf_cost_exp
var _uptake := EvoRegistry.index_of("uptake")
var _mob := EvoRegistry.index_of("mobility")
var _fly := EvoRegistry.index_of("flight")
var _def := EvoRegistry.index_of("defence")
var _maxs := EvoRegistry.index_of("max_size")
var _growth := EvoRegistry.index_of("growth")
var _aging := EvoRegistry.index_of("age_speed")


func _init() -> void:
	name = "metabolism"
	every = 8
	every_label = "Plant metabolism (movers: every step)"


# This step's world, rules and arrays: looked up once per step (reading `p.x` from another
# object, or a rule from the rules Dictionary, costs a lookup each time). Arrays are shared.
var _w: EvoWorld
var _soil: EvoSoil
var _gen := PackedFloat32Array()
var _mix: Array[float] = []
var _se := 4.0                                    # sugar_energy
var _tier := PackedByteArray()
var _state: Array[int] = []
var _pos: Array[Vector3] = []
var _vel: Array[Vector3] = []
var _energy: Array[float] = []
var _elem: Array[float] = []
var _biomass: Array[float] = []
var _size: Array[float] = []
var _stock: Array[float] = []                    # per agent: its element stock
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
var _age_save := 0.5                              # aging_max_saving
var _shh := 0.9                                  # shape_height
var _shslope := 0.8                              # shape_slope
var _shk := 0.1                                  # shape_strictness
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
var _ecap := 50.0                                # element_cap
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
	_stock = p.stock
	_comp_v.resize(EvoRegistry.ELEMENTS)
	_mix = p.mix
	_se = float(r.get("sugar_energy", 4.0))
	var power := w.soil.power
	var breath := w.soil.breath
	_sun = w.soil.light
	_rate = r.photo_rate
	_shade = p.light
	_share = p.share
	_reserve = p.reserve
	_lightgrid = w.light
	_upkeep = r.upkeep_base
	_gup = float(r.get("growth_upkeep", 0.3))
	_side = float(r.get("side_light", 1.0))
	_spread = maxf(float(r.get("light_spread", 0.25)), 0.01)
	_lcexp = float(r.get("leaf_cost_exp", 0.5))
	_age_save = clampf(float(r.get("aging_max_saving", 0.5)), 0.0, 1.0)
	_shh = maxf(float(r.get("shape_height", 0.9)), 1e-3)
	_shslope = float(r.get("shape_slope", 0.8))
	_shk = float(r.get("shape_strictness", 0.1))
	_move_c = r.move_cost
	_fly_c = r.flight_cost
	_def_c = r.defence_cost
	_photo_c = r.photo_cost
	_lme = w.light.lme
	_excl = w.solid
	_grow_rate = r.grow_rate
	_uptake_rate = r.uptake_rate * float(r.get("flow_roots", 1.0))
	_grow_cost = maxf(r.grow_cost, 1e-6)
	_cap = r.energy_cap
	_ecap = float(r.get("element_cap", 50.0))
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
		# width now -> its leaf area (a disc)
		var W := gen[o + _wid]
		var dens := 1.0                               # EvoLight.leaf_density: thin shade leaves weigh less
		if _lme > 0.0:
			dens = 1.0 - clampf(photo * 2.0, 0.0, 1.0) * (1.0 - pow(clampf(gen[o + _lo], 1e-4, 1.0), _lme))
		var adult := maxf(gen[o + _maxs] * W * dens, 1e-6)
		var f := s / sqrt(adult)
		var d := W * f                                # its crown's width now
		var hc := gen[o + _maxs] * f                  # its height now
		# its leaves (EvoLight.leaf_areas): leaf = its height x width (what they cost), work = its
		# top area + side_light x its side area (what works)
		var top_a := 0.7853982 * d * d
		var work := top_a + _side * PI * d * hc        # (top + side x side area)
		var leaf := d * hc
		var lc := pow(maxf(gen[o + _lo], 1e-3), _lcexp)   # its leaves cost x best light^leaf_cost_exp
		var side := _gup * gen[o + _growth] * leaf * lc
				# its growth capacity (rule growth_upkeep);
				# x best light^leaf_cost_exp (shade leaves are thin, cheaper to build and keep)
		# its shape (EvoCosts.shape_cost): how far from the best height for its width; x its
		# best light (shade plants are thin, cheap to build)
		var off := log(maxf(hc, 1e-3) / (_shh * pow(maxf(d, 1e-3), _shslope)))
		side += work * _shk * off * off * gen[o + _lo]
		var um := mass - clampf(photo * 2.0, 0.0, 1.0) * mass   # (EvoLight.upkeep_mass: a plant pays none)
		# Light it gets (sky x canopy shade) -> its leaves' light curve (EvoLight.response,
		# written out: s x exp(-(ln(L / best light) x s / light_spread)² / 2)), x its share of its layer
		# Its leaves' capacity is their best light: they make and cost x light_opt
		var lo := maxf(gen[o + _lo], 1e-3)
		var L := sun * shade[i]
		var pr := 0.0
		if L > 0.0:
			var sp := gen[o + _spec]
			var z := log(L / lo) * sp / _spread
			pr = sp * exp(-0.5 * z * z) * share[i]
		# (all its upkeep x its aging speed's saving: EvoCosts.age_cost)
		var c := _soil.cell_at(_pos[i])
		var gain := photo * work * lo * pr * rate_step * power[c]     # (sugar: what the air and the water here allow)
		var spent := breath * (1.0 - _age_save * gen[o + _aging]) \
				* (photo * leaf * lc * photo_c_step + um * upkeep_step + side * step
				+ mass * (def_step * gen[o + _def]
					+ mob_step * gen[o + _mob] + fly_step * gen[o + _fly]))
		var e := energy[i] + gain - spent
		# Its body is its life stage's (it changes only at a stage jump: sys_lifecycle). Below
		# it (bitten): it heals back to it, continuously. Whole: its element stock fills, up to
		# element_cap x its mass; its next body (sys_lifecycle) and its seeds (sys_reproduction)
		# are made from it, and paid from its energy then.
		if e > 0.0 and gen[o + _uptake] > 0.0:
			e = _grow(i, o, mass, s * s, e, step, adult)
			e = _fill_stock(i, o, mass, adult, s * s, step, e, gain - spent)
		if e < 0.0 and reserve[i] > 0.0:              # short: its seed reserve pays
			var take := minf(reserve[i], -e)
			e += take
			reserve[i] -= take
		if e > biomass[i] * cap:                      # its store holds no more: its leaves stop
			gain -= e - biomass[i] * cap
			e = biomass[i] * cap
		_soil.sugar(c, gain / _se, 0.0)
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
	var lv := EvoLight.leaf_areas(bd, _side)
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
		pr = EvoLight.response(L, _gen[o + _lo], _gen[o + _spec], _spread) * _share[i]
	var c := _soil.cell_at(_pos[i])
	var gain := photo * work * _gen[o + _lo] * pr * _rate * step * _soil.power[c]
	var spent := photo * leaf * pow(maxf(_gen[o + _lo], 1e-3), _lcexp) * _photo_c * step \
			+ um * _upkeep * step + mass * (_def_c * _gen[o + _def]
				+ (_move_c * _gen[o + _mob] + _fly_c * _gen[o + _fly]) * (0.3 + moving)) * step
	spent *= _soil.breath
	var e := _energy[i] + gain - spent
	var adult := EvoLight.adult_mass(_gen, o, _lme)
	if e > 0.0 and _gen[o + _uptake] > 0.0:
		e = _grow(i, o, mass, s * s, e, step, adult)
		e = _fill_stock(i, o, mass, adult, s * s, step, e, gain - spent)
	if e < 0.0 and _reserve[i] > 0.0:               # short: its reserve pays
		var take := minf(_reserve[i], -e)
		e += take
		_reserve[i] -= take
	if e > _biomass[i] * _cap:
		gain = maxf(gain - e + _biomass[i] * _cap, 0.0)
		e = _biomass[i] * _cap
	_soil.sugar(c, gain / _se, 0.0)
	_energy[i] = e
	if e < 0.0:
		if i == _w.immortal:
			e = 0.0
			_energy[i] = e
		else:
			_w.kill(i, "starved")


## Its element stock: once its body is whole, water and nitrogen come in from the ground under it through
## its roots (uptake x uptake_rate x size², its mass, per s), and sugar from its own store, at most its growth gene x
## grow_rate x its mass per s, in its body's proportions, until it holds element_cap x its mass. Half of the
## sugar it has over goes there; all of it once its energy store is nearly full. (What a mover eats fills
## it too: sys_act.) Returns the energy left.
func _fill_stock(i: int, o: int, mass: float, adult: float, leaf: float, step: float, e: float, over: float) -> float:
	if mass < adult * 0.999:
		return e
	var sugar := maxf(EvoGenome.Body.sugar_part(_mix[i * EvoRegistry.ELEMENTS]) * _se + _fixing(i), 1e-6)
	var want := minf(minf(_gen[o + _growth] * _grow_rate * mass * step, _ecap * mass - _stock[i]),
			_gen[o + _uptake] * _uptake_rate * leaf * step)
	want = minf(want, minf(0.5 * maxf(over, 0.0) + maxf(e - 0.9 * _cap * mass, 0.0), e) / sugar)
	if want <= 1e-6:
		return e
	var got := _take(i, want)
	_stock[i] += got
	return e - got * sugar


## Energy it burns per unit of body for the nitrogen fixed from the air (EvoPlanetLink), where it stands.
func _fixing(i: int) -> float:
	return _mix[i * EvoRegistry.ELEMENTS + 2] * _soil.price[_soil.cell_at(_pos[i])] * _se


## Matter for a body or its stock: sugar of its own (the caller takes its energy), the rest from the ground.
func _take(i: int, g: float) -> float:
	var N := EvoRegistry.ELEMENTS
	for k in N:
		_comp_v[k] = _mix[i * N + k]
	_comp_v[0] = 0.0
	var c := _soil.cell_at(_pos[i])
	g = _soil.grow_into(c, _comp_v, g, _elem, i * N)
	_elem[i * N] += g * _mix[i * N]
	_soil.sugar(c, 0.0, -g * _mix[i * N])
	return g


## Healing: a body below its life stage's (bitten) grows back to it, with elements from the
## soil, at most its growth rate and what its roots take, grow_cost per unit. Returns the energy left.
func _grow(i: int, o: int, mass: float, leaf: float, e: float, step: float, adult: float, keep := 0.0) -> float:   # leaf: size² (roots); keep: energy it leaves (unused: 0)
	var target := adult
	if mass >= target:
		return e                                  # grown for this stage: nothing to do
	var g := minf(_gen[o + _growth] * _grow_rate * mass * step, target - mass)
	g = minf(g, _gen[o + _uptake] * _uptake_rate * leaf * step)   # roots limit it
	var sugar := EvoGenome.Body.sugar_part(_mix[i * EvoRegistry.ELEMENTS]) * _se + _fixing(i)          # (energy: the sugar that becomes body)
	g = minf(g, maxf(e - keep, 0.0) / (_grow_cost + sugar))                 # energy limits it (above its reserve, if mature)
	if g <= 1e-6:
		return e
	var ns := EvoPopulation.size_of(mass + g)
	if _excl and _tier[i] == 0 and ns > _size[i] and not _w.fits(i, _pos[i],
			EvoLight.body(_gen, o, ns, _lme), false):
		return e                                  # no room to grow (a stem in the way; crowns may overlap)
	g = _take(i, g)
	if g > 0.0:
		_biomass[i] = mass + g
		var ns2 := EvoPopulation.size_of(mass + g)
		if ns2 > _size[i]:                        # (a plant's shape never shrinks)
			_size[i] = ns2
			if _tier[i] == 0:
				_w.body_moved(i, EvoLight.body(_gen, o, ns2, _lme))
		e -= g * (_grow_cost + sugar)
	return e

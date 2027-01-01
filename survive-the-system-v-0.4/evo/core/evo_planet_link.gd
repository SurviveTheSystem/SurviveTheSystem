extends RefCounted
## Joins a world's life (EvoWorld) to its planet (EvoPlanetView, EvoPlanetRulesGpu). The planet's time is the
## world's: rule planet_rate steps of it per second. Every EVERY steps they trade matter, per patch of 4 x 4 m
## (EvoSoil), in whole units of the planet (UNIT of them per unit of mass):
##   - the roots' stores are filled up again from the air and the blocks under them (EvoPlanetRulesGpu.trade_roots);
##     a patch asks for what its plants used, more if they ran out
##   - what died goes back: carbon and nitrogen lie on the ground and rot, water and rock go into it. Part of a plant's
##     carbon (rule dead_roots) was its roots: it goes into the blocks below, the deeper the taller it was
##     (Without carbon only water dies: it goes into the air, then what is left into the blocks under the body: EvoSoil.mist, under)
##   - it learns which places are under water
## And the reactions of the living (EvoBody), per patch: what all living there hold as energy is sugar. More of it than at
## the last trade: leaves made it, of the air's carbon gas and the ground's water. Less: it was burnt, with the air's oxygen.
## (What came out of food or went into bodies isn't counted: EvoSoil.moved.) Leaves also let water into the air.
## Nitrogen that what lives on the roots took from the air (only where leaves work) isn't free: who takes it out of its
## patch's store burns rule fixing_cost of its own sugar per unit. (What the reaction itself takes, FIXED_OF of it, the
## planet has put forward: LIGHT there and burning here cancel out.)
## Asleep for now (EvoBody.uses): no body needs nitrogen, so none is asked for and none is fixed.
## Asleep too: carbon (EvoBody.CARBON). What lives takes only water then: into its body, and through its leaves, which let it out
## (LEAF_LEAST of it even in moist air). With too little of it in the ground they make less energy, with none nothing.
## Main thread only (the planet is on the card that draws).

const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const EVERY := 4                               # planet's steps between two trades
const UNIT := 1.0                              # planet's units per unit of an agent's mass
const LEAST := [0.0, 8.0, 4.0, 0.0]            # what a patch always tries to have ready, per element (units)
const MOST := 400.0
const FIXED_OF := 0.75                         # sugar in 2 N2 + 3 CH2O + 3 H2O -> 4 NH3 + 3 CO2, per NH3: the least it can cost
const Body := preload("res://evo/core/evo_body.gd")
const LEAF_LEAST := 1.0                        # units of water per unit of sugar leaves make, however moist the air (with carbon: what the sugar is made of)
const SIP := 4                                 # units of water where nothing grows yet: with less, new leaves start slowly
const R := 16                                  # numbers per patch, both ways

var view: Node3D                               # EvoPlanetView
var behind := 0.0                              # planet's steps still to do
var trade_ms := 0.0
var got := PackedInt64Array([0, 0, 0, 0])      # units taken from the planet so far, per element
var back := PackedInt64Array([0, 0, 0, 0])     # ...and given back
var short := PackedFloat32Array([0, 0, 0, 0])  # part of what was asked that wasn't there, at the last trades
var made := 0.0                                # sugar made by leaves, and burnt, since the start (units)
var burnt := 0.0
var let_out := 0.0                             # water leaves let into the air
var made_now := 0.0                            # ...per second of the world, at the last trade
var burnt_now := 0.0
var held := PackedFloat32Array()               # sugar all living held at the last trade, per patch
var due := PackedFloat32Array()                # ...what the planet still has to give (> 0) or take, per patch
var fixed := PackedFloat32Array()              # nitrogen from the air in the roots' store, not paid yet, per patch
var fixed_all := 0.0                           # ...taken from the air since the start (units)
var fixed_now := 0.0                           # ...per second of the world
var kept := {}                                 # a saved world's: {held, due, fixed}, taken up at its first trade
var _damp := PackedFloat32Array()              # per patch: how much of the water its leaves need is there, 0..1
var _since := EVERY                            # (the first time at once: the roots' stores are empty)
var _aim := PackedFloat32Array()               # per patch and element: what its store should hold
var _left := PackedFloat32Array()              # ...and what it held after the last trade
var _sunk := PackedFloat32Array()              # ...and of EvoSoil.sunk, not counted yet
var shade := PackedInt32Array()                # per patch: how dark it is there under the leaves, 0 to 1000
var _shaded := 0                               # the next row of patches to look at
var _mist := PackedFloat32Array()              # per patch: the part of a unit of EvoSoil.mist that waited last time
var _rest := PackedFloat32Array()              # per patch and element: under a unit of dead matter, that waits for more
var _gpu: RefCounted = null


func _init(v: Node3D) -> void:
	view = v


## Its planet is made and runs.
func ready(w: EvoWorld) -> bool:
	return view.gpu != null and view.land == w.land


## ...and the world knows its waters.
func known(w: EvoWorld) -> bool:
	return ready(w) and _gpu == view.gpu and not _left.is_empty()


## Runs the planet as far as the world has gone. At most `most` steps.
func tend(w: EvoWorld, most := 1000) -> void:
	if _gpu != view.gpu:                          # (another planet)
		_gpu = view.gpu
		_since = EVERY
		_left = PackedFloat32Array()
		shade = PackedInt32Array()
		held = kept.get("held", PackedFloat32Array())
		due = kept.get("due", PackedFloat32Array())
		fixed = kept.get("fixed", PackedFloat32Array())
		kept = {}
	if _since >= EVERY and _left.is_empty():
		_trade(w, 0.0)
	_gpu.flow(w.rules)
	_gpu.humus = clampf(float(w.rules.get("humus", 0.1)), 0.0, 0.9)
	_gpu.wind = Vector2.from_angle(deg_to_rad(float(w.rules.get("wind_to", 70.0)))) * float(w.rules.get("wind_speed", 0.5)) / maxf(float(w.rules.get("planet_rate", 2.0)), 0.01)
	_gpu.shade_cools = float(w.rules.get("shade_cools", 8.0))
	_gpu.rises = maxf(float(w.rules.get("air_rises", 0.1)), 0.0) / maxf(float(w.rules.get("planet_rate", 2.0)), 0.01)
	_gpu.high_cools = maxf(float(w.rules.get("high_cools", 20.0)), 0.0)
	_gpu.deep_cools = float(w.rules.get("deep_cools", 4.0))
	_gpu.dry_cools = float(w.rules.get("dry_cools", 3.0))
	_gpu.rot = maxf(float(w.rules.get("rot_speed", 5.0)), 0.0)
	var n := mini(int(behind), most)
	behind -= n
	while n > 0:
		var k := mini(n, EVERY - _since)
		_gpu.run(k)
		n -= k
		_since += k
		if _since >= EVERY:
			_trade(w, EVERY / maxf(float(w.rules.get("planet_rate", 2.0)), 0.01))


## How dark it is under the leaves, per patch: a quarter of the rows at each trade (all of them the first time).
func _look_up(w: EvoWorld, patches: int) -> void:
	var lg := w.light
	var total: PackedFloat32Array = w.engine.light_total() if w.engine != null else lg.total
	if total.size() != lg.W * lg.H:
		if shade.size() != patches:
			shade.resize(patches)
		return
	var side := w.soil.W
	var rows := w.soil.H
	var many := ceili(rows / 4.0)
	if shade.size() != patches:
		shade.resize(patches)
		shade.fill(0)
		many = rows
		_shaded = 0
	var of := maxi(roundi(w.soil.cell / lg.cell), 1)      # (cells of light a side of a patch)
	for r in many:
		var z := (_shaded + r) % rows
		for x in side:
			var sun := 0.0
			for q in of:
				var o := mini(z * of + q, lg.H - 1) * lg.W
				for p in of:
					var v := total[o + mini(x * of + p, lg.W - 1)]
					sun += exp(-v) if v > 0.0 else 1.0
			shade[x + side * z] = roundi(1000.0 * (1.0 - sun / (of * of)))
	_shaded = (_shaded + many) % rows


## secs: the world's time since the last trade.
func _trade(w: EvoWorld, secs: float) -> void:
	var t0 := Time.get_ticks_usec()
	_since = 0
	if w.engine != null:
		w.engine.pull_soil(w)
	var s := w.soil
	var a := s.amount
	var l := s.litter
	var n := a.size()
	if _aim.size() != n:
		_aim.resize(n)
		for i in n:
			_aim[i] = LEAST[i & 3]
	var first := _left.size() != n
	if _rest.size() != n:
		_rest.resize(n)
		_rest.fill(0.0)
	var ask := PackedInt32Array()
	ask.resize(n / 4 * R)
	var patches := n / 4
	var sugar := _sugar(w)
	if fixed.size() != patches:
		fixed.resize(patches)
		fixed.fill(0.0)
	var wanted := [0, 0, 0, 0]
	var under := clampf(float(w.rules.get("dead_roots", 0.25)), 0.0, 1.0)
	for i in n:
		var have := a[i] * UNIT
		var ice: bool = _gpu.still(i >> 2)
		var e := i & 3
		if not first:
			var used := _left[i] - have
			var aim := _aim[i]
			_aim[i] = clampf(aim * 2.0 if have < 0.1 * aim and used > 0.0 else maxf(used * 2.0, aim * 0.9), LEAST[e], MOST)
		if e == 2:                                # (roots took of both kinds alike)
			var f := fixed[i >> 2]
			if f > 0.0:
				fixed[i >> 2] = minf(f * clampf(have / _left[i], 0.0, 1.0) if not first and _left[i] > 0.0 else f, have)
		var o := (i >> 2) * R
		if e == 1 and not first:
			ask[o + 15] = maxi(int(_left[i] - have + randf()), 0)
		var want := 0 if ice else maxi(int(_aim[i] - have), 0)
		if e == 0 or not Body.uses(e):            # (they make their own sugar, and hold no nitrogen and no rock for now)
			want = 0
		if e == 2 and want > 0:
			want = maxi(want, 4)                    # (what lives on the roots makes four at a time)
		ask[o + e] = want
		wanted[e] += want
		if have > 2.0 * _aim[i] + 4.0:            # (its plants are gone: back to the ground)
			var more := floorf(have - _aim[i])
			a[i] -= more / UNIT
			if e == 1:                              # (never dead: right back)
				ask[o + 1] = -int(more)
				back[1] += int(more)
			else:
				l[i] += more / UNIT
		if e == 1 and not Body.CARBON:            # (what a body lost in one go, or was erased: into the ground, for the roots)
			a[i] += l[i]
			l[i] = 0.0
		var give := int(l[i] * UNIT)
		if e == 1 and give == 0 and l[i] > 0.0:
			if l[i] == _rest[i]:                    # (less than a unit, and nothing more comes: it would wait for ever. Into the ground)
				a[i] += l[i]
				l[i] = 0.0
			_rest[i] = l[i]
		ask[o + 4 + e] = give
		if e == 0 and give > 0:
			var roots := clampi(int(give * under + randf()), 0, give)
			ask[o + 4] = give - roots
			ask[o + 12] = roots
			ask[o + 13] = roundi(clampf(s.deep[i >> 2] / maxf(l[i], 1e-6) / _gpu.world.size, 0.0, Body.ROOTS_MOST) * 10.0)
			s.deep[i >> 2] = 0.0
		l[i] -= give / UNIT
		back[e] += give
	# The living's reactions
	var most_dry := float(w.rules.get("transpiration", 4.0))
	var leaves := float(w.rules.get("flow_leaves", 1.0))
	var sky: PackedInt32Array = _gpu.vapour       # (as the last trade left it)
	var known_ := sky.size() == patches * 4
	var dead_dry := float(w.rules.get("flow_dead_dry", 1.0))
	var mist := s.mist
	if _mist.size() != patches:
		_mist.resize(patches)
		_sunk = _mist.duplicate()
	var sunk := s.sunk
	var counted := PackedInt32Array()
	var drying := s.drying
	var under_ := s.under.duplicate()             # per column, then per patch what goes into the air
	for c in patches:
		var o := c * R
		var thirsty := clampf(1.0 - float(sky[c * 4]) / sky[c * 4 + 1], 0.0, 1.0) if known_ and sky[c * 4 + 1] > 0 else 1.0      # (the air over them)
		var dry := most_dry * thirsty
		var ice: bool = _gpu.still(c)                # (as the last trade left it)
		drying[c] = 0.0 if ice else thirsty * dead_dry
		under_.append(int(mist[c]))
		mist[c] -= int(mist[c])
		if mist[c] > 0.0 and mist[c] == _mist[c]:     # (less than a unit, and nothing more comes: into the ground)
			a[c * 4 + 1] += mist[c]
			sunk[c] += mist[c]
			mist[c] = 0.0
		_mist[c] = mist[c]
		_sunk[c] += sunk[c]
		sunk[c] = 0.0
		counted.append(int(_sunk[c]))
		_sunk[c] -= int(_sunk[c])
		var sips := maxf(dry, 0.0 if Body.CARBON else LEAF_LEAST) * leaves
		ask[o + 8] = 0 if ice and due[c] > 0.0 else int(due[c])
		ask[o + 9] = 0 if ice else int(s.made[c] * sips + randf())
		ask[o + 10] = maxi(int(s.made[c]), 0) if Body.CARBON else 0
		ask[o + 14] = maxi(ceili(s.made[c] / maxf(_damp[c], 0.02) * (sips + (LEAF_LEAST if Body.CARBON else 0.0))), SIP)
		ask[o + 11] = int(s.made[c] > 0.0)        # (leaves work here: they feed what fixes nitrogen)
	under_.append_array(counted)
	_look_up(w, patches)
	under_.append_array(shade)
	var r: PackedInt32Array = _gpu.trade_roots(ask, under_, secs * float(w.rules.get("nitrogen_fixing", 0.0)) * UNIT, secs * float(w.rules.get("root_weathering", 0.0)) * UNIT)
	view.air_at = _gpu.steps
	var wet := s.wet
	var power := s.power
	var gives := Body.air_gives(_gpu.air[13] / _gpu.stuff.share)
	var sum := [0, 0, 0, 0]
	var price := s.price
	var cost := maxf(float(w.rules.get("fixing_cost", 1.6)), FIXED_OF)
	var from_air := 0
	for c in n / 4:
		for e in 4:
			var v := r[c * R + e]
			sum[e] += v
			a[c * 4 + e] += v / UNIT
		wet[c] = r[c * R + 8]
		from_air += r[c * R + 11]
		fixed[c] = minf(fixed[c] + r[c * R + 11], a[c * 4 + 2] * UNIT)
		price[c] = cost * fixed[c] / (a[c * 4 + 2] * UNIT) if fixed[c] > 0.0 else 0.0
		var did := r[c * R + 9]
		due[c] -= did
		let_out += r[c * R + 10]
		_damp[c] = float(r[c * R + 14]) / ask[c * R + 14]
		power[c] = 0.0 if _gpu.still(c) else gives * _damp[c]
	for e in 4:
		got[e] += sum[e]
		short[e] = lerpf(short[e], 1.0 - float(sum[e]) / wanted[e] if wanted[e] > 0 else 0.0, 0.2)
	_left = a.duplicate()
	s.amount = a
	s.litter = l
	s.mist = mist
	s.sunk = sunk
	s.drying = drying
	s.under.fill(0)
	s.wet = wet
	s.power = power
	s.price = price
	fixed_all += from_air
	s.breath = Body.breath(_gpu.air[12] / _gpu.stuff.share)
	s.made.fill(0.0)
	s.moved.fill(0.0)
	made += sugar.x
	burnt += sugar.y
	if secs > 0.0:
		made_now = lerpf(made_now, sugar.x / secs, 0.3)
		burnt_now = lerpf(burnt_now, sugar.y / secs, 0.3)
		fixed_now = lerpf(fixed_now, from_air / secs, 0.3)
	if w.engine != null:
		w.engine.push_soil(w)
	trade_ms = lerpf(trade_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.1)


## Adds to `due` what the living made and burnt since the last trade. Returns both (units of sugar).
func _sugar(w: EvoWorld) -> Vector2:
	var s := w.soil
	var n := s.wet.size()
	if _damp.size() != n:
		_damp.resize(n)
		_damp.fill(1.0)
	if due.size() != n:
		due.resize(n)
		due.fill(0.0)
	if not Body.CARBON:
		held = PackedFloat32Array()
		due.fill(0.0)
		return Vector2.ZERO
	var now := PackedFloat32Array()
	if w.engine != null:
		now = w.engine.held(w)
	else:
		now.resize(n)
		var p := w.pop
		for i in p.count:
			if p.state[i] == EvoPopulation.ALIVE:
				now[s.cell_at(p.pos[i])] += p.energy[i] + p.reserve[i]
	var each := maxf(float(w.rules.get("sugar_energy", 4.0)), 1e-3)
	for c in n:
		now[c] /= each
	if held.size() != n:                          # (a planet just joined: from now on)
		held = now.duplicate()
	var sum := Vector2.ZERO
	for c in n:
		var d := now[c] - held[c] - s.moved[c]
		due[c] += d
		sum.x += s.made[c]
		sum.y += s.made[c] - d
	held = now
	return sum


## Sugar the living held at the last trade, less what the planet hasn't settled yet: for the count of atoms (with
## EvoSoil.moved since).
func sugar_total() -> float:
	var t := 0.0
	for c in held.size():
		t += held[c] - due[c]
	return t

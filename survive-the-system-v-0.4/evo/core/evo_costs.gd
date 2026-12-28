class_name EvoCosts
## What a design costs and earns, worked out from its genes and the world's rules (the same
## formulas as the systems: sys_metabolism, sys_act, sys_reproduction, sys_lifecycle), for
## the designer: no world needed.
##
##   energy()   energy per second in and out, for the adult, in a given light / food
##   nutrients() the elements its body, each offspring and each breeding take
##   compute()  what one agent costs the computer per simulated second
##   life()     one agent's life, step by step: growth, energy, breeding, how it ends
##   warnings() what keeps the design from living or breeding
##
## `env` (all optional): light (0..1, what reaches its leaves), food (a prey genome, for
## eaters), eating (part of its time it eats, 0..1), moving (part of its time it moves),
## soil (each element in the soil cell under it: roots only reach that one 4 x 4 m cell;
## default: a fresh cell, rule soil_per_cell).

const STEPS_PER_S := 30.0                      # EvoRunner: 1/30 s per step

## Measured on the GDScript engine (µs, one desktop: grass beds and grazers with think
## every 2 / 6 / 30 steps, sense range 4 / 12 / 30). Relative costs hold on any machine;
## the GPU engine is far cheaper per agent (its cost is mostly the agent count).
const US_PLANT_VISIT := 3.5                    # metabolism + life + breeding, one plant visit
const US_MOVER_STEP := 4.6                     # act + metabolism, every step
const US_THINK := 33.0                         # one think: inputs + scores
const US_SCAN := 1.7                           # one neighbour looked at while sensing
const SCAN_CAP := 86.0                         # neighbours looked at per think, at most


static func gene(g: PackedFloat32Array, id: String) -> float:
	return g[EvoRegistry.index_of(id)]


static func is_plant(g: PackedFloat32Array) -> bool:
	return gene(g, "mobility") <= 0.05 and gene(g, "flight") <= 0.05


## What a plant pays of its upkeep (all of it: leaves, growth capacity, shape, body, defence):
## 1 - rule aging_max_saving x its aging speed. A short life is cheap to keep. Animals: 1.
static func age_cost(g: PackedFloat32Array, rules: Dictionary) -> float:
	return 1.0 - clampf(float(rules.get("aging_max_saving", 0.5)), 0.0, 1.0) * gene(g, "age_speed") if is_plant(g) else 1.0


static func leaf_exp(rules: Dictionary) -> float:
	return float(rules.get("leaf_mass_exp", 0.5))


static func adult_mass(g: PackedFloat32Array, rules := {}) -> float:
	return EvoLight.adult_mass(g, 0, leaf_exp(rules))


## What a body of mass m can hold: x = elements beyond its own (its stock: rule element_cap),
## y = energy (rule energy_cap).
static func holds(m: float, rules: Dictionary) -> Vector2:
	return Vector2(float(rules.get("element_cap", 5.0)), float(rules.energy_cap)) * m


## What a body of mass m must have in its stores to become one of mass m2 (its next life
## stage): x = elements (the extra mass), y = energy (grow_cost x that + its gene stage_reserve
## x the next body's energy store). Nothing for a smaller body.
static func jump_needs(m: float, m2: float, reserve: float, rules: Dictionary) -> Vector2:
	if m2 <= m:
		return Vector2.ZERO
	return Vector2(m2 - m, (m2 - m) * float(rules.grow_cost) + reserve * float(rules.energy_cap) * m2)


## Can its stores ever hold `need`? (a hair more: float rounding)
static func can_hold(m: float, need: Vector2, rules: Dictionary) -> bool:
	var h := holds(m, rules)
	return need.x <= h.x * 1.00001 + 1e-4 and need.y <= h.y * 1.00001 + 1e-4


## Offspring mass a body of mass m can pay now, from its stock and energy: what they hold
## above what its next jump needs (`keep`: jump_needs, or nothing if there is none or its
## stores can never hold it) and, for energy, above seed_keep x its store. (sys_reproduction,
## evo_gpu_shader k_repro)
static func seed_mass(m: float, stock: float, e: float, keep: Vector2, rules: Dictionary) -> float:
	var per := maxf(float(rules.grow_cost) + float(rules.child_energy), 1e-6)
	return minf(stock - keep.x, (e - maxf(float(rules.get("seed_keep", 0.5)) * holds(m, rules).y, keep.y)) / per)


## A child's mass: born with its first life stage's body (g: the whole genome).
static func child_mass(g: PackedFloat32Array, rules := {}) -> float:
	return adult_mass(EvoGenome.stage(g, 0), rules)


## The genes of the life stage env["stage"] (0: the first) of the whole genome g.
static func stage_of(g: PackedFloat32Array, env := {}) -> PackedFloat32Array:
	return EvoGenome.stage(g, int(env.get("stage", 0)))


## Its body at mass m (EvoLight.body): core width, core height, crown radius, top (m).
static func body_at(g: PackedFloat32Array, m: float, rules := {}) -> Vector4:
	return EvoLight.body(g, 0, pow(maxf(m, 0.0), 1.0 / 3.0), leaf_exp(rules))


## Height (its top) and crown width (m) of a body of mass m.
static func shape_at(g: PackedFloat32Array, m: float, rules := {}) -> Vector2:
	var b := body_at(g, m, rules)
	return Vector2(b.w, 2.0 * b.z)


## Energy each unit of the food's mass gives it (diet x the food's elements x digest x
## food_energy): 0 = it can't live on that food.
static func food_value(g: PackedFloat32Array, food: PackedFloat32Array, rules: Dictionary) -> float:
	if food.is_empty():
		return 0.0
	var comp := EvoGenome.composition(food)
	var v := 0.0
	for e in EvoRegistry.ELEMENTS:
		v += comp[e] * gene(g, "diet_%d" % e)
	return v * gene(g, "digest") * float(rules.food_energy)


## A plant's shape costs per second (bd: its body now, EvoLight.body), the same on the CPU and
## GPU (sys_metabolism, evo_gpu_shader): its working leaves (as what they make) x rule
## shape_strictness x ln(its height / the best height for its width)²; the best height: rule
## shape_height (1 m wide) x width^shape_slope. Nothing at its best shape; twice too tall costs
## as twice too flat, at every size. (energy_at: x its best light, like its leaves' other costs.)
static func shape_cost(bd: Vector4, rules: Dictionary) -> float:
	var cw := maxf(2.0 * bd.z, 1e-3)
	var ch := maxf(bd.w - bd.y, 1e-3)
	var off := log(ch / (maxf(float(rules.get("shape_height", 0.9)), 1e-3) * pow(cw, float(rules.get("shape_slope", 0.8)))))
	return EvoLight.leaf_volume(bd, float(rules.get("side_light", 1.0))).y \
			* float(rules.get("shape_strictness", 1.2)) * off * off


## Energy per second of a body of mass m (energy in, out, by part).
static func energy_at(g: PackedFloat32Array, m: float, rules: Dictionary, env := {}) -> Dictionary:
	var s := pow(maxf(m, 0.0), 1.0 / 3.0)
	var bd := EvoLight.body(g, 0, s, leaf_exp(rules))
	var lv := EvoLight.leaf_volume(bd, float(rules.get("side_light", 1.0)))
	var leaf := lv.x                              # its volume: what its leaves cost
	var work := lv.y                              # its top + side area: what works
	var light: float = env.get("light", float(rules.light))
	var moving: float = env.get("moving", 0.0 if is_plant(g) else 0.5)
	var eating: float = env.get("eating", 0.0 if gene(g, "bite") <= 0.05 else 0.5)
	var food: PackedFloat32Array = env.get("food", PackedFloat32Array())
	var photo := gene(g, "photo")
	var lo := gene(g, "light_opt")                # its leaves' capacity: they make x lo
	var lc := pow(maxf(lo, 1e-3), float(rules.get("leaf_cost_exp", 0.5)))   # ... and cost x lo^leaf_cost_exp
	var photo_in := photo * work * lo * float(rules.photo_rate) * float(env.get("share", 1.0)) \
			* EvoLight.response(light, lo, gene(g, "specialisation"), float(rules.get("light_spread", 0.25)))
	var leaf_cost := photo * leaf * lc * float(rules.photo_cost)
	var burn := 0.0                               # (too much light: in the curve itself, EvoLight.response)
	var bite := gene(g, "bite") * float(rules.bite_rate) * maxf(s, 0.2) * eating   # mass / s
	var food_in := bite * food_value(g, food, rules) if bite > 0.0 else 0.0
	var base := EvoLight.upkeep_mass(m, photo) * float(rules.upkeep_base)
	# (growth upkeep: x its leaves' capacity, best light, like their upkeep)
	# its shape: how far from the best height for its width (shape_cost)
	var side := shape_cost(bd, rules) * lo if is_plant(g) else 0.0   # (x best light: shade plants are thin, cheap to build)
	var gup := float(rules.get("growth_upkeep", 0.3)) * gene(g, "growth") * leaf * lc if is_plant(g) else 0.0
	var defence := m * float(rules.defence_cost) * gene(g, "defence")
	var motion := m * (float(rules.move_cost) * gene(g, "mobility") + float(rules.flight_cost)
			* gene(g, "flight")) * (0.3 + moving)
	var ac := age_cost(g, rules)                  # its aging speed: a cheaper upkeep
	leaf_cost *= ac; base *= ac; side *= ac; gup *= ac; defence *= ac; motion *= ac
	if gene(g, "dormant") > 0.5:                  # a seed (dormant stage): no leaves, no costs
		photo_in = 0.0; food_in = 0.0; leaf_cost = 0.0; base = 0.0; side = 0.0; gup = 0.0
		defence = 0.0; motion = 0.0; bite = 0.0
	return {"light_in": photo_in, "food_in": food_in, "leaves": leaf_cost, "body": base,
			"side": side, "growth_upkeep": gup, "age_cost": ac, "damage": burn, "defence": defence, "motion": motion, "bite_mass": bite,
			"in": photo_in + food_in, "out": leaf_cost + base + side + gup + burn + defence + motion,
			"net": photo_in + food_in - leaf_cost - base - side - gup - burn - defence - motion}


static func _so_far(b: Dictionary, t: float, births: int) -> Dictionary:
	var d := b.duplicate()
	d["time"] = t
	d["births"] = births
	return d


## Per stage it reached: its budget there (life()'s budget, time, births: this stage's own).
static func _per_stage(by: Array) -> Array:
	var out := []
	for k in by.size():
		var d: Dictionary = by[k].duplicate()
		if k > 0:
			for key in d:
				d[key] -= by[k - 1][key]
		out.append(d)
	return out


## The adult's energy per second, and the light it needs to break even (-1: never).
static func energy(g: PackedFloat32Array, rules: Dictionary, env := {}) -> Dictionary:
	g = EvoGenome.snap_size(g, float(rules.get("size_step", 0.25)))   # (its sizes as it will be born)
	var child := child_mass(g, rules)
	g = stage_of(g, env)                          # (g: the whole genome; this: env's stage, its body)
	var m := adult_mass(g, rules)
	var d := energy_at(g, m, rules, env)
	d["mass"] = m
	d["cap"] = m * float(rules.energy_cap)
	# Break-even light (with the same food): bisection on the light, below the light where
	# its net is best (above it, too much light: it falls again, light damage)
	var e2 := env.duplicate()
	var top := 0.0
	var top_net := -INF
	for k in 41:
		e2["light"] = k / 40.0
		var nv: float = energy_at(g, m, rules, e2)["net"]
		if nv > top_net:
			top_net = nv
			top = k / 40.0
	d["best_light"] = top                         # (the light where it nets most, 0..1)
	if top_net < 0.0:
		d["break_even"] = -1.0
	else:
		var lo := 0.0
		var hi := top
		for k in 30:
			e2["light"] = (lo + hi) * 0.5
			if energy_at(g, m, rules, e2)["net"] >= 0.0:
				hi = e2["light"]
			else:
				lo = e2["light"]
		d["break_even"] = hi
	# Breeding: what one breeding costs, and what it must have saved first
	var litter := maxi(int(gene(g, "litter")), 1)
	d["litter"] = litter
	d["child"] = child
	d["breed_mass"] = child * litter
	d["breed_energy"] = child * litter * float(rules.child_energy)
	# a plant's litter: its cost (seed mass built + the energy each seed carries)
	d["litter_cost"] = child * litter * (float(rules.grow_cost) + float(rules.child_energy))
	d["reach"] = float(rules.get("seed_reach", 5.0)) / pow(maxf(child, 1e-6), 1.0 / 3.0)   # how far beyond its crown its offspring land, at most
	d["spread"] = body_at(g, d["mass"], rules).z + d["reach"]   # from its centre: 0 .. this
	# what its seeds draw per second once full size: its spare energy (its net, once its store
	# is past seed_keep), at most what its stock takes in: growth x grow_rate x its mass per s,
	# and its roots (an eater: its food, not counted here)
	var per := float(rules.grow_cost) + float(rules.child_energy)
	var rate := gene(g, "growth") * float(rules.grow_rate) * m
	if gene(g, "bite") <= 0.05:
		rate = minf(rate, gene(g, "uptake") * float(rules.uptake_rate) * pow(m, 2.0 / 3.0))
	if gene(g, "seeds") < 0.5:
		d["seed_draw"] = 0.0                      # (this stage makes no seeds)
	else:
		d["seed_draw"] = clampf(d["net"], 0.0, rate * per)
	d["litter_time"] = child * litter * per / d["seed_draw"] if d["seed_draw"] > 1e-9 else -1.0
	return d


## The adult's light-response curve (energy / s vs light 0..1, light only, no food; gross:
## what its leaves make less their light damage): pmax = its best, at light `best`, alpha =
## initial slope, half = light at half of pmax,
## rd = what it burns in the dark (leaves + body + defence + motion), comp = light where
## gross = rd (-1: never), opt = its best light (gene), spec = its specialisation, amp = what its
## leaves make x their curve (EvoLight.response), unit = the most leaves of this size can make in
## full sun (photo, best light and specialisation all 1): the chart's fixed scale.
static func light_response(g: PackedFloat32Array, rules: Dictionary, env := {}) -> Dictionary:
	var m := adult_mass(g, rules)
	var e := env.duplicate()
	e["food"] = PackedFloat32Array()
	e["light"] = 0.0
	var dark := energy_at(g, m, rules, e)
	var rd: float = dark["out"]
	var t := gene(g, "light_opt")
	var curve := PackedFloat32Array()             # gross, light 0 .. 1 (41 points)
	var pmax := 0.0
	var best := 0.0
	for k in 41:
		e["light"] = k / 40.0
		var ek := energy_at(g, m, rules, e)
		var v: float = ek["light_in"] - ek["damage"]
		curve.append(v)
		if v > pmax:
			pmax = v
			best = k / 40.0
	var full: float = curve[40]
	e["light"] = 0.01
	var alpha: float = energy_at(g, m, rules, e)["light_in"] / 0.01   # slope near darkness
	# Lowest light where the gross reaches a level (bisection below its best light)
	var reach := func(level: float) -> float:
		if pmax < level:
			return -1.0
		var lo := 0.0
		var hi := best
		for k in 30:
			e["light"] = (lo + hi) * 0.5
			var ek := energy_at(g, m, rules, e)
			if ek["light_in"] - ek["damage"] >= level:
				hi = e["light"]
			else:
				lo = e["light"]
		return hi
	var sp := gene(g, "specialisation")
	e["light"] = maxf(t, 1e-3)                    # (at its peak: response = sp)
	var amp: float = energy_at(g, m, rules, e)["light_in"] / maxf(sp, 1e-3)
	return {"amp": amp, "unit": amp / maxf(gene(g, "photo") * t, 1e-6), "spec": sp, "spread": float(rules.get("light_spread", 0.25)), "pmax": pmax, "best": best, "full": full, "alpha": alpha, "half": reach.call(pmax * 0.5),
			"rd": rd, "comp": reach.call(rd), "curve": curve, "opt": t}


## Elements (per element) of the adult body, one offspring, one breeding; and how much
## fresh soil (m²) holds each of them.
static func nutrients(g: PackedFloat32Array, rules: Dictionary, env := {}) -> Dictionary:
	var child := child_mass(g, rules)
	g = stage_of(g, env)                          # (g: the whole genome; this: env's stage)
	var comp := EvoGenome.composition(g)
	var m := adult_mass(g, rules)
	var litter := maxi(int(gene(g, "litter")), 1)
	var adult := PackedFloat32Array()
	var each := PackedFloat32Array()
	var breed := PackedFloat32Array()
	var soil_m2 := PackedFloat32Array()
	var cell_holds := float(rules.soil_per_cell)       # EvoSoil: per 4 x 4 m cell, each element
	var per_m2 := cell_holds / 16.0
	for e in EvoRegistry.ELEMENTS:
		adult.append(m * comp[e])
		each.append(child * comp[e])
		breed.append(child * litter * comp[e])
		soil_m2.append(m * comp[e] / maxf(per_m2, 1e-6))
	var worst := 0
	for e in EvoRegistry.ELEMENTS:
		if soil_m2[e] > soil_m2[worst]:
			worst = e
	var s := pow(m, 1.0 / 3.0)
	var sh := shape_at(g, m, rules)
	return {"comp": comp, "adult": adult, "offspring": each, "breeding": breed,
			"soil_m2": soil_m2, "limiting": worst, "cell_holds": cell_holds,
			"uptake_per_s": gene(g, "uptake") * float(rules.uptake_rate) * s * s,
			"crown_m2": PI * 0.25 * sh.y * sh.y, "height": sh.x, "crown": sh.y,
			"body": body_at(g, m, rules)}


## The computer's work for one agent per simulated second (GDScript engine, µs), by part.
## Plants are visited every 8 steps; movers act every step and think every think_every
## steps, looking at more neighbours the bigger its sense range (sys_brain caps it).
static func compute(g: PackedFloat32Array) -> Dictionary:
	if is_plant(g):
		var v := US_PLANT_VISIT * STEPS_PER_S / 8.0
		return {"total": v, "body": v, "moving": 0.0, "thinking": 0.0, "senses": 0.0,
				"scan": 0.0, "think_per_s": 0.0}
	var think_per_s := STEPS_PER_S / maxf(gene(g, "think_every"), 1.0)
	var r := gene(g, "sense_range")
	# Neighbours looked at per think: grows with the area sensed, capped (sys_brain)
	var scan := clampf(r * r * 0.25, 4.0, SCAN_CAP)
	var moving := US_MOVER_STEP * STEPS_PER_S
	var thinking := US_THINK * think_per_s
	var senses := US_SCAN * scan * think_per_s
	return {"total": moving + thinking + senses, "body": 0.0, "moving": moving,
			"thinking": thinking, "senses": senses, "scan": scan, "think_per_s": think_per_s}


## One agent's life from birth, in steps of `dt` seconds (plenty of soil; the light, food
## and time spent moving / eating of `env`), through its life stages (g: the whole genome,
## EvoGenome) as the engines run them (sys_metabolism, sys_act, sys_lifecycle): born with its
## first stage's body; in each stage its body stays, energy comes in, its element
## stock fills (roots, food; at most element_cap x its mass); it jumps to its next stage after
## stage_time once its stock holds the extra matter and it can pay it and keep stage_reserve of
## the next store; what is left over makes seeds, if the stage makes them. Returns the curves (t, mass, energy, births) and what
## happened: when it reached its last stage, first bred, how many offspring, how it ended.
## in_debt: it doesn't die when its energy runs out: it goes on (to its lifespan) paying in
## debt; "debt" is what it owes at the end (the Designer's energy totals).
## ideal: its plan, theoretical: its stores fill at their full rate (no energy, soil or food
## limit), it jumps as soon as its store is full and its time is up, paying in debt if it must.
static func life(g: PackedFloat32Array, rules: Dictionary, env := {}, dt := 0.25, t_max := 2000.0, in_debt := false, ideal := false) -> Dictionary:
	in_debt = in_debt or ideal
	g = EvoGenome.snap_size(g, float(rules.get("size_step", 0.25)))   # (its sizes as it will be born)
	var n := EvoGenome.stage_count(g)
	var stages: Array = []
	var masses := PackedFloat32Array()
	for k in n:
		stages.append(EvoGenome.stage(g, k))
		masses.append(adult_mass(stages[k], rules))
	var M := masses[n - 1]                        # (its last stage's mass: "adult")
	var child := masses[0]                        # (a child: born with its first stage's body)
	var food: PackedFloat32Array = env.get("food", PackedFloat32Array())
	var fcomp := EvoGenome.composition(food) if not food.is_empty() else PackedFloat32Array()
	var grow_cost := maxf(float(rules.grow_cost), 1e-6)
	var cap_r := float(rules.energy_cap)
	var soil := PackedFloat32Array()              # what its roots can still take
	for k in EvoRegistry.ELEMENTS:
		soil.append(float(env.get("soil", rules.soil_per_cell)))
	var soil_short := false
	var m := child
	var e := child * float(rules.child_energy)
	var reserve := 0.0                            # its reserve (out of a seed: energy its store can't hold)
	var stock := 0.0                              # its element stock
	var stage := 0
	var in_stage := 0.0
	var t := 0.0
	var births := 0
	var adult_at := -1.0 if n > 1 else 0.0
	var first_breed := -1.0
	var end := "lives on (end of the run)"
	var ts := PackedFloat32Array()
	var ms := PackedFloat32Array()
	var es := PackedFloat32Array()
	var bs := PackedFloat32Array()
	var jumps := PackedFloat32Array()             # when it reached each stage after the first
	var max_age := EvoRegistry.life_of(gene(stages[0], "age_speed"), rules)   # (one gene for all its stages)
	var lifespan := minf(t_max, max_age)
	var sample := maxf(minf(lifespan, t_max) / 200.0, dt)
	var next_sample := 0.0
	# its budget over its life (energy), its milestones, what held its stores back (seconds)
	var b := {"gained": 0.0, "upkeep": 0.0, "up_leaves": 0.0, "up_body": 0.0, "up_growth": 0.0,
			"up_shape": 0.0, "up_other": 0.0, "growth": 0.0, "seeds": 0.0, "lost": 0.0,
			"lim_gene": 0.0, "lim_soil": 0.0, "lim_energy": 0.0}
	var by := []                                  # its budget so far when it left each stage (and at the end)
	var t_half := -1.0
	var t_full := -1.0
	var last_breed := -1.0
	var litters := 0
	var breed_t := PackedFloat32Array()           # when each litter was released
	var grs := PackedFloat32Array()                # per sample: energy per s into growth, into seeds
	var srs := PackedFloat32Array()                # (mean since the sample before)
	var g_acc := 0.0
	var s_acc := 0.0
	var max_debt := 0.0                           # (in_debt: the most it owed at once)
	var last_s := 0.0
	var wear := 0.0                               # (its age / its lifespan)
	end = ""
	while t < t_max:
		var gs: PackedFloat32Array = stages[stage]
		wear += dt / max_age
		if wear >= 1.0:
			end = "dies of old age at %.0f s" % t
			break
		var dorm := gene(gs, "dormant") > 0.5
		var d := energy_at(gs, m, rules, env)
		e += d["net"] * dt
		if e < 0.0 and reserve > 0.0:             # short: its reserve pays
			var pay := minf(reserve, -e)
			reserve -= pay
			e += pay
		b.gained += d["in"] * dt
		b.upkeep += d["out"] * dt
		b.up_leaves += (d["leaves"] + d["damage"]) * dt   # (light damage: a leaf cost)
		b.up_body += d["body"] * dt
		b.up_growth += d["growth_upkeep"] * dt
		b.up_shape += d["side"] * dt
		b.up_other += (d["defence"] + d["motion"]) * dt
		var plant := is_plant(gs)
		var s3 := pow(m, 1.0 / 3.0)
		var rate := gene(gs, "growth") * float(rules.grow_rate)
		# what its roots and its food bring this step (the scarcest element limits it)
		var by_soil := gene(gs, "uptake") * float(rules.uptake_rate) * s3 * s3 * dt
		for k in EvoRegistry.ELEMENTS:
			var c := EvoGenome.composition(gs)[k]
			if c > 1e-6:
				by_soil = minf(by_soil, soil[k] / c)
		var by_food := 0.0
		if not fcomp.is_empty() and d["bite_mass"] > 0.0:
			by_food = INF
			var comp := EvoGenome.composition(gs)
			for k in EvoRegistry.ELEMENTS:
				if comp[k] > 1e-6:
					by_food = minf(by_food, d["bite_mass"] * dt * fcomp[k] / comp[k])
		# Its element stock, up to what its body can hold
		var hold2 := holds(m, rules)
		var m2n := masses[stage + 1] if stage < n - 1 else 0.0   # (its next body)
		var jump := jump_needs(m, m2n, gene(gs, "stage_reserve"), rules) if not dorm else Vector2.ZERO
		var able := can_hold(m, jump, rules)      # (else it never leaves this stage)
		if not dorm and stock < hold2.x - 1e-6:
			var want := minf(rate * m * dt, hold2.x - stock)
			var got := want if ideal else minf(want, by_soil + by_food)
			if stock < jump.x - 1e-4 and able:    # (what its next body waits for)
				if got >= want * 0.999:
					b.lim_gene += dt
				else:
					b.lim_soil += dt
			if got > 0.0:
				var from_soil := minf(got, by_soil)
				var comp := EvoGenome.composition(gs)
				for k in EvoRegistry.ELEMENTS:
					soil[k] -= from_soil * comp[k]
				stock += got
			if got < want * 0.01 and by_food <= 0.0 and gene(gs, "uptake") > 0.0 and not ideal:
				soil_short = true
		var hold := hold2.y
		if dorm:
			hold = maxf(hold, e)                  # (a seed keeps what it was given)
		if e > hold:
			b.lost += e - hold                    # its store full: the rest is lost
		e = minf(e, hold)
		if t_half < 0.0 and m >= 0.5 * M:
			t_half = t
		if t_full < 0.0 and m >= 0.99 * M:
			t_full = t
		if e < 0.0:
			max_debt = maxf(max_debt, -e)
			if end == "":
				end = "starves at %.0f s" % t
			if not in_debt:
				break
		# Its next stage (sys_lifecycle)
		in_stage += dt
		if stage < n - 1 and in_stage >= gene(gs, "stage_time"):
			var m2 := masses[stage + 1]
			var dm := m2 - m
			var go := true
			if dorm:                              # a seed germinates: a lighter (or as heavy) next body, light near its best here
				var ns: PackedFloat32Array = stages[stage + 1]
				var l := float(env.get("light", float(rules.light))) / maxf(float(rules.light), 1e-6)
				go = dm <= 1e-4 and (gene(ns, "dormant") > 0.5 or not is_plant(ns) or gene(ns, "photo") <= 0.05
						or light_ok(l, gene(ns, "light_opt"), gene(ns, "specialisation"), rules))
				if not go:
					end = "seed dies at %.0f s: can't germinate here (%s)" % [t, "its next body is heavier" if dm > 1e-4 else "light off its best"]
					break
				if go and gene(ns, "dormant") <= 0.5:
					var cap2 := cap_r * m2
					if e > cap2:
						reserve += e - cap2
						e = cap2
			elif dm > 0.0:
				go = able and stock >= dm - 1e-4 and (ideal or e >= jump.y * 0.99999 - 1e-4)
				if go:
					var take := minf(dm, stock)
					stock -= take
					e -= take * grow_cost
					b.growth += take * grow_cost
					g_acc += take * grow_cost
				elif able and stock >= dm - 1e-4:
					b.lim_energy += dt                # its store is full: it waits for energy
			if go:
				by.append(_so_far(b, t, births))
				m = m2
				stock = minf(stock, holds(m, rules).x)   # (a smaller body: the rest to the soil)
				stage += 1
				in_stage = 0.0
				jumps.append(t)
				if stage == n - 1:
					adult_at = t
		# Breeding (sys_reproduction): every whole litter it can pay from what its stores hold
		# beyond its next body's needs and seed_keep
		gs = stages[stage]
		if gene(gs, "seeds") >= 0.5 and gene(gs, "dormant") <= 0.5:
			var lit := maxi(int(gene(gs, "litter")), 1)
			var keep := jump_needs(m, masses[stage + 1], gene(gs, "stage_reserve"), rules) if stage < n - 1 else Vector2.ZERO
			if not can_hold(m, keep, rules):
				keep = Vector2.ZERO
			var have := stock - keep.x if ideal else seed_mass(m, stock, e, keep, rules)
			if have >= child * lit - 1e-4:
				var k := clampi(int(floor((have + 1e-4) / (child * lit))), 1, 20 if is_plant(gs) else 1)
				var pay := child * lit * k * (grow_cost + float(rules.child_energy))
				births += lit * k
				litters += k
				last_breed = t
				breed_t.append(t)
				stock = maxf(stock - child * lit * k, 0.0)
				e -= pay
				b.seeds += pay
				s_acc += pay
				if first_breed < 0.0:
					first_breed = t
		if t >= next_sample:
			ts.append(t)
			ms.append(m)
			es.append(e)
			bs.append(births)
			var gap := maxf(t - last_s, dt)
			grs.append(g_acc / gap)
			srs.append(s_acc / gap)
			g_acc = 0.0
			s_acc = 0.0
			last_s = t
			next_sample += sample
		t += dt
	var span := max_age if is_finite(max_age) else t_max   # (its lifespan, even if it died early: starved; immortal: the run)
	if end == "":
		end = "lives on (end of the run)"
	if stage < n - 1 and gene(stages[stage], "dormant") <= 0.5 and not can_hold(m, jump_needs(m, masses[stage + 1], gene(stages[stage], "stage_reserve"), rules), rules):
		end += ", stuck in stage %d: can't store enough for the next" % (stage + 1)
	if soil_short and adult_at < 0.0:
		end += ", stunted: its soil cell ran out"
	elif soil_short:
		end += " (its soil cell ran out)"
	by.append(_so_far(b, t, births))
	ts.append(t)
	ms.append(m)
	es.append(maxf(e, 0.0))
	bs.append(births)
	grs.append(g_acc / maxf(t - last_s, dt))
	srs.append(s_acc / maxf(t - last_s, dt))
	return {"grow_rate": grs, "seed_rate": srs, "t": ts, "mass": ms, "energy": es, "births": bs, "adult_at": adult_at,
			"first_breed": first_breed, "offspring": births, "end": end, "lived": t,
			"adult_mass": M, "soil_short": soil_short, "budget": b, "left": maxf(e, 0.0),
			"debt": maxf(-e, 0.0), "max_debt": max_debt,
			"start_energy": child * float(rules.child_energy), "t_half": t_half, "t_full": t_full,
			"litters": litters, "breed_t": breed_t, "every": (last_breed - first_breed) / (litters - 1) if litters > 1 else -1.0,
			"span": minf(span, t_max), "dies_old": span < t_max,
			"stage_masses": masses, "stage_budgets": _per_stage(by), "jumps": jumps, "stages_reached": stage + 1}


## Germination (EvoWorld.light_ok): light l (0..1 of the sky) near best light lo, for specialisation s.
static func light_ok(l: float, lo: float, s: float, rules: Dictionary) -> bool:
	var wdw := EvoLight.germ_factor(s, float(rules.get("germ_window", 1.5)))
	return l >= lo / wdw - 1e-6 and l <= lo * wdw + 1e-6


## The light window where a stage sprouts (EvoLight.germ_factor): [lo / w, lo x w].
static func germ_range(g: PackedFloat32Array, rules: Dictionary) -> Vector2:
	var wdw := EvoLight.germ_factor(gene(g, "specialisation"), float(rules.get("germ_window", 1.5)))
	var lo := gene(g, "light_opt")
	return Vector2(lo / wdw, lo * wdw)


## What its stores can never hold (rules energy_cap, element_cap x its mass): each stage's next
## body, then each seeding stage's litter.
static func store_warnings(whole: PackedFloat32Array, rules: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	whole = EvoGenome.snap_size(whole, float(rules.get("size_step", 0.25)))
	var n := EvoGenome.stage_count(whole)
	var child := child_mass(whole, rules)
	for k in n:
		var g := EvoGenome.stage(whole, k)
		if gene(g, "dormant") > 0.5:
			continue
		var m := adult_mass(g, rules)
		var h := holds(m, rules)
		var need := Vector2.ZERO
		if k < n - 1:
			need = jump_needs(m, adult_mass(EvoGenome.stage(whole, k + 1), rules), gene(g, "stage_reserve"), rules)
			if not can_hold(m, Vector2(0.0, need.y), rules):
				out.append("Stage %d can't store enough energy for stage %d: needs %.2f, holds %.2f. It never leaves stage %d." % [k + 1, k + 2, need.y, h.y, k + 1])
			if not can_hold(m, Vector2(need.x, 0.0), rules):
				out.append("Stage %d can't store enough elements for stage %d: needs %.2f, holds %.2f. It never leaves stage %d." % [k + 1, k + 2, need.x, h.x, k + 1])
			if not can_hold(m, need, rules):
				need = Vector2.ZERO
		if gene(g, "seeds") < 0.5:
			continue
		var lit := child * maxi(int(gene(g, "litter")), 1)
		var per := float(rules.grow_cost) + float(rules.child_energy)
		var free_e := h.y - maxf(float(rules.get("seed_keep", 0.5)) * h.y, need.y)
		var after := " beyond what stage %d needs" % (k + 2) if need.y > 0.0 else ""
		if lit * per > free_e + 1e-4:
			out.append("Stage %d can't store enough energy for a litter of %d: needs %.2f, has room for %.2f%s (it keeps seed_keep of its store). It makes no seeds in this stage." % [k + 1, int(gene(g, "litter")), lit * per, free_e, after])
		if lit > h.x - need.x + 1e-4:
			out.append("Stage %d can't store enough elements for a litter of %d: needs %.2f, has room for %.2f%s. It makes no seeds in this stage." % [k + 1, int(gene(g, "litter")), lit, h.x - need.x, after])
	return out


## Why the design can't live or breed, as short sentences (empty: none found).
static func warnings(g: PackedFloat32Array, rules: Dictionary, env := {}) -> PackedStringArray:
	var out := PackedStringArray()
	var whole := g
	var en := energy(g, rules, env)
	var child := child_mass(g, rules)
	g = stage_of(g, env)                          # (g: the whole genome; this: env's stage)
	var n := EvoGenome.stage_count(whole)
	var any_seeds := false
	for k in n:
		var sk := EvoGenome.stage(whole, k)
		if gene(sk, "seeds") >= 0.5 and gene(sk, "dormant") <= 0.5:
			any_seeds = true
		if gene(sk, "dormant") > 0.5:
			if k == n - 1:
				out.append("Stage %d is dormant (a seed) and the last: it never leaves it." % (k + 1))
			else:
				var m1 := adult_mass(sk, rules)
				var m2 := adult_mass(EvoGenome.stage(whole, k + 1), rules)
				if m2 > m1 + 1e-4:
					out.append("Stage %d is a seed (%.3f) lighter than stage %d (%.3f): a seed builds nothing (no leaves, no roots), so it never germinates. Make the seed heavier or the next stage smaller." % [k + 1, m1, k + 2, m2])
	out.append_array(store_warnings(whole, rules))
	if not any_seeds:
		out.append("No life stage makes seeds: it never breeds.")
	if n == 1:
		out.append("One life stage: its children are born as adults (each costs a whole adult body). A small first stage (a seed) makes cheap children.")
	var plant := is_plant(g)
	var eats := gene(g, "bite") > 0.05
	var photo := gene(g, "photo") > 0.05
	if not photo and not eats:
		out.append("No energy source: give it photosynthesis or a bite.")
	if eats:
		var food: PackedFloat32Array = env.get("food", PackedFloat32Array())
		if not food.is_empty() and food_value(g, food, rules) < 0.05:
			out.append("It can't digest the chosen food: raise the 'Digests' genes of what the food is made of.")
		if plant:
			out.append("It bites but can't move: it only eats what grows within reach.")
	if gene(g, "uptake") <= 0.0 and not eats:
		out.append("No root uptake and no bite: it can't take the elements to grow.")
	# Its seeds: where they land (from its centre, at random 0 .. its crown's radius + seed_reach /
	# mass^(1/3)): under its own crown (one crown above) the light may be off their best (rule
	# germ_window). A seed (dormant first stage) waits: the stage it grows into decides.
	var sprouter := EvoGenome.stage(whole, 0)
	if gene(sprouter, "dormant") > 0.5 and n > 1:
		sprouter = EvoGenome.stage(whole, 1)
	if plant and gene(g, "photo") > 0.05 and gene(sprouter, "photo") > 0.05:
		var reach := float(rules.get("seed_reach", 5.0)) / pow(maxf(child, 1e-6), 1.0 / 3.0)
		var abd := body_at(g, en["mass"], rules)
		var crown := abd.z                         # (its adult crown's radius)
		var under := exp(-float(rules.get("crown_darkness", 1.5)))
		var gr := germ_range(sprouter, rules)
		var out_frac := reach / maxf(crown + reach, 1e-6)   # (beyond its crown: the last `reach` of the spread)
		if not light_ok(under, gene(sprouter, "light_opt"), gene(sprouter, "specialisation"), rules) and out_frac < 0.3:
			out.append("Only %d%% of its seeds land beyond its own crown (up to %.1f m beyond its edge, %.1f m from its centre); under it the light (%.2f) is off what they sprout in (%.2f .. %.2f, around its best light). Lighter seeds spread further; or a narrower crown, or a best light for its first stage that fits its own shade." % [
					roundi(100.0 * out_frac), reach, crown + reach, under, gr.x, gr.y])
		if gr.y < 1.0 and gr.x > under * under:
			out.append("Its seedlings sprout only in light %.2f .. %.2f: neither in the open (1) nor under two crowns (%.2f)." % [gr.x, gr.y, under * under])
	if en["net"] < 0.0:
		out.append("The adult loses energy (%.2f / s) even here: it starves." % en["net"])
	if gene(g, "uptake") > 0.0 and not eats:
		var nu := nutrients(g, rules)
		var short := PackedStringArray()
		for e in EvoRegistry.ELEMENTS:
			if nu["adult"][e] > nu["cell_holds"]:
				short.append("%.1f %s" % [nu["adult"][e], EvoRegistry.ELEMENT_NAMES[e]])
		if not short.is_empty():
			out.append("Its roots reach one 4 x 4 m soil cell, holding %.1f of each element when fresh, but its adult body needs %s: it can't grow up on soil alone (smaller adult, or less of that element)." % [nu["cell_holds"], ", ".join(short)])
	return out

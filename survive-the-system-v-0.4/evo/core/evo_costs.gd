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


static func stem(rules: Dictionary) -> Vector2:
	return Vector2(float(rules.get("stem_thickness", 0.02)), float(rules.get("stem_per_width", 0.05)))


## The share of rule life_upkeep its long life costs: lifespan / (lifespan + rule life_half),
## lifespan = 1 / (aging x aging_speed). Short lives: about lifespan / life_half; long ones
## level off; immortal (aging 0): 1, all of life_upkeep.
static func life_share(r: float, speed: float, half: float) -> float:
	var rs := r * speed
	return 1.0 / (1.0 + half * rs) if half > 0.0 else 1.0   # (= T / (T + half), T = 1 / rs)


static func leaf_exp(rules: Dictionary) -> float:
	return float(rules.get("leaf_mass_exp", 0.5))


static func adult_mass(g: PackedFloat32Array, rules := {}) -> float:
	return EvoLight.adult_mass(g, 0, stem(rules), leaf_exp(rules))


## Its body at mass m (EvoLight.body): core width, core height, crown radius, top (m).
static func body_at(g: PackedFloat32Array, m: float, rules := {}) -> Vector4:
	return EvoLight.body(g, 0, pow(maxf(m, 0.0), 1.0 / 3.0), stem(rules), leaf_exp(rules))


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
## GPU (sys_metabolism, evo_gpu_shader): its crown's side branches, rule branch_support x
## width³ / top^branch_height_exp (top: its total height, stem + crown, 1 m or more: a tall
## plant holds wide branches more cheaply); its crown's height, rule crown_height_cost x
## height²; its stem, rule stem_cost x its adult stem height (Hs, gene stem_height)^stem_cost_exp
## x (its stem now / Hs)³ = x mass / adult mass: a growing plant pays its stem in proportion to
## its size, the same per kg as its adult (none without a stem).
static func shape_cost(bd: Vector4, rules: Dictionary, stem_adult: float) -> float:
	var cw := 2.0 * bd.z
	var ch := maxf(bd.w - bd.y, 0.0)
	var c := float(rules.get("branch_support", 0.08)) * cw * cw * cw \
			/ pow(maxf(bd.w, 1.0), float(rules.get("branch_height_exp", 0.35))) \
			+ float(rules.get("crown_height_cost", 0.2)) * ch * ch
	if stem_adult > 0.0:
		var f := bd.y / stem_adult
		c += float(rules.get("stem_cost", 3.5)) * pow(stem_adult, float(rules.get("stem_cost_exp", 0.9))) * f * f * f
	return c


## Energy per second of a body of mass m (energy in, out, by part).
static func energy_at(g: PackedFloat32Array, m: float, rules: Dictionary, env := {}) -> Dictionary:
	var s := pow(maxf(m, 0.0), 1.0 / 3.0)
	var bd := EvoLight.body(g, 0, s, stem(rules), leaf_exp(rules))
	var lv := EvoLight.leaf_volume(bd, float(rules.get("crown_density", 0.5)))
	var leaf := lv.x                              # its leaves (the crown's volume): what they cost
	var work := lv.y                              # the part that works (light fades inside)
	var light: float = env.get("light", float(rules.light))
	var moving: float = env.get("moving", 0.0 if is_plant(g) else 0.5)
	var eating: float = env.get("eating", 0.0 if gene(g, "bite") <= 0.05 else 0.5)
	var food: PackedFloat32Array = env.get("food", PackedFloat32Array())
	var photo := gene(g, "photo")
	var lo := gene(g, "light_opt")                # its leaves' capacity: they make and cost x lo
	var photo_in := photo * work * lo * float(rules.photo_rate) * float(env.get("share", 1.0)) \
			* EvoLight.response(light, lo)
	var leaf_cost := photo * leaf * lo * float(rules.photo_cost)
	# too much light for its leaves: damage (rule light_damage x L² / best light)
	var burn := photo * work * float(rules.get("light_damage", 0.05)) * float(env.get("share", 1.0)) \
			* EvoLight.damage(light, lo)
	var bite := gene(g, "bite") * float(rules.bite_rate) * maxf(s, 0.2) * eating   # mass / s
	var food_in := bite * food_value(g, food, rules) if bite > 0.0 else 0.0
	var base := EvoLight.upkeep_mass(m, photo) * float(rules.upkeep_base)
	# (growth and life upkeep: x its leaves' capacity, best light, like their upkeep)
	# its shape: its crown's branches and height, its stem (shape_cost)
	var side := shape_cost(bd, rules, gene(g, "stem_height")) if is_plant(g) else 0.0
	var gup := float(rules.get("growth_upkeep", 0.3)) * gene(g, "growth") * leaf * lo if is_plant(g) else 0.0
	var life := life_share(gene(g, "aging"), float(rules.get("aging_speed", 0.05)), float(rules.get("life_half", 2000.0)))
	var lup := float(rules.get("life_upkeep", 0.4)) * life * leaf * lo if is_plant(g) else 0.0
	var defence := m * float(rules.defence_cost) * gene(g, "defence")
	var motion := m * (float(rules.move_cost) * gene(g, "mobility") + float(rules.flight_cost)
			* gene(g, "flight")) * (0.3 + moving)
	return {"light_in": photo_in, "food_in": food_in, "leaves": leaf_cost, "body": base,
			"side": side, "growth_upkeep": gup, "life_upkeep": lup, "damage": burn, "defence": defence, "motion": motion, "bite_mass": bite,
			"in": photo_in + food_in, "out": leaf_cost + base + side + gup + lup + burn + defence + motion,
			"net": photo_in + food_in - leaf_cost - base - side - gup - lup - burn - defence - motion}


## The adult's energy per second, and the light it needs to break even (-1: never).
static func energy(g: PackedFloat32Array, rules: Dictionary, env := {}) -> Dictionary:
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
	var child := gene(g, "offspring_mass")
	d["litter"] = litter
	d["breed_mass"] = child * litter
	d["breed_energy"] = child * litter * float(rules.child_energy)
	# a plant's litter: its cost (seed mass built + the energy each seed carries)
	d["litter_cost"] = child * litter * (float(rules.grow_cost) + float(rules.child_energy))
	d["reach"] = float(rules.get("seed_reach", 5.0)) / pow(maxf(child, 1e-6), 1.0 / 3.0)   # how far beyond its crown its offspring land, at most
	d["spread"] = body_at(g, d["mass"], rules).z + d["reach"]   # from its centre: 0 .. this
	# what its seeds draw per second once full size: a plant, from its spare energy (its net,
	# once its store is past seed_keep), at most growth x grow_rate x its mass of seed per s; a
	# mover, at its growth rate x its litter's mass (a fixed draw)
	var per := float(rules.grow_cost) + float(rules.child_energy)
	var rate := gene(g, "growth") * float(rules.grow_rate)
	if is_plant(g):
		d["seed_draw"] = clampf(d["net"], 0.0, rate * d["mass"] * per)
	else:
		d["seed_draw"] = child * litter * per * rate
	d["litter_time"] = child * litter * per / d["seed_draw"] if d["seed_draw"] > 1e-9 else -1.0
	return d


## The adult's light-response curve (energy / s vs light 0..1, light only, no food; gross:
## what its leaves make less their light damage): pmax = its best, at light `best`, alpha =
## initial slope, half = light at half of pmax,
## rd = what it burns in the dark (leaves + body + defence + motion), comp = light where
## gross = rd (-1: never), opt = light where the net is best (1: always full sun).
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
	return {"pmax": pmax, "best": best, "full": full, "alpha": alpha, "half": reach.call(pmax * 0.5),
			"rd": rd, "comp": reach.call(rd), "curve": curve, "opt": t}


## Elements (per element) of the adult body, one offspring, one breeding; and how much
## fresh soil (m²) holds each of them.
static func nutrients(g: PackedFloat32Array, rules: Dictionary) -> Dictionary:
	var comp := EvoGenome.composition(g)
	var m := adult_mass(g, rules)
	var child := gene(g, "offspring_mass")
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
## and time spent moving / eating of `env`). Returns the curves (t, mass, energy, births)
## and what happened: when it grew up, first bred, how many offspring, how it ended.
## in_debt: it doesn't die when its energy runs out: it goes on (to its lifespan) paying in
## debt (no growth then); "debt" is what it owes at the end (the Designer's energy totals).
## ideal: its plan, theoretical: it grows at its full growth gene (no energy, soil or food
## limit) to full size, its litter fills at its full rate, to the end of its lifespan, in debt
## if it must (the Designer's energy totals: what its plan costs, what its leaves make on it).
static func life(g: PackedFloat32Array, rules: Dictionary, env := {}, dt := 0.25, t_max := 2000.0, in_debt := false, ideal := false) -> Dictionary:
	in_debt = in_debt or ideal
	var M := adult_mass(g, rules)
	var plant := is_plant(g)
	var stages := maxi(int(gene(g, "stages")), 1)
	var child := gene(g, "offspring_mass")
	var litter := maxi(int(gene(g, "litter")), 1)
	var comp := EvoGenome.composition(g)
	var food: PackedFloat32Array = env.get("food", PackedFloat32Array())
	var fcomp := EvoGenome.composition(food) if not food.is_empty() else PackedFloat32Array()
	var lifespan := minf(EvoRegistry.life_of(gene(g, "aging"), float(rules.get("aging_speed", 0.05))), t_max)
	var grow_cost := maxf(float(rules.grow_cost), 1e-6)
	var soil := PackedFloat32Array()              # what its roots can still take
	for k in EvoRegistry.ELEMENTS:
		soil.append(float(env.get("soil", rules.soil_per_cell)))
	var soil_short := false
	var m := child
	var e := child * float(rules.child_energy)
	var store := 0.0                              # a mature plant's seed store
	var stage := 0
	var t := 0.0
	var births := 0
	var adult_at := -1.0
	var first_breed := -1.0
	var end := "lives on (end of the run)"
	var ts := PackedFloat32Array()
	var ms := PackedFloat32Array()
	var es := PackedFloat32Array()
	var bs := PackedFloat32Array()
	var sample := maxf(minf(lifespan, t_max) / 200.0, dt)
	var next_sample := 0.0
	# its budget over its life (energy), its milestones, what held its growth back (seconds)
	var b := {"gained": 0.0, "upkeep": 0.0, "up_leaves": 0.0, "up_body": 0.0, "up_growth": 0.0,
			"up_life": 0.0, "up_shape": 0.0, "up_other": 0.0, "growth": 0.0, "seeds": 0.0, "lost": 0.0,
			"lim_gene": 0.0, "lim_soil": 0.0, "lim_energy": 0.0}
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
	while t < minf(lifespan, t_max):
		var m0 := m                               # (its mass as the step starts: the engines test this)
		var d := energy_at(g, m, rules, env)
		e += d["net"] * dt
		b.gained += d["in"] * dt
		b.upkeep += d["out"] * dt
		b.up_leaves += (d["leaves"] + d["damage"]) * dt   # (light damage: a leaf cost)
		b.up_body += d["body"] * dt
		b.up_growth += d["growth_upkeep"] * dt
		b.up_life += d["life_upkeep"] * dt
		b.up_shape += d["side"] * dt
		b.up_other += (d["defence"] + d["motion"]) * dt
		# Growth towards this stage's mass (a plant: its adult mass)
		var target := M if plant else M * float(stage + 1) / stages
		if ideal and m < target:                  # (its plan: the gene's pace, nothing limits it)
			var gi := minf(gene(g, "growth") * float(rules.grow_rate) * m * dt, target - m)
			m += gi
			e -= gi * grow_cost
			b.growth += gi * grow_cost
			g_acc += gi * grow_cost
		elif m < target and e > 0.0:
			var s := pow(m, 1.0 / 3.0)
			var gm := minf(gene(g, "growth") * float(rules.grow_rate) * m * dt, target - m)
			var from_soil := gene(g, "uptake") * float(rules.uptake_rate) * s * s * dt
			for k in EvoRegistry.ELEMENTS:           # the scarcest element in its cell limits it
				if comp[k] > 1e-6:
					from_soil = minf(from_soil, soil[k] / comp[k])
			var from_food := 0.0
			if not fcomp.is_empty() and d["bite_mass"] > 0.0:
				# Food builds the body too, in its proportions: the scarcest element limits it
				from_food = INF
				for k in EvoRegistry.ELEMENTS:
					if comp[k] > 1e-6:
						from_food = minf(from_food, d["bite_mass"] * dt * fcomp[k] / comp[k])
			var want := gm
			var by_matter := from_soil + from_food
			var by_energy := e / grow_cost
			if want <= by_matter and want <= by_energy:   # what held it back this step
				b.lim_gene += dt
			elif by_matter <= by_energy:
				b.lim_soil += dt
			else:
				b.lim_energy += dt
			gm = minf(gm, by_matter)
			gm = minf(gm, by_energy)
			if gm > 0.0:
				var by_soil := minf(gm, from_soil)
				for k in EvoRegistry.ELEMENTS:
					soil[k] -= by_soil * comp[k]
				m += gm
				e -= gm * grow_cost
				b.growth += gm * grow_cost
				g_acc += gm * grow_cost
			if from_soil < want * 0.01 and from_food <= 0.0 and gene(g, "uptake") > 0.0:
				soil_short = true
		elif m < target:
			b.lim_energy += dt                    # no energy to grow at all
		# Growth until full size; then its seeds (grow_cost + child_energy per unit of offspring
		# mass): a plant from its spare energy (above seed_keep x its store's size), at most growth x
		# grow_rate x its mass per s, never in debt; a mover in its last stage at its growth rate x
		# its litter's mass, from what it eats and its roots, as much as they bring
		if (plant or stage == stages - 1) and m0 >= M * 0.999:   # only once full size
			var per := grow_cost + float(rules.child_energy)
			var want := minf(gene(g, "growth") * float(rules.grow_rate) * child * litter * dt, 2.0 * child * litter - store)
			if plant:
				var spare := e - float(rules.get("seed_keep", 0.5)) * m * float(rules.energy_cap)
				want = minf(minf(gene(g, "growth") * float(rules.grow_rate) * m * dt, spare / per), 2.0 * child * litter - store)
			if not plant and not ideal:           # (sys_act, sys_metabolism)
				var s3 := pow(m, 1.0 / 3.0)
				var by_soil := gene(g, "uptake") * float(rules.uptake_rate) * s3 * s3 * dt
				for k in EvoRegistry.ELEMENTS:
					if comp[k] > 1e-6:
						by_soil = minf(by_soil, soil[k] / comp[k])
				var by_food := 0.0
				if not fcomp.is_empty() and d["bite_mass"] > 0.0:
					by_food = INF
					for k in EvoRegistry.ELEMENTS:
						if comp[k] > 1e-6:
							by_food = minf(by_food, d["bite_mass"] * dt * fcomp[k] / comp[k])
				want = minf(want, by_soil + by_food)
			if want > 1e-6:
				store += want
				e -= want * per
				b.seeds += want * per
				s_acc += want * per
		if e > m * float(rules.energy_cap):
			b.lost += e - m * float(rules.energy_cap)   # its store full: the rest is lost
		e = minf(e, m * float(rules.energy_cap))
		if t_half < 0.0 and m >= 0.5 * M:
			t_half = t
		if t_full < 0.0 and m >= 0.99 * M:
			t_full = t
		if e < 0.0:
			max_debt = maxf(max_debt, -e)
			if not end.begins_with("starves"):
				end = "starves at %.0f s" % t
			if not in_debt:
				break
		if stage < stages - 1 and m >= M * float(stage + 1) / stages * 0.95:
			stage += 1                            # (EvoSys lifecycle: by mass)
		var can_breed := plant or stage == stages - 1   # (a plant: once big enough for a litter)
		if can_breed and adult_at < 0.0:
			adult_at = t                          # (a mover: its last stage)
		# Breeding: once its litter store holds a litter (its body stays; paid as it filled)
		if can_breed:
			if store >= child * litter - 1e-4:
				births += litter
				litters += 1
				last_breed = t
				breed_t.append(t)
				store -= child * litter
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
	if t >= lifespan and lifespan < t_max:
		end = "dies of old age at %.0f s" % lifespan
	if soil_short and adult_at < 0.0:
		end += ", stunted: its soil cell ran out"
	elif soil_short:
		end += " (its soil cell ran out)"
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
			"span": minf(lifespan, t_max), "dies_old": lifespan < t_max}


## Why the design can't live or breed, as short sentences (empty: none found).
static func warnings(g: PackedFloat32Array, rules: Dictionary, env := {}) -> PackedStringArray:
	var out := PackedStringArray()
	var en := energy(g, rules, env)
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
	# mass^(1/3)): under its own crown (one crown above) they may be too dark to sprout (rule germ_light)
	if plant and gene(g, "photo") > 0.05:
		var child := gene(g, "offspring_mass")
		var reach := float(rules.get("seed_reach", 5.0)) / pow(maxf(child, 1e-6), 1.0 / 3.0)
		var abd := body_at(g, en["mass"], rules)
		var crown := abd.z                         # (its adult crown's radius)
		var under := exp(-(float(rules.get("crown_density", 0.5)) * maxf(abd.w - abd.y, 0.0)
				if float(rules.get("shade_by_depth", 1.0)) > 0.5 else float(rules.get("crown_darkness", 1.5))))
		var need := float(rules.get("germ_light", 0.5)) * minf(gene(g, "light_opt"), 1.0)
		var out_frac := reach / maxf(crown + reach, 1e-6)   # (beyond its crown: the last `reach` of the spread)
		if under < need and out_frac < 0.3:
			out.append("Only %d%% of its seeds land beyond its own crown (up to %.1f m beyond its edge, %.1f m from its centre); under it, too dark to sprout (%.2f of the light, they need %.2f). Lighter seeds spread further; or a narrower crown, or a lower best light (shade seeds sprout in less light)." % [
					roundi(100.0 * out_frac), reach, crown + reach, under, need])
	if en["net"] < 0.0:
		out.append("The adult loses energy (%.2f / s) even here: it starves." % en["net"])
	elif not plant and en["net"] < en["seed_draw"]:
		out.append("Its %s draw%s %.2f / s once full size, more than its adult makes (%.2f / s): it starves once it starts %s. A smaller or lighter litter, a slower growth, or more %s." % [
				"seeds" if plant else "litter", "" if plant else "s", en["seed_draw"], en["net"], "seeds" if plant else "breeding", "leaf" if plant else "food"])
	if gene(g, "uptake") > 0.0 and not eats:
		var nu := nutrients(g, rules)
		var short := PackedStringArray()
		for e in EvoRegistry.ELEMENTS:
			if nu["adult"][e] > nu["cell_holds"]:
				short.append("%.1f %s" % [nu["adult"][e], EvoRegistry.ELEMENT_NAMES[e]])
		if not short.is_empty():
			out.append("Its roots reach one 4 x 4 m soil cell, holding %.1f of each element when fresh, but its adult body needs %s: it can't grow up on soil alone (smaller adult, or less of that element)." % [nu["cell_holds"], ", ".join(short)])
	if gene(g, "offspring_mass") >= en["mass"]:
		out.append("Its offspring are born as heavy as the adult.")
	return out

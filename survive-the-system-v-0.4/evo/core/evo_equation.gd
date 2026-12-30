class_name EvoEquation
extends RefCounted
## A plant design as an equation (the Designer's Population tab): from its genes, how its
## population behaves, without running a world. The logistic equation with a disturbance:
##     dN/dt = r N (1 - N / K) - D N        N: adults per m²
## r: its growth when rare. K: adults per m² when full. D: the disturbance, the share of its
## plants killed per second, whatever their size. It settles at K (1 - D / r), and is lost
## when D reaches r.
##
## r (Euler-Lotka): one seed's descendants, B seeds per second from age T for L seconds:
## B e^(-r T) (1 - e^(-r L)) / r = 1. Every seed is taken to sprout and live if its light suits
## it: r is the most it can do. K: space (PACK of the ground under adult crowns: their solid
## tops can't overlap) and soil (what is in the ground / a population's matter per adult)
## together: 1/K = 1/K_space + 1/K_soil.
## Checked against worlds of one species (analysis/equation/README.md). It leaves out:
## how fast it crosses the ground (`reach` a generation), other species, animals. Near D = r
## chance decides: some designs are lost from about 0.7 r (AT_RISK).

const PACK := 0.32                             # ground under adult crowns when full (measured: 0.27 to 0.38)
const AT_RISK := 0.6                           # D / r above this: small, may be lost
const YOUNG := 1.6                             # a population's matter / its adults' (measured: 1.3 to 2.2)


## The same values under another disturbance (the life isn't run again: cheap).
static func disturbed(v: Dictionary, D: float) -> Dictionary:
	var out := v.duplicate()
	out.D = maxf(D, 0.0)
	out.R0 = lifetime_seeds(out.B, maxf(out.T, 0.0), out.L, out.D)
	out.N = settles(out.r, out.K, out.D)
	return out


## The design's values. env: light (0..1), soil (each element per 4 x 4 m), D (per s).
static func values(g: PackedFloat32Array, rules: Dictionary, env := {}) -> Dictionary:
	g = EvoGenome.snap_size(g, float(rules.get("size_step", 0.25)))
	var n := EvoGenome.stage_count(g)
	var last := EvoGenome.stage(g, n - 1)
	var light := float(env.get("light", 1.0))
	var soil := float(env.get("soil", EvoCosts.PLENTY))
	var D := maxf(float(env.get("D", 0.0)), 0.0)
	var out := {"why": "", "T": -1.0, "L": 0.0, "B": 0.0, "R0": 0.0, "r": 0.0, "K": 0.0, "K_space": 0.0,
			"K_soil": 0.0, "D": D, "N": 0.0, "reach": 0.0, "crown": 0.0}
	if not EvoCosts.is_plant(last) or EvoCosts.gene(last, "photo") <= 0.05:
		out.why = "Only for plants that live on light."
		return out
	# Room: adults per m²
	var M := EvoCosts.adult_mass(last, rules)
	var bd := EvoCosts.body_at(last, M, rules)
	out.crown = PI * bd.z * bd.z
	out.K_space = PACK / maxf(out.crown, 1e-6)
	out.K_soil = soil_adults(last, M, soil, rules)
	# Its seeds sprout in this light? (the first stage that isn't a seed)
	for k in n:
		var gs := EvoGenome.stage(g, k)
		if EvoCosts.gene(gs, "dormant") > 0.5:
			continue
		if EvoCosts.is_plant(gs) and EvoCosts.gene(gs, "photo") > 0.05 and not EvoCosts.light_ok(light, EvoCosts.gene(gs, "light_opt"), EvoCosts.gene(gs, "specialisation"), rules):
			var w := EvoCosts.germ_range(gs, rules)
			out.why = "Its seeds don't sprout in this light (%.2f): they need %.2f to %.2f." % [light, w.x, minf(w.y, 1.0)]
			return out
		break
	var one := one_life(g, rules, light, soil)
	if one.B <= 0.0:
		out.why = "It never makes seeds here (%s)." % one.end
		return out
	out.T = one.T
	out.B = one.B
	out.L = one.L
	out.R0 = lifetime_seeds(out.B, out.T, out.L, D)
	out.r = growth(out.B, out.T, out.L)
	out.K = 1.0 / (1.0 / out.K_space + 1.0 / maxf(out.K_soil, 1e-9))
	out.N = settles(out.r, out.K, D)
	out.reach = bd.z + float(rules.get("seed_reach", 5.0)) / EvoPopulation.size_of(maxf(EvoCosts.child_mass(g, rules), 1e-6))
	return out


## Adults per m² this soil's matter could build, their young included, each body with its element
## stock full.
static func soil_adults(last: PackedFloat32Array, M: float, soil: float, rules: Dictionary) -> float:
	var comp := EvoGenome.composition(last)
	var matter := INF                             # the most plant matter a m² of ground can make
	for k in range(1, EvoRegistry.ELEMENTS):      # (carbon: from the air)
		if comp[k] > 1e-6:
			matter = minf(matter, soil / 16.0 / comp[k])
	return matter / maxf(M * YOUNG * (1.0 + float(rules.get("element_cap", 50.0))), 1e-6)


## One life, alone in this light (0..1) and soil: T (first seeds at), B (seeds per s from
## then), L (for how long), end. B 0: it never makes seeds.
static func one_life(g: PackedFloat32Array, rules: Dictionary, light: float, soil: float) -> Dictionary:
	var lf := EvoCosts.life(g, rules, {"light": light * float(rules.light), "soil": soil}, 0.25, 1500.0)
	if int(lf.litters) == 0:
		return {"T": -1.0, "B": 0.0, "L": 0.0, "end": lf.end}
	var T: float = lf.first_breed
	var seen := maxf(float(lf.lived) - T, 1.0)
	var L := seen
	if String(lf.end).begins_with("lives on"):    # (longer than what was run: its last stage's lifespan)
		var span := EvoRegistry.life_of(EvoCosts.gene(g, "age_speed"), rules)
		L = maxf(span - T, seen)
	return {"T": T, "B": float(lf.offspring) / seen, "L": L, "end": lf.end}


## Seeds a newborn makes in its life, killed at rate D (above 1: it can grow).
static func lifetime_seeds(B: float, T: float, L: float, D: float) -> float:
	if D <= 1e-9:
		return B * L
	return B * exp(-D * T) * (1.0 - exp(-D * L)) / D


## r: the rate at which lifetime_seeds, discounted, is 1 (negative: fewer than one seed a life).
static func growth(B: float, T: float, L: float) -> float:
	if B <= 0.0 or B * L <= 1.0:
		return 0.0 if B <= 0.0 else log(B * L) / maxf(T, 1e-3)
	var lo := 0.0
	var hi := 1.0
	while lifetime_seeds(B, T, L, hi) > 1.0:
		hi *= 2.0
	for k in 50:
		var m := (lo + hi) * 0.5
		if lifetime_seeds(B, T, L, m) > 1.0:
			lo = m
		else:
			hi = m
	return (lo + hi) * 0.5


## Adults per m² it settles at under disturbance D.
static func settles(r: float, K: float, D: float) -> float:
	return K * maxf(1.0 - D / r, 0.0) if r > 0.0 else 0.0


## N at time t from n0 (the logistic's own solution, with r - D and what it settles at).
static func at(t: float, n0: float, r: float, K: float, D: float) -> float:
	var rd := r - D
	if r <= 0.0 or K <= 0.0:
		return 0.0
	if absf(rd) < 1e-9:
		return n0 / (1.0 + n0 * r * t / K)
	var e := exp(-rd * t)
	return n0 * rd / (r * n0 / K * (1.0 - e) + rd * e)

class_name EvoMix
extends RefCounted
## Several plant designs together, as equations (the Designer's Population tab): EvoEquation
## for each, its r and K changed by the others. For species i:
##     dN/dt = N (r_i (1 - N / K_i) - D)
## where among the others
##   K_i = its K alone x the ground whose light feeds its adults (under the taller crowns)
##         x the room the others' solid tops leave them
##   r_i = its growth with only a part w of its seeds taking: those that land in light they
##         sprout in, in free room, and win the spot from the others' seedlings (spots that
##         free up / seeds that fall on them).
## A species stays if it grows back when rare among the others, settled (rare_rate > 0).
##
## The others' stands (how many plants of each life stage a full one has) come from their
## genes too: crowns cover EvoEquation.PACK per stage, less for stages that die young.
## Checked against worlds of 2 to 5 species: analysis/equation/README.md. It leaves out the
## time to spread across the ground, who came first, a species' shade on its own seeds, animals.

const FIRST := 0.55                            # first stage: this part of a full cover (measured)
const JAM := 0.547                             # discs dropped at random, never overlapping, fill this much, then no more fit
const EVEN := 0.5                              # crowns above a point: between side by side (1) and random (0) (measured)
const RARE := 1e-4                             # a rare species: this x its K (also always sown: seeds from outside)
const BIN := 0.05                              # darkness bins
const BINS := 120

var rules := {}
var light := 1.0
var soil := 30000.0
var D := 0.0
var sp: Array = []                             # per species: its values alone and its stand
var _lives := {}                               # [species, light in steps] -> EvoEquation-like life (cache)


func setup(designs: Array, p_rules: Dictionary, env := {}) -> void:
	rules = p_rules
	light = float(env.get("light", 1.0))
	soil = float(env.get("soil", rules.soil_per_cell))
	D = float(env.get("D", 0.0))
	sp.clear()
	_lives.clear()
	var lh := float(rules.get("light_layer", 2.0))
	var top := float(rules.get("top_thickness", 0.5))
	for g0: PackedFloat32Array in designs:
		var g := EvoGenome.snap_size(g0, float(rules.get("size_step", 0.25)))
		var s := {"g": g, "classes": [], "ok": true}
		var n := EvoGenome.stage_count(g)
		var last := EvoGenome.stage(g, n - 1)
		if not EvoCosts.is_plant(last) or EvoCosts.gene(last, "photo") <= 0.05:
			s.ok = false
			sp.append(s)
			continue
		var first := -1
		for k in n:
			var gs := EvoGenome.stage(g, k)
			if EvoCosts.gene(gs, "dormant") > 0.5:
				continue                          # (a seed: no crown, no room)
			if first < 0:
				first = k
			var m := EvoCosts.adult_mass(gs, rules)
			var bd := EvoCosts.body_at(gs, m, rules)
			var life := EvoRegistry.life_of(EvoCosts.gene(gs, "age_speed"), rules)
			s.classes.append({"g": gs, "mass": m, "R": bd.z, "A": PI * bd.z * bd.z, "h": bd.w, "low": maxf(bd.w - top, 0.0),
					"layer": EvoLight.layer_of(bd.w, lh), "life": life if life > 0.0 else 1e9, "n": 0.0})
		s.lo = EvoCosts.gene(s.classes[0].g, "light_opt")
		s.spec = EvoCosts.gene(s.classes[0].g, "specialisation")
		s.adult = s.classes[-1]
		s.K = 1.0 / (s.adult.A / EvoEquation.PACK + 1.0 / maxf(EvoEquation.soil_adults(last, s.adult.mass, soil, rules), 1e-9))
		sp.append(s)
	for i in sp.size():                           # the stands (their T: in the light they do best in)
		if sp[i].ok:
			var v := _life(i, clampf(sp[i].lo, 0.02, 1.0) if not EvoCosts.light_ok(light, sp[i].lo, sp[i].spec, rules) else light)
			sp[i].T = v.T if v.T > 0.0 else 100.0
			for k in sp[i].classes.size():
				var c: Dictionary = sp[i].classes[k]
				c.n = sp[i].K if k == sp[i].classes.size() - 1 else EvoEquation.PACK / c.A * (FIRST if k == 0 else 1.0) \
						* c.life / (c.life + sp[i].T) * sp[i].K * sp[i].adult.A / EvoEquation.PACK


func _life(i: int, l: float) -> Dictionary:
	var key := [i, roundi(l * 20.0)]
	if not _lives.has(key):
		_lives[key] = EvoEquation.one_life(sp[i].g, rules, clampf(maxf(key[1] / 20.0, 0.02), 0.0, 1.0), soil)
	return _lives[key]


## How dark it is above a point, from the others' crowns in layers `from` and up, in bins of
## BIN: big crowns by number (EVEN), small ones (within a cell) spread over their cell.
func _dark(i: int, N: PackedFloat64Array, from: int) -> PackedFloat64Array:
	var kd := float(rules.crown_darkness)
	var big := 0.0
	var out := PackedFloat64Array()
	out.resize(BINS)
	var small := []
	for j in sp.size():
		if j == i or not sp[j].ok:
			continue
		var f: float = N[j] / sp[j].K
		for c in sp[j].classes:
			if c.layer < from:
				continue
			if c.R > 0.5:
				big += c.n * f * c.A
			elif c.n * f > 1e-6:
				small.append([c.n * f, c.A * kd])
	var p := exp(-big)
	var whole := int(big)
	for k in 6:
		var even := (1.0 - (big - whole)) if k == whole else ((big - whole) if k == whole + 1 else 0.0)
		out[mini(roundi(k * kd / BIN), BINS - 1)] += EVEN * even + (1.0 - EVEN) * p
		p *= big / (k + 1)
	for s in small:                               # (how many of them in the cell: Poisson)
		var o2 := PackedFloat64Array()
		o2.resize(BINS)
		var q := exp(-float(s[0]))
		for k in 6:
			if q > 1e-5:
				var step := roundi(k * s[1] / BIN)
				for b in BINS:
					if out[b] > 0.0:
						o2[mini(b + step, BINS - 1)] += out[b] * q
			q *= s[0] / (k + 1)
		out = o2
	return out


## Room the others' solid tops leave a body like c (another's centre no closer than both radii).
func _room(i: int, N: PackedFloat64Array, c: Dictionary) -> float:
	var a := 0.0
	for j in sp.size():
		if j != i and sp[j].ok:
			for o in sp[j].classes:
				if o.low < c.h - 0.01 and c.low < o.h - 0.01:
					a += o.n * N[j] / sp[j].K * PI * (o.R + c.R) * (o.R + c.R)
	return exp(-a)


## Species i among the others at N: {r, K, w}.
func among(i: int, N: PackedFloat64Array) -> Dictionary:
	var s: Dictionary = sp[i]
	if not s.ok:
		return {"r": 0.0, "K": 0.0, "w": 0.0}
	# Its seeds: ground in their light, and of that, what others' seeds want too
	var dk := _dark(i, N, s.classes[0].layer)
	var hit := 0.0
	var lsum := 0.0
	var shared := PackedFloat64Array()
	shared.resize(sp.size())
	for b in BINS:
		if dk[b] <= 1e-9:
			continue
		var l := light * exp(-b * BIN)
		if EvoCosts.light_ok(l, s.lo, s.spec, rules):
			hit += dk[b]
			lsum += dk[b] * l
			for j in sp.size():
				if j != i and sp[j].ok and EvoCosts.light_ok(l, sp[j].lo, sp[j].spec, rules):
					shared[j] += dk[b]
	if hit <= 1e-6:
		return {"r": -0.05, "K": s.K * 1e-3, "w": 0.0}
	var full := 0.0                               # how full of the others that ground is
	var frees := 0.0                              # spots freed per s
	var rain := 0.0                               # the others' seeds on it per s
	for j in sp.size():
		if shared[j] > 0.0:
			var f: float = N[j] / sp[j].K * shared[j] / hit
			var c: Dictionary = sp[j].classes[0]
			full += c.n * f / hit * c.A / JAM   # (its seedlings, gathered on that ground: few if they die young)
			frees += c.n * f * (1.0 / c.life + D)
			rain += maxf(float(_life(j, clampf(sp[j].lo, 0.02, 1.0)).B), 0.0) * N[j]
	full = minf(full, 1.0)
	var spot := minf(frees / rain, 1.0) if rain > 1e-12 else 1.0
	var w := hit * _room(i, N, s.classes[0]) * ((1.0 - full) + full * spot)
	# Its adults: ground whose light feeds them
	var feeds := 0.0
	var da := _dark(i, N, s.adult.layer + 1)
	for b in BINS:
		if da[b] > 1e-9 and _feeds(i, light * exp(-b * BIN)):
			feeds += da[b]
	var v := _life(i, lsum / hit)
	return {"r": EvoEquation.growth(float(v.B) * w, v.T, v.L) if v.B > 0.0 else -0.05,
			"K": maxf(s.K * feeds * _room(i, N, s.adult), s.K * 1e-3), "w": w}


var _fed := {}
func _feeds(i: int, l: float) -> bool:
	var key := [i, roundi(l * 200.0)]
	if not _fed.has(key):
		_fed[key] = EvoCosts.energy_at(sp[i].adult.g, sp[i].adult.mass, rules, {"light": l * float(rules.light)}).net > 0.0
	return _fed[key]


## dN/dt / N for species i.
func rate(i: int, N: PackedFloat64Array) -> float:
	var a := among(i, N)
	return (a.r * (1.0 - N[i] / a.K) if a.r > 0.0 else a.r) - D


## From N0 over secs: {t, N (per sample, per species)}. Each step solves each species' logistic
## exactly with the others held still (so a long step can't overshoot K); a step is short
## while numbers move fast.
func run(N0: PackedFloat64Array, secs: float, keep := -1) -> Dictionary:
	var N := N0.duplicate()
	var ts := PackedFloat32Array([0.0])
	var ns := [N.duplicate()]
	var t := 0.0
	while t < secs and ts.size() < 600:
		var am := []
		var top := 1.0 / 60.0
		for i in sp.size():
			if not sp[i].ok or i == keep:
				am.append(null)
				continue
			var a := among(i, N)
			am.append(a)
			var x: float = (a.r * (1.0 - N[i] / a.K) if a.r > 0.0 else a.r) - D
			if x > 0.0 or N[i] > sp[i].K * RARE * 1.001:
				top = maxf(top, absf(x) / 0.3)
		var dt := minf(1.0 / top, secs - t)
		for i in sp.size():
			if am[i] != null:
				var a: Dictionary = am[i]
				var n1: float = EvoEquation.at(dt, N[i], a.r, a.K, D) if a.r > 0.0 else N[i] * exp((a.r - D) * dt)
				N[i] = maxf(n1, sp[i].K * RARE)
		t += dt
		ts.append(t)
		ns.append(N.duplicate())
	return {"t": ts, "N": ns}


func start(rare := true) -> PackedFloat64Array:
	var N := PackedFloat64Array()
	for s in sp:
		N.append(s.K * (RARE if rare else 0.5) if s.ok else 0.0)
	return N


## All together from few: {t, N, end (adults per m² each), rare_rate (each, rare among the
## others settled), stays (each)}.
func settle(secs := 4000.0) -> Dictionary:
	var out := run(start(), secs)
	out["end"] = out.N[-1]
	out["rare_rate"] = []
	out["stays"] = []
	for i in sp.size():
		if not sp[i].ok:
			out.rare_rate.append(0.0)
			out.stays.append(false)
			continue
		var N := start()
		var o := run(N, secs, i)                  # (the others without it)
		var x := rate(i, o.N[-1])
		out.rare_rate.append(x)
		out.stays.append(x > 0.0)
	return out

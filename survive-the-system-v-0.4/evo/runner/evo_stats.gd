class_name EvoStats
extends RefCounted
## What one world records over time, for the graphs: every `every` steps, one sample of
##   alive, corpses, biomass alive, soil elements, mean (and spread) of every gene,
##   and when strategies are sown (EvoWorld.strategies): the plants and biomass of each.
## Past max_samples, every other sample is dropped (the history gets coarser, never longer).

var every := 30
var max_samples := 600
var gene_sample := 3000                        # agents looked at for the gene means

var t := PackedFloat32Array()                  # time of each sample
var alive := PackedFloat32Array()
var corpses := PackedFloat32Array()
var biomass := PackedFloat32Array()
var movers := PackedFloat32Array()             # alive agents that move (tier 1)
var gene_mean: Array[PackedFloat32Array] = []  # per gene
var gene_sd: Array[PackedFloat32Array] = []
var gene_bmean: Array[PackedFloat32Array] = [] # per gene: its mean weighted by biomass
var soil: Array[PackedFloat32Array] = []       # per element
var modes: Array[PackedFloat32Array] = []      # per action: movers doing it
var eaters := PackedFloat32Array()             # alive agents that can bite (bite > 0.05)
## Per strategy (its lineage): plants alive and their biomass, one value per sample (0
## before it was sown). Only the strategies of the world's last sowing are kept.
var strat_n := {}                              # lineage -> PackedFloat32Array
var strat_mass := {}
var strat_light := {}
## Genetic groups over time (record_genotypes, every GENO_EVERY samples): plants sorted by
## their genes (the sown genes, EvoStrategies.RANDOM_GENES, each scaled to its sowing range,
## log for sizes), whatever their lineage: a species placed by hand that differs is its own.
## A plant joins the nearest group if no gene is more than GENO_R apart; a new group starts
## when at least GENO_MIN of the sample is far from every group (noise alone doesn't).
## Each group's centre follows its plants (drift).
const GENO_EVERY := 4                          # in samples
const GENO_SAMPLE := 500
const GENO_R := 0.2                            # most a gene may differ (share of its sowing range)
const GENO_MIN := 0.02                         # a new group: at least this share of the sample
const GENO_MAX := 40
var gt := PackedFloat32Array()                 # time of each genetic sample
var _geno_next := 0                            # the next group's number (merged ones are not reused)
var geno_stage := -1                           # the life stage they are of (geno_use)
var _geno_by := {}                             # other stages' groups: stage -> [geno, gt, _geno_next]
var geno: Array = []                           # per group: {"c": centre, "n": plants, "m": biomass, "id": k}                          # lineage -> its share of the light the strategies' plants intercept


## Clades over time (record_clades, with the genetic groups' samples): agents alive per
## clade (EvoWorld clades: descent). Shown (tree, colours): a clade that once had at least
## CLADE_SHOW of the living; the others count as their nearest shown ancestor.
const CLADE_SHOW := 0.02
var clade_t := PackedFloat32Array()            # time of each clade sample
var clade_total := PackedFloat32Array()        # agents alive then
var clade_hist := {}                           # clade -> [first sample, PackedFloat32Array of counts while it lived]
var clade_peak := {}                           # clade -> its largest share of the living


func _init() -> void:
	for k in EvoRegistry.gene_count():
		gene_mean.append(PackedFloat32Array())
		gene_sd.append(PackedFloat32Array())
		gene_bmean.append(PackedFloat32Array())
	for e in EvoRegistry.ELEMENTS:
		soil.append(PackedFloat32Array())
	for a in EvoBrainDefs.ACTIONS:
		modes.append(PackedFloat32Array())


func maybe_sample(w: EvoWorld) -> void:
	if w.tick % every != 0:
		return
	var p: EvoPopulation = w.pop
	var G := p.genes
	var n := 0
	var dead := 0
	var mass := 0.0
	var mov := 0
	var sum := PackedFloat64Array()
	var sum2 := PackedFloat64Array()
	var wsum := PackedFloat64Array()
	var wtot := 0.0
	sum.resize(G)
	sum2.resize(G)
	wsum.resize(G)
	var mode_n := PackedInt32Array()
	mode_n.resize(EvoBrainDefs.ACTIONS.size())
	var eat := 0
	var bite_i := EvoRegistry.index_of("bite")
	var state := p.state
	var tier := p.tier
	var biomass := p.biomass
	var mode := p.mode
	var gen := p.genome
	var life := p.life                            # (gene means: every one's last life stage, so ages don't show as change)
	var nst := p.nstages
	# Gene means: from at most ~gene_sample agents (every k-th slot), the rest: everyone
	var stride := maxi(p.count / gene_sample, 1)
	var gn := 0
	for i in p.count:
		var st := state[i]
		if st == EvoPopulation.CORPSE:
			dead += 1
			continue
		if st != EvoPopulation.ALIVE:
			continue
		n += 1
		mass += biomass[i]
		var o := i * G
		if tier[i] == 1:
			mov += 1
			mode_n[mode[i]] += 1
		if gen[o + bite_i] > 0.05:
			eat += 1
		if i % stride == 0:
			gn += 1
			var bm := biomass[i]
			wtot += bm
			var lo := (i * EvoRegistry.MAX_STAGES + maxi(nst[i], 1) - 1) * G
			for k in G:
				var v := life[lo + k]
				sum[k] += v
				sum2[k] += v * v
				wsum[k] += bm * v
	record(w, n, dead, mass, mov, eat, mode_n, sum, sum2, gn, w.soil.totals(), wsum, wtot)


## Adds one sample (from maybe_sample, or from the GPU engine): counts, sums of every gene
## (and of its square) over gn sampled agents, soil totals; wsum: sums of biomass × gene
## over the same agents, wtot their biomass.
func record(w: EvoWorld, n: int, dead: int, mass: float, mov: int, eat: int,
		mode_n: PackedInt32Array, sum: PackedFloat64Array, sum2: PackedFloat64Array, gn: int,
		soil_totals: PackedFloat32Array, wsum := PackedFloat64Array(), wtot := 0.0) -> void:
	t.append(w.time)
	alive.append(n)
	corpses.append(dead)
	biomass.append(mass)
	movers.append(mov)
	eaters.append(eat)
	for a in mode_n.size():
		modes[a].append(mode_n[a])
	for k in sum.size():
		var m := sum[k] / maxi(gn, 1)
		gene_mean[k].append(m)
		gene_sd[k].append(sqrt(maxf(sum2[k] / maxi(gn, 1) - m * m, 0.0)))
		gene_bmean[k].append(wsum[k] / wtot if wtot > 0.0 and k < wsum.size() else m)
	for e in EvoRegistry.ELEMENTS:
		soil[e].append(soil_totals[e])
	_record_strategies(w)
	if t.size() > max_samples:
		_halve()


## The plants and biomass of each strategy now (nothing to do when none is sown).
func _record_strategies(w: EvoWorld) -> void:
	if w.strategies.is_empty():
		if not strat_n.is_empty():
			strat_n.clear()
			strat_mass.clear()
			strat_light.clear()
		return
	for ln in strat_n.keys():                     # (a new sowing: the old ones go)
		if not w.strategies.has(ln):
			strat_n.erase(ln)
			strat_mass.erase(ln)
			strat_light.erase(ln)
	var sm := w.lineage_summary(PackedInt32Array())
	var ls := w.lineage_stats()
	var light_all := 0.0
	for ln in ls:
		light_all += ls[ln][3]
	var n := t.size()                             # (this sample is already in t)
	for ln in w.strategies:
		var a: PackedFloat32Array = strat_n.get(ln, PackedFloat32Array())
		var b: PackedFloat32Array = strat_mass.get(ln, PackedFloat32Array())
		var c: PackedFloat32Array = strat_light.get(ln, PackedFloat32Array())
		if a.size() < n - 1:                      # sown since the last sample: 0 before
			a.resize(n - 1)
			b.resize(n - 1)
		c.resize(a.size())
		var r: PackedFloat64Array = sm.get(ln, PackedFloat64Array([0.0, 0.0]))
		a.append(r[0])
		b.append(r[1])
		var lr: PackedFloat64Array = ls.get(ln, PackedFloat64Array([0.0, 0.0, 0.0, 0.0]))
		c.append(lr[3] / light_all if light_all > 0.0 else 0.0)
		strat_n[ln] = a
		strat_mass[ln] = b
		strat_light[ln] = c


## A genetic sample now (EvoWorld.step calls it, both engines).
func record_clades(w: EvoWorld) -> void:
	var cn := w.clade_counts()
	var tot := 0
	for v in cn:
		tot += v
	var k := clade_t.size()
	clade_t.append(w.time)
	clade_total.append(tot)
	for c in cn.size():
		if cn[c] <= 0:
			continue
		var h: Array = clade_hist.get(c, [])
		if h.is_empty():
			h = [k, PackedFloat32Array()]
		var a: PackedFloat32Array = h[1]
		while int(h[0]) + a.size() < k:
			a.append(0.0)
		a.append(cn[c])
		h[1] = a
		clade_hist[c] = h
		var sh := float(cn[c]) / maxf(tot, 1.0)
		if sh > float(clade_peak.get(c, 0.0)):
			clade_peak[c] = sh
	if w.clade_parent.size() > EvoWorld.CLADE_MAX * 3 / 4:
		_clades_prune(w, cn)


func clade_shown(c: int) -> bool:
	return float(clade_peak.get(c, 0.0)) >= CLADE_SHOW


## The clade c is shown as: itself if shown, else its nearest shown ancestor (-1: none).
func clade_display(w: EvoWorld, c: int) -> int:
	while c >= 0 and c < w.clade_parent.size() and not clade_shown(c):
		c = w.clade_parent[c]
	return c if c < w.clade_parent.size() else -1


## Agents of clade c alive at clade sample k.
func clade_n(c: int, k: int) -> float:
	var h: Array = clade_hist.get(c, [])
	if h.is_empty():
		return 0.0
	var a: PackedFloat32Array = h[1]
	var j := k - int(h[0])
	return a[j] if j >= 0 and j < a.size() else 0.0


## The table nearly full: the clades kept are the living, the shown, and their ancestors;
## the rest (gone, never big) forgotten and the kept renumbered.
func _clades_prune(w: EvoWorld, cn: PackedInt32Array) -> void:
	var keep := PackedByteArray()
	keep.resize(w.clade_parent.size())
	for c in keep.size():
		if (c < cn.size() and cn[c] > 0) or clade_shown(c):
			var x := c
			while x >= 0 and keep[x] == 0:
				keep[x] = 1
				x = w.clade_parent[x]
	var map := w.clades_keep(keep)
	var h2 := {}
	for c in clade_hist:
		if c < map.size() and map[c] >= 0:
			h2[map[c]] = clade_hist[c]
	clade_hist = h2
	var p2 := {}
	for c in clade_peak:
		if c < map.size() and map[c] >= 0:
			p2[map[c]] = clade_peak[c]
	clade_peak = p2


func record_genotypes(w: EvoWorld) -> void:
	record_clades(w)
	record_groups(w)


## The genetic groups are those of one life stage (EvoWorld.ana_stage): another one chosen, its
## own groups (kept apart: those of a stage chosen before come back, with a gap in their past).
func geno_use(stage: int) -> void:
	if stage == geno_stage:
		return
	_geno_by[geno_stage] = [geno, gt, _geno_next]
	var g: Array = _geno_by.get(stage, [[], PackedFloat32Array(), 0])
	_geno_by.erase(stage)
	geno = g[0]
	gt = g[1]
	_geno_next = g[2]
	geno_stage = stage


## The stage chosen just now: a first sample at once (not two at the same time).
func groups_now(w: EvoWorld) -> void:
	geno_use(EvoWorld.ana_stage)
	if t.size() > 0 and (gt.is_empty() or gt[gt.size() - 1] < w.time):
		record_groups(w)


func record_groups(w: EvoWorld) -> void:
	geno_use(EvoWorld.ana_stage)
	var D := EvoWorld.DLS
	var NG := mini(EvoWorld.DLOG_NG, EvoStrategies.TRAITS.size())
	var rec := w.sample_living(GENO_SAMPLE)
	var m := rec.size() / D
	var k0 := gt.size()
	gt.append(w.time)
	for gp in geno:                               # (0 unless it has plants now)
		var a: PackedFloat32Array = gp["n"]
		a.append(0.0)
		gp["n"] = a
		var b: PackedFloat32Array = gp["m"]
		b.append(0.0)
		gp["m"] = b
	if m == 0:
		_geno_trim()
		return
	var x := PackedFloat32Array()                 # m x NG, scaled
	x.resize(m * NG)
	for g in NG:
		var r: Array = EvoStrategies.TRAITS[g]
		var lg: bool = r[3] == "log"
		var lo := float(r[1])
		var hi := float(r[2])
		var span := maxf(log(maxf(hi, 1e-4)) - log(maxf(lo, 1e-4)) if lg else hi - lo, 1e-6)
		for i in m:
			var v := rec[i * D + g]
			x[i * NG + g] = (log(maxf(v, 1e-4)) if lg else v) / span
	# each plant: its nearest group, if close enough
	var lab := PackedInt32Array()
	lab.resize(m)
	var far := []
	for i in m:
		var best := -1
		var bd := INF
		for q in geno.size():
			var d := _geno_dist(x, i, NG, geno[q]["c"])
			if d < bd:
				bd = d
				best = q
		lab[i] = best if bd <= GENO_R else -1
		if lab[i] < 0:
			far.append(i)
	# the far ones: new groups where enough of them are alike (leader: the first one each)
	while not far.is_empty() and geno.size() < GENO_MAX:
		var lead: int = far[0]
		var c := x.slice(lead * NG, lead * NG + NG)
		var members := []
		var rest := []
		for i in far:
			if _geno_dist(x, i, NG, c) <= GENO_R:
				members.append(i)
			else:
				rest.append(i)
		far = rest
		if members.size() >= maxi(3, int(GENO_MIN * m)):
			var id := _geno_next
			_geno_next += 1
			var nn := PackedFloat32Array()
			nn.resize(k0 + 1)
			geno.append({"c": c, "n": nn, "m": nn.duplicate(), "id": id})
			for i in members:
				lab[i] = geno.size() - 1          # (its place in the list; its number: "id")
		else:
			for i in members:                     # too few: the nearest group, if any
				lab[i] = -2
	# counts (scaled to all plants alive), biomass, and the centres follow their plants
	var plants := maxf((alive[alive.size() - 1] - movers[movers.size() - 1]) if alive.size() > 0 else float(m), float(m))
	var mass_all := biomass[biomass.size() - 1] if biomass.size() > 0 else 0.0
	var msum := 0.0
	for i in m:
		msum += rec[i * D + EvoWorld.DLOG_NG + 3]
	var sums := {}
	for i in m:
		var q := lab[i]
		if q == -2 or q == -1:
			if geno.is_empty():
				continue
			var bd := INF
			for j in geno.size():
				var d := _geno_dist(x, i, NG, geno[j]["c"])
				if d < bd:
					bd = d
					q = j
			lab[i] = q
			continue                              # (counted, but doesn't move the centre)
		var sq: PackedFloat32Array = sums.get(q, PackedFloat32Array())
		if sq.is_empty():
			sq.resize(NG + 1)
		for g in NG:
			sq[g] += x[i * NG + g]
		sq[NG] += 1.0
		sums[q] = sq
	for i in m:
		var q := lab[i]
		if q < 0:
			continue
		var gp: Dictionary = geno[q]
		var a: PackedFloat32Array = gp["n"]
		a[k0] += plants / m
		gp["n"] = a
		var b: PackedFloat32Array = gp["m"]
		b[k0] += mass_all * rec[i * D + EvoWorld.DLOG_NG + 3] / maxf(msum, 1e-9)
		gp["m"] = b
	for q in sums:
		var c: PackedFloat32Array = geno[q]["c"]
		var sm: PackedFloat32Array = sums[q]
		for g in NG:
			c[g] = lerpf(c[g], sm[g] / sm[NG], 0.3)
		geno[q]["c"] = c
	_geno_merge()
	_geno_trim()


## Groups whose centres came within GENO_R of each other (a plant of one would join the
## other): one group, the older one (its number), the other's history added into it.
func _geno_merge() -> void:
	var NG := mini(EvoWorld.DLOG_NG, EvoStrategies.TRAITS.size())
	var again := true
	while again:
		again = false
		for a in geno.size():
			for b in range(a + 1, geno.size()):
				var ca: PackedFloat32Array = geno[a]["c"]
				var cb: PackedFloat32Array = geno[b]["c"]
				var d := 0.0
				for g in NG:
					d = maxf(d, absf(ca[g] - cb[g]))
				if d > GENO_R:
					continue
				var keep: int = a if geno[a]["id"] < geno[b]["id"] else b
				var gone: int = b if keep == a else a
				var na: PackedFloat32Array = geno[keep]["n"]
				var nb: PackedFloat32Array = geno[gone]["n"]
				var wa: float = na[na.size() - 1] if na.size() > 0 else 0.0
				var wb: float = nb[nb.size() - 1] if nb.size() > 0 else 0.0
				var ck: PackedFloat32Array = geno[keep]["c"]
				var cg: PackedFloat32Array = geno[gone]["c"]
				for g in NG:                      # (the centre: weighted by their plants now)
					ck[g] = (ck[g] * wa + cg[g] * wb) / (wa + wb) if wa + wb > 0.0 else ck[g]
				geno[keep]["c"] = ck
				for key in ["n", "m"]:
					var x: PackedFloat32Array = geno[keep][key]
					var y: PackedFloat32Array = geno[gone][key]
					for j in mini(x.size(), y.size()):
						x[j] += y[j]
					geno[keep][key] = x
				geno.remove_at(gone)
				again = true
				break
			if again:
				break


static func _geno_dist(x: PackedFloat32Array, i: int, NG: int, c: PackedFloat32Array) -> float:
	var d := 0.0
	for g in NG:
		d = maxf(d, absf(x[i * NG + g] - c[g]))
	return d


func _geno_trim() -> void:
	if gt.size() <= max_samples:
		return
	gt = _every_other(gt)
	for gp in geno:
		gp["n"] = _every_other(gp["n"])
		gp["m"] = _every_other(gp["m"])


## A genetic group's name: its genes furthest from the other groups' mean (values as genes).
func geno_name(q: int, parts := 2) -> String:
	var NG := mini(EvoWorld.DLOG_NG, EvoStrategies.TRAITS.size())
	var mean := PackedFloat32Array()
	mean.resize(NG)
	for gp in geno:
		for g in NG:
			mean[g] += gp["c"][g] / geno.size()
	var by := []
	for g in NG:
		by.append([absf(geno[q]["c"][g] - mean[g]), g])
	by.sort_custom(func(a, b): return a[0] > b[0])
	var out := PackedStringArray()
	for k in mini(parts, NG):
		var g: int = by[k][1]
		var r: Array = EvoStrategies.TRAITS[g]
		var lg: bool = r[3] == "log"
		var span := maxf(log(maxf(float(r[2]), 1e-4)) - log(maxf(float(r[1]), 1e-4)) if lg else float(r[2]) - float(r[1]), 1e-6)
		var v: float = geno[q]["c"][g] * span
		out.append("%s %s" % [EvoStrategies._short(r[0]), str(snappedf(exp(v) if lg else v, 0.01))])
	return "#%d %s" % [int(geno[q]["id"]) + 1, " ".join(out)]


## Keeps every other sample (the oldest history gets coarser).
func _halve() -> void:
	t = _every_other(t)
	alive = _every_other(alive)
	corpses = _every_other(corpses)
	biomass = _every_other(biomass)
	movers = _every_other(movers)
	eaters = _every_other(eaters)
	for a in modes.size():
		modes[a] = _every_other(modes[a])
	for k in gene_mean.size():
		gene_mean[k] = _every_other(gene_mean[k])
		gene_sd[k] = _every_other(gene_sd[k])
		gene_bmean[k] = _every_other(gene_bmean[k])
	for e in soil.size():
		soil[e] = _every_other(soil[e])
	for ln in strat_n:
		strat_n[ln] = _every_other(strat_n[ln])
		strat_mass[ln] = _every_other(strat_mass[ln])
		strat_light[ln] = _every_other(strat_light[ln])
	every *= 2


static func _every_other(a: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for k in range(0, a.size(), 2):
		out.append(a[k])
	return out

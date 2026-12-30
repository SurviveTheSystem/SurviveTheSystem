class_name EvoGenome
## Genome helpers. A genome is a list of 1..EvoRegistry.MAX_STAGES life stages, one after
## the other in a PackedFloat32Array: each stage is EvoRegistry.gene_count() floats (G), one
## per gene, in registry order. Stage 0 comes first, so a 1-stage genome is G floats and
## g[k] (k < G) is always the first stage's gene k. Designs are genomes too.
## An agent's current stage's genes are in EvoPopulation.genome (what the systems read);
## its whole list is in EvoPopulation.life.


const Body := preload("res://evo/core/evo_body.gd")

## How many life stages genome g has.
static func stage_count(g: PackedFloat32Array) -> int:
	return maxi(g.size() / EvoRegistry.gene_count(), 1)


## Stage s's genes (G floats). Past its last stage: its last.
static func stage(g: PackedFloat32Array, s: int) -> PackedFloat32Array:
	var G := EvoRegistry.gene_count()
	s = clampi(s, 0, stage_count(g) - 1)
	return g.slice(s * G, (s + 1) * G)


## g with a copy of stage s inserted after it (at most MAX_STAGES: else g).
static func add_stage(g: PackedFloat32Array, s: int) -> PackedFloat32Array:
	var n := stage_count(g)
	if n >= EvoRegistry.MAX_STAGES:
		return g
	var G := EvoRegistry.gene_count()
	s = clampi(s, 0, n - 1)
	var out := g.slice(0, (s + 1) * G)
	out.append_array(g.slice(s * G, (s + 1) * G))
	out.append_array(g.slice((s + 1) * G))
	return out


## g without stage s (a 1-stage genome: unchanged).
static func remove_stage(g: PackedFloat32Array, s: int) -> PackedFloat32Array:
	var n := stage_count(g)
	if n <= 1:
		return g
	var G := EvoRegistry.gene_count()
	s = clampi(s, 0, n - 1)
	var out := g.slice(0, s * G)
	out.append_array(g.slice((s + 1) * G))
	return out


## g with stage s replaced by st (G floats).
static func set_stage(g: PackedFloat32Array, s: int, st: PackedFloat32Array) -> PackedFloat32Array:
	var G := EvoRegistry.gene_count()
	var out := g.duplicate()
	for k in G:
		out[s * G + k] = st[k]
	return share_whole(out, s)


## The genes that hold for the whole plant ("whole": aging speed) set in every stage to their
## value in stage s.
static func share_whole(g: PackedFloat32Array, s: int) -> PackedFloat32Array:
	var G := EvoRegistry.gene_count()
	for k in EvoRegistry.GENES.size():
		if EvoRegistry.GENES[k].get("whole", false):
			for t in stage_count(g):
				g[t * G + k] = g[s * G + k]
	return g


## Genome g as saved in a design file: {gene id: value} for a 1-stage genome (the old
## format), else {"life_stages": [{gene id: value}, ...]}.
static func to_dict(g: PackedFloat32Array) -> Dictionary:
	var list := []
	for s in stage_count(g):
		var st := stage(g, s)
		var d := {}
		for k in EvoRegistry.GENES.size():
			d[EvoRegistry.GENES[k]["id"]] = st[k]
		list.append(d)
	return list[0] if list.size() == 1 else {"life_stages": list}

## A design's genome from the registry defaults (+ overrides: {"photo": 0.0, ...}).
## {"life_stages": [overrides, ...]}: one stage per entry (to_dict).
static func make(overrides := {}) -> PackedFloat32Array:
	if overrides.has("life_stages") and overrides["life_stages"] is Array and not overrides["life_stages"].is_empty():
		var all := PackedFloat32Array()
		var list: Array = overrides["life_stages"]
		for s in mini(list.size(), EvoRegistry.MAX_STAGES):
			all.append_array(make(list[s] if list[s] is Dictionary else {}))
		return share_whole(all, stage_count(all) - 1)   # (one aging speed: the last stage's)
	if not overrides.has("age_speed") and (overrides.has("aging") or overrides.has("lifespan")):
		# designs from before the aging speed: the nearest lifespan. The oldest: aging on / off +
		# lifespan (s); then: aging, lifespan = 1 / (aging x 0.05), 0 immortal
		overrides = overrides.duplicate()
		var old := float(overrides.get("aging", 1.0))
		var life := INF
		if overrides.has("lifespan"):
			life = float(overrides["lifespan"]) if old > 0.5 else INF
		elif old > 0.0:
			life = 1.0 / (old * 0.05)
		overrides["age_speed"] = EvoRegistry.age_speed_for(life)
	var g := PackedFloat32Array()
	g.resize(EvoRegistry.gene_count())
	for k in EvoRegistry.GENES.size():
		var d: Dictionary = EvoRegistry.GENES[k]
		g[k] = clampf(overrides.get(d["id"], d["default"]), d["min"], d["max"])
		if d.has("step"):
			g[k] = snappedf(g[k], d["step"])
	if not overrides.has("width"):                # (designs from before the width gene: as wide as high)
		var wd: Dictionary = EvoRegistry.GENES[EvoRegistry.index_of("width")]
		g[EvoRegistry.index_of("width")] = clampf(g[EvoRegistry.index_of("max_size")], wd["min"], wd["max"])
	return g


## A child's genome. Each gene moves with chance `rate` (the mutation gene of the parent's life
## stage that makes the seed, x the world's mutation_scale), once per child however many stages
## it has: with chance `linked` (rule linked_mutation) the same change in every stage (the same
## shift; the same factor for "log" genes: a tree 10 % bigger at every stage), else in one
## stage picked at random. Then, with chance stage_mut (rule stage_mutation x mutation_scale),
## it gains a stage (a copy of a random one, after it) or loses one (half and half; never
## above MAX_STAGES nor below 1). The same on the GPU (k_repro).
## rng: the world's own random generator (each world is reproducible from its seed).
## locked: per gene, 1 = never mutates in this world (EvoWorld.locked; empty: none).
## A "whole" gene (aging speed) always changes in every stage.
## Widths and heights ("steps" genes) move by whole steps of size_step m (rule size_step; 0:
## by a factor, as other "log" genes), and a linked change moves every stage but the first:
## what a child is born as (a seed's size, its cost) only changes by its own mutations.
static func mutate(g: PackedFloat32Array, rng: RandomNumberGenerator, rate: float,
		linked := 0.5, locked := PackedByteArray(), stage_mut := 0.0,
		size_step := 0.0) -> PackedFloat32Array:
	var n := stage_count(g)
	var G := EvoRegistry.gene_count()
	var out := g.duplicate()
	if rate > 0.0:
		for k in G:
			var d: Dictionary = EvoRegistry.GENES[k]
			if not d.get("mutable", true) or rng.randf() > rate:
				continue
			if k < locked.size() and locked[k] != 0:
				continue
			var z := rng.randfn(0.0, d["mut"])
			var s0 := 0
			var s1 := n
			if n > 1 and not d.get("whole", false) and rng.randf() >= linked:   # one stage only
				s0 = rng.randi_range(0, n - 1)
				s1 = s0 + 1
			elif n > 1 and d.get("steps", false):   # linked: the first stage keeps its size
				s0 = 1
			for s in range(s0, s1):
				if size_step > 0.0 and d.get("steps", false):
					out[s * G + k] = _moved_size(d, out[s * G + k], z, size_step)
				else:
					out[s * G + k] = _moved(d, out[s * G + k], z, rng)
	if stage_mut > 0.0 and rng.randf() < stage_mut:
		if rng.randf() < 0.5:
			out = add_stage(out, rng.randi_range(0, n - 1))
		else:
			out = remove_stage(out, rng.randi_range(0, n - 1))
	return out


## Gene d's value v moved by z (a share of its range; a "log" gene: x exp(z)).
static func _moved(d: Dictionary, v: float, z: float, rng: RandomNumberGenerator) -> float:
	var x := v + z * float(d["max"] - d["min"])
	if d.get("log", false):
		x = v * exp(z)
	x = clampf(x, d["min"], d["max"])
	if d.get("int", false):
		if d.get("log", false):                   # (by a factor: random rounding, 2.2 -> 3 one time in 5,
			x = floorf(x) + (1.0 if rng.randf() < x - floorf(x) else 0.0)   # so small values still move)
			x = clampf(x, d["min"], d["max"])
		else:
			x = roundf(x)
	elif d.has("step"):
		x = snappedf(x, d["step"])
	return x


## A width or height v moved by z (a share of v), in whole steps of `step` m: at least one,
## up or down; never below one step.
static func _moved_size(d: Dictionary, v: float, z: float, step: float) -> float:
	var move := maxf(floorf(absf(z) * v / step + 0.5), 1.0)
	var n := floorf(v / step + 0.5) + (move if z >= 0.0 else -move)
	return minf(maxf(n, 1.0) * step, d["max"])


## Can what this genome makes differ from it? (A stage that makes seeds has a mutation rate.)
static func can_mutate(g: PackedFloat32Array) -> bool:
	var G := EvoRegistry.gene_count()
	for s in stage_count(g):
		if g[s * G + EvoRegistry.index_of("mutation")] > 0.0 and g[s * G + EvoRegistry.index_of("seeds")] >= 0.5 \
				and g[s * G + EvoRegistry.index_of("dormant")] <= 0.5:
			return true
	return false


## Its width and height (genes width, max_size), in every stage, in steps of `step` m, at
## least one step (rule size_step; 0: off). With rng: random rounding (2.3 steps -> 3 one
## time in 3), so small mutations still move a size on average; without: to the nearest step.
static func snap_size(g: PackedFloat32Array, step: float, rng: RandomNumberGenerator = null) -> PackedFloat32Array:
	if step <= 0.0:
		return g
	var out := g
	var G := EvoRegistry.gene_count()
	for i in stage_count(g) * 2:
		var k := i / 2 * G + EvoRegistry.index_of("max_size" if i % 2 == 0 else "width")
		var v := g[k] / step
		var n := (floorf(v) + (1.0 if rng.randf() < v - floorf(v) else 0.0)) if rng != null else roundf(v)
		var w := minf(maxf(n, 1.0) * step, float(EvoRegistry.GENES[k % G]["max"]))
		if w != g[k]:
			if out == g:
				out = g.duplicate()
			out[k] = w
	return out


## What its body is made of (parts of each element, sum 1): EvoBody, from its last life stage. The same in
## every life stage: a child's body is a slice of its mother's.
static func composition(g: PackedFloat32Array) -> PackedFloat32Array:
	return Body.mix_of(tissues(g))


static func tissues(g: PackedFloat32Array) -> PackedFloat32Array:
	return Body.tissues_at(g, (stage_count(g) - 1) * EvoRegistry.gene_count())


## Genetic distance (0 = identical), every gene scaled to its range, over every stage (the
## one with fewer stages: its last stage compared with the other's extra ones). For graphs
## / clusters.
static func distance(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var G := EvoRegistry.gene_count()
	var na := stage_count(a)
	var nb := stage_count(b)
	var n := maxi(na, nb)
	var s := 0.0
	for st in n:
		var oa := mini(st, na - 1) * G
		var ob := mini(st, nb - 1) * G
		for k in G:
			var d: Dictionary = EvoRegistry.GENES[k]
			var span: float = maxf(d["max"] - d["min"], 1e-6)
			var x: float = (a[oa + k] - b[ob + k]) / span
			s += x * x
	return sqrt(s / (G * n))

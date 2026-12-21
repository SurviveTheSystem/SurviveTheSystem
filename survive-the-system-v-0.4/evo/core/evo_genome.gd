class_name EvoGenome
## Genome helpers. A genome is a PackedFloat32Array of EvoRegistry.gene_count() floats,
## one per gene, in registry order. Designs are genomes too (saved as files later).

## A design's genome from the registry defaults (+ overrides: {"photo": 0.0, ...}).
static func make(overrides := {}) -> PackedFloat32Array:
	if overrides.has("lifespan"):                 # (designs from before the aging rate: aging on/off + lifespan s)
		overrides = overrides.duplicate()
		var on := float(overrides.get("aging", 1.0)) > 0.5
		overrides["aging"] = 1.0 / (maxf(float(overrides["lifespan"]), 1.0) * 0.05) if on else 0.0
	var g := PackedFloat32Array()
	g.resize(EvoRegistry.gene_count())
	for k in EvoRegistry.GENES.size():
		var d: Dictionary = EvoRegistry.GENES[k]
		g[k] = clampf(overrides.get(d["id"], d["default"]), d["min"], d["max"])
	if not overrides.has("width"):                # (designs from before the width gene: as wide as high)
		var wd: Dictionary = EvoRegistry.GENES[EvoRegistry.index_of("width")]
		g[EvoRegistry.index_of("width")] = clampf(g[EvoRegistry.index_of("max_size")], wd["min"], wd["max"])
	return g


## A child's genome: every gene may move a little (rate = the parent's own mutation gene).
## rng: the world's own random generator (each world is reproducible from its seed).
## scale: x the rate (the world's mutation_scale rule).
## locked: per gene, 1 = never mutates in this world (EvoWorld.locked; empty: none).
## floor: the floor of the genes that have one (aging: rule immortal_below; < 0: the gene's own).
static func mutate(g: PackedFloat32Array, rng: RandomNumberGenerator, scale := 1.0,
		locked := PackedByteArray(), floor := -1.0) -> PackedFloat32Array:
	var out := g.duplicate()
	var rate: float = g[EvoRegistry.index_of("mutation")] * scale
	if rate <= 0.0:
		return out
	for k in EvoRegistry.GENES.size():
		var d: Dictionary = EvoRegistry.GENES[k]
		if not d.get("mutable", true) or rng.randf() > rate:
			continue
		if k < locked.size() and locked[k] != 0:
			continue
		var span: float = d["max"] - d["min"]
		var v: float = out[k] + rng.randfn(0.0, d["mut"] * span)
		if d.get("log", false):
			var fl: float = d.get("floor", 0.0)
			if fl > 0.0 and floor > 0.0:
				fl = floor
			v = out[k] * exp(rng.randfn(0.0, d["mut"]))
			if fl > 0.0:
				if out[k] <= 0.0:                 # (from 0: always out, at the floor or just above)
					v = fl * exp(absf(rng.randfn(0.0, d["mut"])))
				elif v < fl:
					v = 0.0                       # (below its floor: 0, e.g. aging: immortal)
		v = clampf(v, d["min"], d["max"])
		if d.get("int", false):
			if d.get("log", false):               # (by a factor: random rounding, 2.2 -> 3 one time in 5,
				v = floorf(v) + (1.0 if rng.randf() < v - floorf(v) else 0.0)   # so small values still move)
				v = clampf(v, d["min"], d["max"])
			else:
				v = roundf(v)
		out[k] = v
	return out


## Its width and height (genes width, max_size) in steps of `step` m, at least one step
## (rule size_step; 0: off). With rng: random rounding (2.3 steps -> 3 one time in 3), so
## small mutations still move a size on average; without: to the nearest step.
static func snap_size(g: PackedFloat32Array, step: float, rng: RandomNumberGenerator = null) -> PackedFloat32Array:
	if step <= 0.0:
		return g
	var out := g
	for id in ["max_size", "width"]:
		var k := EvoRegistry.index_of(id)
		var v := g[k] / step
		var n := (floorf(v) + (1.0 if rng.randf() < v - floorf(v) else 0.0)) if rng != null else roundf(v)
		var w := minf(maxf(n, 1.0) * step, float(EvoRegistry.GENES[k]["max"]))
		if w != g[k]:
			if out == g:
				out = g.duplicate()
			out[k] = w
	return out


## Body proportions of the elements (sum = 1), from the composition genes.
static func composition(g: PackedFloat32Array) -> PackedFloat32Array:
	var c := PackedFloat32Array()
	c.resize(EvoRegistry.ELEMENTS)
	var total := 0.0
	for e in EvoRegistry.ELEMENTS:
		c[e] = g[EvoRegistry.index_of("comp_%d" % e)]
		total += c[e]
	for e in EvoRegistry.ELEMENTS:
		c[e] /= maxf(total, 1e-6)
	return c


## Genetic distance (0 = identical), every gene scaled to its range. For graphs / clusters.
static func distance(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var s := 0.0
	for k in EvoRegistry.GENES.size():
		var d: Dictionary = EvoRegistry.GENES[k]
		var span: float = maxf(d["max"] - d["min"], 1e-6)
		var x: float = (a[k] - b[k]) / span
		s += x * x
	return sqrt(s / EvoRegistry.GENES.size())

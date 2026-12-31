class_name EvoWorldSave
extends RefCounted
## A whole world saved (user://worlds/<name>.save), to look at again or to go on from:
## its set-up (EvoWorld.get_config), every agent, the soil and the scent, the time, the
## strategies sown and the genes locked, the history behind the graphs and the Analysis
## (EvoStats), the death record and the per-strategy counts. Binary (store_var): plain
## files, copy or rename them as you like. The canopy and the grids are rebuilt on load.
## A GPU world: read back first; loaded on the GPU again if it was on it.

const DIR := "user://worlds"
const VERSION := 1
const Land := preload("res://evo/core/evo_land.gd")


static func names() -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(DIR)
	if da == null:
		return out
	for f in da.get_files():
		if f.ends_with(".save"):
			out.append(f.get_basename())
	out.sort()
	return out


static func path_of(save_name: String) -> String:
	var s := save_name.strip_edges().validate_filename()
	return "%s/%s.save" % [DIR, s if s != "" else "world"]


static func remove(save_name: String) -> void:
	DirAccess.remove_absolute(path_of(save_name))


## A save from when a body weighed height x width² (now height x width): each keeps its look and all its matter.
## What is too much for its body goes to its stock; what is missing comes from there, and the rest it heals.
static func _by_area(p: EvoPopulation) -> void:
	for i in p.count:
		var wide := maxf(p.gene(i, "width"), 1e-3)
		p.size[i] = sqrt(pow(p.size[i], 3.0) / wide)
		if p.state[i] != EvoPopulation.ALIVE:
			continue
		var more := minf(p.biomass[i] / wide - p.biomass[i], p.stock[i])
		p.biomass[i] += more
		p.stock[i] -= more


## Saves world w. Returns the file's full path ("" if it failed).
static func save(w: EvoWorld, save_name: String) -> String:
	if w.engine != null:
		w.engine.pull_all(w)
	var p := w.pop
	var pd := {"count": p.count, "capacity": p.capacity, "genome": p.genome, "life": p.life, "free": p._free,
			"movers": p.movers}
	for d in EvoPopulation.PER_AGENT:
		pd[d[0]] = p.get(d[0])
	var st := {}
	for prop in w.stats.get_property_list():
		if prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			st[prop.name] = w.stats.get(prop.name)
	var d := {"version": VERSION, "saved": Time.get_datetime_string_from_system(), "name": w.name,
			"config": w.get_config(), "gpu": w.engine != null, "world_seed": w.world_seed,
			"by_area": true, "carbon": EvoPopulation.Body.CARBON, "tick": w.tick, "time": w.time, "rng_seed": w.rng.seed, "rng_state": w.rng.state,
			"locked": w.locked, "strategies": w.strategies, "death_log": w.death_log, "death_n": w.death_n,
			"sow_time": w.sow_time, "lin_base": w.lin_base, "lin_stats": w.lin_stats,
			"deaths": w.deaths, "births": w.births, "pop": pd,
			"clades": [w.clade_parent, w.clade_born, w.clade_line, w.clade_found], "soil": w.soil.amount,
			"litter": w.soil.litter, "wet": w.soil.wet, "mist": w.soil.mist, "under": w.soil.under,
			"scent": w.scent.field, "stats": st,
			"land": w.land.to_dict() if w.land != null else {}}
	if w.link != null and w.link.ready(w):
		d["planet"] = EvoMoment.pack(w.link.view.moment())
		d["behind"] = w.link.behind
		d["given"] = [w.link.got, w.link.back]
		d["sugar"] = {"held": w.link.held, "due": w.link.due, "fixed": w.link.fixed, "made": w.soil.made, "moved": w.soil.moved}
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open(path_of(save_name), FileAccess.WRITE)
	if f == null:
		return ""
	f.store_var(d)
	f.close()
	return ProjectSettings.globalize_path(path_of(save_name))


## A save from when what a body is made of and what it digests were genes (8 of 87: comp_0..3, diet_0..3): they go
## (EvoBody finds it now). What was noted of the dead and of the groups had their columns: noted anew.
const OLD_GENES := 87
const GONE := [5, 6, 7, 8, 15, 16, 17, 18]

static func _old_genes(d: Dictionary) -> void:
	var pd: Dictionary = d["pop"]
	if int(pd["genome"].size()) != int(pd["capacity"]) * OLD_GENES or EvoRegistry.gene_count() != OLD_GENES - GONE.size():
		return
	var stay := PackedInt32Array()
	for k in OLD_GENES:
		if not k in GONE:
			stay.append(k)
	var cut := func(g: PackedFloat32Array) -> PackedFloat32Array:
		var out := PackedFloat32Array()
		out.resize(g.size() / OLD_GENES * stay.size())
		var x := 0
		for o in range(0, g.size() - OLD_GENES + 1, OLD_GENES):
			for k in stay:
				out[x] = g[o + k]
				x += 1
		return out
	pd["genome"] = cut.call(pd["genome"])
	if pd.has("life"):
		pd["life"] = cut.call(pd["life"])
	for ln in d["strategies"]:
		d["strategies"][ln]["genome"] = cut.call(d["strategies"][ln]["genome"])
	d["death_log"] = PackedFloat32Array()
	d["death_n"] = 0
	d["stats"].erase("geno_stage")


## A save from before the aging speed (its rules have aging_speed: lifespan 1 / (aging x it)):
## every genome's aging gene becomes age_speed, the nearest lifespan. (The graphs' past keeps
## the old values.)
static func _update(d: Dictionary) -> void:
	var r: Dictionary = d["config"].get("rules", {})
	if not r.has("aging_speed"):
		return
	var speed := float(r["aging_speed"])
	var G := EvoRegistry.gene_count()
	var k := EvoRegistry.index_of("age_speed")
	var fix := func(g: PackedFloat32Array, whole: bool) -> PackedFloat32Array:
		for x in range(k, g.size(), G):
			var a := g[x] * speed
			g[x] = EvoRegistry.age_speed_for(1.0 / a if a > 0.0 else INF)
		return EvoGenome.share_whole(g, EvoGenome.stage_count(g) - 1) if whole else g
	var pd: Dictionary = d["pop"]
	pd["genome"] = fix.call(pd["genome"], false)
	if pd.has("life") and pd.has("nstages"):
		var life: PackedFloat32Array = fix.call(pd["life"], false)
		var L := G * EvoRegistry.MAX_STAGES
		for i in mini(int(pd["count"]), life.size() / L):   # (one value per plant: its last stage's)
			var v := life[i * L + (maxi(int(pd["nstages"][i]), 1) - 1) * G + k]
			for s in EvoRegistry.MAX_STAGES:
				life[i * L + s * G + k] = v
			pd["genome"][i * G + k] = v
		pd["life"] = life
	for ln in d["strategies"]:
		d["strategies"][ln]["genome"] = fix.call(d["strategies"][ln]["genome"], true)


## A save whose clades kept only the founder's first life stage: the founder is taken as one of
## its living (whole genome: every stage), none living: the first stage, all its life.
static func _old_clades(w: EvoWorld) -> void:
	var n := w.clade_parent.size()
	var old := w.clade_found
	var ng := EvoWorld.CLADE_NG
	var out := PackedFloat32Array()
	out.resize(n * EvoWorld.CLADE_NF)
	if old.size() == n * ng:
		var k := EvoStrategies.TRAITS.size() - 1       # (the number of stages: one)
		for c in n:
			for g in ng:
				out[c * EvoWorld.CLADE_NF + g] = old[c * ng + g] if g != k else EvoWorld.CLADE_SCALE[2 * k + 1]
	var seen := {}
	var L := w.pop.genes * EvoRegistry.MAX_STAGES
	for i in w.pop.count:
		var c := w.pop.clade[i]
		if w.pop.state[i] != EvoPopulation.ALIVE or c < 0 or c >= n or seen.has(c):
			continue
		seen[c] = true
		var x := EvoWorld.clade_genes(w.pop.life, i * L, w.pop.nstages[i])
		for g in EvoWorld.CLADE_NF:
			out[c * EvoWorld.CLADE_NF + g] = x[g]
	w.clade_found = out


## Loads a save into world w (it becomes that world). Returns "" or what went wrong.
static func load_into(w: EvoWorld, save_name: String) -> String:
	var f := FileAccess.open(path_of(save_name), FileAccess.READ)
	if f == null:
		return "can't open " + path_of(save_name)
	var d = f.get_var()
	f.close()
	if not d is Dictionary or int(d.get("version", 0)) != VERSION:
		return "not a world save (or another version)"
	_old_genes(d)
	var pd: Dictionary = d["pop"]
	if int(pd["genome"].size()) != int(pd["capacity"]) * EvoRegistry.gene_count():
		return "saved with another set of genes: can't load it"
	_update(d)
	if w.engine != null:
		w.use_gpu(false)
	w.controlled = -1
	w.immortal = -1
	w.apply_config(d["config"])                   # (rules, timing, cells, limits)
	var sz: Array = d["config"].get("size", [200.0, 200.0])   # (from before the planet: 200 m, it is stretched over them)
	w.reshape(Vector2(float(sz[0]), float(sz[1])), w.scent.cell, w.grid_movers.cell, w.grid_still.cell, -1.0,
			int(d.get("land", {}).get("n", 256)) / 4)
	w.soil.setup(w.size)
	var p := EvoPopulation.new(int(pd["capacity"]))
	p.count = int(pd["count"])
	p.genome = pd["genome"]
	p._free = pd["free"]
	p.movers = pd["movers"]
	for a in EvoPopulation.PER_AGENT:
		if not pd.has(a[0]):
			continue                              # (a value added since: a new agent's)
		var v = p.get(a[0])
		if v is Array:
			v.assign(pd[a[0]])                    # (typed arrays: element by element)
		else:
			p.set(a[0], pd[a[0]])
	if not pd.has("stock") and pd.has("build"):  # (saved when seeds and the next body had a store each)
		for i in p.count:
			p.stock[i] = float(pd["build"][i]) + float(pd["seed_store"][i])
	if pd.has("life") and int(pd["life"].size()) == p.capacity * p.genes * EvoRegistry.MAX_STAGES:
		p.life = pd["life"]
	else:
		p.life_from_genome()                      # (saved before life stages: one stage each)
	for i in p.count:
		p.find_mix(i)
	if not EvoPopulation.Body.uses(2):            # (from when bodies had nitrogen: as much of them is sugar now)
		for o in range(0, p.count * EvoRegistry.ELEMENTS, EvoRegistry.ELEMENTS):
			p.elem[o] += p.elem[o + 2]
			p.elem[o + 2] = 0.0
	if not d.get("by_area", false):
		_by_area(p)
	w.pop = p
	if d.has("litter"):                           # (else from before the planet: it had a soil of its own)
		w.soil.amount = d["soil"]
		w.soil.litter = d["litter"]
		w.soil.wet = d["wet"]
		if d.has("under"):
			w.soil.mist = d["mist"]
			w.soil.under = d["under"]
		if not EvoPopulation.Body.uses(2):
			for o in range(2, w.soil.amount.size(), EvoRegistry.ELEMENTS):
				w.soil.amount[o] = 0.0
				w.soil.litter[o] = 0.0
		if d.has("sugar"):
			w.soil.made = d["sugar"].made
			w.soil.moved = d["sugar"].moved
	if not EvoPopulation.Body.CARBON and d.get("carbon", true):
		_only_water(w, d)
	if d["scent"].size() == w.scent.field.size():
		w.scent.field = d["scent"]
	w.land = null
	if not d.get("land", {}).is_empty():
		var l := Land.new()
		if l.from_dict(d["land"]) == "":
			w.land = l
			if l.planet.is_empty():                   # (a terrain alone: its planet)
				w.land = Land.new()
				w.land.set_planet(1, 0.3, l)
	if w.land == null:
		w.land = Land.new()
		w.land.set_planet(int(d["world_seed"]), 0.3)
	w.kept = d.get("planet", {})
	if w.link != null:
		w.link.behind = float(d.get("behind", 0.0))
		w.link.kept = d.get("sugar", {})
		if not EvoPopulation.Body.uses(2):
			w.link.kept.erase("fixed")
		if not EvoPopulation.Body.CARBON:
			w.link.kept = {}
	w.name = d["name"]
	w.world_seed = int(d["world_seed"])
	w.tick = int(d["tick"])
	w.time = float(d["time"])
	w.rng.seed = int(d["rng_seed"])
	w.rng.state = int(d["rng_state"])
	w.strategies = d["strategies"]
	w.death_log = d["death_log"]
	w.death_n = int(d["death_n"])
	w.sow_time = float(d["sow_time"])
	w.lin_base = int(d["lin_base"])
	w.lin_stats = d["lin_stats"]
	w.deaths = d["deaths"]
	w.births = int(d["births"])
	w.clades_clear()
	if d.has("clades"):
		var cl: Array = d["clades"]
		w.clade_parent = cl[0]
		w.clade_born = cl[1]
		w.clade_line = cl[2]
		w.clade_found = cl[3]
		if w.clade_found.size() != w.clade_parent.size() * EvoWorld.CLADE_NF:
			_old_clades(w)
	var st := EvoStats.new()
	var sd: Dictionary = d["stats"]
	for k in sd:
		var v = st.get(k)
		if v is Array:
			v.assign(sd[k])
		else:
			st.set(k, sd[k])
	if not sd.has("_geno_next"):                  # (saved before groups merged: their next number)
		for gp in st.geno:
			st._geno_next = maxi(st._geno_next, int(gp["id"]) + 1)
	if not sd.has("geno_stage"):                  # (groups of the genes of each plant's age: from now on)
		st.geno.clear()
		st.gt = PackedFloat32Array()
	w.stats = st
	w.rebuild_caches()
	w.set_locked(d["locked"])
	if bool(d.get("gpu", false)):
		var e := w.use_gpu(true)
		if e != "":
			return "loaded on the CPU (GPU not available: %s)" % e
	return ""


## Saved when bodies had carbon (EvoBody.CARBON): it goes to the ground, with the sugar they held, and they are water instead.
static func _only_water(w: EvoWorld, d: Dictionary) -> void:
	var p := w.pop
	var N := EvoRegistry.ELEMENTS
	for i in p.count:
		var v := p.elem[i * N]
		p.elem[i * N] = 0.0
		p.elem[i * N + 1] += v
		if p.state[i] != EvoPopulation.FREE and v > 0.0:
			w.soil.give(w.soil.cell_at(p.pos[i]), 0, v)
	var s: Dictionary = d.get("sugar", {})
	var held: PackedFloat32Array = s.get("held", PackedFloat32Array())
	for c in mini(held.size(), w.soil.moved.size()):
		w.soil.give(c, 0, maxf(held[c] - s.due[c] + w.soil.moved[c], 0.0))
	w.soil.made.fill(0.0)
	w.soil.moved.fill(0.0)

class_name EvoBatch
extends RefCounted
## Replicate runs: N worlds set up like a template world (EvoWorld.blank_copy), each sown with
## a sowing plan (EvoStrategies.sow_plan), `at_once` of them running together (1: one after
## the other, in sequence). Each run stops at its stop condition; its result is kept
## (results), its world removed (its memory freed), and the next run starts.
##
## Stop conditions (any that is on; "nothing left" always):
##   time       the run reached max_time simulated seconds
##   left       only max_left strategies (or fewer) still have plants
##   stable     the set of strategies alive did not change for stable_time seconds
## call tick() now and then from the main thread (the lab: a few times a second).

signal changed                                 # a run started or ended (the panel redraws)

var runner: EvoRunner
var template: EvoWorld                         # set up like it (size, rules, timing, perturbations)
var plan := {}                                 # the sowing (EvoStrategies.sow_plan)
var runs := 10
var at_once := 4
var first_seed := 1
var gpu := false
var stop_time := true
var max_time := 20000.0
var stop_left := true
var max_left := 1
var stop_stable := false
var stable_time := 5000.0
var name_prefix := "Run"
## The settings the runs were started with (EvoPresets.capture: the template's set-up, the
## sowing, dt): kept with every result, written next to the CSV.
var settings := {}

## Kept per finished run: {run, seed, time, reason, sown, left: [[name, plants, biomass]...]
## (biggest first), genes: {id: [mean now by number, by biomass, mean sown]}, sample: a
## population sample (EvoWorld.sample_living), strategies: {lineage: {name, genome}}}
var results: Array = []
var active: Array = []                         # [{world, run, seed, last_set, since}]
var running := false
var _next := 0                                 # the next run to start (0-based)


func start() -> void:
	results.clear()
	active.clear()
	_next = 0
	running = true
	_fill()
	changed.emit()


## Stops every run now: each one's result is kept as it is ("stopped").
func stop() -> void:
	runner.sync()
	for a in active.duplicate():
		_finish(a, "stopped")
	running = false
	changed.emit()


func tick() -> void:
	if not running:
		return
	runner.sync()
	for a in active.duplicate():
		var w: EvoWorld = a.world
		if not runner.worlds.has(w):              # (removed by hand)
			active.erase(a)
			continue
		var why := _why_stop(a)
		if why != "":
			_finish(a, why)
	_fill()
	if active.is_empty() and _next >= runs:
		running = false
		changed.emit()


func done_count() -> int:
	return results.size()


## Starts runs until at_once are running (or none is left to start).
func _fill() -> void:
	while running and active.size() < maxi(at_once, 1) and _next < runs:
		var k := _next
		_next += 1
		var sd := first_seed + k
		var w := template.blank_copy(sd, "%s %d" % [name_prefix, k + 1])
		runner.worlds.append(w)
		if gpu:
			var err := w.use_gpu(true)
			if err != "":
				push_warning("Run %d: no GPU (%s), it runs on the CPU" % [k + 1, err])
		var r := RandomNumberGenerator.new()
		r.seed = hash(sd * 7919 + 17)              # (the same seed: the same sowing, rerun alike)
		w.when_ready(func(): EvoStrategies.sow_with(plan, w, r))
		active.append({"world": w, "run": k + 1, "seed": sd, "last_set": "", "since": 0.0})
		runner.worlds_changed.emit()
		changed.emit()


## The strategies with plants in a run: {lineage: [plants, biomass]}.
static func alive_strategies(w: EvoWorld) -> Dictionary:
	var sm := w.lineage_summary(PackedInt32Array())
	var out := {}
	for ln in w.strategies:
		var r: PackedFloat64Array = sm.get(ln, PackedFloat64Array([0.0, 0.0]))
		if r[0] > 0.0:
			out[ln] = [r[0], r[1]]
	return out


func _why_stop(a: Dictionary) -> String:
	var w: EvoWorld = a.world
	var alive := alive_strategies(w)
	if alive.is_empty() and w.time > 1.0:
		return "nothing left"
	var keys := alive.keys()
	keys.sort()
	var sig := str(keys)
	if sig != a.last_set:
		a.last_set = sig
		a.since = w.time
	if stop_left and alive.size() <= max_left and w.time > 1.0:
		return "%d left" % alive.size()
	if stop_stable and w.time - a.since >= stable_time:
		return "stable %d s" % int(stable_time)
	if stop_time and w.time >= max_time:
		return "time"
	return ""


## Keeps run a's result and removes its world.
func _finish(a: Dictionary, why: String) -> void:
	var w: EvoWorld = a.world
	active.erase(a)
	if runner.worlds.has(w):
		var res := result_of(w, a.run, a.seed, why)
		res["settings"] = settings
		results.append(res)
		runner.remove_world(w)
	changed.emit()


static func result_of(w: EvoWorld, run: int, sd: int, why: String) -> Dictionary:
	var alive := alive_strategies(w)
	var left: Array = []
	for ln in alive:
		left.append([String(w.strategies[ln]["name"]), alive[ln][0], alive[ln][1]])
	left.sort_custom(func(x, y): return x[2] > y[2])
	var genes := {}
	var st := w.stats
	for r in EvoStrategies.RANDOM_GENES:
		var gi := EvoRegistry.index_of(r[0])
		var sown := 0.0
		for ln in w.strategies:
			sown += EvoWorld.trait_in(w.strategies[ln]["genome"], gi, -1)   # (adult, as the means)
		sown /= maxi(w.strategies.size(), 1)
		var m: PackedFloat32Array = st.gene_mean[gi]
		var b: PackedFloat32Array = st.gene_bmean[gi]
		genes[r[0]] = [m[m.size() - 1] if m.size() > 0 else NAN, b[b.size() - 1] if b.size() > 0 else NAN, sown]
	return {"run": run, "seed": sd, "time": w.time, "reason": why, "sown": w.strategies.size(),
			"left": left, "genes": genes, "sample": w.sample_living(500),
			"strategies": w.strategies.duplicate(true), "settings": {}}


## How often each strategy (by name) is still there at the end, over the finished runs:
## [[name, runs it survived in, mean biomass share there]...], most often first. Meaningful
## when every run had the same strategies.
func survival() -> Array:
	var cnt := {}
	var share := {}
	for r in results:
		var tot := 0.0
		for l in r.left:
			tot += l[2]
		for l in r.left:
			cnt[l[0]] = cnt.get(l[0], 0) + 1
			share[l[0]] = share.get(l[0], 0.0) + (l[2] / tot if tot > 0.0 else 0.0)
	var out: Array = []
	for nm in cnt:
		out.append([nm, cnt[nm], share[nm] / cnt[nm]])
	out.sort_custom(func(x, y): return x[1] > y[1] or (x[1] == y[1] and x[2] > y[2]))
	return out


## The results as CSV: one row per run (strategies left with their plants and biomass, and
## per gene the mean now, by number and by biomass, and as sown). Returns the file's path.
func save_csv() -> String:
	DirAccess.make_dir_recursive_absolute("user://runs")
	var path := "user://runs/runs_%s.csv" % Time.get_datetime_string_from_system().replace(":", "-")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	var head := PackedStringArray(["run", "seed", "time_s", "reason", "sown", "left", "survivors"])
	for r in EvoStrategies.RANDOM_GENES:
		head.append_array([r[0] + "_now", r[0] + "_now_biomass", r[0] + "_sown"])
	f.store_csv_line(head)
	for r in results:
		var surv := PackedStringArray()
		for l in r.left:
			surv.append("%s:%d:%.1f" % [l[0], int(l[1]), l[2]])
		var row := PackedStringArray([str(r.run), str(r.seed), "%.1f" % r.time, r.reason, str(r.sown),
				str(r.left.size()), " ".join(surv)])
		for g in EvoStrategies.RANDOM_GENES:
			var v: Array = r.genes.get(g[0], [NAN, NAN, NAN])
			row.append_array([_num(v[0]), _num(v[1]), _num(v[2])])
		f.store_csv_line(row)
	f.close()
	var sf := FileAccess.open(path.get_basename() + "_settings.json", FileAccess.WRITE)
	if sf != null:                                # (the settings of these runs: a preset file too)
		sf.store_string(JSON.stringify(settings, "  "))
		sf.close()
	return ProjectSettings.globalize_path(path)


static func _num(v: float) -> String:
	return "" if is_nan(v) else str(snappedf(v, 0.00001) if absf(v) < 10.0 else snappedf(v, 0.01))

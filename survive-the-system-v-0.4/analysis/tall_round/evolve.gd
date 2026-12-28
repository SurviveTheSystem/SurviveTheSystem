extends SceneTree
## Evolution under the plant_test preset. CASE: shape_strictness (or "preset")|seed|simulated s|wall s|start (small or tall)
## Prints adult-gene heights and widths of all living plants (adult genes, whatever their age), and of grown ones.
var w: EvoWorld
var c: PackedStringArray
var t0 := 0
var nxt := 0.0
var dt := 0.2
var frame := 0
var tallest := 0.0
func q(a: Array, f: float) -> float: return a[int(f * (a.size() - 1))] if not a.is_empty() else 0.0
func report() -> void:
	var s := w.sample_living(4000)
	var D := EvoWorld.DLS
	var names := []
	for r in EvoStrategies.TRAITS: names.append(r[0])
	var ih := names.find("max_size")
	var iw := names.find("width")
	var isp := names.find("specialisation")
	var ilo := names.find("light_opt")
	var h := []
	var wd := []
	var sp := []
	var lo := []
	var real := []
	var pair := [0.0, 0.0]
	for k in s.size() / D:
		var b := k * D
		h.append(s[b + ih]); wd.append(s[b + iw]); sp.append(s[b + isp]); lo.append(s[b + ilo])
		real.append(s[b + EvoWorld.DLOG_NG + 6])
		if s[b + ih] > pair[0]: pair = [s[b + ih], s[b + iw]]
	for a in [h, wd, sp, lo, real]: a.sort()
	var tall := h.filter(func(x): return x >= 8.0).size()
	tallest = maxf(tallest, q(real, 1.0))
	print("R %s|%s|%s t %5d wall %4d plants %6d gene H med %.2f p95 %.2f max %.2f (its W %.2f) | W med %.2f p95 %.2f | standing H p95 %.2f max %.2f | gene H>=8: %d of %d | spec %.2f light %.2f" % [c[0], c[1], c[4], w.time, (Time.get_ticks_msec() - t0) / 1000, w.stats.count[-1] if "count" in w.stats and w.stats.count.size() else -1, q(h, .5), q(h, .95), pair[0], pair[1], q(wd, .5), q(wd, .95), q(real, .95), q(real, 1.0), tall, h.size(), q(sp, .5), q(lo, .5)])
func _process(_d: float) -> bool:
	frame += 1
	if frame == 1:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MINIMIZED)
		return false
	if w == null:
		c = OS.get_environment("CASE").split("|")
		var pre := EvoPresets.load_preset("plant_test")
		w = EvoWorld.new(int(c[1]), Vector2(100, 100))
		w.apply_config(pre.world)
		if c[0] != "preset":                   # strictness, or strictness:height:slope
			var sh := c[0].split(":")
			w.rules["shape_strictness"] = float(sh[0])
			if sh.size() == 3:
				w.rules["shape_height"] = float(sh[1])
				w.rules["shape_slope"] = float(sh[2])
		print("R rules strictness %s height %s slope %s" % [w.rules.shape_strictness, w.rules.shape_height, w.rules.shape_slope])
		dt = pre.dt
		var mask := PackedByteArray()
		mask.resize(EvoRegistry.gene_count())
		mask.fill(1)
		for id in pre.sowing.evolve: mask[EvoRegistry.index_of(id)] = 0
		var ds := []
		var small: PackedFloat32Array = EvoDesigns.all()["0_small"]
		if c[4] == "small": ds.append({"name": "0_small", "genome": small})
		else:                                  # 0_small with a third, tall stage
			var g := EvoGenome.add_stage(small, 1)
			var G := EvoRegistry.gene_count()
			var tl := c[4].split("x")
			g[2 * G + EvoRegistry.index_of("max_size")] = float(tl[0])
			g[2 * G + EvoRegistry.index_of("width")] = float(tl[1])
			g[G + EvoRegistry.index_of("seeds")] = 0.0
			ds.append({"name": "tall", "genome": g})
		var err := w.use_gpu(true)
		if err != "":
			print("R no GPU: ", err)
			quit()
			return true
		var r := RandomNumberGenerator.new()
		r.seed = int(c[1])
		EvoStrategies.sow_with({"count": 0, "seeds": int(pre.sowing.seeds), "spec": pre.sowing.spec, "mask": mask, "designs": ds}, w, r)
		t0 = Time.get_ticks_msec()
	if w.time >= nxt:
		nxt += float(c[2]) / 20.0
		report()
	if w.time >= float(c[2]) or Time.get_ticks_msec() - t0 > int(c[3]) * 1000 or (OS.get_memory_info().free > 0 and OS.get_memory_info().free < 300e6):
		report()
		print("R END %s|%s|%s t %d tallest standing plant seen %.2f; free memory %d MB; deaths %s" % [c[0], c[1], c[4], w.time, tallest, OS.get_memory_info().free / 1000000, w.deaths])
		quit()
		return true
	for k in 10: w.step(dt)
	return false

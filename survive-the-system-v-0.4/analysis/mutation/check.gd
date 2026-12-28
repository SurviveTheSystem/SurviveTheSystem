extends SceneTree
var frame := 0
func ok(c: bool, t: String) -> void: print(("PASS " if c else "FAIL ") + t)
func design(young: float, adult: float) -> PackedFloat32Array:
	var b := {"photo": 0.9, "seeds": 0, "aging": 0.0, "stage_time": 5.0, "growth": 1.0, "mutation": young, "uptake": 0.9}
	var st := []
	for d in [{"dormant": 1, "max_size": 0.5, "width": 0.5, "stage_time": 8.0}, {"max_size": 0.5, "width": 0.5}, {"max_size": 1.0, "width": 0.75, "seeds": 1, "litter": 40, "mutation": adult}]:
		var e := b.duplicate()
		e.merge(d, true)
		st.append(e)
	return EvoGenome.make({"life_stages": st})
func _process(_d: float) -> bool:
	frame += 1
	if frame != 2: return false
	var G := EvoRegistry.gene_count()
	var genes := []
	for k in G:                                    # plain genes, away from their ends
		var d: Dictionary = EvoRegistry.GENES[k]
		if d.get("mutable", true) and not d.get("int", false) and not d.has("floor") and not d.id in ["max_size", "width", "mutation", "stage_time"] \
				and d.default > d.min + 0.15 * (d.max - d.min) and d.default < d.max - 0.15 * (d.max - d.min): genes.append(k)
	for gpu in [false, true]:
		for c in [[0.0, 0.2, 0.5], [0.0, 0.2, 0.0], [0.0, 0.2, 1.0], [0.3, 0.0, 0.5]]:
			var w := EvoWorld.new(7, Vector2(30, 30))
			w.rules["linked_mutation"] = c[2]
			w.rules["stage_mutation"] = 0.0
			var g := design(c[0], c[1])
			for k in 60: w.place(g, Vector3(w.rng.randf() * 30, 0, w.rng.randf() * 30), 1, 0.0, 1)
			if gpu: w.use_gpu(true)
			var kids := []
			var t0 := Time.get_ticks_msec()
			while kids.size() < 400 and w.time < 120.0 and Time.get_ticks_msec() - t0 < 12000:
				for q in 10: w.step(0.1)
				if w.time < 12.0: continue
				if gpu: w.use_gpu(false)
				kids = []
				for i in w.pop.count:
					if w.pop.state[i] == EvoPopulation.ALIVE and w.pop.parent[i] >= 0: kids.append(i)
				if gpu and kids.size() < 400: w.use_gpu(true)
			var ch := 0
			var alike := 0
			var one := 0
			for i in kids:
				var L := w.pop.life_of(i)
				for k in genes:
					var m := 0
					var dv := []
					for s in 3:
						var v: float = L[s * G + k] - g[s * G + k]
						dv.append(v)
						if absf(v) > 1e-6: m += 1
					if m > 0: ch += 1
					if m == 1: one += 1
					if m == 3 and absf(dv[0] - dv[1]) < 1e-3 * maxf(1.0, absf(g[k])) and absf(dv[1] - dv[2]) < 1e-3 * maxf(1.0, absf(g[k])): alike += 1
			var tot := float(kids.size() * genes.size())
			var f := ch / maxf(tot, 1.0)
			var want: float = c[1]
			var good := kids.size() >= 100 and absf(f - want) < 0.015 and one + alike == ch and (ch == 0 or absf(float(alike) / ch - c[2]) < 0.03)
			ok(good, "%s young %.1f seed-maker %.1f linked %.1f: %d children, %.3f of genes changed, %.3f of those in all stages, %d other" % ["GPU" if gpu else "CPU", c[0], c[1], c[2], kids.size(), f, float(alike) / maxf(ch, 1), ch - one - alike])
	quit()
	return true

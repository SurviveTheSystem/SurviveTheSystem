extends SceneTree
## The big tree under a permanent canopy (1 m wide, 20 m high, one per light cell, kept alive)
## whose shade deepens: light under it 1 -> LOW between 300 s and 300 + RAMP s, then held.
## CASE: name|seed|linked|ramp|low|end|wall s|rate
var frame := 0
func _process(_d: float) -> bool:
	frame += 1
	if frame != 2: return false
	var a := OS.get_environment("CASE").split("|")
	var ramp := float(a[3])
	var low := float(a[4])
	var S := 40
	var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
	var st: Array = SP.stages()["Big tree"].duplicate(true)
	for d in st: d["mutation"] = float(a[7])
	st[3]["aging"] = 0.05                          # (a shorter adult life: more generations)
	var big: Dictionary = EvoRegistry.GENES[EvoRegistry.index_of("light_opt")].duplicate()
	big["mut"] = 0.15                              # (bigger steps: 0.06)
	EvoRegistry.GENES[EvoRegistry.index_of("light_opt")] = big
	var tree := EvoGenome.make({"life_stages": st})
	var w := EvoWorld.new(int(a[1]), Vector2(S, S))
	w.rules["core_share"] = 0.0                    # (the canopy's trunks take no room)
	w.rules["stage_mutation"] = 0.0
	w.rules["crown_darkness"] = 0.0
	w.rules["linked_mutation"] = float(a[2])
	var G := EvoRegistry.gene_count()
	var lk := PackedByteArray()
	lk.resize(G)
	lk.fill(1)
	lk[EvoRegistry.index_of("light_opt")] = 0      # (only its best light evolves)
	w.locked = lk
	var roof := EvoGenome.make({"photo": 1.0, "max_size": 20.0, "width": 1.0, "seeds": 0, "aging": 0.0, "uptake": 0.0, "mutation": 0.0, "growth": 0.01})
	for x in S:
		for z in S:
			w.place(roof, Vector3(x + 0.5, 0, z + 0.5), 1, 0.0, 1)
	var roofs := []
	for i in w.pop.count:
		roofs.append(i)
		w.pop.reserve[i] = 2e6
	for k in 120: w.place(tree, Vector3(w.rng.randf() * S, 0, w.rng.randf() * S), 1, 0.0, 2)
	w.rules["mutation_scale"] = float(a[8])
	w.use_gpu(true)
	var lo := EvoRegistry.index_of("light_opt")
	var t0 := Time.get_ticks_msec()
	var nxt := 0.0
	print("F %s roofs %d" % [a[0], roofs.size()])
	while w.time < float(a[5]) and Time.get_ticks_msec() - t0 < float(a[6]) * 1000.0:
		var L := lerpf(1.0, low, clampf((w.time - 300.0) / ramp, 0.0, 1.0))
		w.rules["crown_darkness"] = -log(L) / (PI * 0.25)
		if w.time >= nxt:
			nxt += 500.0
			w.use_gpu(false)
			var n := 0
			var ad := 0
			var m := [0.0, 0.0, 0.0, 0.0]
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE and w.pop.lineage[i] == 2:
					n += 1
					if w.pop.stage[i] == 3: ad += 1
					var g := w.pop.life_of(i)
					for s in 4: m[s] += log(g[s * G + lo])
			var ms := []
			for s in 4: ms.append(snappedf(exp(m[s] / maxf(n, 1)), 0.01))
			print("F %s t %d light %.2f trees %d adults %d best light %s" % [a[0], int(w.time), L, n, ad, ms])
			if n == 0: break
			w.use_gpu(true)
		w.step(0.1)
	if w.engine != null: w.use_gpu(false)
	var kids := []                                 # offspring each living tree's genome makes alone in this shade
	for i in w.pop.count:
		if kids.size() < 60 and w.pop.state[i] == EvoPopulation.ALIVE and w.pop.lineage[i] == 2:
			kids.append(EvoCosts.life(w.pop.life_of(i), w.rules, {"light": low}, 0.5, 600.0).offspring)
	kids.sort()
	var sum := 0.0
	for x in kids: sum += x
	print("F %s offspring alone in the shade: mean %.0f, median %d, none %d of %d" % [a[0], sum / maxf(kids.size(), 1), kids[kids.size() / 2] if kids.size() else 0, kids.count(0), kids.size()])
	print("F %s END t %d in %d s wall, roofs alive %d" % [a[0], int(w.time), (Time.get_ticks_msec() - t0) / 1000, roofs.filter(func(i): return w.pop.state[i] == EvoPopulation.ALIVE).size()])
	quit()
	return true

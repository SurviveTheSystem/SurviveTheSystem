extends SceneTree
## One species alone (CPU): plants per m2 over time -> r (early) and K (late).
func _init() -> void:
	var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
	var name := OS.get_environment("SP")
	var S := float(OS.get_environment("SIZE"))
	var w := EvoWorld.new(int(OS.get_environment("SEED")) if OS.get_environment("SEED") != "" else 3, Vector2(S, S))
	w.rules["mutation_scale"] = 0.0
	w.rules["stage_mutation"] = 0.0
	var g: PackedFloat32Array = SP.genome(name)
	for k in 16:
		w.place(g, Vector3(w.rng.randf() * S, 0, w.rng.randf() * S), 1, 0.0, 1)
	var t0 := Time.get_ticks_msec()
	var nxt := 0.0
	while Time.get_ticks_msec() - t0 < 55000 and w.time < 1500.0:
		if w.time >= nxt:
			nxt += 10.0
			var by := [0, 0, 0, 0, 0, 0]
			var crown := 0.0
			var m := 0.0
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE:
					by[w.pop.stage[i]] += 1
					m += w.pop.biomass[i]
					crown += PI * pow(EvoLight.body(w.pop.genome, i * w.pop.genes, w.pop.size[i], w.light.lme).z, 2)
			print("D,%s,%.0f,%d,%d,%d,%d,%.3f,%.3f" % [name, w.time, by[0], by[1], by[2], by[3], crown / (S * S), m / (S * S)])
		w.step(0.1)
	print("DEATHS,%s,%s" % [name, w.deaths])
	quit()

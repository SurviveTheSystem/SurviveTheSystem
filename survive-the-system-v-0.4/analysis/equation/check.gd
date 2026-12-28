extends SceneTree
## EvoEquation against one-species worlds: adults per m2 it settles at.
func _init() -> void:
	var a := OS.get_environment("CASE").split("|")       # species | D / r | soil per cell | size | seed
	var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
	var S := float(a[3])
	var w := EvoWorld.new(int(a[4]), Vector2(S, S))
	w.rules["mutation_scale"] = 0.0
	w.rules["stage_mutation"] = 0.0
	var soil := float(a[2]) if a[2] != "" else 30000.0
	w.set_rules({"soil_per_cell": soil})
	var g: PackedFloat32Array = SP.genome(a[0])
	var t1 := Time.get_ticks_usec()
	var v := EvoEquation.values(g, w.rules, {"soil": soil})
	var ms := (Time.get_ticks_usec() - t1) / 1000.0
	var D := float(a[1]) * float(v.r)
	v = EvoEquation.values(g, w.rules, {"soil": soil, "D": D})
	for k in 60:
		w.place(g, Vector3(w.rng.randf() * S, 0, w.rng.randf() * S), 1, 0.0, 1)
	var ns := EvoGenome.stage_count(g)
	var t0 := Time.get_ticks_msec()
	var end: float = maxf(6.0 * v.T, 150.0) if v.T > 0.0 else 600.0
	var nxt := 0.0
	var hist := []
	var sum := 0.0
	var c := 0
	while Time.get_ticks_msec() - t0 < 45000 and w.time < end:
		w.step(0.1)
		if D > 0.0:
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE and w.rng.randf() < D * 0.1:
					w.remove(i)
		if w.time >= nxt:
			nxt += end / 40.0
			var one := 0.0
			for i in w.pop.count:
				one += 1.0 if w.pop.state[i] == EvoPopulation.ALIVE and w.pop.stage[i] == ns - 1 else 0.0
			hist.append(one)
	for x in hist.slice(hist.size() * 6 / 10):
		sum += x
		c += 1
	print("R,%s,D/r %s,soil %.0f,seed %s | r %.4f T %.0f R0 %.1f Kspace %.4f Ksoil %.4f | equation %.4f simulation %.4f | reached %.0f of %.0f s, values() %.0f ms %s" % [a[0], a[1], soil, a[4],
			v.r, v.T, v.R0, v.K_space, v.K_soil, v.N, sum / maxi(c, 1) / (S * S), w.time, end, ms, v.why])
	quit()

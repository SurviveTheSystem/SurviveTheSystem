extends SceneTree
## Site equation vs simulation: one species alone, every plant killed at random at rate D (per s).
## Site: empty -> seed (B p e^-DT ...) -> grows T -> adult for L' = 1 / (1/L + D)
## p = (1 - 1/R0) L' / (L' + (e^DT - 1) / D),  R0 = B e^-DT L'
func _init() -> void:
	var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
	var name := OS.get_environment("SP")
	var x := float(OS.get_environment("DT"))
	var S := float(OS.get_environment("SIZE"))
	var w := EvoWorld.new(3, Vector2(S, S))
	w.rules["mutation_scale"] = 0.0
	w.rules["stage_mutation"] = 0.0
	var g: PackedFloat32Array = SP.genome(name)
	var lf := EvoCosts.life(g, w.rules, {"light": 1.0}, 0.25, 4000.0)
	var T: float = lf.first_breed
	var L: float = lf.lived - T
	var B: float = lf.offspring / maxf(L, 1.0)
	var D := x / T
	var Lp := 1.0 / (1.0 / L + D)
	var W := (exp(D * T) - 1.0) / D if D > 0.0 else T
	var R0 := B * exp(-D * T) * Lp
	var p := maxf(1.0 - 1.0 / R0, 0.0) * Lp / (Lp + W)
	var lo := 0.0                                 # r: B e^(-r T) / r = 1 (long life)
	var hi := 5.0
	for k in 60:
		var r := (lo + hi) * 0.5
		if B * exp(-r * T) * (1.0 - exp(-r * L)) / r > 1.0: lo = r
		else: hi = r
	for k in 60:
		w.place(g, Vector3(w.rng.randf() * S, 0, w.rng.randf() * S), 1, 0.0, 1)
	var ns := EvoGenome.stage_count(g)
	var A := PI * pow(EvoLight.body(EvoGenome.stage(g, ns - 1), 0, pow(EvoCosts.adult_mass(EvoGenome.stage(g, ns - 1), w.rules), 1.0 / 3.0), w.light.lme).z, 2)
	var t0 := Time.get_ticks_msec()
	var h := []
	var nxt := 0.0
	var dt := 0.1
	while Time.get_ticks_msec() - t0 < 40000 and w.time < 9.0 * T:
		w.step(dt)
		if D > 0.0:
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE and w.rng.randf() < D * dt:
					w.remove(i)
		if w.time >= nxt:
			nxt += T / 10.0
			var n := 0
			var all := 0
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE:
					all += 1
					n += 1 if w.pop.stage[i] == ns - 1 else 0
			h.append([w.time / T, n * A / (S * S), all])
	var late := 0.0
	var c := 0
	for e in h.slice(h.size() * 6 / 10):
		late += e[1]; c += 1
	print("R,%s,DT %.2f,D %.4f,T %.0f,L %.0f,B %.2f,r %.4f,R0 %.1f,p %.3f,cover %.3f,alive %d,gens %.1f" % [name, x, D, T, L, B, (lo + hi) / 2, R0, p, late / maxi(c, 1), h[-1][2], h[-1][0]])
	quit()

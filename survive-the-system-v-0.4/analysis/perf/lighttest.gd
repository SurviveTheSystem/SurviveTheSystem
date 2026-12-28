extends SceneTree
## The spread canopy (EvoLight.part) against: the whole canopy at once (update), the old
## code (one pass, 64 layers), the GPU. 600 plants of mixed heights and crowns, overlapping.
var f := 0
func world(gpu: bool) -> EvoWorld:
	var w := EvoWorld.new(5, Vector2(60, 60))
	w.rules["mutation_scale"] = 0.0
	w.rules["light_layer"] = float(OS.get_environment("LH")) if OS.get_environment("LH") != "" else 1.0
	w.solid = false
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for k in 600:
		var h := rng.randf_range(0.3, 12.0)
		var g := EvoGenome.make({"max_size": h, "width": rng.randf_range(0.3, 4.0), "light_opt": 0.5, "photo": 1.0,
				"seeds": 0, "aging": 0.0, "mobility": 0.0, "flight": 0.0, "bite": 0.0})
		w.place(g, Vector3(rng.randf() * 60, 0, rng.randf() * 60), 1, 0.0, 1)
	if gpu:
		w.use_gpu(true)
	return w
func diff(w: EvoWorld, a: Array, b: Array) -> Vector2:
	var m := 0.0
	var n := 0
	for i in w.pop.count:
		if w.pop.state[i] == EvoPopulation.ALIVE and w.pop.tier[i] == 0:
			m = maxf(m, absf(a[i] - b[i]))
			n += 1 if absf(a[i] - b[i]) > 1e-4 else 0
	return Vector2(m, n)
func _process(_d: float) -> bool:
	f += 1
	if f != 2:
		return false
	var w := world(false)
	print("layers in use: ", w.light.nb)
	for k in 17:                                  # two cycles and a step: a spread canopy in place
		w.step(1.0 / 30.0)
	w.step(1.0 / 30.0)
	var alive := 0
	for i in w.pop.count:
		alive += 1 if w.pop.state[i] == EvoPopulation.ALIVE else 0
	var A: Array = w.pop.light.duplicate()
	var As: Array = w.pop.share.duplicate()
	w.light.update(w.pop, w.rules.crown_darkness, w.tick)
	var B: Array = w.pop.light.duplicate()
	var Bs: Array = w.pop.share.duplicate()
	var old = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/perf/old_light.gd").new()
	old.setup(w.size, w.light.cell)
	old.lh = w.light.lh
	old.lme = w.light.lme
	old.update(w.pop, w.rules.crown_darkness)
	var C: Array = w.pop.light.duplicate()
	var Cs: Array = w.pop.share.duplicate()
	print("alive %d (of 600)" % alive)
	print("spread vs whole: shade %s, share %s  (max diff, plants off by > 1e-4)" % [diff(w, A, B), diff(w, As, Bs)])
	print("whole vs old code: shade %s, share %s" % [diff(w, B, C), diff(w, Bs, Cs)])
	var g := world(true)
	for k in 9:
		g.step(1.0 / 30.0)
	g.use_gpu(false)                              # (pulls everything back)
	var D: Array = g.pop.light.duplicate()
	g.light.update(g.pop, g.rules.crown_darkness, g.tick)
	print("GPU vs whole (CPU): shade %s" % [diff(g, D, g.pop.light)])
	quit()
	return false

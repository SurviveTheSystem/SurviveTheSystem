extends SceneTree
## Several species together: 40 of each sown at 0, 300 and 500 s; adults per m2 over time.
func _init() -> void:
	var a := OS.get_environment("CASE").split("|")
	var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
	var names := a[0].split(",")
	var S := float(a[1])
	var w := EvoWorld.new(int(a[2]), Vector2(S, S))
	w.rules["mutation_scale"] = 0.0
	w.rules["stage_mutation"] = 0.0
	var D := float(a[3])
	var sow := [0.0, 300.0, 500.0]
	var nxt := 0.0
	var t0 := Time.get_ticks_msec()
	var line := ""
	while Time.get_ticks_msec() - t0 < 150000 and w.time < 1600.0:
		if not sow.is_empty() and w.time >= sow[0]:
			sow.pop_front()
			for s in names.size():
				for k in 40:
					w.place(SP.genome(names[s]), Vector3(w.rng.randf() * S, 0, w.rng.randf() * S), 1, 0.0, s + 1)
		if w.time >= nxt:
			nxt += 200.0
			var n := []
			n.resize(names.size()); n.fill(0)
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE and w.pop.stage[i] == w.pop.nstages[i] - 1:
					n[w.pop.lineage[i] - 1] += 1
			line += " [%d:" % int(w.time)
			for x in n: line += " %.4f" % (x / (S * S))
			line += "]"
		w.step(0.1)
		if D > 0.0:
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE and w.rng.randf() < D * 0.1:
					w.remove(i)
	print("M,%s D %s end %d s |%s" % [a[0], a[3], int(w.time), line])
	quit()

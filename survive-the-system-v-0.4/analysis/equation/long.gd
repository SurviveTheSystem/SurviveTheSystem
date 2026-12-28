extends SceneTree
## As five.gd at D 0.003, the shade herb sown late: 300 at 1000 s. CASE: seed|species left out|herb A or B|D
## The living, for the photos: pop's own arrays (written aside, then renamed: never half a file).
func _snap(w: EvoWorld, id: String) -> void:
	var d := {"time": w.time, "size": w.size}
	for p in w.pop.get_property_list():
		if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and typeof(w.pop.get(p.name)) != TYPE_OBJECT:
			d[p.name] = w.pop.get(p.name)
	var f := FileAccess.open(OUT + "snap_%s.tmp" % id, FileAccess.WRITE)
	f.store_var(d)
	f.close()
	DirAccess.rename_absolute(OUT + "snap_%s.tmp" % id, OUT + "snap_%s.bin" % id)


const OUT := "C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/eq/"
func _init() -> void:
	var arg := OS.get_environment("CASE").split("|")
	var D := float(arg[3])
	var late := false
	var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
	var herb: Array = SP.stages()["Shade herb"]
	herb[1].merge({"light_opt": 0.2}, true)                       # A: its adults' best light, where it lives
	if arg[2] == "B":                                             # B: smaller and faster too
		herb[0].merge({"max_size": 0.25, "growth": 0.6, "stage_time": 3.0}, true)
		herb[1].merge({"width": 0.75, "growth": 0.6}, true)
	var hg := EvoGenome.make({"life_stages": herb})
	var names: Array = SP.stages().keys()
	var S := 40.0
	var R := 6.0
	var w := EvoWorld.new(int(arg[0]), Vector2(S, S))
	w.rules["mutation_scale"] = 0.0
	w.rules["stage_mutation"] = 0.0
	var sow := [0.0, 300.0, 500.0]
	var nxt := 0.0
	var t0 := Time.get_ticks_msec()
	var why := "time cap"
	var rows := []
	while Time.get_ticks_msec() - t0 < 2700000:
		if w.time >= 10000.0:
			why = "done"
			break
		if not sow.is_empty() and w.time >= sow[0]:
			sow.pop_front()
			for s in names.size():
				if names[s] == "Shade herb" or names[s] in arg[1].split(","):
					continue
				for k in 40:
					w.place(SP.genome(names[s]), Vector3(w.rng.randf() * S, 0, w.rng.randf() * S), 1, 0.0, s + 1)
			if sow.is_empty() and D > 0.0:
				var p := EvoWorld.new_perturbation()
				p.radius = R
				p.strength = 0.9
				p.every = 0.9 * PI * R * R / (S * S) / D
				w.perturbations.append(p)
		if not late and w.time >= 1000.0:
			late = true
			for k in 300:
				w.place(hg, Vector3(w.rng.randf() * S, 0, w.rng.randf() * S), 1, 0.0, names.find("Shade herb") + 1)
		if w.time >= nxt:
			nxt += 250.0
			_snap(w, arg[0])
			if OS.get_memory_info().available < 350e6:
				why = "stopped: low memory"
				break
			var n := [0, 0, 0, 0, 0]
			var all := [0, 0, 0, 0, 0]
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE:
					all[w.pop.lineage[i] - 1] += 1
					if w.pop.stage[i] == w.pop.nstages[i] - 1:
						n[w.pop.lineage[i] - 1] += 1
			rows.append("%d adults %s all %s" % [int(w.time), n, all])
			print("F   ", rows[-1])
		w.step(0.1)
	var ev: Dictionary = w.perturbations[0] if not w.perturbations.is_empty() else {"events": 0, "killed": 0}
	print("F herb " + arg[2] + " seed " + arg[0] + " without [" + arg[1] + "] D %s (%s at %d s; events %d, killed %d) order %s" % [D, why, int(w.time), ev.events, ev.killed, names])
	quit()

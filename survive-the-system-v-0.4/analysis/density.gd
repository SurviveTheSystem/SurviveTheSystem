extends SceneTree
## Side views of the five species together (lab view: top + body, body x 0.2, by species).
const OUT := "C:/Users/iib21/Documents/GitRepo/SurviveTheSystem/survive-the-system-v-0.4/analysis/"
var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
var frame := 0
var lab: Node
var w: EvoWorld
var names: Array
var spots: Array = []
const COLS := [Color(0.12, 0.38, 0.16), Color(0.2, 0.75, 0.8), Color(1.0, 0.3, 0.95), Color(1.0, 0.85, 0.2), Color(0.95, 0.45, 0.15)]

func _shot(n: String) -> void:
	root.get_texture().get_image().save_png(OUT + n)
	print("saved ", n)

func _process(_d: float) -> bool:
	frame += 1
	if frame == 2:
		root.size = Vector2i(1600, 900)
		lab = load("res://evo/scenes/evo_lab.tscn").instantiate()
		root.add_child(lab)
	if frame == 20:
		lab.runner.paused = true
		names = SP.stages().keys()
		w = lab.runner.add_world("Tree and shade herb", 11, {"mutation_scale": 0.0, "stage_mutation": 0.0})
		lab._show_world(lab.runner.worlds.size() - 1)
		print("world ", w.size, " excl ", w.rules.exclusion)
		if OS.get_environment("LH") != "":
			w.rules["light_layer"] = float(OS.get_environment("LH"))
		print("light_layer ", w.rules.light_layer)
		w.use_gpu(true)
		for k in names.size():
			if names[k] != "Big tree":
				continue
			for j in 30:
				w.place(SP.genome(names[k]), Vector3(w.rng.randf() * w.size.x, 0, w.rng.randf() * w.size.y), 1, 0.0, k + 1)
		var t := 0.0
		var sown := false
		while t < 2000.0:
			if not sown and t >= 300.0:
				sown = true
				var hk: int = names.find("Shade herb")
				for j in 300:
					w.place(SP.genome("Shade herb"), Vector3(w.rng.randf() * w.size.x, 0, w.rng.randf() * w.size.y), 1, 0.0, hk + 1)
			w.step(0.1)
			t += 0.1
		w.use_gpu(false)
		var by := {}
		for i in w.pop.count:
			if w.pop.state[i] == EvoPopulation.ALIVE:
				by[w.pop.lineage[i]] = by.get(w.pop.lineage[i], 0) + 1
		print("t ", w.time, " by lineage ", by)
		var csv := FileAccess.open(OUT + "density_%sm.csv" % str(w.rules.light_layer), FileAccess.WRITE)
		csv.store_line("kind,x,z,r,h,stage,stages,light")
		for i in w.pop.count:
			if w.pop.state[i] == EvoPopulation.ALIVE:
				var bd := EvoLight.body(w.pop.genome, i * w.pop.genes, w.pop.size[i], w.light.lme)
				csv.store_line("%s,%f,%f,%f,%f,%d,%d,%f" % ["tree" if w.pop.lineage[i] == names.find("Big tree") + 1 else "herb",
						w.pop.pos[i].x, w.pop.pos[i].z, bd.z, bd.w, w.pop.stage[i], w.pop.nstages[i], w.pop.light[i]])
		csv.close()
		if OS.get_environment("CSV_ONLY") != "":
			quit()
			return true
		# spots: where most species meet within 8 m (then the most plants); the shade herb counts double
		var best := []
		for s in 400:
			var c := Vector3(w.rng.randf() * w.size.x, 0, w.rng.randf() * w.size.y)
			var seen := {}
			var n := 0
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE and w.delta(c, w.pop.pos[i]).length() < 4.0:
					seen[w.pop.lineage[i]] = true
					if w.pop.lineage[i] == names.find("Shade herb") + 1:
						n += 1
			best.append([n, c])
		best.sort_custom(func(a, b): return a[0] > b[0])
		spots = [best[best.size() / 2][1], best[best.size() / 4][1], best[0][1]]   # typical, upper quarter, densest
		print("herbs within 4 m: typical %d, upper quarter %d, densest %d" % [best[best.size() / 2][0], best[best.size() / 4][0], best[0][0]])
		var v = lab.view
		v.plant_shape = 1
		v.body_scale = 1.0
		var cs := {}
		for k in names.size():
			cs[k + 1] = k
		v.set_color_scheme(1, {"colours": cs}, COLS)
		v.redraw_now()
		for c in lab.get_children():
			if c is CanvasLayer:
				c.visible = false
		var cl := CanvasLayer.new()
		cl.layer = 100
		root.add_child(cl)
		var bg := PanelContainer.new()
		bg.position = Vector2(20, 20)
		cl.add_child(bg)
		var box := VBoxContainer.new()
		bg.add_child(box)
		var title := Label.new()
		title.text = "Big tree and shade herb, 2000 s (2 m light layers; grey: dead plants decaying)"
		title.add_theme_font_size_override("font_size", 18)
		box.add_child(title)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 18)
		box.add_child(row)
		for k in names.size():
			if names[k] != "Big tree" and names[k] != "Shade herb":
				continue
			var l := Label.new()
			l.text = "\u25a0 %s (%d)" % [names[k], by.get(k + 1, 0)]
			l.add_theme_color_override("font_color", COLS[k])
			l.add_theme_font_size_override("font_size", 18)
			row.add_child(l)
	for k in 3:
		var f0 := 40 + k * 30
		if frame == f0 and spots.size() > k:
			lab._target = spots[k] + Vector3(0, 0.3, 0)
			lab._dist = 11.0
			lab._pitch = -0.25
			lab._yaw = 2.1 * k
			lab.view.redraw_now()
		if frame == f0 + 20:
			_shot("density_side_%d.png" % (k + 1))
	if frame == 140:
		lab._target = Vector3(w.size.x * 0.5, 0, w.size.y * 0.5)
		lab._dist = 35.0
		lab._target = spots[0]
		lab._pitch = -0.35
		lab.view.redraw_now()
	if frame == 160:
		_shot("density_overview.png")
		quit()
	return false

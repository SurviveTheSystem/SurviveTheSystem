extends SceneTree
## Sun grass alone, 20 m world. CASE: name|gpu 0/1|rule=value,...
var frame := 0
func grass() -> PackedFloat32Array:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("user://evo_designs/sun_grass.json"))
	var out := PackedFloat32Array()
	if OS.get_environment("CASE").contains("seed"):       # a dormant seed first (as heavy as the seedling)
		var z: Dictionary = d.life_stages[0].duplicate()
		z["dormant"] = 1.0
		z["stage_time"] = 5.0
		d.life_stages.push_front(z)
	for st in d.life_stages:
		out.append_array(EvoGenome.make(st))
	return out
func _process(_d: float) -> bool:
	frame += 1
	if frame != 2:
		return false
	var a := OS.get_environment("CASE").split("|")
	var gpu := a[1] == "1"
	var S := 20.0
	var w := EvoWorld.new(5, Vector2(S, S))
	w.rules["mutation_scale"] = 0.0
	w.rules["stage_mutation"] = 0.0
	for kv in a[2].split(",", false):
		w.rules[kv.split("=")[0]] = float(kv.split("=")[1])
	var g := grass()
	print("F ", a[0], " stages ", EvoGenome.stage_count(g))
	for k in 60:
		w.place(g, Vector3(w.rng.randf() * S, 0, w.rng.randf() * S), 1, 0.0, 1)
	if gpu:
		w.use_gpu(true)
	var t0 := Time.get_ticks_msec()
	var next := 100.0
	while w.time < 400.0 and Time.get_ticks_msec() - t0 < 55000:
		w.step(0.1)
		if w.time >= next:
			next += 100.0
			if gpu:
				w.use_gpu(false)
			report(w, a[0], S)
			if gpu:
				w.use_gpu(true)
	print("F ", a[0], " end at ", int(w.time), " s, deaths ", w.deaths)
	quit()
	return true
func report(w: EvoWorld, name: String, S: float) -> void:
	var p := w.pop
	var n := [0, 0, 0, 0]
	var bad := 0
	var cells := {}
	var ids := []
	for i in p.count:
		if p.state[i] != EvoPopulation.ALIVE: continue
		n[p.stage[i]] += 1
		var c := int(p.pos[i].x) + 100 * int(p.pos[i].z)
		cells[c] = cells.get(c, 0) + 1
		ids.append(i)
	var hits := 0
	for x in ids.size():
		var bx := w.body_of(ids[x])
		for y in range(x + 1, ids.size()):
			var dx: float = p.pos[ids[x]].x - p.pos[ids[y]].x
			dx -= S * roundf(dx / S)
			if absf(dx) > 1.0: continue
			var dz: float = p.pos[ids[x]].z - p.pos[ids[y]].z
			dz -= S * roundf(dz / S)
			if absf(dz) > 1.0: continue
			if p.tier[ids[x]] == 0 and p.tier[ids[y]] == 0 and EvoLight.solid_hit(w.adult_of(ids[x]), w.adult_of(ids[y]), (dx * dx + dz * dz) * 1.0002, false, true, w.rules.core_share, w.rules.size_step, w.rules.top_thickness):
				bad += 1
			if p.tier[ids[x]] == 2 or p.tier[ids[y]] == 2: continue
			if EvoLight.solid_hit(bx, w.body_of(ids[y]), (dx * dx + dz * dz) * 1.0002, false, true, w.rules.core_share, w.rules.size_step, w.rules.top_thickness):
				hits += 1
	var most := 0
	for c in cells: most = maxi(most, cells[c])
	print("F %s %d s: stage 1/2/3 %s, mean %.1f per m2, most in a cell %d, solid overlaps %d, adult overlaps %d" % [name, int(w.time), n, ids.size() / (S * S), most, hits, bad])

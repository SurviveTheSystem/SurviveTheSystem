extends SceneTree
## GPU contact grids (parallel, fused scan): read back and checked against the agents.
var f := 0
var fails := 0
func ok(c: bool, what: String) -> void:
	print(("PASS " if c else "FAIL ") + what)
	fails += 0 if c else 1
func check(w: EvoWorld, which: int, label: String) -> void:
	var e: EvoGpu = w.engine
	var gw := e._mg if which == 0 else e._sg
	var cells := gw.x * gw.y
	var st := e._read("mgs" if which == 0 else "sgs").to_int32_array()
	var it := e._read("mgi" if which == 0 else "sgi").to_int32_array()
	var cell: float = w.grid_movers.cell if which == 0 else w.grid_still.cell
	e.pull_all(w)
	var mono := true
	for c in cells:
		mono = mono and st[c + 1] >= st[c]
	var want := 0
	for i in w.pop.count:
		var s := w.pop.state[i]
		var t := w.pop.tier[i]
		if (which == 0 and s == EvoPopulation.ALIVE and t == 1) or (which == 1 and (s == EvoPopulation.CORPSE or (s == EvoPopulation.ALIVE and t == 0))):
			want += 1
	var seen := {}
	var wrong := 0
	for c in cells:
		for k in range(st[c], st[c + 1]):
			var i := it[k]
			seen[i] = seen.get(i, 0) + 1
			var p := w.pop.pos[i]
			var pc := clampi(int(p.x / cell), 0, gw.x - 1) + gw.x * clampi(int(p.z / cell), 0, gw.y - 1)
			if pc != c and which == 1 and w.pop.born[i] < w.tick and w.pop.state[i] != EvoPopulation.FREE:
				wrong += 1                        # (born this step: in a slot freed after the grid was built)
	var dup := 0
	for i in seen:
		dup += 1 if seen[i] > 1 else 0
	print("  %s: %d cells, total %d, alive now %d, listed %d, twice %d, in another cell %d" % [label, cells, st[cells], want, seen.size(), dup, wrong])
	ok(mono and dup == 0 and st[cells] == seen.size(), label + ": starts in order, each listed once, total right")
	if which == 1:
		ok(wrong == 0 and absi(seen.size() - want) <= want / 50 + 2, label + ": every plant in its own cell")
	else:
		ok(absi(seen.size() - want) <= want / 10 + 2, label + ": the movers listed")
func _process(_d: float) -> bool:
	f += 1
	if f != 2:
		return false
	var S := float(OS.get_environment("SIZE")) if OS.get_environment("SIZE") != "" else 300.0
	var w := EvoWorld.new(9, Vector2(S, S))
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	var plant := EvoGenome.make({"max_size": 0.5, "width": 0.5, "light_opt": 1.0, "photo": 1.0, "seeds": 1, "aging": 0.01})
	var animal := EvoGenome.make(EvoDesigns.PLAYER)
	for k in 6000:
		w.place(plant, Vector3(rng.randf() * S, 0, rng.randf() * S), 1)
	for k in 400:
		w.place(animal, Vector3(rng.randf() * S, 0, rng.randf() * S), 1)
	print("solid ", w.solid, " gpu: '", w.use_gpu(true), "'")
	for k in 7:
		w.step(1.0 / 30.0)
	check(w, 0, "movers grid")
	check(w, 1, "plants grid")
	w.use_gpu(true)
	for k in 30:
		w.step(1.0 / 30.0)
	check(w, 1, "plants grid, 30 steps on")
	print("DONE, failures: %d" % fails)
	quit()
	return false

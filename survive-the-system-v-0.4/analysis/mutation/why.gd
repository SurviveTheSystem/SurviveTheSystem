extends SceneTree
func _init() -> void:
	var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
	var w := EvoWorld.new(1, Vector2(8, 8))
	for c in [["s1 linked", [0.51, 0.58, 0.6, 0.58]], ["s1 one", [0.53, 1.04, 1.01, 1.02]], ["s1 old", [0.44, 1.08, 0.82, 0.87]],
			["s2 linked", [0.49, 0.64, 0.63, 0.75]], ["s2 one", [0.56, 0.86, 1.0, 1.0]], ["s2 old", [0.46, 1.03, 0.8, 0.87]],
			["s1b linked", [0.48, 0.6, 0.55, 0.6]], ["s1b one", [0.55, 1.04, 0.94, 0.92]], ["s1b old", [0.45, 1.11, 1.01, 1.07]],
			["only seedling .5", [0.5, 1.0, 1.0, 1.0]], ["seedling+2", [0.5, 0.6, 1.0, 1.0]], ["all .6 but adult 1", [0.5, 0.6, 0.6, 1.0]], ["all", [0.5, 0.6, 0.6, 0.6]]]:
		var st: Array = SP.stages()["Big tree"].duplicate(true)
		st[3]["aging"] = 0.05
		for s in 4: st[s]["light_opt"] = c[1][s]
		var lf := EvoCosts.life(EvoGenome.make({"life_stages": st}), w.rules, {"light": 0.4}, 0.25, 1500.0)
		var ti := []
		for b in lf.stage_budgets: ti.append(int(b.time))
		print("B %-20s time per stage %s  masses %s  offspring %d  %s" % [c[0], ti, Array(lf.stage_masses).map(func(x): return snappedf(x, 0.01)), lf.offspring, lf.end])
	quit()

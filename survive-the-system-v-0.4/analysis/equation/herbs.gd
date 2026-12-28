extends SceneTree
func _init() -> void:
	var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
	var rules := EvoWorld.new(1, Vector2(10, 10)).rules
	var st: Dictionary = SP.stages()
	var show := func(n: String, stages: Array, lights: Array) -> void:
		var g := EvoGenome.make({"life_stages": stages})
		var o := n.rpad(34)
		for l in lights:
			var v := EvoEquation.one_life(g, rules, l, 30000.0)
			o += " | light %.2f: T %4.0f B %.3f L %4.0f r %.4f" % [l, v.T, v.B, v.L, EvoEquation.growth(v.B, v.T, v.L) if v.B > 0 else 0.0]
		print("H ", o)
	show.call("Shade-sun bush", st["Shade-sun bush"], [0.3, 0.45, 0.6])
	show.call("Sun bush", st["Sun bush"], [0.7, 1.0])
	show.call("Fast sun herb", st["Fast sun herb"], [1.0])
	var L := [0.14, 0.22, 0.3]
	show.call("herb now", st["Shade herb"], L)
	var vars := {
		"growth .6": [{"growth": 0.6}, {"growth": 0.6}],
		"stage_time 3": [{"stage_time": 3.0}, {}],
		"width .75": [{}, {"width": 0.75}],
		"width .75, seedling .25 high": [{"max_size": 0.25}, {"width": 0.75}],
		"seedling .25 high": [{"max_size": 0.25}, {}],
		"seedling .25 x .25": [{"max_size": 0.25, "width": 0.25}, {}],
		"adult light .2": [{}, {"light_opt": 0.2}],
		"all: .25 high, w .75, g .6, t 3": [{"max_size": 0.25, "growth": 0.6, "stage_time": 3.0}, {"width": 0.75, "growth": 0.6}],
		"all + adult light .2": [{"max_size": 0.25, "growth": 0.6, "stage_time": 3.0}, {"width": 0.75, "growth": 0.6, "light_opt": 0.2}],
		"all, wide 1.0 + light .2": [{"max_size": 0.25, "growth": 0.6, "stage_time": 3.0}, {"growth": 0.6, "light_opt": 0.2}],
	}
	for n in vars:
		var b: Array = SP.stages()["Shade herb"]
		for k in 2: b[k].merge(vars[n][k], true)
		show.call(n, b, L)
	quit()

extends SceneTree
func _init() -> void:
	var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
	var rules := EvoWorld.new(1, Vector2(10, 10)).rules
	for line in OS.get_environment("CASES").split(";"):
		var a := line.split("|")
		var names := a[0].split(",")
		var ds := []
		for n in names: ds.append(SP.genome(n))
		var t0 := Time.get_ticks_msec()
		var m := EvoMix.new()
		m.setup(ds, rules, {"D": float(a[1])})
		var r := m.settle()
		var o := "%s D %s (%d ms, %d steps): " % [a[0], a[1], Time.get_ticks_msec() - t0, r.t.size()]
		for i in names.size():
			var am := m.among(i, r.end)
			o += " | %s N %.4f r %.4f K %.4f w %.4f rare %.4f %s" % [names[i], r.end[i], am.r, am.K, am.w, r.rare_rate[i], "STAYS" if r.stays[i] else "lost"]
		print(o)
	quit()

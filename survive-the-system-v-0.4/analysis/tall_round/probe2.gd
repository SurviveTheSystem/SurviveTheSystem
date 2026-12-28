extends SceneTree
## 0_tall as saved, and stretched, under plant_test: its energy and its life alone (the Designer's life()).
func _init() -> void:
	var pre := EvoPresets.load_preset("plant_test")
	var w := EvoWorld.new(1, Vector2(20, 20))
	w.apply_config(pre.world)
	var G := EvoRegistry.gene_count()
	var tall: PackedFloat32Array = EvoDesigns.all()["0_tall"]
	var set_g := func(g: PackedFloat32Array, id: String, v: float, all: bool) -> void:
		for s in EvoGenome.stage_count(g):
			if all or s == EvoGenome.stage_count(g) - 1: g[s * G + EvoRegistry.index_of(id)] = v
	for c in [[4,5,1,.5,.8,1],[4,5,.5,.5,.8,1],[4,5,1,.5,.8,.7],[4,5,1,.5,.8,.5],[6,5,1,.5,.8,1],[8,5,1,.5,.8,1],[6,5,1,1,.8,1],[8,5,1,1,.8,1],[10,5,1,1,.8,1],[8,10,1,1,.8,1],[10,10,1,1,.8,1],[10,10,1,1,1,1],[10,5,1,1,1,1],[10,15,1,1,.8,1],[10,20,1,1,.8,1]]:
		var g := tall.duplicate()
		set_g.call(g, "max_size", c[0], false); set_g.call(g, "width", c[1], false)
		set_g.call(g, "specialisation", c[2], true); set_g.call(g, "age_speed", c[3], true); set_g.call(g, "photo", c[4], true)
		var n := EvoGenome.stage_count(g)
		var e := EvoCosts.energy(g, w.rules, {"light": c[5], "stage": n - 1})
		var l := EvoCosts.life(g, w.rules, {"light": c[5]}, 0.25, 2500.0)
		print("P H %s W %s spec %s age %s photo %s light %s: in %.1f shape %.1f out %.1f net %.1f | adult at %s first seeds %s offspring %s lived %s end %s" % [c[0], c[1], c[2], c[3], c[4], c[5], e["in"], e["side"], e["out"], e["net"], l.adult_at, l.first_breed, l.offspring, l.lived, l.end])
	for a in [0.1, 0.5, 1.0]:
		for ph in [0.8, 1.0]:
			for sp in [0.5, 1.0]:
				var t := ""
				for W in [1.0, 3.0, 5.0, 10.0, 20.0, 30.0]:
					var top := 0.0
					for k in range(1, 121):
						var g := tall.duplicate()
						set_g.call(g, "max_size", k * .25, false); set_g.call(g, "width", W, false)
						set_g.call(g, "specialisation", sp, true); set_g.call(g, "age_speed", a, true); set_g.call(g, "photo", ph, true)
						if EvoCosts.energy(g, w.rules, {"light": 1.0, "stage": 2})["net"] > 0.0: top = k * .25
					t += "  W%d: %.2f" % [W, top]
				print("P ceiling (m) age %s photo %s spec %s%s" % [a, ph, sp, t])
	quit()

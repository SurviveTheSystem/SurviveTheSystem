extends SceneTree
## What could live at each height under plant_test, and with a wider shape rule: the adult's net energy
## alone in full sun (best width), and whether such a plant alone makes seeds in its life.
func gen(H: float, W: float, sp: float, lo: float, young: Array) -> PackedFloat32Array:
	var st := []
	for y in young: st.append({"max_size": y[0], "width": y[1], "seeds": 0, "growth": 0.5})
	st.append({"max_size": H, "width": W, "seeds": 1, "growth": 0.2})
	for s in st: s.merge({"photo": 0.8, "uptake": 0.6, "light_opt": lo, "specialisation": sp, "age_speed": 0.1, "stage_time": 20.0, "litter": 2})
	return EvoGenome.make({"life_stages": st})
func _init() -> void:
	var pre := EvoPresets.load_preset("plant_test")
	print("P preset ", pre.saved)
	var first := true
	for k in [0.455, 0.2, 0.1, 0.05]:
		var w := EvoWorld.new(1, Vector2(20, 20))
		w.apply_config(pre.world)
		w.rules["shape_strictness"] = k
		for sp in [0.5, 1.0]:
			for H in [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0, 15.0]:
				var b := -INF
				var bw := 0.0
				var lohi := []
				for q in range(1, 121):
					var W := q * 0.25
					var e: float = EvoCosts.energy(gen(H, W, sp, 1.0, []), w.rules, {"light": 1.0})["net"]
					if e > 0.0: lohi.append(W)
					if e > b:
						b = e
						bw = W
				var t := ""
				if not lohi.is_empty():
					for W in [lohi[0], 5.0, 10.0]:
						if W < lohi[0]: continue
						var l := EvoCosts.life(gen(H, W, sp, 1.0, [[0.5, 0.5], [1.5, 1.5]]), w.rules, {"light": 1.0})
						if first:
							print("P life keys ", l.keys())
							first = false
						t += " | W %.2f: births %s ends %s" % [W, l.get("births", "?"), l.get("end", l.get("cause", "?"))]
				print("P strict %.3f spec %.1f H %4.1f best net %8.2f at W %5.2f lives at W %s%s" % [k, sp, H, b, bw, "%.2f..%.2f" % [lohi[0], lohi[-1]] if lohi else "none", t])
	quit()

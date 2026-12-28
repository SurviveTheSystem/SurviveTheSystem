extends SceneTree
## Which tall designs (0_tall stretched, full sun, specialisation 1) net energy, and which also grow up and seed.
func _init() -> void:
	var pre := EvoPresets.load_preset("plant_test")
	var w := EvoWorld.new(1, Vector2(20, 20))
	w.apply_config(pre.world)
	w.rules["shape_height"] = 0.9
	w.rules["shape_slope"] = 0.8
	var G := EvoRegistry.gene_count()
	var tall: PackedFloat32Array = EvoDesigns.all()["0_tall"]
	for ph in [0.8, 1.0]:
		for H in [6.0, 8.0, 10.0, 12.0]:
			var net := 0
			var ok := 0
			var n := 0
			var best := [0, ""]
			for W in [3.0, 5.0, 8.0, 12.0, 20.0, 30.0]:
				for a in [0.3, 0.5, 0.7, 0.8, 0.9, 1.0]:
					for gr in [0.2, 0.5, 1.0]:
						var g := tall.duplicate()
						for s in 3:
							for kv in [["photo", ph], ["age_speed", a], ["growth", gr], ["specialisation", 1.0], ["uptake", 1.0]]:
								g[s * G + EvoRegistry.index_of(kv[0])] = kv[1]
						g[2 * G + EvoRegistry.index_of("max_size")] = H
						g[2 * G + EvoRegistry.index_of("width")] = W
						n += 1
						if EvoCosts.energy(g, w.rules, {"light": 1.0, "stage": 2})["net"] <= 0.0: continue
						net += 1
						var l := EvoCosts.life(g, w.rules, {"light": 1.0}, 0.5, 1500.0)
						if l.offspring > 0:
							ok += 1
							if l.offspring > best[0]: best = [l.offspring, "W %s age %s growth %s adult at %s of %s s" % [W, a, gr, l.adult_at, l.lived]]
			print("P photo %s H %s: %d designs, %d net energy, %d also seed. best %s" % [ph, H, n, net, ok, best])
	quit()

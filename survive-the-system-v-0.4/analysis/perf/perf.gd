extends SceneTree
## One performance run, in the lab (drawn, as the user sees it): ENGINE cpu|gpu, SIZE (m),
## N plants (immortal, no seeds: the count stays N), on a grid. Warm up WARM s, then measure
## MEAS s of wall time: frames per second, simulated s per wall s, frame time peaks.
## Safety: stops (SAFE_ABORT) when the memory still available falls under MIN_FREE_MB.
## Prints one line "RESULT {json}".

const MIN_FREE_MB := 400.0
var frame := 0
var lab: Node
var w: EvoWorld
var phase := "boot"
var t_phase := 0
var times := PackedFloat32Array()
var last_us := 0
var sim0 := 0.0
var steps0 := 0
var res := {}
var mem0 := 0.0

func free_mb() -> float:
	var m := OS.get_memory_info()
	return float(m.get("free", 0)) / 1048576.0

func env_f(k: String, d: float) -> float:
	return float(OS.get_environment(k)) if OS.get_environment(k) != "" else d

func finish(extra := {}) -> void:
	res.merge(extra, true)
	print("RESULT ", JSON.stringify(res))
	quit()

func _process(_d: float) -> bool:
	frame += 1
	var now := Time.get_ticks_usec()
	if phase == "boot":
		if frame == 2:
			root.size = Vector2i(1280, 720)
			lab = load("res://evo/scenes/evo_lab.tscn").instantiate()
			root.add_child(lab)
		if frame == 15:
			var engine := OS.get_environment("ENGINE")
			var S := env_f("SIZE", 100.0)
			var N := int(env_f("N", 1000.0))
			res = {"engine": engine, "size": S, "n": N}
			mem0 = free_mb()
			res["free_mb_start"] = roundi(mem0)
			if mem0 < MIN_FREE_MB + 500.0:
				finish({"error": "SAFE_ABORT not enough free memory at start"})
				return true
			lab.runner.paused = true
			for k in range(lab.runner.worlds.size() - 1, -1, -1):
				lab.runner.worlds.remove_at(k)
			w = EvoWorld.new(7, Vector2(S, S))
			w.name = "perf"
			w.rules["mutation_scale"] = 0.0
			w.rules["light_layer"] = env_f("LH", 1.0)
			res["light_layer"] = env_f("LH", 1.0)
			var g := EvoGenome.make({"max_size": 0.5, "width": 0.5, "light_opt": 1.0, "photo": 1.0, "uptake": 0.6,
					"seeds": 0, "aging": 0.0, "mobility": 0.0, "flight": 0.0, "bite": 0.0})
			var side := int(ceil(sqrt(float(N))))
			var sp := S / side
			var t0 := Time.get_ticks_msec()
			w.solid = false                       # (placed on a grid: no room check, quicker)
			var placed := 0
			for a in side:
				for b in side:
					if placed >= N:
						break
					w.place(g, Vector3((a + 0.5) * sp, 0, (b + 0.5) * sp), 1, 0.0, 1)
					placed += 1
				if placed % 50000 < side and free_mb() < MIN_FREE_MB:
					finish({"error": "SAFE_ABORT memory while placing", "placed": placed})
					return true
			res["place_s"] = (Time.get_ticks_msec() - t0) / 1000.0
			res["spacing_m"] = sp
			lab.runner.worlds.append(w)
			lab.runner.worlds_changed.emit()
			lab._show_world(lab.runner.worlds.size() - 1)
			if engine == "gpu":
				var e := w.use_gpu(true)
				if e != "":
					finish({"error": "no gpu: " + e})
					return true
			lab._target = Vector3(S * 0.5, 0, S * 0.5)
			lab._dist = minf(S * 0.7, 120.0)
			lab.runner.paused = false
			phase = "warm"
			t_phase = now
			res["alive"] = w.pop.count
		return false
	var dt_ms := (now - last_us) / 1000.0
	last_us = now
	if free_mb() < MIN_FREE_MB:
		finish({"error": "SAFE_ABORT memory while running", "free_mb": roundi(free_mb())})
		return true
	if phase == "warm" and now - t_phase > int(env_f("WARM", 4.0) * 1e6):
		phase = "meas"
		t_phase = now
		sim0 = w.time
		steps0 = w.tick
		times.clear()
		return false
	if phase == "meas":
		times.append(dt_ms)
		if now - t_phase > int(env_f("MEAS", 8.0) * 1e6):
			var wall := (now - t_phase) / 1e6
			var s := times.duplicate()
			s.sort()
			var med := s[s.size() / 2]
			var spikes := 0
			var at := []
			for k in times.size():
				if times[k] > 3.0 * med:
					spikes += 1
					if at.size() < 12:
						at.append(k)
			res["spike_frames"] = at
			finish({"fps": times.size() / wall, "speed": (w.time - sim0) / wall, "steps_per_s": (w.tick - steps0) / wall,
					"frame_med_ms": med, "frame_p99_ms": s[int(s.size() * 0.99)], "frame_max_ms": s[s.size() - 1],
					"spikes_3x": spikes, "step_ms": w.step_ms, "free_mb_end": roundi(free_mb()),
					"used_mb": roundi(mem0 - free_mb())})
			return true
	return false

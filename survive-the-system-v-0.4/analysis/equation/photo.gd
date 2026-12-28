extends SceneTree
## Photos of a snapshot (long.gd). env ID: the seed, OUT: file prefix.
const COLS := [Color(0.12, 0.38, 0.16), Color(0.2, 0.75, 0.8), Color(1.0, 0.3, 0.95), Color(1.0, 0.85, 0.2), Color(0.95, 0.45, 0.15)]
var SP = load("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/plants/species.gd")
var title := Label.new()
var lab: Node
func shot(n: String, text: String, at: Vector3, dist: float, pitch: float, yaw: float) -> void:
	title.text = text
	lab._target = at
	lab._dist = dist
	lab._pitch = pitch
	lab._yaw = yaw
	for k in 90: await process_frame
	var w: EvoWorld = lab.view.world
	var hid := []
	if n.begins_with("side"):                        # what stands right before the camera
		var cam := root.get_camera_3d().global_position
		cam.y = 0.0
		for i in w.pop.count:
			if w.pop.state[i] == EvoPopulation.ALIVE and cam.distance_to(w.pop.pos[i]) < 7.0:
				hid.append(i)
				w.pop.state[i] = EvoPopulation.FREE
	lab.view.redraw_now()
	for k in 15: await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(OS.get_environment("OUT") + n)
	for i in hid: w.pop.state[i] = EvoPopulation.ALIVE
	print("P saved ", n)
func _initialize() -> void:
	root.size = Vector2i(1600, 900)
	lab = load("res://evo/scenes/evo_lab.tscn").instantiate()
	root.add_child(lab)
	for k in 20: await process_frame
	lab.runner.paused = true
	var d: Dictionary = FileAccess.open("C:/Users/iib21/AppData/Local/Temp/claude/s/213916441782/scratchpad/eq/snap_%s.bin" % OS.get_environment("ID"), FileAccess.READ).get_var()
	var w := EvoWorld.new(1, Vector2(40, 40))
	w.name = "Five"
	lab.runner.worlds.append(w)
	lab.runner.worlds_changed.emit()
	for k in d:
		if k != "time" and k in w.pop:
			var v = w.pop.get(k)
			if v is Array: v.assign(d[k])
			else: w.pop.set(k, d[k])
	w.time = d.time
	lab._show_world(lab.runner.worlds.size() - 1)
	var names: Array = SP.stages().keys()
	var by := [0, 0, 0, 0, 0]
	var dens := []
	for i in w.pop.count:
		if w.pop.state[i] == EvoPopulation.ALIVE: by[w.pop.lineage[i] - 1] += 1
	var S := 40.0
	for x in range(7, int(S) - 6, 2):                # herbs within 4 m, all over (not at the edges)
		for z in range(7, int(S) - 6, 2):
			var p := Vector3(x, 0, z)
			var n := 0
			for i in w.pop.count:
				if w.pop.state[i] == EvoPopulation.ALIVE and w.pop.lineage[i] == 3 and p.distance_to(w.pop.pos[i]) < 4.0: n += 1
			dens.append([n, p])
	dens.sort_custom(func(a, b): return a[0] < b[0])
	print("P t ", d.time, " ", by, " herbs within 4 m: min ", dens[0][0], " median ", dens[dens.size() / 2][0], " max ", dens[-1][0])
	var v = lab.view
	v.plant_shape = 1
	v.body_scale = 1.0
	v.set_color_scheme(1, {"colours": {1: 0, 2: 1, 3: 2, 4: 3, 5: 4}}, COLS)
	for ch in lab.get_children():
		if ch is CanvasLayer: ch.visible = false
	var cl := CanvasLayer.new()
	cl.layer = 100
	root.add_child(cl)
	var bg := PanelContainer.new()
	bg.position = Vector2(20, 20)
	cl.add_child(bg)
	var box := VBoxContainer.new()
	bg.add_child(box)
	title.add_theme_font_size_override("font_size", 20)
	box.add_child(title)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	box.add_child(row)
	for k in 5:
		var l := Label.new()
		l.text = "■ %s (%d)" % [names[k] + (" A" if k == 2 else ""), by[k]]
		l.add_theme_color_override("font_color", COLS[k].lightened(0.25) if k == 0 else COLS[k])
		l.add_theme_font_size_override("font_size", 18)
		row.add_child(l)
	var t := "Seed %s, %d s: " % [OS.get_environment("ID"), int(d.time)]
	var mid := Vector3(S / 2, 0, S / 2)
	await shot("above.png", t + "whole world from above (40 x 40 m; grey: dead)", mid, 34.0, -1.55, 0.0)
	await shot("overview.png", t + "whole world", mid, 34.0, -0.55, 0.6)
	var m: Array = dens[dens.size() / 2]
	await shot("side_typical.png", t + "typical spot (%d shade herbs within 4 m; plants right before the camera hidden)" % m[0], m[1] + Vector3(0, 0.5, 0), 13.0, -0.4, 0.6)
	await shot("side_dense.png", t + "densest spot (%d shade herbs within 4 m; plants right before the camera hidden)" % dens[-1][0], dens[-1][1] + Vector3(0, 0.5, 0), 13.0, -0.4, 0.6)
	for i in w.pop.count:                            # the ground layer alone: trees and bushes over 1.5 m hidden
		if w.pop.state[i] == EvoPopulation.ALIVE and w.pop.body_of(i)[3] > 1.5: w.pop.state[i] = EvoPopulation.FREE
	await shot("ground.png", t + "from above, plants over 1.5 m hidden", mid, 34.0, -1.55, 0.0)
	quit()

class_name EvoRuns
extends PanelContainer
## Replicate runs (EvoBatch): N worlds set up like the shown one (size, rules, timing,
## perturbations), each sown as the Strategies panel is set (or with the same strategies as
## the shown world), `at once` of them running together (1: in sequence). Each stops at its
## stop condition; its result goes into the table, its world is removed (memory freed) and
## the next run starts. Results: how often each strategy survives, and a CSV file.

var runner: EvoRunner
var world: EvoWorld                            # the shown world: the template
var strategies: EvoStrategies                  # its sowing settings: the plan
var batch := EvoBatch.new()

var _runs := SpinBox.new()
var _at_once := SpinBox.new()
var _seed := SpinBox.new()
var _same := CheckBox.new()
var _gpu := CheckBox.new()
var _stop_time := CheckBox.new()
var _max_time := SpinBox.new()
var _stop_left := CheckBox.new()
var _max_left := SpinBox.new()
var _stop_stable := CheckBox.new()
var _stable_time := SpinBox.new()
var _start := Button.new()
var _status := Label.new()
var _table := GridContainer.new()
var _survival := Label.new()
var _saved := Label.new()
var _timer := 0.0


func _ready() -> void:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(450, 560)
	add_child(scroll)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 8)
	scroll.add_child(col)
	col.add_child(_title("Replicate runs"))
	var help := _dim("Runs set up like the shown world (its size, rules, timing and " +
			"perturbations), each sown as the Strategies panel is set, each with its own seed. " +
			"When a run meets a stop condition its result is kept below, its world removed, and " +
			"the next run starts. Your own worlds keep running beside them.")
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(help)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 10)
	col.add_child(g)
	_spin(g, "Runs", _runs, 1, 1000, 1, 10, "How many runs in all")
	_spin(g, "At once", _at_once, 1, 64, 1, maxi(OS.get_processor_count() - 1, 1),
			"How many run together. 1: one after the other (in sequence). Each CPU run takes " +
			"a thread: more than the CPU's threads only makes each slower")
	_spin(g, "First seed", _seed, 1, 1000000, 1, 1, "Run k gets seed first + k - 1 (the same seed: the same run again)")
	_same.text = "Same strategies in every run (the ones sown in the shown world)"
	_same.tooltip_text = ("On: every run gets the shown world's strategies (new places): which " +
			"of them survive, how often. Off: each run draws its own, as the Strategies panel is set")
	col.add_child(_same)
	_gpu.text = "On the GPU"
	_gpu.tooltip_text = "Runs on the GPU engine (they take turns on the main thread); off: one CPU thread each"
	col.add_child(_gpu)
	col.add_child(_title("Stop a run when"))
	var s := GridContainer.new()
	s.columns = 3
	s.add_theme_constant_override("h_separation", 8)
	col.add_child(s)
	_cond(s, _stop_time, "time reaches", _max_time, 10, 10000000, 1, 20000, "s", true)
	_cond(s, _stop_left, "strategies left ≤", _max_left, 0, 1000, 1, 1, "", true)
	_cond(s, _stop_stable, "no strategy lost for", _stable_time, 10, 1000000, 1, 5000, "s", false)
	col.add_child(_dim("(and always when nothing is left)"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	col.add_child(row)
	_start.text = "Start runs"
	_start.pressed.connect(_toggle)
	row.add_child(_start)
	var save := Button.new()
	save.text = "Save CSV"
	save.tooltip_text = ("The results, one row per run (survivors, gene means now and sown), and " +
			"next to it the settings the runs used (_settings.json: loadable as a preset)")
	save.pressed.connect(func():
		var path := batch.save_csv()
		_saved.text = ("Saved: %s (and its _settings.json)" % path) if path != "" else "Could not save the file.")
	row.add_child(save)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 12)
	col.add_child(_status)
	_saved.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_saved.add_theme_font_size_override("font_size", 11)
	_saved.add_theme_color_override("font_color", EvoTheme.DIM)
	col.add_child(_saved)
	col.add_child(_title("Survivors over the runs"))
	_survival.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_survival.add_theme_font_size_override("font_size", 12)
	col.add_child(_survival)
	col.add_child(_title("Runs"))
	_table.columns = 5
	_table.add_theme_constant_override("h_separation", 10)
	col.add_child(_table)
	batch.changed.connect(_show)
	_show()


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 0.5
	if batch.running:
		batch.tick()
		if is_visible_in_tree():
			_show_status()


func _toggle() -> void:
	if batch.running:
		batch.stop()
		return
	if world == null or strategies == null:
		return
	runner.sync()
	batch.runner = runner
	batch.template = world
	batch.plan = strategies.sow_plan()
	batch.settings = EvoPresets.capture(world, strategies, runner.dt)
	batch.settings["runs"] = {"runs": int(_runs.value), "at_once": int(_at_once.value),
			"first_seed": int(_seed.value), "same_strategies": _same.button_pressed, "gpu": _gpu.button_pressed,
			"stop": {"time": [_stop_time.button_pressed, _max_time.value],
				"left": [_stop_left.button_pressed, int(_max_left.value)],
				"stable": [_stop_stable.button_pressed, _stable_time.value]}}
	if _same.button_pressed:
		if world.strategies.is_empty():
			_status.text = "The shown world has no strategies sown: sow some first, or untick \"Same strategies\"."
			return
		var keys := world.strategies.keys()
		keys.sort()
		var gs: Array = []
		for ln in keys:
			gs.append({"name": world.strategies[ln]["name"], "genome": world.strategies[ln]["genome"]})
		batch.plan["genomes"] = gs
	batch.runs = int(_runs.value)
	batch.at_once = int(_at_once.value)
	batch.first_seed = int(_seed.value)
	batch.gpu = _gpu.button_pressed
	batch.stop_time = _stop_time.button_pressed
	batch.max_time = _max_time.value
	batch.stop_left = _stop_left.button_pressed
	batch.max_left = int(_max_left.value)
	batch.stop_stable = _stop_stable.button_pressed
	batch.stable_time = _stable_time.value
	batch.start()


func _show() -> void:
	_start.text = "Stop runs" if batch.running else "Start runs"
	_show_status()
	for c in _table.get_children():
		c.queue_free()
	if batch.results.is_empty():
		_survival.text = "No run finished yet."
		return
	for h in ["run", "seed", "time", "stopped", "left (share of biomass)"]:
		_table.add_child(_dim(h, 11))
	for k in range(batch.results.size() - 1, -1, -1):
		var r: Dictionary = batch.results[k]
		_table.add_child(_cell(str(r.run)))
		_table.add_child(_cell(str(r.seed)))
		_table.add_child(_cell("%d s" % int(r.time)))
		_table.add_child(_cell(r.reason))
		_table.add_child(_cell(_left_text(r)))
	var surv := batch.survival()
	var parts := PackedStringArray()
	for sv in surv.slice(0, 12):
		parts.append("%s: %d of %d runs (%d%% of the biomass there)" % [sv[0], sv[1], batch.results.size(),
				roundi(100.0 * sv[2])])
	_survival.text = ("\n".join(parts) if not parts.is_empty() else "Nothing survived.") + (
			"" if batch.plan.has("genomes") else
			"\n(Each run drew its own strategies: the same name is another strategy in each run.)")


func _show_status() -> void:
	var t := "%d of %d runs done" % [batch.results.size(), batch.runs]
	if batch.running:
		var parts := PackedStringArray()
		for a in batch.active:
			var w: EvoWorld = a.world
			parts.append("%s: %d s, %d strategies" % [w.name, int(w.time), EvoBatch.alive_strategies(w).size()])
		t += " · running: " + ", ".join(parts)
	elif batch.results.size() > 0:
		t += " · finished"
	_status.text = t


static func _left_text(r: Dictionary) -> String:
	var tot := 0.0
	for l in r.left:
		tot += l[2]
	var parts := PackedStringArray()
	for l in r.left.slice(0, 4):
		parts.append("%s %d%%" % [l[0], roundi(100.0 * l[2] / maxf(tot, 1e-9))])
	if r.left.size() > 4:
		parts.append("+%d" % (r.left.size() - 4))
	return ", ".join(parts) if not parts.is_empty() else "none"


func _spin(g: GridContainer, label: String, sb: SpinBox, lo: float, hi: float, step: float,
		v: float, tip: String) -> void:
	g.add_child(_dim(label, 13))
	sb.min_value = lo
	sb.max_value = hi
	sb.step = step
	sb.value = v
	sb.tooltip_text = tip
	g.add_child(sb)


func _cond(g: GridContainer, cb: CheckBox, label: String, sb: SpinBox, lo: float, hi: float,
		step: float, v: float, suffix: String, on: bool) -> void:
	cb.button_pressed = on
	g.add_child(cb)
	g.add_child(_dim(label, 13))
	sb.min_value = lo
	sb.max_value = hi
	sb.step = step
	sb.value = v
	sb.suffix = suffix
	g.add_child(sb)


func _cell(t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 12)
	return l


func _title(t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	return l


func _dim(t: String, font := 12) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", font)
	l.add_theme_color_override("font_color", EvoTheme.DIM)
	return l

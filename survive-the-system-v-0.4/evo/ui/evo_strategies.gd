class_name EvoStrategies
extends PanelContainer
## Strategy tournament: sows many random plant designs (strategies) in a world, each its
## own lineage, and shows which ones win. By default nothing mutates (every gene locked in
## that world, EvoWorld.locked): a lineage stays exactly the strategy it was sown as, so
## what is left is what wins. Ticking genes under "Evolving genes" lets only those evolve.
## Strategies that can't live are sown too: they die out (that shows where life stops).
##
## Results (every 2 s while shown): the strategies alive, ranked by biomass; a map of every
## strategy, two genes of your choice (height x crown width at first; log scales for the
## log genes), coloured by a third (shade tolerance at first), sized by its share of the
## biomass (grey: died out). Click a row or a dot: its genes, and "Open in the
## studio" (signal open_design).

signal open_design(design_name: String, genome: PackedFloat32Array)
signal open_analysis                           # the big analysis window (EvoAnalysis)
signal open_runs                               # replicate runs (EvoRuns)

## The genes a random plant gets: [id, min, max, "log" or "lin" or "int"]. Every other
## gene keeps its default (no moving, flying or biting: they stay plants).
const RANDOM_GENES := [
	["max_size", 0.5, 30.0, "log"], ["width", 0.5, 40.0, "log"], ["light_opt", 0.1, 2.5, "log"],
	["specialisation", 0.1, 1.0, "log"],
	["photo", 0.3, 1.0, "lin"], ["uptake", 0.1, 1.0, "lin"], ["growth", 0.02, 0.6, "log"],
	["litter", 1, 1000, "log"], ["age_speed", 0.0, 1.0, "lin"],
]
## What the analysis compares: those genes, and how many life stages the genome has (not a
## gene: EvoWorld.trait_index). Same rows: the range scales the differences (one stage more
## or less is over EvoWorld.CLADE_R and EvoStats.GENO_R: another clade, another group).
const TRAITS := RANDOM_GENES + [["stages", 1.0, 5.0, "lin"]]
## Shown in the ranking. Every one of TRAITS is summed per lineage (means when
## some genes evolve): any of them can be a map axis.
const SHOWN := ["max_size", "width", "light_opt", "specialisation", "litter", "growth", "age_speed", "stages"]
const HEADS := ["height", "width", "best light", "special.", "litter", "growth", "aging", "stages"]
const TOP := 14

var runner: EvoRunner
var view: EvoView                              # to colour the agents by the map's colour gene
var world: EvoWorld:                           # the shown world
	set(w):
		world = w
		_selected = -1
		_timer = 0.0

var _count := SpinBox.new()
var _seeds := SpinBox.new()
var _clear := CheckBox.new()
var _evolve := {}                              # gene id -> CheckBox (every gene: the table's, then "more genes")
var _design_ticks := {}                        # design name -> CheckBox: sown too, each its own strategy
var _design_flow := HFlowContainer.new()
var _design_warn := Label.new()                # ticked designs that can't mutate
var _more_btn := Button.new()
## Per gene of RANDOM_GENES: random (in [lo, hi]) or fixed (value). Edited in the gene table.
var _spec := {}                                # gene id -> {random, lo, hi, value}
var _spec_ui := {}                             # gene id -> [random CheckBox, lo, hi, value SpinBoxes, range HBox, value HBox]
var _summary := Label.new()
var _table := GridContainer.new()
var _map: StrategyMap
var _detail := Label.new()
var _open_btn := Button.new()
var _timer := 0.0
var _selected := -1                            # lineage
var _stats := {}                               # last lineage_summary
var _sum_idx := PackedInt32Array()             # EvoWorld.trait_index of each of TRAITS
var _axis := [OptionButton.new(), OptionButton.new(), OptionButton.new()]   # x, y, colour
var _stage := OptionButton.new()               # the life stage whose genes are shown (EvoWorld.ana_stage)
var _paint := CheckBox.new()                   # the world's agents coloured as the map


func _ready() -> void:
	for r in TRAITS:
		_sum_idx.append(EvoWorld.trait_index(r[0]))
	visibility_changed.connect(func():           # (designs saved or deleted since: listed)
		if is_visible_in_tree() and _design_flow != null:
			refresh_designs())
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(450, 560)
	add_child(scroll)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 6)
	scroll.add_child(col)

	col.add_child(_title("Sow random plants"))
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 8)
	col.add_child(grid)
	grid.add_child(_dim("Strategies"))
	_count.min_value = 0
	_count.max_value = 2000
	_count.value = 100
	_count.tooltip_text = "How many random plant designs (0: only the designs ticked below)"
	grid.add_child(_count)
	grid.add_child(_dim("Seeds each"))
	_seeds.min_value = 1
	_seeds.max_value = 500
	_seeds.value = 20
	_seeds.tooltip_text = "Seeds of each design, scattered around a random point (half the world wide)"
	grid.add_child(_seeds)
	_clear.text = "Clear the world first"
	_clear.button_pressed = true
	_clear.tooltip_text = "Remove every agent before sowing (bodies back to the soil), and start the time, the counts and the graph again from 0"
	col.add_child(_clear)

	col.add_child(_gene_table())
	col.add_child(_more_genes())
	col.add_child(_designs_box())
	var brow := HBoxContainer.new()
	col.add_child(brow)
	var b1 := Button.new()
	b1.text = "Sow in this world"
	b1.pressed.connect(func(): _sow([world]))
	brow.add_child(b1)
	var b2 := Button.new()
	b2.text = "Sow in every world"
	b2.tooltip_text = "Each world gets its own random set"
	b2.pressed.connect(func(): _sow(runner.worlds))
	brow.add_child(b2)

	col.add_child(HSeparator.new())
	var rrow := HBoxContainer.new()
	col.add_child(rrow)
	var rt := _title("Results")
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rrow.add_child(rt)
	var an := Button.new()
	an.text = "Analysis…"
	an.tooltip_text = "Which genes, and which pairs of genes, make a strategy succeed (a big window)"
	an.pressed.connect(func(): open_analysis.emit())
	rrow.add_child(an)
	var rb := Button.new()
	rb.text = "Runs…"
	rb.tooltip_text = "Replicate runs: many worlds sown like this, in parallel or in sequence, each stopped at a condition"
	rb.pressed.connect(func(): open_runs.emit())
	rrow.add_child(rb)
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 12)
	col.add_child(_summary)
	var srow := HBoxContainer.new()
	col.add_child(srow)
	srow.add_child(_dim("genes of"))
	fill_stage_menu(_stage)
	_stage.add_theme_font_size_override("font_size", 12)
	_stage.item_selected.connect(func(k: int):
		if runner != null:
			runner.set_ana_stage(k - 1)
		_refresh()
		_apply_colour())
	srow.add_child(_stage)
	var arow := HBoxContainer.new()
	col.add_child(arow)
	for a in 3:
		arow.add_child(_dim(["x", "y", "colour"][a]))
		var ob: OptionButton = _axis[a]
		for r in TRAITS:
			ob.add_item(_short(r[0]))
		ob.select([0, 1, 2][a])                    # height, width, shade tolerance
		ob.fit_to_longest_item = false
		ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ob.add_theme_font_size_override("font_size", 12)
		ob.tooltip_text = ["Gene along the bottom", "Gene up the side",
				"Gene that sets the colour (gold: low, blue: high)"][a]
		ob.item_selected.connect(func(_k):
			_map.queue_redraw()
			_apply_colour())
		arow.add_child(ob)
	_paint.text = "Colour the world by the colour gene (gold: low, blue: high, over the gene's whole range)"
	_paint.tooltip_text = ("Every living agent in the 3D view gets the map's colour for its own " +
			"value of that gene (corpses stay grey). Off: the colours of their elements")
	_paint.add_theme_font_size_override("font_size", 12)
	_paint.toggled.connect(func(_on): _apply_colour())
	col.add_child(_paint)
	_map = StrategyMap.new()
	_map.panel = self
	col.add_child(_map)
	_table.columns = 3 + HEADS.size()
	_table.add_theme_constant_override("h_separation", 8)
	_table.add_theme_constant_override("v_separation", 0)
	col.add_child(_table)
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.add_theme_font_size_override("font_size", 12)
	col.add_child(_detail)
	_open_btn.text = "Open in the studio"
	_open_btn.visible = false
	_open_btn.pressed.connect(func():
		if world != null and world.strategies.has(_selected):
			var s: Dictionary = world.strategies[_selected]
			open_design.emit(s["name"], s["genome"]))
	col.add_child(_open_btn)


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0 or runner == null or world == null or not is_visible_in_tree():
		return
	_timer = 2.0
	_refresh()


## A random plant design (genes of RANDOM_GENES, the rest default). spec (gene id ->
## {random, lo, hi, value}): a gene fixed at its value, or random in its own range.
static func random_plant(rng: RandomNumberGenerator, spec := {}) -> PackedFloat32Array:
	var over := {}
	for r in RANDOM_GENES:
		var lo: float = r[1]
		var hi: float = r[2]
		if spec.has(r[0]):
			var sp: Dictionary = spec[r[0]]
			if not sp.random:
				over[r[0]] = float(sp.value)
				continue
			lo = minf(sp.lo, sp.hi)
			hi = maxf(sp.lo, sp.hi)
		var gd: Dictionary = EvoRegistry.GENES[EvoRegistry.index_of(r[0])]   # (within the gene's own range)
		lo = clampf(lo, gd["min"], gd["max"])
		hi = clampf(hi, lo, gd["max"])
		match r[3]:
			"log":
				over[r[0]] = exp(rng.randf_range(log(lo), log(hi)))
				if gd.get("int", false):          # (litter: a whole number, drawn on a log scale)
					over[r[0]] = roundf(over[r[0]])
			"int":
				over[r[0]] = float(rng.randi_range(int(lo), int(hi)))
			_:
				over[r[0]] = rng.randf_range(lo, hi)
	return EvoGenome.make(over)


func _sow(worlds: Array) -> void:
	runner.sync()
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var plan := sow_plan()
	for w: EvoWorld in worlds:
		if _clear.button_pressed:
			w.erase_all(EvoWorld.Pick.ALL, true)
			w.restart_clock()
		w.when_ready(func(): sow_with(plan, w, rng))
	_selected = -1
	_timer = 0.0


## What a sowing does, as set in this panel now (EvoBatch keeps it for its runs):
## {count, seeds, spec, mask}; "genomes": the strategies themselves when given (the same
## ones in every world), else each sowing draws its own.
func sow_plan() -> Dictionary:
	var mask := PackedByteArray()
	mask.resize(EvoRegistry.gene_count())
	mask.fill(1)
	for id in _evolve:
		if _evolve[id].button_pressed:
			mask[EvoRegistry.index_of(id)] = 0
	var all := EvoDesigns.all()
	var ds: Array = []
	for n in _ticked_designs():
		if all.has(n):
			ds.append({"name": n, "genome": all[n]})
	return {"count": int(_count.value), "seeds": int(_seeds.value), "spec": _spec.duplicate(true),
			"mask": mask, "designs": ds}


## Sows a plan in world w (its strategies replace the old ones; the agents stay).
static func sow_with(plan: Dictionary, w: EvoWorld, rng: RandomNumberGenerator) -> void:
	var round_n: int = w.get_meta("strategy_round", 0) + 1
	w.set_meta("strategy_round", round_n)
	w.strategies.clear()
	w.set_locked(plan["mask"])
	var base := 100000 * round_n                 # lineages of this sowing
	w.reset_lineage_stats(base)                 # (births, deaths... per strategy, from 0)
	var sown := 0
	var fixed: Array = plan.get("genomes", [])
	var n: int = fixed.size() if not fixed.is_empty() else plan["count"]
	var ds: Array = plan.get("designs", []) if fixed.is_empty() else []   # (designs too; in "genomes" already)
	for k in n + ds.size():
		var g: PackedFloat32Array
		var nm: String
		if k >= n:
			g = ds[k - n]["genome"]
			nm = ds[k - n]["name"]
		else:
			g = fixed[k]["genome"] if not fixed.is_empty() else random_plant(rng, plan["spec"])
			nm = fixed[k]["name"] if not fixed.is_empty() else "S%d" % (k + 1)
		var line := base + k
		w.strategies[line] = {"name": nm, "genome": g}
		var at := Vector3(rng.randf() * w.size.x, 0.0, rng.randf() * w.size.y)
		sown += w.place(g, at, int(plan["seeds"]), maxf(w.size.x, w.size.y) * 0.25, line)
	print("%s: sowed %d strategies, %d seeds took" % [w.name, n + ds.size(), sown])


func _refresh() -> void:
	runner.sync()
	_stage.select(EvoWorld.ana_stage + 1)          # (the Analyser's menu sets it too)
	_stats = world.lineage_summary(_sum_idx)
	_clear_children(_table)
	var total := world.strategies.size()
	if total == 0:
		_summary.text = "Nothing sown in this world yet."
		_map.queue_redraw()
		return
	var alive: Array = []
	var bio := 0.0
	var plants := 0
	for ln in world.strategies:
		if _stats.has(ln):
			alive.append(ln)
			bio += _stats[ln][1]
			plants += int(_stats[ln][0])
	alive.sort_custom(func(a, b): return _stats[a][1] > _stats[b][1])
	var evolving := PackedStringArray()
	for id in _evolve:
		if _evolve[id].button_pressed:
			evolving.append(_short(id))
	_summary.text = "%s, t %d s: %d of %d strategies alive, %d plants, biomass %.0f. %s" % [
			world.name, int(world.time), alive.size(), total, plants, bio,
			("Evolving: " + ", ".join(evolving) + " (means shown).") if not evolving.is_empty()
			else "No mutation: each is exactly as sown."]
	for h in ["", "plants", "biomass"] + HEADS:
		_table.add_child(_dim(h, 11))
	for r in mini(alive.size(), TOP):
		var ln: int = alive[r]
		var st: PackedFloat64Array = _stats[ln]
		var n := st[0]
		var b := Button.new()
		b.flat = true
		b.text = world.strategies[ln]["name"]
		b.add_theme_font_size_override("font_size", 12)
		b.add_theme_color_override("font_color", EvoTheme.ACCENT if ln == _selected else Color.WHITE)
		b.pressed.connect(_select.bind(ln))
		_table.add_child(b)
		_table.add_child(_cell("%d" % int(n)))
		_table.add_child(_cell("%.0f%%" % (100.0 * st[1] / maxf(bio, 1e-6))))
		for id in SHOWN:
			var v := st[2 + _col_of(id)] / n
			_table.add_child(_cell(("%.0f" if v >= 100.0 else ("%.1f" if v >= 1.0 else "%.2f")) % v))
	_map.queue_redraw()
	_show_detail()


## The 3D view's colours: by the colour gene (as the map), or back to the elements.
func _apply_colour() -> void:
	if view == null:
		return
	if not _paint.button_pressed:
		view.set_color_gene(-1)
		return
	var gi: int = _axis[2].selected
	var r: Array = TRAITS[gi]
	var lo := float(r[1])                         # (the gene's whole range: same colour, same value)
	var hi := float(r[2])
	view.set_color_scheme(0)
	view.set_color_gene(EvoWorld.trait_index(r[0]), lo, hi, r[3] == "log")


## The menu of the life stage compared (EvoWorld.ana_stage + 1: the item), here and in the Analyser.
static func fill_stage_menu(ob: OptionButton) -> void:
	ob.add_item("Adult (last stage)")
	for s in EvoRegistry.MAX_STAGES:
		ob.add_item("Stage %d" % (s + 1))
	ob.select(EvoWorld.ana_stage + 1)
	ob.tooltip_text = ("The life stage whose genes are compared: the same one for every plant, whatever its " +
			"age (a young one: the genes it will have there). A plant with fewer stages: its last one. " +
			"The same choice in the Strategies panel and the Analyser; it changes only what is shown")


## Position of a gene in TRAITS (= in the lineage sums, after count and biomass).
static func _col_of(id: String) -> int:
	for k in TRAITS.size():
		if TRAITS[k][0] == id:
			return k
	return -1


func _select(ln: int) -> void:
	_selected = ln
	_timer = 0.0                                   # (the table redraws with it lit)
	_show_detail()


func _show_detail() -> void:
	_open_btn.visible = world != null and world.strategies.has(_selected)
	if not _open_btn.visible:
		_detail.text = "Click a strategy (row or dot) to see its genes."
		return
	var s: Dictionary = world.strategies[_selected]
	var g: PackedFloat32Array = s["genome"]
	var parts := PackedStringArray()
	for r in TRAITS:
		parts.append("%s %.2f" % [_short(r[0]), EvoWorld.trait_in(g, EvoWorld.trait_index(r[0]))])
	var st: PackedFloat64Array = _stats.get(_selected, PackedFloat64Array())
	var now := "died out" if st.is_empty() else "%d plants, biomass %.0f" % [int(st[0]), st[1]]
	var en := EvoCosts.energy(g, world.rules)
	_detail.text = "%s (%s), as sown (%s): %s.  Adult: net %+.2f /s in full sun, breaks even from light %s." % [
			s["name"], now, EvoWorld.ana_name(), ", ".join(parts), en["net"],
			("%.2f" % en["break_even"]) if en["break_even"] >= 0.0 else "never"]


## The gene table: per gene, random (from .. to) or fixed (value), and evolves or not.
func _gene_table() -> Control:
	var box := VBoxContainer.new()
	var head := HBoxContainer.new()
	box.add_child(head)
	var t := _dim("Genes of the random plants. Random: drawn in its range (log genes: evenly in "
			+ "ratios). Fixed: every strategy has that value. Evolves: it mutates after sowing "
			+ "(none: each lineage stays one strategy). Other genes: their defaults.")
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	var reset := Button.new()
	reset.text = "Reset"
	reset.tooltip_text = "Every gene random again, in its starting range"
	reset.pressed.connect(_reset_spec)
	head.add_child(reset)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 2)
	box.add_child(grid)
	for h in ["gene", "random", "range / value", "evolves"]:
		grid.add_child(_dim(h, 11))
	for r in RANDOM_GENES:
		var id: String = r[0]
		var gd: Dictionary = EvoRegistry.GENES[EvoRegistry.index_of(id)]
		var name := _dim(_short(id))
		name.tooltip_text = gd["label"]
		name.mouse_filter = Control.MOUSE_FILTER_STOP
		name.custom_minimum_size.x = 70
		grid.add_child(name)
		var rnd := CheckBox.new()
		rnd.tooltip_text = "Random in its range (else fixed at its value)"
		grid.add_child(rnd)
		var cell := HBoxContainer.new()
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(cell)
		var rng_box := HBoxContainer.new()
		cell.add_child(rng_box)
		var integer: bool = r[3] == "int" or gd.get("int", false)
		var lo := _gene_spin(gd, integer, "From")
		var hi := _gene_spin(gd, integer, "To")
		rng_box.add_child(lo)
		rng_box.add_child(_dim("to"))
		rng_box.add_child(hi)
		if r[3] == "log":
			rng_box.add_child(_dim("log", 10))
		var val_box := HBoxContainer.new()
		cell.add_child(val_box)
		var val := _gene_spin(gd, integer, "Every strategy gets this value")
		val_box.add_child(_dim("="))
		val_box.add_child(val)
		var ev := CheckBox.new()
		ev.tooltip_text = "Evolves: mutates after sowing (" + String(gd["label"]) + ")"
		grid.add_child(ev)
		_evolve[id] = ev
		_spec_ui[id] = [rnd, lo, hi, val, rng_box, val_box]
		rnd.toggled.connect(func(b: bool):
			_spec[id].random = b
			rng_box.visible = b
			val_box.visible = not b)
		lo.value_changed.connect(func(v: float): _spec[id].lo = v)
		hi.value_changed.connect(func(v: float): _spec[id].hi = v)
		val.value_changed.connect(func(v: float): _spec[id].value = v)
	_reset_spec()
	return box


func _gene_spin(gd: Dictionary, integer: bool, tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = float(gd["min"])
	s.max_value = float(gd["max"])
	s.step = 1.0 if integer else 0.01
	s.custom_minimum_size.x = 82
	s.tooltip_text = tip
	s.add_theme_font_size_override("font_size", 12)
	return s


## Every gene random in its RANDOM_GENES range; fixed values: the gene's default.
func _reset_spec() -> void:
	for r in RANDOM_GENES:
		var id: String = r[0]
		var gd: Dictionary = EvoRegistry.GENES[EvoRegistry.index_of(id)]
		var def := float(gd["default"])
		if id == "width":
			def = 1.0
		_spec[id] = {"random": true, "lo": float(r[1]), "hi": float(r[2]), "value": def}
		if _spec_ui.has(id):
			var u: Array = _spec_ui[id]
			u[1].set_value_no_signal(r[1])
			u[2].set_value_no_signal(r[2])
			u[3].set_value_no_signal(def)
			u[0].button_pressed = true
			u[4].visible = true
			u[5].visible = false


## This panel's sowing settings as plain data (presets, runs): how many, seeds each, clear
## first, the gene table, which genes evolve.
func get_sow_settings() -> Dictionary:
	var ev: Array = []
	for id in _evolve:
		if _evolve[id].button_pressed:
			ev.append(id)
	return {"count": int(_count.value), "seeds": int(_seeds.value), "clear": _clear.button_pressed,
			"spec": _spec.duplicate(true), "evolve": ev, "designs": _ticked_designs()}


## Sets the panel from get_sow_settings() data (genes missing: left as they are).
func set_sow_settings(d: Dictionary) -> void:
	_count.value = float(d.get("count", _count.value))
	_seeds.value = float(d.get("seeds", _seeds.value))
	_clear.button_pressed = bool(d.get("clear", _clear.button_pressed))
	var spec: Dictionary = d.get("spec", {})
	for id in spec:
		if not _spec_ui.has(id):
			continue
		var g: Dictionary = spec[id]
		_spec[id] = {"random": bool(g.random), "lo": float(g.lo), "hi": float(g.hi), "value": float(g.value)}
		var u: Array = _spec_ui[id]
		u[1].set_value_no_signal(float(g.lo))
		u[2].set_value_no_signal(float(g.hi))
		u[3].set_value_no_signal(float(g.value))
		u[0].button_pressed = bool(g.random)
		u[4].visible = bool(g.random)
		u[5].visible = not bool(g.random)
	if d.has("evolve"):
		for id in _evolve:
			_evolve[id].button_pressed = id in d.evolve and not _evolve[id].disabled
	_fill_designs(d.get("designs", []))
	_update_more()


## Genes beyond the table (behaviour, diet, senses...): may they evolve too? Folded, by group.
func _more_genes() -> Control:
	var box := VBoxContainer.new()
	_more_btn.flat = true
	_more_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_more_btn.add_theme_font_size_override("font_size", 12)
	_more_btn.tooltip_text = "Every other gene: ticked ones mutate after sowing too (for the designs below, or the random plants' default genes)"
	box.add_child(_more_btn)
	var body := VBoxContainer.new()
	body.visible = false
	box.add_child(body)
	_more_btn.pressed.connect(func():
		body.visible = not body.visible
		_update_more())
	var in_table := {}
	for r in RANDOM_GENES:
		in_table[r[0]] = true
	for group in EvoRegistry.GROUPS:
		var flow := HFlowContainer.new()
		var any := false
		if group == "behaviour":                  # (its brain: many genes, one tick for all)
			var hidden := Control.new()
			hidden.visible = false
			var all_cb := CheckBox.new()
			var ids: Array = []
			for gd in EvoRegistry.GENES:
				if gd["group"] == group:
					var cb := CheckBox.new()
					hidden.add_child(cb)
					_evolve[gd["id"]] = cb
					ids.append(gd["id"])
					cb.toggled.connect(func(_b):
						var on := true
						for id in ids:
							on = on and _evolve[id].button_pressed
						all_cb.set_pressed_no_signal(on)
						_update_more())
			all_cb.text = "All its behaviour genes (%d: its brain's choices)" % ids.size()
			all_cb.add_theme_font_size_override("font_size", 11)
			all_cb.toggled.connect(func(b: bool):
				for id in ids:
					_evolve[id].set_pressed_no_signal(b)
				_update_more())
			if group in EvoRegistry.ASLEEP_GROUPS:
				all_cb.disabled = true
				all_cb.tooltip_text = EvoRegistry.LATER
			flow.add_child(all_cb)
			flow.add_child(hidden)
			body.add_child(_dim("Behaviour", 11))
			body.add_child(flow)
			continue
		for gd in EvoRegistry.GENES:
			if gd["group"] != group or in_table.has(gd["id"]):
				continue
			var cb := CheckBox.new()
			cb.text = String(gd["label"]).get_slice(" (", 0)
			cb.tooltip_text = "%s (%s): evolves" % [gd["label"], gd["id"]]
			cb.add_theme_font_size_override("font_size", 11)
			cb.toggled.connect(func(_b): _update_more())
			if gd.get("asleep", false):
				cb.disabled = true
				cb.tooltip_text = EvoRegistry.LATER
			flow.add_child(cb)
			_evolve[gd["id"]] = cb
			any = true
		if any:
			body.add_child(_dim(String(group).capitalize(), 11))
			body.add_child(flow)
	_update_more()
	return box


func _update_more() -> void:
	var on := 0
	var in_table := {}
	for r in RANDOM_GENES:
		in_table[r[0]] = true
	for id in _evolve:
		if not in_table.has(id) and _evolve[id].button_pressed:
			on += 1
	var open: bool = _more_btn.get_parent() != null and _more_btn.get_parent().get_child(1).visible
	_more_btn.text = "%s More genes that can evolve (%d ticked)" % ["▾" if open else "▸", on]


## Saved designs to sow too, each its own strategy, with "Seeds each" seeds.
func _designs_box() -> Control:
	var box := VBoxContainer.new()
	var head := HBoxContainer.new()
	box.add_child(head)
	var t := _title("Designs too")
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	var rf := Button.new()
	rf.text = "↻"
	rf.tooltip_text = "Reload the list (designs saved since)"
	rf.pressed.connect(func(): _fill_designs(_ticked_designs()))
	head.add_child(rf)
	var info := _dim("Ticked designs are sown too, in addition to the random plants: each is its own strategy, " +
			"with \"Seeds each\" seeds. They evolve like the rest (the ticked genes).", 11)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(info)
	box.add_child(_design_flow)
	_design_warn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_design_warn.add_theme_font_size_override("font_size", 11)
	_design_warn.add_theme_color_override("font_color", EvoTheme.BAD)
	box.add_child(_design_warn)
	_fill_designs([])
	return box


## The saved designs again (ticks kept).
func refresh_designs() -> void:
	_fill_designs(_ticked_designs())


func _fill_designs(ticked: Array) -> void:
	_clear_children(_design_flow)
	_design_ticks.clear()
	for n in EvoDesigns.all():
		var cb := CheckBox.new()
		cb.text = n
		cb.add_theme_font_size_override("font_size", 11)
		cb.button_pressed = n in ticked
		cb.toggled.connect(func(_b): _check_designs())
		_design_flow.add_child(cb)
		_design_ticks[n] = cb
	_check_designs()


## Ticked designs whose mutation rate is 0 in every stage that makes seeds: nothing of theirs can evolve (ticked genes or not).
func _check_designs() -> void:
	var all := EvoDesigns.all()
	var still: Array = []
	for n in _ticked_designs():
		if all.has(n) and not EvoGenome.can_mutate(all[n]):
			still.append(n)
	_design_warn.text = ("⚠ Mutation rate 0: nothing of theirs evolves, whatever is ticked: %s. Give them a " +
			"mutation rate in a stage that makes seeds (Design studio, Life, breeding, aging; 0.05: the default).") % ", ".join(still) if not still.is_empty() else ""


func _ticked_designs() -> Array:
	var out: Array = []
	for n in _design_ticks:
		if _design_ticks[n].button_pressed:
			out.append(n)
	return out


static func _short(id: String) -> String:
	return {"max_size": "height", "width": "width", "light_opt": "best light", "specialisation": "specialisation", "photo": "photo",
			"uptake": "roots", "growth": "growth", "litter": "litter",
			"age_speed": "aging speed", "stages": "life stages"}.get(id, id)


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


func _cell(t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 12)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return l


func _clear_children(n: Node) -> void:
	for c in n.get_children():
		n.remove_child(c)
		c.queue_free()


## Every strategy of the world: two genes (the panel's x and y pickers; log scales for log
## genes); colour = a third (gold: low, blue: high); size = share of the biomass; grey =
## gone. Alive ones are placed at their lineage's means (they may evolve).
class StrategyMap extends Control:
	var panel: EvoStrategies

	func _ready() -> void:
		custom_minimum_size = Vector2(0, 220)
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _gene(a: int) -> int:
		return panel._axis[a].selected

	## 0..1 along a gene's range (log for log genes)
	static func _frac(r: int, v: float) -> float:
		var g: Array = EvoStrategies.TRAITS[r]
		var lo: float = g[1]
		var hi: float = g[2]
		v = clampf(v, lo, hi)
		if g[3] == "log":
			return (log(v) - log(lo)) / (log(hi) - log(lo))
		return (v - lo) / maxf(hi - lo, 1e-6)

	func _xy(vx: float, vy: float) -> Vector2:
		return Vector2(28 + _frac(_gene(0), vx) * (size.x - 36), size.y - 18 - _frac(_gene(1), vy) * (size.y - 26))

	## Where each strategy is drawn: [lineage, point, radius, colour], dead ones first.
	func _dots() -> Array:
		var out := []
		var w := panel.world
		if w == null:
			return out
		var gx := _gene(0)
		var gy := _gene(1)
		var gc := _gene(2)
		var ix := panel._sum_idx[gx]
		var iy := panel._sum_idx[gy]
		var ic := panel._sum_idx[gc]
		var bio := 0.0
		for ln in w.strategies:
			if panel._stats.has(ln):
				bio += panel._stats[ln][1]
		var live := []
		for ln in w.strategies:
			var g: PackedFloat32Array = w.strategies[ln]["genome"]
			var vx := EvoWorld.trait_in(g, ix)
			var vy := EvoWorld.trait_in(g, iy)
			if panel._stats.has(ln):
				var st: PackedFloat64Array = panel._stats[ln]
				vx = st[2 + gx] / st[0]
				vy = st[2 + gy] / st[0]
				var vc := st[2 + gc] / st[0]
				var share := st[1] / maxf(bio, 1e-6)
				live.append([ln, _xy(vx, vy), 3.0 + 22.0 * sqrt(share),
						Color(1.0, 0.8, 0.25).lerp(Color(0.35, 0.55, 1.0), _frac(gc, vc))])
			else:
				out.append([ln, _xy(vx, vy), 2.0, Color(1, 1, 1, 0.18)])
		return out + live

	## A few round values along a gene's range, for the grid.
	static func _ticks(r: int) -> Array:
		var g: Array = EvoStrategies.TRAITS[r]
		var lo: float = g[1]
		var hi: float = g[2]
		var out := []
		if g[3] == "log":
			for v in [0.02, 0.05, 0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0]:
				if v >= lo and v <= hi:
					out.append(v)
		else:
			for k in 5:
				out.append(lo + (hi - lo) * k / 4.0)
		return out

	static func _fmt(v: float) -> String:
		if v >= 10.0 or is_equal_approx(v, roundf(v)):
			return "%d" % roundi(v)
		return ("%.1f" % v) if v >= 1.0 else ("%.2f" % v).trim_suffix("0")

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.3))
		var font := get_theme_default_font()
		var dim := Color(1, 1, 1, 0.45)
		var gx := _gene(0)
		var gy := _gene(1)
		var lo_y: float = EvoStrategies.TRAITS[gy][1]
		var lo_x: float = EvoStrategies.TRAITS[gx][1]
		for v in _ticks(gx):
			var x := _xy(v, lo_y).x
			draw_line(Vector2(x, 4), Vector2(x, size.y - 18), Color(1, 1, 1, 0.06))
			draw_string(font, Vector2(x - 6, size.y - 4), _fmt(v), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, dim)
		for v in _ticks(gy):
			var y := _xy(lo_x, v).y
			draw_line(Vector2(28, y), Vector2(size.x, y), Color(1, 1, 1, 0.06))
			draw_string(font, Vector2(2, y + 4), _fmt(v), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, dim)
		var nx := EvoStrategies._short(EvoStrategies.TRAITS[gx][0])
		var ny := EvoStrategies._short(EvoStrategies.TRAITS[gy][0])
		draw_string(font, Vector2(size.x - 8 - nx.length() * 6, size.y - 22), nx, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, dim)
		draw_string(font, Vector2(32, 14), ny, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, dim)
		for d in _dots():
			draw_circle(d[1], d[2], d[3])
			if d[0] == panel._selected:
				draw_arc(d[1], d[2] + 3.0, 0.0, TAU, 24, Color.WHITE, 1.5)

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			var best := -1
			var bd := 12.0
			for d in _dots():
				var dist: float = (d[1] as Vector2).distance_to(e.position) - d[2]
				if dist < bd:
					bd = dist
					best = d[0]
			if best >= 0:
				panel._select(best)
				queue_redraw()

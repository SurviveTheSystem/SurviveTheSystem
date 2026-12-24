class_name EvoAnalysis
extends PanelContainer
## Strategy analysis (a big window over the lab, opened from the Strategies panel): which
## genes, and which combinations of genes, make a strategy succeed in the shown world.
## Every strategy is taken as sown (its genome when sown). Only the genes that differ
## between the strategies are used (the genes fixed in the sow table drop out).
##
## Success (pick one):
##   Growth rate r     fitness as evolutionary ecology measures it in continuous time: per
##                     plant, how fast its numbers grow, d ln N / dt, over the last N seconds
##                     (scale-free: 10 -> 20 plants = 1000 -> 2000). Weights and gradients use
##                     the growth factor over the window, e^(r window). Died out before the
##                     window: its decline from its start to extinction.
##   Offspring per plant  lifetime reproductive success: offspring that established, per
##                     plant that died (its whole life done), since sowing.
##   Light share       dominance: its share of the light the plants intercept (light x leaf
##                     area), mean over the window: big and numerous alike.
##   Biomass over time (area under its biomass curve), biomass now, plants now, time survived.
## Relative success w = success / its mean over every strategy sown.
##
## VIEW (top): Strategies (above), or individuals, one plant each (a sample: every view
## stays quick): "Living plants" (a random sample now, with its state: height, crown,
## light, age, mass; success: offspring so far, per minute of age, mass, light) or
## "Completed lives" (the last plants that died, EvoWorld.deaths_logged: lifetime
## offspring, age reached...). The genes are each plant's own (they differ within a
## strategy when genes evolve). With many dots, the matrix shows densities: grey where
## the plants are, gold where the success went.
##
##   Gene -> success  per gene: how the sown strategies spread along it (grey outline) and
##                    where the success went (filled: weighted by success). Below, the
##                    selection gradients (Lande & Arnold), on the gene standardised (log
##                    for log genes): beta = slope of w (+: higher is better), gamma = its
##                    curvature (-: the middle wins, stabilising; +: the extremes, disruptive).
##   Pairs            a scatterplot matrix: below the diagonal, every pair of genes, one dot
##                    per strategy (size: success; grey: died out); above it, the rank
##                    correlation (Spearman) between the two genes among the successful
##                    strategies, weighted by success (orange +, blue -): which values go
##                    together in the winners, straight or curved alike, as long as one
##                    rises with the other. Click a cell: that pair, big, on the right, with
##                    gamma of the pair (correlational selection: + = high with high wins).
##                    Click a dot there: that strategy (lit everywhere, and in the panel).

signal open_design(design_name: String, genome: PackedFloat32Array)
signal selected(lineage: int)

const MEASURES := ["Fitness: growth rate r", "Fitness: offspring per plant", "Extinction order",
		"Light share", "Biomass over time", "Biomass now", "Plants now", "Time survived"]
enum { M_R, M_LRS, M_ORDER, M_LIGHT, M_AREA, M_MASS, M_COUNT, M_TIME }
const VIEWS := ["Population", "Strategies"]
enum { V_POP, V_STRAT }
const OTHERS := Color(0.6, 0.6, 0.6)          # the plants of the strategies past the top ones
const POP_MEASURES := ["By number", "By biomass"]
const BINS := 12                               # density shading: bins per side of a matrix cell
const POS := Color(1.0, 0.55, 0.2)            # + correlation
const NEG := Color(0.35, 0.6, 1.0)            # - correlation
const WIN := Color(1.0, 0.8, 0.3)             # dots of strategies alive
const LOG_TICKS := [0.02, 0.05, 0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0]

var runner: EvoRunner:
	set(r):
		runner = r
		if r != null and not r.worlds_changed.is_connected(_fill_worlds):
			r.worlds_changed.connect(_fill_worlds)
		_graph.runner = r
		_fill_worlds()
var world: EvoWorld:                           # the world analysed (the picker; the lab sets the shown one)
	set(w):
		world = w
		sel = -1
		_timer = 0.0
		_graph.world = w
		_fill_worlds()

## The data (refresh()): one entry per strategy, one row per gene used.
var genes: Array = []                          # the variables: [id, gene index (-1 - column: a state), log, name]
var lines := PackedInt64Array()                # strategies: lineage of each; individuals: row in _rec
var ew := PackedInt32Array()                   # each entry's world (in _worlds)
var _worlds: Array[EvoWorld] = []              # the worlds read (several: pooled)
var _gone_early := false                       # _growth(): it died out before the window
var view := V_POP
var world_view: EvoView                        # the lab's 3D view (World colours)
var _wcol := OptionButton.new()                # World colours: elements, species, genetic groups, a gene
var _wcol_gene := OptionButton.new()
var _wcol_scale := OptionButton.new()            # a gene's colours: over its whole range, or the living's
var _wcol_timer := 0.0
var _rec_time := PackedFloat64Array()          # ... and when each world was sampled
var _rec := PackedFloat32Array()               # individuals: their records (EvoWorld.DLS floats each)
var _lo := PackedFloat32Array()                # per variable: range of the values used (frac())
var _hi := PackedFloat32Array()
var _step := PackedFloat32Array()              # per variable: the step its values move by (0: any value, a smooth axis)
const STEPS_MAX := 32                          # more steps than this between lowest and highest: a smooth axis
var sown_x: Array[PackedFloat32Array] = []    # population view: per gene, the sown strategies' values (as used)
var grp := PackedInt32Array()                 # population: each plant's group (its strategy among the
											   # biggest: EvoGraph colours; -1: the others)
var grp_names := PackedStringArray()
var dens := {}                                 # individuals: row * n + col -> [counts, success sums] (BINS²)
var raw: Array[PackedFloat32Array] = []        # per gene: its values as sown
var xs: Array[PackedFloat32Array] = []         # per gene: the values used (log for log genes)
var success := PackedFloat32Array()             # >= 0: weights, sizes, gradients
var shown := PackedFloat32Array()               # the measure itself (r can be < 0; NAN: unknown)
var alive := PackedByteArray()
var beta := PackedFloat32Array()               # per gene
var gamma := PackedFloat32Array()              # per gene (its curvature)
var rho: Array[PackedFloat32Array] = []        # gene x gene: weighted Spearman among the successful
var cross: Array[PackedFloat32Array] = []      # gene x gene: gamma of the pair
var n_success := 0
var sel := -1                                  # the selected entry (index in lines)
var zoom := Vector2i(0, 1)                     # the pair shown big: (x gene, y gene)

var _measure := OptionButton.new()
var _view := OptionButton.new()
var _world_pick := OptionButton.new()
var _graph := EvoGraph.new()
var _graph_mode := OptionButton.new()
var _graph_gene := OptionButton.new()
var _pool := CheckBox.new()
var _sample := SpinBox.new()
var _stage := OptionButton.new()               # the life stage whose genes are compared (EvoWorld.ana_stage)
var _group_by := OptionButton.new()            # population: colour by strategy, or by genetic groups
var _window := SpinBox.new()                   # growth rate and light share: over the last N s
var _window_box := HBoxContainer.new()
var _head := Label.new()
var _gene_title: Label
var _legend := RichTextLabel.new()
var _pairs_help: Label
var _measure_lbl: Label
var _gene_help: Label
var _summary := Label.new()
var _minis := GridContainer.new()
## Markers (Population view): the means "now" of every gene at a moment, kept to compare with
## later ones (after a change of rules, say): {"vals": {gene id: value}, "label": text}.
var markers: Array = []
const MARKER_COLORS := [Color(0.35, 0.9, 1.0), Color(1.0, 0.45, 0.85), Color(0.6, 1.0, 0.45),
		Color(0.75, 0.6, 1.0), Color(1.0, 0.6, 0.35), Color(0.95, 0.95, 0.95)]
var _marker_row := HBoxContainer.new()
var _marker_info := RichTextLabel.new()
var _matrix: PairMatrix
var _zoom_view: PairZoom
var _detail := Label.new()
var _tree: AncestryTree
var _tree_info := Label.new()
var _open_btn := Button.new()
var _timer := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 24)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.1, 1.0)
	sb.border_color = Color(1, 1, 1, 0.12)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(12)
	add_theme_stylebox_override("panel", sb)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	add_child(col)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	col.add_child(top)
	_head.add_theme_color_override("font_color", EvoTheme.ACCENT)
	_head.add_theme_font_size_override("font_size", 18)
	top.add_child(_head)
	var gap := Control.new()                      # (the summary: its own line, under this row)
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_color_override("font_color", EvoTheme.DIM)
	_summary.add_theme_font_size_override("font_size", 13)
	col.add_child(_summary)
	var wrow := HBoxContainer.new()
	wrow.add_theme_constant_override("separation", 8)
	col.add_child(wrow)
	wrow.add_child(_dim("Genes of:", 14))
	EvoStrategies.fill_stage_menu(_stage)
	_stage.item_selected.connect(func(k: int): set_stage(k - 1))
	wrow.add_child(_stage)
	wrow.add_child(_dim("World colours (3D view):", 14))
	for t in ["Elements (body make-up)", "Species", "Genetic groups", "Clades (ancestry)", "A gene"]:
		_wcol.add_item(t)
	_wcol.tooltip_text = ("How the plants and animals are coloured in the 3D view. Species: the biggest strategies or " +
			"designs, in the colours of the graph (grey: the rest). Genetic groups: the graph's genetic groups, same " +
			"colours. Clades: by descent, each clade in its own colour for good (as in the Ancestry tree; a small one in its nearest shown ancestor's, grey: none; click a clade in the tree to show only it and its descendants). A gene: gold (its lowest) to blue (its highest), over the gene's whole range " +
			"(as in the random-plant table), so a colour always means the same value. Kept up to date every few seconds, also with this window closed")
	_wcol.item_selected.connect(func(_k):
		_wcol_gene.visible = _wcol.selected == 4
		_wcol_scale.visible = _wcol.selected == 4
		apply_world_colours())
	wrow.add_child(_wcol)
	for r in EvoStrategies.TRAITS:
		_wcol_gene.add_item(EvoStrategies._short(r[0]))
	_wcol_gene.visible = false
	_wcol_gene.item_selected.connect(func(_k): apply_world_colours())
	wrow.add_child(_wcol_gene)
	_wcol_scale.add_item("over its whole range")
	_wcol_scale.add_item("over the living now")
	_wcol_scale.tooltip_text = ("Whole range: gold at the gene's lowest, blue at its highest (its sowing range): a colour " +
			"always means the same value. Living now: gold at the lowest value among the living, blue at the highest " +
			"(updated every few seconds): small differences show, but a colour's value changes as they evolve")
	_wcol_scale.visible = false
	_wcol_scale.item_selected.connect(func(_k): apply_world_colours())
	wrow.add_child(_wcol_scale)
	_world_pick.tooltip_text = "The world analysed (the 3D view keeps its own)"
	_world_pick.custom_minimum_size.x = 120
	_world_pick.item_selected.connect(func(k: int):
		if runner != null and k < runner.worlds.size():
			world = runner.worlds[k]
			refresh())
	top.add_child(_world_pick)
	for v in VIEWS:
		_view.add_item(v)
	_view.tooltip_text = ("Population: how each gene is spread in the plants alive now (by number " +
			"or by biomass) against how it was sown, coloured by strategy. Strategies: one dot per " +
			"strategy (as sown) and its success: useful while many are still alive")
	_view.item_selected.connect(func(k: int): _set_view(k))
	top.add_child(_view)
	_pool.text = "All worlds"
	_pool.tooltip_text = ("Pool every world (replicates): the strategies or plants of all of them, " +
			"each one's success relative to its own world's mean, so each world counts the same. " +
			"A gene favoured in every world is selected; one that only wins in some depends on " +
			"who it met there")
	_pool.toggled.connect(func(_on): sel = -1; refresh())
	top.add_child(_pool)
	_sample.min_value = 100
	_sample.max_value = 4000
	_sample.step = 100
	_sample.value = 1500
	_sample.prefix = "n"
	_sample.tooltip_text = "Individuals: how many plants (a sample: more = slower refresh)"
	_sample.value_changed.connect(func(_v): refresh())
	top.add_child(_sample)
	_group_by.add_item("Colour: strategy")
	_group_by.add_item("Colour: genetic groups")
	_group_by.tooltip_text = ("Population colours. Strategy: the biggest sown strategies (lineages). " +
			"Genetic groups: the groups of the graph above (tracked over time: each plant goes to its nearest " +
			"group), with the same colours; the graph follows this choice. Worlds pooled: k-means on the " +
			"genes that differ instead (1 to 6 groups, picked by silhouette)")
	_group_by.item_selected.connect(func(_k):
		_sync_graph()
		refresh())
	top.add_child(_group_by)
	_measure_lbl = _dim("Success:", 14)
	top.add_child(_measure_lbl)
	for m in MEASURES:
		_measure.add_item(m)
	_measure.tooltip_text = ("Growth rate r: how fast its numbers grow per plant (fitness, scale-free). " +
			"Offspring per plant: established offspring per plant that died (lifetime reproductive " +
			"success). Extinction order: the part of the other strategies it outlived (1: still " +
			"alive or last to go; does not grow with the run). Light share: its share of the " +
			"light intercepted (dominance). Biomass over time: the area under its biomass curve. " +
			"Time survived: from sowing to its last plant")
	_measure.item_selected.connect(func(_k):
		_window_box.visible = view == V_STRAT and (_measure.selected == M_R or _measure.selected == M_LIGHT)
		_sync_graph()
		refresh())
	top.add_child(_measure)
	_window_box.add_child(_dim("over the last", 14))
	_window.min_value = 2.0
	_window.max_value = 100000.0
	_window.value = 30.0
	_window.suffix = "s"
	_window.tooltip_text = "The time window (simulated seconds) for the growth rate and the light share"
	_window.value_changed.connect(func(_v): refresh())
	_window_box.add_child(_window)
	top.add_child(_window_box)
	var close := Button.new()
	close.text = "✕"
	close.tooltip_text = "Close (Esc)"
	close.pressed.connect(func(): visible = false)
	top.add_child(close)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	scroll.add_child(body)
	body.add_child(_graph_section())
	var anc := Button.new()                       # (a header that folds the section away)
	anc.flat = true
	anc.toggle_mode = true
	anc.button_pressed = true
	anc.alignment = HORIZONTAL_ALIGNMENT_LEFT
	anc.add_theme_color_override("font_color", EvoTheme.ACCENT)
	anc.add_theme_color_override("font_pressed_color", EvoTheme.ACCENT)
	anc.tooltip_text = "Show or hide the ancestry tree"
	body.add_child(anc)
	var ha := _dim("Each clade: a line of descent. A new clade starts when a child's genes, in any life stage, drift more than 0.2 of " +
			"a gene's sowing range (log for sizes) from its clade's founder, or it has another number of life stages; it branches off its parent clade " +
			"there. Band: its share of the plants alive over time (full lane: the biggest share any clade had; square-root scale, so a small clade still shows); its line ends when it died out. Shown: clades that once had 2% of the " +
			"living; a smaller one counts in its nearest shown ancestor. Hover: its founder's genes (and how they " +
			"differ from its parent's). Click: colour the 3D view by clade, only it and its descendants in colour; " +
			"click it again (or an empty spot) for all.")
	ha.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(ha)
	_tree = AncestryTree.new()
	_tree.a = self
	body.add_child(_tree)
	_tree_info.add_theme_font_size_override("font_size", 12)
	_tree_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_tree_info)
	var fold := func(on: bool):
		anc.text = ("▼ " if on else "▶ ") + "Ancestry (clades)"
		ha.visible = on
		_tree.visible = on
		_tree_info.visible = on
		if on:
			_tree.rebuild()
	anc.toggled.connect(fold)
	fold.call(true)
	_gene_title = _title("Gene → success")
	body.add_child(_gene_title)
	_legend.bbcode_enabled = true
	_legend.fit_content = true
	_legend.scroll_active = false
	_legend.add_theme_font_size_override("normal_font_size", 14)
	body.add_child(_legend)
	var h1 := _dim("Grey outline: how the strategies (or plants) spread along it. Filled: where the " +
			"success went. β: the slope of success along the gene (+: higher wins). γ: its " +
			"curvature (−: the middle wins, +: the extremes win). Both per standard deviation " +
			"of the gene (log scale for sizes). Compare the genes with each other: the biggest β and γ are where selection acts most (a few winners taking most of the biomass make them all big).")
	h1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_gene_help = h1
	h1.set_meta("strat", h1.text)
	body.add_child(h1)
	body.add_child(_marker_bar())
	_minis.columns = 8
	_minis.add_theme_constant_override("h_separation", 6)
	_minis.add_theme_constant_override("v_separation", 6)
	body.add_child(_minis)
	body.add_child(_title("Pairs of genes"))
	var h2 := _dim("Below the diagonal: every pair, one dot per strategy (size: success, grey: " +
			"died out; with many plants: grey where they are, gold where the success went). Above: rank correlation of the two genes among the successful ones, " +
			"weighted by success (orange: rise together, blue: one up, the other down). Click " +
			"a cell for that pair, big; click a dot there for that strategy.")
	h2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	h2.set_meta("strat", h2.text)
	_pairs_help = h2
	body.add_child(h2)
	var pairs := HBoxContainer.new()
	pairs.add_theme_constant_override("separation", 12)
	body.add_child(pairs)
	_matrix = PairMatrix.new()
	_matrix.a = self
	pairs.add_child(_matrix)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pairs.add_child(right)
	_zoom_view = PairZoom.new()
	_zoom_view.a = self
	right.add_child(_zoom_view)
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.add_theme_font_size_override("font_size", 12)
	_detail.custom_minimum_size.x = 300
	right.add_child(_detail)
	_open_btn.text = "Open in the studio"
	_open_btn.visible = false
	_open_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_open_btn.pressed.connect(func():
		var ln := _lineage_of(sel)
		var w := _src(sel)
		if w == null:
			return
		if view == V_STRAT:
			if w.strategies.has(ln):
				var s: Dictionary = w.strategies[ln]
				open_design.emit(s["name"], s["genome"])
			return
		var who: String = w.strategies[ln]["name"] if w.strategies.has(ln) else "lineage %d" % ln
		if runner != null:
			runner.sync()
		var rec := _rec.slice(sel * EvoWorld.DLS, (sel + 1) * EvoWorld.DLS)
		var g := w.genome_of_record(rec, _rec_time[ew[sel]] if ew[sel] < _rec_time.size() else w.time)
		if not g.is_empty():
			open_design.emit(who + " (a plant)", g)
			return
		# (dead since: as many stages as it had, the genes recorded in the one compared, the rest
		# as its strategy was sown)
		g = w.strategies[ln]["genome"].duplicate() if w.strategies.has(ln) else EvoGenome.make({})
		var ns := clampi(roundi(rec[EvoStrategies.TRAITS.size() - 1]), 1, EvoRegistry.MAX_STAGES)
		while EvoGenome.stage_count(g) > ns:       # (its last stage, the adult, stays)
			g = EvoGenome.remove_stage(g, maxi(EvoGenome.stage_count(g) - 2, 0))
		while EvoGenome.stage_count(g) < ns:
			g = EvoGenome.add_stage(g, EvoGenome.stage_count(g) - 1)
		var at := ns - 1 if EvoWorld.ana_stage < 0 else mini(EvoWorld.ana_stage, ns - 1)
		for k in EvoStrategies.RANDOM_GENES.size():
			g[at * EvoRegistry.gene_count() + EvoWorld.DLOG_GENES[k]] = rec[k]
		g = EvoGenome.share_whole(g, at)
		open_design.emit(who + (" (a plant, dead since)" if ns == 1 else " (a plant, dead since: its other stages as sown)"), g))
	right.add_child(_open_btn)
	_set_view(V_POP)


## The world list (worlds come and go: replicate runs); the analysed one gone: the first.
func _fill_worlds() -> void:
	if runner == null:
		return
	if world != null and not runner.worlds.has(world) and not runner.worlds.is_empty():
		world = runner.worlds[0]                  # (its setter fills the list again)
		return
	_world_pick.clear()
	for w in runner.worlds:
		_world_pick.add_item(w.name)
	_world_pick.select(runner.worlds.find(world))


## Over time (EvoGraph, as in the lab's graph card), for the world analysed.
func _set_graph_mode(k: int) -> void:
	var m := _graph_mode.get_item_text(k)
	_graph.strat_biomass = m.ends_with("biomass")
	_graph.mode = "strategies" if m.begins_with("strategies") else ("genetic" if m.begins_with("genetic") else m)
	_graph_gene.visible = _graph.mode == "gene"


## Population view: the graph shows what the colours show (strategies or genetic groups, by
## number or biomass as the weight), unless it shows something else (soil, a gene...).
func _sync_graph() -> void:
	if view != V_POP or not (_graph.mode == "strategies" or _graph.mode == "genetic"):
		return
	var k := (2 if _group_by.selected == 1 else 0) + (1 if _measure.selected == 1 else 0)
	if _graph_mode.selected != k:
		_graph_mode.select(k)
		_set_graph_mode(k)


func _graph_section() -> Control:
	var box := VBoxContainer.new()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	row.add_child(_title("Over time"))
	for m in ["strategies", "strategies biomass", "genetic groups", "genetic groups biomass", "population", "gene", "soil", "behaviour"]:
		_graph_mode.add_item(m)
	_graph_mode.tooltip_text = ("Strategies: each sown strategy (lineage). Genetic groups: plants grouped by their genes, " +
			"whatever their lineage (a species you place that differs is its own group): a new group starts when " +
			"enough plants differ by more than 0.2 of a gene's sowing range (log for sizes); named by their most distinctive genes")
	_graph_mode.item_selected.connect(func(k: int):
		_set_graph_mode(k)
		# (strategies / genetic groups: the population colours follow, and its weight)
		if view == V_POP and (_graph.mode == "strategies" or _graph.mode == "genetic"):
			var g := 1 if _graph.mode == "genetic" else 0
			var wt := 1 if _graph.strat_biomass else 0
			if _group_by.selected != g or _measure.selected != wt:
				_group_by.select(g)
				_measure.select(wt)
				refresh())
	row.add_child(_graph_mode)
	for g in EvoRegistry.GENES:
		_graph_gene.add_item(g["label"])
	_graph_gene.item_selected.connect(func(k: int): _graph.gene = k)
	_graph_gene.visible = false
	row.add_child(_graph_gene)
	var lg := CheckBox.new()
	lg.text = "log"
	lg.tooltip_text = "Log scale (up): small numbers show too"
	lg.toggled.connect(func(on: bool): _graph.log_scale = on)
	row.add_child(lg)
	var cmp := CheckBox.new()
	cmp.text = "all worlds"
	cmp.toggled.connect(func(on: bool): _graph.compare_worlds = on)
	row.add_child(cmp)
	_graph.mode = "strategies"
	_graph.custom_minimum_size = Vector2(600, 220)
	_graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_graph)
	return box


func _process(delta: float) -> void:
	if _wcol.selected > 0 and world_view != null:   # (the world's colours: also when closed)
		_wcol_timer -= delta
		if _wcol_timer <= 0.0:
			apply_world_colours()
	if not visible or world == null:
		return
	_timer -= delta
	if _timer <= 0.0:
		_timer = 3.0 if view == V_STRAT else 5.0
		refresh()
		if _tree.visible:
			_tree.rebuild()


func _unhandled_key_input(e: InputEvent) -> void:
	if visible and e.is_action_pressed("ui_cancel"):
		visible = false
		get_viewport().set_input_as_handled()


func select(k: int) -> void:
	sel = k
	var ln := _lineage_of(k)
	if k >= 0 and _src(k) == world and world.strategies.has(ln):
		selected.emit(ln)
	_show_detail()
	_matrix.queue_redraw()
	_zoom_view.queue_redraw()


# --- data ----------------------------------------------------------------------------------

## The worlds read: the one shown, or all of them (replicates pooled).
## The life stage whose genes are compared (-1: each one's last, adult), everywhere.
func set_stage(s: int) -> void:
	if runner != null:
		runner.set_ana_stage(s)
	else:
		EvoWorld.ana_stage = s
	markers.clear()                               # (means of the other stage's genes)
	_show_markers()
	refresh()
	apply_world_colours()


func _sources() -> Array[EvoWorld]:
	var out: Array[EvoWorld] = []
	if _pool.button_pressed and runner != null and runner.worlds.size() > 1:
		out.assign(runner.worlds)
	else:
		out.append(world)
	return out


## The world entry k comes from.
func _src(k: int) -> EvoWorld:
	if k < 0 or k >= ew.size() or ew[k] >= _worlds.size():
		return world
	return _worlds[ew[k]]


func _clear() -> void:
	genes.clear()
	lines.clear()
	ew.clear()
	raw.clear()
	xs.clear()
	sown_x.clear()
	grp.clear()
	grp_names.clear()
	success.clear()
	shown.clear()
	alive.clear()
	dens.clear()


func _nothing(text: String) -> void:
	_summary.text = text
	_rebuild_minis()
	_matrix.queue_redraw()
	_zoom_view.queue_redraw()


## The 3D view's colours (World colours): of the world it shows, ranked by number or by
## biomass as the weight picker (the graph's order: the same colours).
func apply_world_colours() -> void:
	_wcol_timer = 4.0
	if world_view == null:
		return
	var w := world_view.world
	if w == null:
		return
	if runner != null:
		runner.sync()
	var by_mass := _measure.selected == 1 and view == V_POP
	var pal := EvoGraph.STRAT_COLORS
	match _wcol.selected:
		0:
			world_view.set_color_scheme(0)
			world_view.set_color_gene(-1)
		1:                                        # species: every lineage alive, the biggest coloured
			var sm := w.lineage_summary(PackedInt32Array())
			var rank: Array = []
			for ln in sm:
				rank.append([sm[ln][1] if by_mass else sm[ln][0], ln])
			rank.sort_custom(func(x, y): return x[0] > y[0])
			var cs := {}
			for k in mini(rank.size(), EvoGraph.TOP_STRATEGIES):
				cs[rank[k][1]] = k
			world_view.set_color_scheme(1, {"colours": cs}, pal)
		2:                                        # the graph's genetic groups
			var st := w.stats
			if st.geno.is_empty():
				world_view.set_color_scheme(0)
				world_view.set_color_gene(-1)
				return
			var NG := mini(EvoWorld.DLOG_NG, EvoStrategies.TRAITS.size())
			var genes: Array = []
			var lg: Array = []
			var span: Array = []
			for g in NG:
				var r: Array = EvoStrategies.TRAITS[g]
				genes.append(EvoWorld.trait_index(r[0]))
				lg.append(r[3] == "log")
				span.append(maxf(log(maxf(float(r[2]), 1e-4)) - log(maxf(float(r[1]), 1e-4)) if lg[g] else float(r[2]) - float(r[1]), 1e-6))
			var key := "m" if by_mass else "n"
			var rank: Array = []
			for q in st.geno.size():
				var a: PackedFloat32Array = st.geno[q][key]
				rank.append([a[a.size() - 1] if a.size() > 0 else 0.0, q])
			rank.sort_custom(func(x, y): return x[0] > y[0])
			var colours: Array = []
			colours.resize(st.geno.size())
			colours.fill(-1)
			for k in rank.size():
				if k < EvoGraph.TOP_STRATEGIES and rank[k][0] > 0.0:
					colours[rank[k][1]] = k
			var cen: Array = []
			for q in st.geno.size():
				cen.append(st.geno[q]["c"])
			world_view.set_color_scheme(2, {"genes": genes, "log": lg, "span": span, "centres": cen,
					"colours": colours}, pal)
		3:                                        # clades: each in its colour (EvoView.clade_colour)
			world_view.set_color_scheme(3, {"codes": clade_codes(w)})
		4:                                        # a gene, over its whole range
			var gi := _wcol_gene.selected
			var r: Array = EvoStrategies.TRAITS[gi]
			var lo := float(r[1])                 # (same colour, same value, whatever lives)
			var hi := float(r[2])
			if _wcol_scale.selected == 1:         # (or: the living's lowest to highest, from a sample)
				var rec := w.sample_living(2000)
				var D := EvoWorld.DLS
				if rec.size() >= D:
					lo = INF
					hi = -INF
					for i in rec.size() / D:
						var v := rec[i * D + gi]
						if r[3] == "log" and v <= 0.0:
							continue
						lo = minf(lo, v)
						hi = maxf(hi, v)
					if lo > hi:
						lo = float(r[1])
						hi = float(r[2])
					elif hi - lo < 1e-6 * maxf(absf(hi), 1.0):
						hi = lo + maxf(absf(lo) * 0.01, 1e-4)   # (all alike: one colour)
			world_view.set_color_scheme(0)
			world_view.set_color_gene(EvoWorld.trait_index(r[0]), lo, hi, r[3] == "log")


## Per clade of world w: its colour code, the clade it shows as (EvoStats.clade_display),
## -1 (grey) if none; with a clade picked in the tree (clade_focus), only its descendants.
var clade_focus := -1
func clade_codes(w: EvoWorld) -> PackedFloat32Array:
	w.clades_sync()
	var n := w.clade_parent.size()
	var out := PackedFloat32Array()
	out.resize(n)
	for c in n:
		var d := w.stats.clade_display(w, c)
		if d >= 0 and clade_focus >= 0:
			var x := d
			while x >= 0 and x != clade_focus:
				x = w.clade_parent[x]
			if x != clade_focus:
				d = -1
		out[c] = float(d)
	return out


## Reads the world(s) again and works everything out.
func refresh() -> void:
	if world == null:
		return
	if runner != null:
		runner.sync()
	_worlds = _sources()
	_stage.select(EvoWorld.ana_stage + 1)          # (the Strategies panel's menu sets it too)
	var pooled := _worlds.size() > 1
	_head.text = "Analysis: " + ("%d worlds pooled" % _worlds.size() if pooled else world.name)
	_clear()
	if view != V_STRAT:
		_load_individuals()
		return
	var genomes: Array[PackedFloat32Array] = []
	var m := _measure.selected
	var win := _window.value
	for wi in _worlds.size():
		var w := _worlds[wi]
		if w.strategies.size() < 2:
			continue
		var keys := w.strategies.keys()
		keys.sort()
		var sm := w.lineage_summary(PackedInt32Array())
		var ls := w.lineage_stats()
		var t := w.stats.t
		var ext := PackedFloat32Array()            # extinction order: when each died out (INF: alive)
		var s_w := PackedFloat32Array()
		for ln in keys:
			lines.append(ln)
			ew.append(wi)
			genomes.append(w.strategies[ln]["genome"])
			var r: PackedFloat64Array = sm.get(ln, PackedFloat64Array([0.0, 0.0]))
			var is_alive := r[0] > 0.0
			alive.append(1 if is_alive else 0)
			var a: PackedFloat32Array = w.stats.strat_n.get(ln, PackedFloat32Array())
			var v := 0.0
			var s := 0.0
			match m:
				M_R:
					v = _growth(t, a, win)
					s = 0.0 if is_nan(v) or _gone_early else exp(clampf(v * win, -30.0, 30.0))
				M_LRS:
					var c: PackedFloat64Array = ls.get(ln, PackedFloat64Array([0.0, 0.0, 0.0, 0.0]))
					v = c[2] / c[1] if c[1] > 0.0 else NAN
					s = 0.0 if is_nan(v) else v
				M_ORDER:
					ext.append(_extinct_at(t, a, is_alive))
				M_LIGHT:
					v = _mean_last(t, w.stats.strat_light.get(ln, PackedFloat32Array()), win)
					s = v
				M_AREA:
					v = _area(t, w.stats.strat_mass.get(ln, PackedFloat32Array()))
					s = v
				M_MASS:
					v = r[1]
					s = v
				M_COUNT:
					v = r[0]
					s = v
				_:
					v = _survived(t, a, is_alive, w.time)
					s = v
			shown.append(v)
			s_w.append(maxf(s, 0.0))
		if m == M_ORDER:
			s_w = _order(ext)
			for k in s_w.size():
				shown[shown.size() - s_w.size() + k] = s_w[k]
		success.append_array(_relative(s_w) if pooled else s_w)
	var n := lines.size()
	if n < 5:
		_nothing("This world has fewer than 5 sown strategies (Strategies panel). The Population view works on any world.")
		return
	# The genes that differ between the strategies
	for r in EvoStrategies.TRAITS:
		var gi := EvoWorld.trait_index(r[0])
		var lo := INF
		var hi := -INF
		for gn in genomes:
			lo = minf(lo, EvoWorld.trait_in(gn, gi))
			hi = maxf(hi, EvoWorld.trait_in(gn, gi))
		if hi - lo > 1e-6 * maxf(absf(hi), 1.0):
			genes.append([r[0], gi, r[3] == "log", EvoStrategies._short(r[0])])
	for g in genes:
		var rv := PackedFloat32Array()
		var xv := PackedFloat32Array()
		for gn in genomes:
			var v := EvoWorld.trait_in(gn, g[1])
			rv.append(v)
			xv.append(log(maxf(v, 1e-9)) if g[2] else v)
		raw.append(rv)
		xs.append(xv)
	_ranges()
	_stats()
	var n_alive := 0
	for k in alive:
		n_alive += k
	if zoom.x >= genes.size() or zoom.y >= genes.size() or zoom.x == zoom.y:
		zoom = Vector2i(0, mini(1, genes.size() - 1))
	if sel >= n:
		sel = -1
	_summary.text = "t %d s · genes: %s · %d strategies, %d alive, %d with success · %d genes differ (the fixed ones left out)%s" % [
			int(world.time), EvoWorld.ana_name(), n, n_alive, n_success, genes.size(),
			" · success relative to each world's mean" if pooled else ""]
	_rebuild_minis()
	_show_detail()
	_matrix.queue_redraw()
	_zoom_view.queue_redraw()


## Population: a sample of the plants alive now, their genes, weighted by number or biomass.
func _load_individuals() -> void:
	var D := EvoWorld.DLS
	var pooled := _worlds.size() > 1
	var want := int(_sample.value)
	if pooled:
		want = maxi(want / _worlds.size(), 200)
	_rec = PackedFloat32Array()
	_rec_time.clear()
	var by_mass := _measure.selected == 1
	for wi in _worlds.size():
		var w := _worlds[wi]
		var got := w.sample_living(want)
		_rec_time.append(w.time)
		var s_w := PackedFloat32Array()
		for i in got.size() / D:
			var v := got[i * D + EvoWorld.DLOG_NG + 3] if by_mass else 1.0
			shown.append(v)
			s_w.append(maxf(v, 0.0))
			ew.append(wi)
		success.append_array(_relative(s_w) if pooled else s_w)
		_rec.append_array(got)
	var n := _rec.size() / D
	if n < 5:
		_nothing("Too few plants alive to analyse.")
		return
	for i in n:
		lines.append(i)
		alive.append(1)
	# genes that differ among them, and the genes free to evolve (even before any mutation:
	# a bar at the sown value)
	var lk := _worlds[0].locked
	for g in mini(EvoWorld.DLOG_NG, EvoStrategies.TRAITS.size()):   # (the record's spare slots: unused)
		var r: Array = EvoStrategies.TRAITS[g]
		var lo := INF
		var hi := -INF
		for i in n:
			lo = minf(lo, _rec[i * D + g])
			hi = maxf(hi, _rec[i * D + g])
		var gi := EvoWorld.trait_index(r[0])
		var free := gi < lk.size() and lk[gi] == 0
		if hi - lo > 1e-6 * maxf(absf(hi), 1.0) or free:
			genes.append([r[0], g, r[3] == "log", EvoStrategies._short(r[0])])
	# designs that can't mutate (their mutation rate is 0): nothing of theirs evolves
	var still: Array = []
	for ln in _worlds[0].strategies:
		if not EvoGenome.can_mutate(_worlds[0].strategies[ln]["genome"]):
			still.append(_worlds[0].strategies[ln]["name"])
	var n_genes := genes.size()
	for gv in genes:
		var col: int = gv[1]
		var rv := PackedFloat32Array()
		var xv := PackedFloat32Array()
		for i in n:
			var v := _rec[i * D + col]
			rv.append(v)
			xv.append(log(maxf(v, 1e-4)) if gv[2] else v)
		raw.append(rv)
		xs.append(xv)
	_load_sown()
	_groups()
	_ranges()
	_stats()
	_densities()
	if zoom.x >= genes.size() or zoom.y >= genes.size() or zoom.x == zoom.y:
		zoom = Vector2i(0, mini(1, genes.size() - 1))
	_summary.text = "t %d s · %d plants (a sample of the living), genes: %s · %s%s%s" % [int(world.time), n, EvoWorld.ana_name(),
			"%d genes shown (differ or free to evolve)" % n_genes if n_genes > 0
			else "no gene differs and none is free to evolve (tick genes under \"evolves\" in the Strategies panel): nothing to plot",
			" · from %d worlds, each world weighted the same" % _worlds.size() if pooled else "",
			(" · ⚠ mutation rate 0, can't evolve: " + ", ".join(still.slice(0, 6)) + (" …" if still.size() > 6 else "")) if not still.is_empty() else ""]
	if sel >= n:
		sel = -1
	_show_legend()
	_rebuild_minis()
	_show_detail()
	_matrix.queue_redraw()
	_zoom_view.queue_redraw()


## Population: which strategy each plant is (the biggest ones in the sample, by the weight
## shown: as the graph ranks them, plants or biomass; its colours too). Several worlds: no groups (a lineage means
## another strategy in each world).
func _groups() -> void:
	var n := lines.size()
	grp.resize(n)
	grp.fill(-1)
	if _group_by.selected == 1:
		if _worlds.size() == 1 and not _worlds[0].stats.geno.is_empty():
			_tracked_groups()
		else:
			_genetic_groups()
		return
	if _worlds.size() > 1:
		return
	var w := _worlds[0]
	var rank: Array = []                          # by the weight shown (number or biomass)
	var tot := {}
	for i in n:
		var ln := _lineage_of(i)
		tot[ln] = tot.get(ln, 0.0) + success[i]
	for ln in tot:
		rank.append([tot[ln], ln])
	rank.sort_custom(func(x, y): return x[0] > y[0])
	var index := {}
	for k in mini(rank.size(), EvoGraph.TOP_STRATEGIES):
		var ln: int = rank[k][1]
		index[ln] = k
		grp_names.append(w.strategies[ln]["name"] if w.strategies.has(ln) else "lineage %d" % ln)
	for i in n:
		grp[i] = index.get(_lineage_of(i), -1)


## Population, one world: the genetic groups of the graph (EvoStats.record_genotypes, tracked
## over time): each plant goes to its nearest group centre; ranked and coloured as the graph
## ranks them now (by number or biomass, as the weight), the rest "others".
func _tracked_groups() -> void:
	var st := _worlds[0].stats
	var D := EvoWorld.DLS
	var NG := mini(EvoWorld.DLOG_NG, EvoStrategies.TRAITS.size())
	var key := "m" if _measure.selected == 1 else "n"
	var rank: Array = []
	for q in st.geno.size():
		var a: PackedFloat32Array = st.geno[q][key]
		rank.append([a[a.size() - 1] if a.size() > 0 else 0.0, q])
	rank.sort_custom(func(x, y): return x[0] > y[0])
	var colour_of := {}                          # group -> its rank (its colour), top ones only
	for k in rank.size():
		if k < EvoGraph.TOP_STRATEGIES and rank[k][0] > 0.0:
			colour_of[rank[k][1]] = k
			grp_names.append(st.geno_name(rank[k][1]))
	var span := PackedFloat32Array()
	var lg := []
	for g in NG:
		var r: Array = EvoStrategies.TRAITS[g]
		lg.append(r[3] == "log")
		span.append(maxf(log(maxf(float(r[2]), 1e-4)) - log(maxf(float(r[1]), 1e-4)) if lg[g] else float(r[2]) - float(r[1]), 1e-6))
	var x := PackedFloat32Array()
	x.resize(NG)
	for i in lines.size():
		for g in NG:
			var v := _rec[i * D + g]
			x[g] = (log(maxf(v, 1e-4)) if lg[g] else v) / span[g]
		var best := -1
		var bd := INF
		for q in st.geno.size():
			var d := 0.0
			var c: PackedFloat32Array = st.geno[q]["c"]
			for g in NG:
				d = maxf(d, absf(x[g] - c[g]))
			if d < bd:
				bd = d
				best = q
		grp[i] = colour_of.get(best, -1)
	_gg_note = "the graph's genetic groups: %d so far, the %d biggest coloured" % [st.geno.size(), colour_of.size()]


## Population: groups of plants by genetic similarity (k-means, k picked by silhouette).
## Each gene that differs is scaled to its sowing range (log for log genes), so a gene's
## weight is the same whatever its units. Fitted on a sample (quick), then every plant goes
## to its nearest centre. Groups ranked by weight (number or biomass); named by the genes
## that set them apart most.
const GG_FIT := 400                           # plants used to fit (and to pick k)
const GG_MIN_SIL := 0.25                      # below: no clear groups (one group)
func _genetic_groups() -> void:
	var n := lines.size()
	var gl := PackedInt32Array()                 # the genes (not the state rows)
	for g in genes.size():
		if not String(genes[g][0]).begins_with("@"):
			gl.append(g)
	var G := gl.size()
	if G == 0 or n < 10:
		return
	var span := PackedFloat32Array()
	for q in G:
		var g := gl[q]
		var r: Array = EvoStrategies.TRAITS[genes[g][1]]
		var lo := float(r[1])
		var hi := float(r[2])
		span.append(maxf(log(maxf(hi, 1e-4)) - log(maxf(lo, 1e-4)) if genes[g][2] else hi - lo, 1e-6))
	var f := PackedFloat32Array()                # n x G, scaled
	f.resize(n * G)
	for i in n:
		for q in G:
			f[i * G + q] = xs[gl[q]][i] / span[q]
	# the sample used to fit (spread evenly)
	var m := mini(n, GG_FIT)
	var idx := PackedInt32Array()
	for k in m:
		idx.append(int(float(k) * n / m))
	var dist := PackedFloat32Array()             # m x m distances in the sample
	dist.resize(m * m)
	for a in m:
		for b in range(a + 1, m):
			var d := 0.0
			for g in G:
				var t := f[idx[a] * G + g] - f[idx[b] * G + g]
				d += t * t
			d = sqrt(d)
			dist[a * m + b] = d
			dist[b * m + a] = d
	var rng := RandomNumberGenerator.new()
	var best_k := 1
	var best_sil := GG_MIN_SIL
	var best_c := PackedFloat32Array()
	for k in range(2, 7):
		if k >= m:
			break
		rng.seed = 7 + k
		var c := _kmeans(f, idx, G, k, rng)
		var lab := PackedInt32Array()
		for a in m:
			lab.append(_nearest(f, idx[a], G, c, k))
		var sil := _silhouette(dist, lab, m, k)
		if sil > best_sil:
			best_sil = sil
			best_k = k
			best_c = c
	if best_k == 1:                              # no clear groups: one, its typical genes
		best_c = PackedFloat32Array()
		best_c.resize(G)
		for a in m:
			for g in G:
				best_c[g] += f[idx[a] * G + g] / m
	# every plant: its nearest centre; groups ranked by weight
	var lab_all := PackedInt32Array()
	var wsum := PackedFloat32Array()
	wsum.resize(best_k)
	for i in n:
		var l := _nearest(f, i, G, best_c, best_k)
		lab_all.append(l)
		wsum[l] += success[i]
	var order := range(best_k)
	order.sort_custom(func(x, y): return wsum[x] > wsum[y])
	var rank := PackedInt32Array()
	rank.resize(best_k)
	for r in best_k:
		rank[order[r]] = r
	for i in n:
		grp[i] = rank[lab_all[i]]
	# names: the genes where its centre is furthest from the others' mean, with its medians
	var mean := PackedFloat32Array()
	mean.resize(G)
	for c in best_k:
		for g in G:
			mean[g] += best_c[c * G + g] / best_k
	for r in best_k:
		var c: int = order[r]
		var part := PackedStringArray()
		var by := []
		for g in G:
			by.append([absf(best_c[c * G + g] - mean[g]), g])
		by.sort_custom(func(x, y): return x[0] > y[0])
		for q in mini(3 if best_k > 1 else G, G):
			var g: int = gl[by[q][1]]
			var vals := PackedFloat32Array()
			for i in n:
				if lab_all[i] == c:
					vals.append(raw[g][i])
			vals.sort()
			part.append("%s %s" % [genes[g][3], _fmt(vals[vals.size() / 2]) if not vals.is_empty() else "-"])
		grp_names.append("Group %s (%s)" % [char(65 + r), ", ".join(part)])
	_gg_note = ("%d genetic groups (silhouette %.2f)" % [best_k, best_sil] if best_k > 1
			else "no clear genetic groups (best silhouette below %.2f): one group" % GG_MIN_SIL)


var _gg_note := ""


## k-means++ start, then Lloyd steps, on the sample (rows idx of f). Centres: k x G.
func _kmeans(f: PackedFloat32Array, idx: PackedInt32Array, G: int, k: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var m := idx.size()
	var c := PackedFloat32Array()
	c.resize(k * G)
	var first := idx[rng.randi() % m]
	for g in G:
		c[g] = f[first * G + g]
	var d2 := PackedFloat32Array()
	d2.resize(m)
	for j in range(1, k):
		var tot := 0.0
		for a in m:
			var best := INF
			for q in j:
				var d := 0.0
				for g in G:
					var t := f[idx[a] * G + g] - c[q * G + g]
					d += t * t
				best = minf(best, d)
			d2[a] = best
			tot += best
		var pick := rng.randf() * tot
		var chosen := idx[m - 1]
		for a in m:
			pick -= d2[a]
			if pick <= 0.0:
				chosen = idx[a]
				break
		for g in G:
			c[j * G + g] = f[chosen * G + g]
	for it in 25:
		var sum := PackedFloat32Array()
		sum.resize(k * G)
		var cnt := PackedInt32Array()
		cnt.resize(k)
		for a in m:
			var l := _nearest(f, idx[a], G, c, k)
			cnt[l] += 1
			for g in G:
				sum[l * G + g] += f[idx[a] * G + g]
		var moved := false
		for q in k:
			if cnt[q] == 0:
				continue
			for g in G:
				var v := sum[q * G + g] / cnt[q]
				if absf(v - c[q * G + g]) > 1e-5:
					moved = true
				c[q * G + g] = v
		if not moved:
			break
	return c


static func _nearest(f: PackedFloat32Array, row: int, G: int, c: PackedFloat32Array, k: int) -> int:
	var best := INF
	var bi := 0
	for q in k:
		var d := 0.0
		for g in G:
			var t := f[row * G + g] - c[q * G + g]
			d += t * t
		if d < best:
			best = d
			bi = q
	return bi


## Mean silhouette of a labelling (distances: m x m): how much closer each one is to its own
## group than to the next nearest (1: well apart, 0: overlapping).
static func _silhouette(dist: PackedFloat32Array, lab: PackedInt32Array, m: int, k: int) -> float:
	var total := 0.0
	var cnt := PackedInt32Array()
	cnt.resize(k)
	for a in m:
		cnt[lab[a]] += 1
	for q in k:
		if cnt[q] == 0:
			return -1.0
	var sums := PackedFloat32Array()
	sums.resize(k)
	for a in m:
		sums.fill(0.0)
		for b in m:
			if b != a:
				sums[lab[b]] += dist[a * m + b]
		var own := lab[a]
		if cnt[own] <= 1:
			continue
		var ai := sums[own] / (cnt[own] - 1)
		var bi := INF
		for q in k:
			if q != own:
				bi = minf(bi, sums[q] / cnt[q])
		total += (bi - ai) / maxf(maxf(ai, bi), 1e-9)
	return total / m


static func group_color(k: int) -> Color:
	return EvoGraph.STRAT_COLORS[k % EvoGraph.STRAT_COLORS.size()] if k >= 0 else OTHERS


func _show_legend() -> void:
	var t := ""
	if grp_names.is_empty():
		if _group_by.selected == 1:
			_legend.text = ("[color=#a0a0a0]No gene differs between the plants: one genetic group.[/color]"
					if lines.size() >= 10 else "[color=#a0a0a0]Too few plants to group.[/color]")
		else:
			_legend.text = ("[color=#a0a0a0]One colour: several worlds pooled (a strategy is another one in " +
					"each world).[/color]" if _worlds.size() > 1 else "")
		return
	var share := PackedFloat32Array()
	share.resize(grp_names.size() + 1)
	var tot := 0.0
	for i in grp.size():
		share[grp[i] if grp[i] >= 0 else grp_names.size()] += success[i]
		tot += success[i]
	for k in grp_names.size():
		t += "[color=#%s]■ %s %d%%[/color]   " % [group_color(k).to_html(false), grp_names[k],
				roundi(100.0 * share[k] / maxf(tot, 1e-9))]
	if share[grp_names.size()] > 0.0:
		t += "[color=#%s]■ others %d%%[/color]" % [OTHERS.to_html(false),
				roundi(100.0 * share[grp_names.size()] / maxf(tot, 1e-9))]
	_legend.text = t + ("   [color=#a0a0a0](%s%s)[/color]" % ["by biomass" if _measure.selected == 1 else "by number",
			"; " + _gg_note if _group_by.selected == 1 else ""])


## Population view: the genes' values in the strategies sown (the worlds read), as used.
func _load_sown() -> void:
	for g in genes:
		var xv := PackedFloat32Array()
		if String(g[0]).begins_with("@"):          # a state: nothing sown
			sown_x.append(xv)
			continue
		var gi := EvoWorld.trait_index(g[0])
		for w in _worlds:
			for ln in w.strategies:
				var v := EvoWorld.trait_in(w.strategies[ln]["genome"], gi)
				xv.append(log(maxf(v, 1e-4)) if g[2] else v)
		sown_x.append(xv)


## Mean of gene g in the population (weighted: by number or by biomass) and as sown (NAN:
## nothing sown), as values (log genes: their geometric mean).
func pop_means(g: int) -> Vector2:
	var sw := 0.0
	var s := 0.0
	for i in xs[g].size():
		sw += success[i]
		s += success[i] * xs[g][i]
	var now := s / sw if sw > 0.0 else NAN
	var sown := NAN
	if g < sown_x.size() and not sown_x[g].is_empty():
		sown = 0.0
		for v in sown_x[g]:
			sown += v
		sown /= sown_x[g].size()
	if genes[g][2]:
		return Vector2(exp(now), exp(sown))
	return Vector2(now, sown)


## Success divided by its world's mean (pooled worlds: each counts the same).
static func _relative(s: PackedFloat32Array) -> PackedFloat32Array:
	var mean := 0.0
	for v in s:
		mean += v
	mean /= maxi(s.size(), 1)
	var out := PackedFloat32Array()
	out.resize(s.size())
	for k in s.size():
		out[k] = s[k] / mean if mean > 0.0 else 0.0
	return out


func _set_view(k: int) -> void:
	view = k
	sel = -1
	_measure.clear()
	for m in [POP_MEASURES, MEASURES][k]:
		_measure.add_item(m)
	if k == V_POP:
		_gene_title.text = "Genes in the population"
		_gene_help.text = ("Filled: how the plants alive now are spread along each gene, by " +
				"number (each plant counts 1) or by biomass (each plant counts its mass). Grey " +
				"outline: how the strategies were sown. Below: the mean now (weighted the same " +
				"way; geometric for sizes) against the mean sown, gold when it moved: the " +
				"population moving away from the sown spread is selection at work. Colours: the " +
				"biggest strategies (as in the graph), stacked.")
		_pairs_help.text = ("Below the diagonal: every pair of genes, the plants alive now (grey: " +
				"where they are; coloured: their strategy, brighter where the weight is). Above: " +
				"rank correlation of the two genes in the population, weighted the same way " +
				"(orange: rise together, blue: one up, the other down). Click a cell for that " +
				"pair, big; click a dot there for that plant.")
	else:
		_gene_title.text = "Gene → success"
		_gene_help.text = _gene_help.get_meta("strat")
		_pairs_help.text = _pairs_help.get_meta("strat")
	_measure.select(0)
	_sample.visible = k == V_POP
	_marker_row.visible = k == V_POP
	_group_by.visible = k == V_POP
	_legend.visible = k == V_POP
	_measure_lbl.text = "Weight:" if k == V_POP else "Success:"
	_window_box.visible = k == V_STRAT
	refresh()


## The lineage of entry k (a strategy, or an individual's).
func _lineage_of(k: int) -> int:
	if k < 0 or k >= lines.size():
		return -1
	if view == V_STRAT:
		return lines[k]
	return int(_rec[k * EvoWorld.DLS + EvoWorld.DLOG_NG])


func _ranges() -> void:
	_lo.resize(genes.size())
	_hi.resize(genes.size())
	_step.resize(genes.size())
	for g in genes.size():
		var lo := INF
		var hi := -INF
		for v in xs[g]:
			lo = minf(lo, v)
			hi = maxf(hi, v)
		if g < sown_x.size():
			for v in sown_x[g]:
				lo = minf(lo, v)
				hi = maxf(hi, v)
		if view == V_POP:                          # (the markers stay in view)
			for k in markers.size():
				var mv := marker_value(k, g)
				if not is_nan(mv):
					lo = minf(lo, mv)
					hi = maxf(hi, mv)
		# A gene that moves by steps (sizes: rule size_step; whole numbers): an even axis, one
		# slot per step, from half a step below its lowest to half a step above its highest
		_step[g] = 0.0
		var st := _step_of(String(genes[g][0]))
		if st > 0.0 and lo < INF and _on_steps(g, st):
			var v0 := roundf((exp(lo) if genes[g][2] else lo) / st) * st
			var v1 := roundf((exp(hi) if genes[g][2] else hi) / st) * st
			if roundi((v1 - v0) / st) < STEPS_MAX:
				_step[g] = st
				_lo[g] = v0 - 0.5 * st
				_hi[g] = v1 + 0.5 * st
				continue
		if hi - lo < 1e-6 * maxf(absf(hi), 1.0):     # (all the same: a range around it)
			var pad := 0.1 if genes[g][2] else maxf(absf(lo) * 0.1, 0.05)
			lo -= pad
			hi += pad
		_lo[g] = lo
		_hi[g] = hi


## The smallest change of a gene (as EvoGenome.mutate moves it); 0: any.
func _step_of(id: String) -> float:
	var k := EvoRegistry.index_of(id)
	if k < 0:
		return 1.0 if id == "stages" else 0.0
	var d: Dictionary = EvoRegistry.GENES[k]
	if d.get("steps", false):
		return float(world.rules.get("size_step", 0.25)) if world != null else 0.0
	return 1.0 if d.get("int", false) else float(d.get("step", 0.0))


## Are all of gene g's values on its steps? (Strategies sown before a rule change may not be.)
func _on_steps(g: int, st: float) -> bool:
	for v in raw[g]:
		if absf(v / st - roundf(v / st)) > 0.02:
			return false
	return true


## How many slots gene g's axis has: one per step, else `smooth`.
func slots(g: int, smooth: int) -> int:
	return maxi(roundi((_hi[g] - _lo[g]) / _step[g]), 1) if _step[g] > 0.0 else smooth


## Individuals: per pair below the diagonal, how many plants and how much success per bin.
func _densities() -> void:
	var n := lines.size()
	var G := genes.size()
	var bins: Array[PackedInt32Array] = []
	for g in G:
		var b := PackedInt32Array()
		b.resize(n)
		for i in n:
			b[i] = clampi(int(frac(g, xs[g][i]) * slots(g, BINS)), 0, slots(g, BINS) - 1)
		bins.append(b)
	for row in G:
		for col in row:
			var cnt := PackedFloat32Array()
			var suc := PackedFloat32Array()
			var col_r := PackedColorArray()           # success-weighted colour of its groups
			var nx := slots(col, BINS)
			var ny := slots(row, BINS)
			cnt.resize(nx * ny)
			suc.resize(nx * ny)
			col_r.resize(nx * ny)
			var bx := bins[col]
			var by := bins[row]
			for i in n:
				var k := by[i] * nx + bx[i]
				cnt[k] += 1.0
				suc[k] += success[i]
				col_r[k] += group_color(grp[i] if i < grp.size() else -1) * success[i]
			dens[row * G + col] = [cnt, suc, col_r]


## Per-capita growth rate r = d ln N / dt over the last `win` s (N + 0.5: an extinction in
## the window counts). Died out before the window (_gone_early): its decline from its start
## to extinction, shown but worth nothing. NAN: it never had a plant.
func _growth(t: PackedFloat32Array, a: PackedFloat32Array, win: float) -> float:
	_gone_early = false
	var off := t.size() - a.size()
	if off < 0 or a.size() < 2:
		return NAN
	var last := a.size() - 1
	var t_end := t[off + last]
	var k0 := 0                                   # the last sample at or before the window start
	for k in a.size():
		if t[off + k] <= t_end - win:
			k0 = k
	k0 = mini(k0, last - 1)
	if a[k0] > 0.0 or a[last] > 0.0:
		return log((a[last] + 0.5) / (a[k0] + 0.5)) / maxf(t_end - t[off + k0], 1e-3)
	var first := -1                               # died out before the window
	var gone := -1
	for k in a.size():
		if a[k] > 0.0:
			if first < 0:
				first = k
			gone = k + 1
	if first < 0:
		return NAN
	_gone_early = true
	gone = mini(gone, last)
	return log(0.5 / a[first]) / maxf(t[off + gone] - t[off + first], 1e-3)


## When a strategy died out: the first sample without plants after its last with (INF: alive
## now; -1: it never had a plant).
static func _extinct_at(t: PackedFloat32Array, a: PackedFloat32Array, now_alive: bool) -> float:
	if now_alive:
		return INF
	var off := t.size() - a.size()
	if off < 0:
		return -1.0
	var last := -1
	for k in a.size():
		if a[k] > 0.0:
			last = k
	if last < 0:
		return -1.0
	return t[off + mini(last + 1, a.size() - 1)]


## Extinction order: the part of the other strategies each outlived (ties: half). 1 = the
## last to die out (the survivors share the top). It does not grow with the run time.
static func _order(ext: PackedFloat32Array) -> PackedFloat32Array:
	var n := ext.size()
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var s := 0.0
		for j in n:
			if j == i:
				continue
			if ext[j] < ext[i]:
				s += 1.0
			elif ext[j] == ext[i]:
				s += 0.5
		out[i] = s / maxi(n - 1, 1)
	return out


## Mean of a series over its last `win` s.
static func _mean_last(t: PackedFloat32Array, a: PackedFloat32Array, win: float) -> float:
	var off := t.size() - a.size()
	if off < 0 or a.is_empty():
		return 0.0
	var t_end := t[t.size() - 1]
	var s := 0.0
	var n := 0
	for k in range(a.size() - 1, -1, -1):
		if t[off + k] < t_end - win:
			break
		s += a[k]
		n += 1
	return s / maxi(n, 1)


## The measure of entry k, in words.
func value_text(k: int) -> String:
	var v := shown[k]
	if view == V_POP:
		return "mass %s" % _fmt(_rec[k * EvoWorld.DLS + EvoWorld.DLOG_NG + 3])
	match _measure.selected:
		M_R:
			if is_nan(v):
				return "never established"
			if alive[k] == 0 and success[k] <= 0.0:
				return "died out before the window (it declined at r %+.3f /s): success 0" % v
			return "growth rate r %+.3f /s (x%s over %d s)" % [v, _fmt(exp(clampf(v * _window.value, -30.0, 30.0))), int(_window.value)]
		M_LRS:
			if is_nan(v):
				return "no plant has died yet (no completed life)"
			return "%.2f offspring per plant" % v
		M_LIGHT:
			return "%.1f%% of the light intercepted" % (100.0 * v)
		M_ORDER:
			return "outlived %d%% of the strategies%s" % [roundi(100.0 * v), " (still alive)" if alive[k] == 1 else ""]
	return "%s %s" % [MEASURES[_measure.selected].to_lower(), _fmt(v)]


## Area under a biomass curve (graph samples; the curve ends at the latest sample).
static func _area(t: PackedFloat32Array, a: PackedFloat32Array) -> float:
	var off := t.size() - a.size()
	if off < 0:
		return 0.0
	var s := 0.0
	for k in a.size() - 1:
		s += 0.5 * (a[k] + a[k + 1]) * (t[off + k + 1] - t[off + k])
	return s


## From its first to its last sample with plants (to now if still alive).
static func _survived(t: PackedFloat32Array, a: PackedFloat32Array, now_alive: bool, now: float) -> float:
	var off := t.size() - a.size()
	if off < 0 or a.is_empty():
		return 0.0
	var first := -1
	var last := -1
	for k in a.size():
		if a[k] > 0.0:
			if first < 0:
				first = k
			last = k
	if first < 0:
		return 0.0
	var end := now if now_alive else t[off + last]
	return maxf(end - t[off + first], 0.0)


## Selection gradients, and correlations among the successful.
func _stats() -> void:
	var n := lines.size()
	var G := genes.size()
	beta.resize(G)
	gamma.resize(G)
	rho.clear()
	cross.clear()
	var mean_s := 0.0
	for v in success:
		mean_s += v
	mean_s /= n
	var w := PackedFloat32Array()
	w.resize(n)
	for i in n:
		w[i] = success[i] / mean_s if mean_s > 0.0 else 0.0
	# standardised genes
	var z: Array[PackedFloat32Array] = []
	for g in G:
		var x := xs[g]
		var mu := 0.0
		for v in x:
			mu += v
		mu /= n
		var sd := 0.0
		for v in x:
			sd += (v - mu) * (v - mu)
		sd = sqrt(sd / n)
		var zz := PackedFloat32Array()
		zz.resize(n)
		for i in n:
			zz[i] = (x[i] - mu) / maxf(sd, 1e-9)
		z.append(zz)
	for g in G:
		var b := 0.0
		for i in n:
			b += w[i] * z[g][i]
		beta[g] = b / n
		gamma[g] = 2.0 * _quad(z[g], w)
	# the successful: their ranks per gene
	var idx := PackedInt32Array()
	for i in n:
		if success[i] > 0.0:
			idx.append(i)
	n_success = idx.size()
	var wt := PackedFloat32Array()
	for i in idx:
		wt.append(success[i])
	var ranks: Array[PackedFloat32Array] = []
	for g in G:
		var sub := PackedFloat32Array()
		for i in idx:
			sub.append(xs[g][i])
		ranks.append(_ranks(sub))
	for a in G:
		var row_r := PackedFloat32Array()
		var row_c := PackedFloat32Array()
		row_r.resize(G)
		row_c.resize(G)
		for b in G:
			if a == b:
				row_r[b] = 1.0
				continue
			row_r[b] = _wpearson(ranks[a], ranks[b], wt) if idx.size() >= 3 else NAN
			row_c[b] = _slope_on_product(z[a], z[b], w)
		rho.append(row_r)
		cross.append(row_c)


## c in w = a + b z + c z² (least squares).
static func _quad(z: PackedFloat32Array, w: PackedFloat32Array) -> float:
	var s := PackedFloat64Array()
	s.resize(5)
	var t := PackedFloat64Array()
	t.resize(3)
	for i in z.size():
		var p := 1.0
		for k in 5:
			s[k] += p
			if k < 3:
				t[k] += w[i] * p
			p *= z[i]
	var A := [[s[0], s[1], s[2], t[0]], [s[1], s[2], s[3], t[1]], [s[2], s[3], s[4], t[2]]]
	for c in 3:                                   # Gauss, with pivoting
		var piv := c
		for r in range(c + 1, 3):
			if absf(A[r][c]) > absf(A[piv][c]):
				piv = r
		var tmp = A[c]
		A[c] = A[piv]
		A[piv] = tmp
		if absf(A[c][c]) < 1e-12:
			return 0.0
		for r in range(c + 1, 3):
			var f: float = A[r][c] / A[c][c]
			for k in range(c, 4):
				A[r][k] -= f * A[c][k]
	var x := [0.0, 0.0, 0.0]
	for r in range(2, -1, -1):
		var v: float = A[r][3]
		for k in range(r + 1, 3):
			v -= A[r][k] * x[k]
		x[r] = v / A[r][r]
	return x[2]


## Slope of w on za·zb (the pair's gamma: high with high wins when +).
static func _slope_on_product(za: PackedFloat32Array, zb: PackedFloat32Array, w: PackedFloat32Array) -> float:
	var n := za.size()
	var mp := 0.0
	var mw := 0.0
	for i in n:
		mp += za[i] * zb[i]
		mw += w[i]
	mp /= n
	mw /= n
	var cov := 0.0
	var v := 0.0
	for i in n:
		var p := za[i] * zb[i] - mp
		cov += p * (w[i] - mw)
		v += p * p
	return cov / v if v > 1e-12 else 0.0


## Ranks (1..n, ties: their mean rank).
static func _ranks(x: PackedFloat32Array) -> PackedFloat32Array:
	var n := x.size()
	var order := []
	for i in n:
		order.append(i)
	order.sort_custom(func(p, q): return x[p] < x[q])
	var r := PackedFloat32Array()
	r.resize(n)
	var k := 0
	while k < n:
		var j := k
		while j + 1 < n and x[order[j + 1]] == x[order[k]]:
			j += 1
		for m in range(k, j + 1):
			r[order[m]] = 0.5 * (k + j) + 1.0
		k = j + 1
	return r


static func _wpearson(a: PackedFloat32Array, b: PackedFloat32Array, w: PackedFloat32Array) -> float:
	var sw := 0.0
	var ma := 0.0
	var mb := 0.0
	for i in a.size():
		sw += w[i]
		ma += w[i] * a[i]
		mb += w[i] * b[i]
	if sw <= 0.0:
		return NAN
	ma /= sw
	mb /= sw
	var cab := 0.0
	var caa := 0.0
	var cbb := 0.0
	for i in a.size():
		cab += w[i] * (a[i] - ma) * (b[i] - mb)
		caa += w[i] * (a[i] - ma) * (a[i] - ma)
		cbb += w[i] * (b[i] - mb) * (b[i] - mb)
	if caa <= 1e-12 or cbb <= 1e-12:
		return NAN
	return cab / sqrt(caa * cbb)


# --- views ---------------------------------------------------------------------------------

func _rebuild_minis() -> void:
	if _minis.get_child_count() != genes.size():
		for c in _minis.get_children():
			c.queue_free()
		for g in genes.size():
			var p := GenePlot.new()
			p.a = self
			p.g = g
			_minis.add_child(p)
	for c in _minis.get_children():
		c.queue_redraw()


func _show_detail() -> void:
	var k := sel
	_open_btn.visible = k >= 0 and k < lines.size()
	if not _open_btn.visible:
		_detail.text = "Click a dot in the big plot to see that %s." % ("strategy" if view == V_STRAT else "plant")
		return
	var w := _src(k)
	var where := " in %s" % w.name if _worlds.size() > 1 else ""
	var parts := PackedStringArray()
	for g in genes.size():
		parts.append("%s %s" % [genes[g][3], _fmt(raw[g][k])])
	var ln := _lineage_of(k)
	if view != V_STRAT:
		var who: String = w.strategies[ln]["name"] if w.strategies.has(ln) else "lineage %d" % ln
		_detail.text = "A plant of %s%s (%s): %s.\n%s." % [who, where,
				"height %s m" % _fmt(_rec[k * EvoWorld.DLS + EvoWorld.DLOG_NG + 6]),
				value_text(k), ", ".join(parts)]
		return
	var extra := ""
	var c: PackedFloat64Array = w.lineage_stats().get(ln, PackedFloat64Array())
	if not c.is_empty():
		extra = "  ·  %d offspring established, %d died" % [int(c[0]), int(c[1])]
	_detail.text = "%s%s (%s): %s%s.\nGenes as sown: %s." % [w.strategies[ln]["name"], where,
			"alive" if alive[k] == 1 else "died out", value_text(k), extra, ", ".join(parts)]


func max_success() -> float:
	var m := 0.0
	for v in success:
		m = maxf(m, v)
	return m


## 0..1 along gene g (its values as used, min to max over the strategies; by steps: evenly).
func frac(g: int, x: float) -> float:
	if _step[g] > 0.0 and genes[g][2]:
		x = exp(x)
	return (x - _lo[g]) / maxf(_hi[g] - _lo[g], 1e-9)


## Round values to mark along gene g: [value as used, label].
func ticks(g: int) -> Array:
	var lo := INF
	var hi := -INF
	for v in raw[g]:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var out := []
	if _step[g] > 0.0:                            # its steps (every one, or every 2nd, 5th...)
		var n := slots(g, 1)
		var every := 1
		for e in [1, 2, 4, 5, 8]:
			every = e
			if n <= 9 * e:
				break
		for k in range(0, n, every):
			var v := _lo[g] + (k + 0.5) * _step[g]
			out.append([log(maxf(v, 1e-4)) if genes[g][2] else v, _fmt(v)])
		return out
	if genes[g][2]:
		for v in LOG_TICKS:
			if v >= lo and v <= hi:
				out.append([log(v), _fmt(v)])
	else:
		for k in 5:
			var v := lo + (hi - lo) * k / 4.0
			out.append([v, _fmt(v)])
	return out


static func _fmt(v: float) -> String:
	if absf(v) >= 100.0:
		return "%d" % roundi(v)
	if absf(v) >= 10.0:
		return "%.1f" % v
	if absf(v) < 0.1 and v != 0.0:
		return "%.3f" % v
	return "%.2f" % v


## The markers' buttons and list (Population view).
func _marker_bar() -> Control:
	var add := Button.new()
	add.text = "Add marker"
	add.tooltip_text = ("Keeps every gene's mean now (the gold line, weighted as chosen) as a coloured line " +
			"in its bars, to compare after you change something: the population's means move away from it, or not")
	add.pressed.connect(add_marker)
	_marker_row.add_child(add)
	var clr := Button.new()
	clr.text = "Clear markers"
	clr.pressed.connect(func():
		markers.clear()
		_show_markers()
		refresh())
	_marker_row.add_child(clr)
	_marker_info.bbcode_enabled = true
	_marker_info.fit_content = true
	_marker_info.scroll_active = false
	_marker_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_marker_info.add_theme_font_size_override("normal_font_size", 12)
	_marker_row.add_child(_marker_info)
	_show_markers()
	return _marker_row


## A marker now: every gene's mean (as the "now" under its bars), the time and the world(s).
func add_marker() -> void:
	if genes.is_empty():
		return
	var vals := {}
	for g in genes.size():
		var v := pop_means(g).x
		if not is_nan(v):
			vals[String(genes[g][0])] = v
	var t := 0.0
	for w in _worlds:
		t = maxf(t, w.time)
	markers.append({"vals": vals, "label": "M%d · t %d s" % [markers.size() + 1, int(t)]})
	if markers.size() > MARKER_COLORS.size():
		markers.remove_at(0)
	_show_markers()
	refresh()


func _show_markers() -> void:
	if markers.is_empty():
		_marker_info.text = "[color=#ffffff99]No marker: add one to keep the means now as a line in each gene's bars.[/color]"
		return
	var parts: Array[String] = []
	for k in markers.size():
		parts.append("[color=#%s]▎%s[/color]" % [MARKER_COLORS[k].to_html(false), markers[k]["label"]])
	_marker_info.text = "   ".join(parts)


## Marker k's value of gene g (NAN: none), as used (log genes: its log).
func marker_value(k: int, g: int) -> float:
	var v = markers[k]["vals"].get(String(genes[g][0]), NAN)
	if is_nan(v):
		return NAN
	return log(maxf(v, 1e-9)) if genes[g][2] else float(v)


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


## One gene: sown spread (outline) and success (filled), beta and gamma.
class GenePlot extends Control:
	const BINS := 10                              # (a smooth gene; else one bar per step)
	var a: EvoAnalysis
	var g := 0

	func _ready() -> void:
		custom_minimum_size = Vector2(132, 96)
		mouse_filter = Control.MOUSE_FILTER_STOP
		tooltip_text = "Click: this gene along the bottom of the big pair plot"

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			if g != a.zoom.y:
				a.zoom.x = g
				a._zoom_view.queue_redraw()
				a._matrix.queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.04))
		if g >= a.genes.size():
			return
		var font := get_theme_default_font()
		draw_string(font, Vector2(4, 12), String(a.genes[g][3]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, EvoTheme.ACCENT)
		var n := a.lines.size()
		var nb := a.slots(g, BINS)
		var sown := PackedFloat32Array()
		var won := PackedFloat32Array()
		sown.resize(nb)
		won.resize(nb)
		var tot := 0.0
		var pop := a.view == EvoAnalysis.V_POP
		if pop:                                   # outline: as sown
			var sx: PackedFloat32Array = a.sown_x[g] if g < a.sown_x.size() else PackedFloat32Array()
			for v in sx:
				sown[clampi(int(a.frac(g, v) * nb), 0, nb - 1)] += 1.0 / sx.size()
		var NG := a.grp_names.size() + 1          # population: per group (the last: the others)
		var part := PackedFloat32Array()
		if pop:
			part.resize(nb * NG)
		for i in n:
			var b := clampi(int(a.frac(g, a.xs[g][i]) * nb), 0, nb - 1)
			if not pop:
				sown[b] += 1.0 / n
			else:
				var k: int = a.grp[i] if i < a.grp.size() and a.grp[i] >= 0 else NG - 1
				part[b * NG + k] += a.success[i]
			won[b] += a.success[i]
			tot += a.success[i]
		var top := 0.0
		for b in nb:
			if tot > 0.0:
				won[b] /= tot
			top = maxf(top, maxf(sown[b], won[b]))
		var area := Rect2(4, 16, size.x - 8, size.y - 44)
		var bw := area.size.x / nb
		for b in nb:
			var hw := area.size.y * won[b] / maxf(top, 1e-9)
			var hs := area.size.y * sown[b] / maxf(top, 1e-9)
			var x := area.position.x + b * bw
			if pop and tot > 0.0:                 # stacked by strategy
				var y := area.end.y
				for k in NG:
					var h := area.size.y * part[b * NG + k] / tot / maxf(top, 1e-9)
					if h <= 0.0:
						continue
					var c := EvoAnalysis.group_color(k if k < NG - 1 else -1) if NG > 1 else EvoAnalysis.WIN
					draw_rect(Rect2(x + 1, y - h, bw - 2, h), Color(c, 0.8))
					y -= h
			else:
				draw_rect(Rect2(x + 1, area.end.y - hw, bw - 2, hw), Color(EvoAnalysis.WIN, 0.75))
			draw_rect(Rect2(x + 1, area.end.y - hs, bw - 2, hs), Color(1, 1, 1, 0.45), false, 1.0)
		# the ends of its range (lowest and highest value among them): the bins span it
		var lo := INF
		var hi := -INF
		for v in a.raw[g]:
			lo = minf(lo, v)
			hi = maxf(hi, v)
		if pop:                                   # (the range spans the sown values too)
			lo = exp(a._lo[g]) if a.genes[g][2] else a._lo[g]
			hi = exp(a._hi[g]) if a.genes[g][2] else a._hi[g]
		if a._step[g] > 0.0:                      # (by steps: its first and last)
			lo = a._lo[g] + 0.5 * a._step[g]
			hi = a._hi[g] - 0.5 * a._step[g]
		var s_lo := EvoAnalysis._fmt(lo)
		var s_hi := EvoAnalysis._fmt(hi)
		draw_string(font, Vector2(4, area.end.y + 11), s_lo, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, EvoTheme.DIM)
		draw_string(font, Vector2(size.x - 4 - font.get_string_size(s_hi, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x, area.end.y + 11),
				s_hi, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, EvoTheme.DIM)
		if pop:
			var mm := a.pop_means(g)
			var moved := not is_nan(mm.y) and absf(a.frac(g, log(mm.x) if a.genes[g][2] else mm.x)
					- a.frac(g, log(mm.y) if a.genes[g][2] else mm.y)) > 0.1
			draw_string(font, Vector2(4, size.y - 4), "now %s" % EvoAnalysis._fmt(mm.x),
					HORIZONTAL_ALIGNMENT_LEFT, -1, 11, EvoAnalysis.WIN if moved else Color(1, 1, 1, 0.7))
			if not is_nan(mm.y):
				draw_string(font, Vector2(size.x * 0.55, size.y - 4), "sown %s" % EvoAnalysis._fmt(mm.y),
						HORIZONTAL_ALIGNMENT_LEFT, -1, 11, EvoTheme.DIM)
			for k in a.markers.size():            # markers: the means then, dashed
				var mv: float = a.marker_value(k, g)
				if is_nan(mv):
					continue
				var mx := area.position.x + clampf(a.frac(g, mv), 0.0, 1.0) * area.size.x
				draw_dashed_line(Vector2(mx, area.position.y - 2), Vector2(mx, area.end.y),
						EvoAnalysis.MARKER_COLORS[k], 2.0, 4.0)
			# the two means as ticks: white = sown, gold = now
			for q in [[mm.y, Color(1, 1, 1, 0.8)], [mm.x, EvoAnalysis.WIN]]:
				if is_nan(q[0]):
					continue
				var fx: float = a.frac(g, log(q[0]) if a.genes[g][2] else q[0])
				var x := area.position.x + clampf(fx, 0.0, 1.0) * area.size.x
				draw_line(Vector2(x, area.position.y - 2), Vector2(x, area.end.y), q[1], 2.0)
			return
		var bt := a.beta[g]
		var gm := a.gamma[g]
		draw_string(font, Vector2(4, size.y - 4), "β %+.2f" % bt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11,
				_strength(bt))
		draw_string(font, Vector2(size.x * 0.5, size.y - 4), "γ %+.2f" % gm, HORIZONTAL_ALIGNMENT_LEFT, -1, 11,
				_strength(gm))

	static func _strength(v: float) -> Color:
		var c := EvoAnalysis.POS if v > 0.0 else EvoAnalysis.NEG
		return Color(1, 1, 1, 0.5).lerp(c, clampf(absf(v) / 0.4, 0.0, 1.0))


## The scatterplot matrix: dots below the diagonal, weighted Spearman above.
class PairMatrix extends Control:
	var a: EvoAnalysis

	func _ready() -> void:
		custom_minimum_size = Vector2(540, 540)
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _cell() -> float:
		return minf(size.x, size.y) / maxi(a.genes.size(), 1)

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			var c := _cell()
			var col := int(e.position.x / c)
			var row := int(e.position.y / c)
			var n := a.genes.size()
			if col < n and row < n and col != row:
				# below: x = column gene, y = row gene; above: the same pair
				a.zoom = Vector2i(col, row) if row > col else Vector2i(row, col)
				queue_redraw()
				a._zoom_view.queue_redraw()

	func _draw() -> void:
		var n := a.genes.size()
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.3))
		if n < 2:
			draw_string(get_theme_default_font(), Vector2(10, 20), "Needs 2 genes that differ between the strategies.")
			return
		var font := get_theme_default_font()
		var c := _cell()
		var big := a.max_success()
		var k_sel := a.sel if a.sel < a.lines.size() else -1
		for row in n:
			for col in n:
				var r := Rect2(col * c, row * c, c, c).grow(-1.0)
				if row == col:
					draw_rect(r, Color(1, 1, 1, 0.06))
					var nm := String(a.genes[row][3])
					var fs := 11 if c >= 34 else 9
					var tw := font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
					draw_string(font, Vector2(r.position.x + (r.size.x - tw) * 0.5, r.get_center().y + 4), nm,
							HORIZONTAL_ALIGNMENT_LEFT, -1, fs, EvoTheme.ACCENT)
				elif row < col:                       # above: Spearman
					var v: float = a.rho[row][col]
					if is_nan(v):
						draw_rect(r, Color(1, 1, 1, 0.03))
					else:
						var cc := EvoAnalysis.POS if v > 0.0 else EvoAnalysis.NEG
						draw_rect(r, Color(cc, clampf(absf(v), 0.05, 1.0) * 0.85))
						if c >= 30:
							var s := "%+.2f" % v
							var tw := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x
							draw_string(font, Vector2(r.get_center().x - tw * 0.5, r.get_center().y + 3), s,
									HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1, 1, 1, 0.85))
				elif a.dens.has(row * n + col):       # below, many plants: densities
					draw_rect(r, Color(1, 1, 1, 0.025))
					var d: Array = a.dens[row * n + col]
					var cnt: PackedFloat32Array = d[0]
					var suc: PackedFloat32Array = d[1]
					var cr: PackedColorArray = d[2]
					var coloured := not a.grp_names.is_empty()
					var mc := 0.0
					var ms := 0.0
					for k in cnt.size():
						mc = maxf(mc, cnt[k])
						ms = maxf(ms, suc[k])
					var nx := a.slots(col, EvoAnalysis.BINS)
					var ny := a.slots(row, EvoAnalysis.BINS)
					var bw := r.size.x / nx
					var bh := r.size.y / ny
					for by in ny:
						for bx in nx:
							var k := by * nx + bx
							if cnt[k] <= 0.0:
								continue
							var q := Rect2(r.position.x + bx * bw, r.end.y - (by + 1) * bh, bw, bh)
							draw_rect(q, Color(1, 1, 1, 0.08 + 0.35 * sqrt(cnt[k] / mc)))
							if suc[k] > 0.0:
								var cc: Color = cr[k] / suc[k] if coloured else EvoAnalysis.WIN
								draw_rect(q, Color(cc, 0.9 * sqrt(suc[k] / maxf(ms, 1e-9))))
				else:                                 # below: dots, x = col gene, y = row gene
					draw_rect(r, Color(1, 1, 1, 0.025))
					for pass_ in 2:                   # the dead first, under
						for i in a.lines.size():
							if (a.alive[i] == 1) != (pass_ == 1):
								continue
							var p := Vector2(r.position.x + 2 + a.frac(col, a.xs[col][i]) * (r.size.x - 4),
									r.end.y - 2 - a.frac(row, a.xs[row][i]) * (r.size.y - 4))
							if a.alive[i] == 1:
								var f := sqrt(a.success[i] / maxf(big, 1e-9))
								var rad := (0.6 + 1.8 * f) * c / 40.0
								draw_circle(p, rad, Color(EvoAnalysis.WIN, 0.2 + 0.8 * f))
							else:
								draw_circle(p, 0.7, Color(1, 1, 1, 0.25))
					if k_sel >= 0:
						var p := Vector2(r.position.x + 2 + a.frac(col, a.xs[col][k_sel]) * (r.size.x - 4),
								r.end.y - 2 - a.frac(row, a.xs[row][k_sel]) * (r.size.y - 4))
						draw_arc(p, 2.0 * c / 40.0 + 1.0, 0.0, TAU, 12, Color(1, 1, 1, 0.9), 1.0)
		# the pair shown big: both of its cells outlined
		for cell in [Vector2i(a.zoom.x, a.zoom.y), Vector2i(a.zoom.y, a.zoom.x)]:
			draw_rect(Rect2(cell.x * c, cell.y * c, c, c), Color.WHITE, false, 1.5)


## One pair of genes, big: dots by success, the selected one lit; click: select.
class PairZoom extends Control:
	var a: EvoAnalysis
	const M := Vector2(40, 22)                    # left, bottom margins

	func _ready() -> void:
		custom_minimum_size = Vector2(400, 380)
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _pt(i: int) -> Vector2:
		var gx := a.zoom.x
		var gy := a.zoom.y
		return Vector2(M.x + a.frac(gx, a.xs[gx][i]) * (size.x - M.x - 10),
				size.y - M.y - a.frac(gy, a.xs[gy][i]) * (size.y - M.y - 26))

	func _rad(i: int, big: float) -> float:
		return 2.5 + 8.0 * sqrt(a.success[i] / maxf(big, 1e-9)) if a.alive[i] == 1 else 2.0

	## Population: the radius of the biggest dot: it fills its slot when both genes move by steps.
	func _big() -> float:
		if a._step[a.zoom.x] <= 0.0 or a._step[a.zoom.y] <= 0.0:
			return 19.0
		return clampf(0.5 * minf((size.x - M.x - 10) / a.slots(a.zoom.x, 1), (size.y - M.y - 26) / a.slots(a.zoom.y, 1)), 5.0, 45.0)

	## Population: the plants on the same spot (clones), one dot: [position, weight summed,
	## a plant of it, its group], the biggest first.
	func _clumps() -> Array:
		var by := {}
		for i in a.lines.size():
			var p := _pt(i).round()
			var g: int = a.grp[i] if i < a.grp.size() else -1
			var key := Vector3i(int(p.x), int(p.y), g)
			if not by.has(key):
				by[key] = [p, 0.0, i, g]
			by[key][1] += a.success[i]
		var out := by.values()
		out.sort_custom(func(x, y): return x[1] > y[1])
		return out

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			if a.genes.size() < 2:
				return
			if a.view == EvoAnalysis.V_POP:
				var cl := _clumps()
				var top: float = cl[0][1] if not cl.is_empty() else 1.0
				var pick := -1
				var pd := 10.0
				for c in cl:
					var d: float = (c[0] as Vector2).distance_to(e.position) - (3.0 + (_big() - 3.0) * sqrt(c[1] / maxf(top, 1e-9)))
					if d < pd:
						pd = d
						pick = c[2]
				if pick >= 0:
					a.select(pick)
				return
			var big := a.max_success()
			var best := -1
			var bd := 10.0
			for i in a.lines.size():
				var d := _pt(i).distance_to(e.position) - _rad(i, big)
				if d < bd:
					bd = d
					best = i
			if best >= 0:
				a.select(best)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.3))
		if a.genes.size() < 2:
			return
		var font := get_theme_default_font()
		var gx := a.zoom.x
		var gy := a.zoom.y
		var dim := Color(1, 1, 1, 0.45)
		for t in a.ticks(gx):
			var x := M.x + a.frac(gx, t[0]) * (size.x - M.x - 10)
			draw_line(Vector2(x, 22), Vector2(x, size.y - M.y), Color(1, 1, 1, 0.06))
			draw_string(font, Vector2(x - 8, size.y - 6), t[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, dim)
		for t in a.ticks(gy):
			var y := size.y - M.y - a.frac(gy, t[0]) * (size.y - M.y - 26)
			draw_line(Vector2(M.x, y), Vector2(size.x - 10, y), Color(1, 1, 1, 0.06))
			draw_string(font, Vector2(2, y + 4), t[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, dim)
		var nx := String(a.genes[gx][3])
		var ny := String(a.genes[gy][3])
		var r: float = a.rho[gx][gy]
		var head := "%s (up) × %s (along): rank corr. among the successful %s · γ of the pair %+.2f" % [
				ny, nx, "—" if is_nan(r) else "%+.2f" % r, a.cross[gx][gy]]
		if a.view == EvoAnalysis.V_POP:
			head = "%s (up) × %s (along): rank corr. in the population %s" % [ny, nx, "—" if is_nan(r) else "%+.2f" % r]
		draw_string(font, Vector2(6, 14), head, HORIZONTAL_ALIGNMENT_LEFT, size.x - 12, 11, EvoTheme.ACCENT)
		var big := a.max_success()
		if a.view == EvoAnalysis.V_POP:           # clones merged: size = their weight summed
			var cl := _clumps()
			var top: float = cl[0][1] if not cl.is_empty() else 1.0
			var tot := 0.0
			for c in cl:
				tot += c[1]
			for c in cl:
				var rad := 3.0 + (_big() - 3.0) * sqrt(c[1] / maxf(top, 1e-9))
				var col := EvoAnalysis.group_color(c[3]) if not a.grp_names.is_empty() else EvoAnalysis.WIN
				draw_circle(c[0], rad, Color(col, 0.75))
				draw_arc(c[0], rad, 0.0, TAU, 24, Color(0, 0, 0, 0.5), 1.0)
				if rad > 10.0:
					var t := "%d%%" % roundi(100.0 * c[1] / maxf(tot, 1e-9))
					var tw := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
					draw_string(font, c[0] + Vector2(-tw * 0.5, 4), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0, 0, 0, 0.85))
			var ks := a.sel
			if ks >= 0 and ks < a.lines.size():
				draw_arc(_pt(ks), 6.0, 0.0, TAU, 24, Color.WHITE, 1.5)
			return
		for pass_ in 2:
			for i in a.lines.size():
				if (a.alive[i] == 1) != (pass_ == 1):
					continue
				var base := EvoAnalysis.WIN
				if a.view == EvoAnalysis.V_POP and not a.grp_names.is_empty() and i < a.grp.size():
					base = EvoAnalysis.group_color(a.grp[i])
				var c := Color(base, 0.25 + 0.6 * sqrt(a.success[i] / maxf(big, 1e-9))) if a.alive[i] == 1 else Color(1, 1, 1, 0.22)
				draw_circle(_pt(i), _rad(i, big), c)
		var k := a.sel
		if k >= 0 and k < a.lines.size():
			draw_arc(_pt(k), _rad(k, big) + 3.0, 0.0, TAU, 32, Color.WHITE, 1.5)


## The clades (EvoWorld: descent) over time: one lane per shown clade, in tree order (a
## clade under its parent), its band's height its plants alive, a link from its parent's lane
## where it was founded.
class AncestryTree extends Control:
	const LANE_MIN := 9.0
	const LANE_MAX := 22.0
	const LEFT := 46.0
	var a: EvoAnalysis
	var order := PackedInt32Array()            # shown clades, tree order (a lane each)
	var dparent := {}                          # shown clade -> its shown parent (-1: root)
	var series := {}                           # shown clade -> PackedFloat32Array per sample (folded in)
	var peak := 0.01                           # the largest share any shown clade had
	var hover := -1
	var lane := 14.0
	var _of: EvoStats                          # what it was built from: its samples and clades then
	var _ns := 0
	var _nc := 0

	## Built from another run than the one shown now (the world restarted, loaded or swapped,
	## or its clades renumbered, since)?
	func _stale() -> bool:
		var w := a.world
		return w == null or w.stats != _of or w.stats.clade_t.size() < _ns or w.clade_parent.size() < _nc

	func _ready() -> void:
		custom_minimum_size = Vector2(300, 120)
		mouse_filter = Control.MOUSE_FILTER_STOP

	func rebuild() -> void:
		order = PackedInt32Array()
		dparent = {}
		series = {}
		peak = 0.01
		var w := a.world
		_of = w.stats if w != null else null
		_ns = _of.clade_t.size() if _of != null else 0
		_nc = w.clade_parent.size() if w != null else 0
		if w == null or w.stats == null:
			queue_redraw()
			return
		var st := w.stats
		var ns := st.clade_t.size()
		for c in st.clade_hist:
			if c >= w.clade_parent.size():
				continue
			var d := st.clade_display(w, c)
			if d < 0:
				continue
			if not series.has(d):
				var z := PackedFloat32Array()
				z.resize(ns)
				series[d] = z
			var s: PackedFloat32Array = series[d]
			var h: Array = st.clade_hist[c]
			var a0 := int(h[0])
			var v: PackedFloat32Array = h[1]
			for j in v.size():
				if a0 + j < ns:
					s[a0 + j] += v[j]
			series[d] = s
		var kids := {}
		var roots: Array = []
		for d in series:
			var p := st.clade_display(w, w.clade_parent[d]) if w.clade_parent[d] >= 0 else -1
			dparent[d] = p
			if p < 0 or not series.has(p):
				roots.append(d)
			else:
				if not kids.has(p):
					kids[p] = []
				kids[p].append(d)
			var sd: PackedFloat32Array = series[d]
			for j in sd.size():                   # (as shares of the living)
				sd[j] /= maxf(st.clade_total[j], 1.0)
				peak = maxf(peak, sd[j])
			series[d] = sd
		var by_born := func(x, y): return w.clade_born[x] < w.clade_born[y] or (w.clade_born[x] == w.clade_born[y] and x < y)
		roots.sort_custom(by_born)
		for k in kids:
			kids[k].sort_custom(by_born)
		var stack: Array = roots.duplicate()
		stack.reverse()
		while not stack.is_empty():
			var c: int = stack.pop_back()
			order.append(c)
			var ch: Array = kids.get(c, []).duplicate()
			ch.reverse()
			stack.append_array(ch)
		lane = clampf(520.0 / maxf(order.size(), 1.0), LANE_MIN, LANE_MAX)
		custom_minimum_size.y = maxf(120.0, order.size() * lane + 24.0)
		if hover >= 0 and not series.has(hover):
			hover = -1
		queue_redraw()

	func _tx(t: float, t0: float, t1: float) -> float:
		return LEFT + (t - t0) / maxf(t1 - t0, 1e-6) * (size.x - LEFT - 8.0)

	func _draw() -> void:
		if a.world != null and _stale():
			rebuild()
		draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.03))
		var font := get_theme_default_font()
		var w := a.world
		if w == null or order.is_empty():
			draw_string(font, Vector2(8, 20), "waiting for data... (clades: a sample every few seconds)",
					HORIZONTAL_ALIGNMENT_LEFT, -1, 12, EvoTheme.DIM)
			return
		var st := w.stats
		var ts := st.clade_t
		var t0 := ts[0]
		var t1 := ts[ts.size() - 1]
		var row := {}
		for k in order.size():
			row[order[k]] = k
		var foc := a.clade_focus
		for k in order.size():
			var c := order[k]
			var y := 12.0 + (k + 0.5) * lane
			var col := EvoView.clade_colour(c)
			var lit := foc < 0 or _under(w, c, foc)
			if not lit:
				col = col.darkened(0.7)
			if c == hover:
				draw_rect(Rect2(0, y - lane * 0.5, size.x, lane), Color(1, 1, 1, 0.06))
			var p: int = dparent.get(c, -1)
			var xb := _tx(maxf(w.clade_born[c], t0), t0, t1)
			if p >= 0 and row.has(p):             # (from its parent's lane, where it began)
				var yp := 12.0 + (int(row[p]) + 0.5) * lane
				draw_line(Vector2(xb, yp), Vector2(xb, y), Color(col, 0.6), 1.0)
			var s: PackedFloat32Array = series[c]
			var last := s.size() - 1
			while last > 0 and s[last] <= 0.0:
				last -= 1
			var xe := _tx(ts[last], t0, t1) if last < s.size() - 1 else size.x - 8.0
			draw_line(Vector2(xb, y), Vector2(maxf(xe, xb + 1.0), y), Color(col, 0.35), 1.0)
			var cols := PackedColorArray([col, col, col, col])
			for j in s.size() - 1:                # (piece by piece: no polygon to triangulate)
				if s[j] <= 0.0 and s[j + 1] <= 0.0:
					continue
				var h0 := 0.5 * (lane - 2.0) * sqrt(s[j] / peak)   # (sqrt: the small ones seen too)
				var h1 := 0.5 * (lane - 2.0) * sqrt(s[j + 1] / peak)
				var x0 := _tx(ts[j], t0, t1)
				var x1 := _tx(ts[j + 1], t0, t1)
				draw_primitive(PackedVector2Array([Vector2(x0, y - h0), Vector2(x1, y - h1),
						Vector2(x1, y + h1), Vector2(x0, y + h0)]), cols, PackedVector2Array())
			draw_string(font, Vector2(2, y + 4), "#%d" % c, HORIZONTAL_ALIGNMENT_LEFT, LEFT - 4, 10,
					Color(col, 1.0) if lit else EvoTheme.DIM)
		var yb := size.y - 2.0
		draw_string(font, Vector2(LEFT, yb), "%.0f s" % t0, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, EvoTheme.DIM)
		draw_string(font, Vector2(size.x - 70, yb), "%.0f s" % t1, HORIZONTAL_ALIGNMENT_RIGHT, 62, 10, EvoTheme.DIM)

	static func _under(w: EvoWorld, c: int, top: int) -> bool:
		while c >= 0:
			if c == top:
				return true
			c = w.clade_parent[c]
		return false

	func _at(pos: Vector2) -> int:
		var k := int(floor((pos.y - 12.0) / lane))
		return order[k] if k >= 0 and k < order.size() else -1

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseMotion:
			var c := _at(e.position)
			if c != hover:
				hover = c
				a._tree_info.text = info(c)
				queue_redraw()
		elif e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			var c := _at(e.position)
			a.clade_focus = -1 if c == a.clade_focus else c
			if a._wcol.selected != 3:
				a._wcol.select(3)
				a._wcol_gene.visible = false
				a._wcol_scale.visible = false
			a.apply_world_colours()
			queue_redraw()

	## Clade c: when, from which, how many now, its founder's genes (and its parent's).
	func info(c: int) -> String:
		var w := a.world
		if c < 0 or w == null or c >= w.clade_parent.size() or _stale():
			return ""
		var st := w.stats
		var s: PackedFloat32Array = series.get(c, PackedFloat32Array())
		var now := s[s.size() - 1] * st.clade_total[st.clade_total.size() - 1] if s.size() > 0 else 0.0
		var p: int = dparent.get(c, -1)
		var t := "Clade #%d: founded at %.0f s%s, lineage %d. Alive now: %d (with its small sub-clades); at most %.0f%% of the living." % [
				c, w.clade_born[c], (", from #%d" % p) if p >= 0 else " (placed)", w.clade_line[c], int(now),
				100.0 * float(st.clade_peak.get(c, 0.0))]
		var last := EvoStrategies.TRAITS.size() - 1    # (the number of life stages)
		var n := clampi(roundi(_gene(w, c, 0, last)), 1, EvoRegistry.MAX_STAGES)
		var np := clampi(roundi(_gene(w, p, 0, last)), 1, EvoRegistry.MAX_STAGES) if p >= 0 else 0
		t += "\nFounder: %d life stage%s" % [n, "" if n == 1 else "s"]
		if p >= 0 and np != n:
			t += " (was %d)" % np
		for sg in n:                                # (the adult whole; the younger: what changed)
			var ps := np - 1 if sg == n - 1 else mini(sg, np - 1)
			var diff: Array = []
			for k in last:
				var dv := absf(w.clade_found[c * EvoWorld.CLADE_NF + sg * EvoWorld.CLADE_NG + k]
						- w.clade_found[p * EvoWorld.CLADE_NF + ps * EvoWorld.CLADE_NG + k]) if p >= 0 else 0.0
				if sg == n - 1 or dv > 0.05:
					diff.append([dv, k])
			diff.sort_custom(func(x, y): return x[0] > y[0])
			var parts := PackedStringArray()
			for e in diff:
				var k: int = e[1]
				var txt := "%s %s" % [EvoStrategies._short(EvoStrategies.TRAITS[k][0]), EvoGraph._fmt(_gene(w, c, sg, k))]
				if p >= 0 and float(e[0]) > 0.05:
					txt += " (was %s)" % EvoGraph._fmt(_gene(w, p, ps, k))
				parts.append(txt)
			if not parts.is_empty():
				t += "\n%s: %s" % ["Adult" if sg == n - 1 else "Stage %d" % (sg + 1), ", ".join(parts)]
		return t

	static func _gene(w: EvoWorld, c: int, s: int, k: int) -> float:
		var x := w.clade_found[c * EvoWorld.CLADE_NF + s * EvoWorld.CLADE_NG + k] / maxf(EvoWorld.CLADE_SCALE[2 * k + 1], 1e-9)
		return exp(x) if EvoWorld.CLADE_SCALE[2 * k] > 0.5 else x

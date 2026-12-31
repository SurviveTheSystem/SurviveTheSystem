class_name EvoDesignStudio
extends Control
## The design studio: edit a design's genes, see at once what it costs and earns (EvoCosts:
## energy, nutrients, compute, its life), and try it in a small test bench world of its own
## (outside the lab's simulation). Runs on its own (scene evo_designer.tscn) or over the
## lab (Designer button). Built from the registries: new genes, inputs, curves or actions
## show up here by themselves.
##
## Layout: header (name, load, save, use) / life stages (a card per stage, the rule of each
## jump between two cards, + to add one) / gene groups | genes of the shown stage's group |
## cost sheet / test bench.
## A design is a list of life stages (EvoGenome), each a full set of genes: `design` holds
## them all, `genome` the shown stage's (what the editor and the cost sheet's per-second
## parts show); its life, warnings, saving and the bench use the whole design.

signal use_design(design_name: String, genome: PackedFloat32Array)
signal design_saved(design_name: String)
signal design_deleted(design_name: String)
signal closed

## A design sent from the studio run on its own to the lab ("Try in the lab"): the lab
## picks it up when it starts.
static var pending_name := ""
static var pending_genome := PackedFloat32Array()

const GROUP_NAMES := {
	"body": "Body", "metabolism": "Energy and food",
	"senses": "Senses", "lifecycle": "Life, breeding, aging", "reproduction": "Breeding",
	"aging": "Aging", "behaviour": "Behaviour",
}
const GROUP_INFO := {
	"body": "Its size. Moving and flying are not in use for now.",
	"metabolism": "Energy is sugar. Leaves make it from the air's carbon gas, water and light; eaters take it from other bodies. Living burns it, and growing builds the body of it.",
	"senses": "How far it sees, and how well it smells food from afar. A bigger range costs more computing (more neighbours to look at).",
	"lifecycle": "This life stage: how fast its stores fill (the next stage's matter, from roots or food, and its seeds), whether it makes seeds, and when it moves on (at least its min time here; then once it can pay the next body and keep that share of its store). Its children are born with the first stage's body. How many per litter, how much they vary, and when it dies of old age.",
	"reproduction": "What it puts in each offspring, how many, and how much its children vary. They land up to its crown's radius + seed_reach / sqrt(mass) m from its centre (rule).",
	"aging": "How fast it ages, one value for all its life stages. 0: immortal, it never dies of old age. From 0.1 to 1 its lifespan goes from the rule max_age to min_age. A plant that ages faster pays less upkeep: 100 % at 0, down to 1 - aging_max_saving at 1 (half, by default).",
	"behaviour": "The brain of an animal: each action scores from what it senses; the best one wins. Plants don't use it.",
}
## Gene groups shown together on one tab (the tab: the first group's).
const MERGED := {"lifecycle": ["lifecycle", "reproduction", "aging"]}
const BENCH_SIZE := Vector2(40, 40)

var embedded := false:                          # over the lab: "Use in lab", "Back to the lab"
	set(v):
		embedded = v
		if is_inside_tree():
			_use_btn.text = "Use in the lab" if v else "Try in the lab"
			_close_btn.text = "Back to the lab" if v else "Quit"
var genome := EvoGenome.make()                  # the shown life stage's genes
var design := EvoGenome.make()                  # the whole design: every life stage (EvoGenome)
var _stage := 0                                 # the life stage shown in the editor
var _stage_bar := HBoxContainer.new()
var _stage_cards: Array = []                    # per stage: its card (Button)
var _jump_infos: Array = []                     # per jump: its info Label
var _jump_spins: Array = []                     # per jump: [min time SpinBox, reserve SpinBox]
var rules: Dictionary = EvoWorld.new(1, Vector2(8, 8)).rules   # the shown world's rules (use_rules; at first: a fresh world's)

var _name_edit := LineEdit.new()
var _load_pick := OptionButton.new()
var _use_btn := Button.new()
var _close_btn := Button.new()
var _group := "body"
var _group_btns := {}
var _editor := VBoxContainer.new()
var _widgets := {}                              # gene -> {ctrl, spin, label, reset}
var _previews: Array = []
var _makeup_box := VBoxContainer.new()          # (tab Make-up)
var _energy_btns: Array[Button] = []            # Light, Food, Both
var _dirty := true
var _setting := false                           # (widgets being synced: no feedback)

# Cost sheet
var _kind := Label.new()
var _warn_card: PanelContainer
var _tabs: TabContainer                         # Costs, Warnings, Population, Test bench
var _warn_box := VBoxContainer.new()
var _energy_box := VBoxContainer.new()
var _glance_box := VBoxContainer.new()
var _size_slider := HSlider.new()               # energy per second: at this share of its adult mass
var _size_label := Label.new()          # its life at a glance: progress bars
var _stage_cost_box := VBoxContainer.new()      # cost by life stage: a column per stage
var _stage_cost_card: Control
var _nutr_box := VBoxContainer.new()
var _comp_box := VBoxContainer.new()
var _life_box := VBoxContainer.new()
var _life_chart: LifeChart
var _light_card: Control
var _light_box := VBoxContainer.new()
var _resp_chart: ResponseChart
var _env_light := HSlider.new()
var _env_food := OptionButton.new()
var _env_moving := HSlider.new()
var _env_eating := HSlider.new()
var _env_rows := {}                             # slider / pick -> [its row's controls]

# Population (EvoEquation)
var _pop_tab: Control = null
var _pop_light := HSlider.new()
var _pop_dist := HSlider.new()
var _pop_labels: Array[Label] = []
var _pop_verdict := Label.new()
var _pop_grid := GridContainer.new()
var _pop_chart: PopChart
var _pop_key := []                              # what _pop_base was worked out for
var _pop_base := {}
# With other species (EvoMix): worked out on a thread (up to a second or two)
var _mix_pick := OptionButton.new()
var _mix_names: Array[String] = []              # the others, by name
var _mix_designs: Array = []
var _mix_list := VBoxContainer.new()
var _mix_note := Label.new()
var _mix_chart: MixChart
var _mix_task := -1
var _mix_out := {}                              # the thread's answer
var _mix_key := []                              # what is shown, or being worked out

# Test bench
var _bench: EvoWorld = null
var _bench_view := EvoView.new()
var _bench_running := false
var _bench_speed := 1
var _bench_copies := SpinBox.new()
var _bench_food := OptionButton.new()
var _bench_food_n := SpinBox.new()
var _bench_info := Label.new()
var _bench_run_btn := Button.new()
var _bench_chart: BenchChart
var _bench_timer := 0.0
var _bench_us := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = EvoTheme.make()
	var bg := ColorRect.new()
	bg.color = Color(0.06, 0.07, 0.09)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	margin.add_child(col)
	col.add_child(_build_header())
	col.add_child(_build_stage_bar())
	var main := HBoxContainer.new()
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main.add_theme_constant_override("separation", 8)
	col.add_child(main)
	main.add_child(_build_groups())
	main.add_child(_build_editor())
	main.add_child(_build_sheet())
	embedded = embedded
	refresh_list()
	_show_group("body")
	_bench_reset()


## Shows a design in the studio.
## Costs, warnings, its life and the test bench: by these rules (the lab: the shown world's,
## each time the studio opens), so they say what happens in that world.
func use_rules(r: Dictionary) -> void:
	rules = r.duplicate(true)
	_sync_widgets()                               # (the lifespan next to the aging speed)
	_dirty = true


func edit(design_name: String, g: PackedFloat32Array) -> void:
	design = g.duplicate()
	_stage = 0
	genome = EvoGenome.stage(design, 0)
	_name_edit.text = design_name
	_rebuild_stages()
	_sync_widgets()
	_pick_food()
	_dirty = true


## An eater: the design it digests best becomes its food (in the costs and the bench).
func _pick_food() -> void:
	if EvoCosts.gene(genome, "bite") <= 0.05:
		return
	var all := EvoDesigns.all()
	var best := ""
	var best_v := 0.0
	for n in all:
		if n == _name_edit.text:
			continue
		var v := EvoCosts.food_value(genome, all[n], rules)
		if v > best_v:
			best_v = v
			best = n
	for pick in [_env_food, _bench_food]:
		var ob: OptionButton = pick
		for k in ob.item_count:
			if ob.get_item_text(k) == best:
				ob.select(k)


func refresh_list() -> void:
	var keep := _env_food.get_item_text(_env_food.selected) if _env_food.item_count > 0 else "Grass"
	var keep_b := _bench_food.get_item_text(_bench_food.selected) if _bench_food.item_count > 0 else "Grass"
	_load_pick.clear()
	_load_pick.add_item("Load a design…")
	_env_food.clear()
	_bench_food.clear()
	_bench_food.add_item("(none)")
	_mix_pick.clear()
	_mix_pick.add_item("Add a species…")
	for n in EvoDesigns.all():
		_load_pick.add_item(n)
		_env_food.add_item(n)
		_bench_food.add_item(n)
		_mix_pick.add_item(n)
		if n == keep:
			_env_food.select(_env_food.item_count - 1)
		if n == keep_b:
			_bench_food.select(_bench_food.item_count - 1)


func _exit_tree() -> void:
	if _mix_task >= 0:                            # (a thread may still be at work)
		WorkerThreadPool.wait_for_task_completion(_mix_task)
		_mix_task = -1


func _process(delta: float) -> void:
	if _mix_task >= 0 and WorkerThreadPool.is_task_completed(_mix_task):
		WorkerThreadPool.wait_for_task_completion(_mix_task)
		_mix_task = -1
		if _mix_key.is_empty():
			_mix_out = {}                         # (the list changed meanwhile: not its answer)
		_show_mix()
		_update_mix()                             # (something changed meanwhile: again)
	if _dirty and visible:
		_dirty = false
		_update_costs()
	if _bench != null and _bench_running and visible:
		var t0 := Time.get_ticks_usec()
		for k in _bench_speed:
			_bench.step(1.0 / 30.0)
		var n := maxi(_bench.pop.alive_count(), 1)
		_bench_us = lerpf(_bench_us, float(Time.get_ticks_usec() - t0) / _bench_speed / n, 0.1)
	_bench_timer -= delta
	if _bench_timer <= 0.0 and _bench != null:
		_bench_timer = 0.25
		_bench_update_info()


# --- Header ---------------------------------------------------------------------------------

func _build_header() -> Control:
	var bar := PanelContainer.new()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	bar.add_child(row)
	var title := Label.new()
	title.text = "Design studio"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", EvoTheme.ACCENT)
	row.add_child(title)
	row.add_child(VSeparator.new())
	_name_edit.placeholder_text = "design name"
	_name_edit.custom_minimum_size.x = 220
	row.add_child(_name_edit)
	_load_pick.custom_minimum_size.x = 220
	_load_pick.fit_to_longest_item = false
	_load_pick.item_selected.connect(_on_load)
	row.add_child(_load_pick)
	row.add_child(_btn("New", "Start again from the default design", func(): edit("New design", EvoGenome.make())))
	row.add_child(_btn("Save", "Save it (user://evo_designs): it shows in the lab's design list", _save))
	row.add_child(_btn("Delete", "Delete the saved design of this name", _ask_delete))
	_use_btn.tooltip_text = "Place it in the lab's world (pick a spot with the Place tool)"
	_use_btn.pressed.connect(_use)
	row.add_child(_use_btn)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(gap)
	_close_btn.pressed.connect(_close)
	row.add_child(_close_btn)
	return bar


func _on_load(k: int) -> void:
	if k <= 0:
		return
	var n := _load_pick.get_item_text(k)
	var all := EvoDesigns.all()
	if all.has(n):
		edit(n, all[n])
	_load_pick.select(0)


func _save() -> void:
	var n := _name_edit.text.strip_edges()
	if n == "":
		n = "Custom"
		_name_edit.text = n
	if EvoDesigns.save_design(n, design):
		refresh_list()
		design_saved.emit(n)


func _ask_delete() -> void:
	var n := _name_edit.text.strip_edges()
	var dlg: AcceptDialog = ConfirmationDialog.new()   # (an AcceptDialog when there's nothing to delete)
	if n == "" or not EvoDesigns.is_saved(n):
		dlg.free()
		dlg = AcceptDialog.new()
		dlg.dialog_text = ("\"%s\" comes with the project: it can't be deleted here." if EvoDesigns.is_ours(n) else "No saved design named \"%s\".") % n
	else:
		dlg.dialog_text = "Delete the saved design \"%s\"? Its file is removed; this can't be undone." % n
		dlg.confirmed.connect(func():
			if EvoDesigns.delete_design(n):
				refresh_list()
				design_deleted.emit(n))
	dlg.title = "Delete design"
	add_child(dlg)
	dlg.visibility_changed.connect(func(): if not dlg.visible: dlg.queue_free())
	dlg.popup_centered()


func _use() -> void:
	var n := _name_edit.text.strip_edges()
	if n == "":
		n = "Custom"
	if embedded:
		use_design.emit(n, design.duplicate())
		_close()
	else:
		pending_name = n
		pending_genome = design.duplicate()
		get_tree().change_scene_to_file("res://evo/scenes/evo_lab.tscn")


func _close() -> void:
	_bench_running = false
	if embedded:
		visible = false
		closed.emit()
	else:
		get_tree().quit()


# --- Life stages: a card per stage, the jump between two cards, + -------------------------------

func _build_stage_bar() -> Control:
	var panel := PanelContainer.new()
	var scroll := ScrollContainer.new()
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 128
	panel.add_child(scroll)
	_stage_bar.add_theme_constant_override("separation", 6)
	scroll.add_child(_stage_bar)
	_rebuild_stages()
	return panel


func _rebuild_stages() -> void:
	for c in _stage_bar.get_children():
		c.queue_free()
	_stage_cards.clear()
	_jump_infos.clear()
	_jump_spins.clear()
	var head := Label.new()
	head.text = "Life\nstages"
	head.modulate = EvoTheme.DIM
	head.tooltip_text = ("Its life, stage by stage: each stage has its own genes (click a card to edit it). Its body stays the same " +
			"during a stage; energy comes in, and its element stock fills (at most rule element_cap x its mass). Between two cards: when it " +
			"jumps. Its children are born with the first stage's body (a small first stage: a seed).")
	head.mouse_filter = Control.MOUSE_FILTER_PASS
	_stage_bar.add_child(head)
	var n := EvoGenome.stage_count(design)
	for s in n:
		if s > 0:
			_stage_bar.add_child(_jump_box(s - 1))
		_stage_bar.add_child(_stage_card(s))
	var add := _btn("+", "Add a life stage at the end: a copy of the last one (at most %d)" % EvoRegistry.MAX_STAGES, _add_stage)
	add.custom_minimum_size = Vector2(44, 44)
	add.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add.disabled = n >= EvoRegistry.MAX_STAGES
	_stage_bar.add_child(add)
	_refresh_stages()


func _stage_card(s: int) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var card := Button.new()
	card.toggle_mode = true
	card.custom_minimum_size = Vector2(170, 92)
	card.alignment = HORIZONTAL_ALIGNMENT_LEFT
	card.tooltip_text = "Edit this life stage's genes"
	card.pressed.connect(_select_stage.bind(s))
	box.add_child(card)
	_stage_cards.append(card)
	if EvoGenome.stage_count(design) > 1:
		var del := Button.new()
		del.text = "✕ remove"
		del.flat = true
		del.add_theme_font_size_override("font_size", 11)
		del.tooltip_text = "Remove this life stage"
		del.pressed.connect(_remove_stage.bind(s))
		box.add_child(del)
	return box


## The jump from stage s to s + 1: its rule (stage s's genes stage_time, stage_reserve) and
## what it takes.
func _jump_box(s: int) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	box.custom_minimum_size.x = 150
	var arrow := Label.new()
	arrow.text = "──── then ────▶"
	arrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	arrow.modulate = EvoTheme.ACCENT
	box.add_child(arrow)
	var spins := []
	for spec in [["stage_time", "after ≥ (s)", "Min time in stage %d before it moves on (its gene stage_time)" % (s + 1)],
			["stage_reserve", "keep", "Share of the next body's energy store it must still have after paying the jump (stage %d's gene stage_reserve)" % (s + 1)]]:
		var k := EvoRegistry.index_of(spec[0])
		var d: Dictionary = EvoRegistry.GENES[k]
		var row := HBoxContainer.new()
		var l := Label.new()
		l.text = spec[1]
		l.custom_minimum_size.x = 70
		l.add_theme_font_size_override("font_size", 12)
		l.tooltip_text = spec[2]
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(l)
		var sp := SpinBox.new()
		sp.min_value = d["min"]
		sp.max_value = d["max"]
		sp.step = 1.0 if spec[0] == "stage_time" else 0.05
		sp.custom_minimum_size.x = 72
		sp.tooltip_text = spec[2]
		sp.value_changed.connect(_set_stage_gene.bind(s, k))
		row.add_child(sp)
		box.add_child(row)
		spins.append(sp)
	_jump_spins.append(spins)
	var info := Label.new()
	info.add_theme_font_size_override("font_size", 11)
	info.modulate = EvoTheme.DIM
	box.add_child(info)
	_jump_infos.append(info)
	return box


## Cards' and jumps' texts and values from the design now (after any gene change).
func _refresh_stages() -> void:
	var G := EvoRegistry.gene_count()
	var n := EvoGenome.stage_count(design)
	if _stage_cards.size() != n:
		return                                    # (rebuilt next frame)
	var snapped := EvoGenome.snap_size(design, float(rules.get("size_step", 0.25)))
	var masses := PackedFloat32Array()
	for s in n:
		var g := EvoGenome.stage(snapped, s)
		var m := EvoCosts.adult_mass(g, rules)
		masses.append(m)
		var kind := "plant" if EvoCosts.is_plant(g) else ("flyer" if EvoCosts.gene(g, "flight") > 0.05 else "moves")
		if EvoCosts.gene(g, "dormant") > 0.5:
			kind = "seed (dormant)"
		var c: Button = _stage_cards[s]
		c.text = "Stage %d%s\n%s · %s\n%.2f m high × %.2f m\nmass %.2f" % [s + 1, "  (birth)" if s == 0 else "", kind,
				"seeds ✓" if EvoCosts.gene(g, "seeds") >= 0.5 and EvoCosts.gene(g, "dormant") <= 0.5 else "no seeds",
				EvoCosts.gene(g, "max_size"), EvoCosts.gene(g, "width"), m]
		c.set_pressed_no_signal(s == _stage)
		c.add_theme_color_override("font_color", EvoTheme.ACCENT if s == _stage else Color(1, 1, 1, 0.85))
	for s in n - 1:
		var spins: Array = _jump_spins[s]
		_setting = true
		(spins[0] as SpinBox).set_value_no_signal(design[s * G + EvoRegistry.index_of("stage_time")])
		(spins[1] as SpinBox).set_value_no_signal(design[s * G + EvoRegistry.index_of("stage_reserve")])
		_setting = false
		var dm := masses[s + 1] - masses[s]
		var lab: Label = _jump_infos[s]
		var gs := EvoGenome.stage(snapped, s)
		var gn := EvoGenome.stage(snapped, s + 1)
		if EvoCosts.gene(gs, "dormant") > 0.5:    # out of a seed: germination
			var gr := EvoCosts.germ_range(gn, rules)
			if dm > 1e-4:
				lab.text = "germinates: NEVER\n(next body heavier):\nthe seed dies"
			else:
				lab.text = "germinates in light\n%.2f .. %.2f + room\nelse the seed dies" % [gr.x, minf(gr.y, 1.0)]
			lab.tooltip_text = ("A seed: after its min time it grows into stage %d where it lies if that stage has room and the light " +
					"there is near its best (best light %.2f, within its sprouting window); if not, the seed dies there. It builds " +
					"nothing: the next body must be no heavier (the rest drops to the soil); its energy goes with it (what the new store " +
					"can't hold: its reserve).") % [s + 2, EvoCosts.gene(gn, "light_opt")]
			continue
		if dm >= 0.0:
			var res := design[s * G + EvoRegistry.index_of("stage_reserve")] * float(rules.energy_cap) * masses[s + 1]
			var need := EvoCosts.jump_needs(masses[s], masses[s + 1], EvoCosts.gene(gs, "stage_reserve"), rules)
			var h := EvoCosts.holds(masses[s], rules)
			var no_e := not EvoCosts.can_hold(masses[s], Vector2(0.0, need.y), rules)
			var no_x := not EvoCosts.can_hold(masses[s], Vector2(need.x, 0.0), rules)
			lab.text = "mass ×%.2f (+%.2f)\nenergy %.2f of %.2f%s\nelements %.2f of %.2f%s" % [masses[s + 1] / maxf(masses[s], 1e-6), dm,
					need.y, h.y, " ✗" if no_e else "", need.x, h.x, " ✗" if no_x else ""]
			lab.modulate = EvoTheme.BAD if no_e or no_x else EvoTheme.DIM
			lab.tooltip_text = ("Needed of what stage %d's stores can hold (✗: too much, it never gets there). Its stock must hold %.2f of matter " +
					"(roots, food); it then pays %.2f energy for it (grow_cost) and keeps %.2f (its reserve).") % [s + 1, dm, dm * float(rules.grow_cost), res]
		else:
			lab.modulate = EvoTheme.DIM
			lab.text = "mass ×%.2f\ndrops %.2f (to the soil)" % [masses[s + 1] / maxf(masses[s], 1e-6), -dm]
			lab.tooltip_text = "A smaller body: after its min time it drops the rest to the soil (no energy back)."


func _select_stage(s: int) -> void:
	_stage = clampi(s, 0, EvoGenome.stage_count(design) - 1)
	genome = EvoGenome.stage(design, _stage)
	_refresh_stages()
	_sync_widgets()
	_dirty = true


## A stage's gene set from a jump box (stage s's own genes).
func _set_stage_gene(v: float, s: int, k: int) -> void:
	if _setting:
		return
	design[s * EvoRegistry.gene_count() + k] = v
	if s == _stage:
		genome[k] = v
		_sync_one(k)
	_refresh_stages()
	_dirty = true


func _add_stage() -> void:
	var n := EvoGenome.stage_count(design)
	design = EvoGenome.add_stage(design, n - 1)
	_rebuild_stages()
	_select_stage(EvoGenome.stage_count(design) - 1)


func _remove_stage(s: int) -> void:
	design = EvoGenome.remove_stage(design, s)
	_rebuild_stages()
	_select_stage(mini(_stage, EvoGenome.stage_count(design) - 1))


# --- Gene groups and the editor -----------------------------------------------------------------

func _build_groups() -> Control:
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 150
	var box := VBoxContainer.new()
	panel.add_child(box)
	var head := Label.new()
	head.text = "Genes"
	head.modulate = EvoTheme.DIM
	box.add_child(head)
	var inside := []
	for tab in MERGED:
		inside.append_array(MERGED[tab].slice(1))
	for group in EvoRegistry.GROUPS:
		if group in inside:
			continue                              # (shown on its merged tab)
		var b := Button.new()
		b.text = GROUP_NAMES.get(group, String(group).capitalize())
		b.toggle_mode = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(_show_group.bind(group))
		if group in EvoRegistry.ASLEEP_GROUPS:
			b.disabled = true
			b.tooltip_text = EvoRegistry.LATER
		box.add_child(b)
		_group_btns[group] = b
	box.add_child(HSeparator.new())
	box.add_child(_kind)
	_kind.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_kind.modulate = EvoTheme.DIM
	return panel


func _build_editor() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor.add_theme_constant_override("separation", 6)
	scroll.add_child(_editor)
	return panel


func _show_group(group: String) -> void:
	_group = group
	for gname in _group_btns:
		_group_btns[gname].set_pressed_no_signal(gname == group)
	for c in _editor.get_children():
		c.queue_free()
	_widgets.clear()
	_previews.clear()
	_energy_btns.clear()
	var title := Label.new()
	title.text = GROUP_NAMES.get(group, group)
	title.add_theme_font_size_override("font_size", 17)
	_editor.add_child(title)
	var info := Label.new()
	info.text = GROUP_INFO.get(group, "")
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.modulate = EvoTheme.DIM
	_editor.add_child(info)
	_editor.add_child(HSeparator.new())
	var parts: Array = MERGED.get(group, [group])
	if group == "metabolism":
		_energy_page()
		parts = []
	for gp in parts:
		if parts.size() > 1:                      # a merged tab: a small heading per part
			var h := Label.new()
			h.text = {"lifecycle": "Growth and stages", "reproduction": "Breeding", "aging": "Aging"}.get(gp, String(gp).capitalize())
			h.add_theme_color_override("font_color", EvoTheme.ACCENT)
			h.add_theme_font_size_override("font_size", 14)
			_editor.add_child(h)
		for d in EvoRegistry.genes_in(gp):
			_gene_row(_editor, EvoRegistry.index_of(d["id"]))
	if group == "behaviour":
		for a in EvoBrainDefs.ACTIONS.size():
			_editor.add_child(_action_card(a))
	_sync_widgets()


## Energy and food: what it lives on (light, food, both), then only the genes that matter for it (_show_needed).
const ENERGY_PAGE := [
	["Light", ["photo", "light_opt", "specialisation"]],
	["Food", ["bite", "scavenge", "digest"]],
	["From the ground", ["uptake"]],
]
const ENERGY_TYPES := [["Light", 0.8, 0.0, "Leaves: it makes its own sugar"], ["Food", 0.0, 0.5, "It eats other bodies, living or dead"],
	["Both", 0.5, 0.3, "Leaves, and it eats too"]]


func _energy_page() -> void:
	var row := HBoxContainer.new()
	var l := _text("It lives on")
	l.custom_minimum_size.x = 180
	row.add_child(l)
	for t in ENERGY_TYPES:
		var b := _btn(t[0], t[3], func():
			_set_gene(EvoRegistry.index_of("photo"), t[1], true)
			_set_gene(EvoRegistry.index_of("bite"), t[2], true))
		b.toggle_mode = true
		b.custom_minimum_size.x = 64
		if t[2] > 0.0 and "bite" in EvoRegistry.ASLEEP:
			b.disabled = true
			b.tooltip_text = EvoRegistry.LATER
		row.add_child(b)
		_energy_btns.append(b)
	_editor.add_child(row)
	for part in ENERGY_PAGE:
		var h := _text(part[0], EvoTheme.ACCENT, 14)
		_editor.add_child(h)
		for id in part[1]:
			_gene_row(_editor, EvoRegistry.index_of(id))
	_editor.add_child(_text("Its roots bring water. Carbon comes from the air, through its leaves, or from what it eats. " +
			"What its body is made of: tab Make-up, on the right.", EvoTheme.DIM, 12, true))


## Hides the genes that do nothing without leaves, or without a mouth.
func _show_needed() -> void:
	if _energy_btns.is_empty():
		return
	var leaves := EvoCosts.gene(genome, "photo") > 0.05
	var eats := EvoCosts.gene(genome, "bite") > 0.05
	for r in [["light_opt", leaves], ["specialisation", leaves], ["scavenge", eats], ["digest", eats]]:
		var w: Dictionary = _widgets.get(EvoRegistry.index_of(r[0]), {})
		if w.has("row"):
			w["row"].visible = r[1]
	_energy_btns[0].set_pressed_no_signal(leaves and not eats)
	_energy_btns[1].set_pressed_no_signal(eats and not leaves)
	_energy_btns[2].set_pressed_no_signal(leaves and eats)


## Tab Make-up: the tissues, what they are made of, and the reactions of the planet's cycles it does.
func _update_makeup(d: Dictionary) -> void:
	_clear(_makeup_box)
	var Body := EvoGenome.Body
	var tis := EvoGenome.tissues(design)
	var comp := EvoGenome.composition(design)
	_makeup_box.add_child(_text("Not chosen: it follows from its height, what it lives on, and how it moves, in its last life stage.", EvoTheme.DIM, 13, true))
	_makeup_box.add_child(_text("Tissues", EvoTheme.ACCENT, 14))
	for k in Body.TISSUES.size():
		if tis[k] > 0.001:
			_pbar(_makeup_box, Body.TISSUES[k][0], tis[k], "%d %%" % roundi(tis[k] * 100.0), Body.TINTS[k], Body.TISSUES[k][3])
	_makeup_box.add_child(_text("So its body is", EvoTheme.ACCENT, 14))
	for e in EvoRegistry.ELEMENTS:
		if comp[e] > 1e-6:
			_pbar(_makeup_box, EvoRegistry.ELEMENT_NAMES[e], comp[e], "%.1f %%" % (comp[e] * 100.0), EvoRegistry.ELEMENT_COLORS[e],
					["As sugar and wood (CH2O)", "Water (H2O)", "As ammonia built into protein (NH3)", ""][e])
	var each := maxf(float(rules.get("sugar_energy", 4.0)), 1e-3)
	var makes: float = d["light_in"] / each
	var eaten: float = d["food_in"] / each
	var burns: float = d["out"] / each
	if not Body.CARBON:
		_makeup_box.add_child(_text("For now it needs only water: no carbon gas, no oxygen. Its energy is only a number.", EvoTheme.ACCENT, 14, true))
		_makeup_box.add_child(_text("Water its leaves let out: up to %.2f units per second in dry air, %.2f in moist air. Without this water in the ground it makes no energy." % [
				makes * float(rules.get("transpiration", 4.0)), makes], EvoTheme.DIM, 13, true))
		_makeup_box.add_child(_text("To build 1 kg of itself: %.2f water, and the energy of %.2f sugar." % [comp[1], Body.sugar_part(comp[0])], EvoTheme.DIM, 13, true))
		return
	_makeup_box.add_child(_text("Its reactions, per second (this life stage, in the light of the Costs tab)", EvoTheme.ACCENT, 14, true))
	var top := maxf(maxf(makes + eaten, burns), 1e-6)
	if makes > 1e-4:
		_makeup_box.add_child(_text("Leaves:  CO2 + H2O + light  →  CH2O + O2", Color.WHITE, 13))
		_bar(_makeup_box, "Sugar made", makes, top, Color(0.45, 0.8, 0.4), true)
	if eaten > 1e-4:
		_bar(_makeup_box, "Sugar from food", eaten, top, Color(0.95, 0.7, 0.35), true)
	_makeup_box.add_child(_text("Living:  CH2O + O2  →  CO2 + H2O", Color.WHITE, 13))
	_bar(_makeup_box, "Sugar burnt", burns, top, Color(0.9, 0.5, 0.45), false)
	var net := makes - burns
	_makeup_box.add_child(_text("So the air: carbon gas %+.3f, oxygen %+.3f units per second." % [-net, net],
			EvoTheme.GOOD if net >= 0.0 else EvoTheme.DIM, 13, true))
	if makes > 1e-4:
		_makeup_box.add_child(_text("Water its leaves let out: up to %.2f units per second (dry air)." % (makes * float(rules.get("transpiration", 4.0))), EvoTheme.DIM, 13, true))
	_makeup_box.add_child(_text("To build 1 kg of itself: %.2f sugar, %.2f water%s." % [comp[0], comp[1], ", %.3f nitrogen" % comp[2] if Body.uses(2) else ""], EvoTheme.DIM, 13, true))
	if comp[0] > 0.0 and Body.uses(2):
		_makeup_box.add_child(_text("Nitrogen from the air costs it more sugar: %+d %% if all of it comes from there. From the ground it is free." % roundi(100.0 * comp[2] * maxf(float(rules.get("fixing_cost", 1.6)), 0.75) / comp[0]), EvoTheme.DIM, 13, true))
	_makeup_box.add_child(_text("With little carbon gas its leaves make less; with little oxygen, living costs more.", EvoTheme.DIM, 13, true))


## One gene: name (gold when it differs from the default), slider + number, or a drop-down
## (choices) or a switch (0 / 1); ↺ puts the default back.
func _gene_row(box: Control, k: int, text := "") -> void:
	var d: Dictionary = EvoRegistry.GENES[k]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var l := Label.new()
	l.text = text if text != "" else d["label"]
	l.custom_minimum_size.x = 180
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.tooltip_text = "%s\nrange %s .. %s, default %s%s" % [d["label"], _num(k, d["min"]), _num(k, d["max"]),
			_num(k, d["default"]), "" if d.get("mutable", true) else "\n(never mutates)"]
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(l)
	var w := {"label": l}
	if d.get("choices", "") != "":
		var ob := OptionButton.new()
		var list: Array = EvoBrainDefs.INPUTS if d["choices"] == "inputs" else EvoBrainDefs.CURVES
		for item in list:
			ob.add_item(item["label"])
		ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ob.fit_to_longest_item = false             # (long choices: don't widen the page)
		ob.clip_text = true
		ob.custom_minimum_size.x = 120
		ob.item_selected.connect(func(v): _set_gene(k, float(v)))
		row.add_child(ob)
		w["ctrl"] = ob
	elif d.get("int", false) and d["min"] == 0 and d["max"] == 1:
		var cb := CheckButton.new()
		cb.toggled.connect(func(on): _set_gene(k, 1.0 if on else 0.0))
		row.add_child(cb)
		var gap := Control.new()
		gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(gap)
		w["ctrl"] = cb
	else:
		var s := HSlider.new()
		s.min_value = d["min"]
		s.max_value = d["max"]
		s.step = 1.0 if d.get("int", false) else (d["max"] - d["min"]) / 400.0
		if d.get("log", false):                   # 0.1 .. 40 m: small and big alike
			s.exp_edit = true
			s.step = 1.0 if d.get("int", false) else 0.01
		if d.has("step"):
			s.step = d["step"]
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		s.value_changed.connect(func(v): _set_gene(k, v))
		row.add_child(s)
		var sp := SpinBox.new()
		sp.min_value = d["min"]
		sp.max_value = d["max"]
		sp.step = 1.0 if d.get("int", false) else float(d.get("step", 0.01))
		sp.custom_minimum_size.x = 76
		sp.value_changed.connect(func(v): _set_gene(k, v))
		row.add_child(sp)
		w["ctrl"] = s
		w["spin"] = sp
	var reset := Button.new()
	reset.text = "↺"
	reset.flat = true
	reset.tooltip_text = "Back to the default (%s)" % _num(k, d["default"])
	reset.pressed.connect(func(): _set_gene(k, float(d["default"]), true))
	row.add_child(reset)
	w["reset"] = reset
	w["row"] = row
	box.add_child(row)
	_widgets[k] = w
	if d.get("asleep", false):
		row.modulate = Color(1, 1, 1, 0.4)
		l.tooltip_text = EvoRegistry.LATER
		if w["ctrl"] is HSlider:
			w["ctrl"].editable = false
			w["spin"].editable = false
		else:
			w["ctrl"].disabled = true
		reset.visible = false
	if d["id"] == "age_speed":                    # what it gives: its lifespan, its upkeep (_sync_one)
		w["note"] = _text("", EvoTheme.DIM, 12)
		box.add_child(w["note"])
		l.tooltip_text += "\nIn steps of 0.1. One value for the whole plant: changing it here changes it in every life stage"
	if d["id"] == "mutation":
		l.tooltip_text += "\nHow much the seeds made in this stage vary: each gene's chance to change, for the whole genome (every life stage; rule linked_mutation). Only shown in stages that make seeds"


func _long_life(span: float) -> String:
	var life := EvoRegistry.life_of(EvoCosts.gene(genome, "age_speed"), rules)
	return "Its first %.0f s (%s)" % [minf(span, _life_run()), "it can live %.0f s" % life if is_finite(life) else "immortal: no old age"]


## How long its life is worked out (s): to its death of old age, 3000 at most.
func _life_run() -> float:
	return minf(EvoRegistry.life_of(EvoCosts.gene(genome, "age_speed"), rules) + 1.0, 3000.0)


func _set_gene(k: int, v: float, sync := false) -> void:
	if _setting:
		return
	genome[k] = v
	design[_stage * EvoRegistry.gene_count() + k] = v
	if EvoRegistry.GENES[k].get("whole", false):
		design = EvoGenome.share_whole(design, _stage)
	_refresh_stages()
	if sync:
		_sync_widgets()
	else:
		_sync_one(k)
	for p in _previews:
		p.queue_redraw()
	_show_needed()
	_dirty = true


func _sync_widgets() -> void:
	for k in _widgets:
		_sync_one(k)
	for p in _previews:
		p.queue_redraw()
	_show_needed()


func _sync_one(k: int) -> void:
	var w: Dictionary = _widgets.get(k, {})
	if w.is_empty():
		return
	_setting = true
	var v := genome[k]
	var c: Control = w["ctrl"]
	if c is OptionButton:
		(c as OptionButton).select(int(v))
	elif c is CheckButton:
		(c as CheckButton).set_pressed_no_signal(v > 0.5)
	elif c is HSlider:
		(c as HSlider).set_value_no_signal(maxf(v, (c as HSlider).min_value))
		(w["spin"] as SpinBox).set_value_no_signal(v)
	var changed := absf(v - float(EvoRegistry.GENES[k]["default"])) > 1e-4
	(w["label"] as Label).add_theme_color_override("font_color", EvoTheme.ACCENT if changed else Color(1, 1, 1, 0.85))
	(w["reset"] as Button).disabled = not changed
	_setting = false
	if w.has("note"):
		var life := EvoRegistry.life_of(v, rules)
		(w["note"] as Label).text = "%s  ·  upkeep %d %%" % [
				"Lives up to %d s" % roundi(life) if is_finite(life) else "Immortal: never dies of old age", roundi(100.0 * EvoCosts.age_cost(genome, rules))]
	# the mutation rate: only where it works, in a stage that makes seeds
	var mu := EvoRegistry.index_of("mutation")
	if _widgets.has(mu) and (k == mu or EvoRegistry.GENES[k]["id"] in ["seeds", "dormant"]):
		(_widgets[mu]["row"] as Control).visible = EvoCosts.gene(genome, "seeds") >= 0.5 and EvoCosts.gene(genome, "dormant") <= 0.5


func _num(k: int, v) -> String:
	return str(int(v)) if EvoRegistry.GENES[k].get("int", false) else str(snappedf(float(v), 0.01))


## An action: its weight, and per consideration the input, its curve (drawn) and settings.
func _action_card(a: int) -> Control:
	var card := EvoTheme.card()
	var box := VBoxContainer.new()
	card.add_child(box)
	var t := Label.new()
	t.text = EvoBrainDefs.ACTIONS[a]["label"]
	t.add_theme_color_override("font_color", EvoTheme.ACCENT)
	box.add_child(t)
	_gene_row(box, EvoRegistry.action_weight_index(a), "Weight (how much it wants this)")
	for c in EvoBrainDefs.CONSIDERATIONS:
		var base := EvoRegistry.consideration_index(a, c)
		var h := HBoxContainer.new()
		box.add_child(h)
		var left := VBoxContainer.new()
		left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(left)
		_gene_row(left, base, "Input %d" % (c + 1))
		_gene_row(left, base + 1, "    curve")
		_gene_row(left, base + 2, "    middle")
		_gene_row(left, base + 3, "    steepness")
		_gene_row(left, base + 4, "    inverted")
		var prev := CurvePreview.new()
		prev.studio = self
		prev.base = base
		h.add_child(prev)
		_previews.append(prev)
	return card


# --- Cost sheet --------------------------------------------------------------------------------

func _build_sheet() -> Control:
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 420
	var tabs := TabContainer.new()
	_tabs = tabs
	panel.add_child(tabs)
	# Costs
	var scroll := ScrollContainer.new()
	scroll.name = "Costs"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 8)
	scroll.add_child(col)
	col.add_child(_section("Its life at a glance (alone, from seed)", _glance_box))
	_stage_cost_card = _section("Cost by life stage", _stage_cost_box)
	col.add_child(_stage_cost_card)
	# Energy: where it lives, its size, its light curve, its energy per second and its leaves:
	# one card
	var eb := VBoxContainer.new()
	eb.add_theme_constant_override("separation", 3)
	eb.add_child(_build_env())
	var srow := HBoxContainer.new()
	var sl := _text("Its size")
	sl.custom_minimum_size.x = 150
	sl.tooltip_text = "The numbers below at this size (share of its adult mass): from a seed to full size"
	sl.mouse_filter = Control.MOUSE_FILTER_PASS
	srow.add_child(sl)
	_size_slider.min_value = 0.01
	_size_slider.max_value = 1.0
	_size_slider.step = 0.001
	_size_slider.exp_edit = true
	_size_slider.value = 1.0
	_size_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_size_slider.tooltip_text = "Its size: share of its adult mass (right: adult). The bars below are at that size"
	_size_slider.value_changed.connect(func(_v): _dirty = true)
	srow.add_child(_size_slider)
	eb.add_child(srow)
	_size_label.add_theme_color_override("font_color", EvoTheme.DIM)
	_size_label.add_theme_font_size_override("font_size", 12)
	_size_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	eb.add_child(_size_label)
	_resp_chart = ResponseChart.new()
	_light_card = _resp_chart                     # (hidden: no leaves)
	eb.add_child(_resp_chart)
	eb.add_child(_energy_box)
	eb.add_child(_light_box)
	col.add_child(_section("Energy (per second, where it lives)", eb))
	col.add_child(_section("Nutrients (elements)", _nutr_box))
	col.add_child(_section("Computing cost", _comp_box))
	_life_chart = LifeChart.new()
	var lb := VBoxContainer.new()
	lb.add_child(_life_chart)
	lb.add_child(_life_box)
	col.add_child(_section("Its life, alone (fresh soil, the light above)", lb))
	# Make-up: what its body is made of, and its reactions
	var mscroll := ScrollContainer.new()
	mscroll.name = "Make-up"
	mscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(mscroll)
	_makeup_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_makeup_box.add_theme_constant_override("separation", 5)
	mscroll.add_child(_makeup_box)
	# Warnings: a tab of their own (their text no longer moves the Costs page); its title
	# says how many
	var wscroll := ScrollContainer.new()
	wscroll.name = "Warnings"
	wscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(wscroll)
	_warn_card = EvoTheme.card()
	_warn_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_warn_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_warn_card.add_child(_warn_box)
	wscroll.add_child(_warn_card)
	tabs.add_child(_build_population())
	tabs.tab_changed.connect(func(_k): _update_population())
	# Test bench
	var bench := _build_bench()
	bench.name = "Test bench"
	tabs.add_child(bench)
	return panel


## Population: the design as an equation (EvoEquation), with its place to try: light,
## disturbance.
func _build_population() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Population"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_pop_tab = scroll
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 8)
	scroll.add_child(col)
	var grid := GridContainer.new()
	grid.columns = 3
	_pop_light.min_value = 0.0
	_pop_light.max_value = 1.0
	_pop_light.step = 0.01
	_pop_light.value = 1.0
	_pop_dist.min_value = 0.0                     # (0: none, then DIST_MIN .. DIST_MAX per s, each step the same factor)
	_pop_dist.max_value = 1.0
	_pop_dist.step = 0.005
	for r in [["Light", _pop_light, "Light reaching its seeds and leaves: 1 full sun, 0.22 under one crown, 0.05 under two"],
			["Disturbance", _pop_dist, "D: the share of its plants killed each second, at random, whatever their size (the perturbations of a world, on average)"]]:
		var l := _text(r[0])
		l.custom_minimum_size.x = 100
		l.tooltip_text = r[2]
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		grid.add_child(l)
		var sl: HSlider = r[1]
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sl.tooltip_text = r[2]
		sl.value_changed.connect(func(_v): _update_population())
		grid.add_child(sl)
		var v := _text("")
		v.custom_minimum_size.x = 120
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(v)
		_pop_labels.append(v)
	col.add_child(_section("Where it lives (to try)", grid))
	var eq := VBoxContainer.new()
	eq.add_child(_text("dN/dt = r N (1 − N / K) − D N", Color.WHITE, 16))
	eq.add_child(_pop_verdict)
	_pop_verdict.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_pop_chart = PopChart.new()
	eq.add_child(_pop_chart)
	col.add_child(_section("Its population, alone", eq))
	_pop_grid.columns = 2
	_pop_grid.add_theme_constant_override("h_separation", 12)
	col.add_child(_section("Its values", _pop_grid))
	var mix := VBoxContainer.new()
	_mix_pick.tooltip_text = "Another plant living on the same ground (up to %d)" % MIX_MAX
	_mix_pick.item_selected.connect(_on_mix_add)
	mix.add_child(_mix_pick)
	mix.add_child(_mix_list)
	_mix_chart = MixChart.new()
	_mix_chart.visible = false
	mix.add_child(_mix_chart)
	_mix_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mix_note.add_theme_font_size_override("font_size", 12)
	_mix_note.add_theme_color_override("font_color", EvoTheme.DIM)
	mix.add_child(_mix_note)
	col.add_child(_section("With other species", mix))
	_show_mix()
	col.add_child(_text("Estimated from its genes, without running a world. r is its best: every seed that gets its light lives. " +
			"Around its limit (D near r) chance decides. Not counted: what the planet runs short of, animals, and the time to spread across the ground.",
			EvoTheme.DIM, 12, true))
	return scroll


const DIST_MIN := 0.0005                       # disturbance slider: its weakest and strongest (killed per s)
const DIST_MAX := 0.5
func _disturbance() -> float:
	return 0.0 if _pop_dist.value <= 0.0 else DIST_MIN * pow(DIST_MAX / DIST_MIN, _pop_dist.value)


const MIX_MAX := 4                             # other species at most
const CLOSE := 0.005                           # growth when rare nearer 0 than this (per s): a close call
const MIX_COLORS := [Color(0.55, 0.9, 0.5), Color(1.0, 0.8, 0.4), Color(0.45, 0.75, 1.0), Color(1.0, 0.55, 0.75), Color(0.75, 0.6, 1.0)]

func _on_mix_add(k: int) -> void:
	var n := _mix_pick.get_item_text(k)
	_mix_pick.select(0)
	var all := EvoDesigns.all()
	if k > 0 and all.has(n):
		add_other(n, all[n])


## Another species beside the design (Population tab).
func add_other(n: String, g: PackedFloat32Array) -> void:
	if _mix_names.size() >= MIX_MAX:
		return
	_mix_names.append(n)
	_mix_designs.append(g.duplicate())
	_mix_changed()


func _remove_other(k: int) -> void:
	_mix_names.remove_at(k)
	_mix_designs.remove_at(k)
	_mix_changed()


func _mix_changed() -> void:
	_mix_out = {}
	_mix_key = []
	_show_mix()
	_update_mix()


## Works the mix out on a thread, if what is shown is out of date.
func _update_mix() -> void:
	if _mix_task >= 0 or _mix_names.is_empty() or _pop_tab == null or not _pop_tab.visible:
		return
	var env := {"light": _pop_light.value, "D": _disturbance()}
	var designs := [design.duplicate()]
	designs.append_array(_mix_designs.duplicate())
	var key := [designs, rules.duplicate(true), env]
	if key == _mix_key:
		return
	_mix_key = key
	_mix_note.text = "Working it out…"
	_mix_task = WorkerThreadPool.add_task(func() -> void:
		var m := EvoMix.new()
		m.setup(key[0], key[1], key[2])
		var out := m.settle()
		out["alone"] = m.sp.map(func(x): return x.K if x.ok else 0.0)
		out["plant"] = m.sp.map(func(x): return x.ok)
		_mix_out = out)


func _show_mix() -> void:
	_clear(_mix_list)
	_mix_chart.visible = not _mix_names.is_empty()
	_mix_chart.data = _mix_out
	_mix_chart.queue_redraw()
	if _mix_names.is_empty():
		_mix_note.text = "Add plants to see who stays. A species stays if it grows back when rare among the others."
		return
	var known: bool = not _mix_out.is_empty() and _mix_out.end.size() == _mix_names.size() + 1
	for i in _mix_names.size() + 1:
		var row := HBoxContainer.new()
		var name := _text("This design" if i == 0 else _mix_names[i - 1], MIX_COLORS[i])
		name.custom_minimum_size.x = 120
		name.clip_text = true
		row.add_child(name)
		var say := ""
		var c := EvoTheme.DIM
		var tip := ""
		if known and not _mix_out.plant[i]:
			say = "not a plant on light: left out"
		elif known:
			var x: float = _mix_out.rare_rate[i]
			var end: float = _mix_out.end[i]
			say = "stays" if x > CLOSE else ("close call" if x > -CLOSE else "lost")
			c = EvoTheme.GOOD if x > CLOSE else (EvoTheme.ACCENT if x > -CLOSE else EvoTheme.BAD)
			if x > -CLOSE:
				say += ": %s (%.0f %%)" % [_short(end * 100.0), 100.0 * end / maxf(_mix_out.alone[i], 1e-9)]
			tip = "Growth when rare among the others: %+.4f per s. Above 0 it comes back; near 0, chance and who came first decide" % x
		var t := _text(say, c)
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		t.clip_text = true
		t.tooltip_text = tip
		t.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(t)
		if i > 0:
			row.add_child(_btn("×", "Take it out", _remove_other.bind(i - 1)))
		_mix_list.add_child(row)
	if known:
		_mix_note.text = "Adults per 100 m² (and % of what it has alone). In tests, who stays was right for 15 species of 17, but only 12 of 17 clear calls with five species and patch perturbations; numbers are rough: often within 3 times, sometimes far off, most of all for two tall sun plants (who came first keeps the ground)."


func _update_population() -> void:
	if _pop_tab == null or not _pop_tab.visible:
		return                                    # (worked out when it's looked at)
	_update_mix()
	var D := _disturbance()
	_pop_labels[0].text = "%.2f" % _pop_light.value
	_pop_labels[1].text = "none" if D <= 0.0 else "%.2f %% per s" % (D * 100.0)
	var key := [design, rules.duplicate(), _pop_light.value]
	if _pop_key != key:                           # (its life is run again only for a new design or place)
		_pop_key = key
		_pop_base = EvoEquation.values(design, rules, {"light": _pop_light.value})
	var v := EvoEquation.disturbed(_pop_base, D)
	_pop_chart.data = v
	_pop_chart.queue_redraw()
	_clear(_pop_grid)
	if v.why != "":
		_pop_verdict.text = v.why
		_pop_verdict.add_theme_color_override("font_color", EvoTheme.BAD)
		return
	var x: float = D / maxf(v.r, 1e-9)
	if v.N <= 0.0:
		_pop_verdict.text = "Lost: it is killed faster than it can grow (D ≥ r)."
	elif x > EvoEquation.AT_RISK:
		_pop_verdict.text = "At risk: it settles at %.0f %% of K; a bad run can wipe it out." % (100.0 * v.N / v.K)
	elif x > 0.0:
		_pop_verdict.text = "Holds: it settles at %.0f %% of K." % (100.0 * v.N / v.K)
	else:
		_pop_verdict.text = "Fills its ground: %s adults per 100 m²." % _short(v.K * 100.0)
	_pop_verdict.add_theme_color_override("font_color", EvoTheme.BAD if v.N <= 0.0 else (EvoTheme.ACCENT if x > EvoEquation.AT_RISK else EvoTheme.GOOD))
	for r in [
			["r, growth when rare", "%.3f per s (doubles in %.0f s)" % [v.r, log(2.0) / maxf(v.r, 1e-9)], "Its growth when alone with all the room (Euler-Lotka: from its age at first seeds and its seeds per second). High: quick to fill gaps (r-type)"],
			["K, when full", "%s adults per 100 m²" % _short(v.K * 100.0), "Adults the ground holds, where the planet gives all they need"],
			["   by space", _short(v.K_space * 100.0), "Adults' crowns cover about %.0f %% of the ground: their solid tops can't overlap. An adult's crown: %.2f m²" % [EvoEquation.PACK * 100.0, v.crown]],
			["Settles at", "%s adults per 100 m²" % _short(v.N * 100.0), "K x (1 − D / r)"],
			["Most disturbance", "%.1f %% per s (= r)" % (v.r * 100.0), "Killed faster than this, it is lost; some designs from about 0.7 of it"],
			["First seeds at", "%.0f s" % v.T, "T: how long a seed takes to make seeds. Short: stands disturbance"],
			["Seeds per second", "%.2f" % v.B, "B: once adult"],
			["Seeds in its life", _short(v.R0), "R0: expected seeds of a newborn, with this disturbance. Below 1: lost"],
			["Seeds land within", "%.0f m" % v.reach, "About how far it can spread in one generation"]]:
		var l := _text(r[0])
		l.tooltip_text = r[2]
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.custom_minimum_size.x = 150
		_pop_grid.add_child(l)
		var t := _text(r[1], EvoTheme.ACCENT if not r[0].begins_with(" ") else EvoTheme.DIM)
		t.tooltip_text = r[2]
		t.mouse_filter = Control.MOUSE_FILTER_PASS
		_pop_grid.add_child(t)


## A number, short: 3 figures below 100, whole above.
static func _short(x: float) -> String:
	return "%.0f" % x if absf(x) >= 100.0 else ("%.1f" % x if absf(x) >= 10.0 else "%.2f" % x)


func _section(title: String, content: Control) -> Control:
	var card := EvoTheme.card()
	var box := VBoxContainer.new()
	card.add_child(box)
	var t := Label.new()
	t.text = title
	t.add_theme_color_override("font_color", EvoTheme.ACCENT)
	box.add_child(t)
	box.add_child(content)
	return card


func _build_env() -> Control:
	var grid := GridContainer.new()
	grid.columns = 2
	for s in [_env_light, _env_moving, _env_eating]:
		s.min_value = 0.0
		s.max_value = 1.0
		s.step = 0.01
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s.value_changed.connect(func(_v): _dirty = true)
	_env_light.max_value = 2.0                    # (past full sun: to see the whole curve)
	_env_light.value = float(rules.light)
	_env_moving.value = 0.5
	_env_eating.value = 0.5
	_env_food.item_selected.connect(func(_k): _dirty = true)
	_env_food.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_env_food.fit_to_longest_item = false
	_env_food.clip_text = true
	_env_food.tooltip_text = "What it eats (animals): its food's make-up sets what a bite is worth"
	grid.columns = 3
	var rows := [["Light on its leaves", _env_light, "1 = full sun, 0.22 = under one crown; above 1: more than any world gives, to try"],
			["Food", _env_food, ""], ["Time moving", _env_moving, "Animals: part of the time it moves"],
			["Time eating", _env_eating, "Eaters: part of the time it's biting food"]]
	for r in rows:
		var l := Label.new()
		l.text = r[0]
		l.tooltip_text = r[2]
		l.custom_minimum_size.x = 150
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		grid.add_child(l)
		var c: Control = r[1]
		grid.add_child(c)
		var v := Label.new()
		v.custom_minimum_size.x = 40
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(v)
		if c is HSlider:
			var sl := c as HSlider
			v.text = "%.2f" % sl.value
			sl.value_changed.connect(func(x): v.text = "%.2f" % x)
		_env_rows[c] = [l, c, v]
	return grid


func _env() -> Dictionary:
	var food := PackedFloat32Array()
	if _env_food.item_count > 0:
		food = EvoDesigns.all().get(_env_food.get_item_text(_env_food.selected), PackedFloat32Array())
	var plant := EvoCosts.is_plant(genome)
	return {"stage": _stage, "light": _env_light.value, "food": food,
			"moving": 0.0 if plant else _env_moving.value,
			"eating": _env_eating.value if EvoCosts.gene(genome, "bite") > 0.05 else 0.0}


## Cost by life stage: a column per stage. Per second: that stage's body where it lives (the
## light and food set below). In that stage: what its life alone (EvoCosts.life) spends there.
func _update_stage_costs(env: Dictionary, lf: Dictionary) -> void:
	_clear(_stage_cost_box)
	var n := EvoGenome.stage_count(design)
	_stage_cost_card.visible = n > 1              # (one stage: the energy card says it all)
	if n < 2:
		return
	var snapped := EvoGenome.snap_size(design, float(rules.get("size_step", 0.25)))
	var rates := []
	for s in n:
		var g := EvoGenome.stage(snapped, s)
		rates.append(EvoCosts.energy_at(g, EvoCosts.adult_mass(g, rules), rules, env))
	var spent: Array = lf["stage_budgets"]
	var c_up := Color(0.7, 0.7, 0.75)
	var c_grow := Color(0.45, 0.9, 0.45)
	var c_seed := Color(1.0, 0.8, 0.3)
	var grid := GridContainer.new()
	grid.columns = n + 1
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 1)
	_stage_cost_box.add_child(grid)
	var cell := func(t: String, c: Color, tip := "") -> void:
		var l := _text(t, c, 12)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.tooltip_text = tip
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		grid.add_child(l)
	var head := func(t: String, tip: String, c := Color.WHITE) -> void:
		var l := _text(t, c, 12)
		l.custom_minimum_size.x = 112
		l.tooltip_text = tip
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		grid.add_child(l)
	head.call("", "")
	for s in n:
		var b := _btn("Stage %d" % (s + 1), "Show this stage's genes", _select_stage.bind(s))
		b.flat = true
		b.add_theme_font_size_override("font_size", 12)
		b.add_theme_color_override("font_color", EvoTheme.ACCENT if s == _stage else Color.WHITE)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(b)
	# Per second
	head.call("Per second", "Energy per second of each stage's body, in the light and with the food set in the Energy card", EvoTheme.ACCENT)
	for s in n:
		cell.call("", Color.WHITE)
	for r in [["Gains", ["in"], "Light and food"],
			["Leaves", ["leaves", "growth_upkeep", "damage", "side"], "All its leaves cost: upkeep, growth capacity, shape (x its aging speed's saving)"],
			["Body upkeep", ["body"], "Keeping its body alive"],
			["Moving", ["motion"], "Moving or flying"]]:
		var v := PackedFloat32Array()
		var most := 0.0
		for d in rates:
			var x := 0.0
			for k in r[1]:
				x += d[k]
			v.append(x)
			most = maxf(most, x)
		if most <= 1e-5 and r[0] != "Gains":
			continue                              # (nothing in any stage)
		head.call("  " + r[0], r[2])
		for x in v:
			cell.call("–" if x <= 1e-5 else ("+" if r[0] == "Gains" else "−") + _short(x), Color.WHITE)
	head.call("  Net", "Gains less upkeep: what is left to build its next body, for seeds and its store. Below 0: it lives on its store")
	for d in rates:
		cell.call(("+" if d["net"] >= 0.0 else "−") + _short(absf(d["net"])), EvoTheme.GOOD if d["net"] >= -1e-6 else EvoTheme.BAD)
	# In that stage, over its life
	head.call("In that stage", "What its life alone spends while in each stage (fresh soil, the same light and food all along)", EvoTheme.ACCENT)
	for s in n:
		cell.call("", Color.WHITE)
	for r in [["Time", "time", Color.WHITE, "How long it stays in this stage, alone"],
			["■ Upkeep", "upkeep", c_up, "Energy spent on staying alive"],
			["■ Next body", "growth", c_grow, "Energy to build the next stage's body, paid when it changes stage"],
			["■ Seeds" if EvoCosts.is_plant(EvoGenome.stage(design, n - 1)) else "■ Offspring", "seeds", c_seed, "Energy put in its offspring: their bodies and what they carry"],
			["Offspring made", "births", Color.WHITE, "How many it makes in this stage"]]:
		head.call("  " + r[0], r[3], r[2])
		for s in n:
			if s >= spent.size():
				cell.call("·", EvoTheme.DIM, "Never reached here")
			else:
				var x: float = spent[s][r[1]]
				cell.call("–" if x <= 1e-5 else (("%d s" % roundi(x)) if r[1] == "time" else (("%d" % int(x)) if r[1] == "births" else _short(x))), Color.WHITE)
	head.call("  Share", "How each stage's spending splits: upkeep (grey), its next body (green), offspring (yellow)")
	for s in n:
		var sb := StackBar.new()
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if s < spent.size():
			var d: Dictionary = spent[s]
			sb.top = maxf(d["upkeep"] + d["growth"] + d["seeds"], 1e-6)
			for p in [[d["upkeep"], c_up], [d["growth"], c_grow], [d["seeds"], c_seed]]:
				if p[0] > 1e-6:
					sb.parts.append(p)
		grid.add_child(sb)
	if spent.size() < n:
		_stage_cost_box.add_child(_text("Stage %d is never reached here: %s." % [spent.size() + 1, lf["end"]], EvoTheme.BAD, 12, true))


func _update_costs() -> void:
	_update_population()
	var env := _env()
	var en := EvoCosts.energy(design, rules, env)   # (the whole design; its parts per second: the shown stage's)
	var nu := EvoCosts.nutrients(design, rules, env)
	_update_makeup(en)
	var cp := EvoCosts.compute(genome)
	var lf := EvoCosts.life(design, rules, env, 0.25, _life_run())
	var warns := EvoCosts.warnings(design, rules, env)
	if int(lf["litters"]) == 0:                   # (from its life alone: what the checks above don't see)
		var nst := EvoGenome.stage_count(design)
		warns.append("It never breeds in its life (%s): %s." % [String(lf["end"]),
				("it only reaches stage %d of %d" % [lf["stages_reached"], nst]) if int(lf["stages_reached"]) < nst
				else "its first litter isn't full before it dies"])
	_refresh_stages()
	var plant := EvoCosts.is_plant(genome)
	var photo := EvoCosts.gene(genome, "photo") > 0.05
	var eats := EvoCosts.gene(genome, "bite") > 0.05
	var what := "A plant" if plant else ("A flyer" if EvoCosts.gene(genome, "flight") > 0.05 else "An animal")
	var lives := PackedStringArray()
	if photo:
		lives.append("light")
	if eats:
		lives.append("food")
	var sh := EvoCosts.shape_at(genome, en["mass"], rules)
	var nst := EvoGenome.stage_count(design)
	_kind.text = "%s: %s, %.1f m high, %.1f m %s, %.2f mass. Lives on %s." % [
			("Stage %d of %d" % [_stage + 1, nst]) if nst > 1 else "Its one stage", what, sh.x, sh.y,
			"crown" if photo else "wide", en["mass"], " and ".join(lives) if not lives.is_empty() else "nothing (!)"]
	for c in _env_rows:                            # only what applies to it
		var show := true
		if c == _env_moving:
			show = not plant
		elif c == _env_eating or c == _env_food:
			show = eats
		elif c == _env_light:
			show = photo
		for x in _env_rows[c]:
			x.visible = show

	# Warnings
	_clear(_warn_box)
	if warns.is_empty():
		_warn_box.add_child(_text("✓ No problem found: it can live and breed here.", EvoTheme.GOOD, 13, true))
	else:
		for wtxt in warns:
			_warn_box.add_child(_text("⚠ " + wtxt, EvoTheme.BAD, 13, true))
	_tabs.set_tab_title(_warn_card.get_parent().get_index(), ("⚠ Warnings (%d)" % warns.size()) if not warns.is_empty() else "Warnings ✓")

	_update_stage_costs(env, lf)
	# Energy: in and out, bars to scale
	_clear(_energy_box)
	# at the size picked: its upkeep and income, and (from its life alone) what it puts
	# into growth and seeds at that point
	var M: float = en["mass"]
	var m := maxf(M * _size_slider.value, minf(float(en["child"]), M))
	var d := EvoCosts.energy_at(genome, m, rules, env)
	var at := -1
	var lm: PackedFloat32Array = lf["mass"]
	for k in lm.size():
		if lm[k] >= m * 0.999:
			at = k
			break
	# growth: what its life alone puts into it at that size; seeds: once full size, their
	# draw (EvoCosts.energy: the same formula as the engines)
	var full := _size_slider.value >= 0.999
	var grow_r := 0.0
	if at >= 0 and not full:
		grow_r = lf["grow_rate"][mini(at + 1, lf["grow_rate"].size() - 1)]
	var seed_r: float = en["seed_draw"] if full and plant else 0.0
	var shm := EvoCosts.shape_at(genome, m, rules)
	_size_label.text = "Mass %.2f (%d%%) · %.1f m high, %.1f m wide · %s" % [m, roundi(100.0 * m / maxf(M, 1e-6)),
			shm.x, shm.y, ("at %.0f s alone" % lf["t"][at]) if at >= 0 else "never reached alone"]
	var top := maxf(maxf(d["in"], d["out"] + grow_r + seed_r), 1e-3)
	_bar(_energy_box, "Light", d["light_in"], top, Color(1.0, 0.9, 0.35), true)
	_bar(_energy_box, "Food", d["food_in"], top, Color(0.95, 0.55, 0.3), true)
	# its leaves: everything they cost, one stacked bar (parts: the line under it)
	var leaf_parts := [["upkeep", d["leaves"], Color(0.6, 0.75, 0.6)],
			["growth", d["growth_upkeep"], Color(0.5, 0.85, 0.5)],
			["light damage", d["damage"], Color(0.95, 0.45, 0.35)], ["shape", d["side"], Color(0.6, 0.5, 0.75)]]
	var leaf_all := 0.0
	for r in leaf_parts:
		leaf_all += r[1]
	if leaf_all > 1e-5:
		var row := HBoxContainer.new()
		row.tooltip_text = ("Everything its leaves cost: by its area (height x width). Their upkeep (rule photo_cost), " +
				"its growth capacity (rule growth_upkeep x growth gene), per m² of plant, always. All x its aging speed's saving (rule aging_max_saving). " +
				"All x its best light: shade leaves are thin and cheap. And light damage on the leaves that work " +
				"(none apart: its light curve falls by itself above its best light). " +
				"And its shape: its working leaves x rule shape_strictness x ln(height / best height)², the best height = shape_height x width^shape_slope")
		var l := _text("Leaf costs")
		l.custom_minimum_size.x = 150
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(l)
		var sb := StackBar.new()
		sb.top = top
		for r in leaf_parts:
			if r[1] > 1e-6:
				sb.parts.append([r[1], r[2]])
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sb.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(sb)
		var n := _text("−%.2f" % leaf_all)
		n.custom_minimum_size.x = 60
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(n)
		_energy_box.add_child(row)
		var lg := HFlowContainer.new()                # (its parts: colour and value; wraps)
		lg.add_theme_constant_override("h_separation", 10)
		for r in leaf_parts:
			if r[1] <= 1e-6:
				continue
			var cell := HBoxContainer.new()
			cell.add_theme_constant_override("separation", 4)
			var dot := ColorRect.new()
			dot.color = r[2]
			dot.custom_minimum_size = Vector2(8, 8)
			dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			cell.add_child(dot)
			cell.add_child(_text("%s %.2f" % [r[0], r[1]], EvoTheme.DIM, 11))
			lg.add_child(cell)
		_energy_box.add_child(lg)
	_bar(_energy_box, "Body upkeep", d["body"], top, Color(0.7, 0.7, 0.75), false)
	_bar(_energy_box, "Moving / flying", d["motion"], top, Color(0.9, 0.6, 0.8), false)
	var net: float = d["net"]
	if at >= 0 or full:
		_bar(_energy_box, "Building its body", grow_r, top, Color(0.45, 0.9, 0.45), false)
		_bar(_energy_box, "Seeds" if plant else "Litter", seed_r, top, Color(1.0, 0.8, 0.3), false)
	# one line: net (in − upkeep), and what's left for its store after growth and seeds
	var kept := net - grow_r - seed_r
	var nl := HBoxContainer.new()
	nl.add_theme_constant_override("separation", 14)
	nl.add_child(_text("Net %+.2f / s" % net, EvoTheme.GOOD if net >= 0.0 else EvoTheme.BAD, 14))
	var kl := _text("into its store %+.2f / s%s" % [kept, "  (it starves)" if kept < 0.0 and full else ""],
			EvoTheme.BAD if kept < 0.0 and full else EvoTheme.DIM, 13)
	kl.tooltip_text = ("Net: what it gains minus its upkeep. Into its store: what's left after building its body (at this size, " +
			"in its life alone) and its seeds (only once full size; a plant: from its spare energy, once its store is past seed_keep). " +
			"Below 0: drawn from its store")
	kl.mouse_filter = Control.MOUSE_FILTER_PASS
	nl.add_child(kl)
	_energy_box.add_child(nl)
	# as an adult, one line (the long version: its tooltip)
	var lt: String = ("%.1f s" % en["litter_time"]) if en["litter_time"] >= 0.0 else "never"
	var al := _text("Adult: holds %.1f · litter of %d, %.1f energy, one every %s (%.2f / s) · lands up to %.1f m" % [
			en["cap"], en["litter"], en.get("litter_cost", 0.0), lt, en["seed_draw"], en["spread"]], EvoTheme.DIM, 12, true)
	if plant:
		al.tooltip_text = ("Holds up to %.1f energy. One breeding: %d offspring, %.1f energy; they land up to %.1f m from its centre (its crown's radius + rule seed_reach / seed size). " +
				"Growth until full size; then its seeds are paid from its spare energy: in full sun it nets %.2f / s, all of it into seeds once its store is past seed_keep " +
				"(at most what its stock takes in: growth x grow_rate x its mass per s, and its roots). A litter costs %.1f (its mass + their energy), so one every %s. Seeds never put it in debt; " +
				"in shade it makes fewer.") % [en["cap"], en["litter"], en["breed_energy"], en["spread"], en["seed_draw"], en.get("litter_cost", 0.0), lt]
	else:
		al.tooltip_text = ("Holds up to %.1f energy. One breeding: %d offspring, %.1f energy. A litter costs %.1f " +
				"(its mass + their energy), paid from its stock and its spare energy (above seed_keep), so one every %s here (%.2f / s). " +
				"Seeds never put it in debt.") % [en["cap"], en["litter"], en["breed_energy"], en.get("litter_cost", 0.0), lt, en["seed_draw"]]
	al.mouse_filter = Control.MOUSE_FILTER_PASS
	_energy_box.add_child(al)

	# Its leaves (an adult): the light curve, its numbers, its shape
	_light_card.visible = photo
	_light_box.visible = photo
	_clear(_light_box)
	if photo:
		var lr := EvoCosts.light_response(genome, rules, env)
		_resp_chart.data = lr
		_resp_chart.light = _env_light.value
		_resp_chart.tooltip_text = ("An adult's leaves: energy they make (less their light damage) by light. Best light %.2f: their capacity, " +
				"sun leaves make more but cost more to keep, shade leaves are cheap. Its curve peaks at its best light, as high as its " +
				"specialisation (%.2f), and falls in weaker and stronger light: the more specialised, the faster. The light axis is in ratios (half and " +
				"double the light are as far from the peak); shaded: more than full sun. The top of the chart is fixed: the most leaves of this size can make in full sun") % [lr["opt"], EvoCosts.gene(genome, "specialisation")]
		_resp_chart.queue_redraw()
		var comp: float = lr["comp"]
		var g2 := GridContainer.new()
		g2.columns = 4
		g2.add_theme_constant_override("h_separation", 10)
		g2.add_theme_constant_override("v_separation", 0)
		for r in [["Best light", "%.2f" % lr["opt"], "Its light_opt gene: where its leaves work best"],
				["Makes at best", "%.2f / s" % lr["pmax"], "Most energy an adult's leaves make (at light %.2f)" % lr["best"]],
				["Breaks even", ("light %.2f" % comp) if comp >= 0.0 else "never", "Light where an adult makes all it burns; below it, it starves"],
				["In full sun", "%.2f / s" % lr["full"], "Energy an adult's leaves make at light 1"],
				["Half its best", "light %.2f" % lr["half"], "Lowest light at which it makes half its best (low: shade leaves)"],
				["In the dark", "−%.2f / s" % lr["rd"], "What an adult burns with no light"]]:
			var a := _text(r[0], EvoTheme.DIM, 12)
			a.tooltip_text = r[2]
			a.mouse_filter = Control.MOUSE_FILTER_PASS
			g2.add_child(a)
			g2.add_child(_text(r[1], EvoTheme.BAD if r[0] == "Breaks even" and comp < 0.0 else Color.WHITE, 12))
		_light_box.add_child(g2)
		var bd := EvoCosts.body_at(genome, en["mass"], rules)
		var lh := float(rules.get("light_layer", 2.0))
		var adult_h := EvoCosts.shape_at(genome, en["mass"], rules).x
		var shape := _text("Adult: %.1f m high (light layer %d, %.1f to %.1f m) · %.1f m wide, %.1f m² of leaves" % [
				adult_h, EvoLight.layer_of(adult_h, lh) + 1, EvoLight.layer_of(adult_h, lh) * lh, (EvoLight.layer_of(adult_h, lh) + 1) * lh,
				2.0 * bd.z, EvoLight.leaf_area(bd.z)], EvoTheme.DIM, 12, true)
		shape.tooltip_text = ("Its leaves are its top: its top area (π width² / 4) makes energy; its height x width " +
				"costs. Height layers rule light_layer thick: plants whose tops are in the same layer share the light where they " +
				"overlap; those in lower layers get the shade of every crown above (crown_darkness each).")
		shape.mouse_filter = Control.MOUSE_FILTER_PASS
		_light_box.add_child(shape)

	# Nutrients: a row per element
	_clear(_nutr_box)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 14)
	var heads := [["", ""], ["adult", "In the adult body"], ["offspring", "In each offspring"],
			["breeding", "Given away per breeding (the whole litter)"]]
	for h in heads:
		var hl := _text(h[0], EvoTheme.DIM)
		hl.tooltip_text = h[1]
		hl.mouse_filter = Control.MOUSE_FILTER_PASS
		grid.add_child(hl)
	for e in EvoRegistry.ELEMENTS:
		if not EvoGenome.Body.uses(e):
			continue
		var name_l := _text("● " + EvoRegistry.ELEMENT_NAMES[e], EvoRegistry.ELEMENT_COLORS[e])
		grid.add_child(name_l)
		grid.add_child(_text("%.2f" % nu["adult"][e]))
		grid.add_child(_text("%.3f" % nu["offspring"][e]))
		grid.add_child(_text("%.3f" % nu["breeding"][e]))
	_nutr_box.add_child(grid)
	var src := "its roots (water, up to %.2f / s)%s" % [nu["uptake_per_s"], " and its own sugar (carbon)" if EvoGenome.Body.CARBON else ""]
	if eats and EvoCosts.gene(genome, "uptake") <= 0.0:
		src = "its food (what it bites builds its body)"
	elif eats:
		src += " and its food"
	_nutr_box.add_child(_text("Taken from %s." % src, EvoTheme.DIM, 13, true))

	# Compute
	_clear(_comp_box)
	var grass_cp: float = EvoCosts.compute(EvoGenome.make())["total"]
	var tot: float = cp["total"]
	_comp_box.add_child(_text("%.0f µs per simulated second  (x%.0f a plant)" % [tot, tot / maxf(grass_cp, 1e-6)],
			EvoTheme.GOOD if plant else (EvoTheme.ACCENT if tot < 800.0 else EvoTheme.BAD), 15))
	if plant:
		_bar(_comp_box, "Body (every 8 steps)", cp["body"], tot, Color(0.55, 0.85, 0.5), false)
	else:
		_bar(_comp_box, "Moving, eating (every step)", cp["moving"], tot, Color(0.9, 0.6, 0.8), false)
		_bar(_comp_box, "Thinking (%.0f / s)" % cp["think_per_s"], cp["thinking"], tot, Color(0.6, 0.75, 1.0), false)
		_bar(_comp_box, "Senses (~%.0f neighbours)" % cp["scan"], cp["senses"], tot, Color(0.5, 0.9, 0.9), false)
	var per_frame := int(16000.0 / maxf(tot / EvoCosts.STEPS_PER_S, 1e-6))
	_comp_box.add_child(_text("GDScript engine: about %d of them fill a 16 ms frame at normal speed. The GPU engine is far cheaper (its cost is mostly the agent count). Animals: think less often or sense less far to save." % per_frame, EvoTheme.DIM, 13, true))

	_update_glance(lf, plant)

	# Life
	_life_chart.data = lf
	_life_chart.queue_redraw()
	_clear(_life_box)
	var adult: float = lf["adult_at"]
	var first: float = lf["first_breed"]
	_life_box.add_child(_text("Adult stage at %s · first breeds at %s · %d offspring in its life · %s." % [
			("%.0f s" % adult) if adult >= 0.0 else "never", ("%.0f s" % first) if first >= 0.0 else "never",
			lf["offspring"], lf["end"]], EvoTheme.GOOD if lf["offspring"] > 1 else EvoTheme.BAD, 13, true))
	_life_box.add_child(_text("Green: mass · yellow: energy · ticks: births. Alone, nothing eats it, its food never runs out: the test bench shows the real thing.", EvoTheme.DIM, 13, true))


## What one of its seeds costs, and one litter (of the last life stage that makes seeds):
## its first stage's mass x (grow_cost + child_energy). full: said in full, for a tooltip.
func _seed_price(full := false) -> String:
	var g := EvoGenome.snap_size(design.duplicate(), float(rules.get("size_step", 0.25)))   # (its sizes as it will be born)
	var m := EvoCosts.child_mass(g, rules)
	var per := float(rules.grow_cost) + float(rules.child_energy)
	var litter := 1
	for s in EvoGenome.stage_count(g):
		var st := EvoGenome.stage(g, s)
		if EvoCosts.gene(st, "seeds") >= 0.5 and EvoCosts.gene(st, "dormant") <= 0.5:
			litter = maxi(int(EvoCosts.gene(st, "litter")), 1)
	if full:
		return "One: mass %s x (grow_cost %s + child_energy %s) = %s energy. A litter of %d: %s" % [String.num(m, 3),
				String.num(rules.grow_cost, 2), String.num(rules.child_energy, 2), String.num(m * per, 3), litter, String.num(m * per * litter, 3)]
	return "one %s, litter of %d: %s" % [String.num(m * per, 2 if m * per >= 0.1 else 4), litter, String.num(m * per * litter, 2 if m * per >= 0.1 else 4)]


## Its life at a glance: one bar for its life (milestones and litters as lines), and where
## its energy goes over its whole life (upkeep: its detail folds open).
var _upkeep_open := false

func _update_glance(lf: Dictionary, plant: bool) -> void:
	_clear(_glance_box)
	var span: float = lf["span"]
	var b: Dictionary = lf["budget"]
	var first: float = lf["first_breed"]
	_glance_box.add_child(_head_text(("Its life: %.0f s, then old age" % span) if lf["dies_old"]
			else _long_life(span)))
	var tl := TimelineBar.new()
	tl.span = span
	tl.t_half = lf["t_half"]
	tl.t_full = lf["t_full"]
	tl.first = first
	tl.breeds = lf["breed_t"]
	var early: bool = float(lf["lived"]) < span - 1.0
	tl.lived = float(lf["lived"]) if early else -1.0
	tl.tooltip_text = ("The bar: its lifespan, filled for as long as it lives (empty after: it died early). Red until its first seeds, blue after. Lines: white thin, half size; " +
			"white, full size; gold, each litter released (thick: the first).")
	_glance_box.add_child(tl)
	var marks := PackedStringArray()
	var jumps: PackedFloat32Array = lf["jumps"]
	var nst := EvoGenome.stage_count(design)
	for s in range(1, nst):
		marks.append("stage %d %s" % [s + 1, ("%.0f s" % jumps[s - 1]) if s - 1 < jumps.size() else "never"])
	for m in [["first seeds" if plant else "first breeding", first]]:
		marks.append("%s %s" % [m[0], ("%.0f s" % m[1]) if m[1] >= 0.0 else "never"])
	if early:
		marks.append(String(lf["end"]))
	_glance_box.add_child(_text(" · ".join(marks), EvoTheme.BAD if early else EvoTheme.DIM, 12, true))
	var lit: int = lf["litters"]
	var adult_time: float = span - first if first >= 0.0 else 0.0
	_glance_box.add_child(_text(("%d litters, %d offspring%s; %.1f offspring per 100 s once breeding." % [lit, lf["offspring"],
			(", one every %s s" % (("%.0f" if lf["every"] >= 10.0 else "%.1f") % lf["every"])) if lf["every"] > 0.0 else "",
			100.0 * lf["offspring"] / maxf(adult_time, 1e-6)])
			if lit > 0 else "It never breeds in its life (" + String(lf["end"]) + ").",
			EvoTheme.GOOD if lit > 0 else EvoTheme.BAD, 13, true))
	# Energy over its life: what came in, where it went (one scale). Starved: the totals go
	# on in debt to the end of its lifespan (life(in_debt)); the debt: red
	# Energy of its plan (theoretical): it grows at its full growth gene to full size, its seeds
	# fill at their full rate, to the end of its lifespan, nothing limiting it (in debt if it
	# must): Out, what that plan costs; In, what its leaves make on it
	var real_debt: float = lf.get("debt", 0.0)
	var ld := EvoCosts.life(design, rules, _env(), 0.25, _life_run(), true, true)
	b = ld["budget"]
	var gained: float = b.gained + float(ld["start_energy"])
	var debt: float = ld.get("debt", 0.0)
	var outs := [["Upkeep", b.upkeep, Color(0.7, 0.7, 0.75), "The price of being alive, summed over its life (small while young). Per second: the Energy section. Click: its detail"],
			["Body", b.growth, Color(0.45, 0.9, 0.45), "Building its body: grow_cost per unit of mass"],
			["Seeds" if plant else "Litter", b.seeds, Color(1.0, 0.8, 0.3), "Its litters: offspring mass built and the energy each carries (grow_cost + child_energy per unit).\n" + _seed_price(true)],
			["Wasted", b.lost, Color(0.85, 0.5, 0.25), "Made while its store was full (it holds at most energy cap x its mass): lost. Big: it could afford more growth, more seeds or cheaper leaves"],
			["Unspent", ld["left"], Color(0.45, 0.45, 0.5), "Still in its store when it dies (or the run ends)"]]
	var need := 0.0
	for r in outs:
		need += r[1]
	var short := debt                             # (what it owes at the end of its lifespan)
	if maxf(gained, need) <= 1e-6:
		return
	var eh := _head_text("Its plan's energy (full growth, full seeds, whole lifespan): in %.0f, out %.0f" % [gained, need])
	eh.tooltip_text = ("Theoretical: it grows at its full growth gene to full size, then its seeds fill at their full rate, to the end " +
			"of its lifespan, with no energy, soil or food limit (in debt if it must). Out: what that plan costs. In: what its leaves " +
			"make along it. Short (red): the plan costs more than it makes. (Its real life, above: it may be slower, stunted or starve.)")
	eh.mouse_filter = Control.MOUSE_FILTER_PASS
	_glance_box.add_child(eh)
	# its debt: one line, always there (the layout doesn't move when it starts to starve)
	var short_now: bool = float(ld["max_debt"]) > 1e-3
	var dl := _text(("Short: %s at most, %s at the end" % [_amount(ld["max_debt"]), _amount(debt)]) if short_now
			else "Short: never, its leaves pay for its plan", EvoTheme.BAD if short_now else EvoTheme.DIM, 12)
	dl.clip_text = true
	dl.tooltip_text = ("Its plan in debt: how deep it went (at most) and what it still owes at the end of its lifespan. " +
			"It grows smoothly with how far its design is from paying for its plan")
	dl.mouse_filter = Control.MOUSE_FILTER_PASS
	_glance_box.add_child(dl)
	var top := maxf(gained, need)
	var inb := StackBar.new()
	inb.top = top
	inb.parts = [[gained, Color(1.0, 0.92, 0.35)]]
	if short > 0.5:
		inb.parts.append([short, EvoTheme.BAD, true])        # (hatched: owed)
	inb.tooltip_text = ("In: all it would gain on its plan (%s) and the energy its seed came with. " % ("light" if plant else "light and food")
			+ ("Red, hatched: what its plan costs beyond what its leaves make on it (%.0f)" % short if short > 0.5 else "Its leaves pay for its plan"))
	_glance_box.add_child(_labeled("In", inb, "%.0f" % gained))
	var outb := StackBar.new()
	outb.top = top
	for r in outs:
		if r[1] > 1e-6:
			outb.parts.append([r[1], r[2]])
	outb.tooltip_text = "Out: where it went (colours below)"
	_glance_box.add_child(_labeled("Out", outb, "%.0f" % need, EvoTheme.BAD if short > 0.5 else Color.WHITE))
	# legend: two columns, colour, name, value (share of out)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 14)
	for r in outs:
		var v: float = r[1]
		if v <= 1e-6:
			continue
		var cell := HBoxContainer.new()
		cell.add_theme_constant_override("separation", 5)
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.tooltip_text = r[3]
		var dot := ColorRect.new()
		dot.color = r[2]
		dot.custom_minimum_size = Vector2(10, 10)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.mouse_filter = Control.MOUSE_FILTER_PASS
		cell.add_child(dot)
		var txt := "%s %.0f (%d%%)" % [r[0], v, roundi(100.0 * v / need)]
		if r[0] in ["Seeds", "Litter"]:
			txt += " (%s)" % _seed_price()
		if r[0] == "Upkeep":
			var arrow := Button.new()
			arrow.flat = true
			arrow.text = ("▾ " if _upkeep_open else "▸ ") + txt
			arrow.tooltip_text = r[3]
			arrow.add_theme_font_size_override("font_size", 12)
			arrow.pressed.connect(func():
				_upkeep_open = not _upkeep_open
				_update_glance(lf, plant))
			cell.add_child(arrow)
		else:
			var l := _text(txt, EvoTheme.BAD if r[2] == EvoTheme.BAD else Color.WHITE, 12)
			l.mouse_filter = Control.MOUSE_FILTER_PASS
			cell.add_child(l)
		grid.add_child(cell)
	_glance_box.add_child(grid)
	if _upkeep_open:                              # its upkeep, part by part (after it starved: added in)
		for r in [["leaves", "up_leaves", "Its leaves' upkeep (rule photo_cost)"],
				["body", "up_body", "Its body's upkeep (rule upkeep_base; a plant pays none)"],
				["growth upkeep", "up_growth", "Its growth capacity, always (rule growth_upkeep x growth gene x leaf area x best light)"],
				["shape", "up_shape", "How far it is from the best height for its width (working leaves x shape_strictness x ln(height / best height)²; best height = shape_height x width^shape_slope)"],
				["moving", "up_other", "Moving and flying"]]:
			var v: float = b[r[1]]
			if v > 1e-6:
				_pbar(_glance_box, "    " + r[0], v / need, "%.0f  (%d%%)" % [v, roundi(100.0 * v / need)], Color(0.6, 0.6, 0.65), r[2])
	# its store over its life: red where it's empty (it starves at zero)
	var sl := StoreLine.new()
	sl.span = span
	sl.t = lf["t"]
	sl.e = lf["energy"]
	sl.cap = float(lf["adult_mass"]) * float(rules.energy_cap)
	sl.died = float(lf["lived"]) if early else -1.0
	sl.debt = real_debt
	sl.tooltip_text = ("Its energy store over its lifespan (top: its highest). Red: its fall to empty; a red cross: it starved there"
			+ (" (%.1f short)" % real_debt if real_debt > 0.0 else ""))
	_glance_box.add_child(_labeled("Store", sl))


## A row: a short label, then the control.
func _labeled(label: String, c: Control, value := "", vcolor := Color.WHITE) -> Control:
	var row := HBoxContainer.new()
	var l := _text(label, EvoTheme.DIM, 12)
	l.custom_minimum_size.x = 44
	row.add_child(l)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(c)
	if value != "":                               # (its number, on the right)
		var n := _text(value, vcolor, 12)
		n.custom_minimum_size.x = 52
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(n)
	return row


static func _amount(v: float) -> String:
	return ("%.0f" if v >= 10.0 else ("%.1f" if v >= 0.1 else "%.2f")) % v


func _head_text(t: String) -> Label:
	var l := _text(t, EvoTheme.ACCENT, 12)
	return l


## A progress bar: label, a 0..1 bar, its text on the right; tip on hover.
func _pbar(box: Control, label: String, frac: float, value: String, color: Color, tip := "", head: Control = null) -> void:
	var row := HBoxContainer.new()
	row.tooltip_text = tip
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var l: Control = head if head != null else _text(label, EvoTheme.DIM if label.begins_with("  ") else Color.WHITE)
	l.custom_minimum_size.x = 150
	l.mouse_filter = Control.MOUSE_FILTER_PASS if head == null else Control.MOUSE_FILTER_STOP
	row.add_child(l)
	var b := Bar.new()
	b.frac = clampf(frac, 0.0, 1.0)
	b.color = color
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(b)
	var n := _text(value)
	n.custom_minimum_size.x = 100
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(n)
	box.add_child(row)


func _bar(box: Control, label: String, v: float, top: float, color: Color, gain: bool, tip := "") -> void:
	if v <= 1e-5:
		return
	var row := HBoxContainer.new()
	row.tooltip_text = tip
	var l := _text(label)
	l.custom_minimum_size.x = 150
	row.add_child(l)
	var b := Bar.new()
	b.frac = clampf(v / maxf(top, 1e-6), 0.0, 1.0)
	b.color = color
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(b)
	var n := _text(("+%.2f" if gain else "−%.2f") % v)
	n.custom_minimum_size.x = 60
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(n)
	box.add_child(row)


func _text(t: String, color := Color.WHITE, font := 13, wrap := false) -> Label:
	var l := Label.new()
	l.text = t
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", font)
	return l


func _clear(box: Control) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


func _btn(text: String, tip: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.pressed.connect(f)
	return b


# --- Test bench ------------------------------------------------------------------------------
# A small world of its own (40 x 40 m, GDScript engine): copies of the design, and some food
# if it eats. Restart takes the design as it is now.

func _build_bench() -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	var vpc := SubViewportContainer.new()
	vpc.stretch = true
	vpc.custom_minimum_size = Vector2(0, 240)
	vpc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(vpc)
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vpc.add_child(vp)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.08, 0.1, 0.12)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.6, 0.65)
	env.environment = e
	vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.9, 0.6, 0.0)
	vp.add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = BENCH_SIZE
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.22, 0.17, 0.12)
	plane.material = gm
	ground.mesh = plane
	ground.position = Vector3(BENCH_SIZE.x * 0.5, 0, BENCH_SIZE.y * 0.5)
	vp.add_child(ground)
	var cam := Camera3D.new()
	cam.position = Vector3(BENCH_SIZE.x * 0.5, 24, BENCH_SIZE.y * 0.5 + 21)
	vp.add_child(cam)
	cam.look_at_from_position(cam.position, Vector3(BENCH_SIZE.x * 0.5, 0, BENCH_SIZE.y * 0.5 + 2))
	vp.add_child(_bench_view)

	var row := HBoxContainer.new()
	col.add_child(row)
	_bench_run_btn.text = "▶ Run"
	_bench_run_btn.pressed.connect(func():
		_bench_running = not _bench_running
		_bench_run_btn.text = "⏸ Pause" if _bench_running else "▶ Run")
	row.add_child(_bench_run_btn)
	row.add_child(_btn("↻ Restart", "Start again with the design as it is now", _bench_reset))
	var speed := OptionButton.new()
	for sp in [1, 4, 16, 64]:
		speed.add_item("x%d" % sp)
	speed.item_selected.connect(func(k): _bench_speed = [1, 4, 16, 64][k])
	speed.tooltip_text = "Steps per frame"
	row.add_child(speed)
	var grid := GridContainer.new()
	grid.columns = 2
	col.add_child(grid)
	grid.add_child(_text("Copies"))
	_bench_copies.min_value = 1
	_bench_copies.max_value = 500
	_bench_copies.value = 20
	grid.add_child(_bench_copies)
	grid.add_child(_text("Food"))
	_bench_food.tooltip_text = "Placed with it (e.g. plants for an eater)"
	_bench_food.fit_to_longest_item = false
	_bench_food.clip_text = true
	_bench_food.custom_minimum_size.x = 150
	_bench_food.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(_bench_food)
	grid.add_child(_text("Food count"))
	_bench_food_n.min_value = 0
	_bench_food_n.max_value = 3000
	_bench_food_n.value = 300
	grid.add_child(_bench_food_n)
	if "bite" in EvoRegistry.ASLEEP:              # (nothing eats for now)
		for k in range(2, 6):
			grid.get_child(k).visible = false
	_bench_chart = BenchChart.new()
	col.add_child(_bench_chart)
	_bench_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bench_info.custom_minimum_size.y = 60
	col.add_child(_bench_info)
	return col


func _bench_reset() -> void:
	_bench = EvoWorld.new(randi() % 100000, BENCH_SIZE)
	_bench.soil.plenty = true
	_bench.set_rules(rules)                       # (the shown world's rules)
	var c := BENCH_SIZE * 0.5
	var at := Vector3(c.x, 0, c.y)
	var food_name := _bench_food.get_item_text(_bench_food.selected) if _bench_food.item_count > 0 else "(none)"
	var all := EvoDesigns.all()
	if all.has(food_name) and _bench_food_n.value > 0:
		_bench.place(all[food_name], at, int(_bench_food_n.value), 18.0, 2)
	_bench.place(design, at, int(_bench_copies.value), 8.0, 1)
	_bench_view.world = _bench
	_bench_us = 0.0
	if _bench_chart != null:
		_bench_chart.clear()
	_bench_update_info()


func _bench_update_info() -> void:
	var p := _bench.pop
	var mine := 0
	var food := 0
	var e_frac := 0.0
	var size := 0.0
	var cap := float(_bench.rules.energy_cap)
	for i in p.count:
		if p.state[i] != EvoPopulation.ALIVE:
			continue
		if p.lineage[i] == 1:
			mine += 1
			e_frac += p.energy[i] / maxf(p.biomass[i] * cap, 1e-6)
			size += p.size[i]
		else:
			food += 1
	var dead := PackedStringArray()
	for cause in _bench.deaths:
		dead.append("%s %d" % [cause, _bench.deaths[cause]])
	_bench_info.text = "time %.0f s · design alive %d (mean size %.2f m, energy %.0f%% full) · food alive %d\nbirths %d · deaths: %s\nmeasured %.1f µs per agent per step (all agents, GDScript)" % [
			_bench.time, mine, size / maxi(mine, 1), 100.0 * e_frac / maxi(mine, 1), food, _bench.births,
			", ".join(dead) if not dead.is_empty() else "none", _bench_us]
	if _bench_running:
		_bench_chart.add(_bench.time, mine, food)


# --- Small drawings ---------------------------------------------------------------------------

## Its life as one bar: filled to its lifespan, red before its first seeds and blue after;
## lines: half size, full size, every litter (the first thick).
class TimelineBar extends Control:
	var span := 1.0
	var t_half := -1.0
	var t_full := -1.0
	var first := -1.0
	var lived := -1.0                             # when it died (before its lifespan: starved)
	var breeds := PackedFloat32Array()

	func _ready() -> void:
		custom_minimum_size = Vector2(200, 26)
		mouse_filter = Control.MOUSE_FILTER_PASS

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var xe := w * clampf(lived / span, 0.0, 1.0) if lived >= 0.0 else w   # (its life: filled)
		draw_rect(Rect2(0, 4, w, h - 8), Color(1, 1, 1, 0.06))
		var x0 := minf(w * clampf(first / span, 0.0, 1.0), xe) if first >= 0.0 else xe
		draw_rect(Rect2(0, 4, x0, h - 8), Color(0.85, 0.3, 0.3, 0.85))
		if x0 < xe:
			draw_rect(Rect2(x0, 4, xe - x0, h - 8), Color(0.35, 0.6, 1.0, 0.85))
		var last := -INF                          # (many litters: at most one line per 6 px)
		for k in breeds.size():
			var x := w * clampf(breeds[k] / span, 0.0, 1.0)
			if x - last < 6.0:
				continue
			last = x
			draw_line(Vector2(x, 4), Vector2(x, h - 4), Color(1.0, 0.82, 0.3, 0.6), 1.0)
		if first >= 0.0:
			draw_line(Vector2(x0, 0), Vector2(x0, h), Color(1.0, 0.82, 0.3), 3.0)
		if t_half >= 0.0:
			var x := w * clampf(t_half / span, 0.0, 1.0)
			draw_line(Vector2(x, 0), Vector2(x, h), Color(1, 1, 1, 0.8), 1.0)
		if t_full >= 0.0:
			var x := w * clampf(t_full / span, 0.0, 1.0)
			draw_line(Vector2(x, 0), Vector2(x, h), Color.WHITE, 2.0)


## Segments side by side on one scale: parts = [[value, colour, hatched?]...], top = the full width.
class StackBar extends Control:
	var parts: Array = []
	var top := 1.0

	func _ready() -> void:
		custom_minimum_size = Vector2(60, 18)

	func _draw() -> void:
		var h := size.y - 4
		draw_rect(Rect2(0, 2, size.x, h), Color(1, 1, 1, 0.05))
		var x := 0.0
		for p in parts:
			var w := size.x * float(p[0]) / maxf(top, 1e-6)
			var c: Color = p[1]
			if p.size() > 2 and p[2]:             # hatched: owed, not paid
				draw_rect(Rect2(x, 2, w, h), Color(c, 0.25))
				var k := -h
				while k < w:
					var x0 := maxf(k, 0.0)
					var x1 := minf(k + h, w)
					if x1 > x0:
						draw_line(Vector2(x + x0, 2 + h - (x0 - k)), Vector2(x + x1, 2 + h - (x1 - k)), c, 1.5)
					k += 6.0
				draw_rect(Rect2(x, 2, w, h), c, false, 1.0)
			else:
				draw_rect(Rect2(x, 2, w, h), c)
			x += w
			if x < size.x - 0.5:
				draw_line(Vector2(x, 2), Vector2(x, 2 + h), Color(0, 0, 0, 0.5), 1.0)


## Its energy store over its lifespan (0 at the bottom, cap at the top): red where empty.
class StoreLine extends Control:
	var span := 1.0
	var t := PackedFloat32Array()
	var e := PackedFloat32Array()
	var cap := 1.0
	var died := -1.0
	var debt := 0.0

	func _ready() -> void:
		custom_minimum_size = Vector2(60, 34)

	func _draw() -> void:
		var h := size.y - 4
		draw_rect(Rect2(0, 2, size.x, h), Color(1, 1, 1, 0.05))
		var top := 0.0                            # (top: its highest store)
		for v in e:
			top = maxf(top, v)
		if top <= 1e-6:
			top = cap
		var pt := func(k: int) -> Vector2:
			return Vector2(size.x * clampf(t[k] / maxf(span, 1e-6), 0.0, 1.0), 2 + h - h * clampf(e[k] / maxf(top, 1e-6), 0.0, 1.0))
		# red: its last fall to empty before it starved (a young plant at 0 that spends all on
		# growth is fine: blue)
		var fall := t.size()
		if died >= 0.0:
			fall = 0
			var hi := 0.0
			for k in t.size():
				hi = maxf(hi, e[k])
			for k in range(t.size() - 1, -1, -1):
				if e[k] >= hi * 0.5 or e[k] > top * 0.05:
					fall = k
					break
		for k in t.size() - 1:
			var a: Vector2 = pt.call(k)
			var b: Vector2 = pt.call(k + 1)
			var red := k >= fall
			draw_line(a, b, EvoTheme.BAD if red else Color(0.5, 0.8, 1.0), 2.0 if red else 1.5, true)
		if died >= 0.0:                           # starved: a red cross, then nothing
			var x := size.x * clampf(died / maxf(span, 1e-6), 0.0, 1.0)
			draw_rect(Rect2(x, 2, size.x - x, h), Color(EvoTheme.BAD, 0.12))
			var y := 2 + h - 4.0
			draw_line(Vector2(x - 4, y - 4), Vector2(x + 4, y + 4), EvoTheme.BAD, 2.0)
			draw_line(Vector2(x - 4, y + 4), Vector2(x + 4, y - 4), EvoTheme.BAD, 2.0)


class Bar extends Control:
	var frac := 0.0
	var color := Color.WHITE

	func _ready() -> void:
		custom_minimum_size = Vector2(60, 14)

	func _draw() -> void:
		draw_rect(Rect2(0, 3, size.x, size.y - 6), Color(1, 1, 1, 0.06))
		draw_rect(Rect2(0, 3, size.x * frac, size.y - 6), color)


## A consideration's curve (input 0..1 -> score 0..1).
class CurvePreview extends Control:
	var studio: EvoDesignStudio
	var base := 0

	func _ready() -> void:
		custom_minimum_size = Vector2(90, 80)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.35))
		var g := studio.genome
		if int(g[base]) <= 0:
			draw_string(get_theme_default_font(), Vector2(6, size.y * 0.5), "unused",
					HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.5))
			return
		var pts := PackedVector2Array()
		for k in 33:
			var x := k / 32.0
			var y := EvoBrainDefs.curve(int(g[base + 1]), x, g[base + 2], g[base + 3], g[base + 4] > 0.5)
			pts.append(Vector2(x * size.x, size.y - y * size.y))
		draw_polyline(pts, Color(0.5, 0.9, 1.0), 2.0, true)


## Light response: gross energy vs light (yellow), what it burns (red line), the
## compensation point (tick) and the light set above (white dashes). Light on a ratio (log)
## axis, past full sun (shaded: no such light here): the curve is a Gaussian on it. The y axis
## is fixed: its top is the most leaves of this size can make in full sun (photosynthesis, best
## light and specialisation all 1), so the genes move the curve, not the axis.
class ResponseChart extends Control:
	const L_LO := 0.03
	const L_HI := 4.0
	var data := {}
	var light := 1.0

	func _ready() -> void:
		custom_minimum_size = Vector2(0, 130)

	func _x(l: float) -> float:
		return log(clampf(l, L_LO, L_HI) / L_LO) / log(L_HI / L_LO) * size.x

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.3))
		if data.is_empty():
			return
		var rd: float = data["rd"]
		var top := maxf(float(data["unit"]), 1e-4)
		var y0 := 14.0
		var h := size.y - y0 - 16.0
		var y_of := func(v: float) -> float: return y0 + h - clampf(v / top, 0.0, 1.0) * h
		var font := get_theme_default_font()
		var dim := Color(1, 1, 1, 0.5)
		draw_rect(Rect2(_x(1.0), y0, size.x - _x(1.0), h), Color(1, 1, 1, 0.05))
		for f in [0.25, 0.5, 0.75, 1.0]:
			draw_line(Vector2(0, y_of.call(f * top)), Vector2(size.x, y_of.call(f * top)), Color(1, 1, 1, 0.12), 1.0)
			draw_string(font, Vector2(4, y_of.call(f * top) - 2), "%.2f / s" % (f * top), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, dim)
		for t in [[0.05, "0.05"], [0.1, "0.1"], [0.25, "0.25"], [0.5, "0.5"], [0.75, "0.75"], [1.0, "full sun"],
				[1.25, ""], [1.5, "1.5"], [1.75, ""], [2.0, "2"]]:
			draw_line(Vector2(_x(t[0]), y0), Vector2(_x(t[0]), y0 + h), Color(1, 1, 1, 0.08), 1.0)
			draw_string(font, Vector2(_x(t[0]) - 30, size.y - 3), t[1], HORIZONTAL_ALIGNMENT_CENTER, 60, 10, dim)
		var pts := PackedVector2Array()
		for k in 121:
			var l := L_LO * pow(L_HI / L_LO, k / 120.0)
			pts.append(Vector2(_x(l), y_of.call(float(data["amp"]) * EvoLight.response(l, data["opt"], data["spec"], data["spread"]))))
		draw_polyline(pts, Color(1.0, 0.9, 0.35), 2.0, true)
		draw_line(Vector2(0, y_of.call(rd)), Vector2(size.x, y_of.call(rd)), Color(0.95, 0.4, 0.35, 0.8), 1.0)
		var comp: float = data["comp"]
		if comp >= 0.0:
			draw_line(Vector2(_x(comp), y_of.call(rd) - 6), Vector2(_x(comp), y_of.call(rd) + 6), Color.WHITE, 2.0)
		draw_dashed_line(Vector2(_x(light), y0), Vector2(_x(light), y0 + h), dim, 1.0, 4.0)
		draw_string(font, Vector2(size.x - 34, y_of.call(rd) - 3), "burns", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.95, 0.5, 0.45))


## One life (EvoCosts.life): mass and energy over time, a tick per birth.
class LifeChart extends Control:
	var data := {}

	func _ready() -> void:
		custom_minimum_size = Vector2(0, 120)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.3))
		if data.is_empty():
			return
		var ts: PackedFloat32Array = data["t"]
		var n := ts.size()
		if n < 2:
			return
		var t_end := maxf(ts[n - 1], 1e-3)
		var curves := [[data["mass"], Color(0.55, 0.9, 0.5)], [data["energy"], Color(1.0, 0.85, 0.35)]]
		for cv in curves:
			var v: PackedFloat32Array = cv[0]
			var top := 1e-6
			for x in v:
				top = maxf(top, x)
			var pts := PackedVector2Array()
			for k in n:
				pts.append(Vector2(ts[k] / t_end * size.x, size.y - 4 - v[k] / top * (size.y - 18)))
			draw_polyline(pts, cv[1], 1.5, true)
		var b: PackedFloat32Array = data["births"]
		for k in range(1, n):
			if b[k] > b[k - 1]:
				var x := ts[k] / t_end * size.x
				draw_line(Vector2(x, size.y - 10), Vector2(x, size.y), Color(1, 1, 1, 0.7), 1.0)
		var font := get_theme_default_font()
		draw_string(font, Vector2(4, 12), "0 s", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.5))
		draw_string(font, Vector2(size.x - 50, 12), "%.0f s" % t_end, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.5))


## The population over time (EvoEquation.at), from few: with the disturbance (green), without
## (grey), and K.
class PopChart extends Control:
	var data := {}

	func _ready() -> void:
		custom_minimum_size = Vector2(0, 130)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.3))
		if data.is_empty() or data.why != "" or data.K <= 0.0:
			return
		var r: float = data.r
		var K: float = data.K
		var D: float = data.D
		var t_end := 14.0 / maxf(r - D, 0.4 * r)
		var y := func(n: float) -> float: return size.y - 4.0 - n / K * (size.y - 22.0)
		draw_dashed_line(Vector2(0, y.call(K)), Vector2(size.x, y.call(K)), Color(1, 1, 1, 0.4), 1.0, 5.0)
		for c in ([[0.0, Color(0.65, 0.65, 0.65)], [D, Color(0.55, 0.9, 0.5)]] if D > 0.0 else [[0.0, Color(0.55, 0.9, 0.5)]]):
			var pts := PackedVector2Array()
			for k in 121:
				pts.append(Vector2(k / 120.0 * size.x, y.call(EvoEquation.at(t_end * k / 120.0, K * (0.001 if D < r else 0.5), r, K, c[0]))))
			draw_polyline(pts, c[1], 1.5, true)
		var font := get_theme_default_font()
		draw_string(font, Vector2(4, 12), "K", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.6))
		draw_string(font, Vector2(size.x - 64, size.y - 8), "%.0f s" % t_end, HORIZONTAL_ALIGNMENT_RIGHT, 60, 10, Color(1, 1, 1, 0.5))


## Several species over time (EvoMix), each as a share of what it has alone.
class MixChart extends Control:
	var data := {}

	func _ready() -> void:
		custom_minimum_size = Vector2(0, 110)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.3))
		if data.is_empty():
			return
		var t: PackedFloat32Array = data.t
		var n := t.size()
		var end := t[n - 1]                       # (shown until nothing moves any more)
		for k in range(n - 1, 0, -1):
			var still := true
			for i in data.alone.size():
				still = still and absf(data.N[k][i] - data.end[i]) <= 0.02 * maxf(data.alone[i], 1e-9)
			if not still:
				end = minf(t[k] * 1.2, t[n - 1])
				break
		for i in data.alone.size():
			if not data.plant[i]:
				continue
			var pts := PackedVector2Array()
			for k in n:
				if t[k] <= end:
					pts.append(Vector2(t[k] / maxf(end, 1e-3) * size.x, size.y - 4.0 - clampf(data.N[k][i] / data.alone[i], 0.0, 1.05) * (size.y - 22.0)))
			if pts.size() > 1:
				draw_polyline(pts, MIX_COLORS[i], 1.5, true)
		var font := get_theme_default_font()
		draw_string(font, Vector2(4, 12), "share of what each has alone", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.5))
		draw_string(font, Vector2(size.x - 64, 12), "%.0f s" % end, HORIZONTAL_ALIGNMENT_RIGHT, 60, 10, Color(1, 1, 1, 0.5))


## The test bench's counts over time: the design (green), its food (grey).
class BenchChart extends Control:
	var t := PackedFloat32Array()
	var mine := PackedFloat32Array()
	var food := PackedFloat32Array()

	func _ready() -> void:
		custom_minimum_size = Vector2(0, 70)

	func clear() -> void:
		t.clear()
		mine.clear()
		food.clear()
		queue_redraw()

	func add(time: float, a: int, b: int) -> void:
		t.append(time)
		mine.append(a)
		food.append(b)
		if t.size() > 400:                       # keep it short: drop every other one
			var t2 := PackedFloat32Array()
			var m2 := PackedFloat32Array()
			var f2 := PackedFloat32Array()
			for k in range(0, t.size(), 2):
				t2.append(t[k])
				m2.append(mine[k])
				f2.append(food[k])
			t = t2
			mine = m2
			food = f2
		queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.3))
		var n := t.size()
		if n < 2:
			draw_string(get_theme_default_font(), Vector2(6, size.y * 0.55), "Run it to see how many live",
					HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.5))
			return
		# Each on its own scale (a few animals next to thousands of plants)
		var font := get_theme_default_font()
		var x_label := 4.0
		for cv in [[mine, Color(0.55, 0.9, 0.5), "design"], [food, Color(0.65, 0.65, 0.65), "food"]]:
			var v: PackedFloat32Array = cv[0]
			var top := 1.0
			for x in v:
				top = maxf(top, x)
			var pts := PackedVector2Array()
			for k in n:
				pts.append(Vector2(float(k) / (n - 1) * size.x, size.y - 3 - v[k] / top * (size.y - 18)))
			draw_polyline(pts, cv[1], 1.5, true)
			var txt := "%s: %d now, max %d" % [cv[2], int(v[n - 1]), int(top)]
			draw_string(font, Vector2(x_label, 12), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, cv[1])
			x_label += font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x + 14

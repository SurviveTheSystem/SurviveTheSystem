class_name EvoSettings
extends ScrollContainer
## Simulation settings, for the shown world or for every world:
##   World   size, grid cells, seed (applied with a button: reshapes the world), restart
##   Timing  how often each system handles each agent (in steps), grids, scent, stats
##   Rules   the world's physics (EvoWorld.rules)
##   Limits  and the run itself (step length, plant redraw)
## Built from the data: a new rule in EvoWorld.rules, or a system with an `every_label`,
## shows up here by itself. Changes apply at once (the worlds are synced first).

const Land := preload("res://evo/core/evo_land.gd")
var runner: EvoRunner
var view: EvoView
var strategies: EvoStrategies                  # (presets also keep its sowing settings)
var world: EvoWorld = null:
	set(v):
		world = v
		if is_inside_tree():
			_rebuild()

## Tooltips for the rules (the rest just show their name)
const RULE_INFO := {
	"photo_rate": "Energy per second per unit of leaf: this x best light x L / (L + best light), L the light it gets. Its best light is its leaves' capacity: they make at most this x best light, half of it at light = best light",
	"upkeep_base": "Energy per second per unit of mass, just to stay alive",
	"move_cost": "Extra upkeep per unit of mass at mobility 1 (x how fast it goes)",
	"flight_cost": "Extra upkeep per unit of mass at flight 1",
	"defence_cost": "Extra upkeep per unit of mass at defence 1",
	"photo_cost": "What leaves cost per second per unit of leaf, x their best light (light_opt) ^ leaf_cost_exp: sun leaves hold more machinery and cost more; shade leaves are cheap. Higher: a plant needs more light to break even",
	"grow_rate": "Growth per second, x growth gene x mass",
	"uptake_rate": "Most elements its roots take from the soil per second: this x its roots gene x its mass",
	"grow_cost": "Energy burnt per unit of mass built, besides the sugar the body is made of",
	"child_energy": "Energy the parent gives each offspring per unit of its mass (the parent pays it all). What the young can't hold (energy_cap) is kept as its seed reserve, used only when it runs short: a bigger value lets seedlings survive longer in shade or darkness. 0 (default): off, children start with no energy and cost only their body (grow_cost): plants live on light from the start, but ANIMALS STARVE AT BIRTH: set 6 for a world with animals. 6: none kept (under the cap)",
	"decay_rate": "Part of a dead body's water that goes into the air per second, in dry air. Slower in moist air, none where the air is full",
	"decay_time": "Seconds until a dead body is gone. The water it still holds then goes into the tiles under it, as many as it still covers",
	"max_speed": "Speed at mobility 1",
	"fly_height": "Cruising height at flight 1",
	"planet_rate": "Steps of the planet (rain, rivers, rot) per second of the world. More: dead matter rots sooner, and the world runs slower on your computer",
	"wind_speed": "Wind (m per second): it carries the water in the air, and the clouds. Faster: rain falls further from the lakes. 0: the water only spreads from tile to tile",
	"wind_to": "Where the wind goes, in degrees: 0 right on the map, 90 down, 180 left, 270 up.",
	"shade_cools": "How many °C cooler it is where leaves let no sun through. One crown over the whole place: about three quarters of it. 0: shade doesn't cool",
	"dry_cools": "How many °C cooler where water goes into the air (lakes, wet ground, leaves), for each unit per step on 4 x 4 m. At most 8 °C in all. 0: water doesn't cool",
	"air_rises": "Moist air is light and rises: how fast (m per second) the water in the air goes up. Faster: less fog on the ground, more high clouds, and more rain. 0: it spreads up and down alike, and clouds stay low",
	"high_cools": "How many °C cooler the air is at the top of the world (64 m) than at 0 m. Cold air holds less water (half for each 10 °C), so clouds form high. It changes only the air, not the ground. 0: height does nothing",
	"deep_cools": "How many °C cooler deep in the ground than bare ground in the sun. Half of the way there each 2 m down",
	"rot_speed": "Rot speed: how fast dead matter rots on and in the ground, at 15 °C on damp ground. Twice as fast for each 10 °C more; slow where it is dry, soaked or deep. Higher: less of it lies around, and the air keeps more carbon gas, so the planet is warmer. Too low: it piles up. 0: nothing rots there",
	"humus": "Part of what rots in the ground that becomes humus instead of carbon gas. Humus rots 10 x slower and helps the ground hold water: more of it stores more carbon and leaves less in the air. 0: none is made",
	"dead_roots": "Part of a dead plant's carbon that was its roots. It goes into the ground below it, down to 0.3 x its height, and rots slower there. The rest falls on the ground. 0: all of it",
	"nitrogen_fixing": "What lives on the roots takes nitrogen from the air when the ground has too little: at most this much per m² per second, and only where leaves work. The plants pay for it (fixing_cost). 0: only lightning brings any",
	"fixing_cost": "Sugar a plant burns for each unit of nitrogen fixed from the air (ammonia and nitrate of the ground are free). The reaction itself takes 0.75, the least it can cost; 1.6 is what the planet's own plants pay; on Earth it is about 4 to 7",
	"root_weathering": "Roots dissolve rock with their acids when the water holds too little of it: at most this much per m² per second. 0: they only take what water has dissolved",
	"seed_keep": "An adult plant's seeds are paid from its spare energy: it keeps this share of its energy store (energy_cap x its mass) and puts what it has above it into seeds, at most its growth gene x grow_rate x its mass per second (like its body's growth), and only as the soil under it gives the elements. Each unit of seed mass costs grow_cost + child_energy. A plant that earns more makes more seeds; seeds never put it in debt. Litter: how many it releases at once. 0.5: it seeds once its store is half full; 0: it spends all it earns, with no buffer for shade or night; 1: it seeds only what its full store can't hold",
	"element_cap": "Elements a body can hold beyond its own (its stock), per unit of mass. Its next life stage's body and its seeds are made from it, so a jump can add at most this x its mass (50: up to 51 x heavier). It goes back to the soil with its body when it dies",
	"energy_cap": "Energy a body can hold, per unit of mass: income above it is lost. A next life stage must fit: grow_cost x the extra mass + the share it keeps (stage_reserve) of the next body's store (50, 0.4 and 0.2: up to 4.8 x heavier; keeping 0.1: 9 x). The designer warns (a newborn keeps the rest of what it was given as its seed reserve, see child_energy)",
	"bite_rate": "Mass bitten per second, x bite gene x size",
	"sugar_energy": "Energy in one unit of sugar. Leaves make sugar, bodies burn it, and bodies are built of it. Lower: building a body costs less energy, but the planet's air changes faster for the same life",
	"transpiration": "Units of water leaves let into the air per unit of sugar they make, in dry air (less in moist air). They need this water in the ground",
	"scent_scale": "How strong a smell reads (food scent input)",
	"light": "Sunlight at noon, 0..1 (photosynthesis, and the brains' daylight input)",
	"day_length": "Seconds of a whole day / night cycle (0 = always noon)",
	"night_light": "Sunlight at midnight, 0..1 (with a day / night cycle)",
	"shape_height": "The best height (m) of a plant 1 m wide: at its best height a plant's shape costs nothing. Higher: the living shapes are taller for their width",
	"shape_slope": "How the best height grows with width: best height = shape_height x width^this. 1: the same proportions at every size. Below 1 (0.8, default): big plants are flatter, seedlings taller for their width",
	"shape_strictness": "A plant off the best height for its width costs its working leaves x this x ln(height / best height)² energy per second (x its best light). Twice too tall costs as much as twice too flat, at every size. Higher: fewer shapes can live. 0.1 (default): trees can live: in full sun a plant 1 m wide lives up to about 10 m high, 3 m wide up to about 24 m. 1.2: only low, wide plants 0: any shape",
	"core_share": "A plant's core: an upright solid cylinder in its centre, from the ground to its top, this many times its crown's width (at least size_step, the smallest width, at most its crown). No seed sprouts and no plant grows into another plant's core or solid top; the rest of the crown is open: light is shared in its layer and shaded below it. Less crowded worlds: plants keep their cores apart. 0: no core. (Exclusion 1: the whole crown is solid instead.) Top + body draws the core as the body",
	"top_thickness": "The top of a plant's crown, this many m thick (at most its height), is solid too: no other plant's top or core grows into it. Below it the crown is open: plants live in its shade. 0: none. Top + body draws it under the top disc",
	"adult_room": "1 (default): a plant sprouts only where its adult body (its last life stage) would fit among its neighbours' adult bodies: their cores and solid tops (core_share, top_thickness) mustn't meet once all are grown. So plants are spaced by their adult width, and most of them can grow up, instead of many seedlings blocking each other. Plants of other heights still grow under or over each other. 0: only the newborn's own small body needs room. Doesn't apply to one whose last stage moves or is dormant",
	"exclusion": "Default 0: crowns overlap; plants with their tops in the same light layer share its light, a lower plant gets the shade of each crown above (crown_darkness), and seeds sprout under crowns. 1: plants take room. A plant's crown (its body: height x width) and its stem under it are two upright cylinders. Crowns may grow into each other, but the part of a crown inside another crown (their heights overlapping) gets no light for the lower crown (the taller one, its top higher, keeps its light there; two as tall both lose it), while its leaves still cost: a small crown under a taller one may starve. Nothing grows into a stem, a stem doesn't grow into a crown, and a seed doesn't sprout inside a crown or stem. Under a crown is free: a small plant can live in its shade. 0: off, crowns overlap and share the light of their layer",
	"crown_darkness": "How dark one crown is, whatever its size or height: the light under n crowns = exp(-this x n) (1.5: one crown lets through 22%, two 5%)",
	"light_spread": "How wide plants' light curve is around its peak (best light): its width = this / specialisation, in light ratios. At specialisation 0.5, in half (or double) its best light a leaf makes 38% of its peak with 0.25, 80% with 0.52. Lower: every plant is tied to its own light, and starves sooner in shade or in too much sun; higher: light matters less",
	"leaf_cost_exp": "Leaf costs (photo_cost, growth_upkeep) x best light^this, while what leaves make is x best light. 1: shade plants in shade work like sun plants in sun (same shapes). Below 1 (0.5 default): shade leaves are cheaper, but less than they make less, so shade plants reach their size limit sooner: they stay small",
	"size_step": "Widths and heights (genes width and max_size) come in steps of this many m, and are at least one step: set at birth and when placed. A mutation of a width or height moves it by whole steps, at least one (big plants: about 6 % of their size). 0.25: 0.25, 0.5, 0.75 ... m. 0: off",
	"side_light": "A plant's sides make energy too: its working area = its top area + this x its side area (π width x height), in the light that reaches its top. 1: every m² of side as a m² of top; 0: its top only. Per kg the side adds the same at every size (about 3 x this); the top adds more to flat, wide plants",
	"light_layer": "Height layers this thick (m). Plants whose tops are in the same layer share the light where their crowns overlap; plants in a lower layer get the shade of every crown above (crown_darkness each). 2: tops 0 to 2 m share, 2 to 4 m share, ... Layers up to 40 m (the tallest plant): thicker layers, fewer of them, a lighter light grid (big worlds, GPU: less memory and time).",
	"leaf_mass_exp": "Thin shade leaves weigh less: a plant crown's mass = height x width x min(best light, 1)^this. Less mass: cheaper to build (grow_cost per unit of mass) and fewer elements from the soil, so a shade plant grows and seeds faster. 0.5: best light 0.22 weighs 0.47, 0.05 weighs 0.22. Best light 1 or more: unchanged. Stems and animals: unchanged. 0: every crown alike; 1: shade plants are scaled copies of sun plants",
	"seed_reach": "How far offspring land: from the parent's centre, at random between 0 and its crown's radius + this / their size (size: square root of its mass): at most this / size beyond its crown's edge, so a wide crown spreads them further and some land beyond it. Light seeds travel, heavy ones fall close (no dispersal gene: seed mass sets it). 5: a 0.02 seed up to 35 m, 0.15 up to 13 m, 3 up to 2.9 m",
	"growth_upkeep": "A plant's growth capacity costs this x its growth gene, per m² of its leaves, per second, always (x its best light: shade leaves are thin and cheap) (growing or not): fast growers need more machinery. In full sun they pay it and grow sooner; in shade they can't, and slow growers survive (the growth / shade-survival trade-off). 0.3: growth 0.5 costs 0.15 per m², about a quarter of what a leaf nets in full sun. 0: off",
	"max_age": "The longest life (s) of what ages: that of a plant or animal with aging speed 0.1. Aging speed 0 is immortal: it never dies of old age (hunger, shade, perturbations and being eaten still kill it). From 0.1 to 1, lifespans go in a straight line from this to min_age",
	"min_age": "The shortest life (s): that of a plant or animal with aging speed 1. With 2000 and 200, each 0.1 of aging speed is 200 s less",
	"aging_max_saving": "The most a fast aging plant saves on its upkeep, at aging speed 1. All its upkeep (leaves, growth capacity, shape, body, defence) is x (1 - this x aging speed). 0.5: aging speed 0 pays 100 %, 0.5 75 %, 1 50 %. 0: aging fast saves nothing. Animals save nothing",
	"germ_window": "A plant sprouts only where the light is near its best light (light_opt of the stage it starts in): between light_opt / this and light_opt x this, for a plant of specialisation 0.5; a specialist sprouts closer to its best light (specialisation 1: 1.5 becomes 1.22), a generalist further (0.25: 2.25). No dice. A newborn checks where it lands, else it dies (its matter back to the soil); a seed (a dormant stage) lies where it lands for its min time, then grows into its next stage if that stage has room and its light there, else it dies. A shade plant (light_opt 0.1) with 1.5: 0.07..0.15, only in deep shade; a sun plant (1.0): 0.67 and up, only in gaps. 1: exactly its best light (almost never)",
	"mutation_scale": "How often genes mutate, not by how much: x every agent's own mutation gene (the chance per gene and child), that of the life stage it makes the seed in (0 = children are exact copies)",
	"linked_mutation": "When a gene mutates: the chance that it changes alike in every life stage (the same shift; for genes that change by a factor, the same percentage). Widths and heights: alike in every stage but the first, whose size (what each offspring costs) only changes by its own mutations. Else it changes in one stage only, picked at random. High: the whole plant adapts together; low: its stages specialise. 0: always one stage; 1: always all. One-stage designs: no effect",
	"stage_mutation": "Chance per child (x mutation_scale) that its genome gains a life stage (a copy of one of its stages, placed after it) or loses one, half and half. At most 5 stages, at least 1. 0: the number of stages never changes",
}

## What the World section edits until Apply (size, cells, seed)
var _shape := {}
var _shape_info: Label

var _all := CheckBox.new()
var _box := VBoxContainer.new()


func _ready() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 6)
	add_child(col)
	col.add_child(_presets_row())
	col.add_child(_saves_row())
	var viz := Button.new()
	viz.text = "Visualise: crown energy map (W x H)"
	viz.tooltip_text = ("An adult plant's net energy for every crown width and height, with sliders for its genes, " +
			"its light and the rules (starting from the shown world's). A test: it changes nothing in the world")
	viz.pressed.connect(_open_energy_map)
	col.add_child(viz)
	_all.text = "Apply to every world (else: the shown one)"
	col.add_child(_all)
	_box.add_theme_constant_override("separation", 4)
	col.add_child(_box)
	_rebuild()


var _energy_map: EvoEnergyMap = null


func _open_energy_map() -> void:
	if runner != null:
		runner.sync()
	if _energy_map == null:
		_energy_map = EvoEnergyMap.new()
		_energy_map.theme = EvoTheme.make()
		_energy_map.preset_saved.connect(func(n: String): _fill_presets(n))   # (the same presets)
		get_tree().root.add_child(_energy_map)
	_energy_map.show_for(world)


var _save_name := LineEdit.new()
var _save_pick := OptionButton.new()
var _save_info := Label.new()


## World saves (EvoWorldSave): the shown world as it is now, every agent and its history;
## loaded back into the shown world (to look at, or to go on from).
func _saves_row() -> Control:
	var box := VBoxContainer.new()
	var t := Label.new()
	t.text = "World saves"
	t.add_theme_font_size_override("font_size", 16)
	box.add_child(t)
	var r1 := HBoxContainer.new()
	box.add_child(r1)
	_save_name.placeholder_text = "name"
	_save_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r1.add_child(_save_name)
	var sv := Button.new()
	sv.text = "Save world"
	sv.tooltip_text = ("Saves the shown world as it is now: every agent, the soil, the time, the strategies and " +
			"the genes that evolve, the history of its graphs and the Analysis, its set-up and engine " +
			"(user://worlds/<name>.save: copy or rename the files as you like). Same name: replaced")
	sv.pressed.connect(func():
		if world == null:
			return
		var nm := _save_name.text.strip_edges()
		if nm == "":
			nm = "%s %s" % [world.name, Time.get_datetime_string_from_system().replace(":", "-")]
		if runner != null:
			runner.sync()
		var path := EvoWorldSave.save(world, nm)
		_save_info.text = ("Saved (t %d s): %s" % [int(world.time), path]) if path != "" else "Could not save."
		_fill_saves(nm))
	r1.add_child(sv)
	var r2 := HBoxContainer.new()
	box.add_child(r2)
	_save_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r2.add_child(_save_pick)
	var ld := Button.new()
	ld.text = "Load world"
	ld.tooltip_text = ("The shown world becomes the saved one (its set-up, agents, time and history): pause to " +
			"look at it, or let it run on. Loading the same save again starts from the same point")
	ld.pressed.connect(func():
		if _save_pick.disabled or _save_pick.selected < 0 or world == null:
			return
		if runner != null:
			runner.sync()
		var nm := _save_pick.get_item_text(_save_pick.selected)
		var e := EvoWorldSave.load_into(world, nm)
		if e == "" and runner != null and runner.gpu_first:
			world.use_gpu(true)                       # (saved on the CPU: it goes on the GPU, if this computer can)
		_save_info.text = ("Loaded %s: t %d s." % [nm, int(world.time)]) + (" " + e if e != "" else "")
		if view != null:
			view.redraw_now()
		_rebuild())
	r2.add_child(ld)
	var del := Button.new()
	del.text = "Delete"
	del.tooltip_text = "Deletes the save picked (its file; can't be undone)"
	del.pressed.connect(func():
		if _save_pick.disabled or _save_pick.selected < 0:
			return
		var nm := _save_pick.get_item_text(_save_pick.selected)
		var dlg := ConfirmationDialog.new()
		dlg.title = "Delete world save"
		dlg.dialog_text = "Delete the world save \"%s\"? Its file is removed; this can't be undone." % nm
		dlg.confirmed.connect(func():
			EvoWorldSave.remove(nm)
			_save_info.text = "Deleted " + nm
			_fill_saves(""))
		add_child(dlg)
		dlg.visibility_changed.connect(func(): if not dlg.visible: dlg.queue_free())
		dlg.popup_centered())
	r2.add_child(del)
	_save_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_save_info.add_theme_font_size_override("font_size", 11)
	_save_info.add_theme_color_override("font_color", EvoTheme.DIM)
	box.add_child(_save_info)
	_fill_saves("")
	return box


func _fill_saves(select: String) -> void:
	_save_pick.clear()
	var ns := EvoWorldSave.names()
	for n in ns:
		_save_pick.add_item(n)
	if ns.is_empty():
		_save_pick.add_item("(no world saved)")
		_save_pick.disabled = true
		return
	_save_pick.disabled = false
	var k := ns.find(select)
	_save_pick.select(maxi(k, 0))


var _preset_name := LineEdit.new()
var _preset_pick := OptionButton.new()
var _preset_info := Label.new()


## Presets: save the settings now under a name, load one back (world set-up to the shown
## world, or every world; sowing to the Strategies panel; step length).
func _presets_row() -> Control:
	var box := VBoxContainer.new()
	var t := Label.new()
	t.text = "Presets"
	t.add_theme_font_size_override("font_size", 16)
	box.add_child(t)
	var r1 := HBoxContainer.new()
	box.add_child(r1)
	_preset_name.placeholder_text = "name"
	_preset_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r1.add_child(_preset_name)
	var save := Button.new()
	save.text = "Save"
	save.tooltip_text = ("Saves the shown world's set-up (size, cells, rules, timing, limits, " +
			"perturbations), the Strategies panel's sowing, the step length, the engine (CPU / GPU), " +
			"the frame budget and the rendering under this name")
	save.pressed.connect(func():
		if world == null:
			return
		var nm := _preset_name.text.strip_edges()
		if nm == "":
			nm = "preset %s" % Time.get_datetime_string_from_system().replace(":", "-")
		if runner != null:
			runner.sync()
		var data := EvoPresets.capture(world, strategies, runner.dt if runner != null else 1.0 / 30.0)
		data.merge(_capture_extra(), true)
		var path := EvoPresets.save(nm, data)
		_preset_info.text = "Saved: " + path if path != "" else "Could not save."
		_fill_presets(nm))
	r1.add_child(save)
	var r2 := HBoxContainer.new()
	box.add_child(r2)
	_preset_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r2.add_child(_preset_pick)
	var load_b := Button.new()
	load_b.text = "Load"
	load_b.tooltip_text = ("Applies it: the set-up to the shown world (or every world, ticked below; " +
			"a new size reshapes them), the sowing to the Strategies panel, the step length")
	load_b.pressed.connect(_load_preset)
	r2.add_child(load_b)
	var del := Button.new()
	del.text = "Delete"
	del.pressed.connect(func():
		if _preset_pick.selected < 0:
			return
		EvoPresets.remove(_preset_pick.get_item_text(_preset_pick.selected))
		_fill_presets(""))
	r2.add_child(del)
	_preset_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preset_info.add_theme_font_size_override("font_size", 11)
	_preset_info.add_theme_color_override("font_color", EvoTheme.DIM)
	box.add_child(_preset_info)
	_fill_presets("")
	return box


func _fill_presets(select: String) -> void:
	_preset_pick.clear()
	var ns := EvoPresets.names()
	for n in ns:
		_preset_pick.add_item(n)
	if ns.is_empty():
		_preset_pick.add_item("(no preset saved)")
		_preset_pick.disabled = true
		return
	_preset_pick.disabled = false
	var k := ns.find(select)
	_preset_pick.select(maxi(k, 0))


func _load_preset() -> void:
	if _preset_pick.disabled or _preset_pick.selected < 0:
		return
	var nm := _preset_pick.get_item_text(_preset_pick.selected)
	var d := EvoPresets.load_preset(nm)
	if d.is_empty():
		_preset_info.text = "Could not read " + nm
		return
	if d.has("world"):
		_each(func(w: EvoWorld): w.apply_config(d.world))
	if d.has("sowing") and strategies != null:
		strategies.set_sow_settings(d.sowing)
	if d.has("dt") and runner != null:
		runner.dt = float(d.dt)
	var gpu_err := _apply_extra(d)
	_preset_info.text = "Loaded %s (%s). Sowing set in the Strategies panel: sow to use it.%s" % [nm,
			"every world" if _all.button_pressed else "the shown world", gpu_err]
	_rebuild()


## The engine, the run and the rendering, for a preset (the world's own set-up: EvoPresets).
func _capture_extra() -> Dictionary:
	var d := {"engine": {"gpu": world.engine != null}}
	if runner != null:
		d["run"] = {"budget_ms": runner.budget_ms}
	if view != null:
		d["rendering"] = {"billboard_y": view.billboard_y, "round_shape": view.round_shape,
				"shape": _shape_of(), "top_scale": view.top_scale, "body_scale": view.body_scale,
				"lit": view.lit, "size_scale": view.size_scale, "outline": view.outline,
				"show_still": view.show_still, "show_movers": view.show_movers, "still_every": view.still_every, "slope": Land.slope,
				"scale_3d": get_viewport().scaling_3d_scale, "max_fps": Engine.max_fps,
				"vsync": DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED}
	return d


## Applies _capture_extra() data (keys missing: left as they are). Returns a note if the GPU failed.
func _apply_extra(d: Dictionary) -> String:
	var note := ""
	if d.has("engine") and d.engine.has("gpu"):
		var fails := []
		_each(func(w: EvoWorld):
			var e := w.use_gpu(bool(d.engine.gpu))
			if e != "":
				fails.append(e))
		if not fails.is_empty():
			note = " GPU not available: " + String(fails[0])
	if d.has("run") and runner != null and d.run.has("budget_ms"):
		runner.budget_ms = clampf(float(d.run.budget_ms), 1.0, 1000.0)
	if d.has("rendering") and view != null:
		var r: Dictionary = d.rendering
		for k in ["billboard_y", "round_shape", "lit", "show_still", "show_movers"]:
			if r.has(k):
				view.set(k, bool(r[k]))
		for k in ["top_scale", "body_scale", "size_scale", "outline", "still_every"]:
			if r.has(k):
				view.set(k, float(r[k]))
		if r.has("slope"):
			Land.slope = clampf(float(r.slope), 0.0, 1.0)
		if r.has("shape"):
			_set_shape(int(r.shape))
		elif r.has("plant_shape"):
			view.blob = false
			view.plant_shape = 1 if int(r.plant_shape) == 2 else 0   # (older: 1 stem + crown, 2 panels)
		if r.has("scale_3d"):
			get_viewport().scaling_3d_scale = clampf(float(r.scale_3d), 0.25, 1.0)
		if r.has("max_fps"):
			Engine.max_fps = int(r.max_fps)
		if r.has("vsync"):
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(r.vsync) else DisplayServer.VSYNC_DISABLED)
	return note


func _rebuild() -> void:
	for c in _box.get_children():
		c.queue_free()
	if world == null:
		return
	if runner != null:
		runner.sync()

	_engine_section()
	_world_section()
	_light_soil_section()

	# The rules, by theme (light, sun and soil: in "Light and planet" above)
	var shown := LIGHT_SOIL_RULES.duplicate()
	shown.append_array(["defence_cost", "root_weathering"])   # (no defence, no rock in bodies for now)
	shown.append_array(EvoPlanetRulesGpu.FLOWS.values())      # (in the Cycles panel)
	if not EvoGenome.Body.CARBON:                  # (nothing rots: bodies are only water)
		shown.append_array(["rot_speed", "humus", "dead_roots"])
	for grp in RULE_GROUPS:
		_section(grp[0], grp[1])
		for key in grp[2]:
			if world.rules.has(key) and not key in shown:
				var s := _float_row(String(key).capitalize(), float(world.rules[key]), RULE_INFO.get(key, ""), _set_rule.bind(key))
				if key in ["nitrogen_fixing", "fixing_cost"] and not EvoGenome.Body.uses(2):     # (asleep)
					s.editable = false
					s.tooltip_text = EvoPlanetChemistry.LATER
					s.get_parent().modulate = Color(1, 1, 1, 0.35)
				shown.append(key)
	var rest := []
	for key in world.rules:
		if not key in shown:
			rest.append(key)
	if not rest.is_empty():                       # (a rule no theme lists yet)
		_section("Other rules", "")
		for key in rest:
			_float_row(String(key).capitalize(), float(world.rules[key]), RULE_INFO.get(key, ""), _set_rule.bind(key))

	_section("Timing", "How often each part handles each agent, in steps (1 = every step). " +
			"Each agent gets its own step, so the work is spread evenly; higher = cheaper, " +
			"coarser. 30 steps = 1 simulated second.")
	for sy in world.systems:
		if sy.every_label != "":
			_int_row(sy.every_label, sy.every, 1, 120, "Steps between two updates of the same agent",
					_set_system.bind(sy.name))
	_int_row("Plant grid rebuild", world.plant_grid_every, 1, 120,
			"Plants don't move: where they are is re-sorted every N steps (new plants are seen that late)",
			func(v: float): _each(func(w: EvoWorld): w.plant_grid_every = int(v)))
	_int_row("Scent spread", world.scent.every, 1, 120,
			"Scent fades and spreads every N steps; bodies lay theirs over those N steps",
			func(v: float): _each(func(w: EvoWorld): w.scent.every = int(v)))
	_int_row("Light (canopy) update", world.light.every, 1, 120,
			"Who shades whom is worked out again every N steps (plants grow slowly). On the CPU each canopy is built over those N steps (a part each step: no stall), on the GPU at once",
			func(v: float): _each(func(w: EvoWorld): w.light.every = int(v)))
	_float_row("Scent kept per spread", world.scent.fade,
			"Part of the scent left after each spread (0..1): higher = smells last longer",
			func(v: float): _each(func(w: EvoWorld): w.scent.fade = clampf(v, 0.0, 1.0)))
	_float_row("Scent to each neighbour", world.scent.spread,
			"Part given to each of the 4 neighbour cells per spread (0..0.25): higher = smells reach further",
			func(v: float): _each(func(w: EvoWorld): w.scent.spread = clampf(v, 0.0, 0.25)))
	_int_row("Graph sample", world.stats.every, 1, 600, "Steps between two points of the graphs",
			func(v: float): _each(func(w: EvoWorld): w.stats.every = int(v)))

	_section("Limits and run", "")
	_int_row("Max agents (0 = no limit)", world.max_agents, 0, 10000000,
			"New births beyond it fail (their matter goes back to the soil)",
			func(v: float): _each(func(w: EvoWorld): w.max_agents = int(v)))
	if runner != null:
		_float_row("Frame budget (ms)", runner.budget_ms,
				"The most time all the worlds may take per frame; they take less by themselves when the screen falls under 60 FPS. Lower = smoother screen, slower worlds " +
				"when they are heavy. (16 ms = one frame at 60 FPS; the drawing needs some too)",
				func(v: float): runner.budget_ms = clampf(v, 1.0, 1000.0))
		_dt_spin = _float_row("Step length, dt (s)", runner.dt,
				"Simulated seconds per step, for every world (also next to Speed, top bar). " +
				"Bigger = fewer steps for the same time: faster, but coarser (movers most)",
				func(v: float):
					runner.sync()
					runner.dt = maxf(v, 0.001))
		if not runner.timing_changed.is_connected(_on_timing):
			runner.timing_changed.connect(_on_timing)
	_rendering_section()


var _dt_spin: SpinBox = null


func _on_timing() -> void:
	if is_instance_valid(_dt_spin) and not is_equal_approx(_dt_spin.value, runner.dt):
		_dt_spin.set_value_no_signal(runner.dt)


# --- rendering ----------------------------------------------------------------------------

const SHAPES := ["Blob (low poly)", "Sphere", "Square", "Top + body (plants)", "Realistic", "Pixel 3D"]


## How agents are drawn (EvoView), as one of SHAPES.
func _shape_of() -> int:
	if view.style != 0:
		return 3 + view.style
	return 3 if view.plant_shape == 1 else (0 if view.blob else (1 if view.round_shape else 2))


func _set_shape(k: int) -> void:
	view.blob = k == 0 or k > 3                  # (a style: picked with the mouse as blobs are)
	view.style = maxi(k - 3, 0)
	view.round_shape = k != 2
	view.plant_shape = 1 if k == 3 else 0


func _rendering_section() -> void:
	if view == null:
		return
	_section("Rendering", "How the agents are drawn (for every world: the screen only, the " +
			"simulation doesn't change).")
	_pick_row("Billboard", ["Faces the camera", "Upright (turns around Y only)"],
			1 if view.billboard_y else 0,
			"Upright: they stand on the ground and only turn around the vertical axis (they " +
			"look thin from straight above). Blobs are solid: they don't turn",
			func(k: int): view.billboard_y = k == 1)
	_pick_row("Shape", SHAPES, _shape_of(),
			"Blob (default): a small solid shape, 15 flat triangles, as wide and as high as the body. Sphere: a disc shaded like a ball. Square: a flat square (a little cheaper). Each is as " +
			"wide and as high as the body. Top + body: each plant drawn twice, its body (an upright " +
			"square from the ground, as wide and tall as the plant, turning to face the camera) and " +
			"its top (a flat disc lying on it, as wide as its crown); animals stay spheres. Realistic and Pixel 3D (from the test rendering scene): trees with trunks and leaves, bushes and herbs, with their own " +
			"ground, water, light and sky; close plants are full shapes, far ones a picture of them. Slower than Blob",
			_set_shape)
	_float_row("Ground slopes (0..1)", Land.slope, "How the ground's blocks are drawn: 0 as steps, 1 as smooth slopes. Only a look: the blocks, and what happens in them, stay the same",
			func(v: float): Land.slope = clampf(v, 0.0, 1.0))
	_float_row("Top size x", view.top_scale, "Top + body: the top disc drawn this many times " +
			"its real width (smaller shows the plants under it)",
			func(v: float): view.top_scale = clampf(v, 0.05, 5.0))
	_float_row("Body size x", view.body_scale, "Top + body: the body square, its core (rule " +
			"core_share; with core_share 0 its crown's width), drawn this many times its real width " +
			"(1: its real core; its height stays the plant's height; the top sits on it). The solid " +
			"top of its crown (rule top_thickness) is drawn under the top disc",
			func(v: float): view.body_scale = clampf(v, 0.05, 5.0))
	_pick_row("Light", ["Lit by the sun (day / night)", "Flat colours"], 0 if view.lit else 1,
			"Flat: the colours of their elements as they are, whatever the light",
			func(k: int): view.lit = k == 0)
	_float_row("Drawn size x", view.size_scale, "Draws every agent bigger or smaller (their " +
			"bodies don't change): smaller shows the gaps between plants",
			func(v: float): view.size_scale = clampf(v, 0.05, 20.0))
	_float_row("Border (pixels)", view.outline, "A dark border around each agent, this many " +
			"pixels wide: tells apart those close to or in front of each other (0: none)",
			func(v: float): view.outline = clampf(v, 0.0, 8.0))
	_check_row("Show plants and corpses", view.show_still, "",
			func(on: bool): view.show_still = on)
	_check_row("Show animals (movers)", view.show_movers, "",
			func(on: bool): view.show_movers = on)
	_float_row("Plants redraw (s)", view.still_every,
			"How often plants and corpses are redrawn (they don't move), a quarter of them at a time",
			func(v: float): view.still_every = maxf(v, 0.0))
	var vp := get_viewport()
	_float_row("3D resolution (0.25..1)", vp.scaling_3d_scale,
			"Draws the world at a lower resolution, then scales it up: faster on a weak GPU " +
			"(the menus stay sharp)",
			func(v: float): get_viewport().scaling_3d_scale = clampf(v, 0.25, 1.0))
	_int_row("Max FPS (0 = no limit)", Engine.max_fps, 0, 1000,
			"Caps the frames per second: the worlds get more of the computer",
			func(v: float): Engine.max_fps = int(v))
	_check_row("VSync", DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED,
			"Waits for the screen's refresh (no tearing; caps the FPS at the screen's rate)",
			func(on: bool): DisplayServer.window_set_vsync_mode(
					DisplayServer.VSYNC_ENABLED if on else DisplayServer.VSYNC_DISABLED))


func _pick_row(label: String, items: Array, selected: int, tip: String, on_pick: Callable) -> void:
	var row := _row(label, tip)
	var pick := OptionButton.new()
	for it in items:
		pick.add_item(it)
	pick.select(selected)
	pick.tooltip_text = tip
	pick.item_selected.connect(on_pick)
	row.add_child(pick)


func _check_row(label: String, on: bool, tip: String, on_toggle: Callable) -> void:
	var row := _row(label, tip)
	var c := CheckBox.new()
	c.button_pressed = on
	c.tooltip_text = tip
	c.toggled.connect(on_toggle)
	row.add_child(c)


# --- light and nutrients ------------------------------------------------------------------

const LIGHT_SOIL_RULES := ["light", "day_length", "night_light"]
## The rules by theme: [title, info, keys]. Compare worlds with different rules: untick
## 'every world' and change one.
const RULE_GROUPS := [
	["Leaves and light", "The rules (by theme): the physics of the world. Compare worlds with different rules: untick 'every world' and change one. Here: what leaves make and cost, and how crowns shade.",
			["photo_rate", "photo_cost", "light_spread", "leaf_cost_exp", "side_light", "crown_darkness", "light_layer"]],
	["Plant shape and its costs", "What a plant pays for its leaves (its area: height x width) and its height, and the room it takes.",
			["leaf_mass_exp", "growth_upkeep", "max_age", "min_age", "aging_max_saving", "size_step", "shape_height", "shape_slope", "shape_strictness", "core_share", "top_thickness", "adult_room", "exclusion"]],
	["Body upkeep", "What a body costs to keep, every second.",
			["upkeep_base", "sugar_energy"]],
	["The planet", "How fast it turns, and how its life feeds on it.",
			["planet_rate", "wind_speed", "wind_to", "shade_cools", "dry_cools", "air_rises", "high_cools", "deep_cools", "rot_speed", "humus", "dead_roots", "nitrogen_fixing", "fixing_cost", "transpiration"]],
	["Growth", "Building a body from the ground and the air, and dead bodies going back.",
			["grow_rate", "grow_cost", "uptake_rate", "decay_rate", "decay_time"]],
	["Energy and offspring", "What a body holds, what each offspring gets, where it lands and sprouts, how it varies.",
			["energy_cap", "element_cap", "seed_keep", "child_energy", "seed_reach", "germ_window", "mutation_scale", "linked_mutation", "stage_mutation"]],
	["Animals", "Moving, flying, eating, smelling.",
			["move_cost", "flight_cost", "max_speed", "fly_height", "bite_rate", "scent_scale"]],
]
var _soil_info: Label


## The sun, and what the planet gives now.
func _light_soil_section() -> void:
	_section("Light and planet", "Sunlight changes at once. Everything else comes from the planet: carbon from its air, water from its ground.")
	_float_row("Sunlight at noon", float(world.rules.light),
			"0..1 is normal (1 = full sun); above 1 = brighter than full sun",
			func(v: float): _set_rule(v, "light"))
	_float_row("Day length (s, 0 = always noon)", float(world.rules.day_length),
			RULE_INFO["day_length"], func(v: float): _set_rule(v, "day_length"))
	_float_row("Night light", float(world.rules.night_light), RULE_INFO["night_light"],
			func(v: float): _set_rule(v, "night_light"))
	_soil_info = Label.new()                       # (rebuilt with the section)
	_soil_info.add_theme_font_size_override("font_size", 12)
	_box.add_child(_soil_info)
	_update_soil_info()


var _soil_timer := 0.0


func _process(delta: float) -> void:
	_soil_timer -= delta
	if _soil_timer > 0.0 or not is_visible_in_tree():
		return
	_soil_timer = 1.0
	if runner != null:
		runner.sync()
	_update_soil_info()


func _update_soil_info() -> void:
	if _soil_info == null or world == null:
		return
	var v := runner.planet(world) if runner != null else null
	if world.link == null or not world.link.ready(world):
		_soil_info.text = "Its planet is being made…"
		return
	var parts := PackedStringArray()
	for e in [1, 2]:                              # (water, nitrogen: what roots bring)
		if EvoGenome.Body.uses(e):
			parts.append("%s %d %%" % [EvoRegistry.ELEMENT_NAMES[e], roundi(100.0 * (1.0 - clampf(world.link.short[e], 0.0, 1.0)))])
	_soil_info.text = ("Air: %.1f °C, carbon gas %.2f M, oxygen %.2f M\nThe roots find, of what they ask:  " % [
			v.stuff.warm(v.gpu.air[13]) - 273.15, v.gpu.air[13] / 1e6, v.gpu.air[12] / 1e6]) + "   ".join(parts)


# --- world: size, grids, seed --------------------------------------------------------------

func _engine_section() -> void:
	_section("Engine", "What runs the world's steps. GDScript: the systems, on the CPU " +
			"(one thread per world). GPU: the same rules as compute shaders, every agent at " +
			"once. Switching moves the whole state over: the run goes on. Compare them in the " +
			"Performance panel (F3).")
	var row := _row("Engine", "GDScript (CPU) or GPU (compute shaders)")
	var pick := OptionButton.new()
	pick.add_item("GDScript (CPU)")
	pick.add_item("GPU (compute)")
	pick.select(1 if world.engine != null else 0)
	row.add_child(pick)
	var err := Label.new()
	err.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	err.custom_minimum_size.x = 400
	err.modulate = Color(1, 0.55, 0.45)
	err.add_theme_font_size_override("font_size", 11)
	err.visible = false
	_box.add_child(err)
	pick.item_selected.connect(func(k: int):
		var fails := []                                # (an Array: the lambda appends to it)
		_each(func(w: EvoWorld):
			var e := w.use_gpu(k == 1)
			if e != "":
				fails.append("%s: %s" % [w.name, e]))
		err.text = "GPU not available - " + "; ".join(PackedStringArray(fails)) if fails.size() > 0 else ""
		err.visible = fails.size() > 0
		if fails.size() > 0:
			pick.select(1 if world.engine != null else 0))


func _world_section() -> void:
	_section("World", "Grid cells (m): bigger = cheaper, coarser. Changes apply with the button. A world is as large as its planet.")
	_shape = {"scent": world.scent.cell, "movers": world.grid_movers.cell,
			"still": world.grid_still.cell, "light": world.light.cell, "seed": world.world_seed}
	_shape_info = Label.new()                      # (the section is rebuilt: a new one each time)
	_shape_row("Scent cell", "scent", 1, 200, "Scent grid: smells spread from cell to cell")
	_shape_row("Light cell", "light", 0.5, 100,
			"Canopy grid: plants in the same cell shade each other (taller ones first)")
	_shape_row("Movers grid cell", "movers", 1, 200,
			"Contact grid for animals (senses look at nearby cells): about the sense range is good")
	_shape_row("Plants grid cell", "still", 1, 200,
			"Contact grid for plants and corpses (many: smaller cells = fewer looked at)")
	_shape_info.add_theme_font_size_override("font_size", 11)
	_shape_info.modulate = Color(1, 1, 1, 0.6)
	_box.add_child(_shape_info)
	_update_shape_info()
	var row := HBoxContainer.new()
	_box.add_child(row)
	var apply := Button.new()
	apply.text = "Apply grids"
	apply.tooltip_text = "Reshape the world (or every world) to the values above, while it runs"
	apply.pressed.connect(_apply_shape)
	row.add_child(apply)
	row.add_child(VSeparator.new())
	var seed_l := Label.new()
	seed_l.text = "Seed"
	row.add_child(seed_l)
	var seed := SpinBox.new()
	seed.min_value = 0
	seed.max_value = 999999999
	seed.value = world.world_seed
	seed.tooltip_text = "Used by Restart: the same seed gives the same run"
	seed.value_changed.connect(func(v: float): _shape["seed"] = int(v))
	row.add_child(seed)
	var restart := Button.new()
	restart.text = "Restart (empty)"
	restart.tooltip_text = "Start again from nothing: no agents, a fresh planet, time 0 (keeps grids, rules)"
	restart.pressed.connect(_restart)
	row.add_child(restart)


func _shape_row(label: String, key: String, lo: float, hi: float, tip: String) -> void:
	var row := _row(label, tip)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 0.5
	s.value = _shape[key]
	s.custom_minimum_size.x = 110
	s.tooltip_text = tip
	s.value_changed.connect(func(v: float):
		_shape[key] = v
		_update_shape_info())
	row.add_child(s)


func _update_shape_info() -> void:
	var w := world.size.x
	var d := world.size.y
	var cells := func(c: float) -> String: return "%d x %d" % [ceili(w / c), ceili(d / c)]
	_shape_info.text = "%d x %d m.  After apply: scent %s cells, light %s, movers %s, plants %s" % [
			w, d, cells.call(_shape["scent"]),
			cells.call(_shape["light"]), cells.call(_shape["movers"]), cells.call(_shape["still"])]


func _apply_shape() -> void:
	var cut := [0]                                 # (an array: the lambda adds to it)
	_each(func(w: EvoWorld):
		cut[0] += w.reshape(w.size,
				_shape["scent"], _shape["movers"], _shape["still"], _shape["light"]))
	if cut[0] > 0:
		print("Reshape: %d agents were on ground cut off" % cut[0])
	_rebuild()


func _restart() -> void:
	_each(func(w: EvoWorld):
		if not _all.button_pressed:
			w.world_seed = int(_shape["seed"])
		w.reset())
	_rebuild()


# --- applying ----------------------------------------------------------------------------

## Calls f(world) on the shown world, or on every world: after the worlds finished their step.
func _each(f: Callable) -> void:
	if runner != null:
		runner.sync()
	if _all.button_pressed and runner != null:
		for w in runner.worlds:
			f.call(w)
	elif world != null:
		f.call(world)


func _set_system(v: float, sys_name: String) -> void:
	_each(func(w: EvoWorld):
		for sy in w.systems:
			if sy.name == sys_name:
				sy.every = maxi(int(v), 1))


func _set_rule(v: float, key: String) -> void:
	_each(func(w: EvoWorld): w.rules[key] = v)


# --- rows --------------------------------------------------------------------------------

func _section(title: String, info: String) -> void:
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", 16)
	_box.add_child(l)
	if info != "":
		var i := Label.new()
		i.text = info
		i.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		i.custom_minimum_size.x = 400
		i.modulate = Color(1, 1, 1, 0.6)
		i.add_theme_font_size_override("font_size", 11)
		_box.add_child(i)
	_box.add_child(HSeparator.new())


func _row(label: String, tip: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS        # (for the tooltip)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.clip_text = true
	row.add_child(l)
	_box.add_child(row)
	return row


func _int_row(label: String, value: int, lo: int, hi: int, tip: String, on_change: Callable) -> void:
	var row := _row(label, tip)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 1
	s.value = value
	s.custom_minimum_size.x = 110
	s.tooltip_text = tip
	s.value_changed.connect(on_change)
	row.add_child(s)


func _float_row(label: String, value: float, tip: String, on_change: Callable) -> SpinBox:
	var row := _row(label, tip)
	var s := SpinBox.new()
	s.min_value = 0.0
	s.max_value = 1000.0
	s.step = 0.001
	s.allow_greater = true
	s.value = value
	s.custom_minimum_size.x = 110
	s.tooltip_text = tip
	s.value_changed.connect(on_change)
	row.add_child(s)
	return s

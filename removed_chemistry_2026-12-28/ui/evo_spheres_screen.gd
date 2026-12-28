extends Control
## The four spheres with simple test plants, or with three kinds of life that live from the
## planet's own reactions (EvoSpheres; scene evo_spheres.tscn, run it with F6): where
## the matter is, how it moves, and whether it stays balanced over hundreds of years.
## Nothing here touches the simulation.

const Chem := preload("res://evo/core/evo_chemistry.gd")
const Terrain := preload("res://evo/core/evo_terrain.gd")
const Spheres := preload("res://evo/core/evo_spheres.gd")
const Elements := preload("res://evo/core/evo_elements.gd")
const System := preload("res://evo/core/evo_planet.gd")
const Scale := preload("res://evo/ui/evo_terrain_screen.gd").Legend
const COLORS := [Color("d5dde3"), Color("43c6c0"), Color("4c86f0"), Color("d08a3e"), Color("b083d6"), Color("7cc653"), Color("e0659a")]   # per store
const ELEMENT_COLORS := [Color("4c9bf5"), Color("e8703c"), Color("2bb585"), Color("dba21f"), Color("e0659a"), Color("a398f0")]
const MORE_COLORS := [Color("9aa53a"), Color("5fc4dc"), Color("b5533c"), Color("d9b3e6")]   # (compounds: often more than 6)
const COLOR_NAMES := ["blue", "orange", "teal", "yellow", "pink", "violet", "olive", "light blue", "brown", "lilac"]
const LIFE_COLORS := [Color("7cc653"), Color("e8703c"), Color("a398f0")]   # light users, breathers, rock eaters
const LIFE_KINDS := ["Test plants (counts elements)", "Metabolism (counts compounds)"]
const CHARTS := ["Where the matter is", "Life", "The air"]
const SPACE_COLOR := Color("5d8a4a")           # (plants there have all they need)
const MATTER := [30, 100, 200, 300, 1000, 3000]  # per m², to choose from
## [label, years per second (0: as fast as it can), x the time between updates]
const SPEEDS := [["Pause", -1.0, 1.0], ["1 year in 10 s", 0.1, 1.0], ["1 year per second", 1.0, 12.0], ["Fastest", 0.0, 12.0]]
const MAPS := ["Soil", "Dissolved in the ground's water", "Rock", "Water in the ground", "Plants", "What stops the plants", "Most common in the soil", "Most common in the rock", "Breathers", "Rock eaters"]
const BUDGET := 12000                          # µs of simulation per frame

var world: RefCounted
var element := -1                              # shown: all (-1) or one

var _planet: RefCounted = System.chosen        # from the planet screen (null: any chemistry)
var _planet_btn := Button.new()
var _preset := OptionButton.new()
var _kind := OptionButton.new()
var _land_seed := SpinBox.new()
var _build_btn := Button.new()
var _status := Label.new()
var _speed := OptionButton.new()
var _pick := OptionButton.new()
var _diagram := Diagram.new()
var _chart := Chart.new()
var _verdict := Label.new()
var _table := GridContainer.new()
var _map_pick := OptionButton.new()
var _map := TextureRect.new()
var _legend := Scale.new()
var _facts := Label.new()
var _here := Label.new()
var _spot := -1                                # the map's cell clicked
var _matter := OptionButton.new()
var _recipe := OptionButton.new()
var _sow_btn := Button.new()
var _plant_facts := Label.new()
var _life_kind := OptionButton.new()
var _recipe_row := HBoxContainer.new()
var _sown_row := HBoxContainer.new()
var _sown: Array[CheckBox] = []                # which kinds of life to sow
var _life_table := GridContainer.new()
var _air_card: VBoxContainer
var _air_table := GridContainer.new()
var _chart_pick := OptionButton.new()
var _task := -1
var _made: RefCounted = null
var _owed := 0.0                               # s of simulation still to do
var _timer := 0.0


func _ready() -> void:
	theme = EvoTheme.make()
	get_window().content_scale_factor = 0.75      # (three columns: more room)
	var back := ColorRect.new()
	back.color = Color(0.07, 0.085, 0.1)
	back.set_anchors_preset(PRESET_FULL_RECT)
	add_child(back)
	var page := VBoxContainer.new()
	page.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 10)
	page.add_theme_constant_override("separation", 8)
	add_child(page)
	page.add_child(_header())
	var body := HBoxContainer.new()
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	page.add_child(body)
	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = SIZE_EXPAND_FILL
	mid.add_theme_constant_override("separation", 8)
	body.add_child(mid)
	for c in [_diagram, _chart]:
		var p := PanelContainer.new()
		p.size_flags_vertical = SIZE_EXPAND_FILL
		p.size_flags_stretch_ratio = 1.5 if c == _diagram else 1.0
		c.screen = self
		p.add_child(c)
		mid.add_child(p)
	_chart_pick.set_anchors_and_offsets_preset(PRESET_TOP_LEFT)
	for t in CHARTS:
		_chart_pick.add_item(t)
	_chart_pick.item_selected.connect(func(_k): _chart.queue_redraw())
	_chart.add_child(_chart_pick)
	body.add_child(_right())
	_build()


func _exit_tree() -> void:
	get_window().content_scale_factor = 1.0
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)


func _process(d: float) -> void:
	if _task >= 0:
		if WorkerThreadPool.is_task_completed(_task):
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
			_build_btn.disabled = false
			if _made == null:
				_status.text = "No planet: %s can't be read, or isn't fit for life" % Elements.current
			else:
				world = _made
				_owed = 0.0
				_set_speed()
				_list_elements()
				_list_maps()
				_refresh()
		return
	if world == null:
		return
	var rate: float = SPEEDS[_speed.selected][1]
	if rate >= 0.0:
		_owed = minf(_owed + rate * d * Spheres.YEAR, Spheres.YEAR)
		var t0 := Time.get_ticks_usec()
		while (rate == 0.0 or _owed > 0.0) and Time.get_ticks_usec() - t0 < BUDGET:
			var was: float = world.time
			world.step()
			_owed -= world.time - was
	_timer -= d
	if _timer <= 0.0 and rate >= 0.0:
		_timer = 0.2
		_refresh()


## A new planet, worked out on a thread.
func _build() -> void:
	if _task >= 0:
		return
	_build_btn.disabled = true
	_status.text = "Making the planet…"
	_made = null
	var from := Elements.current
	var params: Dictionary = Terrain.PRESETS[_kind.get_item_text(_kind.selected)].duplicate()
	params.seed = int(_land_seed.value)
	var planet := _planet
	if planet != null:
		if params.has("plates"):
			params.plates = planet.plates()
		params.merge(planet.land(), true)
	var much: float = MATTER[_matter.selected]
	var recipe := _recipe.selected
	var metabolic := _life_kind.selected == 1
	_task = WorkerThreadPool.add_task(func():
		var c = planet.chem if planet != null else Elements.chemistry(from)
		if c == null or (planet == null and not c.livable()):
			return
		var l = Terrain.new()
		l.generate(Spheres.land_params(params, c), c)
		var w = Spheres.new()
		w.matter = much
		if planet != null:
			w.summer = planet.season
			w.volcano_every = planet.volcano_years() * Spheres.YEAR
		w.recipe = recipe
		w.metabolic = metabolic
		if metabolic and planet != null:
			w.light = planet.flux
		w.setup(c, l)
		_made = w)


# --- Layout ---------------------------------------------------------------------------------

func _header() -> Control:
	var bar := PanelContainer.new()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	bar.add_child(row)
	row.add_child(_title("The four spheres", 18))
	row.add_child(VSeparator.new())
	row.add_child(_text("Elements"))
	row.add_child(_preset)
	Elements.picker(_preset, func():              # (other elements: no longer that planet)
		_planet = null
		System.chosen = null
		_planet_btn.visible = false)
	_planet_btn.visible = _planet != null
	if _planet != null:
		_planet_btn.text = "←  Planet %d" % _planet.number
		_planet_btn.tooltip_text = "Planet %d of system %d. Click: back to the planets" % [_planet.number, _planet.system]
		_planet_btn.pressed.connect(func(): get_tree().change_scene_to_file("res://evo/scenes/evo_planets.tscn"))
	row.add_child(_planet_btn)
	row.add_child(_text("Land"))
	for k in Terrain.PRESETS:
		_kind.add_item(k)
	if _planet != null:
		_kind.select(Terrain.PRESETS.keys().find("Plates"))
	row.add_child(_kind)
	_land_seed.max_value = 999999
	_land_seed.value = 1
	_land_seed.tooltip_text = "The land's seed"
	row.add_child(_land_seed)
	_build_btn.text = "New planet"
	_build_btn.tooltip_text = "Starts again: all the matter in the rock, all the water in the sea"
	_build_btn.pressed.connect(_build)
	row.add_child(_build_btn)
	row.add_child(VSeparator.new())
	row.add_child(_text("Speed"))
	for s in SPEEDS:
		_speed.add_item(s[0])
	_speed.select(3)
	_speed.item_selected.connect(func(_k): _set_speed())
	row.add_child(_speed)
	var v := Button.new()
	v.text = "Volcano now"
	v.pressed.connect(func():
		if world != null and _task < 0:
			world.erupt()
			_refresh())
	row.add_child(v)
	row.add_child(VSeparator.new())
	row.add_child(_text("Show"))
	_pick.item_selected.connect(func(k):
		element = k - 1
		_refresh())
	row.add_child(_pick)
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_status)
	return bar


func _set_speed() -> void:
	_owed = 0.0
	if world != null:
		world.coarse = SPEEDS[_speed.selected][2]


func _list_elements() -> void:
	_pick.clear()
	_pick.add_item("All compounds" if world.metabolic else "All elements")
	for e in world.N:
		var g: float = world.gas[e]
		_pick.add_item("%s (%s)" % [world.names[e], "mostly gas" if g > 0.5 else
				("partly gas" if g > 0.05 else "never a gas")])
	_pick.select(clampi(element + 1, 0, world.N))


func _right() -> Control:
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.x = 390
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var box := VBoxContainer.new()
	box.size_flags_horizontal = SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	var c := _card(box, "Life")
	for t in LIFE_KINDS:
		_life_kind.add_item(t)
	_life_kind.tooltip_text = "Metabolism: air, sea, soil and rock hold compounds, and life lives from reactions between them.\nChanging it makes the planet again"
	_life_kind.item_selected.connect(func(_k):
		element = -1
		_build())
	c.add_child(_life_kind)
	for t in Spheres.LIVES:
		var b := CheckBox.new()
		b.text = t
		b.button_pressed = true
		_sown.append(b)
		_sown_row.add_child(b)
	c.add_child(_sown_row)
	var row := HBoxContainer.new()
	c.add_child(row)
	_sow_btn.text = "Sow"
	_sow_btn.tooltip_text = "Seeds on all the land. Best once there is some soil (after about 50 years)"
	_sow_btn.pressed.connect(func():
		if world != null and _task < 0:
			world.recipe = _recipe.selected
			world.sown = _sown.map(func(b): return b.button_pressed)
			world.sow()
			_refresh())
	row.add_child(_sow_btn)
	var kill := Button.new()
	kill.text = "Kill them all"
	kill.pressed.connect(func():
		if world != null and _task < 0 and world.sown_at >= 0.0:
			world.kill()
			_refresh())
	row.add_child(kill)
	c.add_child(_recipe_row)
	_recipe_row.add_child(_text("Made of"))
	for r in Spheres.RECIPES:
		_recipe.add_item(r)
	_recipe.tooltip_text = "Fixed at the first sowing: make a new planet to change it"
	_recipe_row.add_child(_recipe)
	row = HBoxContainer.new()
	c.add_child(row)
	row.add_child(_text("Matter per m²"))
	for m in MATTER:
		_matter.add_item(str(m))
	_matter.select(1)
	_matter.tooltip_text = "Everything together, for the next new planet. The other stores follow it"
	row.add_child(_matter)
	_plant_facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	c.add_child(_plant_facts)
	_life_table.columns = 3
	_life_table.add_theme_constant_override("h_separation", 18)
	c.add_child(_life_table)
	_air_card = _card(box, "The air")
	_air_table.columns = 3
	_air_table.add_theme_constant_override("h_separation", 24)
	_air_card.add_child(_air_table)
	c = _card(box, "Is it balanced?")
	_verdict.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	c.add_child(_verdict)
	c = _card(box, "Time to replace what it holds (years)")
	_table.columns = 4
	_table.add_theme_constant_override("h_separation", 18)
	c.add_child(_table)
	c = _card(box, "Map")
	_map_pick.item_selected.connect(func(_k): _show_map())
	c.add_child(_map_pick)
	_map.custom_minimum_size = Vector2(350, 350)
	_map.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_map.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_map.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	c.add_child(_map)
	_legend.custom_minimum_size.y = 32
	c.add_child(_legend)
	_facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	c.add_child(_facts)
	_map.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	_map.tooltip_text = "Click: what is there, and what it combines into"
	_map.gui_input.connect(_on_map)
	_here.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_here.text = "Click on the map: what is there."
	c.add_child(_here)
	return scroll


## Breathers and rock eaters have maps only with the metabolism.
func _list_maps() -> void:
	var was := maxi(_map_pick.selected, 0)
	_map_pick.clear()
	for k in MAPS.size() if world.metabolic else MAPS.size() - 2:
		_map_pick.add_item("Light users" if world.metabolic and k == 4 else
				("What stops the light users" if world.metabolic and k == 5 else MAPS[k]))
	_map_pick.select(was if was < _map_pick.item_count else 0)


func _color(k: int) -> Color:                  # of an element or a compound
	var all := ELEMENT_COLORS + MORE_COLORS
	return all[k] if k < all.size() else Color(0.6, 0.6, 0.6)


func _card(to: Control, title: String) -> VBoxContainer:
	var p := PanelContainer.new()
	var v := VBoxContainer.new()
	p.add_child(v)
	v.add_child(_title(title, 14))
	to.add_child(p)
	return v


func _title(t: String, size_: int) -> Label:
	var l := _text(t)
	l.add_theme_font_size_override("font_size", size_)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	return l


func _text(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


# --- Content --------------------------------------------------------------------------------

func _refresh() -> void:
	if world == null:
		return
	var years: float = world.time / Spheres.YEAR
	_status.text = "Year %d  ·  %d K" % [years, world.chem.temperature]
	_diagram.queue_redraw()
	_chart.queue_redraw()
	_show_plants()
	_show_verdict()
	_show_table()
	_show_map()


func _show_plants() -> void:
	var meta: bool = world.metabolic
	_recipe_row.visible = not meta
	_sown_row.visible = meta
	_life_table.visible = meta and world.sown_at >= 0.0
	_air_card.get_parent().visible = meta
	_sow_btn.disabled = meta and world.body < 0
	if meta:
		_show_life()
		_show_air()
		return
	if world.sown_at < 0.0:
		_plant_facts.text = "None yet."
		return
	var f: Dictionary = world.plant_facts()
	var t := "Sown in year %d. They reach %.0f %% of a full cover.\nMade of:" % [world.sown_at / Spheres.YEAR, f.cover * 100.0]
	for e in world.N:
		t += " %s %.0f %%" % [world.names[e], world.comp[e] * 100.0]
	var stops: Array = []
	for k in world.N + 1:
		if f.limits[k] > 0.005:
			stops.append([f.limits[k], "space" if k == world.N else "element " + str(world.names[k])])
	stops.sort_custom(func(a, b): return a[0] > b[0])
	t += "\nStopped by: " + (", ".join(stops.map(func(s): return "%s on %.0f %% of the land" % [s[1], s[0] * 100.0])) if not stops.is_empty() else "nothing, none left")
	_plant_facts.text = t


func _show_life() -> void:
	if world.body < 0:
		_plant_facts.text = "Here light can't make any compound to build bodies from: no life with these reactions."
		return
	var t := "Bodies are made of %s.\nLight users: %s (light gives %.0f kJ)\nBreathers: the same the other way, it gives that energy back" % [
			world.names[world.body], world.makes_text, world.makes_needs]
	t += "\nRock eaters: %s (gives %.0f kJ)" % [world.burns_text, world.burns_gives] if not world.eats.is_empty() else "\nRock eaters: no reaction for them here"
	_plant_facts.text = t + ("\nSown in year %d." % (world.sown_at / Spheres.YEAR) if world.sown_at >= 0.0 else "\nNot sown yet: best once there is some soil (after about 50 years).")
	_wipe(_life_table)
	for h in ["", "per m²", "50 years ago"]:
		var l := _text(h)
		l.modulate = EvoTheme.DIM
		_life_table.add_child(l)
	var now: PackedFloat64Array = world.life()
	var past: Dictionary = world.history[maxi(world.history.size() - 51, 0)]
	for k in 3:
		var n := _text("■ " + Spheres.LIVES[k])
		n.add_theme_color_override("font_color", LIFE_COLORS[k])
		_life_table.add_child(n)
		_life_table.add_child(_text(_num(now[k])))
		_life_table.add_child(_text(_num(past.life[k]) if past.t >= world.sown_at else "–"))


func _show_air() -> void:
	_wipe(_air_table)
	for h in ["", "before life", "now"]:
		var l := _text(h)
		l.modulate = EvoTheme.DIM
		_air_table.add_child(l)
	var sum := 0.0
	var was := 0.0
	for v in world.air:
		sum += v
	for v in world.air_before:
		was += v
	for k in world.N:
		var a: float = world.air[k] / maxf(sum, 1e-12) * 100.0
		var b: float = world.air_before[k] / maxf(was, 1e-12) * 100.0 if was > 0.0 else 0.0
		if maxf(a, b) < 0.1:
			continue
		var n := _text("■ " + world.names[k])
		n.add_theme_color_override("font_color", _color(k))
		_air_table.add_child(n)
		_air_table.add_child(_text(_num(b) + " %" if was > 0.0 else "–"))
		_air_table.add_child(_text(_num(a) + " %"))
	var area: float = world.n * world.n * Spheres.CELL * Spheres.CELL
	for x in ["All, per m²", _num(was / area) if was > 0.0 else "–", _num(sum / area)]:
		_air_table.add_child(_text(x))


func _wipe(c: Control) -> void:
	for k in c.get_children():
		c.remove_child(k)
		k.queue_free()


## Balanced: the last 50 years' mean of each store is within 5 % of the 50 years before.
func _show_verdict() -> void:
	if world.history.size() <= 100:
		_verdict.text = "Too early to say: it needs 100 years."
		_verdict.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
		return
	var a: PackedFloat64Array = world.mean(element, 50).stores
	var b: PackedFloat64Array = world.mean(element, 50, 50).stores
	var worst := 0.0
	var where := 0
	for k in a.size():
		if b[k] <= 1e-9 or (k >= Spheres.PLANTS and world.time - world.sown_at < 100.0 * Spheres.YEAR):
			continue
		var ch: float = a[k] / b[k] - 1.0
		if absf(ch) > absf(worst):
			worst = ch
			where = k
	var ok := absf(worst) < 0.05
	_verdict.text = ("Yes. " if ok else "Not yet. ") + "Biggest change in 50 years: %s, %+.1f %%." % [
			Spheres.STORES[where].to_lower(), worst * 100.0]
	_verdict.add_theme_color_override("font_color", EvoTheme.GOOD if ok else EvoTheme.ACCENT)


func _show_table() -> void:
	for c in _table.get_children():
		_table.remove_child(c)
		c.queue_free()
	for t in ["", "planned", "measured", "holds"]:
		var l := _text(t)
		l.modulate = EvoTheme.DIM
		_table.add_child(l)
	var got: PackedFloat64Array = world.renewal(element, 50)
	var s: PackedFloat64Array = world.mean(element, 1).stores
	var sum := 0.0
	for x in s:
		sum += x
	for k in Spheres.STORES.size():
		if k >= Spheres.PLANTS and world.sown_at < 0.0:
			continue
		var n := _text("■ " + ("Life" if k == Spheres.PLANTS and world.metabolic else Spheres.STORES[k]))
		n.add_theme_color_override("font_color", COLORS[k])
		_table.add_child(n)
		_table.add_child(_text("–" if k == Spheres.PLANTS and world.metabolic else _num(Spheres.RENEW[k] / Spheres.YEAR)))
		_table.add_child(_text(_num(got[k] / Spheres.YEAR) if s[k] > 1e-6 and got[k] < 1e9 else "–"))
		_table.add_child(_text(_num(s[k] / sum * 100.0) + " %"))


static func _num(x: float) -> String:
	return "%.0f" % x if x >= 100.0 else ("%.1f" % x if x >= 1.0 else ("%.2f" % x if x >= 0.01 else ("%.4f" % x if x > 0.0 else "0")))


func _show_map() -> void:
	if world == null:
		return
	var n: int = world.n
	var k := _map_pick.selected
	var v := PackedFloat64Array()
	v.resize(n * n)
	_show_here()
	_legend.visible = k < 5 or k > 7
	if k == 6 or k == 7:
		_show_main(world.soil if k == 6 else world.rock, k == 7)
		return
	if k == 5:
		_show_limits()
		return
	var from: PackedFloat64Array = [world.soil, world.river, world.rock, world.ground, world.plants, null, null, null, world.breathers, world.eaters][k]
	var hi := 0.0
	var lo := INF
	for i in n * n:
		if k == 3:
			v[i] = from[i]
		elif k == 4 or k > 7:
			v[i] = from[i] / (Spheres.CELL * Spheres.CELL)
		else:
			for e in world.N:
				if element < 0 or element == e:
					v[i] += from[i * world.N + e]
			v[i] /= Spheres.CELL * Spheres.CELL
		if k == 2 or not world.land.is_sea(i):
			hi = maxf(hi, v[i])
			lo = minf(lo, v[i])
	lo = maxf(lo, hi * 1e-4)
	# (log colours: a river's cell holds much more than a dry one)
	var im := Image.create(n, n, false, Image.FORMAT_RGB8)
	for i in n * n:
		var c := Color(0.1, 0.13, 0.17)
		if k == 2 or not world.land.is_sea(i):
			c = Scale.shade(log(maxf(v[i], lo) / lo) / maxf(log(hi / lo), 1e-6) if hi > 0.0 else 0.0)
		im.set_pixel(i % n, i / n, c)
	if not world.volcanoes.is_empty():
		var at: int = world.volcanoes[-1].cell
		im.set_pixel(at % n, at / n, Color(1.0, 0.25, 0.15))
	_map.texture = ImageTexture.create_from_image(im)
	var unit := " m" if k == 3 else " per m²"
	_legend.show_range(_num(lo if hi > 0.0 else 0.0) + unit, _num(hi) + unit)
	var w: PackedFloat64Array = world.water()
	_facts.text = "Water: %.0f %% sea, %.1f %% air, %.1f %% ground and rivers%s%s" % [
			w[2] / (w[0] + w[1] + w[2]) * 100.0, w[0] / (w[0] + w[1] + w[2]) * 100.0, w[1] / (w[0] + w[1] + w[2]) * 100.0,
			"\nDark: the sea" if k != 2 else "", "\nRed: the last volcano" if not world.volcanoes.is_empty() else ""]


func _on_map(e: InputEvent) -> void:
	if world == null or not (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT):
		return
	var side := minf(_map.size.x, _map.size.y)
	var q: Vector2 = (e.position - (_map.size - Vector2(side, side)) * 0.5) / side
	_spot = int(q.x * world.n) + world.n * int(q.y * world.n) if q.x >= 0.0 and q.y >= 0.0 and q.x < 1.0 and q.y < 1.0 else -1
	_show_here()


## The place clicked: its elements, and what these combine into once they have all reacted.
func _show_here() -> void:
	if _spot < 0 or _spot >= world.n * world.n:
		return
	var t := "Column %d, row %d (%s)" % [_spot % world.n + 1, _spot / world.n + 1, "sea" if world.land.is_sea(_spot) else "%.1f m high" % world.land.height[_spot]]
	for what in [["Soil", world.soil], ["Rock", world.rock]]:
		var parts := PackedFloat64Array()
		var sum := 0.0
		for e in world.N:
			parts.append(what[1][_spot * world.N + e])
			sum += parts[e]
		if sum < 1e-6:
			continue
		for e in world.N:
			parts[e] /= sum
		if world.metabolic:
			t += "\n%s: %s" % [what[0], _parts(parts, func(c): return world.names[c])]
			continue
		t += "\n%s, elements: %s\n   combined: %s" % [what[0],
				_parts(parts, func(e): return world.names[e]),
				_parts(world.chem.combine(parts), func(c): return world.chem.compounds[c].name)]
	_here.text = t


static func _parts(a: PackedFloat64Array, name_of: Callable) -> String:
	var order := range(a.size()).filter(func(k): return a[k] > 0.005)
	order.sort_custom(func(x, y): return a[x] > a[y])
	return ", ".join(order.map(func(k): return "%s %.0f %%" % [name_of.call(k), a[k] * 100.0]))


## The most common element of each cell.
func _show_main(from: PackedFloat64Array, sea_too: bool) -> void:
	var n: int = world.n
	var im := Image.create(n, n, false, Image.FORMAT_RGB8)
	var seen := {}
	for i in n * n:
		var best := -1
		var top := 1e-9
		for e in world.N:
			if from[i * world.N + e] > top:
				top = from[i * world.N + e]
				best = e
		if best < 0 or (world.land.is_sea(i) and not sea_too):
			im.set_pixel(i % n, i / n, Color(0.1, 0.13, 0.17))
		else:
			seen[best] = true
			im.set_pixel(i % n, i / n, _color(best))
	_map.texture = ImageTexture.create_from_image(im)
	_facts.text = _color_names(seen)


func _color_names(seen: Dictionary) -> String:
	var out: Array = []
	for e in world.N:
		if seen.has(e):
			out.append("%s: %s%s" % [(COLOR_NAMES[e] if e < COLOR_NAMES.size() else "grey").capitalize(), "" if world.metabolic else "element ", world.names[e]])
	return "\n".join(out)


## What stops the plants of each cell: an element, or space (nothing else).
func _show_limits() -> void:
	var n: int = world.n
	var im := Image.create(n, n, false, Image.FORMAT_RGB8)
	for i in n * n:
		var k: int = world.limit[i]
		im.set_pixel(i % n, i / n, Color(0.1, 0.13, 0.17) if world.land.is_sea(i) else
				(Color(0.25, 0.25, 0.25) if k < 0 else (SPACE_COLOR if k == world.N else _color(k))))
	_map.texture = ImageTexture.create_from_image(im)
	var t := "Green: only space (they have all they need). Dark: the sea."
	var seen := {}
	for e in world.limit:
		seen[e] = true
	_facts.text = t + "\n" + _color_names(seen)


## The stores as boxes, the flows as arrows (thicker: more). Flows: mean of the last 10 years.
class Diagram extends Control:
	var screen: Control

	## Per store: its box, in parts of the drawing (x, y, width, height)
	const BOXES := [Rect2(0.0, 0.0, 1.0, 0.15), Rect2(0.47, 0.4, 0.17, 0.16), Rect2(0.77, 0.4, 0.22, 0.16),
			Rect2(0.12, 0.4, 0.22, 0.16), Rect2(0.0, 0.87, 1.0, 0.13), Rect2(0.41, 0.67, 0.14, 0.13), Rect2(0.64, 0.67, 0.11, 0.13)]
	## Per flow: from, to, and where its label goes (-1 left, 1 right, 0 above)
	const ARROWS := [
		[Vector2(0.255, 0.87), Vector2(0.255, 0.56), 1], [Vector2(0.34, 0.45), Vector2(0.47, 0.45), 0],
		[Vector2(0.64, 0.45), Vector2(0.77, 0.45), 0], [Vector2(0.9, 0.56), Vector2(0.9, 0.87), -1],
		[Vector2(0.27, 0.4), Vector2(0.27, 0.15), 1], [Vector2(0.93, 0.4), Vector2(0.93, 0.15), -1],
		[Vector2(0.16, 0.15), Vector2(0.16, 0.4), 1], [Vector2(0.8, 0.15), Vector2(0.8, 0.4), -1],
		[Vector2(0.03, 0.87), Vector2(0.03, 0.15), 1], [Vector2(0.15, 0.87), Vector2(0.15, 0.56), 1],
		[Vector2(0.335, 0.56), Vector2(0.41, 0.7), 2], [Vector2(0.55, 0.735), Vector2(0.64, 0.735), 0],
		[Vector2(0.66, 0.67), Vector2(0.34, 0.525), 3],
		[Vector2(0.43, 0.15), Vector2(0.43, 0.67), 4], [Vector2(0.455, 0.67), Vector2(0.455, 0.15), 5],
		[Vector2(0.41, 0.775), Vector2(0.29, 0.56), 6]]   # (these three: only with the metabolism)

	func _draw() -> void:
		var world: RefCounted = screen.world
		if world == null:
			return
		var font := get_theme_default_font()
		var m: Dictionary = world.mean(screen.element, 10)
		var now: PackedFloat64Array = world.mean(screen.element, 1).stores
		var sum := 0.0
		for x in now:
			sum += x
		var top := 1e-12
		for f in m.flow:
			top = maxf(top, f)
		for q in ARROWS.size():
			if (q >= world.UPTAKE and world.sown_at < 0.0) or (q > world.DECAY and not world.metabolic):
				continue
			var a: Vector2 = ARROWS[q][0] * size
			var b: Vector2 = ARROWS[q][1] * size
			var f: float = m.flow[q]
			var c: Color = screen.COLORS[world.FROM[q]]
			var w := 1.0 + 11.0 * sqrt(f / top)
			if f <= 1e-9:
				c = Color(1, 1, 1, 0.12)
			var dir := (b - a).normalized()
			var tip := 6.0 + w
			draw_line(a, b - dir * tip, c, w, true)
			var side := dir.orthogonal() * (4.0 + w * 0.7)
			draw_colored_polygon(PackedVector2Array([b, b - dir * tip + side, b - dir * tip - side]), c)
			var mid := (a + b) * 0.5
			if q == world.LAVA_AIR:
				mid.y = size.y * 0.7                     # (beside the soil's box: no room)
			var t1: String = world.FLOWS[q]
			var t2 := "%s %% a year" % screen._num(f * world.YEAR / sum * 100.0)
			var off := 10.0 + w * 0.5
			if world.metabolic and q == world.UPTAKE:       # (life's arrows leave no room beside it)
				_label(font, "%s, %s" % [t1, t2], ARROWS[world.TO_SOIL][0] * size + Vector2(-175, 30), HORIZONTAL_ALIGNMENT_RIGHT, 170, 0.9)
				continue
			if world.metabolic and q == world.WASH:
				_label(font, t1, a + Vector2(6, -off - 18), HORIZONTAL_ALIGNMENT_LEFT, -1, 0.9)
				_label(font, t2, a + Vector2(6, -off - 4), HORIZONTAL_ALIGNMENT_LEFT, -1, 0.6)
				continue
			match int(ARROWS[q][2]):
				0:
					if q == world.DEATH:                   # (under it: the decay's arrow is above)
						off = -off - 32.0
					_label(font, t1, mid + Vector2(-60, -off - 18), HORIZONTAL_ALIGNMENT_CENTER, 120, 0.9)
					_label(font, t2, mid + Vector2(-60, -off - 4), HORIZONTAL_ALIGNMENT_CENTER, 120, 0.6)
				2:
					_label(font, t1, mid + Vector2(-32, 34), HORIZONTAL_ALIGNMENT_LEFT, -1, 0.9)
					_label(font, t2, mid + Vector2(-32, 49), HORIZONTAL_ALIGNMENT_LEFT, -1, 0.6)
				4:                                       # (high up: between the soil and the rivers there is no room)
					_label(font, t1, Vector2(mid.x - off - 130, size.y * 0.2), HORIZONTAL_ALIGNMENT_RIGHT, 130, 0.9)
					_label(font, t2, Vector2(mid.x - off - 130, size.y * 0.2 + 15), HORIZONTAL_ALIGNMENT_RIGHT, 130, 0.6)
				5:
					_label(font, t1, Vector2(mid.x + off, size.y * 0.2), HORIZONTAL_ALIGNMENT_LEFT, -1, 0.9)
					_label(font, t2, Vector2(mid.x + off, size.y * 0.2 + 15), HORIZONTAL_ALIGNMENT_LEFT, -1, 0.6)
				6:
					_label(font, "%s, %s" % [t1, t2], a + Vector2(-175, 15), HORIZONTAL_ALIGNMENT_RIGHT, 170, 0.9)
				3:
					_label(font, "%s, %s" % [t1, t2], a + Vector2(8, -8), HORIZONTAL_ALIGNMENT_LEFT, -1, 0.9)
				1:
					_label(font, t1, mid + Vector2(off, -2), HORIZONTAL_ALIGNMENT_LEFT, -1, 0.9)
					_label(font, t2, mid + Vector2(off, 13), HORIZONTAL_ALIGNMENT_LEFT, -1, 0.6)
				_:
					_label(font, t1, mid + Vector2(-off - 130, -2), HORIZONTAL_ALIGNMENT_RIGHT, 130, 0.9)
					_label(font, t2, mid + Vector2(-off - 130, 13), HORIZONTAL_ALIGNMENT_RIGHT, 130, 0.6)
		for k in BOXES.size():
			if k >= world.PLANTS and world.sown_at < 0.0:
				continue
			var r := Rect2(BOXES[k].position * size, BOXES[k].size * size)
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(0.09, 0.11, 0.13).lerp(screen.COLORS[k], 0.22)
			sb.border_color = screen.COLORS[k]
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(6)
			draw_style_box(sb, r)
			var y := r.get_center().y
			draw_string(font, Vector2(r.position.x, y - 3), "Life" if k == world.PLANTS and world.metabolic else world.STORES[k], HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 15)
			draw_string(font, Vector2(r.position.x, y + 15), ("%s %%" if k >= world.PLANTS else "%s %% of the matter") % screen._num(now[k] / sum * 100.0),
					HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 12, Color(1, 1, 1, 0.75))

	func _label(font: Font, t: String, at: Vector2, how: HorizontalAlignment, w: float, alpha: float) -> void:
		draw_string(font, at, t, how, w, 12, Color(1, 1, 1, alpha))


## Year by year: each store's part of the matter, how much life there is, or what the air is
## made of (_chart_pick). Each line up: 10 times more.
class Chart extends Control:
	const LEFT := 56.0
	const RIGHT := 92.0
	const TOP := 40.0
	var screen: Control
	var _at := -1.0                               # the mouse's x
	var _low := 0.001                             # at the bottom, at the top
	var _high := 100.0

	func _ready() -> void:
		mouse_exited.connect(func():
			_at = -1.0
			queue_redraw())

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseMotion:
			_at = e.position.x
			queue_redraw()

	func _draw() -> void:
		var world: RefCounted = screen.world
		if world == null:
			return
		var font := get_theme_default_font()
		# What is shown: names, colours, and a function: a year's sample -> its values
		var names: Array = []
		var colors: Array = []
		var values: Callable
		var unit := " %"
		var about := "% of all matter"
		_low = 0.001
		_high = 100.0
		match screen._chart_pick.selected:
			1:
				unit = ""
				about = "per m² of land"
				_high = 10.0
				if world.metabolic:
					names = Array(world.LIVES)
					colors = screen.LIFE_COLORS
					values = func(s): return s.life
				else:
					names = ["Plants"]
					colors = [screen.COLORS[world.PLANTS]]
					values = func(s): return PackedFloat64Array([s.life[0]])
			2:
				about = "% of the air"
				_low = 0.01
				var last_: Dictionary = world.history[-1]
				var first_: Dictionary = world.history[mini(10, world.history.size() - 1)]
				var shown_: Array = range(world.N).filter(func(e): return maxf(_air(last_, world.N)[e], _air(first_, world.N)[e]) > 0.1)
				names = shown_.map(func(e): return world.names[e])
				colors = shown_.map(func(e): return screen._color(e))
				values = func(s):
					var a := _air(s, world.N)
					return PackedFloat64Array(shown_.map(func(e): return a[e]))
			_:
				names = Array(world.STORES).slice(0, 7 if world.sown_at >= 0.0 else 5)
				if world.metabolic and names.size() > 5:
					names[world.PLANTS] = "Life"
				colors = screen.COLORS
				values = func(s): return _stores(s, world.N)
		draw_string(font, Vector2(screen._chart_pick.size.x + 12, 20), "%s, year by year (each line up: 10 times more)" % about, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, EvoTheme.ACCENT)
		var box := Rect2(LEFT, TOP, size.x - LEFT - RIGHT, size.y - TOP - 22)
		var tick := _high
		while tick >= _low * 0.99:
			var y := _y(tick, box)
			draw_line(Vector2(box.position.x, y), Vector2(box.end.x, y), Color(1, 1, 1, 0.08))
			draw_string(font, Vector2(0, y + 4), String.num(tick, 3) + unit, HORIZONTAL_ALIGNMENT_RIGHT, LEFT - 6, 11, Color(1, 1, 1, 0.6))
			tick /= 10.0
		var h: Array = world.history
		var last := maxi(h.size() - 1, 1)
		var step := 1
		while last / step > 6 and step < 100000:
			step = step * 5 if str(step)[0] == "1" else step * 2
		for q in range(0, last + 1, step):
			draw_string(font, Vector2(box.position.x + box.size.x * q / last - 30, size.y - 4), str(q),
					HORIZONTAL_ALIGNMENT_CENTER, 60, 11, Color(1, 1, 1, 0.6))
		for v in world.volcanoes:
			var x: float = box.position.x + box.size.x * minf(v.t / world.YEAR / last, 1.0)
			draw_line(Vector2(x, box.end.y - 6), Vector2(x, box.end.y), Color(1.0, 0.4, 0.3), 2.0)
		draw_string(font, Vector2(box.end.x + 6, box.end.y + 2), "volcanoes", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.55, 0.45))
		if world.sown_at >= 0.0:
			var x: float = box.position.x + box.size.x * minf(world.sown_at / world.YEAR / last, 1.0)
			draw_dashed_line(Vector2(x, box.position.y), Vector2(x, box.end.y), Color(1, 1, 1, 0.35), 1.0, 4.0)
			draw_string(font, Vector2(x + 4, box.position.y + 10), "sown", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.6))
		if h.size() < 2:
			return
		var skip := maxi(int(ceil(h.size() / box.size.x)), 1)
		var lines: Array = []
		for k in names.size():
			lines.append(PackedVector2Array())
		var q := 0
		while q < h.size():
			var s: PackedFloat64Array = values.call(h[q])
			for k in names.size():
				lines[k].append(Vector2(box.position.x + box.size.x * q / last, _y(s[k], box)))
			q += skip
		var ends: Array = []
		for k in names.size():
			if lines[k].size() > 1:
				draw_polyline(lines[k], colors[k], 2.0, true)
			ends.append([lines[k][-1].y, k])
		ends.sort()
		var y0 := -INF
		for k in ends.size():                         # (names never over each other, nor under the last)
			y0 = maxf(minf(ends[k][0] + 4, box.end.y - 10 - 13 * (ends.size() - 1 - k)), y0 + 13)
			draw_string(font, Vector2(box.end.x + 6, y0), names[ends[k][1]], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(colors[ends[k][1]]).lerp(Color.WHITE, 0.45))
		if _at >= box.position.x and _at <= box.end.x:
			var year := clampi(roundi((_at - box.position.x) / box.size.x * last), 0, last)
			var x := box.position.x + box.size.x * year / last
			draw_line(Vector2(x, box.position.y), Vector2(x, box.end.y), Color(1, 1, 1, 0.4))
			var s: PackedFloat64Array = values.call(h[year])
			var at := Vector2(x + 10 if x < size.x - 190 else x - 160, box.position.y + 6)
			draw_rect(Rect2(at, Vector2(150, 25 + names.size() * 15)), Color(0.05, 0.06, 0.08, 0.94))
			draw_string(font, at + Vector2(8, 15), "Year %d" % year, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
			for k in names.size():
				draw_rect(Rect2(at + Vector2(8, 23 + k * 15), Vector2(8, 8)), colors[k])
				draw_string(font, at + Vector2(22, 31 + k * 15), "%s  %s%s" % [names[k], screen._num(s[k]), unit], HORIZONTAL_ALIGNMENT_LEFT, -1, 12)

	func _y(v: float, box: Rect2) -> float:
		return box.end.y - box.size.y * clampf(log(maxf(v, _low) / _low) / log(_high / _low), 0.0, 1.0)

	func _stores(s: Dictionary, count: int) -> PackedFloat64Array:   # % per store
		var out := PackedFloat64Array()
		out.resize(7)
		var sum := 0.0
		for k in 7:
			for e in count:
				if screen.element < 0 or screen.element == e:
					out[k] += s.stores[k * count + e]
					sum += s.stores[k * count + e]
		for k in 7:
			out[k] *= 100.0 / maxf(sum, 1e-12)
		return out

	func _air(s: Dictionary, count: int) -> PackedFloat64Array:   # % per kind (the air: the first store)
		var out: PackedFloat64Array = s.stores.slice(0, count)
		var sum := 0.0
		for v in out:
			sum += v
		for e in count:
			out[e] *= 100.0 / maxf(sum, 1e-12)
		return out

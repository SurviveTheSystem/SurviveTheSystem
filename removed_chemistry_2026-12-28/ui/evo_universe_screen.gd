extends Control
## A universe (EvoUniverse; scene evo_universe.tscn, run it with F6): its elements, the eight
## reactions that count in it, and which of them work on a planet: one made with the sliders
## (temperature, part of each element), or the real ones of a star (EvoPlanet). Nothing here
## touches the simulation.

const Elements := preload("res://evo/core/evo_elements.gd")
const Universe := preload("res://evo/core/evo_universe.gd")
const Stars := preload("res://evo/core/evo_planet.gd")
const Chem := preload("res://evo/core/evo_chemistry.gd")
const LOWEST := 0.0001                         # the sliders' left end: none at all
const MARK := ["✕", "…", "✓"]                  # Universe.NO, BRING, YES
const INK := [Color("e5735c"), Color("e8b34b"), Color("5cc98a")]
const SHORT := ["Light", "Use", "Body", "Rot", "Rock", "Fuel", "Burn", "Metal"]

var uni: RefCounted = null
var parts := PackedFloat64Array()              # of each element, on the planet shown
var temp := 290.0

var _task := -1
var _made: Array = []                          # what the task found: [universe, planets]
var _again := false                            # asked for something else meanwhile
var _pick := OptionButton.new()
var _found := Label.new()
var _names: Array[Label] = []
var _sliders: Array[HSlider] = []
var _amounts: Array[Label] = []
var _heat := HSlider.new()
var _heat_text := Label.new()
var _is := Label.new()
var _rows: Array = []                          # per role: [mark, name, equation, energy, why]
var _star := SpinBox.new()
var _table := GridContainer.new()


func _ready() -> void:
	theme = EvoTheme.make()
	var back := ColorRect.new()
	back.color = Color(0.07, 0.085, 0.1)
	back.set_anchors_preset(PRESET_FULL_RECT)
	add_child(back)
	var page := HBoxContainer.new()
	page.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 10)
	page.add_theme_constant_override("separation", 8)
	add_child(page)
	page.add_child(_left())
	page.add_child(_right())
	_make()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)


func _left() -> Control:
	var v := _panel(330)
	v.add_child(_title("Universe", 18))
	v.add_child(_dim("Its elements and reactions are set once. Planets differ by temperature and by how much of each element they have."))
	Elements.picker(_pick, _make)
	_line(v, "Elements", _pick)
	_found.modulate = EvoTheme.DIM
	_found.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_found)
	v.add_child(HSeparator.new())
	v.add_child(_title("A planet of it", 14))
	_heat.min_value = 50.0
	_heat.max_value = 1500.0
	_heat.exp_edit = true
	_heat.step = 1.0
	_heat.value_changed.connect(func(x):
		temp = x
		_refresh())
	_slider(v, "Temperature", _heat, _heat_text)
	for e in Chem.N:
		var s := HSlider.new()
		s.min_value = LOWEST
		s.max_value = 1.0
		s.exp_edit = true
		s.step = 0.0001
		s.tooltip_text = "How much of it, next to the others. All the way left: none"
		s.value_changed.connect(func(x):
			parts[e] = 0.0 if x <= LOWEST * 1.01 else x
			_refresh())
		var a := Label.new()
		_names.append(_slider(v, "", s, a))
		_sliders.append(s)
		_amounts.append(a)
	var b := Button.new()
	b.text = "Back to the best planet"
	b.tooltip_text = "The one the eight reactions were chosen on"
	b.pressed.connect(func(): show_planet(uni.world, uni.world.temperature))
	v.add_child(b)
	_is.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_is)
	return v.get_parent().get_parent()


func _right() -> Control:
	var v := _panel(0)
	var all := v.get_parent().get_parent() as Control
	all.size_flags_horizontal = SIZE_EXPAND_FILL
	v.add_child(_title("Its eight reactions, and which work on this planet", 14))
	var g := GridContainer.new()
	g.columns = 5
	g.add_theme_constant_override("h_separation", 14)
	v.add_child(g)
	for k in Universe.ROLES.size():
		var row: Array = []
		for c in 5:
			var l := Label.new()
			l.mouse_filter = MOUSE_FILTER_PASS
			l.tooltip_text = Universe.ROLES[k][2]
			g.add_child(l)
			row.append(l)
		row[1].text = Universe.ROLES[k][0]
		row[2].size_flags_horizontal = SIZE_EXPAND_FILL
		row[2].add_theme_color_override("font_color", EvoTheme.ACCENT)
		row[3].horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_rows.append(row)
	v.add_child(_dim("+ gives energy, − costs energy: light, a living thing or a machine pays. … works if something is brought from elsewhere."))
	v.add_child(HSeparator.new())
	var row := HBoxContainer.new()
	v.add_child(row)
	row.add_child(_title("Planets of star", 14))
	_star.min_value = 1
	_star.max_value = 999999
	_star.value = 2
	_star.value_changed.connect(func(_x): _make())
	row.add_child(_star)
	row.add_child(_dim("Click a planet to see it above.", false))
	_table.columns = 3 + SHORT.size()
	_table.add_theme_constant_override("h_separation", 12)
	v.add_child(_table)
	return all


## A panel that scrolls when the window is too low.
func _panel(w: float) -> VBoxContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size.x = w
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p.add_child(s)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 6)
	s.add_child(v)
	return v


func _title(t: String, size_: int) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", size_)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	return l


func _dim(t: String, wrap := true) -> Label:
	var l := Label.new()
	l.text = t
	l.modulate = EvoTheme.DIM
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _line(to: Control, t: String, c: Control) -> Label:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = t
	l.custom_minimum_size.x = 90
	row.add_child(l)
	c.size_flags_horizontal = SIZE_EXPAND_FILL
	c.size_flags_vertical = SIZE_SHRINK_CENTER
	row.add_child(c)
	to.add_child(row)
	return l


func _slider(to: Control, t: String, s: HSlider, value: Label) -> Label:
	var l := _line(to, t, s)
	value.custom_minimum_size.x = 92
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	s.get_parent().add_child(value)
	return l


# --- Content --------------------------------------------------------------------------------

## The universe of the preset chosen, and the star's planets, on another thread.
func _make() -> void:
	if _task >= 0:
		_again = true
		return
	_found.text = "Looking for its reactions…"
	var n: String = Elements.current
	var s := int(_star.value)
	var had := uni if uni != null and uni.chem.label == n else null
	_task = WorkerThreadPool.add_task(func():
		var u := had
		if u == null:
			var c: RefCounted = Elements.chemistry(n)
			u = Universe.of(c) if c != null else null
		_made = [u, Stars.generate(s, u.chem) if u != null else null, had == null])


func _process(_d: float) -> void:
	if _task < 0 or not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if _again:
		_again = false
		_make()
		return
	if _made[0] == null:
		_found.text = "This preset can't be read."
		return
	uni = _made[0]
	_found.text = "%d compounds and %d reactions possible. %d of the 8 kinds found." % [uni.chem.compounds.size(), uni.chem.reactions.size(), uni.count()]
	for k in _rows.size():
		_rows[k][2].text = uni.equation(k)
		var e: float = uni.energy(k)
		_rows[k][3].text = "" if e == 0.0 else "%s%d kJ" % ["+" if e > 0.0 else "−", absf(e)]
	for e in Chem.N:
		_names[e].text = uni.chem.elements[e].name
	_planets(_made[1])
	if _made[2]:
		show_planet(uni.world, uni.world.temperature)


func _planets(sys: RefCounted) -> void:
	for c in _table.get_children():
		c.queue_free()
	for t in ["Planet", "Temp.", "Most of"] + SHORT:
		_table.add_child(_dim(t, false))
	for p in sys.planets:
		var b := Button.new()
		b.text = "%d%s" % [p.number, " (gas)" if p.giant else ""]
		b.pressed.connect(func(): show_planet(p.chem, p.temp))
		_table.add_child(b)
		var l := Label.new()
		l.text = "%d °C" % (p.temp - 273.15)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_table.add_child(l)
		l = Label.new()
		var most: Array = p.chem.compounds.filter(func(c): return c.share > 0.03)
		most.sort_custom(func(x, y): return x.share > y.share)
		l.text = ", ".join(most.slice(0, 3).map(func(c): return c.name))
		l.size_flags_horizontal = SIZE_EXPAND_FILL
		_table.add_child(l)
		var on: Array = uni.on(p.chem, p.temp)
		for k in SHORT.size():
			var how: int = Universe.NO if p.giant else on[k][0]
			l = Label.new()
			l.text = MARK[how]
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			l.add_theme_color_override("font_color", INK[how])
			l.mouse_filter = MOUSE_FILTER_PASS
			l.tooltip_text = "%s: %s" % [Universe.ROLES[k][0], "a gas giant has no ground" if p.giant else on[k][1]]
			_table.add_child(l)


## Puts the sliders on this planet (w: the universe's chemistry with its parts).
func show_planet(w: RefCounted, t: float) -> void:
	parts.clear()
	var most := 0.0
	for e in w.elements:
		most = maxf(most, e.share)
	for e in Chem.N:
		var v: float = w.elements[e].share / most
		parts.append(v if v > LOWEST * 1.01 else 0.0)
		_sliders[e].set_value_no_signal(maxf(v, LOWEST))
	temp = clampf(t, _heat.min_value, _heat.max_value)
	_heat.set_value_no_signal(temp)
	_refresh()


func _refresh() -> void:
	if uni == null or parts.size() != Chem.N:
		return
	_heat_text.text = "%d °C" % (temp - 273.15)
	var sum := 0.0
	for x in parts:
		sum += x
	if sum <= 0.0:
		_is.text = "There is nothing at all."
		return
	for e in Chem.N:
		var pc := parts[e] / sum * 100.0
		_amounts[e].text = "none" if pc == 0.0 else ("%.0f %%" % pc if pc >= 10.0 else ("%.1f %%" % pc if pc >= 0.1 else "%.3f %%" % pc))
	var w: RefCounted = uni.chem.with_parts(parts)
	var by: Array = [[], [], []]
	for c in w.compounds:
		if c.share > Universe.LEAST:
			by[w.state(c, temp)].append(c)
	var t := PackedStringArray()
	for k in [2, 1, 0]:
		by[k].sort_custom(func(x, y): return x.share > y.share)
		t.append("%s: %s" % [["Ground", "Sea", "Air"][k], ", ".join(by[k].map(func(c): return c.name)) if not by[k].is_empty() else "none"])
	_is.text = "\n".join(t)
	var on: Array = uni.on(w, temp)
	for k in _rows.size():
		var how: int = on[k][0]
		_rows[k][0].text = MARK[how]
		_rows[k][0].add_theme_color_override("font_color", INK[how])
		_rows[k][4].text = on[k][1] if not uni.list[k].is_empty() else ""
		_rows[k][4].modulate = EvoTheme.DIM if how == Universe.YES else Color.WHITE

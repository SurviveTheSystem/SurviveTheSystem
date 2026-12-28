extends Control
## A star and its planets (EvoPlanet; scene evo_planets.tscn, run it with F6): how they form,
## what each is made of, its climate, and whether life looks possible. A planet can be opened
## in the terrain screen. Nothing here touches the simulation.

const Chem := preload("res://evo/core/evo_chemistry.gd")
const Elements := preload("res://evo/core/evo_elements.gd")
const System := preload("res://evo/core/evo_planet.gd")
const COLORS := [Color("4c9bf5"), Color("e8703c"), Color("2bb585"), Color("dba21f"), Color("e0659a"), Color("a398f0")]
const REPLAY := 8.0                            # s for the whole formation

static var last := 1                           # the system's seed: kept when coming back

var system: RefCounted
var picked := 0
var step := 0                                  # shown moment of the formation (the last: the planets)

var _chem: RefCounted = null
var _preset := OptionButton.new()
var _seed := SpinBox.new()
var _find_btn := Button.new()
var _status := Label.new()
var _time := HSlider.new()
var _play_btn := Button.new()
var _playing := false
var _at := 0.0
var _view := SystemView.new()
var _table := GridContainer.new()
var _title_l := Label.new()
var _facts := Label.new()
var _checks := VBoxContainer.new()
var _made_of := Label.new()
var _open := HBoxContainer.new()
var _task := -1
var _made: RefCounted = null
var _broken := false                           # the preset can't be read


func _ready() -> void:
	theme = EvoTheme.make()
	get_window().content_scale_factor = 0.8
	var back := ColorRect.new()
	back.color = Color(0.045, 0.05, 0.075)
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
	var p := PanelContainer.new()
	p.size_flags_vertical = SIZE_EXPAND_FILL
	_view.screen = self
	p.add_child(_view)
	mid.add_child(p)
	p = PanelContainer.new()
	p.custom_minimum_size.y = 250
	var scroll := ScrollContainer.new()
	p.add_child(scroll)
	_table.columns = 9
	_table.add_theme_constant_override("h_separation", 16)
	_table.add_theme_constant_override("v_separation", 0)
	_table.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(_table)
	mid.add_child(p)
	body.add_child(_right())
	_make(false)


func _exit_tree() -> void:
	get_window().content_scale_factor = 1.0
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)


func _process(d: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_find_btn.disabled = false
		if _broken:
			_status.text = "\"%s\" can't be read" % Elements.current
		elif _made == null:
			_status.text = "None in the next 40 systems: try other elements"
		else:
			_show(_made)
	if _playing and system != null:
		_at += d / REPLAY * system.history.size()
		if _at >= system.history.size():
			_playing = false
			_play_btn.text = "Replay the formation"
		_time.value = minf(_at, system.history.size())


func _make(find: bool) -> void:
	if _task >= 0:
		return
	_find_btn.disabled = true
	_status.text = "Making the star and its planets…"
	_made = null
	_broken = false
	var cs := Elements.current
	var s := int(_seed.value)
	var known: RefCounted = _chem if _chem != null and _chem.label == cs else null
	last = s
	_task = WorkerThreadPool.add_task(func():
		var c = known
		if c == null:
			c = Elements.chemistry(cs)
			if c == null:
				_broken = true
				return
		_chem = c
		_made = System.next_livable(s + 1, c) if find else System.generate(s, c))


# --- Layout ---------------------------------------------------------------------------------

func _header() -> Control:
	var bar := PanelContainer.new()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	bar.add_child(row)
	row.add_child(_title("Star and planets", 18))
	row.add_child(VSeparator.new())
	row.add_child(_text("Elements"))
	Elements.picker(_preset, _make.bind(false))
	_preset.tooltip_text = "What the cloud around the star is made of: a set of elements"
	row.add_child(_preset)
	row.add_child(_text("System"))
	_seed.max_value = 999999
	_seed.value = last
	_seed.value_changed.connect(func(_v): _make(false))
	row.add_child(_seed)
	_find_btn.text = "Next system fit for life"
	_find_btn.tooltip_text = "Looks at the next 40 systems for one with a planet that meets every check"
	_find_btn.pressed.connect(_make.bind(true))
	row.add_child(_find_btn)
	_status.modulate = EvoTheme.DIM
	_status.clip_text = true
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(_status)
	_play_btn.text = "Replay the formation"
	_play_btn.pressed.connect(func():
		_playing = not _playing
		_play_btn.text = "Pause" if _playing else "Replay the formation"
		if _playing and step >= system.history.size():
			_at = 0.0)
	row.add_child(_play_btn)
	_time.custom_minimum_size.x = 220
	_time.size_flags_vertical = SIZE_SHRINK_CENTER
	_time.value_changed.connect(func(v):
		step = int(v)
		_at = v
		_view.queue_redraw())
	row.add_child(_time)
	return bar


func _right() -> Control:
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.x = 370
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var p := PanelContainer.new()
	p.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	p.add_child(v)
	_title_l.add_theme_font_size_override("font_size", 16)
	_title_l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(_title_l)
	v.add_child(_open)
	for b in [["Make its land", "res://evo/scenes/evo_terrain.tscn"]]:
		var btn := Button.new()
		btn.text = b[0]
		btn.tooltip_text = "Opens the other screen with this planet's matter, temperature, sea and gravity"
		btn.pressed.connect(func():
			System.chosen = system.planets[picked]
			get_tree().change_scene_to_file(b[1]))
		_open.add_child(btn)
	_facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_facts)
	v.add_child(_title("Is life possible?", 14))
	v.add_child(_checks)
	v.add_child(_title("Made of", 14))
	_made_of.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_made_of)
	return scroll


func _title(t: String, size_: int) -> Label:
	var l := _text(t)
	l.add_theme_font_size_override("font_size", size_)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	return l


func _text(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _clear(c: Control) -> void:
	for k in c.get_children():
		c.remove_child(k)
		k.queue_free()


# --- Content --------------------------------------------------------------------------------

func _show(s: RefCounted) -> void:
	system = s
	last = s.seed_value
	_seed.set_value_no_signal(s.seed_value)
	_seed.get_line_edit().text = str(s.seed_value)
	var st: Dictionary = s.star
	_status.text = ""
	_view.about = "The star: %.2f x the Sun's mass, %.2f x its light, %d K, %.1f billion years old (it lasts %.0f)" % [
			st.mass, st.light, st.temp, st.age, st.life]
	_time.max_value = s.history.size()
	_time.value = s.history.size()
	step = s.history.size()
	picked = 0
	for k in s.planets.size():                     # at first: one fit for life, if any
		if s.planets[k].livable():
			picked = k
			break
	pick(picked)


func pick(k: int) -> void:
	picked = k
	_view.queue_redraw()
	_show_table()
	var p = system.planets[k]
	_title_l.text = "Planet %d" % p.number
	_open.visible = not p.giant
	_facts.text = "%s, %.2f x Earth's mass, %.2f x its size\n" % ["A gas giant" if p.giant else "A rocky world", p.mass, p.radius]
	_facts.text += "Gravity: %.2f x Earth's\nLight: %.2f x Earth's\nTemperature: %d K (%d °C)" % [p.gravity, p.flux, p.temp, p.temp - 273.0]
	if not p.giant:
		_facts.text += ", %.0f K more in summer\nAir: %.2f bar, %.2f of them hold heat back\nSea: %.0f %% of its surface\n" % [p.season, p.pressure, p.warm, p.sea * 100.0]
		_facts.text += "Lost to space: %.1f %% of its atoms\nVolcanoes: one every %.0f years\n" % [p.lost * 100.0, p.volcano_years()]
	else:
		_facts.text += "\n"
	_facts.text += "Day: %s\nYear: %s, tilted by %d°" % ["always the same side to its star" if p.locked else "%.0f hours" % p.day,
			"%.0f days" % (p.year * 365.0) if p.year < 2.0 else "%.1f Earth years" % p.year, p.tilt]
	_clear(_checks)
	for c in p.checks():
		var l := _text(("✓  " if c[1] else "✗  ") + c[0] + (("\n      " + c[2]) if c[2] != "" else ""))
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.add_theme_color_override("font_color", EvoTheme.GOOD if c[1] else EvoTheme.BAD)
		_checks.add_child(l)
	var el: Array = p.chem.elements.duplicate()
	el.sort_custom(func(a, b): return a.share > b.share)
	var co: Array = p.chem.compounds.filter(func(c): return c.share > 0.0005)
	co.sort_custom(func(a, b): return a.share > b.share)
	_made_of.text = "Elements: %s\nCombined: %s" % [", ".join(el.map(func(x): return "%s %s %%" % [x.name, _num(x.share * 100.0)])),
			", ".join(co.map(func(x): return "%s %s %% (%s)" % [x.name, _num(x.share * 100.0), Chem.STATE_NAMES[p.chem.state(x, p.temp)]]))]


static func _num(x: float) -> String:
	return "%.0f" % x if x >= 10.0 else ("%.1f" % x if x >= 0.1 else "%.2f" % x)


func _show_table() -> void:
	_clear(_table)
	for t in ["", "distance (AU)", "mass", "gravity", "temperature", "air (bar)", "sea", "year (days)", "life"]:
		var l := _text(t)
		l.modulate = EvoTheme.DIM
		_table.add_child(l)
	for k in system.planets.size():
		var p = system.planets[k]
		var b := Button.new()
		b.text = "Planet %d" % p.number
		b.flat = k != picked
		b.pressed.connect(pick.bind(k))
		_table.add_child(b)
		var ok: bool = p.livable()
		for t in ["%.2f" % p.a, _num(p.mass), "%.2f" % p.gravity, "%d K" % p.temp, "–" if p.giant else "%.2f" % p.pressure,
				"–" if p.giant else "%.0f %%" % (p.sea * 100.0), "%.0f" % (p.year * 365.0), "possible" if ok else ("giant" if p.giant else "no")]:
			var l := _text(t)
			if ok:
				l.add_theme_color_override("font_color", EvoTheme.GOOD)
			_table.add_child(l)


## The star on the left, its planets by distance (each step right: the same times farther).
## Under each planet: what it is made of. Dashed: where each compound starts to be solid.
class SystemView extends Control:
	var screen: Control
	var about := ""
	var _hits: Array = []                         # [place, radius, planet]

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			for h in _hits:
				if e.position.distance_to(h[0]) < h[1] + 8.0:
					screen.pick(h[2])
					return

	func _draw() -> void:
		var s: RefCounted = screen.system
		if s == null:
			return
		_hits.clear()
		var font := get_theme_default_font()
		var mid := size.y * 0.47
		var from: float = System.INNER * sqrt(s.star.light) * 0.8
		var x_of := func(a: float) -> float: return 110.0 + (size.x - 150.0) * log(a / from) / log(System.OUTER * 1.3 / from)
		# The star: its colour by its temperature
		var hot := clampf(inverse_lerp(3800.0, 7500.0, s.star.temp), 0.0, 1.0)
		var sun := Color(1.0, 0.62, 0.35).lerp(Color(1.0, 0.95, 0.8), minf(hot * 2.0, 1.0)).lerp(Color(0.75, 0.85, 1.0), maxf(hot * 2.0 - 1.0, 0.0))
		for k in 5:
			draw_circle(Vector2(0, mid), 46.0 * s.star.radius + 26.0 - k * 6.0, Color(sun, 0.07), true, -1.0, true)
		draw_circle(Vector2(0, mid), 46.0 * s.star.radius, sun, true, -1.0, true)
		# Frost lines of the most common compounds
		var list: Array = range(s.chem.compounds.size()).filter(func(c): return s.chem.compounds[c].share > 0.01)
		list.sort_custom(func(a, b): return s.frost_line(s.chem.compounds[a]) < s.frost_line(s.chem.compounds[b]))
		draw_string(font, Vector2(110, 32), "Solid to the right of its line:", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.6))
		draw_string(font, Vector2(110, 12), about, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
		var row := 0
		for c in list:
			var x: float = x_of.call(s.frost_line(s.chem.compounds[c]))
			if x > size.x - 30.0:
				continue
			row += 1
			var y := 36.0 + 14.0 * (row % 4 + 1)
			if x < 112.0:
				draw_string(font, Vector2(112, y), "%s everywhere" % s.chem.compounds[c].name, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.75, 0.85, 1.0, 0.8))
				continue
			draw_dashed_line(Vector2(x, y + 3), Vector2(x, size.y - 40), Color(0.6, 0.75, 1.0, 0.25), 1.0, 5.0)
			draw_string(font, Vector2(x + 3, y), s.chem.compounds[c].name, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.75, 0.85, 1.0, 0.8))
		# Distances
		for a in [0.1, 0.3, 1.0, 3.0, 10.0, 30.0]:
			var x: float = x_of.call(a)
			if x > 100.0:
				draw_line(Vector2(x, size.y - 34), Vector2(x, size.y - 28), Color(1, 1, 1, 0.4))
				draw_string(font, Vector2(x - 40, size.y - 14), "%s AU, %d K" % [str(a), s.disc_temp(a)], HORIZONTAL_ALIGNMENT_CENTER, 90, 11, Color(1, 1, 1, 0.6))
		draw_line(Vector2(110, size.y - 31), Vector2(size.x - 20, size.y - 31), Color(1, 1, 1, 0.2))
		if screen.step < s.history.size():             # while they form
			for b in s.history[screen.step]:
				draw_circle(Vector2(x_of.call(b[0]), mid), _size(b[1], b[2] > 0.0, 0.0), Color(0.78, 0.7, 0.6) if b[2] == 0.0 else Color(0.85, 0.65, 0.45), true, -1.0, true)
			draw_string(font, Vector2(110, size.y - 44), "%d bodies" % s.history[screen.step].size(), HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
			return
		for k in s.planets.size():
			var p = s.planets[k]
			var at := Vector2(x_of.call(p.a), mid)
			var r := _size(p.mass, p.giant, p.radius)
			draw_circle(at, r, _color(p), true, -1.0, true)
			if p.livable():
				draw_arc(at, r + 5.0, 0, TAU, 48, EvoTheme.GOOD, 2.0, true)
			if k == screen.picked:
				draw_arc(at, r + 9.0, 0, TAU, 48, EvoTheme.ACCENT, 2.0, true)
			_hits.append([at, r, k])
			draw_string(font, at + Vector2(-30, -r - 14), str(p.number), HORIZONTAL_ALIGNMENT_CENTER, 60, 13)
			var y := mid + 62.0
			for e in p.chem.elements.size():
				var h: float = p.chem.elements[e].share * maxf(size.y - 44 - mid - 66.0, 20.0)
				draw_rect(Rect2(at.x - 7, y, 14, h), screen.COLORS[e])
				y += h
		for e in s.chem.elements.size():
			draw_string(font, Vector2(8 + (e % 3) * 28, size.y - 62 + (e / 3) * 16), "■ " + str(s.chem.elements[e].name), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, screen.COLORS[e])

	func _size(mass: float, giant: bool, radius: float) -> float:
		if radius > 0.0:
			return 7.0 * pow(radius, 0.65) + 3.0
		return 26.0 if giant else 2.0 + 7.0 * pow(mass, 0.22)

	func _color(p: RefCounted) -> Color:
		if p.giant:
			return Color(0.83, 0.66, 0.48)
		if p.temp > 700.0:
			return Color(0.75, 0.35, 0.22)
		var c := Color(0.66, 0.55, 0.45).lerp(Color(0.25, 0.48, 0.8), p.sea)
		var ice := 0.0
		for x in p.chem.compounds:
			if x.melts < 500.0 and p.temp < x.melts:
				ice += x.share
		return c.lerp(Color(0.88, 0.93, 0.98), clampf(1.0 - exp(-60.0 * ice), 0.0, 0.85))

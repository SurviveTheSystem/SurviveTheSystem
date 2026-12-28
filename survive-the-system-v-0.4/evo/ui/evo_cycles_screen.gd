extends Control
## Five of Earth's cycles on a small world (EvoCycles; scene evo_cycles.tscn, run it with F6): the
## land and the sea from the side, where each element is and what moves it, and tools to upset it.
## Nothing here touches the simulation.

const Cycles := preload("res://evo/core/evo_cycles.gd")
const INK := [Color("4c9bf5"), Color("c9d6df"), Color("e0659a"), Color("a398f0"), Color("dba21f")]     # per element
const LIMIT_INK := [Color("5fae5a"), Color("7fd1e8"), Color("e8703c"), Color("c9d6df"), Color("a398f0"), Color("dba21f"), Color("35507a")]
const LOOKS := ["Landscape", "What limits growth", "Growth", "Nitrogen ready to use", "Phosphorus ready to use", "Oxygen in the sea", "Dead matter"]
const TOOLS := ["Look", "Cut plants", "Burn plants", "Fertilise", "Volcano"]
const TOOL_HELP := ["Point at the map to see what is there", "The plants die there and rot", "The plants become CO₂ and ash", "Nitrogen from the air and phosphorus from the rock, on land or in the sea",
		"Old carbon from the rock becomes CO₂"]
const SPEEDS := [["1 year per second", 1.0], ["5 years per second", 5.0], ["As fast as it goes", 1000.0]]
const BUSY := 24.0                             # ms per image for the world
const BRUSH := 4                               # columns on each side of the mouse
const LINES := [["CO₂", Color("c9d6df")], ["Oxygen", Color("e0659a")], ["Temperature", Color("e8703c")], ["Life on land", Color("5fae5a")], ["Life in the sea", Color("2bb5a5")]]
const TOP := 420.0                             # m shown over the sea, and under it
const BOTTOM := -210.0
const BOXES := [Vector2(0.5, 0.1), Vector2(0.84, 0.62), Vector2(0.16, 0.62), Vector2(0.5, 0.42), Vector2(0.5, 0.9)]     # air, water, soil, life, rock

var world: RefCounted
var element := 1
var _seed := SpinBox.new()
var _play := Button.new()
var _speed := OptionButton.new()
var _look := OptionButton.new()
var _tool := OptionButton.new()
var _tool_text := Label.new()
var _said := Label.new()
var _hover := Label.new()
var _legend := HFlowContainer.new()
var _map := Control.new()
var _graph := Control.new()
var _wheel := Control.new()                     # the cycle: five boxes and arrows
var _list := GridContainer.new()
var _rows: Array = []                           # labels of the list: way, why, how much
var _tabs: Array[Button] = []
var _about := Label.new()
var _values: Array[Label] = []
var _rules := {}
var _alive := CheckBox.new()
var _owed := 0.0                                # years to run
var _was := PackedFloat64Array()
var _was_at := 0.0
var _rate := PackedFloat64Array()               # per m² and year, evened out
var _history: Array[PackedFloat64Array] = []
var _every := 1.0                               # years between two points
var _painted := -1                              # column the tool was last used on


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
	page.add_child(_middle())
	page.add_child(_right())
	_new_world()


func _left() -> Control:
	var v := _panel(250)
	v.add_child(_title("World"))
	var row := _row(v, "Land number", "Each number is another land")
	_seed.min_value = 1
	_seed.max_value = 99999
	_seed.value_changed.connect(func(_v): _new_world())
	row.add_child(_seed)
	var again := Button.new()
	again.text = "Start again"
	again.pressed.connect(_new_world)
	v.add_child(again)
	for r in [["sun", "Warmth, °C", 0, 40, 15, 1, "Mean temperature with today's CO₂"],
			["rain", "Rain", 0.2, 3, 1, 0.1, "1: as on Earth"],
			["rock_speed", "Rock speed, ×", 0, 500, 20, 1, "How much faster than on Earth rock wears down, rises and gets buried. 0: the slow cycles stop"]]:
		row = _row(v, r[1], r[6])
		var s := SpinBox.new()
		s.step = r[5]
		s.min_value = r[2]
		s.max_value = r[3]
		s.value = r[4]
		s.value_changed.connect(func(x): world.set(r[0], x))
		row.add_child(s)
		_rules[r[0]] = s
	_alive.text = "Life grows"
	_alive.button_pressed = true
	_alive.tooltip_text = "Off: nothing grows any more, and what lives dies. See which cycles stop"
	_alive.toggled.connect(func(on): world.alive = on)
	v.add_child(_alive)
	v.add_child(HSeparator.new())
	_play.toggle_mode = true
	_play.button_pressed = true
	_play.text = "Pause"
	_play.toggled.connect(func(on): _play.text = "Pause" if on else "Go on")
	v.add_child(_play)
	for s in SPEEDS:
		_speed.add_item(s[0])
	_speed.select(1)
	v.add_child(_speed)
	v.add_child(HSeparator.new())
	v.add_child(_title("Upset it"))
	for t in TOOLS:
		_tool.add_item(t)
	_tool.item_selected.connect(func(k): _tool_text.text = TOOL_HELP[k] + (". Click or drag on the map." if k > 0 else ""))
	v.add_child(_tool)
	_tool_text.text = TOOL_HELP[0]
	_tool_text.modulate = EvoTheme.DIM
	_tool_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_tool_text)
	var all := Button.new()
	all.text = "On all the land"
	all.pressed.connect(func():
		for x in Cycles.WIDE:
			if world.depth[x] == 0.0 and _tool.selected != 4 or _tool.selected == 4 and x % 16 == 0:
				_use(x))
	v.add_child(all)
	v.add_child(HSeparator.new())
	_said.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_said)
	return v.get_parent().get_parent()


func _middle() -> Control:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = SIZE_EXPAND_FILL
	v.size_flags_stretch_ratio = 1.7
	var row := HBoxContainer.new()
	v.add_child(row)
	row.add_child(_text("Show"))
	for l in LOOKS:
		_look.add_item(l)
	_look.item_selected.connect(func(_k): _show_legend())
	row.add_child(_look)
	_legend.add_theme_constant_override("h_separation", 12)
	v.add_child(_legend)
	_map.size_flags_vertical = SIZE_EXPAND_FILL
	_map.size_flags_stretch_ratio = 2.2
	_map.clip_contents = true
	_map.draw.connect(_draw_map)
	_map.gui_input.connect(_on_map)
	v.add_child(_map)
	_hover.custom_minimum_size.y = 90
	_hover.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_hover)
	var vals := HFlowContainer.new()
	vals.add_theme_constant_override("h_separation", 18)
	v.add_child(vals)
	for l in LINES:
		var t := _text("")
		t.add_theme_color_override("font_color", l[1])
		vals.add_child(t)
		_values.append(t)
	_graph.size_flags_vertical = SIZE_EXPAND_FILL
	_graph.clip_contents = true
	_graph.tooltip_text = "Since the start. Each line goes from 0 to its own highest value"
	_graph.draw.connect(_draw_graph)
	v.add_child(_graph)
	return v


func _right() -> Control:
	var v := _panel(430)
	v.add_child(_title("Where it is, and what moves it"))
	var row := HBoxContainer.new()
	v.add_child(row)
	for e in 5:
		var b := Button.new()
		b.text = Cycles.ELEMENTS[e]
		b.toggle_mode = true
		b.add_theme_color_override("font_color", INK[e])
		b.add_theme_color_override("font_pressed_color", INK[e])
		b.pressed.connect(show_element.bind(e))
		row.add_child(b)
		_tabs.append(b)
	_about.modulate = EvoTheme.DIM
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_about)
	_wheel.custom_minimum_size.y = 330
	_wheel.draw.connect(_draw_wheel)
	v.add_child(_wheel)
	_list.columns = 3
	_list.add_theme_constant_override("h_separation", 14)
	_list.add_theme_constant_override("v_separation", 0)
	v.add_child(_list)
	for k in 18:
		var three: Array[Label] = []
		for c in 3:
			var l := _text("")
			if c == 1:
				l.size_flags_horizontal = SIZE_EXPAND_FILL
			elif c == 2:
				l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			_list.add_child(l)
			three.append(l)
		_rows.append(three)
	return v.get_parent().get_parent()


func show_element(e: int) -> void:
	element = e
	for k in 5:
		_tabs[k].set_pressed_no_signal(k == e)
	_about.text = ["Fast: a few days in the air. In mm over the whole world.",
			"Fast through life, slow through rock. In mol per m².",
			"Made by plants, used by breathing, rot and fire. What CO₂ holds isn't drawn. In mol per m².",
			"Plenty in the air, but only a few living things can take it from there. In mol per m².",
			"No gas: once in the sea, it only comes back when the ground rises. In mol per m²."][e]
	_show_flows()


func _new_world() -> void:
	world = Cycles.new(int(_seed.value))
	for k in _rules:
		world.set(k, _rules[k].value)
	world.alive = _alive.button_pressed
	_history.clear()
	_every = 1.0
	_owed = 0.0
	_was = world.flows.duplicate()
	_was_at = 0.0
	_rate.resize(125)
	_rate.fill(0.0)
	_note()
	show_element(element)
	_show_legend()


func _process(d: float) -> void:
	if _play.button_pressed:
		_owed = minf(_owed + SPEEDS[_speed.selected][1] * d, 50.0)
		var from := Time.get_ticks_usec()
		while _owed >= Cycles.DT and Time.get_ticks_usec() - from < BUSY * 1000.0:
			world.step()
			_owed -= Cycles.DT
			if world.steps % 20 == 0:
				_measure()
		if _owed > 1.0:                                # (it can't follow: no debt)
			_owed = 0.0
	_map.queue_redraw()
	_say()


## Once a year: what moved, evened out over about ten years.
func _measure() -> void:
	var span: float = (world.years - _was_at) * Cycles.WIDE
	for k in 125:
		var v: float = (world.flows[k] - _was[k]) / span
		_rate[k] = v if _was_at == 0.0 else lerpf(_rate[k], v, 0.1)
	_was = world.flows.duplicate()
	_was_at = world.years
	if world.years >= _history.size() * _every:
		_note()
	_show_flows()


func _note() -> void:
	var l: Array = world.living()
	_history.append(PackedFloat64Array([world.ppm(), world.oxygen(), world.temperature(), l[0], l[1]]))
	if _history.size() > 800:                         # (half as many, twice as far apart)
		var thin: Array[PackedFloat64Array] = []
		for k in range(0, _history.size(), 2):
			thin.append(_history[k])
		_history = thin
		_every *= 2.0
	_graph.queue_redraw()


# --- The map --------------------------------------------------------------------------------

func _y(m: float) -> float:
	return _map.size.y * (TOP - m) / (TOP - BOTTOM)


func _draw_map() -> void:
	var z := _map.size
	var hot := clampf((world.ppm() - 280.0) / 800.0, 0.0, 1.0)
	_map.draw_rect(Rect2(Vector2.ZERO, z), Color("20354d").lerp(Color("5a3f33"), hot))
	var wide := z.x / Cycles.WIDE
	var look := _look.selected
	for x in Cycles.WIDE:
		var left := x * wide
		var top := _y(world.ground[x])
		var deep: float = world.depth[x]
		_map.draw_rect(Rect2(left, top, wide + 1.0, z.y - top), Color("5b5148").lerp(Color("3a332e"), 0.5 + 0.5 * sin(world.home[x] * 0.05)))
		var ink := _ink(x, look)
		if deep > 0.0:
			var sea := _y(world.level)
			var c := ink
			if look == 0:
				var air: float = clampf(world.sea_o[x] / deep / 0.2, 0.0, 1.0)
				c = Color("3a2140").lerp(Color("2a64a8"), air).lerp(Color("3fa35c"), clampf(world.life_c[x] / 5.0, 0.0, 0.8) * (0.3 + 0.7 * air))
			_map.draw_rect(Rect2(left, sea, wide + 1.0, maxf(top - sea, 2.0)), c)
			continue
		var soil := 3.0 + minf(world.dead_c[x] / 25.0, 16.0)
		_map.draw_rect(Rect2(left, top, wide + 1.0, soil), Color("4a3320").lerp(Color("2f6b3a"), 0.3) if look == 0 else ink)
		var tall := minf(sqrt(world.life_c[x]) * 2.6, 60.0)      # (much larger than real, or one wouldn't see them)
		if tall > 3.0:
			var mid := left + wide * 0.5
			var green := (Color("6fae4e") if x % 2 == 0 else Color("58963f")) if look == 0 else ink
			_map.draw_line(Vector2(mid, top), Vector2(mid, top - tall), Color("6d4c33"), maxf(wide * 0.2, 1.0))
			_map.draw_colored_polygon(PackedVector2Array([Vector2(mid - wide * 0.75, top - tall * 0.25), Vector2(mid, top - tall), Vector2(mid + wide * 0.75, top - tall * 0.25)]), green)
	var at := _column()
	if at >= 0:
		var r := BRUSH if _tool.selected in [1, 2, 3] else 0
		_map.draw_rect(Rect2((at - r) * wide, 0, (2 * r + 1) * wide, z.y), Color(1, 1, 1, 0.08))


func _ink(x: int, look: int) -> Color:
	var deep: float = world.depth[x]
	match look:
		1: return LIMIT_INK[world.limit[x]]
		2: return _ramp(world.growth[x] / 60.0)
		3: return _ramp(world.free_n[x] / (deep * 0.03 if deep > 0.0 else 2.0))
		4: return _ramp(world.free_p[x] / (deep * 0.004 if deep > 0.0 else 0.2))
		5: return _ramp(world.sea_o[x] / deep / 0.28) if deep > 0.0 else Color("4a4038")
		6: return _ramp(world.dead_c[x] / (20.0 if deep > 0.0 else 500.0))
	return Color.WHITE


static func _ramp(v: float) -> Color:
	v = clampf(v, 0.0, 1.0) * 2.0
	return Color("1b2440").lerp(Color("b0486a"), v) if v < 1.0 else Color("b0486a").lerp(Color("ffe39a"), v - 1.0)


func _show_legend() -> void:
	for c in _legend.get_children():
		_legend.remove_child(c)
		c.queue_free()
	var list: Array = []
	if _look.selected == 0:
		list = [["plankton", Color("3fa35c")], ["sea without oxygen", Color("7a4a86")]]
	elif _look.selected == 1:
		for k in Cycles.LIMITS.size():
			list.append([["nothing", "temperature", "dry", "CO₂", "nitrogen", "phosphorus", "deep: dark"][k], LIMIT_INK[k].lightened(0.2)])
	else:
		list = [["little", Color("6a78a8")], ["some", _ramp(0.5)], ["much", _ramp(1.0)]]
	for l in list:
		var t := _text("■ " + l[0])
		t.add_theme_color_override("font_color", l[1])
		_legend.add_child(t)


func _column() -> int:
	var p := _map.get_local_mouse_position()
	return int(p.x / _map.size.x * Cycles.WIDE) if Rect2(Vector2.ZERO, _map.size).has_point(p) else -1


func _on_map(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		_painted = -1
		if e.pressed:
			_paint()
	elif e is InputEventMouseMotion and e.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_paint()


func _paint() -> void:
	var at := _column()
	if at < 0 or _tool.selected == 0 or (_painted >= 0 and absi(at - _painted) <= BRUSH * 2):
		return
	_painted = at
	if _tool.selected == 4:
		_use(at)
		return
	for k in range(at - BRUSH, at + BRUSH + 1):
		_use(posmod(k, Cycles.WIDE))


func _use(x: int) -> void:
	match _tool.selected:
		1: world.cut(x)
		2: world.burn(x)
		3: world.fertilise(x)
		4: world.volcano(x)


func _say() -> void:
	_said.text = "Year %d\n%s" % [world.years, "Nothing is lost: only moved."]
	var l: Array = world.living()
	for k in 5:
		_values[k].text = ["CO₂ %d ppm" % world.ppm(), "Oxygen %.1f %%" % world.oxygen(), "%.1f °C" % world.temperature(),
				"Life on land %d" % l[0], "Life in the sea %.1f" % l[1]][k]
	var x := _column()
	if x < 0:
		_hover.text = "Point at the map to see what is there."
		return
	var deep: float = world.depth[x]
	_hover.text = "%s   Growth: %.0f mol of carbon per year, limited by %s.\nAlive %.1f, dead %.1f mol of carbon.   Ready to use: nitrogen %.2f, phosphorus %.3f mol.%s" % [
			"Sea, %d m deep." % deep if deep > 0.0 else "Land, %d m high." % (world.ground[x] - world.level), world.growth[x], Cycles.LIMITS[world.limit[x]],
			world.life_c[x], world.dead_c[x], world.free_n[x], world.free_p[x],
			"   Oxygen: %d %% of what the water can hold." % (100.0 * world.sea_o[x] / deep / 0.25) if deep > 0.0 else "   Water in the soil: %d mm." % (world.wet[x] * 1000.0)]


# --- The cycle ------------------------------------------------------------------------------

## The arrows and the list, the largest first. (In the sea, rot and breathing stay in the water: not shown.)
func _show_flows() -> void:
	_wheel.queue_redraw()
	var ways := _ways()
	var by := 1000.0 if element == Cycles.WATER else 1.0
	for k in _rows.size():
		var on := k < ways.size()
		for c in 3:
			_rows[k][c].visible = on
		if on:
			var w: Array = ways[k]
			_rows[k][0].text = "%s → %s" % [Cycles.PLACES[w[1]], Cycles.PLACES[w[2]]]
			_rows[k][1].text = Cycles.WHY.get([element, w[1], w[2]], "")
			_rows[k][1].modulate = EvoTheme.DIM
			_rows[k][2].text = _amount(w[0] * by) + " / year"


func _ways() -> Array:
	var out: Array = []
	for f in 5:
		for t in 5:
			var v := _rate[element * 25 + f * 5 + t]
			if f != t and v > 1.0e-7:
				out.append([v, f, t])
	out.sort_custom(func(a, b): return a[0] > b[0])
	return out


static func _amount(v: float) -> String:
	return "%d" % v if v >= 100.0 else ("%.1f" % v if v >= 10.0 else ("%.2f" % v if v >= 0.1 else ("%.4f" % v if v >= 0.0001 else ("0" if v == 0.0 else "< 0.0001"))))


func _draw_wheel() -> void:
	var z := _wheel.size
	var box := Vector2(104, 46)
	var ways := _ways()
	var ink: Color = INK[element]
	for w in ways:
		var a: Vector2 = BOXES[w[1]] * z
		var b: Vector2 = BOXES[w[2]] * z
		var dir := (b - a).normalized()
		var aside := Vector2(-dir.y, dir.x) * 8.0          # (the way back beside it)
		if (w[1] == Cycles.AIR and w[2] == Cycles.ROCK) or (w[1] == Cycles.ROCK and w[2] == Cycles.AIR):
			aside *= 9.0                                   # (around life, not through it)
		a = a + aside + dir * _edge(dir, box)
		b = b + aside - dir * (_edge(dir, box) + 4.0)
		var part: float = clampf(1.0 + log(w[0] / ways[0][0]) / log(10.0) / 4.0, 0.0, 1.0)      # (4 powers of ten)
		var thick := 1.0 + 7.0 * part
		var c := Color(ink, 0.35 + 0.6 * part)
		var head := 6.0 + thick
		_wheel.draw_line(a, b - dir * head, c, thick, true)
		var side := Vector2(-dir.y, dir.x) * head * 0.6
		_wheel.draw_colored_polygon(PackedVector2Array([b, b - dir * head + side, b - dir * head - side]), c)
	var s: PackedFloat64Array = world.stores()
	var all := 0.0
	for p in 5:
		all += s[element * 5 + p]
	var font := get_theme_default_font()
	for p in 5:
		var v := s[element * 5 + p]
		var r := Rect2(BOXES[p] * z - box * 0.5, box)
		_wheel.draw_rect(r, Color(0.13, 0.155, 0.18))
		_wheel.draw_rect(r, Color(ink, 0.8 if v > 0.0 else 0.2), false, 1.5)
		_wheel.draw_string(font, r.position + Vector2(0, 19), Cycles.PLACES[p], HORIZONTAL_ALIGNMENT_CENTER, box.x, 14, Color(1, 1, 1, 1.0 if v > 0.0 else 0.4))
		var part := 100.0 * v / all
		_wheel.draw_string(font, r.position + Vector2(0, 38), "–" if v <= 0.0 else "%s (%s %%)" % [_amount(v / Cycles.WIDE * (1000.0 if element == Cycles.WATER else 1.0)), "< 1" if part < 1.0 else "%d" % part],
				HORIZONTAL_ALIGNMENT_CENTER, box.x, 12, Color(1, 1, 1, 0.75 if v > 0.0 else 0.3))


## From the middle of a box to its edge, this way.
static func _edge(dir: Vector2, box: Vector2) -> float:
	return minf(box.x * 0.5 / maxf(absf(dir.x), 0.001), box.y * 0.5 / maxf(absf(dir.y), 0.001))


func _draw_graph() -> void:
	var z := _graph.size
	_graph.draw_rect(Rect2(Vector2.ZERO, z), Color(1, 1, 1, 0.03))
	if _history.size() < 2:
		return
	for k in LINES.size():
		var top := 0.001
		for h in _history:
			top = maxf(top, h[k])
		var line := PackedVector2Array()
		for i in _history.size():
			line.append(Vector2(z.x * i / (_history.size() - 1), z.y * (1.0 - 0.95 * clampf(_history[i][k] / top, 0.0, 1.0))))
		_graph.draw_polyline(line, LINES[k][1], 1.5, true)


# --- Pieces ---------------------------------------------------------------------------------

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


func _row(to: Control, t: String, help: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var l := _text(t)
	l.size_flags_horizontal = SIZE_EXPAND_FILL
	l.tooltip_text = help
	l.mouse_filter = MOUSE_FILTER_STOP
	row.add_child(l)
	to.add_child(row)
	return row


func _text(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _title(t: String) -> Label:
	var l := _text(t)
	l.add_theme_font_size_override("font_size", 16)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	return l

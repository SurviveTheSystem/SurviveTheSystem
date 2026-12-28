extends VBoxContainer
## The workbench (EvoBench) on the chemistry screen: put compounds in a box, heat it, close it
## or leave it open, and see what reacts.

const Bench := preload("res://evo/core/evo_bench.gd")
const STATE_COLORS := [Color("b08d6a"), Color("4c9bf5"), Color("c9d6df")]   # (as on the screen)
const SPEEDS := [["Pause", 0.0, 0.05], ["Real time", 1.0, 0.05], ["10 x faster", 10.0, 0.1], ["60 x faster", 60.0, 0.3]]   # s per second, s per step
const BUDGET := 10000                          # µs of simulation per frame
const SEEN := 0.0005                           # kg: less isn't listed
const POINTS := 600                            # of the curve, at most

var bench: RefCounted

var _pick := OptionButton.new()
var _kg := SpinBox.new()
var _lit := CheckButton.new()
var _heat := HSlider.new()
var _heat_label := Label.new()
var _open := CheckButton.new()
var _speed := OptionButton.new()
var _facts := Label.new()
var _curve := Curve_.new()
var _rows := VBoxContainer.new()
var _now := Label.new()
var _lines := {}                               # compound -> its row
var _done := {}                                # reaction -> mol since the last refresh
var _done_t := 0.0
var _owed := 0.0
var _wait := 0.0
var _gap := 0.5                                # s between two points of the curve
var _next := 0.0


func _init() -> void:
	name = "Workbench"
	add_theme_constant_override("separation", 8)
	var row := _row()
	row.add_child(_text("Put in"))
	_pick.custom_minimum_size.x = 130
	row.add_child(_pick)
	_kg.min_value = 0.1
	_kg.max_value = 50.0
	_kg.step = 0.1
	_kg.value = 1.0
	_kg.suffix = "kg"
	row.add_child(_kg)
	row.add_child(_button("Put in", "", func(): put(_pick.get_selected_id(), _kg.value)))
	var gap := Control.new()
	gap.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(gap)
	for s in SPEEDS:
		_speed.add_item(s[0])
	_speed.select(1)
	row.add_child(_speed)
	row.add_child(_button("Empty the box", "Starts over, with only the planet's air", func(): start(bench.chem)))
	row = _row()
	_lit.text = "Oven"
	_lit.tooltip_text = "On: the walls are held at this temperature. Off: the box cools by itself"
	_lit.toggled.connect(func(_on): _set_oven())
	row.add_child(_lit)
	_heat.min_value = 200
	_heat.max_value = 2500
	_heat.step = 50
	_heat.value = 1000
	_heat.size_flags_horizontal = SIZE_EXPAND_FILL
	_heat.size_flags_vertical = SIZE_SHRINK_CENTER
	_heat.value_changed.connect(func(_v): _set_oven())
	row.add_child(_heat)
	_heat_label.custom_minimum_size.x = 60
	row.add_child(_heat_label)
	_open.text = "Open to the air"
	_open.tooltip_text = "Open: fresh air comes in and gases leave. Closed: everything stays in"
	_open.button_pressed = true
	_open.toggled.connect(func(on): bench.open = on)
	row.add_child(_open)
	_facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_facts)
	add_child(_curve)
	var both := HBoxContainer.new()
	both.size_flags_vertical = SIZE_EXPAND_FILL
	both.add_theme_constant_override("separation", 14)
	add_child(both)
	var c := _list(both, "In the box")
	_rows.size_flags_horizontal = SIZE_EXPAND_FILL
	c.add_child(_rows)
	c = _list(both, "Reacting now")
	_now.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_now.size_flags_horizontal = SIZE_EXPAND_FILL
	c.add_child(_now)


func _row() -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 8)
	add_child(r)
	return r


func _text(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _button(t: String, tip: String, f: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.pressed.connect(f)
	return b


func _list(to: Control, title: String) -> ScrollContainer:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = SIZE_EXPAND_FILL
	to.add_child(v)
	var l := _text(title)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(l)
	var s := ScrollContainer.new()
	s.size_flags_vertical = SIZE_EXPAND_FILL
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(s)
	return s


## An empty box, for this chemistry.
func start(chem: RefCounted) -> void:
	var same: bool = bench != null and bench.chem == chem
	bench = Bench.new()
	bench.setup(chem)
	bench.open = _open.button_pressed
	if not same:
		_lit.set_pressed_no_signal(false)
		_pick.clear()
		for i in chem.compounds.size():
			_pick.add_item(chem.compounds[i].name, i)
	for i in _lines:
		_lines[i].queue_free()
	_lines.clear()
	_done.clear()
	_done_t = 0.0
	_owed = 0.0
	_gap = 0.5
	_next = 0.0
	_curve.points.clear()
	_set_oven()
	_note()
	_refresh()


func put(i: int, kg: float) -> void:
	bench.add(i, kg)
	_pick.select(_pick.get_item_index(i))
	_refresh()


func select(i: int) -> void:
	_pick.select(_pick.get_item_index(i))


func _set_oven() -> void:
	bench.oven = _heat.value if _lit.button_pressed else 0.0
	_heat_label.text = "%d K" % _heat.value
	_curve.walls = bench.oven
	_curve.queue_redraw()


func _process(d: float) -> void:
	if bench == null or not is_visible_in_tree():
		return
	var s: Array = SPEEDS[_speed.selected]
	_owed = minf(_owed + d * s[1], s[1] * 0.25)      # (too slow: it runs late, not in jumps)
	var t0 := Time.get_ticks_usec()
	while _owed >= s[2] and s[1] > 0.0 and Time.get_ticks_usec() - t0 < BUDGET:
		_owed -= s[2]
		bench.step(s[2])
		for k in bench.going:
			_done[k] = _done.get(k, 0.0) + bench.going[k] * s[2]
		_done_t += s[2]
		if bench.time >= _next:
			_note()
	_wait -= d
	if _wait <= 0.0:
		_wait = 0.25
		_refresh()


func _note() -> void:
	_curve.points.append(Vector2(bench.time, bench.temp))
	if _curve.points.size() > POINTS:             # half as many, twice as far apart
		var half := PackedVector2Array()
		for k in range(0, _curve.points.size(), 2):
			half.append(_curve.points[k])
		_curve.points = half
		_gap *= 2.0
	_next = bench.time + _gap


func _refresh() -> void:
	var c: RefCounted = bench.chem
	_facts.text = "%d K  ·  %.2f bar  ·  %s  ·  reactions gave %s in all" % [bench.temp, bench.pressure(),
			_clock(bench.time), _heat_text(bench.made_heat)]
	_curve.queue_redraw()
	# What is in it: a row each, kept as long as there is some (or its button couldn't be clicked)
	for i in c.compounds.size():
		var kg: float = bench.kg(i)
		if kg < SEEN:
			if _lines.has(i):
				_lines[i].queue_free()
				_lines.erase(i)
			continue
		if not _lines.has(i):
			_lines[i] = _line(i)
			_rows.add_child(_lines[i])
		var st: int = 2 if bench.gas(i) > 0.5 * bench.n[i] else (1 if bench.liquid(i) > 0.5 else 0)
		var row: HBoxContainer = _lines[i]
		row.get_child(0).color = STATE_COLORS[st]
		row.get_child(2).text = "melting" if i == bench.melting and st != 2 else \
				("boiling" if st == 1 and bench.temp > c.compounds[i].boils - 3.0 else c.STATE_NAMES[st])
		row.get_child(3).text = "%.3f kg" % kg if kg < 1.0 else "%.2f kg" % kg
	# What reacts: the ones that move the most atoms
	if _done_t > 0.0:
		var list: Array = []
		for k in _done:
			var r: Dictionary = c.reactions[k]
			var x: float = _done[k] / _done_t
			if absf(x) * r.size > 1e-4:
				list.append([absf(x) * r.size, k, x])
		list.sort_custom(func(a, b): return a[0] > b[0])
		var out := ""
		for l in list.slice(0, 6):
			var r: Dictionary = c.reactions[l[1]]
			out += "%s\n      %s %s per second\n" % [c.equation(r, l[2] < 0.0),
					"gives" if l[2] > 0.0 else "takes", _heat_text(absf(l[2]) * r.gives)]
		_now.text = out if out != "" else "Nothing. Heat it, or put something else in."
	_done.clear()
	_done_t = 0.0


func _line(i: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	var dot := ColorRect.new()
	dot.custom_minimum_size = Vector2(10, 10)
	dot.size_flags_vertical = SIZE_SHRINK_CENTER
	row.add_child(dot)
	for w in [90, 60, 80]:
		var l := _text("")
		l.custom_minimum_size.x = w
		row.add_child(l)
	row.get_child(1).text = bench.chem.compounds[i].name
	row.add_child(_button("Take out", "", func():
		bench.add(i, -1e9)
		_refresh()))
	return row


static func _heat_text(kj: float) -> String:
	return "%.1f MJ" % (kj / 1000.0) if absf(kj) >= 1000.0 else ("%d kJ" % kj if absf(kj) >= 10.0 else "%.1f kJ" % kj)


static func _clock(t: float) -> String:
	return "%d s" % t if t < 120.0 else "%d min %02d s" % [int(t / 60.0), int(t) % 60]


## The box's temperature over time; dashed: the oven's.
class Curve_ extends Control:
	const LINE := Color("3987e5")
	const LEFT := 46.0
	var points := PackedVector2Array()            # s, K
	var walls := 0.0
	var _mouse := -1.0

	func _init() -> void:
		custom_minimum_size.y = 150

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseMotion:
			_mouse = e.position.x
			queue_redraw()

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_EXIT:
			_mouse = -1.0
			queue_redraw()

	func _draw() -> void:
		if points.is_empty():
			return
		var font := get_theme_default_font()
		var box := Rect2(LEFT, 20, size.x - LEFT - 12, size.y - 40)
		var top := walls
		for p in points:
			top = maxf(top, p.y)
		var step := 100.0                          # (between two lines: 3 to 5 of them)
		for s in [100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0]:
			step = s
			if top / s <= 5.0:
				break
		top = ceilf(top / step) * step
		var end := maxf(points[-1].x, 10.0)
		draw_string(font, Vector2(0, 12), "Temperature in the box (K)", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, EvoTheme.DIM)
		var y := 0.0
		while y <= top + 1.0:
			var h := box.end.y - y / top * box.size.y
			draw_line(Vector2(box.position.x, h), Vector2(box.end.x, h), Color(1, 1, 1, 0.08), 1.0)
			draw_string(font, Vector2(0, h + 4), "%d" % y, HORIZONTAL_ALIGNMENT_RIGHT, LEFT - 8, 11, EvoTheme.DIM)
			y += step
		draw_string(font, Vector2(box.position.x, size.y - 4), "0 s", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, EvoTheme.DIM)
		draw_string(font, Vector2(box.end.x - 100, size.y - 4), "%d s" % end, HORIZONTAL_ALIGNMENT_RIGHT, 100, 11, EvoTheme.DIM)
		if walls > 0.0:
			var h := box.end.y - walls / top * box.size.y
			draw_dashed_line(Vector2(box.position.x, h), Vector2(box.end.x, h), Color(1, 1, 1, 0.45), 1.0, 5.0)
			draw_string(font, Vector2(box.position.x + 4, h - 4), "oven", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, EvoTheme.DIM)
		var at := func(p: Vector2) -> Vector2:
			return Vector2(box.position.x + p.x / end * box.size.x, box.end.y - p.y / top * box.size.y)
		var line := PackedVector2Array()
		for p in points:
			line.append(at.call(p))
		if line.size() > 1:
			draw_polyline(line, LINE, 2.0, true)
		if _mouse >= box.position.x and _mouse <= box.end.x:
			var best := 0
			for k in line.size():
				if absf(line[k].x - _mouse) < absf(line[best].x - _mouse):
					best = k
			var q := line[best]
			draw_line(Vector2(q.x, box.position.y), Vector2(q.x, box.end.y), Color(1, 1, 1, 0.3), 1.0)
			draw_circle(q, 4.0, LINE, true, -1.0, true)
			draw_string(font, Vector2(box.end.x - 200, 12), "%d K at %d s" % [points[best].y, points[best].x],
					HORIZONTAL_ALIGNMENT_RIGHT, 200, 12, Color.WHITE)

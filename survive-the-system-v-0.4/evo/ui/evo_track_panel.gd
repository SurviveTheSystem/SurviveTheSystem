extends PanelContainer
## Is the planet well? Follows a running 3D planet (EvoPlanetView): a few checks, where the element of
## the cycle picked is and how that changes, and the cycle itself (EvoLoopsPanel) with its real numbers.
## The terrain editor shows it while its world runs.

const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const Loops := preload("res://evo/ui/evo_loops_panel.gd")
const MatterPanel := preload("res://evo/ui/evo_matter_panel.gd")
const PLACES := ["Air", "Water", "Ground", "Dead matter", "Plants"]
const FROM := [4, 0, 1, 2, 3]                  # per place: its part of EvoPlanetRulesGpu.tally
const TIPS := ["The gases, and what floats in the air", "Sea, rivers and rain on the ground, with what is in it", "The blocks, with the water in them", "What lies on the ground and rots", "What lives"]
const WORKS := "Does it work?"
const EVERY := 1.0                             # seconds between two counts
const KEEP := 400                              # points of a line, then every second one goes
const SETTLED := 2000                          # steps
const LONG := 6000                             # by then the slowest cycles have started, with a small sea too
const TURNS := 0.5                             # a cycle turns well: the smaller way is this part of the other
const STUCK := 0.05                            # below: it doesn't come back

signal map(e: int)                             # colour the ground by this element, -1: no

var view: Node3D = null                        # EvoPlanetView
var steps := PackedInt32Array()
var past: Array = []                           # per point: per place, atoms per element
var loops := Loops.new()

var _start := PackedInt64Array()               # atoms of each element at the first count
var _given := PackedInt64Array()               # those put in by hand since, less those taken out
var _edited := 0                               # view.edited at the last count
var _gases := {}                               # slot -> SpinBox
var _wait := 0.0
var _gpu: RefCounted = null                    # the planet being followed
var _air_at := -1
var _tabs := TabContainer.new()
var _checks: Array[Label] = []
var _good := [0, 0, 0, 0, 0]                   # of each check: 1 yes, 0 not known yet, -1 no
var _graph := Control.new()
var _totals := GridContainer.new()
var _name := Label.new()
var _on_map := CheckBox.new()
var _here := Label.new()


func _ready() -> void:
	add_child(_tabs)
	_tabs.focus_mode = FOCUS_NONE
	var v := VBoxContainer.new()
	v.name = "Elements and cycles"
	v.add_theme_constant_override("separation", 5)
	_tabs.add_child(v)
	var works := VBoxContainer.new()
	works.name = WORKS
	works.add_theme_constant_override("separation", 10)
	_tabs.add_child(works)
	_tabs.add_child(_air_tab())
	for k in 5:
		var l := Label.new()
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 380
		l.mouse_filter = MOUSE_FILTER_PASS
		l.tooltip_text = ["Counted again every second, everywhere on the planet: nothing may be lost or made",
				"Simple plants, sown at the start: without life most cycles stand still",
				"Oxygen: plants make it. 100 % = a healthy planet",
				"A cycle turns well when at least half of what goes one way comes back. Slow: less than that, common for nitrogen in a young soil: it takes about 10,000 steps. Red: next to nothing comes back. Silicon (rock) isn't counted: its two ways have no common unit",
				"The carbon gas in the air keeps the warmth in: twice as much, %.0f degrees more. Too cold: the sea freezes, until volcanoes bring enough gas. Too hot: it boils away" % Stuff.WARMTH][k]
		works.add_child(l)
		_checks.append(l)
	_title(v, "In the whole planet")
	_totals.columns = 10
	_totals.tooltip_text = "Atoms of each element: ground, water, air, dead matter and plants together. It must not change"
	_totals.mouse_filter = MOUSE_FILTER_PASS
	for k in Stuff.EARTH.size():
		var l := Label.new()
		l.text = Stuff.EARTH[k][0]
		l.modulate = Loops.GREY if Stuff.ASLEEP.has(k) else EvoTheme.DIM
		_totals.add_child(l)
		l = Label.new()
		l.text = "…"
		l.custom_minimum_size.x = 62
		if Stuff.ASLEEP.has(k):
			l.modulate = Loops.GREY
		_totals.add_child(l)
	v.add_child(_totals)
	var row := HBoxContainer.new()
	v.add_child(row)
	_name.add_theme_font_size_override("font_size", 15)
	_name.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(_name)
	_on_map.text = "Show on the map"
	_on_map.tooltip_text = "Colours the ground by how much of this element its top block holds"
	_on_map.focus_mode = FOCUS_NONE
	_on_map.toggled.connect(func(_on): _tell_map())
	row.add_child(_on_map)
	_graph.custom_minimum_size = Vector2(380, 26 * PLACES.size())
	_graph.draw.connect(_draw_graph)
	_graph.tooltip_text = "Each line has its own scale, from its lowest to its highest: it shows the change, not how much. In brackets: the change since the start"
	v.add_child(_graph)
	_here.modulate = EvoTheme.DIM
	v.add_child(_here)
	loops.watch = true
	loops.size_flags_vertical = SIZE_EXPAND_FILL
	loops.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	loops.picked.connect(func(_k):
		_say()
		_tell_map())
	v.add_child(loops)
	for b in loops._rows:
		b.add_theme_font_size_override("font_size", 11)
	_say()


## The gases, to see and to change while it runs.
func _air_tab() -> Control:
	var v := VBoxContainer.new()
	v.name = "Air"
	_title(v, "Air (millions of units)")
	var g := GridContainer.new()
	g.columns = 4
	v.add_child(g)
	for x in [[13, "CO₂", "Carbon gas: plants live on it, and it keeps the planet warm"], [12, "O₂", "Oxygen"], [14, "N₂", "Nitrogen"], [1, "H₂O", "Vapour: what is too much comes down as rain"], [9, "SO₂", "Volcano smoke, burnt: it comes down as acid rain"], [15, "H₂S", "Volcano gas"]]:
		var l := Label.new()
		l.text = x[1]
		g.add_child(l)
		var b := SpinBox.new()
		b.tooltip_text = x[2]
		b.max_value = 500.0
		b.step = 0.01
		b.custom_arrow_step = 0.5
		b.size_flags_horizontal = SIZE_EXPAND_FILL
		b.value_changed.connect(func(to: float): set_gas(x[0], to))
		if Stuff.asleep(x[0]):
			b.editable = false
			b.tooltip_text = Stuff.LATER
			b.modulate = Loops.GREY
			l.modulate = Loops.GREY
		b.get_line_edit().text_submitted.connect(func(_t): b.get_line_edit().release_focus())
		_gases[x[0]] = b
		g.add_child(b)
	var t := Label.new()
	t.text = "Changes the running planet at once. What you add or remove isn't counted as lost or made."
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.custom_minimum_size.x = 380
	t.modulate = EvoTheme.DIM
	v.add_child(t)
	return v


## Brings a gas to `to` millions of units.
func set_gas(s: int, to: float) -> void:
	if view == null or view.gpu == null or view.gpu != _gpu:
		return
	var v: int = roundi(to * 1e6) - _gpu.air[s]
	if v != 0:
		view.hand(6, Vector3.ZERO, 0.0, v, s)
		_gpu.air[s] += v                             # (until it is read again)


func _title(v: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(l)


func element() -> int:
	return Loops.OF[loops.loop]


func _tell_map() -> void:
	map.emit(element() if _on_map.button_pressed else -1)


func on_map() -> bool:
	return _on_map.button_pressed


func follow_error(e: String) -> void:
	if e != "":
		_check(0, -1, "It can't run here: " + e)


## What the point under the mouse holds.
func here(t: String) -> void:
	_here.text = t


func _process(d: float) -> void:
	if view == null or view.gpu == null:
		return
	if view.gpu != _gpu:                           # (a new planet)
		_gpu = view.gpu
		steps.clear()
		past.clear()
		_start.clear()
		_wait = 0.0
		loops.follow(_gpu, view.stuff)
		_say()
	if view.air_at != _air_at:
		_air_at = view.air_at
		loops.count(_air_at)
	for s in _gases:                               # (what is there now, but not while it is being typed)
		if not _gases[s].get_line_edit().has_focus():
			_gases[s].set_value_no_signal(_gpu.air[s] / 1e6)
	_wait -= d
	if _wait > 0.0 or (not steps.is_empty() and steps[-1] == _gpu.steps and view.edited == _edited):
		return
	_edited = view.edited
	_wait = EVERY
	var mine := _gpu
	var at: int = _gpu.steps
	_gpu.tally(func(parts: Array):
		if mine == _gpu:
			_take(at, parts))


func _take(at: int, parts: Array) -> void:
	var all := PackedInt64Array()
	all.resize(Stuff.ALL)
	var row: Array = []
	for p in FROM:
		row.append(_gpu.stuff.atoms(parts[p]))
		for s in Stuff.ALL:
			all[s] += parts[p][s]
	_given = _gpu.stuff.atoms(parts[5])
	if _start.is_empty():
		_start = _gpu.stuff.atoms(all)
		for e in _start.size():
			_start[e] -= _given[e]
	if not steps.is_empty() and steps[-1] == at:   # (changed by hand while it is paused)
		steps.remove_at(steps.size() - 1)
		past.pop_back()
	loops.amounts = all
	steps.append(at)
	past.append(row)
	if steps.size() > KEEP:
		var few := PackedInt32Array()
		var kept: Array = []
		for k in range(steps.size() % 2, steps.size()):
			if (k == 0) or (steps.size() - 1 - k) % 2 == 0:
				few.append(steps[k])
				kept.append(past[k])
		steps = few
		past = kept
	_say()


## Atoms of element e at the start and by hand since, less those there are now: 0, if none is lost.
func lost(e: int) -> int:
	var v := 0
	for p in PLACES.size():
		v += past[-1][p][e]
	return _start[e] + _given[e] - v


## The cycles that turn slowly, those that don't come back, and how many were looked at.
func weak() -> Array:
	var slow := PackedStringArray()
	var stuck := PackedStringArray()
	var n := 0
	for k in Loops.LOOPS.size():
		if k == Loops.SILICON or Loops.asleep(k):
			continue
		var w: Array = loops.ways(k)
		n += 1
		var part := minf(w[0], w[1]) / maxf(w[0], w[1]) if maxf(w[0], w[1]) > 0.0 else 0.0
		if part < STUCK:
			stuck.append(Loops.LOOPS[k][0].to_lower())
		elif part < TURNS:
			slow.append("%s %.0f %%" % [Loops.LOOPS[k][0].to_lower(), part * 100.0])
	return [slow, stuck, n]


func _say() -> void:
	var l: Array = Loops.LOOPS[loops.loop]
	var full: String = MatterPanel.called(element())
	_name.text = "Where the %s is" % full
	_name.add_theme_color_override("font_color", l[1])
	_graph.queue_redraw()
	if past.is_empty():
		for k in 5:
			_check(k, 0, ["Making the planet… The first time it can take 20 seconds" if _gpu == null else "Counting the atoms…", "", "", "", ""][k])
		return
	for e in _start.size():
		_totals.get_child(e * 2 + 1).text = Loops.much(_start[e] + _given[e] - lost(e))
	var wrong := PackedStringArray()
	for e in _start.size():
		if lost(e) != 0:
			wrong.append("%s %+d" % [Stuff.EARTH[e][0], -lost(e)])
	_check(0, 1 if wrong.is_empty() else -1, "No atom lost or made" if wrong.is_empty() else "Atoms lost or made: " + ", ".join(wrong))
	var s: RefCounted = _gpu.stuff
	var plants: int = _gpu.air[20]
	if not s.life:
		_check(1, -1, "No life here: %s" % s.why)
	elif not _gpu.life:
		_check(1, 0, "No plants sown: most cycles stand still")
	else:
		_check(1, 1 if plants > 0 else -1, "%s plants live, %.0f %% of them fix nitrogen" % [Loops.much(plants), 100.0 * _gpu.air[34] / plants] if plants > 0 else "All plants died")
	var o: float = _gpu.oxygen() * 100.0
	_check(2, 1 if o >= 50.0 else (0 if steps[-1] < SETTLED else -1), "Air to breathe: %.0f %%" % o)
	if s.life:
		var deg: float = _gpu.warmth - 273.15
		if _gpu.ice:
			_check(4, -1, "%.0f °C: the sea is frozen, everything stands still" % deg)
		elif _gpu.warmth > s.boils:
			_check(4, -1, "%.0f °C: the sea boils away" % deg)
		else:
			_check(4, 1, "%.0f °C: the sea is liquid (from %.0f to %.0f °C)" % [deg, s.melts - 273.15, s.boils - 273.15])
	else:
		_check(4, 0, "")
	var w := weak()
	var t := "%d of %d cycles turn well" % [w[2] - w[0].size() - w[1].size(), w[2]]
	if not w[0].is_empty():
		t += ". Slow: " + ", ".join(w[0])
	if not w[1].is_empty():
		t += (". Not coming back%s: " % ("" if steps[-1] >= LONG else " yet")) + ", ".join(w[1])
		if view.world.sea <= 0.0 and Stuff.ASLEEP.is_empty():
			t += ". There is no sea: iron and sulfur need its floor to come back"
	if steps[-1] < SETTLED:
		_check(3, 0, "Step %d, it settles near %d. %s" % [steps[-1], SETTLED, t])
	else:
		_check(3, (-1 if steps[-1] >= LONG else 0) if not w[1].is_empty() else (1 if w[0].is_empty() else 0), t)


## good: 1 yes, 0 not known yet, -1 no.
func _check(k: int, good: int, t: String) -> void:
	_good[k] = good
	var bad := _good.count(-1)
	_tabs.set_tab_title(1, WORKS + (" (%d ■)" % bad if bad > 0 else ""))      # (seen from the other tab too)
	_checks[k].text = ("■ " if t != "" else "") + t
	_checks[k].add_theme_color_override("font_color", [EvoTheme.BAD, Color(1, 1, 1, 0.75), EvoTheme.GOOD][good + 1])


func _draw_graph() -> void:
	if past.is_empty():
		return
	var e := element()
	var ink: Color = Loops.LOOPS[loops.loop][1]
	var font := get_theme_default_font()
	var wide := _graph.size.x - 190.0
	for p in PLACES.size():
		var y := 26.0 * p
		_graph.draw_string(font, Vector2(0, y + 17), PLACES[p], HORIZONTAL_ALIGNMENT_LEFT, 90, 13)
		var now: int = past[-1][p][e]
		var first: int = past[0][p][e]
		var low := INF
		var top := -INF
		for x in past:
			low = minf(low, x[p][e])
			top = maxf(top, x[p][e])
		_graph.draw_rect(Rect2(90, y + 2, wide, 21), Color(1, 1, 1, 0.05))
		if past.size() > 1 and steps[-1] > steps[0]:
			var line := PackedVector2Array()
			for k in past.size():
				var h: float = (past[k][p][e] - low) / (top - low) if top > low else 0.5
				line.append(Vector2(90 + wide * float(steps[k] - steps[0]) / (steps[-1] - steps[0]), y + 21 - 17 * h))
			_graph.draw_polyline(line, Color(ink, 0.9 if top > low else 0.3), 1.5, true)
		var t := Loops.much(now)
		if first > 0:
			var part := 100.0 * (now - first) / first
			if now == first:
				t += "  (same)"
			elif part >= 900.0:                    # (from next to nothing)
				t += "  (was %s)" % Loops.much(first)
			elif absf(part) < 1.0:
				t += "  (%s1 %%)" % ("< +" if part > 0.0 else "> -")
			else:
				t += "  (%+.0f %%)" % part
		_graph.draw_string(font, Vector2(96 + wide, y + 17), t, HORIZONTAL_ALIGNMENT_LEFT, 100, 12)

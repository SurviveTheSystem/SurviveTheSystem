extends PanelContainer
## The main scene's Cycles tab: Earth's cycles as they turn on the shown world's planet (EvoPlanetChemistry,
## EvoPlanetRulesGpu), its life included. It runs nothing: it shows the planet it is given (follow, count).
## Also in the terrain editor, on its running planet (EvoTrackPanel).

const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const Body := preload("res://evo/core/evo_body.gd")
const StuffGpu := preload("res://evo/gpu/evo_planet_rules_gpu.gd")
const UP := -1                                 # as a count: water that goes up (rain + what the air gained)
## Counts of EvoPlanetRulesGpu that are no reactions
enum { RAIN = 32, ROOTS, DEATH, WASH, RISE, SOAK, FIZZ, SAND, LEACH, HUMUS, OLD, ROTS, DIES, DRY_G, DRY_W, LEAF, DRINK, SOAK_IN, SPRING, DEAD_DRY, DROP, RAIN_G }
const OVER := 400                              # steps the numbers are an average of
## name, colour, what is counted, places, moves.
##   place   text, slot of EvoPlanetChemistry (-1: none), where (0-1), number of `air` that says how much (-1: not known)
##           then, where the whole planet's amount would mix two: [part of EvoPlanetRulesGpu.tally, slots]
##   move    from, to, text, [place in EvoPlanetRulesGpu's counts, units each]..., way: 1 out, -1 back, 0 aside
const EVERY := [
	["Water", Color(0.36, 0.66, 1.0), "water molecules",
		[["Air", 1, 0.5, 0.12, 1], ["Open water", 1, 0.17, 0.48, -1, [0, [1]]], ["Ground", 1, 0.33, 0.88, -1, [1, [1]]],
		["Living things", 1, 0.83, 0.48, -1, [3, [1]]], ["Dead matter", 1, 0.67, 0.88, -1, [2, [1]]]],
		[[1, 0, "sea and puddles dry up", [[DRY_W, 1]], 1], [2, 0, "the ground dries", [[DRY_G, 1]], 1], [3, 0, "leaves let it out", [[LEAF, 1]], 1],
		[4, 0, "the dead dry up", [[DEAD_DRY, 1]], 1], [0, 1, "rain on open water", [[RAIN, 1], [RAIN_G, -1]], -1], [0, 2, "rain on the ground", [[RAIN_G, 1]], -1],
		[1, 2, "soaks into the ground", [[SOAK_IN, 1]], 0], [2, 1, "comes out: springs", [[SPRING, 1]], 0], [2, 3, "roots take it, to grow", [[DRINK, 1]], 0],
		[3, 4, "dies", [[DROP, 1]], 0]]],
	["Carbon", Color(0.8, 0.84, 0.86), "carbon atoms",
		[["Air", 13, 0.5, 0.2, 13], ["Living things", 0, 0.17, 0.5, -1, [3, [0, 2]]], ["Limestone, shells", 3, 0.5, 0.54, -1], ["In water", 20, 0.83, 0.5, -1],
		["Humus", 2, 0.72, 0.88, -1, [2, [2]]], ["Dead matter", 0, 0.28, 0.88, -1, [2, [0]]]],
		[[0, 1, "plants catch light", [[0, 1]], 1], [1, 0, "life burns it", [[1, 1], [2, 3]], -1], [1, 5, "dies", [[DIES, 1]], 0],
		[5, 0, "the dead rot", [[ROTS, 1], [3, 4]], -1], [5, 0, "wet mud uses it", [[10, 9], [13, 5]], -1],
		[5, 4, "a part becomes humus", [[HUMUS, 1]], 0], [4, 0, "humus rots, slowly", [[OLD, 1]], -1],
		[0, 3, "water takes it from the air", [[SOAK, 1]], 1], [3, 0, "water gives it back", [[FIZZ, 1]], -1], [3, 2, "limestone settles", [[16, 1]], 0],
		[2, 3, "water takes limestone", [[15, 1]], 0], [0, 2, "plants make shells", [[4, 1]], 1], [2, 0, "volcanoes melt limestone", [[7, 1]], -1]]],
	["Oxygen", Color(0.98, 0.45, 0.62), "oxygen molecules",
		[["Air", 12, 0.5, 0.2, 12], ["Water", 1, 0.2, 0.75, -1], ["Nitrate", 22, 0.8, 0.75, -1], ["Acid and rust", 9, 0.5, 0.88, -1]],
		[[1, 0, "plants split water", [[0, 1]], 1], [0, 1, "life and rot breathe", [[1, 1], [ROTS, 1], [OLD, 1], [3, 3], [18, 1]], -1], [0, 2, "ammonia becomes nitrate", [[17, 2], [14, 5]], -1],
		[2, 0, "roots take nitrate", [[12, 3]], 1], [0, 3, "sulfur burns, sulfide rusts", [[9, 3], [11, 9]], -1]]],
	["Nitrogen", Color(0.68, 0.6, 1.0), "nitrogen atoms",
		[["Air", 14, 0.2, 0.2, 14], ["Living matter", 2, 0.8, 0.85, -1], ["Nitrate, in water", 22, 0.2, 0.85, -1], ["Ammonia, in soil", 10, 0.8, 0.2, -1]],
		[[0, 3, "some plants fix it", [[2, 4]], 1], [3, 1, "plants use ammonia", [[18, 2]], 0], [1, 3, "rot makes ammonia", [[3, 2]], 0],
		[3, 2, "ammonia becomes nitrate", [[17, 1]], 0], [2, 1, "roots take nitrate", [[12, 2]], 0], [0, 2, "lightning", [[14, 4]], 1],
		[2, 0, "wet mud frees it", [[13, 4]], -1]]],
	["Silicon", Color(0.88, 0.76, 0.5), "units" + (" (volcanoes: blocks)" if Stuff.VOLCANOES else ""),
		[["In water", 23, 0.5, 0.2, -1], ["Rock on land", -1, 0.2, 0.75, -1], ["Sand on the sea floor", -1, 0.8, 0.75, -1], ["Dark rock", 6, 0.5, 0.88, -1]],
		[[1, 2, "rain washes it away", [[WASH, 1]], 1], [2, 1, "volcanoes bring it up (blocks)", [[RISE, 1]], -1],
		[1, 0, "water dissolves it", [[LEACH, 1]], 0], [0, 2, "settles as sand", [[SAND, 1]], 0],
		[3, 0, "rain wears dark rock", [[6, 1]], 0], [3, 1, "plants make shells", [[4, 1]], 0], [1, 3, "volcanoes melt limestone", [[7, 1]], 0]]],
	["Iron", Color(0.9, 0.5, 0.32), "iron atoms",
		[["Sulfide", 7, 0.2, 0.5, -1], ["Rust, ore", 5, 0.8, 0.5, -1]],
		[[0, 1, "sulfide rusts", [[11, 4]], 1], [0, 1, "volcanoes melt it", [[8, 2]], 1], [1, 0, "buried in wet mud", [[10, 4]], -1]]],
	["Calcium", Color(0.93, 0.9, 0.78), "calcium atoms",
		[["In water", 21, 0.5, 0.2, -1], ["Dark rock", 6, 0.2, 0.75, -1], ["Limestone, shells", 3, 0.8, 0.75, -1]],
		[[1, 0, "rain wears dark rock", [[6, 1]], 1], [0, 2, "limestone settles", [[16, 1]], 0], [2, 0, "water takes limestone", [[15, 1]], 0],
		[1, 2, "plants make shells", [[4, 1]], 1], [2, 1, "volcanoes melt limestone", [[7, 1]], -1]]],
	["Sulfur", Color(0.92, 0.88, 0.3), "sulfur atoms",
		[["Sulfide", 7, 0.2, 0.75, -1], ["Volcano gas", 15, 0.5, 0.2, 15], ["Acid", 9, 0.8, 0.75, -1]],
		[[0, 1, "volcanoes melt it", [[8, 3]], 1], [1, 2, "burns in the air", [[9, 2]], 0], [0, 2, "rusts", [[11, 6]], 1], [2, 0, "buried in wet mud", [[10, 6]], -1]]],
	["Phosphorus", Color(1.0, 0.7, 0.2), "phosphate units",
		[["Ground", 8, 0.2, 0.5, -1], ["Plants", -1, 0.8, 0.5, -1]],
		[[0, 1, "roots take it", [[ROOTS, 1]], 1], [1, 0, "death and rot", [[DEATH, 1]], -1]]],
]
const KEEP := 400                              # points of the graph, then every second one goes
const ROW := 28.0                              # the graph: a place's height, room for its name and for its numbers
const LEFT := 88.0
const RIGHT := 62.0
const SILICON := 4                             # rock: its two ways have no common unit
const OF := [0, 1, 3, 2, 4, 5, 6, 7, 8]        # per cycle: its element, in EvoPlanetChemistry.EARTH
const GREY := Color(1, 1, 1, 0.35)
static var LOOPS := _awake()                   # EVERY, without the places and steps that are asleep (EvoPlanetChemistry.ASLEEP)

signal picked(k: int)                           # another cycle
signal map(e: int)                              # full: colour the ground by this element, -1: no

static var PLACES := ["Air", "Open water", "Ground", "Dead matter", "Living things"] if Body.CARBON else ["Air", "Open water", "Ground", "Living things"]
static var FROM := [4, 0, 1, 2, 3] if Body.CARBON else [4, 0, 1, 3]                  # per place: its part of EvoPlanetRulesGpu.tally
static var PLACE_TIPS := _tips()
const TIPS := ["The gases, and what floats in the air", "Seas, puddles and rain on the ground, with all that is in it", "The blocks: rock, loose sand, and the water in them with what it has dissolved. Also the water roots have ready",
		"What lived: corpses, dead plants on the ground, in it and in water, and humus. Sugar added by hand too", "Plants and animals that live, their seeds, and the sugar they hold",
		"Part of the open water and the ground above: it travels with the water"]

static func _tips() -> Array:
	var t := TIPS.duplicate()
	if not Body.CARBON:
		t.remove_at(3)
		t[3] = "Plants and animals, their seeds, and dead ones until they are gone"
	return t


## A tally (EvoPlanetRulesGpu) without a place for dead matter, while nothing but water dies: what lies there is the ground's.
static func folded(parts: Array) -> Array:
	if Body.CARBON:
		return parts
	var out: Array = parts.map(func(u): return u.duplicate())
	for s in out[1].size():
		out[1][s] += out[2][s]
		out[2][s] = 0
	return out


var full := false                              # also: where the element is, and its map (the terrain editor's panel has its own)
var per_second := 0.0                          # planet's steps in a second of the world, if known

var amounts := PackedInt64Array()              # units of each slot on the whole planet, if known
var held: Array = []                           # the same per part of EvoPlanetRulesGpu.tally, if known
var loop := 1                                  # the one drawn
var stuff: RefCounted = null
var rules := {}                                # full: the world's, with how fast each step goes (EvoPlanetRulesGpu.FLOWS)
var gpu: RefCounted = null
var _seen: Array = []                          # [step, counts, vapour], over the last OVER steps
var _per := PackedFloat64Array()               # per count: times per step; the last one: water that goes up

var _where := GridContainer.new()              # full: per place, how much
var _where_name := Label.new()
var _on_map := CheckBox.new()
var _renew := Label.new()
var _past: Array = []                          # [step, per place its units per slot], over the last OVER steps
var _said := Label.new()
var _lines := {}                               # planet -> its history since it is followed: {"t": world's seconds, "rows": per time, amount per cycle and place}
var _line_name := Label.new()                  # full: the graph over time
var _graph := Control.new()
var _hover := -1.0                             # the mouse on it: how far along (0-1), -1: not on it
var _rows: Array[Button] = []                  # per loop
var _wheel := Control.new()
var _name := Label.new()
var _moves := GridContainer.new()
var _numbers: Array[Label] = []                # per move: how much
var _speeds := {}                              # SpinBox -> its rules
var _usual := Button.new()
var _run := CheckButton.new()


## Whether cycle k waits for later.
static func asleep(k: int) -> bool:
	return Stuff.ASLEEP.has(OF[k]) or (k == SILICON and not Stuff.ROCK_CYCLE)


static func _awake() -> Array:
	var out: Array = []
	for k in EVERY.size():
		var l: Array = EVERY[k].duplicate(true)
		if not Body.CARBON and k < 2:                # (only water dies: dead bodies are still with the living until they are gone)
			if k == 0:
				l[3][2][2] = 0.5
				for m in l[4]:
					if m[0] == 4:
						m[0] = 3
						m[2] = "dead plants dry up"
					elif m[1] == 4:
						m[1] = 2
						m[2] = "...the rest sinks in"
			l[3] = l[3].filter(func(q): return not q[0] in ["Dead matter", "Humus"])      # (the last ones: the others keep their numbers)
			l[4] = l[4].filter(func(m): return m[0] < l[3].size() and m[1] < l[3].size())
		out.append(l)
		if asleep(k):                                # (shown in grey, whole)
			continue
		var to := {}                                 # place in EVERY -> place here
		var places: Array = []
		for i in l[3].size():
			if k == 1 and l[3][i][1] == Stuff.BODY and not Stuff.plain():   # (then this slot is living matter)
				continue
			if l[3][i][1] < 0 or not Stuff.asleep(l[3][i][1]):
				to[i] = places.size()
				places.append(l[3][i])
		var moves: Array = []
		for m in l[4]:
			m[3] = m[3].filter(func(x): return (x[0] < 0 or x[0] >= Stuff.DOES.size() or not Stuff.idle(x[0])) and (x[0] != RISE or Stuff.VOLCANOES))
			if not m[3].is_empty() and to.has(m[0]) and to.has(m[1]):
				m[0] = to[m[0]]
				m[1] = to[m[1]]
				moves.append(m)
		if places.size() == 3 and l[3].size() > 3:                       # (one at the top, two below, whichever are left)
			for i in 2:
				places[i + 1][2] = 0.2 + 0.6 * i
				places[i + 1][3] = 0.75
		l[3] = places
		l[4] = moves
	return out


func _ready() -> void:
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(s)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.size_flags_horizontal = SIZE_EXPAND_FILL
	var m := MarginContainer.new()                 # (the scroll bar would lie on the numbers)
	m.size_flags_horizontal = SIZE_EXPAND_FILL
	m.add_theme_constant_override("margin_right", 10)
	s.add_child(m)
	m.add_child(v)
	_said.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_said)
	var g := GridContainer.new()
	g.columns = 5
	g.add_theme_constant_override("h_separation", 4)
	g.add_theme_constant_override("v_separation", 4)
	v.add_child(g)
	var group := ButtonGroup.new()
	for k in LOOPS.size():
		var b := Button.new()
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = k == loop
		b.focus_mode = FOCUS_NONE
		b.clip_text = true
		b.size_flags_horizontal = SIZE_EXPAND_FILL
		b.custom_minimum_size.y = 42
		b.tooltip_text = "How much of it comes back: the smaller way, in % of the other" if k != SILICON else "The two ways aren't counted in the same unit"
		for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			b.add_theme_color_override(c, LOOPS[k][1])
		if asleep(k):
			b.disabled = true
			b.tooltip_text = Stuff.LATER
		b.pressed.connect(show_loop.bind(k))
		g.add_child(b)
		_rows.append(b)
	if full:
		_build_where(v)
	v.add_child(_name)
	_wheel.custom_minimum_size = Vector2(300, 188)
	_wheel.draw.connect(_draw_wheel)
	v.add_child(_wheel)
	_moves.columns = 4 if full else 3
	_moves.add_theme_constant_override("h_separation", 8)
	_moves.add_theme_constant_override("v_separation", 0)
	v.add_child(_moves)
	_usual.text = "All speeds back to × 1"
	_usual.tooltip_text = "Of every cycle"
	_usual.focus_mode = FOCUS_NONE
	_usual.visible = false
	_usual.pressed.connect(func():
		for r in StuffGpu.FLOWS.values():
			rules[r] = 1.0
		_show_speeds())
	v.add_child(_usual)
	_renew.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_renew.custom_minimum_size.x = 300
	_renew.modulate = EvoTheme.DIM
	_renew.visible = full
	v.add_child(_renew)
	show_loop(loop)


func _build_where(v: Control) -> void:
	var row := HBoxContainer.new()
	v.add_child(row)
	_where_name.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(_where_name)
	_on_map.text = "Show on the map"
	_on_map.tooltip_text = "Colours the ground by how much of this element its top block holds"
	_on_map.focus_mode = FOCUS_NONE
	_on_map.toggled.connect(func(on: bool): map.emit(OF[loop] if on else -1))
	row.add_child(_on_map)
	_where.columns = 4
	_where.add_theme_constant_override("h_separation", 12)
	_where.add_theme_constant_override("v_separation", 0)
	v.add_child(_where)
	for t in ["Where", "Amount", "Share", "Change / step"]:
		var l := _text(t, _where, t != "Where")
		l.modulate = EvoTheme.DIM
	_where.get_child(3).custom_minimum_size.x = 100
	_line_name.mouse_filter = MOUSE_FILTER_PASS
	_line_name.tooltip_text = "Counted since this planet is shown, also while this panel is closed. Point at the graph to read a moment"
	v.add_child(_line_name)
	_graph.custom_minimum_size = Vector2(300, ROW * PLACES.size() + 16)
	_graph.tooltip_text = "Each line has its own scale, from its lowest to its highest: it shows the change, not how much. On the right: the change since the start"
	_graph.draw.connect(_draw_graph)
	_graph.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseMotion:
			_hover = clampf((e.position.x - LEFT) / maxf(_graph.size.x - LEFT - RIGHT, 1.0), 0.0, 1.0)
			_graph.queue_redraw())
	_graph.mouse_exited.connect(func():
		_hover = -1.0
		_graph.queue_redraw())
	v.add_child(_graph)
	for k in PLACES.size() + 1:
		var l := _text(PLACES[k] if k < PLACES.size() else "Dissolved in water", _where)
		l.size_flags_horizontal = SIZE_EXPAND_FILL
		l.mouse_filter = MOUSE_FILTER_PASS
		l.tooltip_text = PLACE_TIPS[k]
		for i in 3:
			_text("…", _where, true)
		if k == PLACES.size():
			for i in 4:
				_where.get_child(-1 - i).modulate = EvoTheme.DIM


## What there is at step `at`: a tally of the planet (EvoPlanetRulesGpu), and per slot the units that
## roots have ready, that died and that live (EvoWorld.matter_parts).
## time: the world's (s), for the graph.
func take(at: int, parts: Array, living: Array, time := -1.0) -> void:
	var row: Array = []
	parts = folded(parts)
	if not Body.CARBON and living.size() == 4:     # (what died, until it is gone: with the living)
		living = living.map(func(u): return u.duplicate())
		for s in living[1].size():
			living[2][s] += living[1][s]
			living[1][s] = 0
	held = parts
	amounts = PackedInt64Array()
	amounts.resize(Stuff.ALL)
	for p in FROM:
		var u: PackedInt64Array = parts[p].duplicate()
		if p > 0 and living.size() == 4:
			for s in u.size():
				u[s] += living[p - 1][s]
		parts[p] = u
		row.append(u)
		for s in Stuff.ALL:
			amounts[s] += u[s]
	if time >= 0.0:
		_note(time, row)
	if not _past.is_empty() and _past[-1][0] >= at:  # (changed by hand while paused)
		_past.clear()
	_past.append([at, row])
	while _past.size() > 2 and _past[1][0] <= at - OVER:
		_past.pop_front()
	_show()


## A point more of the graph: every cycle's element in every place.
func _note(time: float, row: Array) -> void:
	var id := gpu.get_instance_id()
	for k in _lines.keys():
		if not is_instance_id_valid(k):
			_lines.erase(k)                       # (a planet that is gone)
	if not _lines.has(id) or (not _lines[id].t.is_empty() and _lines[id].t[-1] > time + 0.001):   # (or back in time: a world loaded)
		_lines[id] = {"t": PackedFloat64Array(), "rows": []}
	var h: Dictionary = _lines[id]
	var v := PackedFloat64Array()
	for k in LOOPS.size():
		for p in PLACES.size():
			v.append(_of(row[p], false, k))
	if not h.t.is_empty() and h.t[-1] >= time - 0.001:   # (changed by hand while paused)
		h.rows[-1] = v
		return
	h.t.append(time)
	h.rows.append(v)
	if h.t.size() > KEEP:                          # every second one goes, the first and the last stay
		var few_t := PackedFloat64Array()
		var kept: Array = []
		for k in h.t.size():
			if k == 0 or (h.t.size() - 1 - k) % 2 == 0:
				few_t.append(h.t[k])
				kept.append(h.rows[k])
		h.t = few_t
		h.rows = kept


## The history of the planet shown: {} if none yet.
func history() -> Dictionary:
	return _lines.get(gpu.get_instance_id(), {}) if gpu != null else {}


func _draw_graph() -> void:
	var h := history()
	var font := get_theme_default_font()
	var dim := Color(1, 1, 1, 0.55)
	var wide := _graph.size.x - LEFT - RIGHT
	if h.is_empty() or h.t.size() < 2:
		_graph.draw_string(font, Vector2(0, 18), "It starts once the world runs…", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, dim)
		return
	var n: int = h.t.size()
	var t0: float = h.t[0]
	var span: float = h.t[-1] - t0
	var at := n - 1                                # the moment that is read
	if _hover >= 0.0:
		at = mini(h.t.bsearch(t0 + _hover * span), n - 1)
		if at > 0 and t0 + _hover * span - h.t[at - 1] < h.t[at] - t0 - _hover * span:
			at -= 1
	var x_at: float = LEFT + wide * (h.t[at] - t0) / span
	var ink: Color = LOOPS[loop][1]
	for p in PLACES.size():
		var y := ROW * p
		var c := loop * PLACES.size() + p
		var low := INF
		var top := -INF
		for r in h.rows:
			low = minf(low, r[c])
			top = maxf(top, r[c])
		var least := maxf(top * 0.005, 1.0)        # (a change under half a percent stays small)
		if top - low < least:
			low = (low + top - least) * 0.5
			top = low + least
		_graph.draw_string(font, Vector2(0, y + 18), PLACES[p], HORIZONTAL_ALIGNMENT_LEFT, LEFT - 4, 12)
		_graph.draw_rect(Rect2(LEFT, y + 2, wide, ROW - 4), Color(1, 1, 1, 0.05))
		var line := PackedVector2Array()
		for k in n:
			line.append(Vector2(LEFT + wide * (h.t[k] - t0) / span, y + ROW - 5 - (ROW - 10) * (h.rows[k][c] - low) / (top - low)))
		_graph.draw_polyline(line, ink, 2.0, true)
		_graph.draw_circle(line[at], 3.0, ink)
		var now: float = h.rows[at][c]
		var first: float = h.rows[0][c]
		_graph.draw_string(font, Vector2(LEFT + wide + 6, y + 18), much(roundi(now)) if _hover >= 0.0 else _change(first, now), HORIZONTAL_ALIGNMENT_LEFT, RIGHT - 6, 12)
	if _hover >= 0.0:
		_graph.draw_line(Vector2(x_at, 2), Vector2(x_at, ROW * PLACES.size() - 2), dim, 1.0)
	var y2 := ROW * PLACES.size() + 12
	_graph.draw_string(font, Vector2(LEFT, y2), _time(t0), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, dim)
	_graph.draw_string(font, Vector2(LEFT, y2), _time(h.t[-1]), HORIZONTAL_ALIGNMENT_RIGHT, wide, 11, dim)
	if _hover >= 0.0 and x_at > LEFT + 60 and x_at < LEFT + wide - 60:
		_graph.draw_string(font, Vector2(x_at - 40, y2), _time(h.t[at]), HORIZONTAL_ALIGNMENT_CENTER, 80, 11)


static func _change(first: float, now: float) -> String:
	if first == now:
		return "same"
	if first <= 0.0 or now >= first * 10.0:        # (from next to nothing)
		return "was " + much(roundi(first))
	var part := 100.0 * (now - first) / first
	return "%+.0f %%" % part if absf(part) >= 1.0 else ("< +1 %" if part > 0.0 else "> −1 %")


## Of the element of loop k (else the one drawn): how many (atoms; water: molecules) these units hold. carried: only what is dissolved.
func _of(u: PackedInt64Array, carried := false, k := loop) -> int:
	if k == 0:
		return 0 if carried else u[Stuff.SEA]
	var v := 0
	for s in range(Stuff.LOST if carried else 0, Stuff.ALL):
		var has: Array = Stuff.EARTH_HAS[s]
		if OF[k] < has.size():
			v += u[s] * has[OF[k]]
	return v


## [amount, change per step] per place, then dissolved. Empty: not known yet.
func where() -> Array:
	var out: Array = []
	if _past.is_empty():
		return out
	var a: Array = _past[0]
	var b: Array = _past[-1]
	for k in PLACES.size() + 1:
		var v := [0, 0]
		for i in 2:
			var row: Array = [a, b][i][1]
			v[i] = _of(row[k]) if k < PLACES.size() else _of(row[1], true) + _of(row[2], true)
		out.append([v[1], float(v[1] - v[0]) / (b[0] - a[0]) if b[0] > a[0] else 0.0])
	return out


func _show_where() -> void:
	var what: String = LOOPS[loop][2].get_slice(",", 0).get_slice(" (", 0)
	_where_name.text = "Where the %s is" % LOOPS[loop][0].to_lower()
	_line_name.text = "The %s over time" % LOOPS[loop][0].to_lower()
	_line_name.add_theme_color_override("font_color", LOOPS[loop][1])
	_graph.queue_redraw()
	_where_name.tooltip_text = "Counted in " + ("atoms" if loop > 0 else what)
	_where_name.add_theme_color_override("font_color", LOOPS[loop][1])
	var w := where()
	var all := 0
	for k in PLACES.size():
		all += w[k][0] if not w.is_empty() else 0
	for k in PLACES.size() + 1:
		var o := (k + 1) * 4
		if w.is_empty():
			for i in 3:
				_where.get_child(o + 1 + i).text = "…"
			continue
		_where.get_child(o + 1).text = much(w[k][0])
		var part: float = 100.0 * w[k][0] / maxi(all, 1)
		_where.get_child(o + 2).text = "%.0f %%" % part if part >= 1.0 or part == 0.0 else "< 1 %"
		_where.get_child(o + 3).text = ("+" if w[k][1] > 0.0 else "−" if w[k][1] < 0.0 else "") + few(absf(w[k][1]))
	# How long the air's part lasts at this speed
	_renew.text = ""
	for i in LOOPS[loop][3].size():
		var p: Array = LOOPS[loop][3][i]
		if p[4] < 0 or gpu == null:
			continue
		var out := 0.0
		var in_ := 0.0
		for m in LOOPS[loop][4]:
			out += amount(m) if m[0] == i else 0.0
			in_ += amount(m) if m[1] == i else 0.0
		var held: float = float(gpu.air[p[4]]) * (1 if loop == 0 else Stuff.EARTH_HAS[p[4]][OF[loop]])
		if maxf(in_, out) > 0.0 and held > 0.0:
			var steps := held / maxf(in_, out)
			_renew.text = "At this speed, all the %s of the air is replaced in %s steps%s" % [LOOPS[loop][0].to_lower(), much(roundi(steps)),
					" (%s of the world's time)" % _time(steps / per_second) if per_second > 0.0 else ""]
		break


static func _time(s: float) -> String:
	return "%.0f s" % s if s < 90.0 else ("%.0f min" % (s / 60.0) if s < 5400.0 else "%.1f h" % (s / 3600.0))


## The planet to show.
func follow(g: RefCounted, s: RefCounted) -> void:
	gpu = g
	stuff = s
	amounts = PackedInt64Array()
	_seen.clear()
	_past.clear()
	_per.clear()
	_show()


## What happened per step, from the counts of the card.
func count(at: int) -> void:
	if _seen.is_empty() or _seen[-1][0] != at:
		_seen.append([at, gpu.air.slice(StuffGpu.COUNTS, StuffGpu.COUNTS + StuffGpu.COUNTED), gpu.air[Stuff.SEA]])
	while _seen.size() > 2 and _seen[1][0] <= at - OVER:
		_seen.pop_front()
	var a: Array = _seen[0]
	var b: Array = _seen[-1]
	_per.resize(StuffGpu.COUNTED + 1)
	_per.fill(0.0)
	if b[0] > a[0]:
		for k in StuffGpu.COUNTED:
			_per[k] = float((b[1][k] - a[1][k]) & 0xFFFFFFFF) / (b[0] - a[0])      # (it may go round)
		_per[-1] = maxf(_per[RAIN] + float(b[2] - a[2]) / (b[0] - a[0]), 0.0)
	_show()


## Units per step of one move.
func amount(m: Array) -> float:
	var v := 0.0
	if not _per.is_empty():
		for x in m[3]:
			v += _per[-1 if x[0] == UP else x[0]] * x[1]
	return v


## Units per step [one way, back] of loop k.
func ways(k: int) -> Array:
	var out := [0.0, 0.0]
	for m in LOOPS[k][4]:
		if m[4] != 0:
			out[0 if m[4] > 0 else 1] += amount(m)
	return out


func show_loop(k: int) -> void:
	loop = k
	for i in _rows.size():
		_rows[i].set_pressed_no_signal(i == k)
	_name.text = "%s%s, in %s per step" % [LOOPS[k][0], ": how fast it moves" if full else "", LOOPS[k][2]]
	_name.add_theme_color_override("font_color", LOOPS[k][1])
	for c in _moves.get_children():
		_moves.remove_child(c)
		c.queue_free()
	_numbers.clear()
	_speeds.clear()
	for i in LOOPS[k][4].size():
		var n := _text(str(i + 1), _moves)
		n.add_theme_color_override("font_color", LOOPS[k][1])
		var l := _text(LOOPS[k][4][i][2], _moves)
		l.size_flags_horizontal = SIZE_EXPAND_FILL
		if full:
			_speed_box(LOOPS[k][4][i])
		_numbers.append(_text("", _moves, true))
	_show_speeds()
	_show()
	picked.emit(k)
	if _on_map.button_pressed:
		map.emit(OF[k])


## How fast move m goes, x its usual speed: a box to type in. None where only life decides it.
func _speed_box(m: Array) -> void:
	var of := []
	for x in m[3]:
		if StuffGpu.FLOWS.has(x[0]):
			of.append(StuffGpu.FLOWS[x[0]])
	if of.is_empty():
		_text("", _moves)
		return
	var b := SpinBox.new()
	b.min_value = 0.0
	b.max_value = 100.0
	b.step = 0.01
	b.custom_arrow_step = 0.1
	b.prefix = "×"
	b.select_all_on_focus = true
	b.custom_minimum_size.x = 84
	b.tooltip_text = "How fast this goes: × 1 as usual, × 2 twice as fast, × 0 not at all. Type a number and press Enter. It is saved with the world"
	b.value_changed.connect(func(v: float):
		for r in of:
			rules[r] = v
		_seen.clear()                              # (the numbers: from now on)
		b.get_line_edit().release_focus()
		_show_speeds())
	_moves.add_child(b)
	_speeds[b] = of


func _show_speeds() -> void:
	for b in _speeds:
		var v := float(rules.get(_speeds[b][0], 1.0))
		if b.value != v:
			b.set_value_no_signal(v)
		b.modulate = Color.WHITE if v != 1.0 else Color(1, 1, 1, 0.6)
	_usual.visible = full and StuffGpu.FLOWS.values().any(func(r): return float(rules.get(r, 1.0)) != 1.0)


## The world whose speeds these are.
func use_rules(r: Dictionary) -> void:
	rules = r
	if is_visible_in_tree():                       # (another world, or a saved one loaded into it)
		_show_speeds()


func _show() -> void:
	if gpu != null:
		_said.text = "Step %d%s  ·  average of the last %d steps" % [gpu.steps, "" if full else "  ·  %s plants" % much(gpu.air[20]),
				_seen[-1][0] - _seen[0][0] if not _seen.is_empty() else 0]
	for k in LOOPS.size():
		var w := ways(k)
		var top := maxf(w[0], w[1])
		_rows[k].text = "%s\n%s" % [LOOPS[k][0], "later" if asleep(k) else "–" if k == SILICON or top <= 0.0 else "%.0f %% back" % (100.0 * minf(w[0], w[1]) / top)]
	for i in LOOPS[loop][4].size():
		_numbers[i].text = few(amount(LOOPS[loop][4][i]))
	if full and _where.get_child_count() > 0:
		_show_where()
	_wheel.queue_redraw()


# --- The drawing ----------------------------------------------------------------------------

func _draw_wheel() -> void:
	var z := _wheel.size
	var box := Vector2(136, 42)
	var ink: Color = LOOPS[loop][1]
	var places: Array = LOOPS[loop][3]
	var moves: Array = LOOPS[loop][4]
	var font := get_theme_default_font()
	var top := 0.0
	for m in moves:
		top = maxf(top, amount(m))
	var pairs := {}                                # moves between the same two places: side by side
	for i in moves.size():
		var p := Vector2i(mini(moves[i][0], moves[i][1]), maxi(moves[i][0], moves[i][1]))
		pairs[p] = pairs.get(p, []) + [i]
	for p in pairs:
		var a := _at(places[p.x], z)
		var b := _at(places[p.y], z)
		var dir := (b - a).normalized()
		var aside := Vector2(-dir.y, dir.x)
		for q in pairs[p].size():
			var m: Array = moves[pairs[p][q]]
			var off: Vector2 = aside * 24.0 * (q - (pairs[p].size() - 1) * 0.5)
			var from := _edge(a + off, dir, a, box)
			var to := _edge(b + off, -dir, b, box)
			if m[0] != p.x:
				var x := from
				from = to
				to = x
			var v := amount(m)
			var part := clampf(1.0 + log(v / top) / log(10.0) / 3.0, 0.0, 1.0) if v > 0.0 else 0.0      # (3 powers of ten)
			var c := Color(ink, 0.3 + 0.6 * part) if v > 0.0 else Color(1, 1, 1, 0.15)
			var d := (to - from).normalized()
			var head := 9.0 + 5.0 * part
			_wheel.draw_line(from, to - d * head, c, 1.5 + 5.0 * part, true)
			var s := Vector2(-d.y, d.x) * head * 0.6
			_wheel.draw_colored_polygon(PackedVector2Array([to, to - d * head + s, to - d * head - s]), c)
			var mid := from.lerp(to, 0.5 + 0.14 * (q - (pairs[p].size() - 1) * 0.5))
			_wheel.draw_circle(mid, 9.0, Color(0.1, 0.12, 0.14))
			_wheel.draw_arc(mid, 9.0, 0.0, TAU, 24, ink, 1.0, true)
			_wheel.draw_string(font, mid + Vector2(-9, 4.5), str(pairs[p][q] + 1), HORIZONTAL_ALIGNMENT_CENTER, 18, 12)
	for p in places:
		var r := Rect2(_at(p, z) - box * 0.5, box)
		_wheel.draw_rect(r, Color(0.13, 0.155, 0.18))
		_wheel.draw_rect(r, Color(ink, 0.8), false, 1.5)
		var under: String = stuff.name_of(p[1]) if stuff != null and p[1] >= 0 else ""
		if p[4] >= 0 and gpu != null:
			under += "  " + much(gpu.air[p[4]])
		elif p.size() > 5 and held.size() > p[5][0]:
			under += "  " + much(p[5][1].reduce(func(a, s): return a + held[p[5][0]][s], 0))
		elif p[1] >= 0 and amounts.size() > p[1]:
			under += "  " + much(amounts[p[1]])
		_wheel.draw_string(font, r.position + Vector2(0, 17 if under != "" else 26), p[0], HORIZONTAL_ALIGNMENT_CENTER, box.x, 13)
		_wheel.draw_string(font, r.position + Vector2(0, 35), under, HORIZONTAL_ALIGNMENT_CENTER, box.x, 12, Color(1, 1, 1, 0.7))


static func _at(p: Array, z: Vector2) -> Vector2:
	return Vector2(p[2], p[3]) * z


## Where the line from `from`, this way, leaves the box around `mid`.
static func _edge(from: Vector2, dir: Vector2, mid: Vector2, box: Vector2) -> Vector2:
	var t := INF
	for k in 2:
		if absf(dir[k]) > 0.001:
			t = minf(t, (mid[k] + signf(dir[k]) * (box[k] * 0.5 + 3.0) - from[k]) / dir[k])
	return from + dir * t


static func few(v: float) -> String:
	return "0" if v == 0.0 else ("%.0f" % v if v >= 10.0 else ("%.1f" % v if v >= 1.0 else "%.2f" % v))


static func much(v: int) -> String:
	if v >= 100000000:
		return "%.0f M" % (v / 1e6)
	return "%.2f M" % (v / 1e6) if v >= 1000000 else ("%.0f k" % (v / 1e3) if v >= 10000 else str(v))


func _text(t: String, to: Control, number := false) -> Label:
	var l := Label.new()
	l.text = t
	if number:
		l.custom_minimum_size.x = 64
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	to.add_child(l)
	return l

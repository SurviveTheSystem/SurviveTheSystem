extends PanelContainer
## The main scene's Cycles tab: Earth's cycles as they turn on the small 3D planet (EvoPlanetChemistry,
## EvoPlanetRulesGpu, scene evo_living_planet.tscn), which runs here without being drawn, beside the lab's worlds,
## only while the tab is open. The worlds' own life doesn't take part in it.
## With `watch` it runs nothing: it shows the planet it is given (EvoTrackPanel).

const Blocks := preload("res://evo/core/evo_blocks.gd")
const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const PlanetView := preload("res://evo/view/evo_planet_view.gd")
const StuffGpu := preload("res://evo/gpu/evo_planet_rules_gpu.gd")
const UP := -1                                 # as a count: water that goes up (rain + what the air gained)
## Counts of EvoPlanetRulesGpu that are no reactions
enum { RAIN = 32, ROOTS, DEATH, WASH, RISE, SOAK, FIZZ, SAND, LEACH }
const OVER := 400                              # steps the numbers are an average of
const SEEDS := 0.03                            # part of the ground sown at the start
## name, colour, what is counted, places, moves.
##   place   text, slot of EvoPlanetChemistry (-1: none), where (0-1), number of `air` that says how much (-1: not known)
##   move    from, to, text, [place in EvoPlanetRulesGpu's counts, units each]..., way: 1 out, -1 back, 0 aside
const EVERY := [
	["Water", Color(0.36, 0.66, 1.0), "water molecules",
		[["Sea and ground", 1, 0.2, 0.75, -1], ["Air", 1, 0.5, 0.2, 1], ["Plants, dead matter", 0, 0.8, 0.75, -1]],
		[[0, 1, "goes up: sun, leaves, volcanoes", [[UP, 1]], 1], [1, 0, "rain", [[RAIN, 1]], -1],
		[0, 2, "plants split it", [[0, 1], [2, 3]], 0], [2, 0, "life and rot make it again", [[1, 1], [3, 2], [18, 2]], 0]]],
	["Carbon", Color(0.8, 0.84, 0.86), "carbon atoms",
		[["Air", 13, 0.5, 0.2, 13], ["Plants, dead matter", 0, 0.2, 0.58, -1], ["Limestone, shells", 3, 0.8, 0.58, -1], ["In water", 20, 0.5, 0.88, -1]],
		[[0, 1, "plants catch light", [[0, 1]], 1], [1, 0, "life and rot use it", [[1, 1], [3, 4], [2, 3]], -1], [1, 0, "wet mud uses it", [[10, 9], [13, 5]], -1],
		[0, 3, "water takes it from the air", [[SOAK, 1]], 1], [3, 0, "water gives it back", [[FIZZ, 1]], -1], [3, 2, "limestone settles", [[16, 1]], 0],
		[2, 3, "water takes limestone", [[15, 1]], 0], [0, 2, "plants make shells", [[4, 1]], 1], [2, 0, "volcanoes melt limestone", [[7, 1]], -1]]],
	["Oxygen", Color(0.98, 0.45, 0.62), "oxygen molecules",
		[["Air", 12, 0.5, 0.2, 12], ["Water", 1, 0.2, 0.75, -1], ["Nitrate", 22, 0.8, 0.75, -1], ["Acid and rust", 9, 0.5, 0.88, -1]],
		[[1, 0, "plants split water", [[0, 1]], 1], [0, 1, "life and rot breathe", [[1, 1], [3, 3], [18, 1]], -1], [0, 2, "ammonia becomes nitrate", [[17, 2], [14, 5]], -1],
		[2, 0, "roots take nitrate", [[12, 3]], 1], [0, 3, "sulfur burns, sulfide rusts", [[9, 3], [11, 9]], -1]]],
	["Nitrogen", Color(0.68, 0.6, 1.0), "nitrogen atoms",
		[["Air", 14, 0.2, 0.2, 14], ["Living matter", 2, 0.8, 0.85, -1], ["Nitrate, in water", 22, 0.2, 0.85, -1], ["Ammonia, in soil", 10, 0.8, 0.2, -1]],
		[[0, 3, "some plants fix it", [[2, 4]], 1], [3, 1, "plants use ammonia", [[18, 2]], 0], [1, 3, "rot makes ammonia", [[3, 2]], 0],
		[3, 2, "ammonia becomes nitrate", [[17, 1]], 0], [2, 1, "roots take nitrate", [[12, 2]], 0], [0, 2, "lightning", [[14, 4]], 1],
		[2, 0, "wet mud frees it", [[13, 4]], -1]]],
	["Silicon", Color(0.88, 0.76, 0.5), "units (volcanoes: blocks)",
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
const SILICON := 4                             # rock: its two ways have no common unit
const OF := [0, 1, 3, 2, 4, 5, 6, 7, 8]        # per cycle: its element, in EvoPlanetChemistry.EARTH
const GREY := Color(1, 1, 1, 0.35)
static var LOOPS := _awake()                   # EVERY, without the places and steps that are asleep (EvoPlanetChemistry.ASLEEP)

signal picked(k: int)                           # another cycle

var watch := false
var amounts := PackedInt64Array()              # units of each slot on the whole planet, if known
var loop := 1                                  # the one drawn
var world: RefCounted = null                   # EvoBlocks
var stuff: RefCounted = null
var gpu: RefCounted = null
var going := true
var rate := 30.0                               # steps per second

var _mm: MultiMesh = null                      # (where the card would draw the plants)
var _next: RefCounted = null
var _next_stuff: RefCounted = null
var _bytes := PackedByteArray()
var _task := -1
var _behind := 0.0
var _wait := 0.0
var _seen: Array = []                          # [step, counts, vapour], over the last OVER steps
var _per := PackedFloat64Array()               # per count: times per step; the last one: water that goes up

var _said := Label.new()
var _rows: Array[Button] = []                  # per loop
var _wheel := Control.new()
var _name := Label.new()
var _moves := GridContainer.new()
var _run := CheckButton.new()


## Whether cycle k waits for later.
static func asleep(k: int) -> bool:
	return Stuff.ASLEEP.has(OF[k])


static func _awake() -> Array:
	var out: Array = []
	for k in EVERY.size():
		var l: Array = EVERY[k].duplicate(true)
		out.append(l)
		if asleep(k):                                # (shown in grey, whole)
			continue
		var to := {}                                 # place in EVERY -> place here
		var places: Array = []
		for i in l[3].size():
			if l[3][i][1] < 0 or not Stuff.asleep(l[3][i][1]):
				to[i] = places.size()
				places.append(l[3][i])
		var moves: Array = []
		for m in l[4]:
			m[3] = m[3].filter(func(x): return x[0] < 0 or x[0] >= Stuff.DOES.size() or not Stuff.idle(x[0]))
			if not m[3].is_empty() and to.has(m[0]) and to.has(m[1]):
				m[0] = to[m[0]]
				m[1] = to[m[1]]
				moves.append(m)
		if places.size() == 3:                       # (one at the top, two below, whichever are left)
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
	var note := Label.new()
	note.text = "On a second planet, hidden, with simple plants. It settles after about 2,000 steps."
	note.tooltip_text = "The planet of evo_living_planet.tscn runs beside your world, only while this tab is open"
	note.mouse_filter = MOUSE_FILTER_STOP
	note.add_theme_font_size_override("font_size", 11)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size.x = 300
	note.modulate = EvoTheme.DIM
	v.add_child(note)
	note.visible = not watch
	var row := HBoxContainer.new()
	row.visible = not watch
	v.add_child(row)
	_run.text = "Run"
	_run.button_pressed = true
	_run.toggled.connect(func(on): going = on)
	row.add_child(_run)
	var speed := OptionButton.new()
	for x in [10, 30, 60]:
		speed.add_item("%d steps/s" % x)
		speed.set_item_metadata(-1, float(x))
	speed.select(1)
	speed.tooltip_text = "Faster: your world may slow down"
	speed.item_selected.connect(func(k): rate = speed.get_item_metadata(k))
	row.add_child(speed)
	var again := Button.new()
	again.text = "Start again"
	again.tooltip_text = "A new planet, with new seeds"
	again.pressed.connect(make)
	row.add_child(again)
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
	v.add_child(_name)
	_wheel.custom_minimum_size = Vector2(300, 188)
	_wheel.draw.connect(_draw_wheel)
	v.add_child(_wheel)
	_moves.columns = 3
	_moves.add_theme_constant_override("h_separation", 12)
	_moves.add_theme_constant_override("v_separation", 0)
	v.add_child(_moves)
	visibility_changed.connect(func():
		if not watch and is_visible_in_tree() and world == null and _task < 0:
			make())
	show_loop(loop)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if gpu != null and not watch:
		gpu.free_all()
	gpu = null


## The planet to show.
func follow(g: RefCounted, s: RefCounted) -> void:
	gpu = g
	stuff = s
	amounts = PackedInt64Array()
	_seen.clear()
	_per.clear()
	_show()


## A new planet, on a thread.
func make() -> void:
	if _task >= 0:
		return
	_said.text = "Making the planet…"
	_next = Blocks.new()
	var w := _next
	var s := randi() % 100000
	_task = WorkerThreadPool.add_task(func():
		_next_stuff = Stuff.earth(Stuff.USUAL)
		for u in _next_stuff.ground():
			w.blocks.append(_next_stuff.seen(u))
		w.make(1.0, null, s, 0.3)
		_bytes = w.bytes())


func _take() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if gpu != null:
		gpu.free_all()
	world = _next
	stuff = _next_stuff
	_mm = PlanetView.no_plants(world.n)
	gpu = StuffGpu.new(world, _bytes, _mm.get_rid(), stuff)
	_bytes = PackedByteArray()
	_seen.clear()
	_per.clear()
	if gpu.error != "":
		_said.text = "It can't run here: " + gpu.error
		gpu = null
		return
	gpu.sow(SEEDS)
	show_loop(loop)


func _process(d: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_take()
	if watch or gpu == null or not is_visible_in_tree():
		return
	if going:
		_behind = minf(_behind + minf(d, 0.05) * rate, 3.0)      # (too slow: it falls behind rather than freezes)
		var count := int(_behind)
		_behind -= count
		if count > 0:
			gpu.run(count)
	_wait -= d
	if _wait > 0.0:
		return
	_wait = 0.25
	var mine := gpu
	var at: int = gpu.steps
	gpu.ask("air", func(b: PackedByteArray):
		mine.air = b.to_int32_array()
		if mine == gpu:
			count(at))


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
	_name.text = "%s, in %s per step" % [LOOPS[k][0], LOOPS[k][2]]
	_name.add_theme_color_override("font_color", LOOPS[k][1])
	for c in _moves.get_children():
		_moves.remove_child(c)
		c.queue_free()
	for i in LOOPS[k][4].size():
		var n := _text(str(i + 1), _moves)
		n.add_theme_color_override("font_color", LOOPS[k][1])
		var l := _text(LOOPS[k][4][i][2], _moves)
		l.size_flags_horizontal = SIZE_EXPAND_FILL
		_text("", _moves, true)
	_show()
	picked.emit(k)


func _show() -> void:
	if gpu != null:
		_said.text = "Step %d  ·  %s plants  ·  average of the last %d steps" % [gpu.steps, much(gpu.air[20]),
				_seen[-1][0] - _seen[0][0] if not _seen.is_empty() else 0]
	for k in LOOPS.size():
		var w := ways(k)
		var top := maxf(w[0], w[1])
		_rows[k].text = "%s\n%s" % [LOOPS[k][0], "later" if asleep(k) else "–" if k == SILICON or top <= 0.0 else "%.0f %% back" % (100.0 * minf(w[0], w[1]) / top)]
	for i in LOOPS[loop][4].size():
		_moves.get_child(i * 3 + 2).text = few(amount(LOOPS[loop][4][i]))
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

extends HBoxContainer
## The Cycles page of the terrain editor's chemistry window: Earth's cycles one at a time (in grey: those that wait for later), drawn
## large, each step with its reaction and what triggers it; or all the reactions, in a list.
## why() says when each thing happens on the 3D planet, as EvoPlanetRulesGpu does it: to change with it.

const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const Loops := preload("res://evo/ui/evo_loops_panel.gd")      # (its list of the cycles)
enum { SUN, LIFE, DECAY, WATER, AIR, HEAT }
## What triggers a step: name, colour, more about it
const KINDS := [["Sun", Color(1.0, 0.84, 0.3), "light or warmth of the sun"], ["Life", Color(0.45, 0.85, 0.4), "a living plant does it"],
		["Decay", Color(0.8, 0.58, 0.36), "something died"], ["Water", Color(0.38, 0.68, 1.0), "rain, rivers, wet ground"],
		["Air", Color(0.95, 0.6, 0.85), "it meets the air"], ["Heat", Color(1.0, 0.45, 0.32), "the heat under the ground, volcanoes"]]
## What each slot of EvoPlanetChemistry is called in the equations
const NAMES := {0: "sugar", 1: "water", 2: "living matter", 3: "limestone", 4: "rock, sand", 5: "rust", 6: "dark rock",
		7: "sulfide", 8: "phosphate", 9: "acid", 10: "ammonia", 12: "oxygen", 13: "carbon gas", 14: "nitrogen gas", 15: "volcano gas",
		20: "carbon gas in water", 21: "dissolved limestone", 22: "nitrate", 23: "dissolved rock"}
const ALL := -1                                # as a cycle: all the reactions
const BOX := Vector2(150, 44)
const PILL := Vector2(66, 22)

var stuff: RefCounted = null                   # EvoPlanetChemistry
var loop := 0
var lit := -1                                  # the step under the mouse

var _picks := {}                               # cycle -> its button
var _title := Label.new()
var _about := Label.new()
var _wheel := Control.new()
var _scroll := ScrollContainer.new()
var _cards := VBoxContainer.new()
var _pills: Array[Rect2] = []                  # per step, in the drawing


func _init() -> void:
	size_flags_vertical = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 10)


func _ready() -> void:
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 120
	add_child(left)
	var group := ButtonGroup.new()
	for k in range(Loops.LOOPS.size()) + [ALL]:
		var b := Button.new()
		b.text = Loops.LOOPS[k][0] if k != ALL else "All reactions"
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = FOCUS_NONE
		b.size_flags_vertical = SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 15 if k != ALL else 13)
		if k != ALL:
			for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
				b.add_theme_color_override(c, Loops.LOOPS[k][1])
		if k != ALL and Loops.asleep(k):
			b.disabled = true
			b.tooltip_text = Stuff.LATER
		b.pressed.connect(show_loop.bind(k))
		left.add_child(b)
		_picks[k] = b
	var v := VBoxContainer.new()
	v.size_flags_horizontal = SIZE_EXPAND_FILL
	add_child(v)
	_title.add_theme_font_size_override("font_size", 18)
	v.add_child(_title)
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about.modulate = EvoTheme.DIM
	v.add_child(_about)
	var legend := HFlowContainer.new()
	legend.add_theme_constant_override("h_separation", 14)
	v.add_child(legend)
	_label("Triggered by:", legend)
	for x in KINDS:
		var l := _label("● " + x[0], legend, x[1])
		l.tooltip_text = x[2].left(1).to_upper() + x[2].substr(1)
		l.mouse_filter = MOUSE_FILTER_STOP
	var h := HBoxContainer.new()
	h.size_flags_vertical = SIZE_EXPAND_FILL
	h.add_theme_constant_override("separation", 10)
	v.add_child(h)
	_wheel.size_flags_horizontal = SIZE_EXPAND_FILL
	_wheel.size_flags_stretch_ratio = 0.9
	_wheel.custom_minimum_size.x = 400
	_wheel.draw.connect(_draw_wheel)
	_wheel.gui_input.connect(_on_wheel)
	_wheel.mouse_exited.connect(_light.bind(-1))
	h.add_child(_wheel)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = SIZE_EXPAND_FILL
	h.add_child(_scroll)
	_cards.size_flags_horizontal = SIZE_EXPAND_FILL
	_cards.add_theme_constant_override("separation", 6)
	_scroll.add_child(_cards)
	show_loop(loop)


## The chemistry to show it for.
func show_stuff(s: RefCounted) -> void:
	stuff = s
	if is_node_ready():
		var at := _scroll.scroll_vertical
		show_loop(loop)
		_scroll.set_deferred("scroll_vertical", at)


func show_loop(k: int) -> void:
	loop = k
	lit = -1
	for x in _picks:
		_picks[x].set_pressed_no_signal(x == k)
	for c in _cards.get_children():
		_cards.remove_child(c)
		c.queue_free()
	_scroll.scroll_vertical = 0
	_wheel.visible = k != ALL
	if stuff == null:
		return
	_title.text = "%s cycle" % Loops.LOOPS[k][0] if k != ALL else "All reactions"
	_title.add_theme_color_override("font_color", Loops.LOOPS[k][1] if k != ALL else EvoTheme.ACCENT)
	_about.text = "An arrow is a step, its colour is the trigger. Point at one to find it in the list." if k != ALL else "Each one, and what starts it. Both sides have the same atoms: nothing is lost."
	if not stuff.life:
		_about.text = "With this chemistry nothing lives, and the cycles stand still: %s." % stuff.why
	if k == ALL:
		for late in [false, true]:                  # (those that wait for later last, in grey)
			for r in stuff.recipes.size():
				if not stuff.recipes[r].is_empty() and Stuff.idle(r) == late:
					var c := _card("", Stuff.DOES[r], Stuff.LATER if late else "", [r])
					if late:
						c.modulate = Color(0.7, 0.7, 0.7, 0.45)
	else:
		var l: Array = Loops.LOOPS[k]
		for i in l[4].size():
			var m: Array = l[4][i]
			var c := _card(str(i + 1), m[2], "%s → %s" % [l[3][m[0]][0], l[3][m[1]][0]], m[3].map(func(x): return x[0]))
			c.mouse_entered.connect(_light.bind(i))
			c.mouse_exited.connect(_light.bind(-1))
	_wheel.queue_redraw()


## A step: its number, what it is, from where to where, and each thing that happens in it.
func _card(number: String, what: String, way: String, does: Array) -> PanelContainer:
	var c := PanelContainer.new()
	c.add_theme_stylebox_override("panel", _look(does[0], false))
	_cards.add_child(c)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	c.add_child(v)
	var row := HBoxContainer.new()
	v.add_child(row)
	var t := _label((number + "  " if number != "" else "") + what.left(1).to_upper() + what.substr(1), row)
	t.add_theme_font_size_override("font_size", 15)
	t.size_flags_horizontal = SIZE_EXPAND_FILL
	t.clip_text = true
	t.tooltip_text = t.text
	if way != "":
		_label(way, v, EvoTheme.DIM)
	for i in does.size():
		var k: int = does[i]
		var w := why(k, stuff)
		var kind: Array = KINDS[w.kind]
		if i == 0:
			_label("● " + kind[0], row, kind[1])
		else:
			v.add_child(HSeparator.new())
			_label("● " + kind[0], v, kind[1])
		var as_ := Stuff.USE if k in [Loops.ROTS, Loops.OLD] else k      # (the same reaction)
		if as_ >= 0 and as_ < Stuff.DOES.size():
			var e := _label(stuff.equation(as_), v)
			e.add_theme_font_size_override("font_size", 14)
			_wrap(e)
			_wrap(_label(words(as_, stuff), v, EvoTheme.DIM))
		var g := GridContainer.new()
		g.columns = 2
		g.add_theme_constant_override("h_separation", 8)
		g.add_theme_constant_override("v_separation", 1)
		v.add_child(g)
		for x in told(w):
			_label(x[0], g, kind[1]).size_flags_vertical = SIZE_SHRINK_BEGIN
			_wrap(_label(x[1], g))
	_through(v)
	return c


func _look(k: int, on: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.12 if on else 0.04)
	sb.border_color = KINDS[why(k, stuff).kind][1]
	sb.border_width_left = 4
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(8)
	sb.content_margin_left = 12
	return sb


func _light(i: int) -> void:
	if i == lit or loop == ALL:
		return
	lit = i
	for k in _cards.get_child_count():
		_cards.get_child(k).add_theme_stylebox_override("panel", _look(Loops.LOOPS[loop][4][k][3][0][0], k == i))
	_wheel.queue_redraw()


func _on_wheel(e: InputEvent) -> void:
	if not e is InputEventMouse:
		return
	var i := -1
	for k in _pills.size():
		if _pills[k].grow(5.0).has_point(e.position):
			i = k
	if i != lit:
		_light(i)
		if i >= 0:
			_scroll.ensure_control_visible(_cards.get_child(i))


# --- The drawing ----------------------------------------------------------------------------

func _draw_wheel() -> void:
	_pills.clear()
	if stuff == null or loop == ALL:
		return
	var z := _wheel.size
	var ink: Color = Loops.LOOPS[loop][1]
	var places: Array = Loops.LOOPS[loop][3]
	var moves: Array = Loops.LOOPS[loop][4]
	var font := get_theme_default_font()
	var two := places.size() == 2                  # (one above the other: room for the arrows between them)
	var box := Vector2(230, 50) if two else BOX
	var top := Vector2(200, BOX.y) if places.filter(func(q): return q[3] < 0.3).size() == 1 else box      # (the one arrows fan out from)
	var at: Array[Vector2] = []
	for p in places:
		at.append(Vector2(0.5, 0.14 if at.is_empty() else 0.86) * z if two else Vector2(p[2], 0.09 if p[3] < 0.3 else (0.93 if p[3] > 0.8 else p[3])) * z)
	_pills.resize(moves.size())
	var pairs := {}                                # moves between the same two places: side by side
	for i in moves.size():
		var p := Vector2i(mini(moves[i][0], moves[i][1]), maxi(moves[i][0], moves[i][1]))
		pairs[p] = pairs.get(p, []) + [i]
	for p in pairs:
		var dir := (at[p.y] - at[p.x]).normalized()
		var aside := Vector2(-dir.y, dir.x)
		var many: int = pairs[p].size()
		for q in many:
			var i: int = pairs[p][q]
			var side := q - (many - 1) * 0.5
			var off := aside * (80.0 if two else 38.0) * side
			var ends: Array[Vector2] = []
			for e in [[p.x, p.y], [p.y, p.x]]:
				var a: Vector2 = at[e[0]]
				var b: Vector2 = at[e[1]]
				var high := not two and a.y < b.y - 1.0
				var out := Vector2(50.0 * signf(roundf(b.x - a.x)), 0) if high else Vector2.ZERO      # (apart from those to the other side)
				ends.append(Loops._edge(a + out + off, (b - a).normalized(), a, top if high else box))
			var from := ends[0]
			var to := ends[1]
			var mid := from.lerp(to, 0.5 + (0.0 if two else 0.16) * side)
			if not two and absf(dir.x) < 0.1:            # (straight down, between the others)
				mid = from.lerp(to, (0.7 if dir.y > 0.0 else 0.3) + 0.12 * side)
			if moves[i][0] != p.x:
				var x := from
				from = to
				to = x
			var kind: Array = KINDS[why(moves[i][3][0][0], stuff).kind]
			var c: Color = kind[1]
			if lit >= 0 and lit != i:
				c.a = 0.25
			var d := (to - from).normalized()
			var s := Vector2(-d.y, d.x) * 9.0
			_wheel.draw_line(from, to - d * 14.0, c, 6.0 if lit == i else 3.5, true)
			_wheel.draw_colored_polygon(PackedVector2Array([to, to - d * 15.0 + s, to - d * 15.0 - s]), c)
			_pills[i] = Rect2(mid - PILL * 0.5, PILL)
			_wheel.draw_rect(_pills[i], Color(0.09, 0.105, 0.125))
			_wheel.draw_rect(_pills[i], c, false, 2.5 if lit == i else 1.5)
			_wheel.draw_string(font, _pills[i].position + Vector2(0, 16), "%d  %s" % [i + 1, kind[0]], HORIZONTAL_ALIGNMENT_CENTER, PILL.x, 13, c)
	for k in places.size():
		var size_ := top if not two and places[k][3] < 0.3 else box
		var r := Rect2(at[k] - size_ * 0.5, size_)
		_wheel.draw_rect(r, Color(0.13, 0.155, 0.18))
		_wheel.draw_rect(r, Color(ink, 0.9), false, 2.0)
		var under: String = stuff.name_of(places[k][1]) if places[k][1] >= 0 else ""
		_wheel.draw_string(font, r.position + Vector2(0, box.y * 0.5 + (-3.0 if under != "" else 5.0)), places[k][0], HORIZONTAL_ALIGNMENT_CENTER, size_.x, 14)
		_wheel.draw_string(font, r.position + Vector2(0, box.y * 0.5 + 15.0), under, HORIZONTAL_ALIGNMENT_CENTER, size_.x, 12, Color(1, 1, 1, 0.7))


# --- What it says ---------------------------------------------------------------------------

## The equation of reaction k, in words.
static func words(k: int, s: RefCounted) -> String:
	var sides := [PackedStringArray(), PackedStringArray()]
	for x in Stuff.ALL:
		var v: int = s.amount(k, x)
		if v != 0:
			sides[int(v > 0)].append(NAMES.get(x, s.name_of(x)))
	return "%s → %s" % [" + ".join(sides[0]), " + ".join(sides[1])] if not s.recipes[k].is_empty() else ""


## The lines of why(), as [title, text].
static func told(w: Dictionary) -> Array:
	return [["Trigger", w.starts], ["Faster", w.faster], ["Stops", w.stops]]


## What triggers reaction k of EvoPlanetChemistry (or UP, RAIN ... SAND of EvoLoopsPanel: moves, no reaction), what makes it
## faster and what stops it.
static func why(k: int, s: RefCounted) -> Dictionary:
	var ice := "%.0f °C" % (s.melts - 273.15)
	var few := not Stuff.ASLEEP.is_empty()         # (no acid, limestone... for now)
	var ice_too := "Also where it is frozen (below %s)." % ice
	match k:
		Stuff.LIGHT:
			return _why(SUN, "Light falls on a plant's leaves, and its roots find water.",
					"Wide crown, no shade, more carbon gas (half speed at 0.3 M units in the air, full at 0.8 M, 1.3 x at 3 M; a planet of 128 x 128 m: a quarter of these), and %.0f to %.0f °C.%s" % [s.melts - 261.15, minf(s.melts + 50.0, s.boils) - 283.15, "" if few else " Acid and volcano gas in the air slow it."],
					"No carbon gas, too little water in the ground (they need it for the sugar and to breathe out), the plant is under water, or its store is full. " + ice_too)
		Stuff.USE:
			return _why(LIFE, "Living bodies burn sugar for energy, all the time: it is the same sugar their leaves made or they ate.",
					"Bigger and more active plants.",
					"No oxygen: living costs up to 4 x more sugar below 0.1 M units. " + ice_too)
		Loops.ROTS:
			return _why(DECAY, "What died lies on the ground or in it, and rots: the same reaction as in living bodies.",
					"More dead matter, and warm, damp ground. Twice as fast for each 10 °C more, about 7 × slower where it is dry, 4 × slower where it is soaked or under water (no air gets in: peat), and slower the deeper they lie.",
					"No oxygen, or nothing dead. " + ice_too)
		Loops.DIES:
			return _why(LIFE, "A plant dies: its body goes to the ground little by little, a part of it (its roots) into the ground.",
					"Old age, too little light or water, many plants close together.",
					"Nothing dies.")
		Stuff.BUILD:
			return _why(LIFE, "A plant that can fix nitrogen grows, and finds too little ammonia, nitrate or living matter in the ground. Of the planet's own simple plants only some kinds can: it passes to their seeds. The lab's plants all can, and burn sugar for it (rule fixing_cost). It uses the ammonia at once.",
					"More of these plants. It is dear: much sugar is used up, so where the ground has ammonia or nitrate the others win.",
					"The plant has too little sugar%s, or the air has no nitrogen. " % (" or water" if few else ", water or phosphate") + ice_too)
		Stuff.ROT:
			return _why(DECAY, "A plant died or lost a part. It rots where it lies, or in the top block of the ground, and its nitrogen becomes ammonia, which the ground holds.",
					"Wet: about 7 × faster than dry, on the ground and in its top block. Deeper it doesn't rot.",
					"No oxygen. " + ice_too)
		Stuff.HARDEN:
			return _why(LIFE, "A plant that grows a shell reaches dark rock with its roots.",
					"More plants with much shell in their mix.",
					"No dark rock within reach, or no carbon gas. " + ice_too)
		Stuff.WEATHER:
			return _why(WATER, "Dark rock lies in the top block, and its water holds carbon gas. What it gives goes away with the water.",
					"More dark rock in the block, and wetter (up to 40 units of water).",
					"Dry ground, ground under water, or no carbon gas in its water. " + ice_too)
		Stuff.MELT:
			return _why(HEAT, "Heat reaches limestone, anywhere in the upper 4 blocks of the ground. Also when sea floor goes down to a volcano.",
					"More blocks with limestone. It tries about 10 places per step.",
					"No limestone, or no sand in the same block. Ice doesn't stop it: its carbon gas warms a frozen planet again.")
		Stuff.FUME:
			return _why(HEAT, "Sea floor with sulfide and water in it goes down to a volcano (about 1 block in 4 steps).",
					"More sulfide on the sea floor: such blocks go first.",
					"No water at least half a block deep, or no sulfide under it.")
		Stuff.SMOKE:
			return _why(AIR, "Volcano gas is in the air, with oxygen.",
					"More volcano gas: 0.3 % of it burns at each step.",
					"No volcano gas, or no oxygen.")
		Stuff.SINK:
			return _why(WATER, "Acid from the rain, rust and dead matter meet in wet ground, or in the mud under water.",
					"More acid, and wetter ground.",
					"One of the three is missing in the block, or it is dry. " + ice_too)
		Stuff.RUST:
			return _why(AIR, "Sulfide lies in the top block, in the open air. It needs no water.",
					"More sulfide in the block.",
					"It is buried or under water, or there is no oxygen. " + ice_too)
		Stuff.FEED:
			return _why(LIFE, "A plant grows, and its roots find nitrate in the ground's water. Every plant can.",
					"More nitrate, longer roots, more plants that grow.",
					"No nitrate within reach, or the plant has too little sugar. " + ice_too)
		Stuff.NITRIFY:
			return _why(AIR, "Ammonia lies in ground where air gets in: the upper 8 blocks. On Earth bacteria do it. Also in open water, and a little at the top of the mud under it.",
					"More ammonia, and moist ground, not soaked.",
					"Soaked ground, or no oxygen. " + ice_too)
		Stuff.EAT:
			return _why(LIFE, "A plant grows, and its roots find ammonia in the ground, or it has just fixed some. Every plant can use it.",
					"More ammonia, longer roots, more plants that grow. It costs a little less sugar than nitrate.",
					"No ammonia within reach, or the plant has too little sugar. " + ice_too)
		Stuff.FREE:
			return _why(WATER, "Nitrate in soaked ground, or in the mud under water, where no air gets in: what rots there takes its oxygen from the nitrate.",
					"More nitrate, and wetter ground.",
					"Dry ground (less than a fifth of the water it can hold), or no dead matter in or on it. " + ice_too)
		Stuff.FLASH:
			return _why(SUN, "Lightning, in the rain under a thick cloud. The sun made the cloud.",
					"More rain.",
					"No rain, or no nitrogen or oxygen in the air.")
		Stuff.DISSOLVE:
			return _why(WATER, "Water with carbon gas in it touches limestone, at the top of the ground or on the sea floor.",
					"More limestone, and more carbon gas in the water.",
					"The water is full of it already, or holds no carbon gas. " + ice_too)
		Stuff.CRUST:
			return _why(WATER, "Water holds more dissolved limestone than it can keep: it dries up, or its carbon gas leaves.",
					"The more there is too much.",
					"The water can still keep it. " + ice_too)
		Loops.HUMUS:
			return _why(DECAY, "Dead matter rots in the ground: a part of it (rule humus, 10 %) becomes humus instead of carbon gas.",
					"More dead matter in the ground, and what makes it rot faster: warm and damp.",
					"No oxygen, or nothing in the ground that rots. " + ice_too)
		Loops.OLD:
			return _why(DECAY, "Humus rots too, 10 × slower than fresh dead matter. Until then it helps the ground hold water.",
					"Warm, damp ground, near the top.",
					"No oxygen, or no humus. " + ice_too)
		Loops.SOAK:
			return _why(AIR, "Water at the surface holds less carbon gas than it could.",
					"More carbon gas in the air, colder water. Wet ground takes 8 × more than the sea: things rot in it.",
					"Water and air are even. " + ice_too)
		Loops.FIZZ:
			return _why(AIR, "Water at the surface holds more carbon gas than it can: it got warmer, dries up, or comes out of the ground.",
					"Less carbon gas in the air, warmer water.",
					"Water and air are even. " + ice_too)
		Loops.SAND:
			return _why(WATER, "Water holds dissolved rock (silica): little by little it settles as sand.",
					"More of it: above 3 units per full block of water.",
					"Little of it is left in the water. " + ice_too)
		Loops.LEACH:
			return _why(WATER, "Water touches rock, at the top of the ground or on the sea floor, and takes a little of it.",
					"More carbon gas in the water, more water in the block.",
					"The water holds 3 units per full block already, or the ground is dry. " + ice_too)
		Loops.UP:
			return _why(SUN, "Water or wet ground lies open to the air. Leaves let out up to 4 units for each unit of sugar they make.",
					"Warmer, wetter ground, drier air, more leaves.",
					"The air is full of vapour (leaves let out less then). Warm air holds more. " + ice_too)
		Loops.DRY_W:
			return _why(SUN, "Seas, lakes and puddles lie open to the air.",
					"Warmer, drier air, more open water.",
					"The air is full of vapour: warm air holds more. " + ice_too)
		Loops.DRY_G:
			return _why(SUN, "Wet ground lies open to the air. Also where something takes the place of its water.",
					"Warmer, drier air, wetter ground.",
					"Dry ground, or air full of vapour. " + ice_too)
		Loops.LEAF:
			return _why(LIFE, "Leaves work in the light, and let out water that the roots bring up: 4 units per unit of energy's sugar in dry air, less in moist air, never under 1.",
					"More leaves, more light, drier air.",
					"No water within the roots' reach (4 blocks down): the leaves stop, and the plant starves. " + ice_too)
		Loops.DRINK:
			return _why(LIFE, "A plant grows: its body needs water. Also for its next body and its seeds.",
					"Plants that grow fast, more roots.",
					"No water within reach, or no energy to grow. " + ice_too)
		Loops.DROP:
			return _why(LIFE, "A dead plant is gone after a while (rule decay_time, 30 s): the water it still holds goes into the tiles under it, as many as it still covers.",
					"Many plants that die, moist air: they dry slowly, and more is left.",
					"Nothing dies, or the air is so dry that nothing is left.")
		Loops.DEAD_DRY:
			return _why(DECAY, "A plant is dead: its water goes into the air above it.",
					"Dry air: up to 10 % per second (rule decay_rate).",
					"Nothing dead, or the air there is full of water. " + ice_too)
		Loops.SOAK_IN:
			return _why(WATER, "Open water lies on ground, or beside it, that has room for it.",
					"More open water, dry ground with much room (sand, not solid rock).",
					"The ground is full, or it is obsidian or solid rock. " + ice_too)
		Loops.SPRING:
			return _why(WATER, "Ground so full of water that it can't hold more meets an open place: a slope, a hole, a lake.",
					"Wetter ground, more slopes.",
					"The ground can still hold its water. " + ice_too)
		Loops.RAIN, Loops.RAIN_G:
			return _why(WATER, "The air there is 85 % full of vapour (97 % over water): a cloud. It rains until the air is down to 70 %. The rain fills the ground block, or the lake, it falls on.",
					"Wind from a lake or a forest, a slope the wind climbs (high air is colder and holds less: half for each 8 m), a colder place: rain falls where warm, wet air reaches the cold edges of the map.",
					"Dry air: far from water, or behind a hill. Also ground that is already full of water, or the sea boils (above %.0f °C). %s" % [s.boils - 273.15, ice_too])
		Loops.ROOTS:
			return _why(LIFE, "A plant grows: it needs 1 phosphate for 6 living matter.",
					"Longer roots, more phosphate in the ground. From hard rock it is slow.",
					"No phosphate within reach, or the plant has too little store. " + ice_too)
		Loops.DEATH:
			return _why(DECAY, "A plant dies, or loses a part of itself. Seeds that land in a bad place too.",
					"More plants, and more active ones.",
					"No plants.")
		Loops.WASH:
			return _why(WATER, "Thin water runs over the ground and takes some of it along.",
					"More rain. Soil goes faster than bare rock%s." % ("" if few else ", soft limestone faster than quartz"),
					"No running water: in still or deep water it sinks instead. " + ice_too)
		Loops.RISE:
			return _why(HEAT, "The heat under the ground takes a block of sea floor down, and it comes up at a volcano (about 1 block in 4 steps).",
					"Nothing changes its speed. Blocks with %sdead matter go first." % ("" if few else "limestone, sulfide or "),
					"No water at least half a block deep, or the volcanoes reach the top of the world.")
	return _why(AIR, "", "", "")


static func _why(kind: int, starts: String, faster: String, stops: String) -> Dictionary:
	return {"kind": kind, "starts": starts, "faster": faster, "stops": stops}


# --- Pieces ---------------------------------------------------------------------------------

func _label(t: String, to: Control, c := Color.WHITE) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_color_override("font_color", c)
	to.add_child(l)
	return l


func _wrap(l: Label) -> void:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = SIZE_EXPAND_FILL


## The mouse goes through to the card.
func _through(n: Control) -> void:
	n.mouse_filter = MOUSE_FILTER_PASS if n is Label and n.tooltip_text != "" else MOUSE_FILTER_IGNORE
	for c in n.get_children():
		_through(c)

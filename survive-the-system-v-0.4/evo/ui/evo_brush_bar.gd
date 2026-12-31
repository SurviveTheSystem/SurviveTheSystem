extends VBoxContainer
## The terrain brush: which tool, which element, how wide and how strong. Two rows, for the bar at the bottom of
## the terrain editor and of the main scene. It also works on a running planet (start, hand); on a still terrain
## the editor does.

const Land := preload("res://evo/core/evo_land.gd")
const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const StuffGpu := preload("res://evo/gpu/evo_planet_rules_gpu.gd")
const MatterPanel := preload("res://evo/ui/evo_matter_panel.gd")

enum { RAISE, LOWER, SMOOTH, FLATTEN, ELEMENT, MIX = 20, INSPECT = 21, NONE = 22 }     # NONE: none is lit (click the lit one again)
const TOOLS := [
	["Raise", "The ground goes up: new rock comes in under it. Its top, and what is on it, stay the same (Shift: lower)"],
	["Lower", "The ground goes down: rock is taken out from under it. Its top, and what is on it, stay the same (Shift: raise)"],
	["Smooth", "Softens bumps and cliffs, with rock put in or taken out under the ground"],
	["Flatten", "Brings the ground to the height where the stroke started, with rock put in or taken out under it"],
]
## The compound each element is first added as (EvoPlanetChemistry's slots): H, C, N, O, Si, Fe, Ca, S, P
const FIRST := [1, 0, 2, 4, 4, 5, 3, 7, 8]
## What each compound of the ground is (EvoPlanetChemistry's slots)
const NAMES := ["sugar, wood, dead plants", "water", "humus, old remains of life", "limestone", "rock, sand", "rust", "dark rock", "iron sulfide", "phosphate", "acid", "ammonia, held by the ground", "no element in it"]
const FORMS_AIR := {12: "oxygen, in the air", 13: "carbon gas, in the air", 14: "nitrogen gas, in the air"}
const GAS_AT := 120000.0                       # units of a gas per second, x Amount
const HOLD := 0.5                              # s the mouse stays at one place before more layers come...
const AGAIN := 0.25                            # ...and between them

## What each tool does to the elements, while it is used on a running planet
const DOES := {RAISE: "adds rock (Si, O) from below, the top stays", LOWER: "takes rock (Si, O) from below, the top stays",
		SMOOTH: "adds or takes rock from below", FLATTEN: "adds or takes rock from below", MIX: "stirs the upper 4 blocks, nothing added or taken"}

signal picked                                  # a tool or an element
signal all_out                                 # "Remove all" pressed

var tool := RAISE
var element := 0                               # of EvoPlanetChemistry.EARTH, for the ELEMENT tool
var compound := 1                              # what is added to have it: a slot of EvoPlanetChemistry
var removing := false
var radius := HSlider.new()
var strength := HSlider.new()                  # (for the ground tools)
var amount := HSlider.new()                    # (for an element: how full a block gets, 0-1)
var gradient := HSlider.new()                  # (for an element: 0 as much everywhere, 1 nothing at the edge)
var layers := 1                                # blocks this stroke puts on each other, so far
var as_ := OptionButton.new()                  # in which compound it is added
var out := Button.new()                        # Remove all
var said := Label.new()                        # what is under the mouse, news
var level := 0.0                               # Flatten: the height wanted
var reach := 1.0                               # blocks of the planet per m of the radius (a planet laid over a smaller world: more)

var _stuff: RefCounted = Stuff.earth(Stuff.USUAL)    # (the names of the compounds)
var _buttons := {}                             # what pick() takes -> its button
var _way: Array[Button] = []                   # add, remove
var _only: Array[Control] = []                 # shown for an element only
var _ground: Array[Control] = []               # ...for the other tools only
var _at := Vector3.INF                         # where the mouse stays in this stroke, and for how long
var _still := 0.0


func _ready() -> void:
	add_theme_constant_override("separation", 4)
	var row := _row()
	for k in TOOLS.size():
		_tool_button(row, k, TOOLS[k][0], TOOLS[k][1])
	_tool_button(row, MIX, "Mix", "Stirs the upper 4 blocks into one mix. To mix two things: add one on the other, then Mix")
	_tool_button(row, INSPECT, "Look", "Shows what the block under the mouse is made of, and the water in it and on it. Changes nothing")
	row.add_child(VSeparator.new())
	for e in Stuff.EARTH.size():
		var b := _tool_button(row, ELEMENT + e, Stuff.EARTH[e][0], MatterPanel.called(e).capitalize() + ": add it or take it away")
		b.custom_minimum_size.x = 32
		if Stuff.ASLEEP.has(e):
			b.disabled = true
			b.tooltip_text = MatterPanel.called(e).capitalize() + ". " + Stuff.LATER
	row = _row()
	for k in 2:
		var b := Button.new()
		b.text = ["Add", "Remove"][k]
		b.tooltip_text = ["The element comes on top: the ground rises (Shift: remove)", "Every compound with this element goes: the ground sinks (Shift: add)"][k]
		b.toggle_mode = true
		b.focus_mode = FOCUS_NONE
		b.pressed.connect(func():
			removing = k == 1
			pick(ELEMENT + element))
		_way.append(b)
		_only.append(b)
		row.add_child(b)
	as_.tooltip_text = "It is added as this compound. " + ("" if Stuff.asleep(Stuff.NITRATE) else "Nitrate needs water to dissolve in. ") + "A gas goes to all the air, wherever you brush"
	as_.custom_minimum_size.x = 170
	as_.clip_text = true
	as_.fit_to_longest_item = false
	as_.focus_mode = FOCUS_NONE
	as_.item_selected.connect(func(k): compound = as_.get_item_id(k))
	row.add_child(as_)
	out.text = "Remove all"
	out.tooltip_text = "Takes the picked element out of the whole planet: ground, rock, water and air (Undo brings it back)"
	out.focus_mode = FOCUS_NONE
	out.pressed.connect(all_out.emit)
	row.add_child(out)
	var line := VSeparator.new()
	row.add_child(line)
	_only.append_array([as_, line])
	_slider(row, radius, "Radius", 1, 60, 12, "m. Ctrl + wheel changes it too", " m")
	_ground = _slider(row, strength, "Strength", 0.5, 30, 6, "How fast the ground moves (m/s)", "")
	_only.append_array(_slider(row, amount, "Amount", 0.05, 1, 1, "How full each block gets: 1 = 200 units, 0.5 = 100. One click is one layer; hold still for more layers. (A gas: how fast it comes)", "", 0.05))
	_only.append_array(_slider(row, gradient, "Gradient", 0, 1, 0, "0: a flat disc, as much everywhere. 1: a hill, less and less towards the edge", "", 0.05))
	said.add_theme_font_size_override("font_size", 12)
	said.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	said.clip_text = true
	said.modulate = EvoTheme.DIM
	add_child(said)
	live(false)
	pick(RAISE)


func _row() -> HBoxContainer:
	var r := HBoxContainer.new()
	r.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(r)
	return r


func _tool_button(row: Control, k: int, t: String, tip: String) -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.toggle_mode = true
	b.focus_mode = FOCUS_NONE
	b.pressed.connect(func(): pick(k if b.button_pressed else NONE))
	_buttons[k] = b
	row.add_child(b)
	return b


func _slider(row: Control, s: HSlider, t: String, lo: float, hi: float, at: float, tip: String, unit: String, step := 0.5) -> Array[Control]:
	var l := Label.new()
	l.text = t
	l.modulate = EvoTheme.DIM
	row.add_child(l)
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = at
	s.focus_mode = FOCUS_NONE
	s.tooltip_text = tip
	s.custom_minimum_size.x = 60
	s.size_flags_vertical = SIZE_SHRINK_CENTER
	row.add_child(s)
	var n := Label.new()
	n.custom_minimum_size.x = 34
	n.text = str(at) + unit
	s.value_changed.connect(func(x): n.text = str(x) + unit)
	row.add_child(n)
	return [l, s, n]


func formula(s: int) -> String:
	return "Obsidian" if s == Stuff.GLASS else _stuff.name_of(s)


## Button k: a height tool, or an element.
func pick(k: int) -> void:
	tool = k if k >= MIX else mini(k, ELEMENT)
	if tool == ELEMENT and (element != k - ELEMENT or as_.item_count == 0):
		element = k - ELEMENT
		as_.clear()
		for s in Land.SLOTS + FORMS_AIR.size() + 1:
			if s > Land.SLOTS + 2:
				s = Stuff.NITRATE
			var has: Array = Stuff.EARTH_HAS[s]
			if element < has.size() and has[element] > 0 and not Stuff.asleep(s) and not (s == Stuff.BODY and Stuff.plain()):
				as_.add_item("as %s, %s" % [formula(s), NAMES[s] if s < Land.SLOTS else FORMS_AIR.get(s, "nitrate, in water")], s)
		for x in as_.item_count:                  # (oxygen: rock, rather than water)
			if as_.get_item_id(x) == FIRST[element]:
				as_.select(x)
		compound = as_.get_selected_id()
	for c in _only:
		c.visible = tool == ELEMENT
	for c in _ground:
		c.visible = tool != ELEMENT
	for b in 2:
		_way[b].set_pressed_no_signal(removing == (b == 1))
	as_.disabled = removing
	for b in _buttons:
		_buttons[b].set_pressed_no_signal(b == k)
	picked.emit()


## Whether it works on a running planet: some tools need one.
func live(on: bool) -> void:
	if _buttons.is_empty():                        # (not built yet: _ready does it)
		return
	_buttons[MIX].visible = on
	_buttons[INSPECT].visible = on
	if not on and tool in [MIX, INSPECT]:
		pick(RAISE)


func takes() -> bool:
	return removing != Input.is_key_pressed(KEY_SHIFT)


## Of the ring on the ground.
func colour() -> Color:
	if tool == MIX:
		return Color(0.8, 0.7, 1)
	if tool != ELEMENT:
		return Color(1, 1, 0.6)
	return Color(1, 0.55, 0.45) if takes() else Color(0.6, 1, 0.7)


# --- On a running planet ------------------------------------------------------------------------

## A stroke starts at p. False: the bare obsidian is there, which only an element covers.
func start(planet: Node3D, p: Vector3) -> bool:
	if tool == NONE:
		return true
	level = planet.gpu.height_now(p)               # (what is drawn may be a little late)
	planet.gpu.hand_start()
	begin()
	return tool >= ELEMENT or level > 1.0


## A new stroke with an element: one layer.
func begin() -> void:
	layers = 1
	_at = Vector3.INF
	_still = 0.0


## Units each column gets, or loses, in this stroke so far, in the middle of the brush; the mouse is at p for d seconds more.
func units(p: Vector3, d: float) -> float:
	if _at == Vector3.INF or Vector2(p.x - _at.x, p.z - _at.z).length() > 1.0:
		_at = p
		_still = 0.0
	_still += d
	if _still >= HOLD:
		_still -= AGAIN
		layers += 1
	return layers * per_block()


func per_block() -> float:
	return roundf(amount.value * Land.FULL)


## The brush at p for d seconds.
func hand(planet: Node3D, p: Vector3, d: float) -> void:
	var r := radius.value * reach
	if tool in [INSPECT, NONE]:
		return
	if tool == MIX:
		planet.hand(StuffGpu.MIX, p, r, strength.value * d)
		return
	if tool != ELEMENT:
		var what := tool
		if Input.is_key_pressed(KEY_SHIFT) and what <= LOWER:
			what = LOWER - what
		planet.hand([StuffGpu.UP, StuffGpu.DOWN, StuffGpu.SMOOTH, StuffGpu.FLATTEN][what], p, r, strength.value * d * (1.0 if what <= LOWER else 0.5), 0, 0, level)
		return
	if not takes() and compound >= Stuff.AIRY and compound < Stuff.LOST:
		planet.hand(StuffGpu.GAS, p, r, amount.value * d * GAS_AT, compound)
		return
	if not takes():
		planet.hand(StuffGpu.ADD, p, r, units(p, d), compound, int(per_block()), gradient.value)
		return
	var mask := 0
	var with := Land.atoms_in(element)
	for s in Land.SLOTS:
		if with[s] > 0.0:
			mask |= 1 << s
	for s in range(Stuff.LOST, Stuff.ALL):         # (and what its water has dissolved)
		if element < Stuff.EARTH_HAS[s].size() and Stuff.EARTH_HAS[s][element] > 0:
			mask |= 1 << s
	planet.hand(StuffGpu.TAKE, p, r, units(p, d), 0, mask, gradient.value)

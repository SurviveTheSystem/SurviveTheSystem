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
const GAS_AT := 20000.0                        # units of a gas per second, x Strength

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
var strength := HSlider.new()
var as_ := OptionButton.new()                  # in which compound it is added
var out := Button.new()                        # Remove all
var said := Label.new()                        # what is under the mouse, news
var level := 0.0                               # Flatten: the height wanted
var reach := 1.0                               # blocks of the planet per m of the radius (a planet laid over a smaller world: more)

var _stuff: RefCounted = Stuff.earth(Stuff.USUAL)    # (the names of the compounds)
var _buttons := {}                             # what pick() takes -> its button
var _way: Array[Button] = []                   # add, remove
var _only: Array[Control] = []                 # shown for an element only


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
	_slider(row, strength, "Strength", 0.5, 30, 6, "How fast the ground moves (m/s), or an element comes and goes (x 10 units/s)", "")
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


func _slider(row: Control, s: HSlider, t: String, lo: float, hi: float, at: float, tip: String, unit: String) -> void:
	var l := Label.new()
	l.text = t
	l.modulate = EvoTheme.DIM
	row.add_child(l)
	s.min_value = lo
	s.max_value = hi
	s.step = 0.5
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
	return tool >= ELEMENT or level > 1.0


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
	var much := strength.value * 10.0 * d * Land.LAYER       # (as on a terrain)
	if not takes() and compound >= Stuff.AIRY and compound < Stuff.LOST:
		planet.hand(StuffGpu.GAS, p, r, strength.value * d * GAS_AT, compound)
		return
	if not takes():
		planet.hand(StuffGpu.ADD, p, r, much, compound)
		return
	var mask := 0
	var with := Land.atoms_in(element)
	for s in Land.SLOTS:
		if with[s] > 0.0:
			mask |= 1 << s
	for s in range(Stuff.LOST, Stuff.ALL):         # (and what its water has dissolved)
		if element < Stuff.EARTH_HAS[s].size() and Stuff.EARTH_HAS[s][element] > 0:
			mask |= 1 << s
	planet.hand(StuffGpu.TAKE, p, r, much, 0, mask)

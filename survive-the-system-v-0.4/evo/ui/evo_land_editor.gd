extends Control
## The terrain editor (scene evo_terrain_editor.tscn, run it with F6, or opened over the main scene
## from its Terrain tab: `embedded`): raise, lower, smooth or
## flatten the ground, add or remove an element, save it, load it here or in the main scene.
## Run: the terrain becomes a 3D planet with simple plants and is followed (EvoTrackPanel); Stop: back to
## the terrain, as it was.
## Left drag: the brush. Right drag: turn. Wheel: zoom. WASD: move. Shift: raise <-> lower, add <-> remove.

const Land := preload("res://evo/core/evo_land.gd")
const Earths := preload("res://evo/core/evo_earths.gd")
const MatterPanel := preload("res://evo/ui/evo_matter_panel.gd")
const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const PlanetView := preload("res://evo/view/evo_planet_view.gd")
const Blocks := preload("res://evo/core/evo_blocks.gd")
const Loops := preload("res://evo/ui/evo_loops_panel.gd")
const BrushBar := preload("res://evo/ui/evo_brush_bar.gd")
const TileCard := preload("res://evo/ui/evo_tile_card.gd")
const TrackPanel := preload("res://evo/ui/evo_track_panel.gd")
const LandView := preload("res://evo/view/evo_land_view.gd")
enum { RAISE, LOWER, SMOOTH, FLATTEN, ELEMENT }
const UNDOS := 40
const SOWN := 0.03                             # Run: part of the ground sown
const HARD := "Obsidian can't be raised or dug: add an element on it"
const THIN := 2.0                              # m of layer: under that, taking an element reaches the rock below
const LEAST := 1.0                             # m of layer that always stays
const LOOSE := 50.0                            # dry units per block: looser ground packs together
const DEEPEST := 30.0                          # m of layer at most
const GASES := {13: "carbon gas: plants eat it, it keeps the planet warm", 12: "what one breathes", 14: "bodies are built from it",
		1: "water vapour: it becomes rain", 9: "acid gas: it dims the light, and comes down with the rain", 15: "volcano gas: it burns to acid"}
const Moment := preload("res://evo/core/evo_moment.gd")
const StuffGpu := preload("res://evo/gpu/evo_planet_rules_gpu.gd")
const NEAR := Stuff.NEAR
const FAR := Stuff.FAR
const SUN_TIP := Stuff.SUN_TIP
const MOST_AIR := 500.0                        # M units

signal used(l: RefCounted)                      # embedded: saved, to be put under the world
signal closed

var embedded := false                          # over the main scene, which gave it `land` (set both before it is added)
var opened := false                            # `land` is one that was there: what it holds is kept

var land: RefCounted = Land.new()
var tile := TileCard.new()                     # running: what the block under the mouse holds
var brush := BrushBar.new()                    # the tools, at the bottom; what it says:
var tool: int:
	get: return brush.tool
	set(v): brush.tool = v
var element: int:
	get: return brush.element
var compound: int:
	get: return brush.compound
	set(v): brush.compound = v
var removing: bool:
	get: return brush.removing
	set(v): brush.removing = v
var _radius: HSlider:
	get: return brush.radius
var _strength: HSlider:
	get: return brush.strength
var _as: OptionButton:
	get: return brush.as_

var _shown := LandView.new()
var _view := SubViewport.new()
var _holder := SubViewportContainer.new()
var _cam := Camera3D.new()
var _yaw := 0.6
var _pitch := 0.85
var _far := 230.0
var _aim := Vector3(100, 0, 100)
var _size := SpinBox.new()
var _name := LineEdit.new()
var _list := OptionButton.new()
var _undo_btn := Button.new()
var _redo_btn := Button.new()
var _ask := ConfirmationDialog.new()
var _then := Callable()                        # what the question's OK does
var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []
var _stroke := false
var _before := PackedFloat32Array()            # heights when the stroke started
var _pond_before := PackedFloat32Array()       # and the water on them
var _top := PackedFloat32Array()               # the ground or the water on it, as before the stroke: the mouse aims at it
var _level := 0.0                              # Flatten: the height wanted
var _last := Vector3.INF                       # the brush's last place in this stroke
var _file := ""                                # the save this terrain is
var _dirty := false
var _look := OptionButton.new()                # colours: true, or of an element
var _look_said := Label.new()
var _scale := TextureRect.new()
var _holds := Label.new()                      # right: what the ground under the mouse is made of
var _totals := GridContainer.new()             # atoms in the whole planet
var _counted := 0                              # hash of the terrain they were counted for
var _count_task := -1
var _count_wait := 0.0
var _count_late := false
var _count_out := {}
var total := PackedInt64Array()                # the same, as numbers
var _mass := PackedFloat32Array()              # a stroke with an element: units in the whole layer, per point and compound
var _laid := PackedFloat32Array()              # ...units it brought or took there
var _known := PackedByteArray()                # points whose _mass is filled in
var _gases := {}                               # slot -> SpinBox
var _warm := Label.new()
var _follow_pick := CheckBox.new()
var _sun := HSlider.new()
var _sun_run := HSlider.new()                 # the same for the running planet only
var _held := -1                                # that point
var _look_wait := 0.0
var _sides: Array[Control] = []                # World and Planet: opened from the top bar
var _side_btns: Array[Button] = []
var _still: Array[Control] = []                # only for the terrain, not for a running planet
var _news := ""                                # the last thing said
var _news_bad := false
var _spot := "Point at the ground"             # what is under the mouse
var _bottom: PanelContainer = null
var _about: PanelContainer = null              # what the ground under the mouse is made of
var _planet: Node3D = null                     # EvoPlanetView, while it runs
var _track: PanelContainer = null
var _shown_was := -1                           # the colours before
var _bar: Control = null
var _run := Button.new()
var _pause := Button.new()
var _speed := OptionButton.new()
var _plants_on := CheckBox.new()
var _clouds_on := CheckBox.new()
var _edit_on := CheckBox.new()
var _track_on := CheckBox.new()
var _moment := LineEdit.new()
var _moments := OptionButton.new()
var _keep_row := HBoxContainer.new()
var _saving := -1                              # a moment being written (a task)
var _saved_out := {}
var _kept := 0                                 # _planet.edited when the last moment was saved
var _chem_btn := Button.new()
var _chem_window: PanelContainer = null        # the chemistry, open: to view, edit, load


func _ready() -> void:
	theme = EvoTheme.make()
	_holder.stretch = true
	_holder.set_anchors_preset(PRESET_FULL_RECT)
	_holder.gui_input.connect(_on_view_input)
	add_child(_holder)
	_view.own_world_3d = true
	_view.msaa_3d = Viewport.MSAA_4X
	_holder.add_child(_view)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.5, 0.62, 0.72)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.75, 0.85, 1.0)
	env.environment.ambient_light_energy = 0.45
	_view.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.75, 0.6, 0.0)
	sun.light_energy = 1.1
	_view.add_child(sun)
	_cam.far = 8000.0
	_view.add_child(_cam)
	_view.add_child(_shown)
	_sides.append(_panel())
	add_child(_sides[0])
	if not land.chem.has("elements"):             # (new, or from before Earth's nine elements)
		land.use_earth(Earths.earth())
	_sides.append(_matter_panel())
	add_child(_sides[1])
	add_child(_run_bar())
	_bottom = PanelContainer.new()
	_bottom.add_child(brush)
	add_child(_bottom)
	_bottom.set_anchors_and_offsets_preset(PRESET_CENTER_BOTTOM, PRESET_MODE_MINSIZE, 10)
	_bottom.grow_horizontal = GROW_DIRECTION_BOTH
	_bottom.grow_vertical = GROW_DIRECTION_BEGIN
	tile.formula = brush.formula
	brush.picked.connect(func():
		_on_pick()
		_bottom.reset_size())
	brush.all_out.connect(take_all)
	add_child(_ask)
	_ask.confirmed.connect(func(): _then.call())
	_shown.lines(1.0)
	_pick(RAISE)
	_scale.hide()
	_look_said.hide()
	if opened:
		_name.text = land.name
		_file = land.name if FileAccess.file_exists(Land.path_of(land.name)) else ""
	_fill_list()
	_fill_moments()
	_show_all()
	if opened:
		_say("Opened “%s”" % land.name)
	else:
		_say("New terrain, not saved yet")


# --- Layout ---------------------------------------------------------------------------------

func _panel() -> Control:
	var side := MarginContainer.new()
	side.set_anchors_preset(PRESET_LEFT_WIDE)
	side.custom_minimum_size.x = 330
	side.offset_top = 52                          # (under the bar)
	side.mouse_filter = MOUSE_FILTER_IGNORE
	for m in ["left", "top", "bottom"]:
		side.add_theme_constant_override("margin_" + m, 10)
	var p := PanelContainer.new()
	p.size_flags_vertical = SIZE_SHRINK_BEGIN
	side.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 3)
	p.add_child(v)
	var row: HBoxContainer
	_title(v, "Terrain")
	row = _row(v, "Side (m)", "The world's side. Changing it stretches the terrain; heights stay")
	_size.min_value = 50
	_size.max_value = 1000
	_size.step = 1
	_size.value = land.size
	_size.value_changed.connect(func(x: float):
		_keep()
		land.size = x
		_show_all())
	row.add_child(_size)
	row = HBoxContainer.new()
	v.add_child(row)
	_button(row, Button.new(), "New world", "An empty world: flat obsidian, with no element, no water and no air (Undo brings this one back)", _new)
	var lines := CheckBox.new()
	lines.text = "Height lines"
	lines.tooltip_text = "One line per metre of height (hidden where they would touch)"
	lines.button_pressed = true
	lines.toggled.connect(func(on: bool): _shown.lines(1.0 if on else 0.0))
	row.add_child(lines)
	_title(v, "Files")
	row = HBoxContainer.new()
	v.add_child(row)
	_name.placeholder_text = "Name of this terrain"
	_name.size_flags_horizontal = SIZE_EXPAND_FILL
	_name.text_submitted.connect(func(_t): _save())
	row.add_child(_name)
	_button(row, Button.new(), "Save", "Ctrl+S", _save)
	row = HBoxContainer.new()
	v.add_child(row)
	_list.size_flags_horizontal = SIZE_EXPAND_FILL
	_list.clip_text = true
	row.add_child(_list)
	_button(row, Button.new(), "Load", "Opens the saved terrain (Undo brings this one back)", _load)
	_button(row, Button.new(), "Delete", "Deletes the saved file", _delete)
	if not embedded:
		_button(v, Button.new(), "Save and open in the main scene", "", _go)
	for c in v.get_children():
		_still.append(c)
	_title(v, "Moments of a running planet")
	v.add_child(_keep_row)
	_moment.size_flags_horizontal = SIZE_EXPAND_FILL
	_moment.placeholder_text = "Name of this moment"
	_moment.text_submitted.connect(func(_t): _save_moment())
	_keep_row.add_child(_moment)
	_button(_keep_row, Button.new(), "Save", "Keeps the whole planet as it is now: ground, water, air and plants", _save_moment)
	row = HBoxContainer.new()
	v.add_child(row)
	_moments.size_flags_horizontal = SIZE_EXPAND_FILL
	_moments.clip_text = true
	row.add_child(_moments)
	_button(row, Button.new(), "Continue", "Goes on from the saved moment, paused. The terrain in the editor stays as it is", func(): _leave_run(_continue))
	_button(row, Button.new(), "Delete", "Deletes the saved moment", _delete_moment)
	var help := Label.new()
	help.text = "Left drag: brush · Right drag: turn\nWheel: zoom · WASD: move"
	help.modulate = Color(1, 1, 1, 0.5)
	v.add_child(help)
	return side


func _matter_panel() -> Control:
	var side := MarginContainer.new()
	side.set_anchors_and_offsets_preset(PRESET_RIGHT_WIDE)
	side.offset_left = -330
	side.offset_top = 52
	side.mouse_filter = MOUSE_FILTER_IGNORE
	for m in ["right", "top", "bottom"]:
		side.add_theme_constant_override("margin_" + m, 10)
	var p := PanelContainer.new()
	p.size_flags_vertical = SIZE_SHRINK_BEGIN
	side.add_child(p)
	var v := VBoxContainer.new()
	p.add_child(v)
	_button(v, _chem_btn, "Chemistry", "Its elements and compounds. Change them, save them, or use saved ones", _open_chemistry)
	_title(v, "In the whole planet")
	_totals.columns = 6
	_totals.tooltip_text = "Atoms of each element the planet of this terrain has when you press Run: ground, water and air"
	_totals.mouse_filter = MOUSE_FILTER_PASS
	_totals.add_theme_constant_override("h_separation", 6)
	for e in Stuff.EARTH.size():
		var l := Label.new()
		l.text = Stuff.EARTH[e][0]
		l.modulate = EvoTheme.DIM if not Stuff.ASLEEP.has(e) else Color(1, 1, 1, 0.35)
		_totals.add_child(l)
		l = Label.new()
		l.text = "…"
		l.custom_minimum_size.x = 68
		if Stuff.ASLEEP.has(e):
			l.modulate = Color(1, 1, 1, 0.35)
		_totals.add_child(l)
	v.add_child(_totals)
	_title(v, "Air (millions of units)")
	var grid := GridContainer.new()
	grid.columns = 4
	v.add_child(grid)
	for s in GASES:
		var l := Label.new()
		l.text = _formula(s)
		l.tooltip_text = GASES[s].capitalize()
		l.mouse_filter = MOUSE_FILTER_PASS
		grid.add_child(l)
		var b := SpinBox.new()
		b.max_value = MOST_AIR
		b.step = 0.01
		b.custom_arrow_step = 0.5
		b.tooltip_text = "In the air of the whole planet: " + GASES[s]
		b.size_flags_horizontal = SIZE_EXPAND_FILL
		b.value_changed.connect(_set_gas.bind(s))
		_gases[s] = b
		if Stuff.asleep(s):
			b.editable = false
			b.tooltip_text = Stuff.LATER
			b.modulate = Color(1, 1, 1, 0.35)
			l.modulate = Color(1, 1, 1, 0.35)
		grid.add_child(b)
	var row := HBoxContainer.new()
	v.add_child(row)
	_warm.size_flags_horizontal = SIZE_EXPAND_FILL
	_warm.tooltip_text = "How warm the planet starts: twice as much carbon gas, %.0f degrees more. Life takes much of the gas, so it cools: to about 15 °C with the usual air" % Stuff.WARMTH
	_warm.mouse_filter = MOUSE_FILTER_PASS
	row.add_child(_warm)
	_button(row, Button.new(), "As usual", "Earth's air again", func():
		if not land.air.is_empty():
			_keep()
			land.air = PackedInt32Array()
			_show_matter())
	_slider(v, _sun, "Distance from sun", NEAR, FAR, 0.01, 1.0, SUN_TIP)
	_sun.drag_started.connect(_keep)
	_sun.value_changed.connect(func(x: float):
		land.sun = x
		_dirty = true
		_show_warm())
	_title(v, "Colours")
	_look.add_item("As it is")
	for e in Stuff.EARTH.size():
		_look.add_item("How much " + MatterPanel.called(e))
		_look.set_item_disabled(e + 1, Stuff.ASLEEP.has(e))
	_look.tooltip_text = "The layer of an element: dark = little, yellow = most"
	_look.focus_mode = FOCUS_NONE
	_look.item_selected.connect(func(k): look(k - 1))
	v.add_child(_look)
	_follow_pick.text = "Show the element I pick"
	_follow_pick.tooltip_text = "On: picking an element changes the view to it. Off: the view stays as it is"
	_follow_pick.focus_mode = FOCUS_NONE
	_follow_pick.toggled.connect(func(on: bool):
		if on and tool == ELEMENT:
			look(element))
	v.add_child(_follow_pick)
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.25, 0.5, 0.75, 1.0])
	grad.colors = PackedColorArray(EvoOverlay.RAMP)
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.height = 8
	_scale.texture = gt
	_scale.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_scale.stretch_mode = TextureRect.STRETCH_SCALE
	_scale.custom_minimum_size = Vector2(300, 12)
	v.add_child(_scale)
	v.add_child(_look_said)
	_about = PanelContainer.new()
	_about.mouse_filter = MOUSE_FILTER_IGNORE
	_about.size_flags_horizontal = SIZE_SHRINK_END
	_holds.add_theme_font_size_override("font_size", 12)
	_holds.mouse_filter = MOUSE_FILTER_IGNORE
	_about.add_child(_holds)
	_about.visible = false
	add_child(_about)
	add_child(tile)
	return side


## The chemistry's window, over the editor.
func _open_chemistry() -> void:
	if _chem_window != null:
		return
	var p := MatterPanel.new()
	p.editing = true
	p.earth = land.chem.duplicate(true)
	_chem_window = p
	p.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(p)
	p.used.connect(func(c: Dictionary):
		_keep()
		land.use_earth(c)
		_dirty = true
		_show_matter()
		_say("Made of “%s”" % land.chem_name()))
	p.closed.connect(func():
		_chem_window = null
		p.queue_free())


## The right panel, from the terrain.
func _show_matter() -> void:
	_chem_btn.text = "Chemistry: %s" % land.chem_name()
	_sun.set_value_no_signal(land.sun)
	(_sun.get_parent().get_child(-1) as Label).text = str(land.sun)
	var air: PackedInt32Array = land.air_units()
	for s in _gases:
		_gases[s].set_value_no_signal(air[s] / 1e6)
	_show_warm()
	_held = -1


## Takes the picked element out of the whole planet.
func take_all() -> void:
	if tool != ELEMENT or _stroke:
		return
	_keep()
	var full: String = MatterPanel.called(element)
	land.take_out(element)
	land.refresh()
	_show_all()
	_count_late = _count_task >= 0
	for e in Stuff.EARTH.size():                   # (counted again in a moment)
		_totals.get_child(e * 2 + 1).text = "…"
	_say("All the %s is gone" % full)


func _set_gas(v: float, s: int) -> void:
	var air: PackedInt32Array = land.air_units()
	var u := roundi(v * 1e6)
	if u == air[s]:
		return
	_keep()
	air[s] = u
	land.air = air
	_show_warm()


func _show_warm() -> void:
	var s: RefCounted = Earths.stuff(land.chem)
	s.far = land.sun
	s.share = land.share()
	var k: float = s.warm(land.air_units()[Stuff.CARBON])
	_warm.text = "Starts at %s%s" % [Earths.degrees(k), "" if not s.life else (": the sea is ice" if k < s.melts else (": the sea boils" if k > s.boils else ""))]


## Colours of the view: true, or how much of an element.
func look(e: int) -> void:
	_look.select(e + 1)
	var most: float = _shown.show_element(e)
	_scale.visible = e >= 0
	_look_said.visible = e >= 0
	_look_said.text = "0 to %.0f atoms per block" % most


## What point k of the ground holds: its compounds, then its elements by weight.
func made_of(k: int) -> String:
	var u: PackedInt32Array = land.at(k)
	var out := PackedStringArray()
	var weights := {}
	var all := 0.0
	for s in Land.SLOTS:
		if u[s] == 0:
			continue
		out.append("%s  %d  %s" % [_formula(s), u[s], BrushBar.NAMES[s]])
		var has: Array = Stuff.EARTH_HAS[s]
		for e in has.size():
			if has[e] > 0:
				var w: float = u[s] * has[e] * land.chem.elements[e].weight
				weights[Stuff.EARTH[e][0]] = weights.get(Stuff.EARTH[e][0], 0.0) + w
				all += w
	if not land.nitrate.is_empty() and land.nitrate[k] > 0:
		out.append("%s  %d  nitrate, in its water" % [_formula(Stuff.NITRATE), land.salt_at(k)])
	var names: Array = weights.keys()
	names.sort_custom(func(a, b): return weights[a] > weights[b])
	var top := "%.1f m of this, then %s\n" % [land.layer_at(k), "rock" if Stuff.grounds(land.without)[Blocks.ROCK][Stuff.GLASS] == 0 else "obsidian"]
	if not land.pond.is_empty() and land.pond[k] > 0.005:
		top = "Water, %.1f m deep, on\n" % land.pond[k] + top
	if names.is_empty() and u[Stuff.GLASS] > 0:
		return ("Water, %.1f m deep, on\n" % land.pond[k] if top.begins_with("Water") else "") + "Obsidian, the planet's floor\nNo element in it"
	return top + "\n".join(out) + "\nBy weight: " + "  ".join(names.map(func(n):
		var part: float = weights[n] / all * 100.0
		return "%s %s" % [n, "%.0f %%" % part if part >= 1.0 else "< 1 %"]))


func _formula(s: int) -> String:
	return brush.formula(s)


func _title(v: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(l)


func _row(v: Control, t: String, tip: String) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.tooltip_text = tip
	v.add_child(r)
	var l := Label.new()
	l.text = t
	l.custom_minimum_size.x = 120
	r.add_child(l)
	return r


func _slider(v: Control, s: HSlider, t: String, lo: float, hi: float, step: float, at: float, tip: String) -> HBoxContainer:
	var r := _row(v, t, tip)
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = at
	s.focus_mode = FOCUS_NONE
	s.size_flags_horizontal = SIZE_EXPAND_FILL
	s.size_flags_vertical = SIZE_SHRINK_CENTER
	r.add_child(s)
	var n := Label.new()
	n.custom_minimum_size.x = 38
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	n.text = str(at)
	s.value_changed.connect(func(x): n.text = str(x))
	r.add_child(n)
	return r


func _button(row: Control, b: Button, t: String, tip: String, f: Callable) -> void:
	b.text = t
	b.tooltip_text = tip
	b.focus_mode = FOCUS_NONE
	b.pressed.connect(f)
	row.add_child(b)


func _say(t: String, bad := false) -> void:
	_news = t
	_news_bad = bad
	_tell()


## The line under the tools: the spot under the mouse, then the news.
func _tell() -> void:
	brush.said.text = _spot + ("   ·   " + _news if _news != "" else "")
	brush.said.modulate = EvoTheme.BAD if _news_bad else EvoTheme.DIM


func _pick(k: int) -> void:
	brush.pick(k)


func _on_pick() -> void:
	if tool == ELEMENT and _follow_pick.button_pressed and _planet == null:
		look(element)
	brush.out.visible = tool == ELEMENT and _planet == null


# --- The camera and the brush -----------------------------------------------------------------

## Atoms of each element in the planet a terrain makes, as it starts: ground, sea and air.
static func count(l: RefCounted) -> PackedInt64Array:
	var s: RefCounted = Earths.stuff(l.chem)
	s.without = l.without
	var u: PackedInt64Array = Blocks.held(l, s.ground())
	var air: PackedInt32Array = l.air_units()
	u.resize(Stuff.ALL)
	for k in Stuff.SLOTS:
		u[k] += air[k]
	for v in l.nitrate:
		u[Stuff.NITRATE] += v
	return s.atoms(u)


## Counts again (on a thread) when the terrain changed.
func _recount(d: float) -> void:
	if _count_task >= 0:
		if WorkerThreadPool.is_task_completed(_count_task):
			WorkerThreadPool.wait_for_task_completion(_count_task)
			_count_task = -1
			if _count_late:                              # (of before "Remove all": count again)
				_count_late = false
				return
			total = _count_out.atoms
			for e in total.size():
				_totals.get_child(e * 2 + 1).text = Loops.much(total[e])
		return
	_count_wait -= d
	if _count_wait > 0.0 or _planet != null:
		return
	_count_wait = 0.4
	var now := hash([land.heights, land.units, land.chem, land.layer, land.pond, land.air, land.nitrate, land.without])
	if now == _counted:
		return
	_counted = now
	var l := Land.new()
	l.from_dict(land.to_dict())
	var out := {}
	_count_out = out
	_count_task = WorkerThreadPool.add_task(func():
		out.atoms = count(l))


func _exit_tree() -> void:
	if _saving >= 0:
		WorkerThreadPool.wait_for_task_completion(_saving)
		_saving = -1
	if _count_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_count_task)
		_count_task = -1


func _process(d: float) -> void:
	_recount(d)
	_saved_moment()
	var f := Vector3(sin(_yaw), 0, cos(_yaw))
	var r := Vector3(cos(_yaw), 0, -sin(_yaw))
	var go := Vector3.ZERO
	if not (get_viewport().gui_get_focus_owner() is LineEdit) and not Input.is_key_pressed(KEY_CTRL):
		if Input.is_physical_key_pressed(KEY_W): go -= f
		if Input.is_physical_key_pressed(KEY_S): go += f
		if Input.is_physical_key_pressed(KEY_A): go -= r
		if Input.is_physical_key_pressed(KEY_D): go += r
	_aim += go * _far * 0.6 * d
	var l := _ground()
	_aim.x = clampf(_aim.x, 0.0, l.size)
	_aim.z = clampf(_aim.z, 0.0, l.size)
	if not _stroke:                                # (it looks at the ground, however low)
		_aim.y = lerpf(_aim.y, l.height_at(_aim.x, _aim.z, Vector2(l.size, l.size)), 1.0 - exp(-6.0 * d))
	var at := _aim + Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch)) * _far
	_cam.h_offset = _far * 0.22 if _planet != null and _track_on.button_pressed else 0.0      # (beside the panel, not behind it)
	at.y = maxf(at.y, l.height_at(at.x, at.z, _shown.span) + 1.0)
	_cam.position = at
	_cam.look_at(_aim)
	var m := _holder.get_local_mouse_position()
	var over := get_viewport().gui_get_hovered_control() == _holder or _stroke
	var got := aim(m) if over else [false]
	_about.visible = _planet == null and got[0] and not _sides[1].visible
	if _planet != null:
		_follow(d, got)
		_tell()
		return
	if not got[0]:
		_shown.brush(Vector3.ZERO, 0.0)
		_spot = "Point at the ground"
		_last = Vector3.INF
		_tell()
		return
	var p: Vector3 = got[1]
	_shown.brush(p, 0.0 if tool == BrushBar.NONE else _radius.value, brush.colour())
	if _stroke:
		dab(p, minf(d, 0.05))
	var k: int = land.point_at(p.x, p.z, _shown.span)
	_spot = "Here: %.1f m above the obsidian%s" % [land.heights[k], ", under water" if not land.pond.is_empty() and land.pond[k] >= 0.5 else ""]
	_tell()
	if k != _held or _stroke:
		_held = k
		_holds.text = made_of(k)
		_about.reset_size()
	_about.position = Vector2(size.x - _about.size.x - 10.0, 58.0)
	_look_wait -= d
	if _stroke and _shown.element >= 0 and _look_wait <= 0.0:      # (the scale follows)
		_look_wait = 0.3
		look(_shown.element)


## [on the ground, where] under a point of the view. In a stroke: on the ground as it was when
## it started (else a hill rising under the mouse would run towards the camera).
func aim(m: Vector2) -> Array:
	var l := _ground()
	var got: Array = l.hit(_cam.project_ray_origin(m), _cam.project_ray_normal(m), _shown.span,
			_top if _planet == null else (_before if _stroke else PackedFloat32Array()))
	if got[0]:                                    # (only the terrain drawn, not its repeats)
		var p: Vector3 = got[1]
		got[0] = _stroke or (p.x >= 0.0 and p.z >= 0.0 and p.x <= l.size and p.z <= l.size)
	return got


func start_stroke(p: Vector3) -> void:
	if tool == BrushBar.NONE:
		return
	if _planet != null:                            # (on the running planet)
		if _planet.gpu != null:
			_before = _planet.land.heights.duplicate()
			if not brush.start(_planet, p):
				_say(HARD)
			_stroke = true
			if tool == ELEMENT:                    # (a quick click too)
				brush.hand(_planet, p, 0.0)
		return
	_keep()
	_before = land.heights.duplicate()
	_pond_before = land.pond.duplicate()
	_mass.clear()
	_known.clear()
	_level = land.height_at(p.x, p.z, _shown.span)
	if tool != ELEMENT and land.bare(land.point_at(p.x, p.z, _shown.span)):
		_say(HARD)
	_last = Vector3.INF
	_stroke = true
	brush.begin()
	_laid.clear()
	if tool == ELEMENT:
		dab(p, 0.0)


func _takes() -> bool:
	return brush.takes()


## The brush at p for d seconds.
func dab(p: Vector3, d: float) -> void:
	if tool == ELEMENT:
		if not _takes() and compound >= Land.SLOTS:
			_dissolve(p, brush.amount.value * 60.0 * d)
		else:
			dose(p, brush.units(p, d), _takes())
	else:
		_shape(p, d)
	_last = p
	land.refresh()


func _shape(p: Vector3, d: float) -> void:
	var N: int = land.N
	var h: PackedFloat32Array = land.heights
	var cell: float = land.size / N
	var r := _radius.value
	var R := mini(ceili(r / cell), N / 2 - 1)
	var cx := roundi(p.x / cell)
	var cz := roundi(p.z / cell)
	var what := tool
	if Input.is_key_pressed(KEY_SHIFT) and what <= LOWER:
		what = LOWER - what
	var up := _strength.value * d * (1.0 if what == RAISE else -1.0)
	var part := minf(_strength.value * d * 0.5, 1.0)
	var o := maxi(R / 6, 1)                       # (Smooth: how far it looks around)
	var old := h.duplicate() if what == SMOOTH else h
	if land.layer.is_empty():
		land.layer.resize(N * N)
		land.layer.fill(Land.LAYER)
	var none: bool = Stuff.grounds(land.without)[Blocks.ROCK][Stuff.GLASS] > 0      # (no rock: only the layer is on it)
	var a_: PackedByteArray = land.units
	var layer: PackedFloat32Array = land.layer
	for z in range(cz - R, cz + R + 1):
		var row := posmod(z, N) * N
		for x in range(cx - R, cx + R + 1):
			var far := Vector2(x * cell - p.x, z * cell - p.z).length() / r
			if far >= 1.0:
				continue
			var w := 1.0 - far * far
			w *= w
			var c := posmod(x, N)
			var k := c + row
			var v := h[k]
			if what <= LOWER:
				v += up * w
			elif what == FLATTEN:
				v = lerpf(v, _level, part * minf(w * 2.0, 1.0))
			else:
				var a := (old[(c + o) % N + row] + old[posmod(c - o, N) + row]
						+ old[c + posmod(z + o, N) * N] + old[c + posmod(z - o, N) * N]) * 0.25
				v = lerpf(v, a, part * w)
			v = clampf(v, Land.LOWEST, Land.HIGHEST)
			if land.bare(k):
				continue
			if none or v - layer[k] < Land.LOWEST:      # (the layer itself grows or shrinks, down to the obsidian)
				v = minf(v, Land.LOWEST + DEEPEST) if none else v
				if v < LEAST:
					for s in Land.SLOTS:
						a_[land.place(k, s)] = Land.FULL if s == Stuff.GLASS else 0
					v = Land.LOWEST
					if not land.nitrate.is_empty():
						land.nitrate[k] = 0
				layer[k] = maxf(v, 1.0)
			h[k] = v
	land.heights = h
	land.units = a_
	land.layer = layer


## Brings what this stroke added or took to `much` units per point (in the brush's middle: EvoBrushBar.units) of the element. What is
## added comes on top and is mixed in: the ground rises. What is taken leaves: it sinks, and when the layer
## gets thin the rock under it joins in, down to the planet's floor: obsidian. Nothing else changes, so the other elements keep their amounts.
## Water first fills what is empty in the ground, then stands on it; it is the first to go.
func dose(p: Vector3, much: float, take: bool) -> void:
	var N: int = land.N
	var P := N * N * 4
	const FULL := float(Land.FULL)
	if land.layer.is_empty():
		land.layer.resize(N * N)
		land.layer.fill(Land.LAYER)
	if land.pond.is_empty():
		land.pond.resize(N * N)
		land.wet()
	if _mass.size() != N * N * Land.SLOTS:
		_mass.resize(N * N * Land.SLOTS)
		_known.resize(N * N)
		_known.fill(0)
	if _laid.size() != N * N:
		_laid.resize(N * N)
		_laid.fill(0.0)
	var per := brush.per_block()
	var slope := brush.gradient.value
	var a: PackedByteArray = land.units
	var hs: PackedFloat32Array = land.heights
	var layer: PackedFloat32Array = land.layer
	var pond: PackedFloat32Array = land.pond
	var over: PackedByteArray = land.over
	var cell: float = land.size / N
	var r := maxf(_radius.value, cell * 0.5)
	var R := mini(ceili(r / cell), N / 2 - 1)
	var cx := roundi(p.x / cell)
	var cz := roundi(p.z / cell)
	var with := Land.atoms_in(element)
	var kinds := Stuff.grounds(land.without)
	var rock: PackedInt32Array = kinds[Blocks.ROCK]
	var sand: PackedInt32Array = kinds[Blocks.SAND]
	var water := with[Stuff.SEA] > 0.0
	var glass: bool = rock[Stuff.GLASS] > 0          # nothing but obsidian under the layer
	var salty: bool = not land.nitrate.is_empty() and element < 4 and Stuff.EARTH_HAS[Stuff.NITRATE][element] > 0
	var m := PackedFloat32Array()                 # units in the whole layer, per compound
	m.resize(Land.SLOTS)
	var u := PackedInt32Array()
	u.resize(Land.SLOTS)
	for z in range(cz - R, cz + R + 1):
		for x in range(cx - R, cx + R + 1):
			var far := Vector2(x * cell - p.x, z * cell - p.z).length() / r
			if far >= 1.0:
				continue
			var k := posmod(x, N) + posmod(z, N) * N
			var goal := much * (1.0 - slope * smoothstep(0.0, 1.0, far))
			var q := goal - _laid[k]
			if q < 0.01:
				continue
			_laid[k] = goal
			var deep := layer[k]
			var on := pond[k]
			var h := hs[k]
			var all := 0.0
			if _known[k] == 1:
				for s in Land.SLOTS:
					m[s] = _mass[k * Land.SLOTS + s]
					all += m[s]
			else:
				_known[k] = 1
				var dry := 0.0
				for s in Land.SLOTS:
					m[s] = a[k * 4 + (s >> 2) * P + (s & 3)] * deep
					all += m[s]
					dry += m[s] if s != 1 else 0.0
				if dry < Land.SOLID * deep:              # (painted water: a pool on sand, as on the planet)
					deep = Land.LAYER - Blocks.POOL
					h -= Blocks.POOL
					on += Blocks.POOL
					all = 0.0
					for s in Land.SLOTS:
						m[s] = sand[s] * deep if s < sand.size() else 0.0
						all += m[s]
			if not take:
				var free := maxf(FULL * deep - all, 0.0)
				if compound == Stuff.SEA:
					var t := minf(q, free)
					m[1] += t
					on += (q - t) / FULL
				else:
					if h >= Land.HIGHEST or deep >= DEEPEST:
						continue
					var up := maxf(q / per, (q - free) / FULL)      # (as on the planet: `per` in each block)
					m[compound] += q
					deep += up
					h += up
					if m[Stuff.GLASS] > 0.0:                 # (enough to stand on its own: the obsidian is under it again)
						var alone := deep - m[Stuff.GLASS] / FULL
						if (glass or h - deep < Land.LOWEST - 0.5) and alone >= LEAST and all + q - m[Stuff.GLASS] - m[1] >= LOOSE * alone:
							h = Land.LOWEST + alone
							deep = alone
							m[Stuff.GLASS] = 0.0
			else:
				if salty and land.nitrate[k] > 0:
					var t := mini(ceili(q), land.nitrate[k])
					land.nitrate[k] -= t
					q = maxf(q - t, 0.0)
				if water:
					var t := minf(q, on * FULL)
					on -= t / FULL
					q -= t
				var turn := 0
				while q > 0.01 and turn < 4:
					turn += 1
					var mine := 0.0
					for s in Land.SLOTS:
						if with[s] > 0.0:
							mine += m[s]
					var part := minf(q / mine, 1.0) if mine > 0.0 else 1.0
					var gone := 0.0
					for s in Land.SLOTS:
						if with[s] > 0.0:
							if s != 1:
								gone += m[s] * part
							m[s] *= 1.0 - part
					q -= mine * part
					var left := -m[1]
					for s in Land.SLOTS:
						left += m[s]
					var sinks := minf(maxf(gone / FULL, deep - left / LOOSE), deep - LEAST)      # (what is left packs together)
					deep -= sinks
					h -= sinks
					if mine <= 0.0 and rock_without(with, rock):
						break
					while not glass and deep < THIN and h - deep - 1.0 >= Land.LOWEST - 0.001 and h > Land.LOWEST:                        # (the rock under it joins in)
						deep += 1.0
						for s in rock.size():
							m[s] += rock[s]
					if mine <= 0.0 and deep < THIN:
						break
				var firm_ := -m[1]
				for s in Land.SLOTS:
					firm_ += m[s]
				if firm_ - m[Stuff.GLASS] < 1.0:           # (nothing left on the floor: obsidian)
					for s in Land.SLOTS:
						m[s] = m[s] if s == 1 else 0.0
					deep = 1.0
					h = Land.LOWEST
					m[Stuff.GLASS] = FULL
				elif firm_ < LOOSE * deep:                # (nearly nothing: mixed with it)
					m[Stuff.GLASS] += LOOSE * deep - firm_
				if m[Stuff.GLASS] > FULL * deep * 0.5:       # (its layer is the obsidian's own upper part)
					h = Land.LOWEST + deep - 1.0
				all = 0.0
				for s in Land.SLOTS:
					all += m[s]
				if all > FULL * deep:                     # (the water it can't hold any more)
					var t := minf(all - FULL * deep, m[1])
					m[1] -= t
					on += t / FULL
			var sum := 0
			var most := 0
			for s in Land.SLOTS:
				_mass[k * Land.SLOTS + s] = m[s]
				u[s] = Blocks.whole(m[s] / deep, k, s)
				sum += u[s]
				if u[s] > u[most]:
					most = s
			u[most] -= maxi(sum - Land.FULL, 0)          # (whole units: never more than a block holds)
			for s in Land.SLOTS:
				a[k * 4 + (s >> 2) * P + (s & 3)] = clampi(u[s], 0, Land.FULL)
			layer[k] = deep
			pond[k] = on
			hs[k] = h
			var w := roundi(on * FULL)
			over[k * 4] = mini(w, 255)
			over[k * 4 + 1] = mini(w >> 8, 255)
			over[k * 4 + 2] = w & 255
	land.units = a
	land.heights = hs
	land.layer = layer
	land.pond = pond
	land.over = over


## A gas into the air, or nitrate into the water under the brush.
func _dissolve(p: Vector3, much: float) -> void:
	if compound < Stuff.LOST:
		var air: PackedInt32Array = land.air_units()
		air[compound] = mini(air[compound] + roundi(much * BrushBar.GAS_AT / 60.0), int(MOST_AIR * 1e6))
		land.air = air
		_gases[compound].set_value_no_signal(air[compound] / 1e6)
		_show_warm()
		return
	var N: int = land.N
	if land.nitrate.is_empty():
		land.nitrate.resize(N * N)
	var cell: float = land.size / N
	var r := maxf(_radius.value, cell * 0.5)
	var R := mini(ceili(r / cell), N / 2 - 1)
	var cx := roundi(p.x / cell)
	var cz := roundi(p.z / cell)
	var dry := true
	for z in range(cz - R, cz + R + 1):
		for x in range(cx - R, cx + R + 1):
			var far := Vector2(x * cell - p.x, z * cell - p.z).length() / r
			if far >= 1.0:
				continue
			var k := posmod(x, N) + posmod(z, N) * N
			var most: int = land.salt_most(k)
			if most == 0:
				continue
			dry = false
			land.nitrate[k] = maxi(land.nitrate[k], mini(land.nitrate[k] + int(much * Land.LAYER * (1.0 - far * far) + randf()), most))
	if dry:
		_say("Nitrate needs water: there is none here", true)


static func rock_without(with: PackedFloat32Array, rock: PackedInt32Array) -> bool:
	for s in rock.size():
		if with[s] > 0.0 and rock[s] > 0:
			return false
	return true


func end_stroke() -> void:
	if _planet != null:
		_stroke = false
		_before = PackedFloat32Array()
		return
	if _stroke and not land.pond.is_empty():       # (the water finds its place)
		land.settle(_before, _pond_before)
		land.wet()
		land.refresh()
	_stroke = false
	_top = land.surface()
	_mass.clear()
	_known.clear()
	_before = PackedFloat32Array()


func _on_view_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		if e.button_index == MOUSE_BUTTON_LEFT:
			if not e.pressed:
				end_stroke()
				return
			_name.release_focus()
			_moment.release_focus()
			if _planet != null and (not _edit_on.button_pressed or _planet.gpu == null):
				return
			var got := aim(e.position)
			if got[0]:
				start_stroke(got[1])
		elif e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var up: bool = e.button_index == MOUSE_BUTTON_WHEEL_UP
			if e.ctrl_pressed:
				_radius.value *= 1.15 if up else 0.87
			else:
				_far = clampf(_far * (0.9 if up else 1.1), 5.0, 3000.0)
	elif e is InputEventMouseMotion and e.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		_yaw -= e.relative.x * 0.005
		_pitch = clampf(_pitch + e.relative.y * 0.005, 0.05, 1.55)


func _unhandled_key_input(e: InputEvent) -> void:
	if not e.pressed or not e.is_command_or_control_pressed() or _chem_window != null or _planet != null:
		return
	match e.keycode:
		KEY_Z: _forward() if e.shift_pressed else _back()
		KEY_Y: _forward()
		KEY_S: _save()


# --- Run ------------------------------------------------------------------------------------------

func _run_bar() -> Control:
	var p := PanelContainer.new()
	_bar = p
	p.set_anchors_and_offsets_preset(PRESET_CENTER_TOP)
	p.grow_horizontal = GROW_DIRECTION_BOTH
	p.offset_top = 10
	var row := HBoxContainer.new()
	p.add_child(row)
	_side_button(row, 0, "World", "The terrain's size, files, saved moments")
	_button(row, _undo_btn, "Undo", "Ctrl+Z", _back)
	_button(row, _redo_btn, "Redo", "Ctrl+Y", _forward)
	row.add_child(VSeparator.new())
	_button(row, _run, "Run", "Tries the terrain: it becomes a 3D planet with its water, air and cycles. The terrain itself doesn't change", func():
		if _planet == null:
			run()
		else:
			_leave_run(stop))
	_button(row, _pause, "Pause", "", func(): _planet.paused = _pause.button_pressed)
	_pause.toggle_mode = true
	for x in [10, 30, 60]:
		_speed.add_item("%d steps/s" % x)
		_speed.set_item_metadata(-1, float(x))
	_speed.select(1)
	_speed.focus_mode = FOCUS_NONE
	_speed.item_selected.connect(func(k):
		if _planet != null:
			_planet.rate = _speed.get_item_metadata(k))
	row.add_child(_speed)
	_slider(row, _sun_run, "Sun distance", NEAR, FAR, 0.01, 1.0, SUN_TIP + ". For this run only: the terrain keeps its own")
	_sun_run.custom_minimum_size.x = 70
	(_sun_run.get_parent().get_child(0) as Label).custom_minimum_size.x = 0
	_sun_run.value_changed.connect(func(x: float):
		if _planet != null and _planet.stuff != null:
			_planet.stuff.far = x)
	_edit_on.text = "Edit"
	_edit_on.tooltip_text = "Shows the tools: change the planet while it runs, or paused, and save moments of it"
	_edit_on.button_pressed = true
	_edit_on.focus_mode = FOCUS_NONE
	_edit_on.toggled.connect(func(_on: bool):
		end_stroke()
		_run_state())
	row.add_child(_edit_on)
	_clouds_on.text = "Clouds"
	_clouds_on.tooltip_text = "The tiles of air that are full of water: thicker when it will rain soon, dark where it rains. The wind carries them"
	_clouds_on.button_pressed = true
	_clouds_on.focus_mode = FOCUS_NONE
	_clouds_on.toggled.connect(func(on: bool):
		if _planet != null:
			_planet.clouds = on)
	row.add_child(_clouds_on)
	_plants_on.text = "With simple plants"
	_plants_on.tooltip_text = "Without life most cycles stand still. (Not your own plants: they don't eat these elements yet)"
	_plants_on.button_pressed = true
	_plants_on.focus_mode = FOCUS_NONE
	row.add_child(_plants_on)
	_track_on.text = "Tracking"
	_track_on.tooltip_text = "Shows the panel that follows the elements and the cycles"
	_track_on.button_pressed = true
	_track_on.focus_mode = FOCUS_NONE
	_track_on.toggled.connect(func(_on: bool): _run_state())
	row.add_child(_track_on)
	var line := VSeparator.new()
	row.add_child(line)
	_still.append(line)
	_side_button(row, 1, "Planet", "Its elements, its air, its sun, its chemistry; and the colours of the map")
	if embedded:
		row = HBoxContainer.new()
		p.get_child(0).add_child(row)
		_still.append(row)
		row.add_child(VSeparator.new())
		_button(row, Button.new(), "Save and use", "Saves it and puts it under the shown world. Its life stays", _go)
		_button(row, Button.new(), "Close", "Back to the world, which stays as it is", _leave)
	_run_state()
	return p


## A button of the top bar that opens side panel k, or closes it.
func _side_button(row: Control, k: int, t: String, tip: String) -> void:
	var b := Button.new()
	b.toggle_mode = true
	_button(row, b, t, tip, _run_state)
	_side_btns.append(b)


func _run_state() -> void:
	var on := _planet != null
	_run.text = "Stop" if on else "Run"
	_run.add_theme_color_override("font_color", EvoTheme.BAD if on else EvoTheme.GOOD)
	_pause.visible = on
	_pause.set_pressed_no_signal(on and _planet.paused)
	_speed.visible = on
	_sun_run.get_parent().visible = on
	_plants_on.visible = not on
	_clouds_on.visible = on
	_edit_on.visible = on
	_undo_btn.visible = not on
	brush.live(on)
	_redo_btn.visible = not on
	_track_on.visible = on
	_side_btns[1].visible = not on
	_sides[0].visible = _side_btns[0].button_pressed
	_sides[1].visible = not on and _side_btns[1].button_pressed
	for c in _still:
		c.visible = not on
	_keep_row.visible = on
	brush.out.visible = not on and tool == ELEMENT
	if _bottom != null:
		_bottom.visible = not on or _edit_on.button_pressed
	var track := on and _track_on.button_pressed
	if _track != null:
		_track.get_parent().visible = track
	for c in [_bar, _bottom]:                      # (in the middle of what is free)
		if c != null:
			c.offset_left = 0.0
			c.offset_right = 0.0
			c.anchor_left = maxf(size.x - 470.0, 0.0) * 0.5 / maxf(size.x, 1.0) if track else 0.5
			c.anchor_right = c.anchor_left


## The terrain seen: the running planet's, once it is there, or the one being made.
func _ground() -> RefCounted:
	return _planet.land if _planet != null and _planet.land != null else land


func run(from := {}) -> void:
	if _planet != null or _stroke or _chem_window != null:
		return
	_name.release_focus()
	_kept = 0
	_shown_was = _shown.element
	_planet = PlanetView.new()
	_planet.own_chemistry = true
	_planet.alive = SOWN if (_plants_on.button_pressed if from.is_empty() else from.life) else 0.0
	_planet.paused = not from.is_empty()
	_planet.rate = _speed.get_item_metadata(_speed.selected)
	_planet.visible = false
	_planet.clouds = _clouds_on.button_pressed
	_sun_run.value = land.sun if from.is_empty() else from.far
	_view.add_child(_planet)
	_planet.made.connect(func():
		_aim *= land.N / land.size                # (the planet has blocks of 1 m)
		_far *= land.N / land.size
		_track.follow_error(_planet.error)
		if _planet.error != "":
			return
		_planet.stuff.far = _sun_run.value
		_map(_track.element() if _track.on_map() else -1))
	if from.is_empty():
		var l := Land.new()
		l.set_planet(1, 0.0, land)
		_planet.lay(l)
	else:
		_planet.go_on(from)
	var side := MarginContainer.new()
	side.set_anchors_and_offsets_preset(PRESET_RIGHT_WIDE)
	side.offset_left = -470
	side.mouse_filter = MOUSE_FILTER_IGNORE
	for m in ["right", "top", "bottom"]:
		side.add_theme_constant_override("margin_" + m, 10)
	_track = TrackPanel.new()
	_track.view = _planet
	_track.map.connect(_map)
	side.add_child(_track)
	add_child(side)
	_run_state()


func stop() -> void:
	if _planet == null:
		return
	end_stroke()
	tile.visible = false
	if _planet.land != null:
		_aim *= land.size / _planet.land.size
		_far *= land.size / _planet.land.size
	_planet.queue_free()
	_planet = null
	_track.get_parent().queue_free()
	_track = null
	_shown.visible = true
	_shown.lay(land, Vector2(land.size, land.size))
	look(_shown_was)
	_run_state()


## The running planet as a map of element e (-1: as it is).
func _map(e: int) -> void:
	if _planet == null or _planet.land == null:
		return
	if e >= 0:
		_planet.land.refresh()
		_shown.lay(_planet.land, Vector2(_planet.land.size, _planet.land.size))
		_shown.brush(Vector3.ZERO, 0.0)
	_shown.show_element(e)
	_shown.visible = e >= 0
	_planet.see(e < 0)


## Each frame while it runs.
func _follow(d: float, got: Array) -> void:
	if _planet.land == null:
		return
	var l: RefCounted = _planet.land
	var e: int = _track.element()
	_look_wait -= d
	if _track.on_map() and _look_wait <= 0.0:
		_look_wait = 1.0
		l.refresh()
		_shown.show_element(e)
	if got[0]:
		var k: int = l.point_at(got[1].x - 0.5, got[1].z - 0.5, Vector2(l.size, l.size))
		_track.here("Under the mouse: %.0f m above the obsidian, %d atoms of %s in the top block" % [l.heights[k] - 1.0, l.atoms(k, e), MatterPanel.called(e)])
	else:
		_track.here("Point at the ground")
	var looks: bool = got[0] and _edit_on.button_pressed and brush.tool == BrushBar.INSPECT and _planet.gpu != null
	var m := _holder.get_local_mouse_position()
	tile.tend(_planet, _planet.block_at(_cam.project_ray_origin(m), _cam.project_ray_normal(m), got[1]) if looks else PlanetView.NOWHERE, get_local_mouse_position(), d)
	if looks or not got[0] or not _edit_on.button_pressed or _planet.gpu == null:
		_planet.brush(Vector3.ZERO, 0.0)
		_spot = "Point at the ground" if not looks else ""
		return
	var p: Vector3 = got[1]
	_planet.brush(p, 0.0 if tool == BrushBar.NONE else _radius.value, brush.colour())
	_spot = "Here: %.0f m above the obsidian" % (l.heights[l.point_at(p.x - 0.5, p.z - 0.5, Vector2(l.size, l.size))] - 1.0)
	if _stroke:
		hand(p, minf(d, 0.05))


## The brush on the running planet, for d seconds.
func hand(p: Vector3, d: float) -> void:
	brush.hand(_planet, p, d)


# --- Moments ------------------------------------------------------------------------------------

## Leaves the running planet, then does `then`; asks first if changes made to it by hand would be lost.
func _leave_run(then: Callable) -> void:
	if _planet != null and _planet.edited > _kept:
		_question("You changed this planet while it ran. Without a saved moment, these changes are lost. Go on?", then)
	else:
		then.call()


func _fill_moments(pick := "") -> void:
	_moments.clear()
	for n in Moment.names():
		_moments.add_item(n)
		if n == pick:
			_moments.select(_moments.item_count - 1)
	_moments.disabled = _moments.item_count == 0
	if _moments.disabled:
		_moments.text = "None saved yet"


func _save_moment() -> void:
	if _planet == null or _planet.gpu == null or _saving >= 0:
		return
	var n := _moment.text.strip_edges().validate_filename()
	if n == "":
		n = ("%s, step %d" % [_planet.land.name if _planet.land.name != "" else "Planet", _planet.gpu.steps]).validate_filename()
	_moment.release_focus()
	var go := func():
		if _planet == null or _planet.gpu == null or _saving >= 0:
			return
		var d: Dictionary = _planet.moment()
		_kept = _planet.edited
		_say("Saving “%s”…" % n)
		var out := {"name": n}
		_saved_out = out
		_saving = WorkerThreadPool.add_task(func(): out.bad = Moment.save(n, d))
	if Moment.exists(n):
		_question("There is already a moment “%s”. Replace it?" % n, go)
	else:
		go.call()


## When it is written.
func _saved_moment(wait := false) -> void:
	if _saving < 0 or not (wait or WorkerThreadPool.is_task_completed(_saving)):
		return
	WorkerThreadPool.wait_for_task_completion(_saving)
	_saving = -1
	if _saved_out.bad != "":
		_kept = -1
		_say("Not saved: " + _saved_out.bad, true)
		return
	_moment.text = ""
	_fill_moments(_saved_out.name)
	_say("Saved the moment “%s”" % _saved_out.name)


func _continue() -> void:
	if _moments.selected < 0 or _moments.disabled:
		return
	_saved_moment(true)
	var n := _moments.get_item_text(_moments.selected)
	var d: Dictionary = Moment.open(n)
	if d.is_empty():
		_say("“%s” can't be read" % n, true)
		return
	stop()
	run(d)
	_say("“%s”, paused: press Pause to go on" % n)


func _delete_moment() -> void:
	if _moments.selected < 0 or _moments.disabled:
		return
	var n := _moments.get_item_text(_moments.selected)
	_question("Delete the saved moment “%s”? This can't be undone." % n, func():
		Moment.remove(n)
		_fill_moments()
		_say("Deleted “%s”" % n))


# --- Undo --------------------------------------------------------------------------------------

func _state() -> Dictionary:
	var d: Dictionary = land.to_dict()
	d["file"] = _file
	return d


## Remembers the terrain as it is, before a change.
func _keep() -> void:
	_undo.append(_state())
	if _undo.size() > UNDOS:
		_undo.pop_front()
	_redo.clear()
	_dirty = true
	_buttons_state()


func _back() -> void:
	_swap(_undo, _redo)


func _forward() -> void:
	_swap(_redo, _undo)


func _swap(from: Array[Dictionary], to: Array[Dictionary]) -> void:
	if from.is_empty() or _stroke:
		return
	to.append(_state())
	var d: Dictionary = from.pop_back()
	land.from_dict(d)
	_file = d["file"]
	_dirty = true
	_name.text = land.name
	_show_all()


func _buttons_state() -> void:
	_undo_btn.disabled = _undo.is_empty()
	_redo_btn.disabled = _redo.is_empty()


## Everything on screen from the terrain (after a load, an undo, a new size).
func _show_all() -> void:
	_name.release_focus()                         # (else Ctrl+Z would act on the name)
	_size.set_value_no_signal(land.size)
	_top = land.surface()
	if _shown.land != land or _shown.span.x != land.size:
		_aim = Vector3(land.size, 0.0, land.size) * 0.5
		_aim.y = land.height_at(_aim.x, _aim.z, Vector2(land.size, land.size))
		_far = land.size * 1.15
	_shown.lay(land, Vector2(land.size, land.size))
	_show_matter()
	if _shown.element >= 0:
		look(_shown.element)
	_buttons_state()


# --- Files ------------------------------------------------------------------------------------

func _fill_list() -> void:
	_list.clear()
	for n in Land.names():
		_list.add_item(n)
		if n == _file:
			_list.select(_list.item_count - 1)
	_list.disabled = _list.item_count == 0
	if _list.disabled:
		_list.text = "Nothing saved yet"


func _new() -> void:
	_keep()
	var old := land
	land = Land.new(old.N)
	land.size = old.size
	land.chem = old.chem.duplicate(true)
	land.empty()
	_file = ""
	_name.text = ""
	_show_all()
	_say("An empty world, not saved yet: add elements to it")


## Saves, asking first if another terrain has this name. `after`: once saved.
func _save(after := Callable()) -> void:
	var n: String = Land.clean(_name.text)
	if n == "":
		_say("Give it a name first", true)
		_name.grab_focus()
		return
	var go := func():
		land.name = n
		var e: String = land.save()
		if e != "":
			_say("Not saved: " + e, true)
			return
		_file = n
		_name.text = n
		_name.release_focus()
		_dirty = false
		_fill_list()
		_say("Saved as “%s”" % n)
		if after.is_valid():
			after.call()
	if n != _file and FileAccess.file_exists(Land.path_of(n)):
		_question("Another terrain is already called “%s”. Replace it?" % n, go)
	else:
		go.call()


func _load() -> void:
	if _list.selected < 0:
		return
	var l := Land.new()
	var e: String = l.open(_list.get_item_text(_list.selected))
	if e != "":
		_say("Not loaded: " + e, true)
		return
	_keep()
	if not l.chem.has("elements"):                # (from before Earth's nine elements)
		l.use_earth(Earths.earth())
	land = l
	_file = l.name
	_name.text = l.name
	_dirty = false
	_show_all()
	_say("Loaded “%s”" % l.name)


func _delete() -> void:
	if _list.selected < 0:
		return
	var n := _list.get_item_text(_list.selected)
	_question("Delete the saved terrain “%s”? This can't be undone." % n, func():
		Land.remove(n)
		if _file == n:
			_file = ""
			_dirty = true
		_fill_list()
		_say("Deleted “%s”" % n))


func _go() -> void:
	_save(func():
		if embedded:
			used.emit(land)
			return
		Land.chosen = land
		get_tree().change_scene_to_file("res://evo/scenes/evo_lab.tscn"))


func _leave() -> void:
	if _dirty:
		_question("Close without saving? What you changed is lost.", closed.emit)
	else:
		closed.emit()


func _question(t: String, then: Callable) -> void:
	_then = then
	_ask.dialog_text = t
	_ask.popup_centered()

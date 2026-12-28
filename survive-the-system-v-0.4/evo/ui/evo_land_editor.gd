extends Control
## The terrain editor (scene evo_terrain_editor.tscn, run it with F6, or opened over the main scene
## from its Terrain tab: `embedded`): raise, lower, smooth or
## flatten the ground, put materials on it, save it, load it here or in the main scene.
## Left drag: the brush. Right drag: turn. Wheel: zoom. WASD: move. Shift: raise <-> lower.

const Land := preload("res://evo/core/evo_land.gd")
const Elements := preload("res://evo/core/evo_elements.gd")
const LandView := preload("res://evo/view/evo_land_view.gd")
enum { RAISE, LOWER, SMOOTH, FLATTEN, PAINT }
const TOOLS := [
	["Raise", "Hold to raise the ground (Shift: lower)"],
	["Lower", "Hold to dig (Shift: raise)"],
	["Smooth", "Softens bumps and cliffs"],
	["Flatten", "Brings the ground to the height where the stroke started"],
]
const TIPS := ["Everything the planet has, ground and mixed", "The same as soil, with more of it",
		"Grains of the solid that resists most", "The planet's solids",
		"The planet's main liquid. A river or a pond, on the ground as it is: dig its bed first",
		"The planet's main liquid, frozen"]
const UNDOS := 40

signal used(l: RefCounted)                      # embedded: saved, to be put under the world
signal closed

var embedded := false                          # over the main scene, which gave it `land` (set both before it is added)
var opened := false                            # `land` is one that was there: its materials are kept

var land: RefCounted = Land.new()
var tool := RAISE
var kind := Land.ROCK

var _shown := LandView.new()
var _view := SubViewport.new()
var _holder := SubViewportContainer.new()
var _cam := Camera3D.new()
var _yaw := 0.6
var _pitch := 0.85
var _far := 230.0
var _aim := Vector3(100, 0, 100)
var _buttons: Array[Button] = []               # the tools, then the materials
var _radius := HSlider.new()
var _strength := HSlider.new()
var _sea := CheckBox.new()
var _sea_level := HSlider.new()
var _size := SpinBox.new()
var _name := LineEdit.new()
var _list := OptionButton.new()
var _here := Label.new()
var _status := Label.new()
var _undo_btn := Button.new()
var _redo_btn := Button.new()
var _ask := ConfirmationDialog.new()
var _then := Callable()                        # what the question's OK does
var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []
var _stroke := false
var _before := PackedFloat32Array()            # heights when the stroke started (the mouse aims at them)
var _level := 0.0                              # Flatten: the height wanted
var _last := Vector3.INF                       # the brush's last place in this stroke
var _file := ""                                # the save this terrain is
var _dirty := false
var _made := VBoxContainer.new()               # right: the chemistry and what each material is made of
var _preset := OptionButton.new()
var _chem_on := CheckBox.new()
var _chem_said := Label.new()
var _task := -1                                # a chemistry being made
var _found := []                               # [it] once found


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
	add_child(_panel())
	add_child(_matter_panel())
	add_child(_ask)
	_ask.confirmed.connect(func(): _then.call())
	_shown.lines(1.0)
	_pick(RAISE)
	if opened:
		_name.text = land.name
		_file = land.name if FileAccess.file_exists(Land.path_of(land.name)) else ""
	_fill_list()
	_show_all()
	if opened:
		_say("Opened “%s”" % land.name)
	else:
		_say("New terrain, not saved yet")
		_ask_chemistry()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)


# --- Layout ---------------------------------------------------------------------------------

func _panel() -> Control:
	var side := MarginContainer.new()
	side.set_anchors_preset(PRESET_LEFT_WIDE)
	side.custom_minimum_size.x = 330
	side.mouse_filter = MOUSE_FILTER_IGNORE
	for m in ["left", "top", "bottom"]:
		side.add_theme_constant_override("margin_" + m, 10)
	var p := PanelContainer.new()
	p.size_flags_vertical = SIZE_SHRINK_BEGIN
	side.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	p.add_child(v)
	_title(v, "Height")
	var g := _grid(v)
	for k in TOOLS.size():
		_tool_button(g, TOOLS[k][0], TOOLS[k][1])
	_title(v, "Materials")
	g = _grid(v)
	for k in Land.KINDS.size():
		var b := _tool_button(g, "■ " + Land.KINDS[k][0], TIPS[k])
		var c: Color = Land.KINDS[k][1].lightened(0.4)
		for s in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			b.add_theme_color_override(s, c)
	_title(v, "Brush")
	_slider(v, _radius, "Radius (m)", 1, 60, 0.5, 12, "Ctrl + wheel changes it too")
	_slider(v, _strength, "Strength (m/s)", 0.5, 30, 0.5, 6, "How fast the ground moves under the brush")
	_title(v, "Terrain")
	var row := _row(v, "Side (m)", "The world's side. Changing it stretches the terrain; heights stay")
	_size.min_value = 50
	_size.max_value = 1000
	_size.step = 10
	_size.value = land.size
	_size.value_changed.connect(func(x: float):
		_keep()
		land.size = x
		_show_all())
	row.add_child(_size)
	_sea.text = "Sea, level (m)"
	_sea.tooltip_text = "Everything lower is under water"
	_sea.button_pressed = land.has_sea
	_sea.toggled.connect(func(on: bool):
		_keep()
		land.has_sea = on
		_shown.sea_moved())
	row = _slider(v, _sea_level, "", -20, 40, 0.5, land.sea, "")
	row.get_child(0).queue_free()
	_sea.custom_minimum_size.x = 120
	row.add_child(_sea)
	row.move_child(_sea, 0)
	_sea_level.drag_started.connect(_keep)
	_sea_level.value_changed.connect(func(x: float):
		land.sea = x
		_dirty = true
		_shown.sea_moved())
	row = HBoxContainer.new()
	v.add_child(row)
	_button(row, _undo_btn, "Undo", "Ctrl+Z", _back)
	_button(row, _redo_btn, "Redo", "Ctrl+Y", _forward)
	_button(row, Button.new(), "New", "A flat terrain (Undo brings this one back)", _new)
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
	if embedded:
		row = HBoxContainer.new()
		v.add_child(row)
		_button(row, Button.new(), "Save and use", "Saves it and puts it under the shown world. Its life stays", _go)
		_button(row, Button.new(), "Close", "Back to the world, which stays as it is", _leave)
	else:
		_button(v, Button.new(), "Save and open in the main scene", "", _go)
	v.add_child(HSeparator.new())
	for l in [_here, _status]:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 290
		v.add_child(l)
	_status.modulate = EvoTheme.DIM
	var help := Label.new()
	help.text = "Left drag: brush · Right drag: turn\nWheel: zoom · WASD: move"
	help.modulate = Color(1, 1, 1, 0.5)
	v.add_child(help)
	return side


func _matter_panel() -> Control:
	var side := MarginContainer.new()
	side.set_anchors_and_offsets_preset(PRESET_RIGHT_WIDE)
	side.offset_left = -330
	side.mouse_filter = MOUSE_FILTER_IGNORE
	for m in ["right", "top", "bottom"]:
		side.add_theme_constant_override("margin_" + m, 10)
	var p := PanelContainer.new()
	p.size_flags_vertical = SIZE_SHRINK_BEGIN
	side.add_child(p)
	var v := VBoxContainer.new()
	p.add_child(v)
	_title(v, "Made of")
	var row := HBoxContainer.new()
	v.add_child(row)
	_chem_on.text = "Chemistry"
	_chem_on.button_pressed = true
	_chem_on.tooltip_text = "Off: every material holds equal parts of α, β, γ and δ"
	_chem_on.toggled.connect(func(on: bool):
		_keep()
		if on:
			_ask_chemistry()
		else:
			land.no_chemistry()
			_show_matter())
	row.add_child(_chem_on)
	Elements.picker(_preset, func():
		_keep()
		_ask_chemistry())
	row.add_child(_preset)
	_chem_said.modulate = EvoTheme.DIM
	v.add_child(_chem_said)
	v.add_child(_made)
	return side


## Makes the chemistry of the preset picked (in the background).
func _ask_chemistry() -> void:
	if _task >= 0:
		return                                    # (looked at again once this one is found)
	_chem_on.set_pressed_no_signal(true)
	_chem_said.text = "Making the chemistry…"
	var from := Elements.current
	Elements.show_in(_preset, from)
	var box := []
	_found = [from, box]
	_task = WorkerThreadPool.add_task(func(): box.append(Elements.chemistry(from)))


func _take_chemistry() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if not _chem_on.button_pressed:
		_show_matter()
		return
	if Elements.current != _found[0]:
		_ask_chemistry()
		return
	var c: RefCounted = _found[1][0]
	if c == null or not c.livable():
		_show_matter()
		_chem_said.text = "%s isn't fit for life: kept as it was" % _found[0]
		return
	land.use_chemistry(c)
	_dirty = true
	_show_matter()


## The right panel, from the terrain.
func _show_matter() -> void:
	for x in _made.get_children():
		_made.remove_child(x)
		x.queue_free()
	var on: bool = not land.chem.is_empty()
	var called: Array = land.element_names() if on else EvoRegistry.GREEK
	_chem_said.text = "%s, at %d K" % [land.chem_name(), land.chem.temperature] if on else "Equal parts of each element"
	if on:
		_title(_made, "Elements life uses")
		for e in Land.USED:
			_line("■ %s    %.0f %% of the planet" % [called[e], land.chem.used[e][1] * 100.0], EvoRegistry.ELEMENT_COLORS[e])
		_line("Not used: " + ", ".join(land.chem.unused.map(func(x): return "%s %.0f %%" % [x[0], x[1] * 100.0])), EvoTheme.DIM)
	_title(_made, "Materials")
	for k in Land.KINDS.size():
		var row := HBoxContainer.new()
		_made.add_child(row)
		var l := Label.new()
		l.text = Land.KINDS[k][0] + (": " + land.chem.made_of[k] if on else "")
		l.tooltip_text = l.text
		l.mouse_filter = MOUSE_FILTER_PASS
		l.clip_text = true
		l.size_flags_horizontal = SIZE_EXPAND_FILL
		row.add_child(l)
		var s := SpinBox.new()
		s.max_value = 10.0
		s.step = 0.05
		s.prefix = "x"
		s.value = land.amounts[k]
		s.tooltip_text = "How much of it roots can take, x ordinary soil (0: locked up in it)"
		s.value_changed.connect(func(x: float):
			_keep()
			land.amounts[k] = x)
		row.add_child(s)
		var bar := Mix.new()
		bar.parts = land.mixes.slice(k * Land.USED, (k + 1) * Land.USED)
		bar.custom_minimum_size = Vector2(290, 12)
		bar.tooltip_text = "\n".join(range(Land.USED).map(func(e): return "%s %.0f %%" % [called[e], bar.parts[e] * 100.0]))
		_made.add_child(bar)


func _line(t: String, c: Color) -> void:
	var l := Label.new()
	l.text = t
	l.modulate = c
	_made.add_child(l)


## The parts of the elements life uses in a material; grey: the unused ones.
class Mix extends Control:
	var parts := PackedFloat32Array()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.15))
		var x := 0.0
		for e in parts.size():
			var w := parts[e] * size.x
			draw_rect(Rect2(x, 0, maxf(w - 1.0, 0.0), size.y), EvoRegistry.ELEMENT_COLORS[e])
			x += w


func _title(v: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(l)


func _grid(v: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 3
	v.add_child(g)
	return g


func _tool_button(g: Control, t: String, tip: String) -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.toggle_mode = true
	b.focus_mode = FOCUS_NONE
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.pressed.connect(_pick.bind(_buttons.size()))
	_buttons.append(b)
	g.add_child(b)
	return b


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
	_status.text = t
	_status.modulate = EvoTheme.BAD if bad else EvoTheme.DIM


## Button k: a height tool, or a material to put.
func _pick(k: int) -> void:
	tool = mini(k, PAINT)
	if k >= PAINT:
		kind = k - PAINT
	for b in _buttons.size():
		_buttons[b].set_pressed_no_signal(b == k)
	_strength.editable = tool != PAINT


# --- The camera and the brush -----------------------------------------------------------------

func _process(d: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_take_chemistry()
	var f := Vector3(sin(_yaw), 0, cos(_yaw))
	var r := Vector3(cos(_yaw), 0, -sin(_yaw))
	var go := Vector3.ZERO
	if not (get_viewport().gui_get_focus_owner() is LineEdit) and not Input.is_key_pressed(KEY_CTRL):
		if Input.is_physical_key_pressed(KEY_W): go -= f
		if Input.is_physical_key_pressed(KEY_S): go += f
		if Input.is_physical_key_pressed(KEY_A): go -= r
		if Input.is_physical_key_pressed(KEY_D): go += r
	_aim += go * _far * 0.6 * d
	_aim.x = clampf(_aim.x, 0.0, land.size)
	_aim.z = clampf(_aim.z, 0.0, land.size)
	var at := _aim + Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch)) * _far
	at.y = maxf(at.y, land.height_at(at.x, at.z, _shown.span) + 1.0)
	_cam.position = at
	_cam.look_at(_aim)
	var m := _holder.get_local_mouse_position()
	var over := get_viewport().gui_get_hovered_control() == _holder or _stroke
	var got := aim(m) if over else [false]
	if not got[0]:
		_shown.brush(Vector3.ZERO, 0.0)
		_here.text = "Point at the ground"
		_last = Vector3.INF
		return
	var p: Vector3 = got[1]
	_shown.brush(p, _radius.value, Land.KINDS[kind][1].lightened(0.4) if tool == PAINT else Color(1, 1, 0.6))
	if _stroke:
		dab(p, minf(d, 0.05))
	var k: int = land.point_at(p.x, p.z, _shown.span)
	_here.text = "Here: %.1f m, %s%s" % [land.heights[k], Land.KINDS[land.kinds[k]][0].to_lower(),
			", under the sea" if land.has_sea and land.heights[k] < land.sea else ""]


## [on the ground, where] under a point of the view. In a stroke: on the ground as it was when
## it started (else a hill rising under the mouse would run towards the camera).
func aim(m: Vector2) -> Array:
	var got: Array = land.hit(_cam.project_ray_origin(m), _cam.project_ray_normal(m), _shown.span,
			_before if _stroke else PackedFloat32Array())
	if got[0]:                                    # (only the terrain drawn, not its repeats)
		var p: Vector3 = got[1]
		got[0] = _stroke or (p.x >= 0.0 and p.z >= 0.0 and p.x <= land.size and p.z <= land.size)
	return got


func start_stroke(p: Vector3) -> void:
	_keep()
	_before = land.heights.duplicate()
	_level = land.height_at(p.x, p.z, _shown.span)
	_last = Vector3.INF
	_stroke = true


## The brush at p for d seconds; painting: along the way from its last place too.
func dab(p: Vector3, d: float) -> void:
	if tool != PAINT:
		_shape(p, d)
	else:
		var from := p if _last == Vector3.INF else _last
		var n := maxi(ceili(from.distance_to(p) / maxf(_radius.value * 0.5, 0.5)), 1)
		for k in mini(n, 200):
			_paint(from.lerp(p, (k + 1.0) / n))
	_last = p
	land.refresh()


func _shape(p: Vector3, d: float) -> void:
	const N := Land.N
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
			h[k] = clampf(v, Land.LOWEST, Land.HIGHEST)
	land.heights = h


func _paint(p: Vector3) -> void:
	const N := Land.N
	var a: PackedByteArray = land.kinds
	var cell: float = land.size / N
	var r := maxf(_radius.value, cell * 0.5)
	var R := mini(ceili(r / cell), N / 2)
	var cx := roundi(p.x / cell)
	var cz := roundi(p.z / cell)
	for z in range(cz - R, cz + R + 1):
		for x in range(cx - R, cx + R + 1):
			if Vector2(x * cell - p.x, z * cell - p.z).length_squared() <= r * r:
				a[posmod(x, N) + posmod(z, N) * N] = kind
	land.kinds = a


func end_stroke() -> void:
	_stroke = false
	_before = PackedFloat32Array()


func _on_view_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		if e.button_index == MOUSE_BUTTON_LEFT:
			if not e.pressed:
				end_stroke()
				return
			_name.release_focus()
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
	if not e.pressed or not e.is_command_or_control_pressed():
		return
	match e.keycode:
		KEY_Z: _forward() if e.shift_pressed else _back()
		KEY_Y: _forward()
		KEY_S: _save()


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
	_sea.set_pressed_no_signal(land.has_sea)
	_sea_level.set_value_no_signal(land.sea)
	(_sea_level.get_parent().get_child(-1) as Label).text = str(land.sea)
	if _shown.land != land or _shown.span.x != land.size:
		_aim = Vector3(land.size, 0.0, land.size) * 0.5
		_far = land.size * 1.15
	_shown.lay(land, Vector2(land.size, land.size))
	_chem_on.set_pressed_no_signal(not land.chem.is_empty() or _task >= 0)
	if not land.chem.is_empty():
		Elements.show_in(_preset, land.chem.get("name", ""))
	_show_matter()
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
	land = Land.new()
	land.size = old.size
	land.amounts = old.amounts.duplicate()        # (made of the same matter)
	land.mixes = old.mixes.duplicate()
	land.chem = old.chem.duplicate(true)
	_file = ""
	_name.text = ""
	_show_all()
	_say("New terrain, not saved yet")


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

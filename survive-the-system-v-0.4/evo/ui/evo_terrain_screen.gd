extends Control
## The land on its own (EvoTerrain; scene evo_terrain.tscn, run it with F6): sliders on the
## left, the land in 3D, its maps as colours, and on the right what its rock is made of. Nothing here touches the simulation.

const Terrain := preload("res://evo/core/evo_terrain.gd")
const Chem := preload("res://evo/core/evo_chemistry.gd")
const Elements := preload("res://evo/core/evo_elements.gd")
const System := preload("res://evo/core/evo_planet.gd")
## [param, label, min, max, step, tooltip]
const SLIDERS := [
	["size", "World side (m)", 50, 1000, 50, "The world is a square whose edges meet"],
	["relief", "Highest top (m)", 1, 80, 1, "Above the sea"],
	["features", "Large hills across", 1, 8, 1, "How many fit along one side"],
	["rough", "Small details", 0.0, 0.7, 0.05, "How much the small bumps count"],
	["ridges", "Sharp crests", 0.0, 1.0, 0.05, "0: round hills. 1: mountain crests"],
	["volcanoes", "Volcanoes", 0, 8, 1, "With plates: only where a plate dives under another"],
	["plates", "Plates", 0, 12, 1, "0 or 1: none, the noise alone makes the land"],
	["sea", "Sea (part of the world)", 0.0, 0.9, 0.05, ""],
	["erosion", "Rivers dig", 0.0, 2.0, 0.05, "How deep rivers cut at each step"],
	["slump", "Slopes slump", 0.0, 2.0, 0.05, "Soft, round slopes"],
	["steps", "Erosion steps", 0, 80, 5, "More: older, more worn land"],
	["rain", "Rain", 0.2, 4.0, 0.1, "More rivers, wetter ground"],
	["soil", "Deepest soil (m)", 0.2, 5.0, 0.1, ""],
	["cooling", "Colder per 10 m up (K)", 0.0, 10.0, 0.5, "Real air: 0.065 K. More here, as the hills are small"],
]
const MAPS := ["Natural", "Height", "Steepness", "Water flow", "Soil depth", "Wetness", "Temperature",
		"Plates", "Main compound", "Rock type", "Main element", "The one picked on the right"]
enum { PLATES = 7, MAIN_COMPOUND, ROCK_TYPE, MAIN_ELEMENT, PICKED }
const COLORS := [Color("4c9bf5"), Color("e8703c"), Color("2bb585"), Color("dba21f"), Color("e0659a"), Color("a398f0"), Color("c3cf5a"), Color("5ed0e0")]
## The replay's ground: between two steps of the story. Bare rock, then the final colours.
const FILM_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D from_tex : filter_nearest, repeat_enable;
uniform sampler2D to_tex : filter_nearest, repeat_enable;
uniform sampler2D plate_tex : filter_nearest, repeat_enable, source_color;
uniform float part = 0.0;
uniform float cells = 128.0;
uniform float cell = 1.0;
uniform float relief = 12.0;
uniform float river = 0.006;
uniform float plates = 0.0;
uniform float alive = 0.0;
varying vec3 plate;
varying float high;
varying float water;
float h(vec2 uv) { return mix(textureLod(from_tex, uv, 0.0).r, textureLod(to_tex, uv, 0.0).r, part); }
void vertex() {
	float d = 1.0 / cells;
	high = h(UV);
	VERTEX.y = high;
	NORMAL = normalize(vec3(h(UV - vec2(d, 0.0)) - h(UV + vec2(d, 0.0)), 2.0 * cell, h(UV - vec2(0.0, d)) - h(UV + vec2(0.0, d))));
	water = mix(textureLod(from_tex, UV, 0.0).g, textureLod(to_tex, UV, 0.0).g, part);
	plate = textureLod(plate_tex, UV, 0.0).rgb;
}
void fragment() {
	vec3 rock = mix(vec3(0.42, 0.35, 0.3), vec3(0.7, 0.66, 0.62), smoothstep(-0.3, 1.0, high / relief));
	rock = mix(rock, vec3(0.2, 0.45, 0.65), smoothstep(river * 0.6, river, water) * step(0.0, high));
	vec3 c = pow(mix(rock, COLOR.rgb, alive), vec3(2.2));
	ALBEDO = mix(c, plate, plates);
	ROUGHNESS = 1.0;
}
"""
const OTHER := Color(0.5, 0.5, 0.5)
const BORDER_COLORS := [Color.WHITE, Color("ffffff"), Color("ff5a3c"), Color("3cc8ff")]

var land: RefCounted
var params := {}

var _rows := {}                                # param -> [slider, value label]
var _seed := SpinBox.new()
var _map := OptionButton.new()
var _tiles := CheckButton.new()
var _status := Label.new()
var _facts := Label.new()
var _legend := Legend.new()
var _holder := SubViewportContainer.new()
var _view := SubViewport.new()
var _cam := Camera3D.new()
var _root := Node3D.new()
var _ground := StandardMaterial3D.new()
var _water := StandardMaterial3D.new()
var _yaw := 0.7
var _pitch := 0.75
var _far := 260.0
var _aim := Vector3.ZERO
var _task := -1
var _next: RefCounted = null
var _chem: RefCounted = null                   # what the land is made of
var _planet: RefCounted = System.chosen        # from the planet screen (null: any chemistry)
var _planet_row := HBoxContainer.new()
var _elements := OptionButton.new()
var _chem_for := ""                            # the preset _chem was made from ("": a planet's)
var _matter := VBoxContainer.new()
var _here := Label.new()
var _rows_matter := {}                         # [is element, index] -> its button
var _picked := [false, -1]                     # an element or a compound: [is element, index]
var _spot := -1                                # the cell clicked
var _pin := MeshInstance3D.new()
var _moved := 0.0                              # how far the mouse went since the button went down
var _again := false                            # something changed while the land was being made
var _wait := -1.0                              # until the sliders rest
var _last_size := 0.0
var _film := Node3D.new()                      # the replay's land and sea (instead of _root)
var _film_ground := MeshInstance3D.new()
var _film_sea := MeshInstance3D.new()
var _film_look := ShaderMaterial.new()
var _cuts: Array[Dictionary] = []              # the replay: from, to (steps of the land's story), start, long (s), text
var _pictures: Array[ImageTexture] = []        # per step: height and flow
var _film_at := -1.0                           # s (< 0: no replay)
var _film_runs := false
var _film_btn := Button.new()
var _film_bar := HSlider.new()
var _caption := Label.new()


func _ready() -> void:
	theme = EvoTheme.make()
	params = Terrain.DEFAULTS.duplicate()
	if _planet != null:
		params.merge(Terrain.PRESETS["Plates"], true)
		params.plates = _planet.plates()
		params.merge(_planet.land(), true)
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
	_view.add_child(_root)
	_view.add_child(_film)
	_film.visible = false
	_film.add_child(_film_ground)
	_film.add_child(_film_sea)
	_film_look.shader = Shader.new()
	_film_look.shader.code = FILM_SHADER
	_ground.vertex_color_use_as_albedo = true
	_ground.vertex_color_is_srgb = true
	_ground.roughness = 1.0
	_water.albedo_color = Color(0.13, 0.36, 0.55, 0.72)
	_water.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_water.roughness = 0.15
	add_child(_panel())
	add_child(_matter_panel())
	_caption.set_anchors_and_offsets_preset(PRESET_BOTTOM_WIDE)
	_caption.offset_top = -70
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.add_theme_font_size_override("font_size", 22)
	_caption.add_theme_constant_override("outline_size", 8)
	_caption.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_caption.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_caption)
	get_window().content_scale_factor = 0.8       # (two panels: more room)
	var pin := CylinderMesh.new()
	pin.top_radius = 0.6
	pin.bottom_radius = 0.0
	pin.height = 1.0
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(1.0, 0.25, 0.15)
	red.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pin.material = red
	_pin.mesh = pin
	_pin.visible = false
	_view.add_child(_pin)
	_make()


func _exit_tree() -> void:
	get_window().content_scale_factor = 1.0
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)


func _process(d: float) -> void:
	if _wait >= 0.0:
		_wait -= d
		if _wait < 0.0:
			_make()
	if _film_runs:
		_film_bar.set_value_no_signal(_film_at + d)
		_show_film(_film_at + d)
	if _task >= 0:
		_status.text = "Making the land… %d %%" % (_next.progress * 100.0)
		if WorkerThreadPool.is_task_completed(_task):
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
			land = _next
			_chem = land.chem
			_list_matter()
			_next = null
			_show()
			if _again:
				_again = false
				_make()


func _make() -> void:
	if _task >= 0:
		_again = true
		return
	_next = Terrain.new()
	_next.record = true
	var from := Elements.current
	var known: RefCounted = _planet.chem if _planet != null else (_chem if _chem_for == from else null)
	_chem_for = from if _planet == null else ""
	var made := _next
	var with := params.duplicate()
	_task = WorkerThreadPool.add_task(func():
		var c = known if known != null else Elements.chemistry(from)
		made.generate(with, c if c != null else Elements.chemistry("Earth")))   # (it can't be read)


# --- Layout ---------------------------------------------------------------------------------

func _panel() -> Control:
	var side := MarginContainer.new()
	side.set_anchors_preset(PRESET_LEFT_WIDE)
	side.custom_minimum_size.x = 350
	for m in ["left", "top", "bottom"]:
		side.add_theme_constant_override("margin_" + m, 10)
	side.mouse_filter = MOUSE_FILTER_IGNORE
	var p := PanelContainer.new()
	p.size_flags_vertical = SIZE_SHRINK_BEGIN
	side.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 5)
	p.add_child(v)
	var t := Label.new()
	t.text = "Terrain"
	t.add_theme_font_size_override("font_size", 18)
	t.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(t)
	if _planet != null:
		var pl := Label.new()
		pl.text = "Planet %d of system %d" % [_planet.number, _planet.system]
		_planet_row.add_child(pl)
		var home := Button.new()
		home.text = "Back to the planets"
		home.pressed.connect(func(): get_tree().change_scene_to_file("res://evo/scenes/evo_planets.tscn"))
		_planet_row.add_child(home)
		v.add_child(_planet_row)
	var kinds := HFlowContainer.new()
	for k in Terrain.PRESETS:
		var b := Button.new()
		b.text = k
		b.pressed.connect(_preset.bind(k))
		kinds.add_child(b)
	v.add_child(kinds)
	var row := HBoxContainer.new()
	v.add_child(row)
	var l := Label.new()
	l.text = "Seed"
	row.add_child(l)
	_seed.max_value = 999999
	_seed.value = params.seed
	_seed.value_changed.connect(func(x):
		params.seed = int(x)
		_make())
	row.add_child(_seed)
	var other := Button.new()
	other.text = "Another land"
	other.pressed.connect(func(): _seed.value += 1)
	row.add_child(other)
	row = HBoxContainer.new()
	v.add_child(row)
	_film_btn.text = "Replay how it formed"
	_film_btn.tooltip_text = "The steps the land is built in: not real time"
	_film_btn.pressed.connect(_play_film)
	row.add_child(_film_btn)
	_film_bar.step = 0.01
	_film_bar.size_flags_horizontal = SIZE_EXPAND_FILL
	_film_bar.size_flags_vertical = SIZE_SHRINK_CENTER
	_film_bar.value_changed.connect(func(x):
		if land == null or land.story.is_empty():
			return
		_film_runs = false
		_film_btn.text = "Play"
		if _film_at < 0.0:
			_start_film()
		_show_film(x))
	row.add_child(_film_bar)
	row = HBoxContainer.new()
	v.add_child(row)
	l = Label.new()
	l.text = "Elements"
	row.add_child(l)
	Elements.picker(_elements, func():
		_leave_planet()
		_make())
	row.add_child(_elements)
	for s in SLIDERS:
		var r := HBoxContainer.new()
		r.tooltip_text = s[5]
		var a := Label.new()
		a.text = s[1]
		a.custom_minimum_size.x = 158
		r.add_child(a)
		var h := HSlider.new()
		h.min_value = s[2]
		h.max_value = s[3]
		h.step = s[4]
		h.value = params[s[0]]
		h.size_flags_horizontal = SIZE_EXPAND_FILL
		h.size_flags_vertical = SIZE_SHRINK_CENTER
		r.add_child(h)
		var n := Label.new()
		n.custom_minimum_size.x = 40
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		n.text = str(snappedf(params[s[0]], 0.01))
		r.add_child(n)
		h.value_changed.connect(func(x):
			params[s[0]] = x
			n.text = str(snappedf(x, 0.01))
			_wait = 0.25)
		_rows[s[0]] = [h, n]
		v.add_child(r)
	v.add_child(HSeparator.new())
	row = HBoxContainer.new()
	v.add_child(row)
	l = Label.new()
	l.text = "Colours"
	row.add_child(l)
	for m in MAPS:
		_map.add_item(m)
	_map.item_selected.connect(func(_k): _show())
	row.add_child(_map)
	_tiles.text = "Neighbours"
	_tiles.tooltip_text = "Shows the same world again on all sides: its edges must meet"
	_tiles.toggled.connect(func(_on): _show())
	row.add_child(_tiles)
	_legend.custom_minimum_size.y = 34
	v.add_child(_legend)
	_facts.modulate = Color(1, 1, 1, 0.85)
	v.add_child(_facts)
	_status.modulate = EvoTheme.DIM
	v.add_child(_status)
	return side


func _matter_panel() -> Control:
	var side := MarginContainer.new()
	side.set_anchors_and_offsets_preset(PRESET_RIGHT_WIDE)
	side.offset_left = -290
	for m in ["right", "top", "bottom"]:
		side.add_theme_constant_override("margin_" + m, 10)
	side.mouse_filter = MOUSE_FILTER_IGNORE
	var p := PanelContainer.new()
	p.size_flags_vertical = SIZE_SHRINK_BEGIN
	side.add_child(p)
	p.add_child(_matter)
	_matter.add_theme_constant_override("separation", 1)
	return side


## The planet's elements and compounds: click one to see where its rock holds it.
func _list_matter() -> void:
	for c in _matter.get_children():
		_matter.remove_child(c)
		if c != _here:
			c.queue_free()
	_rows_matter.clear()
	if _picked[1] >= (_chem.elements.size() if _picked[0] else _chem.compounds.size()):
		_picked = [false, -1]
	_matter_title("Elements of the planet")
	for e in _chem.elements.size():
		var x: Dictionary = _chem.elements[e]
		_matter_row([true, e], COLORS[e], "%s    %.1f %%" % [x.name, x.share * 100.0], "Weight %.1f, %d bonds" % [x.weight, x.bonds])
	_matter_title("What they combined into")
	for c in _by_share():
		var x: Dictionary = _chem.compounds[c]
		_matter_row([false, c], _compound_color(c), "%s    %.1f %%    %s" % [x.name, x.share * 100.0,
				Chem.STATE_NAMES[_chem.state(x, _chem.temperature)]], "At %d K, once out of the rock" % _chem.temperature)
	_matter_title("At the place clicked")
	_here.custom_minimum_size.x = 250
	_here.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_matter.add_child(_here)


func _matter_title(t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	_matter.add_child(l)


func _matter_row(id: Array, color: Color, t: String, tip: String) -> void:
	var b := Button.new()
	b.flat = true
	b.toggle_mode = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.text = "■  " + t
	b.tooltip_text = tip + ". Click: where it is"
	for k in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(k, color)
	b.button_pressed = _picked == id
	b.pressed.connect(func():
		_picked = id
		_map.select(PICKED)
		for o in _rows_matter:
			_rows_matter[o].set_pressed_no_signal(o == id)
		_show())
	_rows_matter[id] = b
	_matter.add_child(b)


## The compounds that are there, the most common first.
func _by_share() -> Array:
	var out: Array = range(_chem.compounds.size()).filter(func(c): return _chem.compounds[c].share > 0.0005)
	out.sort_custom(func(a, b): return _chem.compounds[a].share > _chem.compounds[b].share)
	return out


func _compound_color(c: int) -> Color:
	var k := _by_share().find(c)
	return COLORS[k] if k >= 0 and k < COLORS.size() else OTHER


func _show_here() -> void:
	_pin.visible = _spot >= 0
	if _spot < 0 or _spot >= land.n * land.n:
		_spot = -1
		_pin.visible = false
		_here.text = "Click on the land."
		return
	var n: int = land.n
	var tall: float = land.p.size * 0.05
	_pin.scale = Vector3.ONE * tall * Vector3(0.25, 1.0, 0.25)
	_pin.position = Vector3((_spot % n) * land.cell, maxf(land.height[_spot], 0.0) + tall * 0.5, (_spot / n) * land.cell) - Vector3(0.5, 0, 0.5) * float(land.p.size)
	var t := "%.1f m high, " % land.height[_spot] if land.height[_spot] > 0.0 else "Sea floor, %.1f m deep, " % -land.height[_spot]
	t += "plate %d" % (land.plate[_spot] + 1) if not land.plate.is_empty() else "no plates"
	var el: PackedFloat64Array = land.elements_at(_spot)
	t += "\nElements: " + _parts(el, func(e): return _chem.elements[e].name)
	t += "\nIts rock: " + _parts(land.rock_at(_spot), func(c): return _chem.compounds[c].name)
	_here.text = t


static func _parts(a: PackedFloat64Array, name_of: Callable) -> String:
	var order := range(a.size()).filter(func(k): return a[k] > 0.005)
	order.sort_custom(func(x, y): return a[x] > a[y])
	return ", ".join(order.map(func(k): return "%s %.0f %%" % [name_of.call(k), a[k] * 100.0]))


## The cell under the mouse: goes along the line of sight until it is under the land.
func _cell_at(at: Vector2) -> int:
	var from := _cam.project_ray_origin(at)
	var dir := _cam.project_ray_normal(at)
	var step: float = land.cell * 0.5
	var n: int = land.n
	var go := maxf((from.y - float(land.p.relief) - 1.0) / maxf(-dir.y, 1e-3), 0.0)
	for k in 6000:
		var q := from + dir * go
		var x := floori((q.x / land.p.size + 0.5) * n + 0.5)
		var z := floori((q.z / land.p.size + 0.5) * n + 0.5)
		var inside: bool = _tiles.button_pressed or (x >= 0 and z >= 0 and x < n and z < n)
		var i := posmod(x, n) + n * posmod(z, n)
		if inside and q.y <= maxf(land.height[i], 0.0):
			return i
		if q.y < -1.0:
			return -1
		go += step
	return -1


## Another chemistry was asked for: no longer that planet.
func _leave_planet() -> void:
	_planet = null
	System.chosen = null
	_planet_row.visible = false
	params.sea_temp = Terrain.DEFAULTS.sea_temp


func _preset(k: String) -> void:
	var keep := {"seed": params.seed, "size": params.size}
	params = Terrain.DEFAULTS.duplicate()
	params.merge(Terrain.PRESETS[k], true)
	params.merge(keep, true)
	if _planet != null:                           # (its sea, gravity and temperature stay)
		params.merge(_planet.land(), true)
	for id in _rows:
		_rows[id][0].set_value_no_signal(params[id])
		_rows[id][1].text = str(snappedf(params[id], 0.01))
	_make()


# --- View -----------------------------------------------------------------------------------

func _on_view_input(e: InputEvent) -> void:
	if e is InputEventMouseMotion:
		_moved += e.relative.length()
		if e.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_yaw -= e.relative.x * 0.006
			_pitch = clampf(_pitch + e.relative.y * 0.006, 0.06, 1.55)
			_look()
		elif e.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
			var right := Vector3(cos(_yaw), 0, -sin(_yaw))
			var ahead := Vector3(sin(_yaw), 0, cos(_yaw))
			_aim -= (right * e.relative.x + ahead * e.relative.y) * _far * 0.0013
			_look()
	elif e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed:
			_moved = 0.0
		elif _moved < 5.0 and land != null:          # a click, not a turn
			_spot = _cell_at(e.position)
			_show_here()
	elif e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP:
			_far *= 0.9
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_far *= 1.1
		_far = clampf(_far, 5.0, 5000.0)
		_look()


func _look() -> void:
	var dir := Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	_cam.position = _aim + dir * _far
	_cam.h_offset = -_far * 0.04                    # (the land right of the panel)
	_cam.look_at(_aim, Vector3.UP if _pitch < 1.54 else Vector3(-sin(_yaw), 0, -cos(_yaw)))


# --- Replay ---------------------------------------------------------------------------------

func _play_film() -> void:
	if land == null or land.story.is_empty():
		return
	_film_runs = not _film_runs
	_film_btn.text = "Pause" if _film_runs else "Play"
	if _film_runs and _film_at < 0.0:
		_start_film()


func _start_film() -> void:
	var n: int = land.n
	var side := float(land.p.size)
	_cuts.clear()
	_pictures.clear()
	for s in land.story:                          # (as pictures: the graphics card moves the ground)
		var a := PackedFloat32Array()
		for i in n * n:
			a.append(s.height[i])
			a.append(s.flow[i] * float(land.p.rain) if not s.flow.is_empty() else 0.0)
		_pictures.append(ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RGF, a.to_byte_array())))
	var texts := {Terrain.BORDERS: "Plates: light ones float high, heavy ones sink, their borders fold or dive",
			Terrain.HILLS: "Hills, from the large ones to the small ones", Terrain.VOLCANO: "Volcanoes",
			Terrain.RAIN: "Rain: rivers dig valleys, slopes slump, mud fills the hollows"}
	var longs := {Terrain.BORDERS: 3.5, Terrain.HILLS: 1.2, Terrain.VOLCANO: 1.0, Terrain.RAIN: 7.0 / maxf(float(land.p.steps), 1.0)}
	_cut(0, 0, 1.2, "A flat crust" if land.plate.is_empty() else "A flat crust, cut into plates (one colour each)")
	var wet := false
	for q in range(1, land.story.size()):
		var stage: int = land.story[q].stage
		if stage == Terrain.RAIN and not wet:        # (the first one: the land just before the rain)
			wet = true
			_cut(q - 1, q, 0.05, "")
			_cut(q, q, 2.5, "The sea fills the lowest part", "sea")
			continue
		_cut(q - 1, q, longs[stage], texts[stage])
	_cut(land.story.size() - 1, land.story.size() - 1, 2.5, "Soil, beaches and wet ground: the land is ready", "alive")
	_film_bar.max_value = _cuts[-1].start + _cuts[-1].long
	# The ground: a flat grid with the final colours
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var ix := PackedInt32Array()
	for z in n + 1:
		for x in n + 1:
			v.append(Vector3(x * land.cell, 0, z * land.cell))
			uv.append(Vector2(x + 0.5, z + 0.5) / n)
			col.append(_natural(x % n + n * (z % n)))
			if x < n and z < n:
				var a := x + (n + 1) * z
				ix.append_array([a, a + 1, a + n + 1, a + 1, a + n + 2, a + n + 1])
	var mesh := []
	mesh.resize(Mesh.ARRAY_MAX)
	mesh[Mesh.ARRAY_VERTEX] = v
	mesh[Mesh.ARRAY_TEX_UV] = uv
	mesh[Mesh.ARRAY_COLOR] = col
	mesh[Mesh.ARRAY_INDEX] = ix
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh)
	m.custom_aabb = AABB(Vector3(0, -200, 0), Vector3(side, 400, side))
	_film_ground.mesh = m
	_film_ground.material_override = _film_look
	_film_ground.position = Vector3(-0.5, 0, -0.5) * side
	var sea := PlaneMesh.new()
	sea.size = Vector2(side, side)
	_film_sea.mesh = sea
	_film_sea.material_override = _water
	var im := Image.create(n, n, false, Image.FORMAT_RGB8)
	for i in n * n:
		im.set_pixel(i % n, i / n, OTHER if land.plate.is_empty() else Color.from_hsv(fposmod(land.plate[i] * 0.381966, 1.0), 0.4, 0.62))
	for k in [["cells", float(n)], ["cell", land.cell], ["relief", float(land.p.relief)], ["plate_tex", ImageTexture.create_from_image(im)]]:
		_film_look.set_shader_parameter(k[0], k[1])
	_film.visible = true
	_root.visible = false
	_pin.visible = false
	_film_at = 0.0


func _cut(from: int, to: int, long: float, text: String, what := "") -> void:
	var start: float = _cuts[-1].start + _cuts[-1].long if not _cuts.is_empty() else 0.0
	_cuts.append({"from": from, "to": to, "start": start, "long": long, "text": text, "what": what})


func _show_film(at: float) -> void:
	_film_at = at
	if at >= _film_bar.max_value and _film_runs:    # (the end: back to the land itself)
		_stop_film()
		return
	var c: Dictionary = _cuts[0]
	var sea := -1.0                                # < 0: none yet, then 0..1 while it fills
	for x in _cuts:
		if at >= x.start:
			c = x
			if x.what == "sea":
				sea = clampf((at - x.start) / x.long, 0.0, 1.0)
	var part := clampf((at - c.start) / c.long, 0.0, 1.0)
	_film_look.set_shader_parameter("from_tex", _pictures[c.from])
	_film_look.set_shader_parameter("to_tex", _pictures[c.to])
	_film_look.set_shader_parameter("part", part)
	_film_look.set_shader_parameter("river", Terrain.RIVER if sea >= 1.0 else 1e6)   # (no river before the rain)
	_film_look.set_shader_parameter("alive", smoothstep(0.0, 0.7, part) if c.what == "alive" else 0.0)
	# (the plates' colours fade while the hills come)
	var hills := INF
	for x in _cuts:
		if land.story[x.to].stage >= Terrain.HILLS:
			hills = x.start
			break
	_film_look.set_shader_parameter("plates", 0.0 if land.plate.is_empty() else 1.0 - smoothstep(hills, hills + 2.0, at))
	_film_sea.visible = sea >= 0.0
	_film_sea.position.y = lerpf(land.summary().deep, 0.0, sea) if sea < 1.0 else 0.0
	_caption.text = c.text


func _stop_film() -> void:
	_film_runs = false
	_film_at = -1.0
	_film_btn.text = "Replay how it formed"
	_film_bar.set_value_no_signal(0.0)
	_film.visible = false
	_root.visible = true
	_caption.text = ""
	_pin.visible = _spot >= 0


func _show() -> void:
	if land == null:
		return
	if _film_at >= 0.0:
		_stop_film()
	if _last_size != land.p.size:                 # (the camera stays, unless the world's size changed)
		_last_size = land.p.size
		_aim = Vector3.ZERO
		_far = _last_size * 1.35
	_look()
	_show_here()
	for c in _root.get_children():
		_root.remove_child(c)
		c.queue_free()
	var ground := _ground_mesh()
	var water := _water_mesh() if _map.selected == 0 else null
	var r := 1 if _tiles.button_pressed else 0
	for z in range(-r, r + 1):
		for x in range(-r, r + 1):
			for m in [ground, water]:
				if m != null:
					var mi := MeshInstance3D.new()
					mi.mesh = m
					mi.position = Vector3(x - 0.5, 0, z - 0.5) * float(land.p.size)
					_root.add_child(mi)
	var s: Dictionary = land.summary()
	_facts.text = "Sea %d %%, lakes %.1f %%, rivers %.1f %%\nLand: %.1f m high and %d° steep on average\nTop %.1f m, deepest sea %.1f m" % [
			s.sea * 100.0, s.lakes * 100.0, s.rivers * 100.0, s.height, rad_to_deg(atan(s.steep)), s.top, -s.deep]
	_status.text = "Click: what is there. Drag: turn. Right drag: move. Wheel: zoom."


## The land: a point per cell, and the first ones again at the far edges (the world wraps).
func _ground_mesh() -> ArrayMesh:
	var n: int = land.n
	var cell: float = land.cell
	var colors := _colors()
	var v := PackedVector3Array()
	var nor := PackedVector3Array()
	var col := PackedColorArray()
	var h: PackedFloat32Array = land.height
	for z in n + 1:
		for x in n + 1:
			var i := (x % n) + n * (z % n)
			v.append(Vector3(x * cell, h[i], z * cell))
			var gx := h[(x + 1) % n + n * (z % n)] - h[(x + n - 1) % n + n * (z % n)]
			var gz := h[(x % n) + n * ((z + 1) % n)] - h[(x % n) + n * ((z + n - 1) % n)]
			nor.append(Vector3(-gx, 2.0 * cell, -gz).normalized())
			col.append(colors[i])
	var ix := PackedInt32Array()
	for z in n:
		for x in n:
			var a := x + (n + 1) * z
			ix.append_array([a, a + 1, a + n + 1, a + 1, a + n + 2, a + n + 1])
	return _mesh(v, nor, ix, col, _ground)


## The water's surface, where a corner is wet. A dry corner takes its lowest wet neighbour's
## level, so the water ends inside the ground.
func _water_mesh() -> ArrayMesh:
	var n: int = land.n
	var v := PackedVector3Array()
	var nor := PackedVector3Array()
	var wet := PackedByteArray()
	for z in n + 1:
		for x in n + 1:
			var i := (x % n) + n * (z % n)
			var y: float = land.level[i]
			var is_wet: bool = land.is_sea(i) or land.is_lake(i)
			if not is_wet:
				y = INF
				for k in 8:
					var j := posmod(x + Terrain.NX[k], n) + n * posmod(z + Terrain.NZ[k], n)
					if land.is_sea(j) or land.is_lake(j):
						y = minf(y, land.level[j])
				if y == INF:
					y = 0.0
			wet.append(int(is_wet))
			v.append(Vector3(x * land.cell, y, z * land.cell))
			nor.append(Vector3.UP)
	var ix := PackedInt32Array()
	for z in n:
		for x in n:
			var a := x + (n + 1) * z
			if wet[a] + wet[a + 1] + wet[a + n + 1] + wet[a + n + 2] > 0:
				ix.append_array([a, a + 1, a + n + 1, a + 1, a + n + 2, a + n + 1])
	return null if ix.is_empty() else _mesh(v, nor, ix, PackedColorArray(), _water)


func _mesh(v: PackedVector3Array, nor: PackedVector3Array, ix: PackedInt32Array, col: PackedColorArray, mat: Material) -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_NORMAL] = nor
	a[Mesh.ARRAY_INDEX] = ix
	if not col.is_empty():
		a[Mesh.ARRAY_COLOR] = col
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	m.surface_set_material(0, mat)
	return m


func _colors() -> PackedColorArray:
	var out := PackedColorArray()
	var m: int = land.n * land.n
	var k := _map.selected
	_legend.visible = k > 0
	if k >= PLATES and k != PICKED:
		_legend.show_text("")
		return _kinds(k)
	if k == 0:
		for i in m:
			out.append(_natural(i))
		return out
	var a := PackedFloat32Array()
	match k:
		1: a = land.height
		2: a = land.steep
		3:
			for f in land.flow:
				a.append(log(f * m) / log(10.0))
		4: a = land.soil
		5: a = land.wet
		6: a = land.temp
		PICKED:
			for i in m:
				if _picked[1] < 0:
					a.append(0.0)
				else:
					a.append((land.elements_at(i) if _picked[0] else land.rock_at(i))[_picked[1]] * 100.0)
	var lo := INF
	var hi := -INF
	for x in a:
		lo = minf(lo, x)
		hi = maxf(hi, x)
	for x in a:
		out.append(Legend.shade((x - lo) / maxf(hi - lo, 1e-6)))
	if k == 3:
		_legend.show_range("1 cell", "%d cells drain here" % pow(10.0, hi))
	else:
		_legend.show_range(("%.0f%s" if k == 6 else "%.1f%s") % [lo, ["", " m", "", "", " m", " (dry)", " K", "", "", "", "", " %"][k]],
				("%.0f%s" if k == 6 else "%.1f%s") % [hi, ["", " m", " m per m", "", " m", " (wet)", " K", "", "", "", "", " %"][k]])
	return out


## A colour per plate, or per compound or element (those of the right panel).
func _kinds(k: int) -> PackedColorArray:
	var out := PackedColorArray()
	var m: int = land.n * land.n
	var colors: Array = []
	var share: Array = []
	if k == MAIN_ELEMENT:
		colors = COLORS
	elif k != PLATES:
		for c in _chem.compounds.size():
			colors.append(_compound_color(c))
			share.append(_chem.compounds[c].share)
	for i in m:
		if k == PLATES:
			if land.plate.is_empty():
				out.append(OTHER)
			elif land.border[i] > 0:
				out.append(BORDER_COLORS[land.border[i]])
			else:
				out.append(Color.from_hsv(fposmod(land.plate[i] * 0.381966, 1.0), 0.4, 0.62))
			continue
		var a: PackedFloat64Array = land.elements_at(i) if k == MAIN_ELEMENT else land.rock_at(i)
		var best := 0
		var top := -INF
		for c in a.size():
			var v: float = a[c] - (share[c] if k == ROCK_TYPE else 0.0)
			if v > top:
				top = v
				best = c
		out.append(colors[best])
	_legend.show_text({PLATES: "White: fold. Red: one dives. Blue: apart.",
			MAIN_COMPOUND: "Colours: the list on the right.", MAIN_ELEMENT: "Colours: the list on the right.",
			ROCK_TYPE: "What it has more of than the planet."}[k])
	return out


func _natural(i: int) -> Color:
	if land.height[i] <= 0.0:
		return Color(0.76, 0.7, 0.5).lerp(Color(0.25, 0.3, 0.33), clampf(-land.height[i] / 4.0, 0.0, 1.0))
	if land.is_river(i):
		return Color(0.2, 0.45, 0.65)
	var c := Color(0.62, 0.6, 0.36).lerp(Color(0.27, 0.45, 0.2), smoothstep(0.1, 0.55, land.wet[i]))
	c = Color(0.78, 0.72, 0.52).lerp(c, smoothstep(0.1, 0.5, land.height[i]))   # a beach
	return c.lerp(Color(0.46, 0.43, 0.4), smoothstep(0.55, 1.0, land.steep[i]))   # bare rock


## The colours' scale: from dark blue (low) to light yellow (high).
class Legend extends Control:
	const STOPS := [Color("14305c"), Color("1f6e8c"), Color("4fae8b"), Color("b9d77a"), Color("fdf3b0")]
	var _low := ""
	var _high := ""

	static func shade(f: float) -> Color:
		var x := clampf(f, 0.0, 1.0) * (STOPS.size() - 1)
		var k := mini(int(x), STOPS.size() - 2)
		return STOPS[k].lerp(STOPS[k + 1], x - k)

	func show_text(t: String) -> void:            # (no scale: words only)
		_low = t
		_high = ""
		queue_redraw()

	func show_range(low: String, high: String) -> void:
		_low = low
		_high = high
		queue_redraw()

	func _draw() -> void:
		for k in 64 if _high != "" else 0:
			draw_rect(Rect2(size.x * k / 64.0, 0, size.x / 64.0 + 1.0, 12), shade(k / 63.0))
		var f := get_theme_default_font()
		draw_string(f, Vector2(0, 28), _low, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
		draw_string(f, Vector2(0, 28), _high, HORIZONTAL_ALIGNMENT_RIGHT, size.x, 12)

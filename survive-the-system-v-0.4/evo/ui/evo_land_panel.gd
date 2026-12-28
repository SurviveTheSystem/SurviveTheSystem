extends PanelContainer
## The main scene's Terrain tab: the 3D planet, or a terrain from the editor, under the shown world. Drawn only:
## the plants' soil (α, β, γ, δ) doesn't follow it.

const Land := preload("res://evo/core/evo_land.gd")
const Earths := preload("res://evo/core/evo_earths.gd")

signal reshaped                                # the shown world changed size, for a planet
signal edit_asked(l: RefCounted)                # open the editor on this terrain (null: a new one)

var runner: EvoRunner
var world: EvoWorld:                           # the shown world
	set(w):
		world = w
		if is_node_ready():
			_tell()

var _list := OptionButton.new()
var _about := Label.new()
var _said := Label.new()
var _none := Button.new()
var _edit := Button.new()
var _hills := SpinBox.new()
var _wet := SpinBox.new()
var _speed := OptionButton.new()
var _as_planet := Button.new()

var planet_view: Node3D = null                 # EvoPlanetView


func _ready() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	v.custom_minimum_size.x = 440
	add_child(v)
	var t := Label.new()
	t.text = "Terrain"
	t.add_theme_font_size_override("font_size", 16)
	t.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(t)
	var row := HBoxContainer.new()
	v.add_child(row)
	_list.size_flags_horizontal = SIZE_EXPAND_FILL
	_list.clip_text = true
	row.add_child(_list)
	var b := Button.new()
	b.text = "Load"
	b.tooltip_text = "Puts this terrain under the shown world. Its life stays"
	b.pressed.connect(_load)
	row.add_child(b)
	_none.text = "Remove"
	_none.tooltip_text = "Back to the flat ground (the saved file stays)"
	_none.pressed.connect(func():
		world.land = null
		_said.text = ""
		_tell())
	row.add_child(_none)
	row = HBoxContainer.new()
	v.add_child(row)
	_edit.text = "Edit"
	_edit.tooltip_text = "Opens the terrain editor on the one under the world, or else on the one picked above"
	_edit.pressed.connect(_ask_edit)
	row.add_child(_edit)
	b = Button.new()
	b.text = "New terrain"
	b.tooltip_text = "Opens the terrain editor on a flat ground"
	b.pressed.connect(func(): edit_asked.emit(null))
	row.add_child(b)
	v.add_child(HSeparator.new())
	t = Label.new()
	t.text = "3D planet"
	t.add_theme_font_size_override("font_size", 16)
	t.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(t)
	row = HBoxContainer.new()
	v.add_child(row)
	for x in [["Hills number", _hills, 999999, 1, "Each number gives other hills"], ["Sea", _wet, 90, 30, "Part of the planet under water"]]:
		var l := Label.new()
		l.text = x[0]
		row.add_child(l)
		x[1].max_value = x[2]
		x[1].value = x[3]
		x[1].tooltip_text = x[4]
		row.add_child(x[1])
	_wet.suffix = "%"
	b = Button.new()
	b.text = "Make"
	b.tooltip_text = "A new planet under the shown world (256 x 256 m). Its life stays"
	b.pressed.connect(func(): make_planet(null))
	row.add_child(b)
	row = HBoxContainer.new()
	v.add_child(row)
	_as_planet.text = "Make it from the terrain above"
	_as_planet.tooltip_text = "The terrain picked in the list, in blocks, with its own sea"
	_as_planet.pressed.connect(func():
		var l := Land.new()
		var e: String = l.open(_list.get_item_text(_list.selected))
		if e == "":
			make_planet(l)
		else:
			_said.text = "Not opened: " + e)
	row.add_child(_as_planet)
	for x in [["Stopped", 0.0], ["10 steps/s", 10.0], ["30 steps/s", 30.0]]:
		_speed.add_item(x[0])
		_speed.set_item_metadata(-1, x[1])
	_speed.select(1)
	_speed.tooltip_text = "How fast its water, rock and air move (Pause stops them too)"
	_speed.item_selected.connect(func(k): planet_view.rate = _speed.get_item_metadata(k))
	row.add_child(_speed)
	v.add_child(HSeparator.new())
	v.add_child(_about)
	v.add_child(_said)
	for l in [_about, _said]:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 430
	_said.modulate = EvoTheme.DIM
	visibility_changed.connect(func():
		if is_visible_in_tree():
			fill())
	fill()


## The saved terrains (read again each time the tab opens).
func fill() -> void:
	var keep := _list.get_item_text(_list.selected) if _list.selected >= 0 else ""
	if world != null and world.land != null:
		keep = world.land.name
	_list.clear()
	for n in Land.names():
		_list.add_item(n)
		if n == keep:
			_list.select(_list.item_count - 1)
	_list.disabled = _list.item_count == 0
	_tell()


func _load() -> void:
	if _list.selected < 0:
		return
	var l := Land.new()
	var e: String = l.open(_list.get_item_text(_list.selected))
	_said.text = "Not loaded: " + e if e != "" else ""
	if e == "":
		world.land = l
	_tell()


## A planet under the shown world: of hills, or of terrain `from`.
func make_planet(from: RefCounted) -> void:
	var side := float(Land.N)
	if world.size.x > side or world.size.y > side:
		_said.text = "This world is larger than the planet. Set it to %d x %d m in Settings first (life beyond that is lost)." % [side, side]
		return
	_said.text = ""
	if world.size != Vector2(side, side):
		runner.sync()
		world.reshape(Vector2(side, side), world.soil.cell, world.scent.cell, world.grid_movers.cell, world.grid_still.cell)
		reshaped.emit()
	var l := Land.new()
	l.set_planet(int(_hills.value), _wet.value / 100.0, from)
	world.land = l
	_tell()


## A copy goes to the editor: the world's own changes only when it is used.
func _ask_edit() -> void:
	var l := Land.new()
	var e: String
	if world.land != null:
		e = l.from_dict(world.land.to_dict())
		if not l.planet.is_empty():                    # (the ground as it is now; used: a planet again)
			l.planet = {}
			l.name = "Planet ground"
	else:
		e = l.open(_list.get_item_text(_list.selected))
	if e != "":
		_said.text = "Not opened: " + e
		return
	edit_asked.emit(l)


func _tell() -> void:
	var l: RefCounted = world.land if world != null else null
	_as_planet.disabled = _list.selected < 0
	_none.disabled = l == null
	_edit.disabled = l == null and _list.selected < 0
	if l == null:
		_about.text = ("Flat ground." if _list.item_count > 0 else
				"Flat ground. No terrain saved yet: make one with New terrain.")
		return
	if planet_view != null and not l.planet.is_empty():
		if planet_view.land != l:
			_about.text = "Making the planet…"
			return
		if planet_view.error != "":
			_about.text = "Its water and rock can't move here: " + planet_view.error
			return
	var under := 0
	for k in l.heights.size():
		under += int(l.has_sea and l.heights[k] < l.sea) if l.pond.is_empty() else int(l.pond[k] >= 0.5)
	_about.text = "%s: %.0f to %.0f m high, %.0f %% under water\nWhat it holds: see the Elements layers, over the world" % ["“%s”" % l.name if l.planet.is_empty() else ("3D planet, hills number %d" % l.planet.seed if l.planet.from.is_empty() else "3D planet of “%s”" % l.name),
			l.bottom(), l.top(), 100.0 * under / l.heights.size()]
	if l.chem.has("elements"):
		_about.text += "\nMade of: %s, at %s." % [l.chem_name(), Earths.degrees(l.chem.temperature)]
	if world.size != Vector2(l.size, l.size):
		_about.text += ("\nMade for %d m, this world is %d x %d m: stretched to fit (heights stay)." %
				[l.size, world.size.x, world.size.y])

extends PanelContainer
## The main scene's Terrain tab: a terrain from the editor under the shown world. Drawn only;
## its materials change the soil when asked (EvoWorld.lay_soil).

const Land := preload("res://evo/core/evo_land.gd")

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
var _holds := GridContainer.new()              # what each material gives the soil
var _soil := Button.new()
var _none := Button.new()
var _edit := Button.new()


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
	v.add_child(_about)
	_holds.columns = Land.USED + 1
	_holds.add_theme_constant_override("h_separation", 16)
	v.add_child(_holds)
	_soil.text = "Set the soil from the materials"
	_soil.tooltip_text = ("Replaces the elements in the ground, once, by what each material holds (above; " +
			"100 % = the rule soil_per_cell of every element). The sea bed: as water. Press it again after a restart")
	_soil.pressed.connect(func():
		runner.sync()
		var change := world.lay_soil(world.land)
		_said.text = "Soil set (%+.0f of matter)" % change)
	v.add_child(_soil)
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


## A copy goes to the editor: the world's own changes only when it is used.
func _ask_edit() -> void:
	var l := Land.new()
	var e: String
	if world.land != null:
		e = l.from_dict(world.land.to_dict())
	else:
		e = l.open(_list.get_item_text(_list.selected))
	if e != "":
		_said.text = "Not opened: " + e
		return
	edit_asked.emit(l)


func _tell() -> void:
	var l: RefCounted = world.land if world != null else null
	_soil.disabled = l == null
	_none.disabled = l == null
	_edit.disabled = l == null and _list.selected < 0
	_table(l)
	if l == null:
		_about.text = ("Flat ground." if _list.item_count > 0 else
				"Flat ground. No terrain saved yet: make one with New terrain.")
		return
	var n := []
	n.resize(Land.KINDS.size() + 1)
	n.fill(0)
	for k in Land.N * Land.N:
		n[Land.KINDS.size() if l.has_sea and l.heights[k] < l.sea else int(l.kinds[k])] += 1
	var parts := PackedStringArray()
	for k in n.size():
		if n[k] > 0:
			parts.append("%s %.0f %%" % ["Sea" if k == Land.KINDS.size() else Land.KINDS[k][0],
					100.0 * n[k] / (Land.N * Land.N)])
	_about.text = "“%s”: %.0f to %.0f m high\n%s" % [l.name, l.bottom(), l.top(), " · ".join(parts)]
	if not l.chem.is_empty():
		_about.text += "\nMade of: %s. Life uses its %d most common elements; %s stay unused." % [
				l.chem_name(), Land.USED, " and ".join(l.chem.unused.map(func(x): return x[0]))]
	if world.size != Vector2(l.size, l.size):
		_about.text += ("\nMade for %d m, this world is %d x %d m: stretched to fit (heights stay)." %
				[l.size, world.size.x, world.size.y])


## Per material used in terrain l: how much of each element its ground holds.
func _table(l: RefCounted) -> void:
	for c in _holds.get_children():
		_holds.remove_child(c)
		c.queue_free()
	if l == null:
		return
	var called: Array = l.element_names()
	if called.is_empty():
		called = EvoRegistry.GREEK
	_cell("Ground", EvoTheme.DIM)
	for e in Land.USED:
		_cell(called[e], EvoRegistry.ELEMENT_COLORS[e])
	for k in Land.KINDS.size():
		_cell(Land.KINDS[k][0], Color.WHITE)
		for e in Land.USED:
			_cell("%.0f %%" % (l.holds(k, e) * 100.0), Color.WHITE)


func _cell(t: String, c: Color) -> void:
	var x := Label.new()
	x.text = t
	x.modulate = c
	_holds.add_child(x)

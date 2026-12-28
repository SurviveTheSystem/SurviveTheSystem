extends PanelContainer
## The main scene's Elements tab: the elements of a preset, what they combine into, and the
## properties of each. To look at only: the simulation doesn't use them.

const Chem := preload("res://evo/core/evo_chemistry.gd")
const Elements := preload("res://evo/core/evo_elements.gd")
const Mat := preload("res://evo/core/evo_material.gd")
const Stuff := preload("res://evo/core/evo_stuff.gd")
const TEN := "Earth: the ten cycles"              # EvoStuff.earth, else a preset of EvoElements
const FULL_NAMES := {"H": "hydrogen", "C": "carbon", "N": "nitrogen", "O": "oxygen", "Si": "silicon",
		"Fe": "iron", "Ca": "calcium", "S": "sulfur", "P": "phosphorus"}
const STATES := [Color(0.85, 0.68, 0.45), Color(0.45, 0.72, 1.0), Color(0.8, 0.9, 0.9)]   # solid, liquid, gas
const MANY := 10                               # reactions listed at most

var chem: RefCounted = null                    # EvoChemistry
var stuff: RefCounted = null                   # EvoStuff, for TEN only
var element := -1                              # only the compounds with this one, -1: all
var compound := -1                             # the one picked

var _picked := -1                              # the element picked
var _views: Array[Button] = []                 # elements, compounds
var _box := VBoxContainer.new()                # the compounds and what is above them
var _only := OptionButton.new()

var _pick := OptionButton.new()
var _heat := HSlider.new()
var _heat_said := Label.new()
var _unit := Button.new()
var _elements := Tree.new()
var _compounds := Tree.new()
var _title := Label.new()
var _about := Label.new()
var _celsius := true
var _sort := 0                                 # column of the compounds
var _down := false
var _facts: Array[Dictionary] = []             # per compound: EvoMaterial.of
var _task := -1
var _found := []


func _ready() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	add_child(v)
	var row := HBoxContainer.new()
	v.add_child(row)
	_pick.add_item(TEN)
	for n in Elements.BUILT_IN.keys() + Array(Elements.names()):
		_pick.add_item(n)
	_pick.tooltip_text = "A set of elements. The first one is what the 3D planet and the Cycles tab use"
	_pick.size_flags_horizontal = SIZE_EXPAND_FILL
	_pick.clip_text = true
	_pick.item_selected.connect(func(_k): load_preset())
	row.add_child(_pick)
	var group := ButtonGroup.new()
	for k in 2:
		var b := Button.new()
		b.text = ["Elements", "Compounds"][k]
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = k == 0
		b.focus_mode = FOCUS_NONE
		b.pressed.connect(show_list.bind(k == 1))
		_views.append(b)
		row.add_child(b)

	_set_up(_elements, [["Element", 116, "Its symbol and name"], ["Weight", 60, "Of one atom (hydrogen: 1)"],
			["Bonds", 56, "How many it makes"], ["Pull", 50, "How strongly it pulls on electrons"],
			["Strength", 70, "Of a bond with itself, kJ/mol"], ["Share", 60, "Part of all atoms"]])
	_elements.item_selected.connect(func():
		_picked = _elements.get_selected().get_metadata(0)
		_tell())
	v.add_child(_elements)

	_box.visible = false
	_box.size_flags_vertical = SIZE_EXPAND_FILL
	v.add_child(_box)
	row = HBoxContainer.new()
	_box.add_child(row)
	_only.tooltip_text = "Lists only the compounds with this element"
	_only.item_selected.connect(func(k):
		element = k - 1
		_show_compounds())
	row.add_child(_only)
	_heat.min_value = 20
	_heat.max_value = 2500
	_heat.step = 5
	_heat.size_flags_horizontal = SIZE_EXPAND_FILL
	_heat.size_flags_vertical = SIZE_SHRINK_CENTER
	_heat.tooltip_text = "The temperature: is each compound solid, liquid or gas?"
	_heat.value_changed.connect(func(_x): _show_compounds())
	row.add_child(_heat)
	_heat_said.custom_minimum_size.x = 60
	_heat_said.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_heat_said)
	_unit.text = "°C / K"
	_unit.tooltip_text = "Degrees or kelvins"
	_unit.pressed.connect(func():
		_celsius = not _celsius
		_show_compounds())
	row.add_child(_unit)
	_set_up(_compounds, [["Formula", 92, "Click a column's name to sort"], ["State", 62, "At the temperature above"], ["Melts", 70, ""], ["Boils", 70, ""],
			["Hard", 52, "0-10: talc 1, quartz 7, diamond 10"], ["Weight", 60, "Of one unit"]])
	_compounds.item_selected.connect(func():
		compound = _compounds.get_selected().get_metadata(0)
		_tell())
	_compounds.column_title_clicked.connect(func(k: int, _b: int):
		_down = not _down if _sort == k else k > 1        # (numbers: the biggest first)
		_sort = k
		_show_compounds())
	_box.add_child(_compounds)

	var card := EvoTheme.card()
	v.add_child(card)
	var c := VBoxContainer.new()
	card.add_child(c)
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", EvoTheme.ACCENT)
	c.add_child(_title)
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	s.custom_minimum_size.y = 175
	c.add_child(s)
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about.size_flags_horizontal = SIZE_EXPAND_FILL
	s.add_child(_about)
	visibility_changed.connect(func():
		if is_visible_in_tree() and chem == null and _task < 0:
			load_preset())


## The elements, or the compounds.
func show_list(compounds: bool) -> void:
	_elements.visible = not compounds
	_box.visible = compounds
	_views[int(compounds)].set_pressed_no_signal(true)
	if chem != null:
		_tell()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


## Works out the preset picked, on a thread.
func load_preset() -> void:
	if _task >= 0:
		return                                      # (_process looks at what is picked when it is done)
	var n := _pick.get_item_text(_pick.selected)
	_title.text = "Working it out…"
	_about.text = ""
	var out := []
	_found = out
	_task = WorkerThreadPool.add_task(func():
		var s: RefCounted = Stuff.earth(250.0) if n == TEN else null
		var c: RefCounted = s.uni.chem if s != null else Elements.chemistry(n)
		var facts: Array[Dictionary] = []
		if c != null:
			for i in c.compounds.size():
				facts.append(Mat.of(c, i))
		out.append_array([n, c, s, facts]))


func _process(_d: float) -> void:
	if _task < 0 or not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if _found[0] != _pick.get_item_text(_pick.selected):
		load_preset()
		return
	chem = _found[1]
	stuff = _found[2]
	_facts = _found[3]
	element = -1
	compound = -1
	_picked = -1
	_elements.clear()
	_compounds.clear()
	if chem == null:
		_title.text = "This preset can't be read"
		return
	_heat.set_value_no_signal(chem.temperature)
	_only.clear()
	_only.add_item("All of them")
	for e in chem.elements:
		_only.add_item("With %s" % FULL_NAMES.get(e.name, e.name))
	_show_elements()
	_show_compounds()


func _show_elements() -> void:
	_elements.clear()
	var top := _elements.create_item()
	for k in chem.elements.size():
		var e: Dictionary = chem.elements[k]
		var it := _elements.create_item(top)
		it.set_metadata(0, k)
		it.set_text(0, ("%s  %s" % [e.name, FULL_NAMES.get(e.name, "")]).strip_edges())
		_numbers(it, [_short(e.weight), str(e.bonds), "%.2f" % e.pull, "%.0f" % e.strength,
				"–" if stuff != null else ("%.1f %%" % (e.share * 100.0) if e.share >= 0.001 else "< 0.1 %")])
	_elements.set_column_title_tooltip_text(5, "Not set for this one: the planet's ground, air and sea say how much there is" if stuff != null else "Part of all atoms")


func _show_compounds() -> void:
	if chem == null:
		return
	_heat_said.text = _degrees(_heat.value)
	_compounds.clear()
	var top := _compounds.create_item()
	var list := range(chem.compounds.size()).filter(func(i): return element < 0 or chem.compounds[i].n[element] > 0)
	var key := func(i: int):
		var c: Dictionary = chem.compounds[i]
		return [c.name, chem.state(c, _heat.value), c.melts, c.boils, _facts[i].hard, c.weight][_sort]
	list.sort_custom(func(a, b):
		var x = key.call(a)
		var y = key.call(b)
		return a < b if x == y else ((x > y) == _down))
	for i in list:
		var c: Dictionary = chem.compounds[i]
		var s: int = chem.state(c, _heat.value)
		var it := _compounds.create_item(top)
		it.set_metadata(0, i)
		it.set_text(0, c.name)
		it.set_text(1, Chem.STATE_NAMES[s])
		it.set_custom_color(1, STATES[s])
		_numbers(it, [_degrees(c.melts), _degrees(c.boils), "%.1f" % _facts[i].hard, _short(c.weight)], 2)
		if i == compound:
			it.select(0)
	_tell()


## Everything about the element or the compound picked.
func _tell() -> void:
	if _elements.visible:
		_tell_element()
		return
	if compound < 0:
		_title.text = "%d elements, %d compounds" % [chem.elements.size(), chem.compounds.size()]
		_about.text = ("Click a compound to read about it.\n\nIts numbers are worked out from its atoms and bonds. They are " +
				"near the real ones, not equal: here water boils near %s." % _degrees(281.0))
		return
	var c: Dictionary = chem.compounds[compound]
	var f := _facts[compound]
	var parts := PackedStringArray()
	for e in c.n.size():
		if c.n[e] > 0:
			parts.append("%d %s" % [c.n[e], FULL_NAMES.get(chem.elements[e].name, chem.elements[e].name)])
	_title.text = c.name
	if stuff != null and stuff.slots.has(compound):
		var k: int = stuff.slots.find(compound)
		var job := {Stuff.STORE: "food store of life", Stuff.SEA: "sea, rain and ice", Stuff.BODY: "living matter",
				Stuff.SHELL: "shells and limestone", Stuff.ROCK: "sand and rock", Stuff.ORE: "rust, iron ore", Stuff.DARK: "dark rock",
				Stuff.SULFIDE: "iron sulfide, in mud", Stuff.PHOSPHATE: "phosphate, a food of plants", Stuff.ACID: "acid of the rain",
				Stuff.AIRY: "gas to breathe", Stuff.AIRY + 1: "gas plants take", Stuff.AIRY + 2: "most of the air", Stuff.AIRY + 3: "volcano gas"}
		_title.text += "  ·  " + job.get(k, "")
	var t := "%s: %s\n" % ["Metal" if f.metal else ("Crystal" if c.crystal else "Molecule"), ", ".join(parts)]
	t += "Density %.1f g/cm³  ·  tough %.1f  ·  conducts electricity %.1f, heat %.1f (of 10)\n" % [f.density, f.tough, f.electric, f.warmth]
	var turns := _reactions()
	t += "\nReactions with it:" if not turns.is_empty() else "\nNo reaction with it here."
	for x in turns.slice(0, MANY):
		t += "\n" + x
	if turns.size() > MANY:
		t += "\nand %d more" % (turns.size() - MANY)
	_about.text = t


func _tell_element() -> void:
	if _picked < 0:
		_title.text = "%d elements, %d compounds" % [chem.elements.size(), chem.compounds.size()]
		_about.text = "Click an element to read what it makes."
		return
	var e: Dictionary = chem.elements[_picked]
	_title.text = "%s  ·  %s" % [e.name, FULL_NAMES.get(e.name, "")] if FULL_NAMES.has(e.name) else e.name
	var t := "Makes %d bond%s. %s\n" % [e.bonds, "" if e.bonds == 1 else "s", "A metal: it holds its electrons loosely." if e.pull < Chem.LOOSE else "Not a metal: it holds its electrons."]
	var with := []
	for k in chem.elements.size():
		with.append([chem.bond(_picked, k), chem.elements[k].name])
	with.sort_custom(func(a, b): return a[0] > b[0])
	t += "\nOne bond with, strongest first (kJ/mol):\n" + "  ·  ".join(with.map(func(x): return "%s %.0f" % [x[1], x[0]]))
	t += "\n\nIt is in:\n" + "  ·  ".join(chem.compounds.filter(func(c): return c.n[_picked] > 0).map(func(c): return c.name))
	_about.text = t


func _reactions() -> PackedStringArray:
	var out := PackedStringArray()
	if stuff != null:
		for k in stuff.recipes.size():
			if not stuff.recipes[k].is_empty() and stuff.recipes[k].r.c.has(compound):
				out.append("%s:  %s" % [Stuff.DOES[k], stuff.equation(k)])
		return out
	for r in chem.reactions:
		if r.c.has(compound):
			out.append(chem.equation(r))
	return out


# --- Pieces ---------------------------------------------------------------------------------

func _degrees(k: float) -> String:
	return "%.0f °C" % (k - 273.15) if _celsius else "%.0f K" % k


static func _short(v: float) -> String:
	return "%.1f" % v if absf(v - roundf(v)) > 0.05 else "%.0f" % v


func _numbers(it: TreeItem, list: Array, from := 1) -> void:
	for k in list.size():
		it.set_text(from + k, list[k])
		it.set_text_alignment(from + k, HORIZONTAL_ALIGNMENT_RIGHT)


func _set_up(t: Tree, columns: Array) -> void:
	t.columns = columns.size()
	t.column_titles_visible = true
	t.hide_root = true
	t.select_mode = Tree.SELECT_ROW
	t.size_flags_vertical = SIZE_EXPAND_FILL
	t.custom_minimum_size.y = 120
	t.focus_mode = FOCUS_NONE                     # (else the keys that move the camera search in it)
	t.add_theme_constant_override("v_separation", 1)
	for k in columns.size():
		t.set_column_title(k, columns[k][0])
		t.set_column_title_tooltip_text(k, columns[k][2])
		t.set_column_title_alignment(k, HORIZONTAL_ALIGNMENT_LEFT if k == 0 else HORIZONTAL_ALIGNMENT_CENTER)
		t.set_column_custom_minimum_width(k, columns[k][1])
		t.set_column_expand(k, true)
		t.set_column_expand_ratio(k, columns[k][1])
		t.set_column_clip_content(k, true)

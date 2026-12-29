extends PanelContainer
## The main scene's Elements tab: the elements of a preset, what they combine into, the
## properties of each, the reactions, and Earth's cycles made of them. To look at only: the simulation doesn't use them.
## With `editing`: the terrain editor's chemistry window, over all of it, with everything side by side; for
## Earth's nine elements (EvoEarths). The cycles have a page of their own there (EvoCyclesPage).

const Chem := preload("res://evo/core/evo_chemistry.gd")
const Elements := preload("res://evo/core/evo_elements.gd")
const Mat := preload("res://evo/core/evo_material.gd")
const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const Earths := preload("res://evo/core/evo_earths.gd")
const TEN := "Earth: its cycles"              # EvoPlanetChemistry.earth, else a preset of EvoElements
const FULL_NAMES := {"H": "hydrogen", "C": "carbon", "N": "nitrogen", "O": "oxygen", "Si": "silicon",
		"Fe": "iron", "Ca": "calcium", "S": "sulfur", "P": "phosphorus"}
const STATES := [Color(0.85, 0.68, 0.45), Color(0.45, 0.72, 1.0), Color(0.8, 0.9, 0.9)]   # solid, liquid, gas
const Loops := preload("res://evo/ui/evo_loops_panel.gd")      # (its list of the cycles)
const Page := preload("res://evo/ui/evo_cycles_page.gd")      # (and when each thing happens)
enum { ELEMENTS, COMPOUNDS, REACTIONS, CYCLES }
const MANY := 10                               # reactions listed at most

signal used(c: Dictionary)                      # editing: for the terrain
signal closed

var editing := false
var earth := {}                                # editing: the one shown (as EvoEarths)
var chem: RefCounted = null                    # EvoChemistry
var stuff: RefCounted = null                   # EvoPlanetChemistry, for TEN only
var element := -1                              # only the compounds with this one, -1: all
var compound := -1                             # the one picked

var _picked := -1                              # the element picked
var _views: Array[Button] = []                 # one per list
var _view := ELEMENTS                          # the list shown
var _turns := Tree.new()                       # reactions
var _cycles := Tree.new()
var _sides := HBoxContainer.new()              # editing: all but the cycles
var _page: HBoxContainer = null                # editing: the cycles
var _turn_title := Label.new()                 # editing: about the reaction picked
var _turn_about := Label.new()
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
var _want := 0                                 # editing: changes so far
var _file := ""                                # editing: the one it was loaded from
var _value_row := HBoxContainer.new()
var _values := {}                              # editing: property -> SpinBox, of the element picked
var _temp := SpinBox.new()
var _temp_said := Label.new()
var _name := LineEdit.new()
var _said := Label.new()
var _delete := Button.new()
var _ask := ConfirmationDialog.new()
var _then := Callable()
var _found := []
var _filling := false                          # (lists being filled: what gets picked wasn't clicked)


func _ready() -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	add_child(v)
	var row := HBoxContainer.new()
	v.add_child(row)
	var parts: Array[Control] = [v, v, v, v]     # where each list goes
	if editing:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.06, 0.07, 0.09)      # (as the designer)
		sb.set_content_margin_all(12)
		add_theme_stylebox_override("panel", sb)
		var h := Label.new()
		h.text = "Chemistry"
		h.add_theme_font_size_override("font_size", 18)
		h.add_theme_color_override("font_color", EvoTheme.ACCENT)
		row.add_child(h)
		var pages := HBoxContainer.new()
		v.add_child(pages)
		var both := ButtonGroup.new()
		for k in [ELEMENTS, CYCLES]:
			var b := Button.new()
			b.text = "Elements, compounds, reactions" if k == ELEMENTS else "Cycles and their triggers"
			b.toggle_mode = true
			b.button_group = both
			b.button_pressed = k == ELEMENTS
			b.focus_mode = FOCUS_NONE
			b.add_theme_font_size_override("font_size", 15)
			b.pressed.connect(show_view.bind(k))
			pages.add_child(b)
			_views.append(b)
		_page = Page.new()
		_page.visible = false
		v.add_child(_page)
		var sides := _sides
		sides.size_flags_vertical = SIZE_EXPAND_FILL
		sides.add_theme_constant_override("separation", 10)
		v.add_child(sides)
		for k in 3:
			var c_ := EvoTheme.card()
			c_.size_flags_horizontal = SIZE_EXPAND_FILL
			c_.size_flags_stretch_ratio = [1.0, 1.0, 1.2][k]
			sides.add_child(c_)
			var b_ := VBoxContainer.new()
			c_.add_child(b_)
			parts[k] = b_
		parts[3] = parts[2]
		_fill()
	else:
		_pick.add_item(TEN)
		for n in Elements.BUILT_IN.keys() + Array(Elements.names()):
			_pick.add_item(n)
	_pick.tooltip_text = "A set of elements. The first one is what the 3D planet and the Cycles tab use"
	_pick.size_flags_horizontal = SIZE_EXPAND_FILL
	_pick.clip_text = true
	if editing:
		_pick.tooltip_text = "Loads Earth, or one you saved"
		_pick.allow_reselect = true
	_pick.item_selected.connect(func(_k):
		if editing:
			_open()
		else:
			load_preset())
	row.add_child(_pick)
	var group := ButtonGroup.new()
	for k in 4:
		var b := Button.new()
		b.text = ["Elements", "Compounds", "Reactions", "Cycles"][k]
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = k == 0
		b.focus_mode = FOCUS_NONE
		b.pressed.connect(show_view.bind(k))
		if editing:
			b.free()
			continue
		_views.append(b)
		row.add_child(b)
	if editing:
		_file_rows(row)
		_head(parts[0], "Elements")
		_head(parts[1], "Compounds")

	_set_up(_elements, [["Element", 116, "Its symbol and name"], ["Weight", 60, "Of one atom (hydrogen: 1)"],
			["Bonds", 56, "How many it makes"], ["Pull", 50, "How strongly it pulls on electrons"],
			["Strength", 70, "Of a bond with itself, kJ/mol"]] + ([] if editing else [["Share", 60, "Part of all atoms"]]))
	_elements.item_selected.connect(func():
		_picked = _elements.get_selected().get_metadata(0)
		_show_values()
		_clicked(ELEMENTS))
	parts[0].add_child(_elements)
	if editing:
		_edit_rows(parts[0])

	_box.visible = editing
	_box.size_flags_vertical = SIZE_EXPAND_FILL
	parts[1].add_child(_box)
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
		_clicked(COMPOUNDS))
	_compounds.column_title_clicked.connect(func(k: int, _b: int):
		_down = not _down if _sort == k else k > 1        # (numbers: the biggest first)
		_sort = k
		_show_compounds())
	_box.add_child(_compounds)
	_set_up(_turns, [["Reaction", 175, "What it is"], ["Equation", 225, "What goes in = what comes out"], ["Energy", 60, "> 0: it gives energy, < 0: it needs some. 1 = what one unit of dead plants gives"]])
	_set_up(_cycles, [["Cycle", 200, "Open one to see its steps"], ["From", 110, ""], ["To", 110, ""]])
	for k in 2:
		var t: Tree = [_turns, _cycles][k]
		t.visible = editing and k == 0
		t.item_selected.connect(_clicked.bind(REACTIONS + k))
		if editing and k == 0:
			_head(parts[2], "Reactions")
		parts[2 + k].add_child(t)

	var card := EvoTheme.card()
	parts[0].add_child(card)
	var c := VBoxContainer.new()
	card.add_child(c)
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", EvoTheme.ACCENT)
	c.add_child(_title)
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	s.custom_minimum_size.y = 95 if editing else 175
	c.add_child(s)
	if editing:
		var about := EvoTheme.card()                 # (beside its list: what triggers it)
		parts[2].add_child(about)
		var r := VBoxContainer.new()
		about.add_child(r)
		_turn_title.add_theme_font_size_override("font_size", 15)
		_turn_title.add_theme_color_override("font_color", EvoTheme.ACCENT)
		r.add_child(_turn_title)
		_turn_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_turn_about.custom_minimum_size.y = 190
		r.add_child(_turn_about)
		_said.modulate = EvoTheme.DIM
		v.add_child(_said)
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about.size_flags_horizontal = SIZE_EXPAND_FILL
	s.add_child(_about)
	visibility_changed.connect(func():
		if is_visible_in_tree() and chem == null and _task < 0:
			load_preset())
	if editing:
		load_preset()


func _head(v: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(l)


## Something was picked in list k: the card tells about it.
func _clicked(k: int) -> void:
	if not _filling:
		_view = k
		_tell()


## One of the lists: ELEMENTS, COMPOUNDS, REACTIONS or CYCLES.
func show_view(k: int) -> void:
	if editing:                                     # (all but the cycles are there at once)
		_page.visible = k == CYCLES
		_sides.visible = k != CYCLES
		for i in 2:
			_views[i].set_pressed_no_signal((i == 1) == (k == CYCLES))
		if k == CYCLES:
			return
		_view = k
		if chem != null:
			_tell()
		return
	_view = k
	_elements.visible = k == ELEMENTS
	_value_row.visible = k == ELEMENTS
	_box.visible = k == COMPOUNDS
	_turns.visible = k == REACTIONS
	_cycles.visible = k == CYCLES
	for i in _views.size():
		_views[i].set_pressed_no_signal(i == k)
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
	var n := _pick.get_item_text(_pick.selected) if not editing else str(_want)
	var e := earth.duplicate(true)
	_title.text = "Working it out…"
	_about.text = ""
	var out := []
	_found = out
	_task = WorkerThreadPool.add_task(func():
		var s: RefCounted = Earths.stuff(e) if not e.is_empty() else (Stuff.earth(Stuff.USUAL) if n == TEN else null)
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
	if _found[0] != (str(_want) if editing else _pick.get_item_text(_pick.selected)):
		load_preset()
		return
	chem = _found[1]
	stuff = _found[2]
	_facts = _found[3]
	if not editing:                                # (else the same ones stay picked)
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
	_only.select(element + 1)
	_filling = true
	_show_elements()
	_filling = false
	_show_reactions()
	_show_cycles()
	if editing:
		_page.show_stuff(stuff)
	_show_compounds()


## The full name of element e of an Earth. Silicon is all of its rock while the others sleep.
static func called(e: int) -> String:
	var n: String = FULL_NAMES[Stuff.EARTH[e][0]]
	return "rock (%s)" % n if e == Loops.OF[Loops.SILICON] and not Stuff.ASLEEP.is_empty() else n


## Row `it` in grey: not used for now.
func _grey(it: TreeItem) -> void:
	for c in it.get_tree().columns:
		it.set_custom_color(c, Loops.GREY)
		it.set_tooltip_text(c, Stuff.LATER)


func _show_elements() -> void:
	_elements.clear()
	var top := _elements.create_item()
	for k in chem.elements.size():
		var e: Dictionary = chem.elements[k]
		var it := _elements.create_item(top)
		it.set_metadata(0, k)
		it.set_text(0, ("%s  %s" % [e.name, called(k) if stuff != null else FULL_NAMES.get(e.name, "")]).strip_edges())
		_numbers(it, [_short(e.weight), str(e.bonds), "%.2f" % e.pull, "%.0f" % e.strength] + ([] if editing else [
				"–" if stuff != null else ("%.1f %%" % (e.share * 100.0) if e.share >= 0.001 else "< 0.1 %")]))
		if stuff != null and Stuff.ASLEEP.has(k):
			_grey(it)
		if k == _picked:
			it.select(0)
	if editing:
		return
	_elements.set_column_title_tooltip_text(5, "" if editing else "Not set for this one: the planet's ground, air and sea say how much there is" if stuff != null else "Part of all atoms")


func _show_compounds() -> void:
	if chem == null:
		return
	_heat_said.text = _degrees(_heat.value)
	_compounds.clear()
	_filling = true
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
		if stuff != null and Stuff.asleep(stuff.slots.find(i)):
			_grey(it)
		if i == compound:
			it.select(0)
	_filling = false
	_tell()


## Everything about the element or the compound picked.
func _tell() -> void:
	if editing:
		_tell_reaction()
		if _view == REACTIONS:
			return
	match _view:
		ELEMENTS:
			_tell_element()
			return
		REACTIONS:
			_tell_reaction()
			return
		CYCLES:
			_tell_cycle()
			return
	if compound < 0:
		_title.text = "%d elements, %d compounds" % [chem.elements.size(), chem.compounds.size()]
		_about.text = "Click a compound to read about it.\n\n" + ("Where they melt and boil is as measured on Earth, and moves when you change an element. The rest is worked out from their atoms and bonds." if stuff != null
				else "Its numbers are worked out from its atoms and bonds. They are near the real ones, not equal: here water boils near %s." % _degrees(281.0))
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
		var job := {Stuff.STORE: "sugar: food and wood of life", Stuff.SEA: "sea, rain and ice", Stuff.BODY: "living matter",
				Stuff.SHELL: "shells and limestone", Stuff.ROCK: "rock and sand", Stuff.ORE: "rust, iron ore", Stuff.DARK: "dark rock",
				Stuff.SULFIDE: "iron sulfide, in mud", Stuff.PHOSPHATE: "phosphate, a food of plants", Stuff.ACID: "acid of the rain",
				Stuff.AIRY: "gas to breathe", Stuff.AIRY + 1: "gas plants take", Stuff.AIRY + 2: "most of the air", Stuff.AIRY + 3: "volcano gas",
				Stuff.LOST + 1: "limestone, dissolved: only in water", Stuff.NITRATE: "nitrate, in water: a food of plants",
				Stuff.AMMONIA: "ammonia, held by the ground: a food of plants"}
		_title.text += "  ·  " + job.get(k, "")
	var t := (Stuff.LATER + ".\n" if stuff != null and Stuff.asleep(stuff.slots.find(compound)) else "") + "%s: %s\n" % ["Metal" if f.metal else ("Crystal" if c.crystal else "Molecule"), ", ".join(parts)]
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
		_about.text = "Click an element to read what it makes%s." % (", and to change it" if editing else "")
		if editing and stuff.why != "":
			_about.text += "\n\nNo life could live with it: %s." % stuff.why
		return
	var e: Dictionary = chem.elements[_picked]
	_title.text = "%s  ·  %s" % [e.name, called(_picked) if stuff != null else FULL_NAMES[e.name]] if FULL_NAMES.has(e.name) else e.name
	var t := (Stuff.LATER + ".\n" if stuff != null and Stuff.ASLEEP.has(_picked) else "") + "Makes %d bond%s. %s\n" % [e.bonds, "" if e.bonds == 1 else "s", "A metal: it holds its electrons loosely." if e.pull < Chem.LOOSE else "Not a metal: it holds its electrons."]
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


# --- Reactions and cycles ------------------------------------------------------------------

func _show_reactions() -> void:
	_turns.clear()
	var top := _turns.create_item()
	if stuff == null:
		for k in chem.reactions.size():
			var r: Dictionary = chem.reactions[k]
			var it := _turns.create_item(top)
			it.set_metadata(0, k)
			it.set_text(0, "Reaction %d" % (k + 1))
			it.set_text(1, chem.equation(r))
			it.set_text(2, "%.0f" % r.gives)
		return
	for k in stuff.recipes.size():
		if stuff.recipes[k].is_empty():
			continue
		var it := _turns.create_item(top)
		it.set_metadata(0, k)
		it.set_text(0, Stuff.DOES[k])
		it.set_text(1, stuff.equation(k))
		it.set_tooltip_text(1, stuff.equation(k))
		it.set_text(2, "%+.1f" % stuff.energies[k])
		it.set_text_alignment(2, HORIZONTAL_ALIGNMENT_RIGHT)
		it.set_custom_color(2, Color(0.55, 0.9, 0.55) if stuff.energies[k] > 0.0 else Color(1.0, 0.7, 0.5))
		if Stuff.idle(k):
			_grey(it)


func _tell_reaction() -> void:
	var title := _turn_title if editing else _title
	var about := _turn_about if editing else _about
	var it := _turns.get_selected()
	if it == null:
		title.text = "%d reactions" % _turns.get_root().get_child_count()
		about.text = "Click a reaction to read what triggers it. Both sides have the same atoms: nothing is lost."
		return
	var k: int = it.get_metadata(0)
	title.text = it.get_text(0)
	about.text = it.get_text(1)
	if stuff == null:
		return
	if Stuff.idle(k):
		about.text += "\n" + Stuff.LATER + "."
	about.text += "\n%s\n%s\nIt %s energy." % [Page.words(k, stuff), _why(k), "gives" if stuff.energies[k] > 0.0 else "needs"]
	var of := PackedStringArray()
	for l in (Loops.EVERY if Stuff.idle(k) else Loops.LOOPS):
		if l[4].any(func(m): return m[3].any(func(x): return x[0] == k)):
			of.append(l[0].to_lower())
	if not of.is_empty():
		about.text += " A step of these cycles: %s." % ", ".join(of)


## What triggers a reaction, or a move.
func _why(k: int) -> String:
	return "\n".join(Page.told(Page.why(k, stuff)).map(func(x): return "%s: %s" % x))


func _show_cycles() -> void:
	_cycles.clear()
	var top := _cycles.create_item()
	if stuff == null:                              # (the other presets have no planet)
		return
	for k in Loops.LOOPS.size():
		var l: Array = Loops.LOOPS[k]
		var it := _cycles.create_item(top)
		it.set_metadata(0, [k, -1])
		it.set_text(0, l[0])
		it.set_custom_color(0, l[1])
		it.set_text(1, "%d steps" % l[4].size())
		it.collapsed = true
		if Loops.asleep(k):
			_grey(it)
		for i in l[4].size():
			var m: Array = l[4][i]
			var s := _cycles.create_item(it)
			s.set_metadata(0, [k, i])
			s.set_text(0, "%d  %s" % [i + 1, m[2]])
			s.set_text(1, l[3][m[0]][0])
			s.set_text(2, l[3][m[1]][0])
			for c in 3:
				s.set_tooltip_text(c, s.get_text(c))
			if Loops.asleep(k):
				_grey(s)


func _tell_cycle() -> void:
	if stuff == null:
		_title.text = "No cycles for this one"
		_about.text = "They are those of the 3D planet: pick “%s” in the list." % TEN
		return
	var it := _cycles.get_selected()
	if it == null:
		_title.text = "Earth's %d cycles" % Loops.LOOPS.size()
		_about.text = "Click a cycle to open it and read its steps." + ("" if editing else "\n\nThe Cycles tab shows how fast each one turns.")
		return
	var at: Array = it.get_metadata(0)
	var l: Array = Loops.LOOPS[at[0]]
	if at[1] < 0:
		it.set_deferred("collapsed", false)
		_title.text = "%s cycle" % l[0]
		var t := "Where it is:"
		for p in l[3]:
			t += "\n%s%s" % [p[0], "  (%s)" % stuff.name_of(p[1]) if p[1] >= 0 else ""]
		_about.text = t
		return
	var m: Array = l[4][at[1]]
	_title.text = "%s: %s" % [l[0], m[2]]
	_about.text = "From: %s\nTo: %s\n" % [l[3][m[0]][0], l[3][m[1]][0]]
	for x in m[3]:
		_about.text += "\n%s%s\n" % ["%s:  %s\n" % [Stuff.DOES[x[0]], stuff.equation(x[0])] if x[0] >= 0 and x[0] < Stuff.DOES.size() else "", _why(x[0])]


# --- Editing --------------------------------------------------------------------------------

func _edit_rows(v: Control) -> void:
	var grid := GridContainer.new()
	grid.columns = 4
	_value_row.add_child(grid)
	grid.size_flags_horizontal = SIZE_EXPAND_FILL
	v.add_child(_value_row)
	for x in [["Weight", "weight"], ["Bonds", "bonds"], ["Pull", "pull"], ["Strength", "strength"]]:
		var l := Label.new()
		l.text = x[0]
		grid.add_child(l)
		var s := SpinBox.new()
		var lim: Array = Earths.LIMITS[x[1]]
		s.min_value = lim[0]
		s.max_value = lim[1]
		s.step = lim[2]
		s.editable = false
		s.tooltip_text = "Of the element picked in the list"
		s.size_flags_horizontal = SIZE_EXPAND_FILL
		s.value_changed.connect(func(y: float):
			if _picked >= 0:
				earth.elements[_picked][x[1]] = roundi(y) if x[1] == "bonds" else y
				_changed())
		_values[x[1]] = s
		grid.add_child(s)
	var row := HBoxContainer.new()
	v.add_child(row)
	var t := Label.new()
	t.text = "Temperature"
	row.add_child(t)
	_temp.min_value = Earths.COLDEST
	_temp.max_value = Earths.HOTTEST
	_temp.suffix = "K"
	_temp.value_changed.connect(func(y: float):
		earth.temperature = y
		_changed())
	row.add_child(_temp)
	row.add_child(_temp_said)
	_show_values()


func _file_rows(row: Control) -> void:
	_name.placeholder_text = "Name of this chemistry"
	_name.size_flags_horizontal = SIZE_EXPAND_FILL
	_name.custom_minimum_size.x = 160
	_name.text_submitted.connect(func(_t): save())
	row.add_child(_name)
	for x in [[Button.new(), "Save", "Then it is in the list above", save],
			[_delete, "Delete", "Deletes the saved one", func(): _question("Delete the saved chemistry “%s”? This can't be undone." % _file, func():
				Earths.remove(_file)
				_said.text = "Deleted “%s”" % _file
				_file = ""
				_fill())],
			[Button.new(), "Use in this terrain", "The terrain is made of it", func():
				used.emit(earth.duplicate(true))
				closed.emit()],
			[Button.new(), "Close", "The terrain stays as it is", func(): closed.emit()]]:
		x[0].text = x[1]
		x[0].tooltip_text = x[2]
		x[0].pressed.connect(x[3])
		row.add_child(x[0])
	add_child(_ask)
	_ask.confirmed.connect(func(): _then.call())
	_name.text = _file


## The list: Earth, then the saved ones; the one it was loaded from picked.
func _fill() -> void:
	if _file == "" and (earth.name == Earths.EARTH or FileAccess.file_exists(Earths.path_of(earth.name))):
		_file = earth.name
	_pick.clear()
	_pick.add_item(Earths.EARTH)
	for n in Earths.names():
		_pick.add_item(n)
	_pick.select(-1)
	for k in _pick.item_count:
		if _pick.get_item_text(k) == _file:
			_pick.select(k)
	if _pick.selected < 0:
		_pick.text = earth.name
	_delete.disabled = _file == "" or _file == Earths.EARTH


func _open() -> void:
	var n := _pick.get_item_text(_pick.selected)
	var c := Earths.open(n)
	if c.is_empty():
		_said.text = "“%s” can't be read" % n
		_fill()
		return
	earth = c
	_file = n
	_name.text = n
	_said.text = "Loaded “%s”" % n
	_fill()
	_show_values()
	_want += 1
	load_preset()


func _changed() -> void:
	if not earth.name.ends_with(", changed"):
		earth.name += ", changed"
	_said.text = "Changed, not saved"
	_show_values()
	_want += 1
	load_preset()


func _show_values() -> void:
	if not editing:
		return
	for p in _values:
		_values[p].editable = _picked >= 0
		if _picked >= 0:
			_values[p].set_value_no_signal(earth.elements[_picked][p])
	_temp.set_value_no_signal(earth.temperature)
	_temp_said.text = "= %.0f °C" % (earth.temperature - 273.15)


## Saves, asking first if another one has this name.
func save() -> void:
	var n: String = Earths.clean(_name.text)
	if n == "" or n.to_lower() == Earths.EARTH.to_lower():
		_said.text = "Give it a name first" if n == "" else "Earth stays as it is: give yours another name"
		_name.grab_focus()
		return
	var go := func():
		var c := earth.duplicate(true)
		c.name = n
		var e := Earths.save(c)
		if e != "":
			_said.text = "Not saved: " + e
			return
		earth = c
		_file = n
		_name.text = n
		_name.release_focus()
		_said.text = "Saved as “%s”" % n
		_fill()
	if n != _file and FileAccess.file_exists(Earths.path_of(n)):
		_question("Another chemistry is already called “%s”. Replace it?" % n, go)
	else:
		go.call()


func _question(t: String, then: Callable) -> void:
	_then = then
	_ask.dialog_text = t
	_ask.popup_centered()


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
	var narrow := 0.72 if editing else 1.0        # (three side by side; they widen with the window)
	for k in columns.size():
		t.set_column_title(k, columns[k][0])
		t.set_column_title_tooltip_text(k, columns[k][2])
		t.set_column_title_alignment(k, HORIZONTAL_ALIGNMENT_LEFT if k == 0 else HORIZONTAL_ALIGNMENT_CENTER)
		t.set_column_custom_minimum_width(k, int(columns[k][1] * (1.0 if k == 0 and t == _elements else narrow)))
		t.set_column_expand(k, true)
		t.set_column_expand_ratio(k, columns[k][1])
		t.set_column_clip_content(k, true)

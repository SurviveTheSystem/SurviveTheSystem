extends Control
## The chemistry on its own (EvoChemistry; scene evo_chemistry.tscn, run it with F6): elements
## typed in, saved and loaded (EvoElements), what they combine into, how these react, whether life
## looks possible, what its compounds are good for as materials (EvoMaterial), and a workbench to
## try them (EvoBench).
## Nothing here touches the simulation.

const Chem := preload("res://evo/core/evo_chemistry.gd")
const Material_ := preload("res://evo/core/evo_material.gd")
const Elements := preload("res://evo/core/evo_elements.gd")
const BenchPanel := preload("res://evo/ui/evo_bench_panel.gd")
const COLORS := [Color("4c9bf5"), Color("e8703c"), Color("2bb585"), Color("dba21f"), Color("e0659a"), Color("a398f0")]
const STATE_COLORS := [Color("b08d6a"), Color("4c9bf5"), Color("c9d6df")]
const T_MAX := 600.0                           # the temperature bars go from 0 to this
const ROWS := 60                               # reactions listed at most
enum { ALL, PICKED, LIGHT }

var chem: RefCounted
var temperature := 290.0
var picked := 0                                # the compound shown on the right

var _status := Label.new()
var _elements := GridContainer.new()
var _fields: Array[Dictionary] = []            # per element: property -> its LineEdit
var _preset := OptionButton.new()
var _preset_name := LineEdit.new()
var _delete_btn := Button.new()
var _sure := ConfirmationDialog.new()
var _sure_do := Callable()
var _bonds := GridContainer.new()
var _checks := VBoxContainer.new()
var _craft := VBoxContainer.new()
var _temp := HSlider.new()
var _temp_label := Label.new()
var _cards := HFlowContainer.new()
var _detail := Label.new()
var _filter := OptionButton.new()
var _reactions := VBoxContainer.new()
var _craft_task := -1                          # trying out this chemistry's metals
var _craft_for: RefCounted = null
var _craft_found: Array = []
var _bench := BenchPanel.new()
var _tabs := TabContainer.new()


func _ready() -> void:
	theme = EvoTheme.make()
	get_window().content_scale_factor = 0.75      # (three columns: more room)
	var back := ColorRect.new()
	back.color = Color(0.07, 0.085, 0.1)
	back.set_anchors_preset(PRESET_FULL_RECT)
	add_child(back)
	var page := VBoxContainer.new()
	page.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 10)
	page.add_theme_constant_override("separation", 8)
	add_child(page)
	page.add_child(_header())
	var body := HBoxContainer.new()
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	page.add_child(body)
	body.add_child(_left())
	body.add_child(_middle())
	body.add_child(_right())
	_sure.confirmed.connect(func(): _sure_do.call())
	add_child(_sure)
	_list_presets(Elements.current)
	_load(Elements.current)


func _exit_tree() -> void:
	get_window().content_scale_factor = 1.0
	if _craft_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_craft_task)


func _process(_d: float) -> void:
	if _craft_task >= 0 and WorkerThreadPool.is_task_completed(_craft_task):
		WorkerThreadPool.wait_for_task_completion(_craft_task)
		_craft_task = -1
		if _craft_for == chem:
			_list_checks(_craft, _craft_found)
		else:                                     # (other elements since)
			_try_craft()


## Metal is tried on the workbench: in the background.
func _try_craft() -> void:
	if _craft_task >= 0:
		return
	_craft_for = chem
	var c := chem
	_craft_task = WorkerThreadPool.add_task(func(): _craft_found = Material_.checks(c))


# --- Layout ---------------------------------------------------------------------------------

func _header() -> Control:
	var bar := PanelContainer.new()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	bar.add_child(row)
	row.add_child(_title("Chemistry", 18))
	row.add_child(VSeparator.new())
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	_status.modulate = EvoTheme.DIM
	row.add_child(_status)
	return bar


func _left() -> Control:
	var box := _column(380)
	var c := _card(box, "Elements", "Type in any value to change it.")
	_make_fields()
	c.add_child(_elements)
	var row := HBoxContainer.new()
	c.add_child(row)
	row.add_child(_text("Preset"))
	_preset.size_flags_horizontal = SIZE_EXPAND_FILL
	_preset.clip_text = true
	_preset.item_selected.connect(func(k): _load(_preset.get_item_text(k)))
	row.add_child(_preset)
	_delete_btn.text = "Delete"
	_delete_btn.pressed.connect(func():
		var n := _preset.text
		_ask("Delete the preset \"%s\"? This can't be undone." % n, func():
			Elements.remove(n)
			Elements.current = "Earth"
			_list_presets("")
			_status.text = "Preset \"%s\" deleted" % n))
	row.add_child(_delete_btn)
	row = HBoxContainer.new()
	c.add_child(row)
	_preset_name.placeholder_text = "Name to save these elements under"
	_preset_name.size_flags_horizontal = SIZE_EXPAND_FILL
	_preset_name.text_submitted.connect(func(_t): _save())
	row.add_child(_preset_name)
	var save := Button.new()
	save.text = "Save"
	save.pressed.connect(_save)
	row.add_child(save)
	c = _card(box, "Bonds between them (kJ/mol)", "How strong one bond is. A big difference in pull makes it stronger.")
	_bonds.columns = Chem.N + 1
	c.add_child(_bonds)
	c = _card(box, "Is life possible?", "At the temperature chosen, with what is really there.")
	c.add_child(_checks)
	c = _card(box, "Good for crafting?", "At the planet's temperature, with what is there or what life can make.")
	c.add_child(_craft)
	return box.get_parent()


## A line per element, an input per property.
func _make_fields() -> void:
	_elements.columns = 7
	for h in [["", ""], ["name", "One capital, and up to two small letters"],
			["weight", "Mass of an atom (hydrogen 1, carbon 12, iron 56). Heavier: denser, boils later. 1 to 250"],
			["bonds", "How many links an atom makes (valence). 1 to 4"],
			["pull", "How strongly it attracts electrons (electronegativity). Far apart: strong, charged bonds. Below 2: a metal. 0.5 to 4"],
			["strength", "Energy of one bond with itself, in kJ/mol. 20 to 1000"],
			["share %", "Part of all the planet's atoms. Change one: the others make room, in proportion"]]:
		var l := _text(h[0])
		l.modulate = EvoTheme.DIM
		l.tooltip_text = h[1]
		l.mouse_filter = MOUSE_FILTER_STOP
		_elements.add_child(l)
	for e in Chem.N:
		var dot := _text("●")
		dot.add_theme_color_override("font_color", COLORS[e])
		_elements.add_child(dot)
		var line := {}
		for k in [["name", 38], ["weight", 50], ["bonds", 38], ["pull", 46], ["strength", 56], ["share", 62]]:
			var f := LineEdit.new()
			f.add_theme_constant_override("minimum_character_width", 0)
			f.custom_minimum_size.x = k[1]
			f.select_all_on_focus = true
			f.text_submitted.connect(func(_t): _edited(e, k[0]))
			f.focus_exited.connect(_edited.bind(e, k[0]))
			_elements.add_child(f)
			line[k[0]] = f
		_fields.append(line)


func _field_text(e: int, k: String) -> String:
	var v = chem.elements[e][k]
	match k:
		"name": return v
		"bonds": return str(int(v))
		"share": return String.num(v * 100.0, 1 if v >= 0.01 else 4)
		"strength": return String.num(v, 0)
	return String.num(v, 2)


func _fill_fields() -> void:
	for e in _fields.size():
		for k in _fields[e]:
			_fields[e][k].text = _field_text(e, k)


## A value was typed in: the chemistry is made again with it.
func _edited(e: int, k: String) -> void:
	var t: String = _fields[e][k].text.strip_edges().replace(",", ".").trim_suffix("%")
	if t == _field_text(e, k):
		return
	var list: Array[Dictionary] = []
	for x in chem.elements:
		list.append(x.duplicate())
	var wrong := ""
	if k == "name":
		if not Elements.good_name(t):
			wrong = "a name is one capital, then up to two small letters"
		elif list.any(func(x): return x.name == t):
			wrong = "another element is called %s" % t
		list[e].name = t
	else:
		var lim: Array = Elements.LIMITS[k]
		var v := t.to_float() / (100.0 if k == "share" else 1.0)
		if not t.is_valid_float() or v < lim[0] or v > lim[1]:
			wrong = "%s goes from %s to %s" % [k, lim[0], lim[1]] if k != "share" else "share goes from 0 to 100 %"
		elif k == "bonds" and v != roundf(v):
			wrong = "bonds are whole numbers"
		elif k == "share":                         # the others make room, in proportion
			var rest: float = 1.0 - list[e].share
			if rest < 1e-9 and v < 1.0:
				for x in list:
					x.share = (1.0 - v) / (list.size() - 1)
			else:
				for x in list:
					x.share *= (1.0 - v) / maxf(rest, 1e-9)
		list[e][k] = int(v) if k == "bonds" else v
	list = Elements.check(list) if wrong == "" else list
	if wrong != "" or list.is_empty():
		_fields[e][k].text = _field_text(e, k)
		_status.text = "Not changed: " + wrong
		return
	_preset.select(0)
	_delete_btn.disabled = true
	_show(Chem.from_elements(list), "Your elements")


func _list_presets(now: String) -> void:
	_preset.clear()
	_preset.add_item("Choose…")
	_preset.set_item_disabled(0, true)
	for n in Elements.BUILT_IN.keys() + Array(Elements.names()):
		_preset.add_item(n)
		if n == now:
			_preset.select(_preset.item_count - 1)
	_delete_btn.disabled = now == "" or Elements.BUILT_IN.has(now)


func _load(n: String) -> void:
	var list := Elements.open(n)
	_delete_btn.disabled = Elements.BUILT_IN.has(n)
	if list.is_empty():
		_status.text = "\"%s\" can't be read" % n
		return
	Elements.current = n
	_show(Chem.from_elements(list), n)


func _save() -> void:
	var n := Elements.clean(_preset_name.text)
	var write := func():
		var wrong := Elements.save(n, chem.elements)
		_status.text = wrong if wrong != "" else "Saved as \"%s\"" % n
		if wrong == "":
			_list_presets(n)
			Elements.current = n
			_preset_name.text = ""
	if Elements.names().has(n):
		_ask("Replace the preset \"%s\"?" % n, write)
	else:
		write.call()


func _ask(what: String, then: Callable) -> void:
	_sure.dialog_text = what
	_sure_do = then
	_sure.popup_centered()


func _middle() -> Control:
	_tabs.size_flags_horizontal = SIZE_EXPAND_FILL
	var col := VBoxContainer.new()
	col.name = "Compounds"
	_tabs.add_child(col)
	_tabs.add_child(_bench)
	col.add_theme_constant_override("separation", 8)
	var p := PanelContainer.new()
	col.add_child(p)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	p.add_child(row)
	row.add_child(_text("Temperature"))
	_temp.min_value = 50
	_temp.max_value = T_MAX
	_temp.step = 5
	_temp.size_flags_horizontal = SIZE_EXPAND_FILL
	_temp.size_flags_vertical = SIZE_SHRINK_CENTER
	_temp.value_changed.connect(func(v):
		temperature = v
		_refresh())
	row.add_child(_temp)
	_temp_label.custom_minimum_size.x = 110
	row.add_child(_temp_label)
	for s in 3:
		var l := _text("■ " + Chem.STATE_NAMES[s])
		l.add_theme_color_override("font_color", STATE_COLORS[s])
		row.add_child(l)
	var panel := PanelContainer.new()
	panel.size_flags_vertical = SIZE_EXPAND_FILL
	col.add_child(panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	_cards.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(_cards)
	return _tabs


func _right() -> Control:
	var box := _column(430)
	var c := _card(box, "Picked compound", "")
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	c.add_child(_detail)
	var put := Button.new()
	put.text = "Put 1 kg on the workbench"
	put.pressed.connect(func():
		_tabs.current_tab = 1
		_bench.put(picked, 1.0))
	c.add_child(put)
	c = _card(box, "Reactions", "")
	for t in ["All, simplest first", "With the picked compound", "Light could store energy"]:
		_filter.add_item(t)
	_filter.item_selected.connect(func(_k): _show_reactions())
	c.add_child(_filter)
	_reactions.add_theme_constant_override("separation", 6)
	c.add_child(_reactions)
	return box.get_parent()


func _column(w: float) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.x = w
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var box := VBoxContainer.new()
	box.size_flags_horizontal = SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	return box


func _card(to: Control, title: String, info: String) -> VBoxContainer:
	var p := PanelContainer.new()
	var v := VBoxContainer.new()
	p.add_child(v)
	v.add_child(_title(title, 14))
	if info != "":
		var l := _text(info)
		l.modulate = EvoTheme.DIM
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(l)
	to.add_child(p)
	return v


func _title(t: String, size_: int) -> Label:
	var l := _text(t)
	l.add_theme_font_size_override("font_size", size_)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	return l


func _text(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _clear(c: Control) -> void:
	for k in c.get_children():
		c.remove_child(k)
		k.queue_free()


# --- Content --------------------------------------------------------------------------------

func _show(c: RefCounted, from: String) -> void:
	chem = c
	picked = 0
	for i in chem.compounds.size():                # at first: the most common one
		if chem.compounds[i].share > chem.compounds[picked].share:
			picked = i
	_status.text = "%s: %d compounds, %d reactions" % [from,
			chem.compounds.size(), chem.reactions.size()]
	_fill_fields()
	_clear(_bonds)
	var top := 0.0
	for a in chem.elements.size():
		for b in chem.elements.size():
			top = maxf(top, chem.bond(a, b))
	for a in range(-1, chem.elements.size()):
		for b in range(-1, chem.elements.size()):
			var l := _text("")
			l.custom_minimum_size = Vector2(44, 24)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			if a >= 0 and b >= 0:
				var v: float = chem.bond(a, b)
				l.text = "%d" % v
				var sb := StyleBoxFlat.new()
				sb.bg_color = Color(0.09, 0.13, 0.18).lerp(Color(0.16, 0.42, 0.75), v / top)
				l.add_theme_stylebox_override("normal", sb)
			elif a >= 0 or b >= 0:
				l.text = str(chem.elements[maxi(a, b)].name)
				l.add_theme_color_override("font_color", COLORS[maxi(a, b)])
			_bonds.add_child(l)
	_clear(_cards)
	var order := range(chem.compounds.size())
	order.sort_custom(func(a, b): return chem.compounds[a].share > chem.compounds[b].share)
	for i in order:
		var card := CompoundCard.new()
		card.screen = self
		card.index = i
		_cards.add_child(card)
	_bench.start(chem)
	_list_checks(_craft, [])
	_try_craft()
	temperature = snappedf(chem.temperature, 5.0)
	_temp.set_value_no_signal(temperature)
	_refresh()


## After the temperature changed, or another compound was picked.
func _refresh() -> void:
	_temp_label.text = "%d K  (%d °C)" % [temperature, temperature - 273.0]
	_list_checks(_checks, chem.checks(temperature))
	for c in _cards.get_children():
		c.queue_redraw()
	var m: Dictionary = chem.compounds[picked]
	var form := "A pure element." if m.pure else "Making it from pure elements gives %d kJ/mol." % -m.form
	_detail.text = "%s: a %s here\n%s\nWeight %.1f. Melts at %d K, boils at %d K.\n%s\n%s" % [m.name,
			Chem.STATE_NAMES[chem.state(m, temperature)],
			"A crystal: its atoms form one endless net." if m.crystal else
			("A molecule, " + ("even charges: it sticks little to others." if m.polar < 0.3 else
			"lopsided charges (%.1f): it sticks to others." % m.polar)),
			m.weight, m.melts, m.boils, form,
			"%.1f %% of the planet's atoms are in it." % (m.share * 100.0) if m.share > 0.0005 else
			"Not there once everything has reacted: only light, heat or life can make it."]
	_detail.text += "\n\n" + _as_material(picked)
	_show_reactions()


func _list_checks(to: Control, list: Array) -> void:
	_clear(to)
	if list.is_empty():
		to.add_child(_text("Trying it out…"))
	for k in list:
		var l := _text(("✓  " if k[1] else "✗  ") + k[0] + (("\n      " + k[2]) if k[2] != "" else ""))
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.add_theme_color_override("font_color", EvoTheme.GOOD if k[1] else EvoTheme.BAD)
		to.add_child(l)


func _as_material(i: int) -> String:
	var c: Dictionary = chem.compounds[i]
	var m := Material_.of(chem, i)
	var f := Material_.fuel(chem, i)
	var out := "As a material%s: %s\n" % ["" if temperature < c.melts else " (when cold enough to be solid)",
			"a metal" if m.metal else ("a stone" if c.crystal else "soft, its molecules only stick together")]
	out += "Density %.1f g/cm³\nHardness %.1f / 10  (quartz 7, iron 4)\nToughness %.1f / 10\n" % [m.density, m.hard, m.tough]
	out += "Lets electricity through %.1f / 10, heat %.1f / 10\n" % [m.electric, m.warmth]
	return out + ("Burns in this planet's air: %.1f kJ/g, catches fire at %d K" % [f.value, f.at] if not f.is_empty()
			else "Doesn't burn in this planet's air")


func pick(i: int) -> void:
	picked = i
	_bench.select(i)
	if _filter.selected == ALL:
		_filter.select(PICKED)
	_refresh()


func _show_reactions() -> void:
	_clear(_reactions)
	var list: Array = chem.reactions
	if _filter.selected == PICKED:
		list = list.filter(func(r): return r.c.has(picked))
	elif _filter.selected == LIGHT:
		list = chem.light_reactions(temperature)
	var up := _filter.selected == LIGHT
	for r in list.slice(0, ROWS):
		var l := _text(chem.equation(r, up))
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_reactions.add_child(l)
		var half: float = 0.693 / maxf(chem.speed(r, temperature), 1e-300)
		var s := _text(("needs %d kJ/mol of light; what it makes lasts %s" if up else
				"gives %d kJ/mol; alone, half done in %s") % [r.gives, _time(half)])
		s.modulate = EvoTheme.DIM
		s.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_reactions.add_child(s)
	if list.is_empty():
		_reactions.add_child(_text("None."))
	elif list.size() > ROWS:
		_reactions.add_child(_text("… and %d more" % (list.size() - ROWS)))


static func _time(s: float) -> String:
	if s < 1.0:
		return "less than a second"
	for u in [[60.0, 1.0, "seconds"], [3600.0, 60.0, "minutes"], [86400.0, 3600.0, "hours"],
			[Chem.YEAR, 86400.0, "days"], [Chem.YEAR * 1e3, Chem.YEAR, "years"],
			[Chem.YEAR * 1e6, Chem.YEAR * 1e3, "thousand years"], [Chem.YEAR * 1e9, Chem.YEAR * 1e6, "million years"]]:
		if s < u[0]:
			return "%d %s" % [ceili(s / u[1]), u[2]]
	return "billions of years"


## One compound: its picture, its name, its share, and where it is solid, liquid and gas.
class CompoundCard extends Control:
	var screen: Control
	var index := 0
	var _at := PackedVector2Array()               # its atoms, around 0

	func _ready() -> void:
		custom_minimum_size = Vector2(132, 142)
		mouse_default_cursor_shape = CURSOR_POINTING_HAND
		var m: Dictionary = screen.chem.compounds[index]
		tooltip_text = "%s: melts at %d K, boils at %d K" % [m.name, m.melts, m.boils]
		if not m.crystal:
			_place(m)

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			screen.pick(index)

	## Bound atoms pull each other to one bond's length, all push each other away.
	func _place(m: Dictionary) -> void:
		var n: int = m.atoms.size()
		for k in n:
			_at.append(Vector2.from_angle(TAU * k / n + 0.3) * (18.0 + 5.0 * k))
		for turn in 300:
			for a in n:
				for b in range(a + 1, n):
					var d := _at[b] - _at[a]
					var push := d.normalized() * 60.0 / maxf(d.length(), 4.0)
					_at[a] -= push
					_at[b] += push
			for l in m.links:
				var d := _at[l[1]] - _at[l[0]]
				var pull := d.normalized() * (d.length() - 26.0) * 0.4
				_at[l[0]] += pull
				_at[l[1]] -= pull
		var lo := _at[0]
		var hi := _at[0]
		for p in _at:
			lo = lo.min(p)
			hi = hi.max(p)
		var fit := minf(1.0, minf(86.0 / maxf(hi.x - lo.x, 1.0), 52.0 / maxf(hi.y - lo.y, 1.0)))
		for k in n:
			_at[k] = (_at[k] - (lo + hi) * 0.5) * fit

	func _draw() -> void:
		var chem: RefCounted = screen.chem
		var m: Dictionary = chem.compounds[index]
		var st: int = chem.state(m, screen.temperature)
		var box := StyleBoxFlat.new()
		box.bg_color = Color(1, 1, 1, 0.09 if screen.picked == index else 0.035)
		box.border_color = EvoTheme.ACCENT if screen.picked == index else Color(1, 1, 1, 0.08)
		box.set_border_width_all(1)
		box.set_corner_radius_all(6)
		draw_style_box(box, Rect2(Vector2.ZERO, size))
		var mid := Vector2(size.x * 0.5, 42)
		var font := get_theme_default_font()
		if m.crystal:                              # its elements in turn, in their proportions
			for y in 3:
				for x in 5:
					var p := mid + Vector2((x - 2) * 20, (y - 1) * 20)
					if x < 4:
						draw_line(p, p + Vector2(20, 0), Color(1, 1, 1, 0.35), 1.5)
					if y < 2:
						draw_line(p, p + Vector2(0, 20), Color(1, 1, 1, 0.35), 1.5)
			for y in 3:
				for x in 5:
					var e: int = m.atoms[_nth(x + y * 5, m.atoms.size())]
					draw_circle(mid + Vector2((x - 2) * 20, (y - 1) * 20), _radius(e) * 0.75, screen.COLORS[e], true, -1.0, true)
		else:
			for l in m.links:
				var a := mid + _at[l[0]]
				var b := mid + _at[l[1]]
				var side := (b - a).normalized().orthogonal()
				for k in l[2]:
					var o: Vector2 = side * (k - (l[2] - 1) * 0.5) * 4.0
					draw_line(a + o, b + o, Color(1, 1, 1, 0.6), 1.5, true)
			for k in _at.size():
				var e: int = m.atoms[k]
				draw_circle(mid + _at[k], _radius(e), screen.COLORS[e], true, -1.0, true)
				draw_string(font, mid + _at[k] + Vector2(-8, 4), chem.elements[e].name,
						HORIZONTAL_ALIGNMENT_CENTER, 16, 11, Color(0.05, 0.05, 0.05))
		var there: bool = m.share > 0.0005
		draw_string(font, Vector2(4, 96), m.name, HORIZONTAL_ALIGNMENT_CENTER, size.x - 8, 15)
		draw_string(font, Vector2(4, 113), "%s · %s" % [chem.STATE_NAMES[st],
				"%.1f %%" % (m.share * 100.0) if there else "not there"],
				HORIZONTAL_ALIGNMENT_CENTER, size.x - 8, 11, Color(1, 1, 1, 0.75 if there else 0.4))
		# Solid, liquid, gas along the temperature; the line: now
		var w := size.x - 16.0
		var x1: float = clampf(m.melts / T_MAX, 0.0, 1.0) * w
		var x2: float = clampf(m.boils / T_MAX, 0.0, 1.0) * w
		draw_rect(Rect2(8, 123, x1, 7), STATE_COLORS[0])
		draw_rect(Rect2(8 + x1, 123, x2 - x1, 7), STATE_COLORS[1])
		draw_rect(Rect2(8 + x2, 123, w - x2, 7), STATE_COLORS[2])
		var now: float = 8 + screen.temperature / T_MAX * w
		draw_line(Vector2(now, 119), Vector2(now, 134), Color.WHITE, 2.0)

	func _nth(k: int, n: int) -> int:             # (spreads the kinds out: AAB -> A B A …)
		return (k * maxi(n / 2, 1) + k / n) % n if n > 2 else (k % n)

	func _radius(e: int) -> float:
		return 7.0 + 1.3 * log(maxf(screen.chem.elements[e].weight, 1.0))

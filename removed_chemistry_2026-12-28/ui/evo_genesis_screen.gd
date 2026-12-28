extends Control
## From elements to a world, one step after the other (EvoGenesis, EvoGenesisGpu; scene
## evo_genesis.tscn, run it with F6): 1 the elements, 2 the loops (reactions that go both ways), 3 the world:
## filled, left to settle, and its cycles watched. 4, life, comes later. Nothing here touches the
## simulation.

const Chem := preload("res://evo/core/evo_chemistry.gd")
const Elements := preload("res://evo/core/evo_elements.gd")
const Genesis := preload("res://evo/core/evo_genesis.gd")
const World := preload("res://evo/gpu/evo_genesis_gpu.gd")
const STEPS := ["1  Elements", "2  Loops", "3  World", "4  Life (later)"]
const FIELDS := ["share", "weight", "bonds", "pull", "strength"]
const STATE_COLORS := [Color("d09a63"), Color("5aa9ff"), Color("dfe8ee")]      # solid, liquid, gas
const STATE_MARKS := ["s", "l", "g"]
const EARTH := "Earth, 4 elements"
const LISTED := 150                            # loops shown at first, and more at each press
const BUSY := 60.0                             # ms per image the world may take: fewer steps if it is slow
const WINDOW := 200                            # steps between two measures
const SPEEDS := [1, 4, 40, 200]                 # steps per image

var gen: RefCounted = null
var world: RefCounted = null
var rng := RandomNumberGenerator.new()

var _task := -1
var _made: RefCounted = null
var _gen_made: RefCounted = null
var _stop := Button.new()
var _shown := LISTED
var _ms := 5.0                                 # per step, about
var _elements: Array[Dictionary] = []          # as shown
var _stale := true                             # the world isn't the one of these loops
var _step := 0
var _temp := 290.0                             # K: the temperature chosen; the sun of the world too
var _celsius := false                          # how temperatures are written
var _heat := SpinBox.new()
var _unit := Button.new()
var _families := GridContainer.new()
var _tabs: Array[Button] = []
var _pages: Array[Control] = []
var _status := Label.new()
var _box: ImageTexture                         # an empty check box one can see on dark
var _source := OptionButton.new()
var _count := SpinBox.new()
var _grid := GridContainer.new()
var _values := CheckBox.new()                  # shows the values of the elements
var _found := Label.new()
var _loops := SpinBox.new()
var _pool_text := Label.new()
var _compounds := GridContainer.new()
var _loop_list := VBoxContainer.new()
var _rules := {}                               # name -> SpinBox
var _play := Button.new()
var _speed := OptionButton.new()
var _look := OptionButton.new()
var _map := TextureRect.new()
var _hover := Label.new()
var _said := Label.new()
var _table := GridContainer.new()
var _cells: Array = []                         # per slot: labels solid, liquid, gas, up, down
var _turns := VBoxContainer.new()
var _turn_labels: Array[Label] = []
var _graph := Control.new()
var _history: Array[PackedInt64Array] = []     # units per slot, every WINDOW steps
var _last := PackedInt32Array()
var _last_at := 0
var _flow := [0.0, 0.0]                        # loops up and down, per step, at the last measure
var _calm := 0                                 # step since which hardly anything changes, -1: not yet


func _ready() -> void:
	theme = EvoTheme.make()
	rng.randomize()
	var im := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	im.fill_rect(Rect2i(1, 1, 14, 14), Color(1, 1, 1, 0.45))
	im.fill_rect(Rect2i(2, 2, 12, 12), Color(0, 0, 0, 0))
	_box = ImageTexture.create_from_image(im)
	var back := ColorRect.new()
	back.color = Color(0.07, 0.085, 0.1)
	back.set_anchors_preset(PRESET_FULL_RECT)
	add_child(back)
	var page := VBoxContainer.new()
	page.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 10)
	page.add_theme_constant_override("separation", 8)
	add_child(page)
	var bar := HBoxContainer.new()
	page.add_child(bar)
	for k in STEPS.size():
		var b := Button.new()
		b.text = STEPS[k]
		b.toggle_mode = true
		b.disabled = k == 3
		if k == 3:
			b.tooltip_text = "A plant will go up a loop to make its body and down it for energy; an animal eats the body, and only goes down"
		b.pressed.connect(show_step.bind(k))
		bar.add_child(b)
		_tabs.append(b)
	_status.modulate = EvoTheme.DIM
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	_status.clip_text = true
	bar.add_child(_status)
	_stop.text = "Stop"
	_stop.visible = false
	_stop.tooltip_text = "Gives up, and keeps what was there before"
	_stop.pressed.connect(func(): Chem.halt = true)
	bar.add_child(_stop)
	for p in [_page_elements(), _page_loops(), _page_world()]:
		p.size_flags_vertical = SIZE_EXPAND_FILL
		page.add_child(p)
		_pages.append(p)
	show_step(0)
	_roll()


func _exit_tree() -> void:
	if _task >= 0:
		Chem.halt = true
		WorkerThreadPool.wait_for_task_completion(_task)
		Chem.halt = false
	if world != null:
		world.free_all()


func show_step(k: int) -> void:
	if k > 0 and gen == null:
		k = 0
	_step = k
	for i in _tabs.size():
		_tabs[i].set_pressed_no_signal(i == k)
	for i in _pages.size():
		_pages[i].visible = i == k
	if k == 2 and _stale:
		fill()


# --- Temperatures ---------------------------------------------------------------------------

func _deg(k: float) -> String:
	return "%d °C" % roundi(k - 273.15) if _celsius else "%d K" % roundi(k)


## What an input says, in kelvins; and the other way.
func _kelvin(s: SpinBox) -> float:
	return s.value + (273.15 if _celsius else 0.0)


func _put(s: SpinBox, k: float) -> void:
	s.set_value_no_signal(roundf(k - (273.15 if _celsius else 0.0)))


## Kelvins or degrees Celsius, everywhere on this screen.
func _switch_unit() -> void:
	var was := {}
	for s in [_heat, _rules.sun, _rules.deep]:
		was[s] = _kelvin(s)
		s.set_block_signals(true)
	_celsius = not _celsius
	for s in was:
		s.min_value = 50.0 - (273.0 if _celsius else 0.0)      # (whole numbers)
		s.max_value = (4000.0 if s == _rules.deep else 1500.0) - (273.0 if _celsius else 0.0)
		s.suffix = "°C" if _celsius else "K"
		s.set_block_signals(false)
		_put(s, was[s])
	_unit.text = "Show in K" if _celsius else "Show in °C"
	if gen != null:
		_show_elements()
		_show_pool()


## The temperature chosen in step 2: the states shown, and the sun of the world.
func _set_temp(k: float) -> void:
	_temp = k
	_put(_heat, k)
	_put(_rules.sun, k)
	if world != null:
		world.sun = k
	if gen != null and _task < 0:
		_show_elements()
		_show_pool()


# --- 1: elements ----------------------------------------------------------------------------

func _page_elements() -> Control:
	var v := _panel(0)
	v.add_child(_title("What the universe is made of", 16))
	v.add_child(_dim("Each element has a role (its family). Its values are rolled within the limits of that role."))
	var row := HBoxContainer.new()
	v.add_child(row)
	row.add_child(_text("Start from"))
	_source.add_item("Rolled elements")
	_source.add_item(EARTH)
	for n in Elements.BUILT_IN.keys() + Array(Elements.names()):
		_source.add_item(n)
	_source.item_selected.connect(func(_k): _roll())
	row.add_child(_source)
	row.add_child(_text("   How many"))
	_count.min_value = Genesis.LEAST
	_count.max_value = Genesis.MOST
	_count.value = 4
	_count.value_changed.connect(func(_v): _roll())
	row.add_child(_count)
	row.add_child(_button("Roll again", _roll))
	_values.text = "Advanced: show and change their values"
	_values.add_theme_icon_override("unchecked", _box)
	_values.toggled.connect(func(_on):
		if gen != null:
			_show_elements())
	row.add_child(_values)
	_grid.add_theme_constant_override("h_separation", 12)
	v.add_child(_grid)
	_found.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_found)
	v.add_child(_next("Next: loops", 1))
	v.add_child(HSeparator.new())
	v.add_child(_title("The families, with examples from Earth", 14))
	_families.columns = 4
	_families.add_theme_constant_override("h_separation", 24)
	v.add_child(_families)
	for h in ["Family", "On Earth", "What it is like", "What it makes on Earth"]:
		_families.add_child(_dim(h, false))
	for f in Genesis.FAMILIES:
		_families.add_child(_title(f[0], 13))
		for k in [7, 1, 8]:
			_families.add_child(_text(f[k]))
	return v.get_parent().get_parent()


func _roll() -> void:
	var n := _source.get_item_text(_source.selected) if _source.selected > 0 else ""
	_count.editable = n == ""
	var count := int(_count.value)
	if n == "":
		_work(func(): return Genesis.roll_world(count, rng))
	else:
		_work(func(): return _preset(n))


func _preset(n: String) -> RefCounted:
	var list := Genesis.small_earth() if n == EARTH else Elements.open(n)
	return Chem.from_elements(list, Genesis.kept(list.size())) if not list.is_empty() else null


## Makes a chemistry on another thread, and chooses its loops; the buttons are off meanwhile.
func _work(what: Callable) -> void:
	if _task >= 0:
		return
	Chem.halt = false
	Chem.progress = 0.0
	_stop.visible = true
	var loops := int(_loops.value)
	_status.text = "  Looking for what these elements can make…"
	_lock(true)
	_task = WorkerThreadPool.add_task(func():
		_made = what.call()
		_gen_made = Genesis.of(_made, loops) if _made != null and not Chem.halt else null)


func _lock(on: bool) -> void:
	_source.disabled = on
	_count.editable = not on and _source.selected == 0
	for f in _grid.get_children():
		if f is SpinBox:
			f.editable = not on
	for k in [1, 2]:
		_tabs[k].disabled = on
	for b in get_tree().get_nodes_in_group("genesis_buttons"):
		b.disabled = on


func _got() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	_stop.visible = false
	if Chem.halt:
		Chem.halt = false
		_status.text = "  Stopped: nothing has changed."
		_lock(false)
		if gen != null:
			_count.set_value_no_signal(gen.chem.elements.size())
			_show_elements()
		return
	if _made == null:
		_status.text = "  This preset can't be read."
		_lock(false)
		return
	_elements = _made.elements
	gen = _gen_made
	_shown = LISTED
	_stale = true
	_temp = _made.temperature
	_put(_heat, _temp)
	_put(_rules.sun, _temp)
	_show_elements()
	_show_pool()
	_put(_rules.deep, clampf(0.7 * Genesis.rock(_made), _made.temperature, 1400.0))     # (hot, but the rock stays rock)
	_lock(false)
	_status.text = "  %d elements, %d possible loops" % [_elements.size(), gen.can.size()]


func _show_elements() -> void:
	_clear(_grid)
	var heads := [["", ""], ["role", "The family its values are in, or the closest one"], ["share %", "Part of all atoms. The others make room"]]
	var fields := ["share"]
	if _values.button_pressed:
		heads += [["weight", "Of an atom. Heavier: denser, boils later"], ["bonds", "How many links an atom makes"],
				["pull", "How strongly it attracts electrons. Far apart: strong bonds. Below 2: a metal"],
				["strength", "Energy of one bond with itself, kJ/mol"]]
		fields = FIELDS
	_grid.columns = heads.size()
	for h in heads:
		var l := _dim(h[0], false)
		l.tooltip_text = h[1]
		l.mouse_filter = MOUSE_FILTER_STOP
		_grid.add_child(l)
	for e in _elements.size():
		var x := _elements[e]
		_grid.add_child(_title(x.name, 18))
		var fam: Array = Genesis.FAMILIES[Genesis.family(x)]
		var f := _text("%s, like %s" % [fam[0], fam[7]])
		f.tooltip_text = "%s. On Earth it makes: %s" % [fam[1], fam[8]]
		f.mouse_filter = MOUSE_FILTER_STOP
		_grid.add_child(f)
		for k in fields:
			var lim: Array = Elements.LIMITS[k]
			var s := SpinBox.new()
			var by := 100.0 if k == "share" else 1.0
			s.step = {"weight": 0.1, "bonds": 1.0, "pull": 0.01, "strength": 1.0, "share": 0.01}[k]
			s.min_value = lim[0] * by
			s.max_value = lim[1] * by
			s.value = x[k] * by
			s.value_changed.connect(_edited.bind(e, k))
			_grid.add_child(s)
	var c: RefCounted = gen.chem
	var by_state: Array = [[], [], []]
	for i in c.compounds.size():
		if c.compounds[i].share > 0.001:
			by_state[c.state(c.compounds[i], _temp)].append(i)
	_found.text = "Left together for very long, at %s, they would become\nGround: %s\nSea: %s\nAir: %s" % [_deg(_temp),
			_list(by_state[0]), _list(by_state[1]), _list(by_state[2])]


func _list(a: Array) -> String:
	return gen.chem._names(a) if not a.is_empty() else "none"


func _edited(v: float, e: int, k: String) -> void:
	if _task >= 0:
		return
	var list: Array[Dictionary] = []
	for x in _elements:
		list.append(x.duplicate())
	if k == "share":
		v = clampf(v / 100.0, 0.0, 0.999)
		var rest: float = maxf(1.0 - list[e].share, 1e-9)
		for x in list:
			x.share *= (1.0 - v) / rest
	list[e][k] = int(v) if k == "bonds" else v
	_work(func(): return Chem.from_elements(list, Genesis.kept(list.size())))


# --- 2: loops -------------------------------------------------------------------------------

func _page_loops() -> Control:
	var all := HBoxContainer.new()
	all.add_theme_constant_override("separation", 8)
	var v := _panel(0)
	all.add_child(v.get_parent().get_parent())
	v.add_child(_title("Loops", 16))
	v.add_child(_dim("A loop is a reaction that goes both ways. Up (→) stores energy, and needs sunlight or life. Down (←) gives it back, by itself where it is hot enough."))
	var row := HBoxContainer.new()
	v.add_child(row)
	row.add_child(_text("How many"))
	_loops.min_value = 1
	_loops.max_value = 1000000                    # (no limit: as many as there are)
	_loops.value = Genesis.LOOPS
	_loops.value_changed.connect(func(_v): _choose())
	row.add_child(_loops)
	row.add_child(_button("Choose for me", _choose))
	row.add_child(_text("   Temperature"))
	_heat.min_value = 50.0
	_heat.max_value = 1500.0
	_heat.step = 1.0
	_heat.suffix = "K"
	_heat.tooltip_text = "The states below are at this temperature. It is also the sun of the world in step 3"
	_heat.value_changed.connect(func(_v): _set_temp(_kelvin(_heat)))
	row.add_child(_heat)
	var best := _button("Best for life", func(): _set_temp(gen.chem.temperature))
	best.tooltip_text = "Back to the temperature where a gas, a sea and rock are most likely"
	row.add_child(best)
	_unit.text = "Show in °C"
	_unit.pressed.connect(_switch_unit)
	_unit.add_to_group("genesis_buttons")
	row.add_child(_unit)
	var key := HBoxContainer.new()
	key.add_theme_constant_override("separation", 16)
	v.add_child(key)
	key.add_child(_dim("At the temperature chosen:", false))
	for k in 3:
		var l := _text("■ %s (%s)" % [Chem.STATE_NAMES[k], STATE_MARKS[k]])
		l.add_theme_color_override("font_color", STATE_COLORS[k])
		key.add_child(l)
	_pool_text.modulate = EvoTheme.DIM
	_pool_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_pool_text)
	_loop_list.add_theme_constant_override("separation", 0)
	v.add_child(_loop_list)
	var r := _panel(0)
	all.add_child(r.get_parent().get_parent())
	r.get_parent().get_parent().size_flags_stretch_ratio = 0.8
	r.add_child(_title("Compounds of this world", 16))
	r.add_child(_dim("What the elements have settled into, and what the loops make of it."))
	_compounds.columns = 6
	_compounds.add_theme_constant_override("h_separation", 16)
	r.add_child(_compounds)
	r.add_child(_next("Next: fill the world", 2))
	return all


func _choose() -> void:
	if gen == null or _task >= 0:
		return
	gen.choose(int(_loops.value))
	_shown = LISTED
	_stale = true
	_show_pool()


func _show_pool() -> void:
	var c: RefCounted = gen.chem
	_pool_text.text = "%d of the %d loops possible with these elements. Tick the ones that exist in this world." % [gen.used.size(), gen.can.size()] if gen.can.size() > 0 \
			else "These elements can make no loop: nothing here stores the energy of light. Try other elements, or more of them."
	_clear(_compounds)
	for h in [["", ""], ["", ""], ["melts", ""], ["boils", ""], ["state at " + _deg(_temp), ""], ["energy stored", "What one unit gives when it goes down a loop, kJ. What it burns with isn't counted"]]:
		var l := _dim(h[0], false)
		l.tooltip_text = h[1]
		l.mouse_filter = MOUSE_FILTER_STOP
		_compounds.add_child(l)
	for slot in gen.picked.size():
		var x: Dictionary = c.compounds[gen.picked[slot]]
		var st: int = c.state(x, _temp)
		var e: float = gen.stored(gen.picked[slot])
		var dot := _text("■")
		dot.add_theme_color_override("font_color", World.colour(slot))
		_compounds.add_child(dot)
		_compounds.add_child(_text(x.name))
		_compounds.add_child(_text(_deg(x.melts)))
		_compounds.add_child(_text(_deg(x.boils)))
		var l := _text(Chem.STATE_NAMES[st])
		l.add_theme_color_override("font_color", STATE_COLORS[st])
		_compounds.add_child(l)
		_compounds.add_child(_text("%d kJ" % e if e > 0.0 else "–"))
	_clear(_loop_list)
	var order := Array(gen.used)                    # the ones of this world first
	for q in gen.can:
		if not gen.used.has(q):
			order.append(q)
	for q in order.slice(0, _shown):
		var r: Dictionary = c.reactions[q]
		var b := CheckBox.new()
		b.add_theme_icon_override("unchecked", _box)
		var t := RichTextLabel.new()                  # (over the box: a check box has one colour only)
		t.bbcode_enabled = true
		t.autowrap_mode = TextServer.AUTOWRAP_OFF
		t.scroll_active = false
		t.mouse_filter = MOUSE_FILTER_IGNORE
		t.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
		t.offset_left = 28
		t.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		t.text = "%s    [color=#ffffff99]%d kJ, down by itself near %s%s[/color]" % [_coloured(r), r.gives, _deg(r.barrier / (Chem.R * 34.4)),
				", feeds a body" if gen.stores(q) else ""]
		b.custom_minimum_size.y = 28
		b.add_child(t)
		b.set_pressed_no_signal(gen.used.has(q))
		b.toggled.connect(func(on):
			gen.toggle_loop(q, on)
			_loops.set_value_no_signal(gen.used.size())
			_stale = true
			_show_pool.call_deferred())
		_loop_list.add_child(b)
	if order.size() > _shown:
		var more := Button.new()
		more.text = "%d more: show the next %d" % [order.size() - _shown, mini(LISTED, order.size() - _shown)]
		more.pressed.connect(func():
			_shown += LISTED
			_show_pool.call_deferred())
		_loop_list.add_child(more)


## A loop, upwards, with the state of each compound at the temperature chosen: colour, and s, l or g.
func _coloured(r: Dictionary) -> String:
	var sides := [PackedStringArray(), PackedStringArray()]
	for i in r.c:
		var x: Dictionary = gen.chem.compounds[i]
		var st: int = gen.chem.state(x, _temp)
		var n := absi(r.c[i])
		sides[0 if r.c[i] > 0 else 1].append("%s[color=#%s]%s (%s)[/color]" % ["%d " % n if n > 1 else "", STATE_COLORS[st].to_html(false), x.name, STATE_MARKS[st]])
	return " + ".join(sides[0]) + "  ⇄  " + " + ".join(sides[1])


# --- 3: the world ---------------------------------------------------------------------------

func _page_world() -> Control:
	var all := HBoxContainer.new()
	all.add_theme_constant_override("separation", 8)
	var v := _panel(250)
	all.add_child(v.get_parent().get_parent())
	v.get_parent().get_parent().size_flags_horizontal = SIZE_FILL
	v.add_child(_title("Rules", 16))
	var more := VBoxContainer.new()                # (rules one seldom needs)
	more.visible = false
	for r in [["level", "Filled, %", 5, 100, 55, "How much of each tile's maximum is there at the start"],
			["sun", "Warmth of the sun", 50, 1500, 290, "How warm the sun alone would keep the ground"],
			["light", "Light for loops, %", 0, 100, 50, "Part of the sun's energy that goes into the loops, besides its warmth. 0: they only go down, where it is hot"],
			["full", "Tile maximum", 50, 1000, 200, "The most units (molecules) a tile can hold"],
			["deep", "Bottom", 50, 4000, 1400, "How hot the bottom of the map is kept"],
			["wind", "Wind, %", 0, 40, 10, "Part of the air that moves one tile to the right at each step"]]:
		var row := HBoxContainer.new()
		var l := _text(r[1])
		l.size_flags_horizontal = SIZE_EXPAND_FILL
		l.tooltip_text = r[5]
		l.mouse_filter = MOUSE_FILTER_STOP
		row.add_child(l)
		var s := SpinBox.new()
		s.min_value = r[2]
		s.max_value = r[3]
		s.value = r[4]
		s.value_changed.connect(func(x):
			if r[0] == "sun":
				_set_temp(_kelvin(s))
			elif world != null and r[0] == "deep":
				world.deep = _kelvin(s)
			elif world != null and r[0] in ["wind", "light"]:
				world.set(r[0], x / 100.0))
		if r[0] in ["sun", "deep"]:
			s.suffix = "K"
		row.add_child(s)
		_rules[r[0]] = s
		(more if r[0] in ["full", "deep", "wind"] else v).add_child(row)
	var adv := CheckBox.new()
	adv.text = "Advanced"
	adv.add_theme_icon_override("unchecked", _box)
	adv.toggled.connect(func(on): more.visible = on)
	v.add_child(adv)
	v.add_child(more)
	v.add_child(_dim("“Filled” and “Tile maximum” need a new fill. The others act at once."))
	v.add_child(_button("Fill again", fill))
	v.add_child(HSeparator.new())
	_play.toggle_mode = true
	_play.text = "Pause"
	_play.button_pressed = true
	_play.toggled.connect(func(on): _play.text = "Pause" if on else "Go on")
	v.add_child(_play)
	for s in SPEEDS:
		_speed.add_item("%d steps per image" % s)
	_speed.select(2)
	v.add_child(_speed)
	v.add_child(_text("Show"))
	v.add_child(_look)
	_said.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_said)

	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = SIZE_EXPAND_FILL
	mid.size_flags_stretch_ratio = 2.2
	all.add_child(mid)
	_map.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_map.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_map.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_map.size_flags_vertical = SIZE_EXPAND_FILL
	_map.size_flags_stretch_ratio = 3.0
	mid.add_child(_map)
	_hover.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hover.custom_minimum_size.y = 40
	mid.add_child(_hover)
	mid.add_child(_dim("How much there is of each compound since the start (each line on the grid: 10 times more)"))
	_graph.size_flags_vertical = SIZE_EXPAND_FILL
	_graph.custom_minimum_size.y = 90
	_graph.clip_contents = true
	_graph.draw.connect(_draw_graph)
	mid.add_child(_graph)

	var r := _panel(0)
	all.add_child(r.get_parent().get_parent())
	r.add_child(_title("Where matter is", 16))
	_table.columns = 7                             # (the last one: room for the scroll bar)
	_table.add_theme_constant_override("h_separation", 8)
	r.add_child(_table)
	r.add_child(_title("Loops, times per step", 16))
	r.add_child(_dim("↑ up: energy stored. ↓ down: energy given back. Both going: a cycle."))
	_turns.add_theme_constant_override("separation", 0)
	r.add_child(_turns)
	return all


## A new world with the loops and the rules as they are.
func fill() -> void:
	if gen == null:
		return
	if world != null:
		world.free_all()
	world = World.new(gen, _rules.level.value / 100.0, {"full": int(_rules.full.value), "sun": _kelvin(_rules.sun),
			"deep": _kelvin(_rules.deep), "wind": _rules.wind.value / 100.0, "light": _rules.light.value / 100.0})
	if world.error != "":
		_said.text = world.error
		world.free_all()
		world = null
		return
	_stale = false
	_ms = 60.0                                     # (one step at a time until it is known)
	_history.clear()
	_last = world.counts()
	_last_at = 0
	_calm = -1
	_look.clear()
	for l in World.LOOKS:
		_look.add_item(l)
	_clear(_table)
	_cells.clear()
	for h in [["", ""], ["solid", ""], ["liquid", ""], ["gas", ""], ["dries", "Units that become gas, per step"], ["rains", "Units that stop being gas, per step"], ["  ", ""]]:
		var l := _dim(h[0], false)
		l.tooltip_text = h[1]
		l.mouse_filter = MOUSE_FILTER_STOP
		_table.add_child(l)
	for s in gen.picked.size():
		var n: String = gen.chem.compounds[gen.picked[s]].name
		_look.add_item("Only " + n)
		var name_ := Button.new()
		name_.text = "■ " + n
		name_.flat = true
		name_.alignment = HORIZONTAL_ALIGNMENT_LEFT
		name_.tooltip_text = "Show only this one on the map (again: all of them)"
		name_.add_theme_color_override("font_color", World.colour(s))
		name_.pressed.connect(func(): _look.select(0 if _look.selected == World.LOOKS.size() + s else World.LOOKS.size() + s))
		_table.add_child(name_)
		var row: Array[Label] = []
		for k in 5:
			var l := _text("")
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			l.size_flags_horizontal = SIZE_EXPAND_FILL
			_table.add_child(l)
			row.append(l)
		_table.add_child(Control.new())
		_cells.append(row)
	_clear(_turns)
	_turn_labels.clear()
	for q in gen.used:
		_turns.add_child(_text(gen.chem.equation(gen.chem.reactions[q], true).replace("→", "⇄")))
		var l := _dim("", false)
		_turns.add_child(l)
		_turn_labels.append(l)
	_history.append(world.units())
	_measure(world.counts(), 1)
	_graph.queue_redraw()


func _process(_d: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_got()
	elif _task >= 0 and Chem.progress > 0.0:
		_status.text = "  Looking for reactions: %d %%" % (Chem.progress * 100.0)
	if _step != 2 or world == null:
		return
	var steps := mini(SPEEDS[_speed.selected], maxi(int(BUSY / _ms), 1)) if _play.button_pressed else 0
	var from := Time.get_ticks_usec()
	world.run(steps, maxi(_look.selected, 0))
	if steps > 0:
		_ms = lerpf(_ms, (Time.get_ticks_usec() - from) / 1000.0 / steps, 0.2)
	var im: Image = world.image()
	if _map.texture is ImageTexture and _map.texture.get_size() == Vector2(im.get_size()):
		_map.texture.update(im)
	else:
		_map.texture = ImageTexture.create_from_image(im)
	if world.steps >= _last_at + WINDOW:
		var now: PackedInt32Array = world.counts()
		var moved := 0
		var all := 0
		for k in 3 * world.S:
			moved += absi(now[k] - _last[k])
			all += now[k]
		_measure(now, world.steps - _last_at)
		if moved > 0.004 * all:
			_calm = -1
		elif _calm < 0:
			_calm = _last_at
		_last = now
		_last_at = world.steps
		_history.append(world.units())
		if _history.size() > 1000:                    # (half as many, twice as far apart)
			var thin: Array[PackedInt64Array] = []
			for k in range(0, _history.size(), 2):
				thin.append(_history[k])
			_history = thin
		_graph.queue_redraw()
	_said.text = "Step %d%s\n%s" % [world.steps, "\nThis world is heavy: %d steps per image." % steps if steps > 0 and steps < mini(SPEEDS[_speed.selected], 20) else "", "Air, sea and ground are calm since about step %d." % _calm if _calm >= 0 else "Still settling."]
	if world.Y > 0 and world.steps > WINDOW:
		_said.text += "\n" + ("The loops are quiet." if _flow[0] + _flow[1] < 0.02 else ("The loops store energy: more goes up than down." if _flow[0] > 1.5 * _flow[1]
				else ("The loops give energy back: more goes down than up." if _flow[1] > 1.5 * _flow[0] else "The loops go round: about as much up as down.")))
	_say_tile()


func _measure(now: PackedInt32Array, steps: int) -> void:
	for s in _cells.size():
		for k in 3:
			_cells[s][k].text = _short(now[k * world.S + s])
		for k in 2:
			_cells[s][3 + k].text = _rate(now, (world.at_up() if k == 0 else world.at_down()) + s, steps)
	var sum := [0.0, 0.0]
	for k in _turn_labels.size():
		sum[0] += float((now[world.at_back() + k] - _last[world.at_back() + k]) & 0xFFFFFFFF) / steps
		sum[1] += float((now[world.at_on() + k] - _last[world.at_on() + k]) & 0xFFFFFFFF) / steps
		_turn_labels[k].text = "      ↑  %s      ↓  %s" % [_rate(now, world.at_back() + k, steps), _rate(now, world.at_on() + k, steps)]
	for k in 2:                                    # (evened out over a few measures: they are rare)
		_flow[k] = lerpf(_flow[k], sum[k], 0.1) if _history.size() > 2 else sum[k]


func _rate(now: PackedInt32Array, k: int, steps: int) -> String:
	var v := float((now[k] - _last[k]) & 0xFFFFFFFF) / steps      # (it may go round)
	return "–" if v == 0.0 else ("%.0f" % v if v >= 10.0 else ("%.1f" % v if v >= 0.1 else "< 0.1"))


static func _short(v: int) -> String:
	return "–" if v == 0 else (str(v) if v < 10000 else ("%d k" % (v / 1000) if v < 1000000 else "%.1f M" % (v / 1e6)))


func _say_tile() -> void:
	var p := _map.get_local_mouse_position()
	var k := minf(_map.size.x / world.w, _map.size.y / world.h)
	var at := ((p - (_map.size - Vector2(world.w, world.h) * k) * 0.5) / k).floor()
	if at.x < 0 or at.y < 0 or at.x >= world.w or at.y >= world.h:
		_hover.text = "Point at a tile to see what it holds."
		return
	var t: Array = world.tile(int(at.x), int(at.y))
	var parts := PackedStringArray()
	var sum := 0
	for s in world.gen.picked.size():
		var c: Dictionary = world.gen.chem.compounds[world.gen.picked[s]]
		for g in 2:
			var v: int = t[0][s + world.S * g]
			sum += v
			if v > 0:
				parts.append("%d %s %s" % [v, c.name, "gas" if g == 1 else ("solid" if t[1] < c.melts else "liquid")])
	_hover.text = "%s, %d of %d units:  %s" % [_deg(t[1]), sum, world.full, ", ".join(parts)]


func _draw_graph() -> void:
	var z := _graph.size
	_graph.draw_rect(Rect2(Vector2.ZERO, z), Color(1, 1, 1, 0.03))
	if _history.size() < 2 or world == null:
		return
	var top := 7.0                                 # 10 million
	for k in range(1, 7):
		_graph.draw_line(Vector2(0, z.y * (1.0 - k / top)), Vector2(z.x, z.y * (1.0 - k / top)), Color(1, 1, 1, 0.07))
	for s in world.gen.picked.size():
		var line := PackedVector2Array()
		for k in _history.size():
			line.append(Vector2(z.x * k / (_history.size() - 1), z.y * (1.0 - log(maxf(_history[k][s], 1.0)) / log(10.0) / top)))
		_graph.draw_polyline(line, World.colour(s), 1.5, true)


# --- Pieces ---------------------------------------------------------------------------------

## A panel that scrolls when the window is too low.
func _panel(w: float) -> VBoxContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size.x = w
	p.size_flags_horizontal = SIZE_EXPAND_FILL
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p.add_child(s)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 6)
	s.add_child(v)
	return v


func _clear(c: Control) -> void:
	for x in c.get_children():
		c.remove_child(x)
		x.queue_free()


func _text(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _dim(t: String, wrap := true) -> Label:
	var l := _text(t)
	l.modulate = EvoTheme.DIM
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _title(t: String, size_: int) -> Label:
	var l := _text(t)
	l.add_theme_font_size_override("font_size", size_)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	return l


func _button(t: String, then: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.pressed.connect(then)
	b.add_to_group("genesis_buttons")
	return b


func _next(t: String, k: int) -> Button:
	var b := _button(t, show_step.bind(k))
	b.size_flags_horizontal = SIZE_SHRINK_BEGIN
	return b

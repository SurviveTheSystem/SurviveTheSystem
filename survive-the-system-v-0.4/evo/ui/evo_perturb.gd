class_name EvoPerturb
extends PanelContainer
## Perturbations of the shown world (EvoWorld.perturbations): generic events that kill.
## Each one happens every N seconds (or at random, N on average), at a random place, within
## its radius (0: the whole world), to the living it picks (all, plants or movers). Each one
## there dies with a chance: its strength, the same for everyone ("everyone alike") or aimed
## at a gene (or at the height it has now): the chance then grows from 0 at one end of the
## range to the strength at the other (sharpness: 1 straight, more: only the far end hit).
## Bodies go back to the soil (gone) or stay as corpses. Gradient: where they land across x
## (0 anywhere alike; up to 1: often near x = 0, never in the middle).

const SKIP_GROUPS := ["behaviour", "aging"]   # (not targets: brain wiring, on/off)

var runner: EvoRunner
var world: EvoWorld:                           # the shown world
	set(w):
		world = w
		_built_for = null

var _list := VBoxContainer.new()
var _summary := Label.new()
var _built_for: EvoWorld = null
var _built_n := -1
var _status := []                              # [perturbation, Label, Label (chances)] per card
var _timer := 0.0
var _targets := []                             # [target, label, lo, hi, log] for the menu


func _ready() -> void:
	_targets.append([-1, "Everyone alike", 0.0, 1.0, false])
	_targets.append([-2, "Height now (m)", 0.1, 40.0, true])
	for k in EvoRegistry.BASE_GENES.size():
		var g: Dictionary = EvoRegistry.BASE_GENES[k]
		if g.group in SKIP_GROUPS:
			continue
		_targets.append([EvoRegistry.index_of(g.id), "Gene: " + String(g.label),
				float(g.min), float(g.max), bool(g.get("log", false))])
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(450, 560)
	add_child(scroll)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 8)
	scroll.add_child(col)
	col.add_child(_title("Perturbations"))
	var help := _dim("Events that kill, now and then, here and there. Each living one in reach "
			+ "dies with a chance: the same for everyone, or aimed at a gene (or the height it "
			+ "has now): the chance then rises along that gene's range.")
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(help)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	col.add_child(row)
	var add := Button.new()
	add.text = "+ Add perturbation"
	add.tooltip_text = "A new perturbation in this world"
	add.pressed.connect(_add)
	row.add_child(add)
	var copy := Button.new()
	copy.text = "Copy to every world"
	copy.tooltip_text = "Every world gets this world's perturbations (theirs are replaced)"
	copy.pressed.connect(_copy_all)
	row.add_child(copy)
	_summary.add_theme_font_size_override("font_size", 12)
	_summary.add_theme_color_override("font_color", EvoTheme.DIM)
	col.add_child(_summary)
	_list.add_theme_constant_override("separation", 10)
	col.add_child(_list)


func _process(delta: float) -> void:
	if world == null or not is_visible_in_tree():
		return
	if _built_for != world or _built_n != world.perturbations.size():
		_build()
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 0.5
	var killed := 0
	for s in _status:
		var pt: Dictionary = s[0]
		killed += int(pt.killed)
		var next := "off"
		if pt.on:
			next = "next in %.0f s" % maxf(float(pt.next) - world.time, 0.0) if float(pt.next) >= 0.0 else "first soon"
		s[1].text = "%d events, %d killed, %s" % [int(pt.events), int(pt.killed), next]
	_summary.text = ("No perturbation in this world." if _status.is_empty()
			else "%d perturbation(s), %d killed so far." % [_status.size(), killed])


func _add() -> void:
	if world == null:
		return
	_sync()
	world.perturbations.append(EvoWorld.new_perturbation())


func _copy_all() -> void:
	if world == null or runner == null:
		return
	_sync()
	for w: EvoWorld in runner.worlds:
		if w == world:
			continue
		var list: Array = []
		for pt: Dictionary in world.perturbations:
			var c := pt.duplicate()
			c.next = -1.0
			c.events = 0
			c.killed = 0
			list.append(c)
		w.perturbations = list


func _sync() -> void:
	if runner != null:
		runner.sync()


# --- cards -------------------------------------------------------------------------------

func _build() -> void:
	_built_for = world
	_built_n = world.perturbations.size()
	_status.clear()
	for c in _list.get_children():
		c.queue_free()
	for k in world.perturbations.size():
		_list.add_child(_card(world.perturbations[k], k))
	_timer = 0.0


func _card(pt: Dictionary, k: int) -> Control:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.04)
	sb.border_color = Color(1, 1, 1, 0.12)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(8)
	panel.add_theme_stylebox_override("panel", sb)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	panel.add_child(col)

	# Head: on, name, now, remove
	var head := HBoxContainer.new()
	col.add_child(head)
	var on := CheckBox.new()
	on.text = "Perturbation %d" % (k + 1)
	on.button_pressed = pt.on
	on.tooltip_text = "On: it happens on its own (Now works either way)"
	on.toggled.connect(func(b: bool): _put(pt, "on", b))
	on.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(on)
	var now := Button.new()
	now.text = "Now"
	now.tooltip_text = "It happens once, now, at a random place"
	now.pressed.connect(func():
		_sync()
		world.perturb(pt)
		_timer = 0.0)
	head.add_child(now)
	var rm := Button.new()
	rm.text = "✕"
	rm.tooltip_text = "Remove this perturbation"
	rm.pressed.connect(func():
		_sync()
		world.perturbations.erase(pt))
	head.add_child(rm)

	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 8)
	col.add_child(grid)
	# When
	grid.add_child(_dim("Every (s)"))
	grid.add_child(_num(pt, "every", 0.5, 100000.0, 0.5, "Time between two (on average, if random)", true))
	var rnd := CheckBox.new()
	rnd.text = "Random"
	rnd.button_pressed = pt.random
	rnd.tooltip_text = "On: random times (that much on average). Off: like clockwork"
	rnd.toggled.connect(func(b: bool):
		_put(pt, "random", b)
		pt.next = -1.0)
	grid.add_child(rnd)
	grid.add_child(Control.new())
	# Where, who, how strong
	grid.add_child(_dim("Radius (m)"))
	grid.add_child(_num(pt, "radius", 0.0, 10000.0, 1.0, "How far from its centre it reaches (0: the whole world)"))
	grid.add_child(_dim("Strength"))
	grid.add_child(_num(pt, "strength", 0.0, 1.0, 0.01, "Chance to die (aimed: the most, at the hit end)"))
	grid.add_child(_dim("Who"))
	var who := OptionButton.new()
	for t in ["All living", "Plants", "Movers"]:
		who.add_item(t)
	who.selected = int(pt.who)
	who.item_selected.connect(func(i: int): _put(pt, "who", i))
	grid.add_child(who)
	grid.add_child(_dim("Bodies"))
	var body := OptionButton.new()
	body.add_item("Back to soil")
	body.add_item("Corpses")
	body.selected = 0 if pt.remove else 1
	body.tooltip_text = "Back to soil: gone, their elements in the soil. Corpses: left to rot (food for scavengers)"
	body.item_selected.connect(func(i: int): _put(pt, "remove", i == 0))
	grid.add_child(body)
	grid.add_child(_dim("Gradient"))
	grid.add_child(_num(pt, "gradient", 0.0, 1.0, 0.05, "Where it lands across the world (x). 0: anywhere alike. Above 0: more often near x = 0 (and the far edge: the world wraps), less in the middle; 1: the middle is never hit, the x = 0 band twice as often. Same number of events"))
	grid.add_child(Control.new())
	grid.add_child(Control.new())

	# Aim
	var aim := HBoxContainer.new()
	col.add_child(aim)
	aim.add_child(_dim("Aimed at"))
	var target := OptionButton.new()
	target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	target.fit_to_longest_item = false
	var sel := 0
	for j in _targets.size():
		target.add_item(_targets[j][1])
		if int(_targets[j][0]) == int(pt.target):
			sel = j
	target.selected = sel
	aim.add_child(target)
	var aimed := GridContainer.new()
	aimed.columns = 4
	aimed.add_theme_constant_override("h_separation", 8)
	col.add_child(aimed)
	var chances := _dim("")
	chances.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(chances)
	var status := _dim("")
	status.add_theme_color_override("font_color", EvoTheme.ACCENT)
	col.add_child(status)
	_status.append([pt, status, chances])
	_fill_aim(pt, aimed, chances)
	target.item_selected.connect(func(j: int):
		var t: Array = _targets[j]
		_sync()
		pt.target = int(t[0])
		pt.lo = float(t[2])
		pt.hi = float(t[3])
		pt.log = bool(t[4])
		_fill_aim(pt, aimed, chances))
	return panel


## The aimed part: range, which end, sharpness (nothing for "everyone alike").
func _fill_aim(pt: Dictionary, grid: GridContainer, chances: Label) -> void:
	for c in grid.get_children():
		c.queue_free()
	if int(pt.target) == -1:
		chances.text = "Each one in reach: %.0f%% chance." % (100.0 * pt.strength)
		return
	var step := 0.01
	grid.add_child(_dim("From"))
	grid.add_child(_num(pt, "lo", 0.0, 100000.0, step, "Range start: below it counts as this", false, chances))
	grid.add_child(_dim("to"))
	grid.add_child(_num(pt, "hi", 0.0, 100000.0, step, "Range end: above it counts as this", false, chances))
	grid.add_child(_dim("Hits"))
	var end := OptionButton.new()
	end.add_item("High values")
	end.add_item("Low values")
	end.selected = 0 if pt.high else 1
	end.item_selected.connect(func(i: int):
		_put(pt, "high", i == 0)
		_chances(pt, chances))
	grid.add_child(end)
	grid.add_child(_dim("Sharpness"))
	grid.add_child(_num(pt, "sharp", 0.0, 20.0, 0.1, "0: everyone alike. 1: the chance rises straight along the range. More: only the far end is hit", false, chances))
	var lg := CheckBox.new()
	lg.text = "Log scale"
	lg.button_pressed = pt.log
	lg.tooltip_text = "The range in ratios (0.1 to 1 counts as 1 to 10): for sizes"
	lg.toggled.connect(func(b: bool):
		_put(pt, "log", b)
		_chances(pt, chances))
	grid.add_child(lg)
	_chances(pt, chances)


## The chance at a few points of the range (as the world computes it).
func _chances(pt: Dictionary, label: Label) -> void:
	if int(pt.target) == -1:
		label.text = "Each one in reach: %.0f%% chance." % (100.0 * pt.strength)
		return
	var lo := float(pt.lo)
	var hi := float(pt.hi)
	var parts := []
	for f in [0.0, 0.25, 0.5, 0.75, 1.0]:
		var v: float
		if pt.log and lo > 0.0:
			v = lo * pow(hi / lo, f)
		else:
			v = lerpf(lo, hi, f)
		var x: float = f if pt.high else 1.0 - f
		parts.append("%s: %.0f%%" % [_fmt(v), 100.0 * pt.strength * pow(x, pt.sharp)])
	label.text = "Chance to die at " + ", ".join(parts)


# --- helpers -------------------------------------------------------------------------------

func _put(pt: Dictionary, key: String, v: Variant) -> void:
	_sync()
	pt[key] = v


func _num(pt: Dictionary, key: String, lo: float, hi: float, step: float, tip: String,
		resched := false, chances: Label = null) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = float(pt.get(key, 0.0))
	s.tooltip_text = tip
	s.custom_minimum_size.x = 92
	s.value_changed.connect(func(v: float):
		_put(pt, key, v)
		if resched:
			pt.next = -1.0
		if chances != null:
			_chances(pt, chances))
	return s


func _fmt(v: float) -> String:
	if absf(v) >= 100.0:
		return "%.0f" % v
	if absf(v) >= 10.0:
		return "%.1f" % v
	return "%.2f" % v


func _title(t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	return l


func _dim(t: String, font := 12) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", font)
	l.add_theme_color_override("font_color", EvoTheme.DIM)
	return l

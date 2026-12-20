class_name EvoEnergyMap
extends Window
## Energy map: an adult plant's net energy per second over two of its settings at once (the
## axes: any gene, light or rule below; crown width x crown height to start), with sliders for
## all the others. Each cell is EvoCosts.energy_at, the formula the Designer and the engines
## use, so the map follows any rule change by itself. A test: the sliders never change a
## world's rules.
##
## Light: a canopy of top `canopy top` m; a plant whose top (stem + crown) is 4 m or more
## below it gets `light below`, one at its top or above gets `sky light`, linear between.

const N := 48                                  # cells per axis
const MAP := Vector2(620, 440)
const PAD_L := 46.0
const PAD_B := 36.0
const POS := Color(0.2, 0.55, 0.93)
const NEG := Color(0.93, 0.3, 0.3)
const MID := Color(0.2, 0.2, 0.22)

## [key, label, lo, hi, log, group, tip]; group: gene / light / rule. Any of them can be an axis.
const PARAMS := [
	["width", "Crown width W (m)", 0.2, 40.0, true, "gene", "Gene width: the adult crown's width"],
	["max_size", "Crown height H (m)", 0.2, 40.0, true, "gene", "Gene max_size: the adult crown's height"],
	["stem_height", "Stem height (m)", 0.0, 40.0, false, "gene", "Gene stem_height: the crown sits on it (0: no stem)"],
	["light_opt", "Best light", 0.05, 3.0, true, "gene", "Its leaves' capacity (gene light_opt)"],
	["photo", "Photosynthesis", 0.0, 1.0, false, "gene", "Gene photo"],
	["growth", "Growth", 0.01, 1.0, true, "gene", "Gene growth (growth_upkeep is paid on it)"],
	["aging", "Aging", 0.001, 1.0, true, "gene", "Gene aging: higher = shorter life (life_upkeep is paid on its lifespan)"],
	["sky", "Sky light", 0.0, 1.5, false, "light", "Light at the top of the canopy and above"],
	["canopy", "Canopy top (m)", 0.0, 50.0, false, "light", "Height of the canopy around it (0: none, it is in the open)"],
	["below", "Light below", 0.0, 1.0, false, "light", "Light 4 m or more under the canopy top"],
	["photo_rate", "photo_rate", 0.0, 3.0, false, "rule", ""],
	["photo_cost", "photo_cost", 0.0, 1.0, false, "rule", ""],
	["light_damage", "light_damage", 0.0, 0.3, false, "rule", ""],
	["crown_density", "crown_density", 0.01, 2.0, true, "rule", ""],
	["leaf_mass_exp", "leaf_mass_exp", 0.0, 1.0, false, "rule", ""],
	["growth_upkeep", "growth_upkeep", 0.0, 1.0, false, "rule", ""],
	["life_upkeep", "life_upkeep", 0.0, 1.0, false, "rule", ""],
	["life_half", "life_half", 100.0, 20000.0, true, "rule", ""],
	["aging_speed", "aging_speed", 0.005, 0.2, true, "rule", ""],
	["stem_thickness", "stem_thickness", 0.0, 0.1, false, "rule", ""],
	["stem_per_width", "stem_per_width", 0.0, 0.2, false, "rule", ""],
	["upkeep_base", "upkeep_base", 0.0, 1.0, false, "rule", ""],
	["branch_support", "branch_support", 0.0, 1.0, false, "rule", ""],
	["branch_height_exp", "branch_height_exp", 0.0, 1.0, false, "rule", ""],
	["crown_height_cost", "crown_height_cost", 0.0, 1.0, false, "rule", ""],
	["stem_cost", "stem_cost", 0.0, 10.0, false, "rule", ""],
	["stem_cost_exp", "stem_cost_exp", 0.2, 1.5, false, "rule", ""],
]
const GENE_START := {"width": 5.0, "max_size": 4.0, "stem_height": 12.0, "light_opt": 0.8, "photo": 1.0,
		"growth": 0.1, "aging": 0.02}
const LIGHT_START := {"sky": 1.0, "canopy": 0.0, "below": 0.2}
const GENE_KEYS := ["width", "max_size", "stem_height", "light_opt", "photo", "growth", "aging"]

var world: EvoWorld                            # its rules: the starting point ("World rules")
var v := {}                                    # every slider's value
var x_key := "width"                           # the axes: keys of PARAMS
var y_key := "max_size"
var _sliders := {}                             # key -> [HSlider, value Label, spec, row]
var _mode := OptionButton.new()
var _xpick := OptionButton.new()
var _ypick := OptionButton.new()
var _map := _MapView.new()
var _info := Label.new()
var _dirty := true
signal preset_saved(preset_name: String)          # (Settings refreshes its list: the same presets)
var _preset_pick := OptionButton.new()
var _preset_name := LineEdit.new()


func _init() -> void:
	title = "Energy map (test: changes nothing in the world)"
	size = Vector2i(1140, 660)
	wrap_controls = true
	close_requested.connect(hide)


func _ready() -> void:
	var root := HBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 8)
	root.add_theme_constant_override("separation", 12)
	add_child(root)
	var left := VBoxContainer.new()
	root.add_child(left)
	var bar := HBoxContainer.new()
	left.add_child(bar)
	for t in ["Net per kg of plant (growth power)", "Net total (energy / s)", "Net per m³ of leaf"]:
		_mode.add_item(t)
	_mode.item_selected.connect(func(_i: int): _dirty = true)
	bar.add_child(_mode)
	for b in [["Back", hide], ["World rules", _reset_rules.bind(true)], ["Default rules", _reset_rules.bind(false)],
			["Reset genes and light", _reset_genes]]:
		var btn := Button.new()
		btn.text = b[0]
		btn.pressed.connect(b[1])
		bar.add_child(btn)
	var pre := HBoxContainer.new()
	left.add_child(pre)
	var pl := Label.new()
	pl.text = "Preset"
	pre.add_child(pl)
	_preset_pick.custom_minimum_size.x = 180
	_preset_pick.tooltip_text = ("The Settings presets. Pick one to load its rules into this map (and the genes, " +
			"light, axes and map mode, if it was saved from here)")
	_preset_pick.item_selected.connect(func(i: int):
		if i > 0:
			_load_preset(_preset_pick.get_item_text(i)))
	pre.add_child(_preset_pick)
	_preset_name.placeholder_text = "name"
	_preset_name.custom_minimum_size.x = 140
	pre.add_child(_preset_name)
	for b in [["Save", _save_preset, "Save as a Settings preset: the world's set-up with this map's rules, " +
			"plus its genes, light, axes and map mode. Same name: its rules and map part are replaced, the rest kept " +
			"(sowing, timing). Load it in Settings to run a world with these rules. Delete presets in Settings"]]:
		var btn := Button.new()
		btn.text = b[0]
		btn.tooltip_text = b[2]
		btn.pressed.connect(b[1])
		pre.add_child(btn)
	_refresh_presets()
	var axes := HBoxContainer.new()
	left.add_child(axes)
	for pk in [[_xpick, "x axis", x_key], [_ypick, "y axis", y_key]]:
		var l := Label.new()
		l.text = pk[1]
		axes.add_child(l)
		var pick: OptionButton = pk[0]
		for k in PARAMS.size():
			pick.add_item(PARAMS[k][1])
			if PARAMS[k][0] == pk[2]:
				pick.select(k)
		pick.item_selected.connect(_on_axis)
		axes.add_child(pick)
	var swap := Button.new()
	swap.text = "Swap"
	swap.pressed.connect(func():
		var t := _xpick.selected
		_xpick.select(_ypick.selected)
		_ypick.select(t)
		_on_axis(0))
	axes.add_child(swap)
	_map.owner_map = self
	_map.custom_minimum_size = MAP
	left.add_child(_map)
	var lg := Label.new()
	lg.text = "Blue: gains, red: loses (each scaled to its own maximum). Ring: best. Hover a cell for its budget. The axes' sliders are greyed out."
	lg.modulate = EvoTheme.DIM
	lg.add_theme_font_size_override("font_size", 11)
	left.add_child(lg)
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(MAP.x, 64)
	_info.add_theme_font_size_override("font_size", 12)
	left.add_child(_info)
	var sc := ScrollContainer.new()
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(sc)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(col)
	var last := ""
	for p in PARAMS:
		if p[5] != last:
			last = p[5]
			var h := Label.new()
			h.text = {"gene": "Genes", "light": "Light", "rule": "Rules (this map only)"}[last]
			h.add_theme_color_override("font_color", EvoTheme.ACCENT)
			col.add_child(h)
		col.add_child(_slider_row(p))
	_reset_genes()
	_reset_rules(true)
	_on_axis(0)


## Opens it on a world's rules.
func show_for(w: EvoWorld) -> void:
	world = w
	if is_node_ready():
		_reset_rules(true)
		_refresh_presets()
	popup_centered()


## Picks the axes (x and y may not be the same setting: then y moves on to the next).
func _on_axis(_i: int) -> void:
	if _ypick.selected == _xpick.selected:
		_ypick.select((_ypick.selected + 1) % PARAMS.size())
	x_key = PARAMS[_xpick.selected][0]
	y_key = PARAMS[_ypick.selected][0]
	for k in _sliders:
		var s: Array = _sliders[k]
		var on: bool = k != x_key and k != y_key
		s[0].editable = on
		s[3].modulate = Color.WHITE if on else Color(1, 1, 1, 0.35)
	_dirty = true


func spec_of(key: String) -> Array:
	for p in PARAMS:
		if p[0] == key:
			return p
	return []


func _slider_row(p: Array) -> Control:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = p[1]
	l.custom_minimum_size.x = 140
	l.tooltip_text = p[6] if p[6] != "" else EvoSettings.RULE_INFO.get(p[0], "")
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(l)
	var s := HSlider.new()
	s.min_value = 0.0
	s.max_value = 1.0
	s.step = 0.001
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size.x = 150
	row.add_child(s)
	var o := LineEdit.new()                        # (type a value: Enter, or click away; may go past the slider's ends)
	o.custom_minimum_size.x = 70
	o.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	o.tooltip_text = "Type a value and press Enter"
	var typed := func(t: String):
		if t.strip_edges() == fmt(v.get(p[0], 0.0)):
			return                                # (unchanged: keep its exact value)
		if t.strip_edges().is_valid_float():
			_put(p[0], float(t.strip_edges()))
		else:
			o.text = fmt(v.get(p[0], 0.0))
	o.text_submitted.connect(typed)
	o.focus_exited.connect(func(): typed.call(o.text))
	row.add_child(o)
	_sliders[p[0]] = [s, o, p, row]
	s.value_changed.connect(func(t: float):
		v[p[0]] = from_t(p, t)
		o.text = fmt(v[p[0]])
		_dirty = true)
	return row


static func from_t(p: Array, t: float) -> float:
	if p[4]:
		return float(p[2]) * pow(float(p[3]) / float(p[2]), t)
	return lerpf(p[2], p[3], t)


static func to_t(p: Array, x: float) -> float:
	if p[4]:
		return clampf(log(maxf(x, p[2]) / p[2]) / log(float(p[3]) / float(p[2])), 0.0, 1.0)
	return clampf(inverse_lerp(p[2], p[3], x), 0.0, 1.0)


func _put(key: String, x: float) -> void:
	v[key] = x
	if _sliders.has(key):
		var s: Array = _sliders[key]
		s[0].set_value_no_signal(to_t(s[2], x))
		s[1].text = fmt(x)
	_dirty = true


# --- presets -------------------------------------------------------------------------------

func _refresh_presets(select := "") -> void:
	_preset_pick.clear()
	_preset_pick.add_item("(load a preset)")
	for n in EvoPresets.names():
		_preset_pick.add_item(n)
		if n == select:
			_preset_pick.select(_preset_pick.item_count - 1)


## Saves a Settings preset (EvoPresets): the world's set-up with this map's rules, and the
## map's own part (genes, light, axes, mode). An existing one keeps its sowing and timing.
func _save_preset() -> void:
	var n := _preset_name.text.strip_edges()
	if n == "":
		n = "map %s" % Time.get_datetime_string_from_system().replace(":", "-")
		_preset_name.text = n
	var d := EvoPresets.load_preset(n)
	if d.is_empty():
		var w := world if world != null else EvoWorld.new(1, Vector2(100, 100))
		d = EvoPresets.capture(w, null, 1.0 / 30.0)
	var wc: Dictionary = d.get("world", {})
	var r: Dictionary = wc.get("rules", {})
	for p in PARAMS:
		if p[5] == "rule":
			r[p[0]] = v[p[0]]
	r["light"] = v["sky"]
	wc["rules"] = r
	d["world"] = wc
	d["energy_map"] = {"values": v.duplicate(), "x": x_key, "y": y_key, "mode": _mode.selected}
	d["saved"] = Time.get_datetime_string_from_system()
	EvoPresets.save(n, d)
	_refresh_presets(n)
	preset_saved.emit(n)


## Loads a Settings preset: its rules (and light), and the map's part if saved from here.
func _load_preset(n: String) -> void:
	var d := EvoPresets.load_preset(n)
	if d.is_empty():
		return
	_preset_name.text = n
	var r: Dictionary = d.get("world", {}).get("rules", {})
	var defaults := EvoWorld.new(1, Vector2(8, 8)).rules
	for p in PARAMS:
		if p[5] == "rule":
			_put(p[0], float(r.get(p[0], defaults.get(p[0], 0.0))))
	if r.has("light"):
		_put("sky", float(r.light))
	var m: Dictionary = d.get("energy_map", {})
	if m.is_empty():
		return
	var vals: Dictionary = m.get("values", {})
	for k in vals:
		if _sliders.has(k) and spec_of(k)[5] != "rule":
			_put(k, float(vals[k]))
	for pk in [[_xpick, m.get("x", x_key)], [_ypick, m.get("y", y_key)]]:
		for k in PARAMS.size():
			if PARAMS[k][0] == pk[1]:
				pk[0].select(k)
	_mode.select(clampi(int(m.get("mode", 0)), 0, _mode.item_count - 1))
	_on_axis(0)


func _reset_genes() -> void:
	for k in GENE_START:
		_put(k, GENE_START[k])
	for k in LIGHT_START:
		_put(k, LIGHT_START[k])
	if world != null:
		_put("sky", float(world.rules.light))


func _reset_rules(from_world: bool) -> void:
	var r: Dictionary = world.rules if from_world and world != null else EvoWorld.new(1, Vector2(8, 8)).rules
	for p in PARAMS:
		if p[5] == "rule":
			_put(p[0], float(r.get(p[0], 0.0)))
	if world != null:
		_put("sky", float(r.light))


func _process(_d: float) -> void:
	if _dirty and visible:
		_dirty = false
		_map.compute()


# --- the model ---------------------------------------------------------------------------

## The world's rules (or the defaults) with the sliders' (and the axes') values over them.
func rules_of(vals: Dictionary) -> Dictionary:
	var r: Dictionary = world.rules.duplicate() if world != null else EvoWorld.new(1, Vector2(8, 8)).rules
	for p in PARAMS:
		if p[5] == "rule":
			r[p[0]] = vals[p[0]]
	r["light"] = vals["sky"]
	return r


## One plant's budget (EvoCosts.energy_at at adult mass, in its light): the sliders, with
## `over` (the axes' values) over them.
func budget(over: Dictionary, base_rules := {}) -> Dictionary:
	var vals := v.duplicate()
	vals.merge(over, true)
	var touches_rules := false
	for k in over:
		if spec_of(k)[5] == "rule" or k == "sky":
			touches_rules = true
	var r: Dictionary = rules_of(vals) if base_rules.is_empty() or touches_rules else base_rules
	var gd := {"mobility": 0.0, "flight": 0.0, "bite": 0.0, "defence": 0.0}
	for k in GENE_KEYS:
		gd[k] = vals[k]
	var g := EvoGenome.make(gd)
	var m := EvoCosts.adult_mass(g, r)
	var top: float = vals.stem_height + vals.max_size
	var light: float = vals.sky
	if vals.canopy > 0.0:
		light = lerpf(vals.below, vals.sky, clampf((top - (vals.canopy - 4.0)) / 4.0, 0.0, 1.0))
	var d := EvoCosts.energy_at(g, m, r, {"light": light})
	var bd := EvoCosts.body_at(g, m, r)
	d["mass"] = m
	d["light"] = light
	d["top"] = top
	d["stem_w"] = bd.x
	d["leaf_m3"] = EvoLight.leaf_volume(bd, float(r.get("crown_density", 0.5))).x
	return d


func value_of(d: Dictionary) -> float:
	match _mode.selected:
		0:
			return d.net / maxf(d.mass, 1e-9)
		2:
			return d.net / maxf(d.leaf_m3, 1e-9)
	return d.net


func axis_value(key: String, t: float) -> float:
	return from_t(spec_of(key), t)


func cell_over(i: int, j: int) -> Dictionary:
	return {x_key: axis_value(x_key, (i + 0.5) / N), y_key: axis_value(y_key, (j + 0.5) / N)}


func show_info(i: int, j: int, prefix: String) -> void:
	var over := cell_over(i, j)
	var d := budget(over)
	var vals := v.duplicate()
	vals.merge(over, true)
	_info.text = ("%s%s %s, %s %s  ·  crown %s x %s m, top %s m, light %s, mass %s kg%s\n" % [prefix,
			spec_of(x_key)[1], fmt(over[x_key]), spec_of(y_key)[1], fmt(over[y_key]),
			fmt(vals.width), fmt(vals.max_size), fmt(d.top), fmt(d.light), fmt(d.mass),
			(", stem %s m wide" % fmt(d.stem_w)) if vals.stem_height > 0.0 else ""]) \
			+ "Net %s /s  (per kg %s, per m³ of leaf %s)\n" % [fmt(d.net), fmt(d.net / maxf(d.mass, 1e-9)), fmt(d.net / maxf(d.leaf_m3, 1e-9))] \
			+ "In %s  |  out: leaves %s, light damage %s, life upkeep %s, growth upkeep %s, body %s, shape (branches, crown height, stem) %s" % [
			fmt(d.light_in), fmt(d.leaves), fmt(d.damage), fmt(d.life_upkeep), fmt(d.growth_upkeep), fmt(d.body), fmt(d.side)]


static func fmt(x: float) -> String:
	if absf(x) >= 100.0:
		return "%.0f" % x
	if absf(x) >= 1.0:
		return "%.2f" % x
	return "%.3f" % x


## Tick values along an axis: round numbers inside its range.
static func ticks(p: Array) -> Array:
	var lo: float = p[2]
	var hi: float = p[3]
	var out := []
	if p[4]:
		var e := floori(log(lo) / log(10.0))
		while pow(10.0, e) <= hi * 1.0001:
			for m in [1.0, 2.0, 5.0]:
				var x: float = m * pow(10.0, e)
				if x >= lo * 0.9999 and x <= hi * 1.0001:
					out.append(x)
			e += 1
		if out.is_empty() or out[-1] < hi * 0.75:   # (the end of the axis, when no 1-2-5 tick is near it: 40)
			out.append(hi)
	else:
		for k in 6:
			out.append(lerpf(lo, hi, k / 5.0))
	return out


# --- the map -----------------------------------------------------------------------------

class _MapView extends Control:
	var owner_map: EvoEnergyMap
	var vals := PackedFloat32Array()
	var best := Vector2i(-1, -1)
	var best_v := 0.0
	var pos_max := 0.0
	var neg_min := 0.0

	func compute() -> void:
		var r := owner_map.rules_of(owner_map.v)
		vals.resize(N * N)
		pos_max = 0.0
		neg_min = 0.0
		best_v = -INF
		for j in N:
			for i in N:
				var x := owner_map.value_of(owner_map.budget(owner_map.cell_over(i, j), r))
				vals[j * N + i] = x
				pos_max = maxf(pos_max, x)
				neg_min = minf(neg_min, x)
				if x > best_v:
					best_v = x
					best = Vector2i(i, j)
		owner_map.show_info(best.x, best.y, "Best (ring): " if best_v > 0.0 else "Nothing gains. Best: ")
		queue_redraw()

	func _area() -> Rect2:
		return Rect2(PAD_L, 4.0, size.x - PAD_L - 6.0, size.y - PAD_B - 4.0)

	func _draw() -> void:
		if vals.size() != N * N:
			return
		var a := _area()
		var cw := a.size.x / N
		var ch := a.size.y / N
		for j in N:
			for i in N:
				var x := vals[j * N + i]
				var t := x / pos_max if x >= 0.0 and pos_max > 0.0 else (x / -neg_min if neg_min < 0.0 else 0.0)
				var c := MID.lerp(POS if t >= 0.0 else NEG, sqrt(minf(absf(t), 1.0)))
				draw_rect(Rect2(a.position.x + i * cw, a.end.y - (j + 1) * ch, cw + 0.6, ch + 0.6), c)
		if best_v > 0.0:
			draw_arc(Vector2(a.position.x + (best.x + 0.5) * cw, a.end.y - (best.y + 0.5) * ch), 7.0, 0.0, TAU, 24, Color.WHITE, 2.0)
		var f := get_theme_default_font()
		var px_spec := owner_map.spec_of(owner_map.x_key)
		var py_spec := owner_map.spec_of(owner_map.y_key)
		for x in EvoEnergyMap.ticks(px_spec):
			var px: float = a.position.x + EvoEnergyMap.to_t(px_spec, x) * a.size.x
			draw_line(Vector2(px, a.end.y), Vector2(px, a.end.y + 3), EvoTheme.DIM)
			draw_string(f, Vector2(px - 10, a.end.y + 15), EvoEnergyMap.fmt(x), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, EvoTheme.DIM)
		draw_string(f, Vector2(a.position.x + a.size.x * 0.5 - 70, a.end.y + 31), px_spec[1] + (" (log)" if px_spec[4] else ""),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 11, EvoTheme.DIM)
		for y in EvoEnergyMap.ticks(py_spec):
			var py: float = a.end.y - EvoEnergyMap.to_t(py_spec, y) * a.size.y
			draw_string(f, Vector2(4, py + 4), EvoEnergyMap.fmt(y), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, EvoTheme.DIM)
		draw_set_transform(Vector2(14, a.position.y + a.size.y * 0.5 + 60), -PI * 0.5)
		draw_string(f, Vector2.ZERO, py_spec[1] + (" (log)" if py_spec[4] else ""), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, EvoTheme.DIM)
		draw_set_transform(Vector2.ZERO)

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseMotion:
			var a := _area()
			var p: Vector2 = e.position - a.position
			var i := int(floor(p.x / (a.size.x / N)))
			var j := N - 1 - int(floor(p.y / (a.size.y / N)))
			if i >= 0 and i < N and j >= 0 and j < N:
				owner_map.show_info(i, j, "")

extends Control
## The material mixer (EvoMatter; scene evo_matter.tscn, run it with F6): four elements in any
## proportions, what the mix is good for, and a map of all mixes. Nothing here touches the simulation.

const Matter := preload("res://evo/core/evo_matter.gd")
const COLORS := [Color("9aa3ad"), Color("4c9bf5"), Color("2bb585"), Color("dba21f")]   # carbon, water, nitrogen, mineral
const HELP := ["Resists being cut or bitten", "Bends instead of breaking", "Catches light and moves. Costs upkeep and rots as much", "Heat it gives when burned, once dry"]

var mix := PackedFloat64Array([0.5, 0.35, 0.1, 0.05])
var melted := false
var shown := 2                                 # the property the map shows

var _sliders: Array[HSlider] = []
var _parts: Array[Label] = []
var _melt := CheckButton.new()
var _melt_why := Label.new()
var _name := Label.new()
var _bars: Array[ProgressBar] = []
var _values: Array[Label] = []
var _pick := OptionButton.new()
var _map := Map.new()
var _table := GridContainer.new()


func _ready() -> void:
	theme = EvoTheme.make()
	var back := ColorRect.new()
	back.color = Color(0.07, 0.085, 0.1)
	back.set_anchors_preset(PRESET_FULL_RECT)
	add_child(back)
	var page := HBoxContainer.new()
	page.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 10)
	page.add_theme_constant_override("separation", 8)
	add_child(page)
	page.add_child(_left())
	page.add_child(_middle())
	page.add_child(_right())
	_refresh()


func _left() -> Control:
	var v := _panel(320)
	v.add_child(_title("Material mixer", 18))
	v.add_child(_dim("One mix for a whole organism. Raise one element: the others make room."))
	for e in 4:
		var row := HBoxContainer.new()
		v.add_child(row)
		var l := _text("■ " + Matter.ELEMENTS[e])
		l.add_theme_color_override("font_color", COLORS[e])
		l.custom_minimum_size.x = 92
		l.tooltip_text = "From: " + Matter.FROM[e]
		l.mouse_filter = MOUSE_FILTER_STOP
		row.add_child(l)
		var s := HSlider.new()
		s.max_value = 100.0
		s.step = 1.0
		s.size_flags_horizontal = SIZE_EXPAND_FILL
		s.size_flags_vertical = SIZE_SHRINK_CENTER
		s.value_changed.connect(func(x): take(Matter.with_part(mix, e, x / 100.0), melted))
		row.add_child(s)
		_sliders.append(s)
		var p := _text("")
		p.custom_minimum_size.x = 44
		p.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(p)
		_parts.append(p)
	_melt.text = "Melted"
	_melt.toggled.connect(func(on): take(mix, on))
	v.add_child(_melt)
	_melt_why.modulate = EvoTheme.DIM
	_melt_why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_melt_why)
	v.add_child(HSeparator.new())
	_name.add_theme_font_size_override("font_size", 16)
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_name)
	for k in Matter.PROPERTIES.size():
		var row := HBoxContainer.new()
		row.tooltip_text = HELP[k]
		v.add_child(row)
		var l := _text(Matter.PROPERTIES[k])
		l.custom_minimum_size.x = 92
		row.add_child(l)
		var b := ProgressBar.new()
		b.max_value = 10.0
		b.step = 0.01
		b.show_percentage = false
		b.custom_minimum_size.y = 12
		b.size_flags_horizontal = SIZE_EXPAND_FILL
		b.size_flags_vertical = SIZE_SHRINK_CENTER
		b.mouse_filter = MOUSE_FILTER_PASS
		row.add_child(b)
		_bars.append(b)
		var n := _text("")
		n.custom_minimum_size.x = 44
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(n)
		_values.append(n)
	return v.get_parent()


func _middle() -> Control:
	var v := _panel(0)
	(v.get_parent() as Control).size_flags_horizontal = SIZE_EXPAND_FILL
	var row := HBoxContainer.new()
	v.add_child(row)
	row.add_child(_title("Map of the mixes", 14))
	for k in Matter.PROPERTIES:
		_pick.add_item(k)
	_pick.select(shown)
	_pick.item_selected.connect(func(k):
		shown = k
		_refresh())
	row.add_child(_pick)
	v.add_child(_dim("Each corner is one pure element; nitrogen stays at the slider's value. Click to take a mix. Rings: named mixes (faint: with another part of nitrogen)."))
	_map.screen = self
	_map.size_flags_vertical = SIZE_EXPAND_FILL
	v.add_child(_map)
	return v.get_parent()


func _right() -> Control:
	var v := _panel(390)
	v.add_child(_title("Named mixes", 14))
	v.add_child(_dim("Only names for places on the map. Click one to take it."))
	_table.columns = 5
	_table.add_theme_constant_override("h_separation", 12)
	v.add_child(_table)
	for t in [""] + Matter.PROPERTIES:
		_table.add_child(_dim(t, false))
	for x in Matter.NAMED:
		var b := Button.new()
		b.text = x[0] + (" (melted)" if x[2] else "")
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var m := PackedFloat64Array(x[1])
		b.tooltip_text = _mix_text(m)
		b.pressed.connect(func(): take(m, x[2]))
		_table.add_child(b)
		for p in Matter.properties(m, x[2]):
			var l := _text("%.1f" % p)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			_table.add_child(l)
	return v.get_parent()


func _panel(w: float) -> VBoxContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size.x = w
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	p.add_child(v)
	return v


func _title(t: String, size_: int) -> Label:
	var l := _text(t)
	l.add_theme_font_size_override("font_size", size_)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	return l


func _dim(t: String, wrap := true) -> Label:
	var l := _text(t)
	l.modulate = EvoTheme.DIM
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _text(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


static func _mix_text(m: PackedFloat64Array) -> String:
	var out := PackedStringArray()
	for e in 4:
		if m[e] >= 0.005:
			out.append("%s %.0f %%" % [Matter.ELEMENTS[e].to_lower(), m[e] * 100.0])
	return ", ".join(out)


# --- Content --------------------------------------------------------------------------------

## Shows this mix. (Melting is only a mark: the mix comes back when it is taken off.)
func take(m: PackedFloat64Array, melted_: bool) -> void:
	mix = m
	melted = melted_ and Matter.can_melt(m)
	_refresh()


func _refresh() -> void:
	for e in 4:
		_sliders[e].set_value_no_signal(mix[e] * 100.0)
		_parts[e].text = "%.0f %%" % (mix[e] * 100.0)
	_melt.disabled = not Matter.can_melt(mix)
	_melt.set_pressed_no_signal(melted)
	_melt_why.text = "Left once melted: " + _mix_text(Matter.melt(mix)) if melted else (
			"Its water and nitrogen would go to the air." if not _melt.disabled else
			"Needs at least %.0f %% mineral: the rest would burn or boil." % (Matter.MELTS * 100.0))
	var near := Matter.closest(mix, melted)
	var a: Array = near[0]
	var b: Array = near[1]
	_name.text = Matter.NAMED[a[0]][0] if a[1] < 0.02 else "Between %s and %s" % [
			Matter.NAMED[a[0]][0].to_lower(), Matter.NAMED[b[0]][0].to_lower()] if a[1] < 0.2 else "Unlike any named mix"
	var p := Matter.properties(mix, melted)
	for k in p.size():
		_bars[k].value = p[k]
		_values[k].text = "%.1f" % p[k]
	_map.renew()


## A triangle: carbon on top, water on the left, mineral on the right, with this part of nitrogen.
class Map extends Control:
	const SIDE := 96                              # points per side of the picture
	const LOW := Color("0d2440")                   # one hue, dark to light: 0 to 10
	const HIGH := Color("b7d3f6")
	var screen: Control
	var _tex: ImageTexture = null
	var _for := []                                # what the picture was made for
	var _mouse := Vector2(-1, -1)

	func _init() -> void:
		mouse_default_cursor_shape = CURSOR_CROSS
		clip_contents = true

	func renew() -> void:
		var key := [snappedf(screen.mix[2], 0.001), screen.shown, screen.melted]
		if key != _for:
			_for = key
			var img := Image.create(SIDE, SIDE, false, Image.FORMAT_RGB8)
			for y in SIDE:
				for x in SIDE:                     # x: water to mineral, y: carbon down to none
					var m := _mix_uv((x + 0.5) / SIDE, (y + 0.5) / SIDE)
					var c := Color(0.13, 0.14, 0.16)  # (it can't melt)
					if not screen.melted or Matter.can_melt(m):
						c = LOW.lerp(HIGH, Matter.properties(m, screen.melted)[screen.shown] / 10.0)
					img.set_pixel(x, y, c)
			_tex = ImageTexture.create_from_image(img)
		queue_redraw()

	func _mix_uv(u: float, v: float) -> PackedFloat64Array:
		var left: float = 1.0 - screen.mix[2]
		return PackedFloat64Array([left * (1.0 - v), left * v * (1.0 - u), screen.mix[2], left * v * u])

	## Top, left and right corners.
	func _corners() -> PackedVector2Array:
		var h := minf(size.y - 90.0, (size.x - 60.0) * 0.866)
		var w := h / 0.866
		var top := Vector2(size.x * 0.5, 28.0)
		return PackedVector2Array([top, top + Vector2(-w * 0.5, h), top + Vector2(w * 0.5, h)])

	func _at(m: Array) -> Vector2:
		var k := _corners()
		var sum: float = maxf(m[0] + m[1] + m[3], 1e-9)
		return (k[0] * m[0] + k[1] * m[1] + k[2] * m[3]) / sum

	## The mix under a point; [] outside.
	func _mix_at(p: Vector2) -> PackedFloat64Array:
		var k := _corners()
		var v := (p.y - k[0].y) / (k[1].y - k[0].y)
		if v < 0.0 or v > 1.0:
			return PackedFloat64Array()
		var u := 0.5 if v < 1e-6 else (p.x - lerpf(k[0].x, k[1].x, v)) / ((k[2].x - k[1].x) * v)
		return _mix_uv(u, v) if u >= 0.0 and u <= 1.0 else PackedFloat64Array()

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouse:
			_mouse = e.position
			if e.button_mask & MOUSE_BUTTON_MASK_LEFT:
				var m := _mix_at(e.position)
				if not m.is_empty():
					screen.take(m, screen.melted)
			queue_redraw()

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_EXIT:
			_mouse = Vector2(-1, -1)
			queue_redraw()

	func _draw() -> void:
		if _tex == null or size.y < 150.0:
			return
		var font := get_theme_default_font()
		var k := _corners()
		const ROWS := 48                            # (in strips: the picture narrows to the top)
		for r in ROWS:
			var a := float(r) / ROWS
			var b := float(r + 1) / ROWS
			var pts := PackedVector2Array([k[0].lerp(k[2], b), k[0].lerp(k[1], b), k[0].lerp(k[1], a), k[0].lerp(k[2], a)])
			var uvs := PackedVector2Array([Vector2(1, b), Vector2(0, b), Vector2(0, a), Vector2(1, a)])
			if r == 0:
				pts.remove_at(3)
				uvs.remove_at(3)
			draw_colored_polygon(pts, Color.WHITE, uvs, _tex)
		for c in [[0, k[0] + Vector2(-60, -10), 0], [1, k[1] + Vector2(-60, 20), 1], [3, k[2] + Vector2(-60, 20), 2]]:
			draw_string(font, c[1], Matter.ELEMENTS[c[0]], HORIZONTAL_ALIGNMENT_CENTER, 120, 13)
		for x in Matter.NAMED:
			if x[2] != screen.melted:
				continue
			var p := _at(x[1])
			var there: float = 1.0 if absf(x[1][2] - screen.mix[2]) < 0.03 else 0.4
			draw_arc(p, 5.0, 0.0, TAU, 24, Color(0, 0, 0, there), 3.5, true)
			draw_arc(p, 5.0, 0.0, TAU, 24, Color(1, 1, 1, there), 1.5, true)
			var right := p.x > k[0].x + 0.35 * (k[2].x - k[1].x)      # (at the right edge: written on its left)
			var spot := p + (Vector2(-109, 4) if right else Vector2(9, 4))
			var side := HORIZONTAL_ALIGNMENT_RIGHT if right else HORIZONTAL_ALIGNMENT_LEFT
			draw_string_outline(font, spot, x[0], side, 100, 12, 4, Color(0, 0, 0, 0.8 * there))
			draw_string(font, spot, x[0], side, 100, 12, Color(1, 1, 1, there))
		var now := _at(Array(screen.mix))
		draw_circle(now, 7.0, Color(0, 0, 0, 0.8), true, -1.0, true)
		draw_circle(now, 5.0, EvoTheme.ACCENT, true, -1.0, true)
		# The scale
		var bar := Rect2(size.x * 0.5 - 100, size.y - 24, 200, 8)
		for q in 40:
			draw_rect(Rect2(bar.position.x + q * 5, bar.position.y, 5, 8), LOW.lerp(HIGH, q / 39.0))
		draw_string(font, bar.position + Vector2(-124, 9), "%s  0" % Matter.PROPERTIES[screen.shown], HORIZONTAL_ALIGNMENT_RIGHT, 116, 12, EvoTheme.DIM)
		draw_string(font, bar.position + Vector2(208, 9), "10", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, EvoTheme.DIM)
		var m := _mix_at(_mouse) if _mouse.x >= 0.0 else PackedFloat64Array()
		if not m.is_empty():
			var t := "can't melt" if screen.melted and not Matter.can_melt(m) else "%s %.1f" % [Matter.PROPERTIES[screen.shown], Matter.properties(m, screen.melted)[screen.shown]]
			draw_string(font, Vector2(4, 14), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 14)
			var rest: PackedStringArray = screen._mix_text(m).split(", ")
			for q in rest.size():
				draw_string(font, Vector2(4, 32 + 16 * q), rest[q], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, EvoTheme.DIM)

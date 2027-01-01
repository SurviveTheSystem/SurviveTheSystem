extends PanelContainer
## What the block under the mouse is made of, beside the mouse: its compounds, what its water has dissolved, and
## all the water there, on the ground and in it. The block stands out on the planet (EvoPlanetView.mark).

const Land := preload("res://evo/core/evo_land.gd")
const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const View := preload("res://evo/view/evo_planet_view.gd")
const EVERY := 0.2                             # seconds between two looks at the same block
const WEIGHS := [1.0, 12.0, 14.0, 16.0, 28.1, 55.8, 40.1, 32.1, 31.0]      # an atom of each of EARTH's elements, as in reality
const CARRIED := ["carbon gas", "calcium", "nitrate", "silica"]      # slots 20-23

var formula := Callable()                      # slot -> its formula
var told := {}                                 # the last answer: EvoPlanetRulesGpu.ask_tile, with `at` (the block)
var _text := Label.new()
var _wait := 0.0
var _at := View.NOWHERE


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	_text.mouse_filter = MOUSE_FILTER_IGNORE
	_text.add_theme_font_size_override("font_size", 13)
	add_child(_text)
	visible = false


## Each frame: block p of this planet (View.NOWHERE: none), the mouse there.
func tend(planet: Node3D, p: Vector3i, mouse: Vector2, d: float) -> void:
	if planet == null or planet.gpu == null:
		visible = false
		return
	planet.mark(p)
	_wait -= d
	if p == View.NOWHERE:
		visible = false
		_at = p
		return
	if p != _at or _wait <= 0.0:
		_at = p
		_wait = EVERY
		var g: RefCounted = planet.gpu
		g.ask_tile(p, func(got: Dictionary):
			if planet.gpu != g or p != _at:
				return
			got.at = p
			got.warm = g.warm_at(p.x, p.z)
			got.deep = g.deep_at(p.x, p.z, 4.0)
			told = got
			_text.text = tell(got)
			reset_size()
			visible = true)
	var room := get_parent_area_size()
	var to := mouse + Vector2(18, 12)
	if to.x + size.x > room.x - 4.0:
		to.x = mouse.x - size.x - 14.0
	position = Vector2(maxf(to.x, 4.0), clampf(to.y, 4.0, maxf(room.y - size.y - 4.0, 4.0)))


func tell(g: Dictionary) -> String:
	var u: PackedInt32Array = g.block
	var out := PackedStringArray()
	var top: bool = g.at.y == g.ground
	var units := 0
	for v in u:
		units += v
	var open: bool = units - u[Stuff.SEA] < Land.SOLID        # (no ground: water, or ice)
	out.append("%s, %d m above the obsidian" % ["Water" if open else "Ground" if top else "Block in the slope", g.at.y])
	if g.has("warm"):
		out.append("%.1f °C%s, %.1f °C 4 m down in the ground" % [g.warm, " (frozen)" if g.warm < 0.0 else "", g.deep])
	var wet: Array = g.water
	if wet[0] + wet[1] + wet[3] > 0:
		out.append("Water in this tile, all the way down: %d" % (wet[0] + wet[1] + wet[3]))
		if wet[0] > 0:
			out.append("%6d  open water, %.2f m deep%s" % [wet[0], wet[0] / float(Land.FULL), "" if open else _with(g.get("on_salt", PackedInt32Array([0, 0, 0, 0])))])
		out.append("%6d  in the ground's top block (it can hold %d)" % [wet[1], wet[2]])
		out.append("%6d  in the ground below it" % wet[3])
	if u[Stuff.GLASS] > Land.FULL / 2:
		out.append("Obsidian: the planet's floor, no element in it")
		return "\n".join(out)
	var list: Array = []
	var weights := {}
	var all := 0.0
	var full := 0
	for s in Land.SLOTS:
		if u[s] == 0:
			continue
		full += u[s]
		list.append([u[s], s])
		for e in Stuff.EARTH_HAS[s].size():
			var w: float = u[s] * Stuff.EARTH_HAS[s][e] * WEIGHS[e]
			if w > 0.0:
				weights[e] = weights.get(e, 0.0) + w
				all += w
	list.sort_custom(func(a, b): return a[0] > b[0])
	for x in list:
		out.append("%4d  %s  %s" % [x[0], formula.call(x[1]), preload("res://evo/ui/evo_brush_bar.gd").NAMES[x[1]]])
	out.insert(out.size() - list.size(), "This block:")
	out.append("%4d  empty" % (Land.FULL - full))
	if u[Stuff.SEA] > 0:
		out.append("Its water%s" % (_with(g.salt) if _with(g.salt) != "" else " carries nothing"))
	var lies := 0
	for v in g.dead:
		lies += v
	if top and lies > 0 and EvoGenome.Body.CARBON:
		out.append("Dead matter lying on it: %d" % lies)
	var names: Array = weights.keys()
	names.sort_custom(func(a, b): return weights[a] > weights[b])
	out.append("By weight: " + "  ".join(names.map(func(e):
		var part: float = weights[e] / all * 100.0
		return "%s %s" % [Stuff.EARTH[e][0], "%.0f %%" % part if part >= 1.0 else "< 1 %"])))
	return "\n".join(out)


static func _with(salt: PackedInt32Array) -> String:
	var parts := PackedStringArray()
	for k in 4:
		if salt[k] > 0:
			parts.append("%s %d" % [CARRIED[k], salt[k]])
	return " carries " + ", ".join(parts) if not parts.is_empty() else ""

extends PanelContainer
## What the block under the mouse is made of, beside the mouse: its compounds, what its water has dissolved, and
## the water on it. The block stands out on the planet (EvoPlanetView.mark).

const Land := preload("res://evo/core/evo_land.gd")
const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const View := preload("res://evo/view/evo_planet_view.gd")
const EVERY := 0.2                             # seconds between two looks at the same block
const CARRIED := ["carbon gas", "calcium", "nitrate", "silica"]      # slots 20-23

var formula := Callable()                      # slot -> its formula
var told := {}                                 # the last answer: EvoPlanetRulesGpu.ask_tile, with `at` (the block) and `deep` (m of water on it)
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
			got.deep = planet.water_over(p) if p.y == got.ground else 0.0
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
	out.append("%s, %d m above the obsidian" % ["Ground" if top else "Block in the slope", g.at.y])
	if g.deep > 0.05:
		out.append("Water on it: %.1f m deep%s" % [g.deep, _with(g.get("on_salt", PackedInt32Array([0, 0, 0, 0])))])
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
			var w: float = u[s] * Stuff.EARTH_HAS[s][e] * Stuff.EARTH[e][2]
			if w > 0.0:
				weights[e] = weights.get(e, 0.0) + w
				all += w
	list.sort_custom(func(a, b): return a[0] > b[0])
	for x in list:
		out.append("%4d  %s  %s" % [x[0], formula.call(x[1]), preload("res://evo/ui/evo_brush_bar.gd").NAMES[x[1]]])
	out.append("%4d  empty" % (Land.FULL - full))
	if u[Stuff.SEA] > 0:
		out.append("Its water%s" % (_with(g.salt) if _with(g.salt) != "" else " carries nothing"))
	var lies := 0
	for v in g.dead:
		lies += v
	if top and lies > 0:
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

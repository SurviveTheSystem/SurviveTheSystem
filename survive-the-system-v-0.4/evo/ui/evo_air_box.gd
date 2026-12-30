extends GridContainer
## The gases of a running planet's air, in millions of units: to see, and to change at once. For the terrain
## editor's tracking panel and the main scene's Terrain tool.

const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const StuffGpu := preload("res://evo/gpu/evo_planet_rules_gpu.gd")
const GASES := [[13, "CO₂", "Carbon gas: plants live on it, and it keeps the planet warm"], [12, "O₂", "Oxygen"], [14, "N₂", "Nitrogen"],
		[1, "H₂O", "Vapour: what is too much comes down as rain"], [9, "SO₂", "Volcano smoke, burnt: it comes down as acid rain"], [15, "H₂S", "Volcano gas"]]

var view: Node3D = null                        # EvoPlanetView
var all := true                                # those that wait for later too, in grey
var boxes := {}                                # slot -> SpinBox


func _ready() -> void:
	for x in GASES:
		var later := Stuff.asleep(x[0])
		if later and not all:
			continue
		var l := Label.new()
		l.text = x[1]
		add_child(l)
		var b := SpinBox.new()
		b.tooltip_text = x[2] + (". Millions of units" if not later else "")
		b.max_value = 500.0
		b.step = 0.01
		b.custom_arrow_step = 0.5
		b.size_flags_horizontal = SIZE_EXPAND_FILL
		b.value_changed.connect(func(to: float): set_gas(x[0], to))
		if later:
			b.editable = false
			b.tooltip_text = Stuff.LATER
			b.modulate = Color(1, 1, 1, 0.35)
			l.modulate = Color(1, 1, 1, 0.35)
		b.get_line_edit().text_submitted.connect(func(_t): b.get_line_edit().release_focus())
		boxes[x[0]] = b
		add_child(b)


## Brings a gas to `to` millions of units.
func set_gas(s: int, to: float) -> void:
	if view == null or view.gpu == null:
		return
	var v: int = roundi(to * 1e6) - view.gpu.air[s]
	if v != 0:
		view.hand(StuffGpu.GAS, Vector3.ZERO, 0.0, v, s)
		view.gpu.air[s] += v                         # (until it is read again)


func _process(_d: float) -> void:
	if view == null or view.gpu == null or not is_visible_in_tree():
		return
	for s in boxes:                                # (what is there now, but not while it is being typed)
		if not boxes[s].get_line_edit().has_focus():
			boxes[s].set_value_no_signal(view.gpu.air[s] / 1e6)

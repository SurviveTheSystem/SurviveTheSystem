extends "res://evo/ui/evo_blocks_screen.gd"
## The small living planet with real reactions (EvoPlanetChemistry, EvoPlanetRulesGpu; scene evo_living_planet.tscn, run it
## with F6): the same ground, player and tools as evo_blocks.tscn, to compare the two. Nothing here
## touches the simulation. By default: Earth's ten cycles; or the universe of a preset, with its own
## compounds and only the reactions of life.

const Elements := preload("res://evo/core/evo_elements.gd")
const Universe := preload("res://evo/core/evo_universe.gd")
const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const StuffGpu := preload("res://evo/gpu/evo_planet_rules_gpu.gd")
const COLOURS := "
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform int look = 0;
uniform float side = 1.0;
uniform int style = 0;                         // 1 realistic, 2 pixels (EvoView.style)
uniform vec3 shell_ink = vec3(0.72, 0.46, 0.16);
varying vec3 spot;
varying vec4 units;
float dot_(vec2 p) {
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	return float((n ^ (n >> 15u)) * 2246822519u >> 8u) / 16777216.0;
}
float soft_(vec2 p) {
	vec2 c = floor(p), f = smoothstep(0.0, 1.0, fract(p));
	return mix(mix(dot_(c), dot_(c + vec2(1.0, 0.0)), f.x), mix(dot_(c + vec2(0.0, 1.0)), dot_(c + 1.0), f.x), f.y);
}
varying vec3 face;                             // the block's side, before it is made a slope
//SLOPE
void vertex() {
	spot = VERTEX + NORMAL * 0.01;
	units = COLOR;
	face = NORMAL;
	//RISE
}
void fragment() {
	vec4 u = floor(units * 255.0 + 0.5);                     // store, sea, living matter (+ 64: shell, + 128: ore), the rest
	bool ice = u.r > 245.0 && u.g > 245.0;
	bool ore = u.b >= 128.0;
	u.b -= ore ? 128.0 : 0.0;
	bool shell = u.b >= 64.0;
	u.b -= shell ? 64.0 : 0.0;
	float dry = max(u.r + u.b + u.a, 1.0);
	vec3 c;
	if (look == 0) {
		vec3 stone = mix(vec3(0.72, 0.62, 0.46), vec3(0.42, 0.42, 0.44), smoothstep(80.0, 92.0, u.a));   // loose: sand, dense: rock
		if (ore) stone = vec3(0.55, 0.22, 0.14);
		if (shell) stone = mix(stone, shell_ink, 0.6);
		c = (u.a * stone + u.r * vec3(0.07, 0.05, 0.04) + u.b * vec3(0.09, 0.06, 0.035)) / dry;
		c *= 1.0 - 0.45 * u.g / max(100.0 - dry, 10.0);          // wet: darker
		if (u.a > 254.0 && u.r < 1.0) c = vec3(0.07, 0.06, 0.09);      // obsidian
		if (ice) c = vec3(0.80, 0.90, 0.96);
		//LITTER
	} else {
		float v = ice ? (look == 1 ? 1.0 : 0.0) : (look == 1 ? u.g / 50.0 : look == 2 ? u.r / 30.0 : look == 3 ? u.b / 15.0 : shell ? 1.0 : 0.0);
		c = mix(vec3(0.05, 0.14, 0.25), vec3(0.72, 0.83, 0.96), clamp(v, 0.0, 1.0));
	}
	vec3 f = abs(fract(spot / side) - 0.5);              // a thin darker line around each block
	vec3 n = abs(face);
	float edge = max(max(f.x * (1.0 - n.x), f.y * (1.0 - n.y)), f.z * (1.0 - n.z));
	if (style > 0 && look == 0) {
		vec2 at = n.y > 0.5 ? spot.xz : (n.x > 0.5 ? spot.zy : spot.xy);
		at += 500.0;
		float near_ = 1.0 - smoothstep(25.0, 80.0, -VERTEX.z);       // (fine grains shimmer far away)
		if (style == 1) {
			float big = soft_(at * 0.13) * 0.6 + soft_(at * 0.41) * 0.4;
			float fine = mix(0.5, soft_(at * 3.1) * 0.45 + soft_(at * 9.0) * 0.35 + soft_(at * 27.0) * 0.2, near_);
			c = pow(c, vec3(2.2)) * (0.25 + 0.35 * big + 0.45 * fine);
			ROUGHNESS = 0.95;
		} else {
			vec2 q = floor(at * 16.0);
			float big = soft_(floor(at * 4.0) * 0.07);
			float g = floor(big * 4.0 + (mod(q.x + q.y, 2.0) - 0.5) * 0.45 * near_);
			float grain = dot_(floor(q / vec2(2.0, 1.0)));
			c *= 0.84 + 0.09 * g + (grain > 0.955 ? 0.14 : (grain < 0.04 ? -0.14 : 0.0)) * near_;
			c = pow(c, vec3(2.2));
		}
		ALBEDO = c;
	} else ALBEDO = pow(c, vec3(2.2)) * (1.0 - 0.22 * smoothstep(0.46, 0.49, edge) * (1.0 - smoothstep(10.0, 40.0, -VERTEX.z)));
}
"

var stuff: RefCounted = null

var _uni: RefCounted = null                    # the universe of preset _uni_of
var _uni_of := ""
var _want := 0.0                               # K asked for, 0: the best one
var _want_ten := true
var _new_stuff: RefCounted = null
var _ten := CheckButton.new()
var _pick := OptionButton.new()
var _show := OptionButton.new()                # the panel: cycles or reactions
var _heat_in := HSlider.new()
var _heat := SpinBox.new()
var _best := CheckButton.new()
var _turns := Label.new()                      # what the reactions do
var _ate := PackedInt32Array()                 # their counts, STEPS ago
var _ate_at := 0
var _per := PackedFloat32Array()               # times per step
var _in := PackedInt32Array()                  # what is in the block aimed at
var _in_at := Vector3i(-1, -1, -1)
const STEPS := 40
## Name; what goes one way and back: [text, places of EvoPlanetRulesGpu's counts, units each]
const Loops := preload("res://evo/ui/evo_loops_panel.gd")
const CYCLES := [
	["Water", ["rain", [32], [1]], []],
	["Carbon", ["out of the air", [0, 4], [1, 1]], ["back", [1, 3, 7, 10, 13, 2, 42, 43], [1, 4, 1, 9, 5, 3, 1, 1]]],
	["Oxygen", ["made", [0, 12], [1, 3]], ["used", [1, 3, 9, 11, 14, 17, 18, 42, 43], [1, 3, 3, 9, 5, 2, 1, 1, 1]]],
	["Nitrogen", ["from the air", [2, 14], [4, 4]], ["back to the air", [13], [4]]],
	["Iron", ["rusts to ore", [8, 11], [2, 4]], ["buried as sulfide", [10], [4]]],
	["Calcium", ["out of dark rock", [4, 6], [1, 1]], ["back to dark rock", [7], [1]]],
	["Sulfur", ["acid made", [8, 11], [3, 6]], ["buried", [10], [6]]],
	["Phosphorus", ["into life", [33], [1]], ["back to the ground", [34], [1]]],
	["Silicon", ["rock washed away", [35], [1]], ["volcanoes, blocks", [36], [1]]],
]


func _ground_code() -> String:
	return COLOURS


func _looks() -> Array:
	return ["As it is", "Water", "Store", "Living matter", "Shell"]


func _about() -> Array:
	return ["Small living planet: real reactions", "The one with four elements", "res://evo/scenes/evo_blocks.tscn"]


func _more(v: VBoxContainer) -> void:
	_ten.text = "Earth's cycles"
	_ten.button_pressed = true
	_ten.tooltip_text = "Off: the universe chosen under it, with its own compounds"
	_pick.disabled = true
	_ten.toggled.connect(func(on):
		_pick.disabled = on
		make())
	v.add_child(_ten)
	Elements.picker(_pick, make)
	_line(v, "Universe", _pick)
	_best.text = "Best temperature for life"
	_best.button_pressed = true
	_best.toggled.connect(func(on): _heat.editable = not on)
	v.add_child(_best)
	_heat.min_value = 50.0
	_heat.max_value = 1500.0
	_heat.value = Stuff.USUAL
	_heat.suffix = "K"
	_heat.editable = false
	_heat.tooltip_text = "Too cold: the sea is ice. Too hot: it is gone. Then press Make the ground"
	_line(v, "Temperature", _heat)
	_heat_in.max_value = 1.0
	_heat_in.step = 0.05
	_heat_in.value = 0.25
	_heat_in.tooltip_text = "How often a block of the sea floor melts and comes up at a volcano. Left: never"
	_heat_in.value_changed.connect(func(x):
		if gpu != null:
			gpu.heat = x)
	_line(v, "Volcanoes", _heat_in)
	for t in ["The cycles", "All reactions"]:
		_show.add_item(t)
	_show.item_selected.connect(func(_k): _say_turns(gpu.air) if gpu != null else null)
	_line(v, "Panel", _show)
	_turns.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var p := PanelContainer.new()                  # under the numbers, at the left: seen while walking
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	p.grow_vertical = Control.GROW_DIRECTION_BEGIN
	p.offset_left = 10
	p.offset_bottom = -10
	_turns.custom_minimum_size.x = 430
	p.add_child(_turns)
	_menu.get_parent().add_child(p)


func make() -> void:
	if _task < 0:
		_want_ten = _ten.button_pressed
		_want = 0.0 if _best.button_pressed else _heat.value
		facts = {}
	super()


func _prepare(w: RefCounted) -> void:
	if _want_ten:
		_new_stuff = Stuff.earth(_want if _want > 0.0 else Stuff.USUAL)
		_blocks_of(w)
		return
	var n: String = Elements.current
	if n != _uni_of or _uni == null:
		var c: RefCounted = Elements.chemistry(n)
		if c == null:
			c = Elements.chemistry("Earth")
		_uni = Universe.of(c)
		_uni_of = n
	_new_stuff = Stuff.of(_uni, _want if _want > 0.0 else float(_uni.world.temperature))
	_blocks_of(w)


func _blocks_of(w: RefCounted) -> void:
	w.blocks.clear()
	for u in _new_stuff.ground():
		w.blocks.append(_new_stuff.seen(u))


func _new_gpu(mm: RID) -> RefCounted:
	stuff = _new_stuff
	_heat.set_value_no_signal(stuff.t)
	_ate.clear()
	_per.clear()
	_in.clear()
	_mat.set_shader_parameter("shell_ink", Vector3(0.93, 0.91, 0.82) if stuff.ten else Vector3(0.72, 0.46, 0.16))
	var g := StuffGpu.new(world, _bytes, mm, stuff)
	g.heat = _heat_in.value
	return g


func _take_world() -> void:
	super()
	if not stuff.life:
		for b in _live:
			b.disabled = true
		_said.text += "\nNo life here: %s." % stuff.why


func _dig_time(p: Vector3i) -> float:
	var b: int = world.at(p.x, p.y, p.z)
	return 0.15 + 1.1 * clampf((b >> 24 & 255) / float(Blocks.FULL), 0.0, 1.0)


## By what there is most of in it.
func _called(u: PackedInt32Array) -> String:
	if u[Stuff.SEA] > 0 and _firm(u) < Blocks.SOLID:
		return "Ice" if stuff.frozen else "Water"
	var all := maxf(_firm(u) - (u[Stuff.SEA] if stuff.frozen else 0), 1.0)
	if (u[Stuff.ORE] + (u[Stuff.SULFIDE] if stuff.ten else 0)) / all > 0.6:
		return "Ore"
	if stuff.ten and u[Stuff.SHELL] / all > 0.4:
		return "Limestone"
	if u[Stuff.ROCK] >= 180 or (stuff.ten and all >= 180):
		return "Rock"
	if (u[Stuff.STORE] + u[Stuff.BODY]) / all > 0.12:
		return "Living soil"
	return "Bare ground"


func _firm(u: PackedInt32Array) -> int:
	var v := 0
	for s in u.size():
		if s != Stuff.SEA or stuff.frozen:
			v += u[s]
	return v


func _as_block(u: PackedInt32Array) -> int:
	return stuff.seen(u)


# --- On screen ------------------------------------------------------------------------------

func _say() -> void:
	var t := "%d images per second" % Engine.get_frames_per_second()
	if gpu == null:
		_hud.text = t
		return
	var a: PackedInt32Array = gpu.air
	t += "  ·  step %d  ·  %d K (%d °C)\n" % [gpu.steps, stuff.t, stuff.t - 273.15]
	if stuff.breath >= 0:
		var o: float = gpu.oxygen() * 100.0
		t += "To breathe: %s %.0f %%%s\n" % [stuff.name_of(stuff.breath), o, "" if o >= 70.0 else (": you are short of breath" if o >= 30.0 else ": you can hardly breathe")]
	var gases := PackedStringArray()
	for s in [Stuff.SEA] + range(Stuff.AIRY, Stuff.SLOTS) + ([Stuff.ACID] if stuff.ten else []):
		if stuff.slots[s] >= 0:
			gases.append("%s %s" % [stuff.name_of(s), _short(a[s])])
	t += "Air: %s\n" % ", ".join(gases)
	if a[20] > 0:
		var m := PackedStringArray()
		for e in 4:
			if stuff.slots[e] >= 0:
				m.append("%s %.0f %%" % [stuff.name_of(e), a[25 + e] / 10.0 / a[20]])
		t += "%d plants, %.1f m high on average, the tallest %.1f m\nTheir mix: %s\n" % [a[20], a[23] / 100.0 / a[20], a[29] / 100.0, ", ".join(m)]
		t += "In plants %s, dead matter %s\n" % [_short(a[22]), _short(a[33])]
	if _plant >= 0:
		t += "Plant, %.1f m high\n" % (_shape[_plant * 4] - _shape[_plant * 4 + 3])
	else:
		t += _aimed() + "\n"
	if _water_aimed() > 0:
		t += "%s, %d of %d  ·  E: take it\n" % [stuff.name_of(Stuff.SEA), _water_aimed(), Blocks.FULL]
	var have := PackedStringArray()
	for b in bag:
		have.append(("[ %s x%d ]" if b == held else "%s x%d") % [b, bag[b][1]])
	t += "In your bag: " + (", ".join(have) if not have.is_empty() else "nothing")
	_hud.text = t
	_say_turns(a)


## What is in the block aimed at: the card has to be asked.
func _aimed() -> String:
	if not _aim[0]:
		return ""
	var p := Vector3i(posmod(_aim[1].x, world.n), _aim[1].y, posmod(_aim[1].z, world.n))
	if p.y < 0:
		return ""
	var mine := gpu
	gpu.ask_block(p, func(u):
		if gpu == mine:
			_in = u
			_in_at = p)
	if _in.is_empty() or _in_at != p:
		return "…"
	var parts := PackedStringArray()
	for s in _in.size():
		if _in[s] > 0:
			parts.append("%d %s" % [_in[s], stuff.name_of(s)])
	return "%s: %s" % [_called(_in), ", ".join(parts)]


## The cycle: how often each reaction happens, over the last steps.
func _say_turns(a: PackedInt32Array) -> void:
	var now := a.slice(StuffGpu.COUNTS, StuffGpu.COUNTS + StuffGpu.COUNTED)
	if _ate.is_empty():
		_ate = now
		_ate_at = gpu.steps
	elif gpu.steps >= _ate_at + STEPS:
		_per.resize(now.size())
		for k in now.size():
			_per[k] = float((now[k] - _ate[k]) & 0xFFFFFFFF) / (gpu.steps - _ate_at)     # (it may go round)
		_ate = now
		_ate_at = gpu.steps
	if _per.is_empty():
		_per.resize(now.size())
	var t := ""
	if not stuff.life:
		t = "No life here: %s." % stuff.why
	elif stuff.ten and _show.selected == 0:
		t = "The cycles, units per step\n"
		for c in CYCLES:
			if range(Loops.LOOPS.size()).any(func(k): return Loops.LOOPS[k][0] == c[0] and Loops.asleep(k)):
				continue
			var ways := PackedStringArray()
			for w in c.slice(1):
				if not w.is_empty():
					var v := 0.0
					for k in w[1].size():
						v += _per[w[1][k]] * w[2][k]
					ways.append("%s %s" % [w[0], _few(v)])
			t += "%s:  %s\n" % [c[0], "  ·  ".join(ways)]
	else:
		t = "Reactions, times per step\n"
		for k in stuff.recipes.size():
			if not stuff.recipes[k].is_empty() and not (stuff.ten and Stuff.idle(k)):
				t += "%s  %s:  %s\n" % [_few(_per[k]), Stuff.DOES[k], stuff.equation(k)]
	_turns.text = t.strip_edges()


static func _few(v: float) -> String:
	return "%.0f" % v if v >= 10.0 or v == 0.0 else "%.2f" % v

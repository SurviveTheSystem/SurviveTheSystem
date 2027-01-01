class_name EvoOverlay
extends Node3D
## Draws one of the world's grids on the ground, as a coloured map (one pixel per cell):
## what the roots have ready (EvoSoil), the scent fields, where the agents are, the light. Redrawn every
## `every` seconds. The lab picks the layer (`layer`) and shows the legend and the value
## under the mouse (value_at). A new layer: one entry in LAYERS, one case in _compute().
##
## Cheap with fine grids: the numbers go to the GPU as they are (a float texture, no loop
## per pixel); the shader turns them into colours (the colour scale, the light under the
## leaves, the soil's mix). Only the grid shown is read (from the GPU engine too).

@export var runner: EvoRunner
@export var every := 0.2                       # seconds between redraws
const Land := preload("res://evo/core/evo_land.gd")
var world: EvoWorld = null:
	set(v):
		world = v
		_timer = 0.0
		values = PackedFloat32Array()             # (the old grid: not this world's)
var agent := -1                                # inspected agent (for "what it smells")
var layer := 0:                                # index in LAYERS (0 = off)
	set(v):
		layer = v
		_timer = 0.0
		_max_seen = 0.0
		values = PackedFloat32Array()             # (the old layer's grid: another size)
var opacity := 0.75:
	set(v):
		opacity = v
		_mat.set_shader_parameter("opacity", v)
var lines := false:                            # draw the cell borders
	set(v):
		lines = v
		_mat.set_shader_parameter("lines", v)

## label, kind, argument, group (the lab's layer menus). Kinds: soil (element, -1 = all),
## soil_mix, scent (channel, -1 = every element), smell (the inspected agent's food smell),
## count (what), light, canopy, carried (what the planet's water has dissolved: EvoLand.carried, -1 = all), earth (one of the nine elements in the ground: EvoLand.units),
## air (how full of vapour, rain), dead (dead matter that isn't humus, humus)
const LAYERS := [
	["Off", "", 0, ""],
	["Roots: all together", "soil", -1, "Roots"],
	["Roots: mix (colours)", "soil_mix", 0, "Roots"],
	["Roots: carbon", "soil", 0, "Roots"], ["Roots: water", "soil", 1, "Roots"],
	["Roots: nitrogen", "soil", 2, "Roots"], ["Roots: rock", "soil", 3, "Roots"],
	["Scent: all bodies", "scent", -1, "Scent"],
	["Scent: carbon", "scent", 0, "Scent"], ["Scent: water", "scent", 1, "Scent"],
	["Scent: nitrogen", "scent", 2, "Scent"], ["Scent: rock", "scent", 3, "Scent"],
	["Scent: rot (corpses)", "scent", EvoScent.ROT, "Scent"],
	["Scent: food, as the inspected agent smells it", "smell", 0, "Scent"],
	["Plants (mass per cell)", "count", 0, "Life"],
	["Animals (count per cell)", "count", 1, "Life"],
	["Corpses (mass per cell)", "count", 2, "Life"],
	["Light: at the ground (under every leaf)", "light", 0, "Light"],
	["Light: canopy (crowns)", "canopy", 0, "Light"],
	["Element: hydrogen (H)", "earth", 0, "Elements"], ["Element: carbon (C)", "earth", 1, "Elements"],
	["Element: nitrogen (N)", "earth", 2, "Elements"], ["Element: oxygen (O)", "earth", 3, "Elements"],
	["Element: rock (silicon, Si)", "earth", 4, "Elements"], ["Element: iron (Fe)", "earth", 5, "Elements"],
	["Element: calcium (Ca)", "earth", 6, "Elements"], ["Element: sulfur (S)", "earth", 7, "Elements"],
	["Element: phosphorus (P)", "earth", 8, "Elements"],
	["Dead matter", "dead", 0, "Dead matter"], ["Humus", "dead", 1, "Dead matter"],
	["In water: all that is dissolved", "carried", -1, "Dissolved in water"], ["In water: carbon gas", "carried", 0, "Dissolved in water"],
	["In water: nitrate (nitrogen)", "carried", 2, "Dissolved in water"], ["In water: silica (rock)", "carried", 3, "Dissolved in water"],
	["Air: how full of water", "air", 0, "Air"], ["Air: rain now", "air", 1, "Air"], ["Air: temperature", "air", 2, "Air"],
]
## Whether layer k is of an element that isn't used for now.
static func asleep(k: int) -> bool:
	if LAYERS[k][1] == "dead" and not EvoGenome.Body.CARBON:
		return true                               # (only water dies: no dead matter)
	if LAYERS[k][1] in ["soil", "scent"] and LAYERS[k][2] in [2, 3] and not EvoGenome.Body.uses(LAYERS[k][2]):
		return true                               # (no nitrogen and no rock in bodies for now)
	if LAYERS[k][1] == "carried" and LAYERS[k][2] == 3 and not EvoPlanetChemistry.ROCK_CYCLE:
		return true                               # (water dissolves no rock for now)
	if LAYERS[k][1] == "carried" and LAYERS[k][2] >= 0:
		return EvoPlanetChemistry.asleep(EvoPlanetChemistry.LOST + LAYERS[k][2])
	if LAYERS[k][1] == "dead" and LAYERS[k][2] == 1:
		return not EvoPlanetChemistry.plain()     # (else its place holds living matter)
	if LAYERS[k][1] == "soil" and LAYERS[k][2] == 0:
		return true                               # (carbon comes from the air, not through the roots)
	return LAYERS[k][1] == "earth" and EvoPlanetChemistry.ASLEEP.has(LAYERS[k][2])


const GROUPS := ["Elements", "Air", "Dead matter", "Dissolved in water", "Roots", "Scent", "Life", "Light"]

## Filled by the last redraw: the values (one per cell), the grid, the scale.
var values := PackedFloat32Array()
## The planet's layers: of the whole column, not only of its top block
var whole := false:
	set(v):
		whole = v
		_timer = 0.0
		_max_seen = 0.0
		_dead_top = -1.0
var _whole_at := -1000                         # when the columns were last asked for (ms)
var _bodies := PackedFloat32Array()            # dead matter: what dead plants and animals still hold, per block (units)
var _bodies_at := 0                            # ...when counted (ms), and of which world
var _bodies_of: EvoWorld = null
var _bodies_in := PackedInt32Array()           # ...the blocks that have some
var _dead_top := -1.0                          # the most in a block then; -1: to be looked for
var W := 1
var H := 1
var cell := 4.0
var min_value := 0.0                           # ...and its bottom (temperature: not 0)
var max_value := 0.0                           # top of the colour scale
var unit := ""
var note := ""                                 # why the layer is empty, if it is
var refresh_ms := 0.0                          # last redraw's cost
var next_s := 0.2                              # seconds to the next redraw (longer when costly)

var _mesh := MeshInstance3D.new()
var _mat := ShaderMaterial.new()
var _tex: ImageTexture = null
var _tex_key := ""                             # size and format of _tex
var _timer := 0.0
var _max_seen := 0.0                           # the scale follows the largest value, smoothly
var _sky := 1.0
var _k := 0.5

const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform sampler2D tex : filter_nearest, repeat_disable;
uniform float opacity = 0.75;
uniform bool lines = false;
uniform vec2 cells = vec2(50.0, 50.0);
uniform float atoms[12];           // mode 3: in a unit of each compound
uniform vec4 salt_atoms = vec4(0.0);           // ...of what is dissolved
uniform int mode = 0;            // 4: atoms of whole columns, tex: EvoLand.whole and 4 bytes more; 3: atoms, tex: EvoLand.units and the water on them, what it carries (five pictures, one under the other); 0: scale; 1: light under leaf area (sky exp(-k v)); 2: soil mix
uniform vec4 weights = vec4(1.0, 0.0, 0.0, 0.0);   // value = dot(weights, texel)
uniform float max_value = 1.0;
uniform float min_value = 0.0;
uniform float sky = 1.0;
uniform float k = 0.5;
uniform bool land_on = false;                  // on a terrain (EvoWorld.land)
uniform sampler2D land_tex : filter_linear, repeat_enable;
uniform vec2 land_span = vec2(200.0);
uniform bool land_blocks = false;              // a planet's: one height per block
//SLOPE
uniform vec3 el0; uniform vec3 el1; uniform vec3 el2; uniform vec3 el3;
const vec3 R0 = vec3(0.18, 0.04, 0.33);
const vec3 R1 = vec3(0.23, 0.32, 0.55);
const vec3 R2 = vec3(0.13, 0.57, 0.55);
const vec3 R3 = vec3(0.37, 0.79, 0.38);
const vec3 R4 = vec3(0.99, 0.91, 0.14);
vec3 ramp(float t) {
	t = clamp(t, 0.0, 1.0) * 4.0;
	if (t < 1.0) return mix(R0, R1, t);
	if (t < 2.0) return mix(R1, R2, t - 1.0);
	if (t < 3.0) return mix(R2, R3, t - 2.0);
	return mix(R3, R4, t - 3.0);
}
void vertex() {
	if (land_on) {
		vec2 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz / land_span;
		float up = textureLod(land_tex, at + 0.5 / wide_(land_tex), 0.0).r;
		if (land_blocks) {                            // over the highest of the four blocks around
			vec2 c = round(at * wide_(land_tex));
			up = mix(corner_ends(land_tex, c).y, corner_mean(land_tex, c), slope);
		}
		VERTEX.y += up + 0.1;
	}
}
void fragment() {
	vec4 c = texture(tex, UV);
	float v = dot(weights, c);
	if (mode == 3) {
		v = 0.0;
		vec2 at = vec2(UV.x, min(UV.y, 0.99999) * 0.2);
		for (int q = 0; q < 3; q++) {
			vec4 u = textureLod(tex, at + vec2(0.0, 0.2 * float(q)), 0.0) * 255.0;
			v += dot(u, vec4(atoms[q * 4], atoms[q * 4 + 1], atoms[q * 4 + 2], atoms[q * 4 + 3]));
		}
		v += textureLod(tex, at + vec2(0.0, 0.6), 0.0).r * 255.0 * atoms[1];
		v += dot(textureLod(tex, at + vec2(0.0, 0.8), 0.0) * 255.0, salt_atoms);
	}
	if (mode == 4) {
		vec2 at = vec2(UV.x, min(UV.y, 0.99999) / 9.0);
		v = 0.0;
		for (int q = 0; q < 8; q++) {
			vec4 u = textureLod(tex, at + vec2(0.0, float(q) / 9.0), 0.0) * 255.0;
			vec2 of = q < 6 ? vec2(atoms[q * 2], atoms[q * 2 + 1]) : (q == 6 ? salt_atoms.xy : salt_atoms.zw);
			v += dot(round(u.rb) + 256.0 * round(u.ga), of);
		}
		v += dot(textureLod(tex, at + vec2(0.0, 8.0 / 9.0), 0.0) * 255.0, weights);
	}
	vec3 col;
	if (mode == 2) {
		float tot = max(c.r + c.g + c.b + c.a, 1e-6);
		col = (el0 * c.r + el1 * c.g + el2 * c.b + el3 * c.a) / tot * clamp(tot / max_value, 0.0, 1.0);
	} else if (mode == 1) {
		col = ramp(sky * exp(-k * v));
	} else {
		col = ramp((v - min_value) / max(max_value - min_value, 1e-6));
	}
	float a = opacity;
	if (lines) {
		vec2 g = UV * cells;
		vec2 f = fract(g);
		vec2 w = fwidth(g) * 1.2;
		float l = (f.x < w.x || f.y < w.y) ? 1.0 : 0.0;
		col = mix(col, vec3(0.0), l * 0.7);
		a = max(a, l * 0.45);
	}
	ALBEDO = col;
	ALPHA = a;
}
"""

## Colour scale (dark purple = 0 → yellow = max), as in the shader (for the legend).
const RAMP := [Color(0.18, 0.04, 0.33), Color(0.23, 0.32, 0.55), Color(0.13, 0.57, 0.55),
		Color(0.37, 0.79, 0.38), Color(0.99, 0.91, 0.14)]


func _ready() -> void:
	var sh := Shader.new()
	sh.code = SHADER.replace("//SLOPE", Land.SLOPE)
	_mat.shader = sh
	_mat.set_shader_parameter("opacity", opacity)
	_mat.set_shader_parameter("lines", lines)
	for e in EvoRegistry.ELEMENTS:
		var c: Color = EvoRegistry.ELEMENT_COLORS[e]
		_mat.set_shader_parameter("el%d" % e, Vector3(c.r, c.g, c.b))
	_mat.render_priority = 1                      # (over the 3D planet's water)
	_mesh.material_override = _mat
	_mesh.visible = false
	add_child(_mesh)


func _process(delta: float) -> void:
	if world == null or layer == 0:
		_mesh.visible = false
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = every
	if runner != null:
		runner.sync()                             # the worlds' steps are done: safe to read
	var t0 := Time.get_ticks_usec()
	_compute()
	refresh_ms = lerpf(refresh_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.3)
	# A costly layer (the agents' ones on the GPU: every agent read back) redraws less
	# often: at most ~5% of the time goes to the overlay
	_timer = maxf(maxf(every, 0.6) if has_whole(layer) else every, refresh_ms / 1000.0 * 20.0)      # (a planet is looked at once a second)
	next_s = _timer


## Whether this layer can show whole columns.
static func has_whole(k: int) -> bool:
	return LAYERS[k][1] in ["earth", "dead", "carried"]


## The value of the shown layer at a point of the ground, as text ("" = no layer).
func value_at(p: Vector3) -> String:
	if layer == 0 or values.is_empty():
		return ""
	var kind: String = LAYERS[layer][1]
	var arg: int = LAYERS[layer][2]
	if whole and has_whole(layer):
		if world.land == null or world.land.whole.is_empty():
			return ""
		var k: int = world.land.point_at(p.x - 0.5 * world.size.x / world.land.N, p.z - 0.5 * world.size.y / world.land.N, world.size)
		var v: float = world.land.whole_at(k, _of_whole(kind, arg))
		if kind == "dead" and arg == 0:
			v += (world.land.lying[k * 4] if not world.land.lying.is_empty() else 0) + (_bodies[k] if k < _bodies.size() else 0.0)
		return "%d %s" % [roundi(v), unit]
	if kind == "earth":
		if world.land == null:
			return ""
		var k: int = world.land.point_at(p.x - 0.5 * world.size.x / world.land.N, p.z - 0.5 * world.size.y / world.land.N, world.size)
		return "%d %s" % [world.land.atoms(k, arg), unit]
	if kind == "dead":
		if world.land == null:
			return ""
		var l: RefCounted = world.land
		var k: int = l.point_at(p.x - 0.5 * world.size.x / l.N, p.z - 0.5 * world.size.y / l.N, world.size)
		var in_: int = l.units[l.place(k, EvoPlanetChemistry.BODY if arg == 1 else EvoPlanetChemistry.STORE)]
		return "%d in the top block" % in_ + (", %d on it" % l.lying[k * 4] if arg == 0 and not l.lying.is_empty() else "") + (
				", %.1f in dead bodies" % _bodies[k] if arg == 0 and k < _bodies.size() and _bodies[k] > 0.0 else "")
	if kind == "carried":
		if world.land == null or world.land.carried.is_empty():
			return ""
		var k: int = world.land.point_at(p.x - 0.5 * world.size.x / world.land.N, p.z - 0.5 * world.size.y / world.land.N, world.size)
		var parts := PackedStringArray()
		for s in 4:
			if (arg < 0 or arg == s) and not EvoPlanetChemistry.asleep(EvoPlanetChemistry.LOST + s):
				parts.append("%s %d" % [["carbon gas", "calcium", "nitrate", "silica"][s], world.land.carried[k * 4 + s]])
		return ", ".join(parts)
	var x := clampi(int(p.x / cell), 0, W - 1)
	var z := clampi(int(p.z / cell), 0, H - 1)
	var c := x + W * z
	var N := EvoRegistry.ELEMENTS
	var per := N if kind == "soil" or kind == "soil_mix" else 1
	if (c + 1) * per > values.size():             # not computed yet for this layer
		return ""
	match kind:
		"soil_mix":
			var parts := PackedStringArray()
			for e in N:
				if EvoGenome.Body.uses(e):
					parts.append("%s %.2f" % [EvoRegistry.ELEMENT_NAMES[e], values[c * N + e]])
			return "cell (%d, %d): %s" % [x, z, "  ".join(parts)]
		"soil":
			var v := 0.0
			for e in N:
				if arg < 0 or e == arg:
					v += values[c * N + e]
			return "cell (%d, %d): %.3f %s" % [x, z, v, unit]
		"light":
			return "cell (%d, %d): %.3f %s" % [x, z, _sky * exp(-_k * values[c]), unit]
	return "cell (%d, %d): %.3f %s" % [x, z, values[c], unit]


func _compute() -> void:
	var kind: String = LAYERS[layer][1]
	var arg: int = LAYERS[layer][2]
	var N := EvoRegistry.ELEMENTS
	var gpu := world.engine
	note = ""
	min_value = 0.0
	_mat.set_shader_parameter("min_value", 0.0)
	if whole and has_whole(layer):
		_whole(kind, arg)
		return
	if kind == "dead":
		_dead(arg)
		return
	if kind == "earth":
		_earth(arg)
		return
	if kind == "carried":
		_carried(arg)
		return
	var mode := 0
	var weights := Vector4(1, 0, 0, 0)
	match kind:
		"soil", "soil_mix":                       # 4 elements per cell: an RGBA float texture
			if gpu != null:
				gpu.pull_soil(world)
			var s := world.soil
			_grid(s.W, s.H, s.cell)
			unit = "ready for the roots, per 4 x 4 m"
			values = s.amount.duplicate()
			_upload(values, Image.FORMAT_RGBAF)
			if kind == "soil_mix":
				mode = 2
			elif arg < 0:
				weights = Vector4.ONE
			else:
				weights = Vector4.ZERO
				weights[arg] = 1.0
			_scale(values, N, Vector4.ONE if kind == "soil_mix" else weights)
		"scent", "smell":                         # (coarse: a loop is fine)
			if gpu != null:
				gpu.pull_scent(world)
			var sc := world.scent
			_grid(sc.W, sc.H, sc.cell)
			unit = "scent"
			var C := EvoScent.C
			var f := sc.field
			var w := PackedFloat32Array()             # weight of each channel
			w.resize(C)
			if kind == "scent":
				if arg < 0:
					for e in N:
						w[e] = 1.0
				else:
					w[arg] = 1.0
			else:
				var p := world.pop
				if agent < 0 or agent >= p.count or p.state[agent] != EvoPopulation.ALIVE:
					note = "Inspect an alive agent to see what it smells"
				else:
					w[0] = 1.0
					w[EvoScent.ROT] = p.gene(agent, "scavenge")
			var out := PackedFloat32Array()
			out.resize(W * H)
			for c in W * H:
				var v := 0.0
				for k in C:
					v += f[c * C + k] * w[k]
				out[c] = v
			values = out
			_upload(values, Image.FORMAT_RF)
			_scale(values, 1, weights)
		"count":
			var s := world.soil                       # same cells as the soil
			_grid(s.W, s.H, s.cell)
			unit = ["mass", "animals", "mass"][arg]
			if gpu != null:
				values = gpu.density(arg, W, H, cell)
			else:
				values = _density(arg)
			_upload(values, Image.FORMAT_RF)
			_scale(values, 1, weights)
		"air":
			var g: RefCounted = world.link.view.gpu if world.link != null and world.link.ready(world) else null
			if g == null or g.vapour.is_empty():
				note = "The planet isn't ready"
				_mesh.visible = false
				return
			var v: PackedInt32Array = g.vapour
			_grid(world.land.N / g.AIR_CELL, world.land.N / g.AIR_CELL, world.size.x / (world.land.N / g.AIR_CELL))
			if arg == 2:
				unit = "°C"
				values.resize(W * H)
				var least := INF
				var most := -INF
				for c in W * H:
					values[c] = g.warm[c * g.WARM] * 0.001 - 273.15
					least = minf(least, values[c])
					most = maxf(most, values[c])
				_upload(values, Image.FORMAT_RF)
				min_value = floorf(least)
				max_value = maxf(ceilf(most), min_value + 1.0)
				_mat.set_shader_parameter("min_value", min_value)
				_mat.set_shader_parameter("mode", 0)
				_mat.set_shader_parameter("weights", weights)
				_mat.set_shader_parameter("max_value", max_value)
				_mesh.visible = true
				return
			unit = "% full, the 16 lowest tiles of air (a tile over 80 is cloud)" if arg == 0 else "units of rain per block in 100 steps"
			values.resize(W * H)
			for c in W * H:
				values[c] = 100.0 * v[c * 4] / maxi(v[c * 4 + 1], 1) if arg == 0 else v[c * 4 + 3] * 0.025
			_upload(values, Image.FORMAT_RF)
			_scale(values, 1, weights)
		"light", "canopy":                        # crowns per cell: the shader does the rest
			var lg := world.light
			_grid(lg.W, lg.H, lg.cell)
			values = gpu.light_total() if gpu != null else lg.total.duplicate()
			if values.size() != W * H:
				values.resize(W * H)
			_upload(values, Image.FORMAT_RF)
			_sky = world.soil.light
			_k = 1.0                             # (the grid holds darkness: light exp(-it))
			if kind == "light":
				mode = 1
				max_value = 1.0
				unit = "light, 0..1 (sky %.2f)" % _sky
			else:
				unit = "darkness over the ground (light there: exp(-it))"
				_scale(values, 1, weights)
	_mat.set_shader_parameter("mode", mode)
	_mat.set_shader_parameter("weights", weights)
	_mat.set_shader_parameter("max_value", max_value)
	_mat.set_shader_parameter("sky", _sky)
	_mat.set_shader_parameter("k", _k)
	_mesh.visible = true


## What counts in a whole column for this layer: x its units of slots 0-11, then 20-23.
func _of_whole(kind: String, arg: int) -> PackedFloat32Array:
	var of := PackedFloat32Array()
	of.resize(16)
	match kind:
		"earth":
			of = world.land.atoms_in(arg)
			var w: Vector4 = world.land.salt_atoms(arg)
			of.append_array([w.x, w.y, w.z, w.w])
		"dead":
			of[EvoPlanetChemistry.BODY if arg == 1 else EvoPlanetChemistry.STORE] = 1.0
		"carried":
			for s in 4:
				of[12 + s] = float(arg < 0 or arg == s)
	return of


## The planet's layers, of whole columns: from the obsidian to the water's surface.
func _whole(kind: String, arg: int) -> void:
	unit = {"earth": "atoms, all the way down", "dead": "units, all the way down" + (", on it, and dead bodies" if arg == 0 else ""), "carried": "units, all the way down"}[kind]
	var l: RefCounted = world.land
	var g: RefCounted = world.link.view.gpu if world.link != null and world.link.ready(world) else null
	if g != null and Time.get_ticks_msec() - _whole_at > 900:
		_whole_at = Time.get_ticks_msec()
		g.whole(func(b: PackedByteArray):
			if l == world.land:
				if l.whole.is_empty():
					_timer = 0.0
				l.whole = b)
	_mesh.visible = l != null and not l.whole.is_empty()
	if not _mesh.visible:
		return
	values = PackedFloat32Array([0.0])
	W = l.N
	H = l.N
	cell = world.size.x / l.N
	var of := _of_whole(kind, arg)
	var on := PackedByteArray()
	if kind == "dead" and arg == 0:
		on = _dead_on(l)
	else:
		on.resize(W * H * 4)
		on.fill(0)
	var top := 0.0
	if kind == "dead" and arg == 0 and _dead_top >= 0.0:
		top = _dead_top
	else:
		for k in range(0, W * H, 1 if kind == "dead" else 13):
			top = maxf(top, l.whole_at(k, of) + on[k * 4])
		_dead_top = top
	_place(Image.create_from_data(W, H * 9, false, Image.FORMAT_RGBA8, l.whole + on), world.size)
	_mat.set_shader_parameter("atoms", of.slice(0, 12))
	_mat.set_shader_parameter("salt_atoms", Vector4(of[12], of[13], of[14], of[15]))
	_mat.set_shader_parameter("weights", Vector4(1, 0, 0, 0))
	_max_seen = maxf(top, _max_seen * 0.97)
	max_value = maxf(_max_seen, 1.0)
	_mat.set_shader_parameter("mode", 4)
	_mat.set_shader_parameter("max_value", max_value)


## Element e in the ground's top block, with the water on it.
func _earth(e: int) -> void:
	unit = "atoms per block, with the water on it"
	var l: RefCounted = world.land
	_mesh.visible = l != null
	if l == null:
		return
	_blocks(l, l.over, l.carried, l.atoms_in(e), l.salt_atoms(e), l.most(e))      # (and what its water has dissolved)


## Dead matter in the ground's top block, lying on it and in dead bodies (0), or the humus in that block (1).
func _dead(which: int) -> void:
	unit = "units, " + ("in the top block, on it, and dead bodies" if which == 0 else "in the top block")
	var l: RefCounted = world.land
	_mesh.visible = l != null
	if l == null:
		return
	var of := PackedFloat32Array()                 # (one of each unit)
	of.resize(l.SLOTS)
	var slot := EvoPlanetChemistry.BODY if which == 1 else EvoPlanetChemistry.STORE
	of[slot] = 1.0
	var top := 0
	var on := PackedByteArray()
	if which == 0:
		W = l.N
		H = l.N
		cell = world.size.x / l.N
		on = _dead_on(l)
	if which == 0 and _dead_top >= 0.0:
		top = int(_dead_top)
	else:
		for k in l.N * l.N:
			top = maxi(top, l.units[l.place(k, slot)] + (on[k * 4] if which == 0 else 0))
		_dead_top = top
	_blocks(l, PackedByteArray(), on, of, Vector4(1, 0, 0, 0), top)


## Dead matter lying on each block and in dead bodies there, 4 bytes each: the first counts.
func _dead_on(l: RefCounted) -> PackedByteArray:
	var on: PackedByteArray = l.lying.duplicate()
	if on.is_empty():
		on.resize(l.N * l.N * 4)
		on.fill(0)
	var now := Time.get_ticks_msec()
	if now - _bodies_at > 2000 or _bodies_of != world or _bodies.size() != W * H:      # (every agent is read: not often)
		_bodies = world.engine.density(2, W, H, cell) if world.engine != null else _density(2)
		_bodies_at = now
		_bodies_of = world
		_dead_top = -1.0
		_bodies_in.clear()
		for k in _bodies.size():
			if _bodies[k] > 0.0:
				_bodies_in.append(k)
	for k in _bodies_in:                               # (however little: it shows)
		on[k * 4] = mini(on[k * 4] + ceili(_bodies[k]), 255)
	return on


## Draws, per block: its units x `of`, the water on it (`over`, 4 bytes each) x of[1], and 4 bytes more (`more`) x `of_more`.
func _blocks(l: RefCounted, over: PackedByteArray, more: PackedByteArray, of: PackedFloat32Array, of_more: Vector4, top: float) -> void:
	values = PackedFloat32Array([0.0])             # (value_at reads the terrain itself)
	var bytes: PackedByteArray = l.units.duplicate()
	var none := PackedByteArray()
	none.resize(l.N * l.N * 4)
	none.fill(0)
	for x in [over, more]:
		bytes.append_array(none if x.is_empty() else x)
	W = l.N
	H = l.N
	cell = world.size.x / l.N
	_place(Image.create_from_data(l.N, l.N * 5, false, Image.FORMAT_RGBA8, bytes), world.size)
	_mat.set_shader_parameter("atoms", of)
	_mat.set_shader_parameter("salt_atoms", of_more)
	_max_seen = maxf(top, _max_seen * 0.97)
	max_value = maxf(_max_seen, 1.0)
	_mat.set_shader_parameter("mode", 3)
	_mat.set_shader_parameter("max_value", max_value)


## What the water of the ground's top block, or on it, has dissolved.
func _carried(which: int) -> void:
	unit = "units per block, where it is wettest"
	var l: RefCounted = world.land
	_mesh.visible = l != null and not l.carried.is_empty()
	if not _mesh.visible:
		return
	values = PackedFloat32Array([0.0])
	W = l.N
	H = l.N
	cell = world.size.x / l.N
	_place(Image.create_from_data(l.N, l.N, false, Image.FORMAT_RGBA8, l.carried), world.size)
	var top := 0
	for k in range(0, l.N * l.N, 13):
		var v := 0
		for s in 4:
			if which < 0 or which == s:
				v += l.carried[k * 4 + s]
		top = maxi(top, v)
	_max_seen = maxf(top, _max_seen * 0.97)
	max_value = maxf(_max_seen, 1.0)
	_mat.set_shader_parameter("mode", 0)
	_mat.set_shader_parameter("weights", Vector4.ONE * 255.0 if which < 0 else Vector4(int(which == 0), int(which == 1), int(which == 2), int(which == 3)) * 255.0)
	_mat.set_shader_parameter("max_value", max_value)


## Plants' mass (what 0), animals (1), corpses' mass (2) per cell, from the population.
func _density(what: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(W * H)
	var p := world.pop
	var state := p.state
	var tier := p.tier
	var pos := p.pos
	var biomass := p.biomass
	var inv := 1.0 / cell
	for i in p.count:
		var st := state[i]
		var hit := false
		match what:
			0: hit = st == EvoPopulation.ALIVE and tier[i] == 0
			1: hit = st == EvoPopulation.ALIVE and tier[i] == 1
			2: hit = st == EvoPopulation.CORPSE
		if not hit:
			continue
		var q := pos[i]
		var c := clampi(int(q.x * inv), 0, W - 1) + W * clampi(int(q.z * inv), 0, H - 1)
		out[c] += 1.0 if what == 1 else biomass[i]
	return out


## Scale: the largest value (stride n per cell, weighted), falling slowly so it doesn't
## flicker. Looks at ~20000 cells at most (a sample is enough for a colour scale).
func _scale(v: PackedFloat32Array, n: int, wt: Vector4) -> void:
	var cells := v.size() / n
	var step := maxi(cells / 20000, 1)
	var top := 0.0
	for c in range(0, cells, step):
		var x := 0.0
		if n == 1:
			x = v[c]
		else:
			for e in mini(n, 4):
				x += v[c * n + e] * wt[e]
		top = maxf(top, x)
	_max_seen = maxf(top, _max_seen * 0.97)
	max_value = maxf(_max_seen, 1e-4)


func _grid(w: int, h: int, c: float) -> void:
	W = w
	H = h
	cell = c


## The values as a texture (as they are: no loop per pixel), and the ground plane under it.
func _upload(v: PackedFloat32Array, format: int) -> void:
	_place(Image.create_from_data(W, H, false, format, v.to_byte_array()), Vector2(W, H) * cell)


## This picture on the ground, `over` m from its corner.
func _place(img: Image, over: Vector2) -> void:
	var l: RefCounted = world.land
	_mat.set_shader_parameter("land_on", l != null)
	if l != null:
		_mat.set_shader_parameter("slope", Land.slope)
		_mat.set_shader_parameter("land_tex", l.height_tex())
		_mat.set_shader_parameter("land_span", world.size)
		_mat.set_shader_parameter("land_blocks", not l.planet.is_empty())
	var key := "%s %d %s %s" % [img.get_size(), img.get_format(), over, l != null]
	if key != _tex_key:
		_tex_key = key
		_tex = ImageTexture.create_from_image(img)
		_mat.set_shader_parameter("tex", _tex)
		_mat.set_shader_parameter("cells", Vector2(W, H))
		var plane := PlaneMesh.new()
		plane.size = over
		if l != null:                             # (it follows the ground)
			plane.subdivide_width = l.N - 1
			plane.subdivide_depth = l.N - 1
			_mesh.custom_aabb = AABB(Vector3(-plane.size.x * 0.5, l.LOWEST, -plane.size.y * 0.5),
					Vector3(plane.size.x, l.TOP, plane.size.y))
		else:
			_mesh.custom_aabb = AABB()
		_mesh.mesh = plane
		_mesh.position = Vector3(over.x * 0.5, 0.03, over.y * 0.5)
	else:
		_tex.update(img)

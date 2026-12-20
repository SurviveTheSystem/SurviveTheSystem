class_name EvoView
extends Node3D
## Draws one world: one instance per agent, sized by its body, coloured by its composition
## (the colours of its elements), corpses grey. Each agent is one quad facing the camera
## (billboard), drawn as a shaded disc (or a square): 2 triangles each, so hundreds of
## thousands stay cheap. Options (Settings > Rendering): billboard upright (turns around Y
## only), round or square, lit or flat colours, size, which layers show.
##
## Plants as "stem + crown" (plant_shape 1): two shapes per plant, from the same instances:
## its stem (an upright square, as wide as its stem, stem_width at least, as tall as its
## stem; none if it has none) and its crown, its body, drawn as bodies are (the billboard,
## round or square of the settings), as wide as its crown x crown_scale, from its stem's top
## to its own top. Animals stay one shape.
## Plants as "stem + crown, panels" (plant_shape 2): the crown as a cylinder seen from two
## sides, two panels: an upright rectangle (as wide as the crown, as tall; it turns around Y
## to face the camera) and a flat disc lying at the crown's top (its width).
## The instance's basis carries the stem: its width in column 0's y, its height in column
## 2's y (the GPU's k_draw writes the same).
##
## Two layers, for speed with many plants:
##   movers            redrawn every frame (few)
##   plants + corpses  redrawn every `still_every` seconds (they don't move), in CHUNKS
##                     parts by slot (one part at a time: no big spike on one frame)

const CHUNKS := 4

@export var runner: EvoRunner
@export var still_every := 0.5

## Rendering options (Settings > Rendering)
var billboard_y := false:                      # upright: turns around Y only (else faces the camera)
	set(v):
		billboard_y = v
		_param("y_billboard", v)
var round_shape := true:                       # a shaded disc (else a square: a little cheaper)
	set(v):
		round_shape = v
		_param("round_shape", v)
var lit := true:                               # lit by the sun (else flat colours)
	set(v):
		lit = v
		_param("lit", v)
var size_scale := 1.0:                         # drawn size x this (the bodies don't change)
	set(v):
		size_scale = v
		_param("size_scale", v)
var outline := 1.5:                            # dark border, in pixels (0: none): tells close ones apart
	set(v):
		outline = v
		_param("outline", v)
var plant_shape := 0:                          # plants: 0 one shape (as animals), 1 stem + crown, 2 stem + crown as two panels
	set(v):
		plant_shape = v
		_apply_plant_shape()
var stem_width := 0.05:                        # stem + crown: the least width a core is drawn (m)
	set(v):
		stem_width = v
		_param("stem_width", v)
var crown_scale := 1.0:                        # stem + crown: the crown disc's width x this
	set(v):
		crown_scale = v
		_param("crown_scale", v)
## Colour by a gene instead of the body's elements: its index (-1: elements), its range,
## log scale or not. Gold = low, blue = high (as the strategy map). set_color_gene().
var color_gene := -1
var color_lo := 0.0
var color_hi := 1.0
var color_log := false
## Colour by species or by genetic group (set_color_scheme): 0 none (elements, or the gene
## above), 1 species, 2 genetic groups. _scheme: what it needs; draw_table: the same for the GPU.
var color_mode := 0
var _scheme := {}
var draw_table := PackedFloat32Array()
var show_movers := true:
	set(v):
		show_movers = v
		_movers.visible = v
var show_still := true:                        # plants and corpses
	set(v):
		show_still = v
		for mmi in _still:
			mmi.visible = v
		_apply_plant_shape()

var world: EvoWorld = null:
	set(v):
		world = v
		_redraw_all = true                         # a new world: redraw every plant now

const SHADER := """
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

uniform bool y_billboard = false;
uniform bool round_shape = true;
uniform bool lit = true;
uniform float size_scale = 1.0;
uniform float outline = 1.5;
uniform int shape_mode = 0;                    // 0 one shape, 1 stem, 2 crown, 3 crown's flat top (EvoView.plant_shape)
uniform bool panels = false;                   // crown (2): an upright rectangle (plant_shape 2)
uniform float stem_width = 0.05;
uniform float crown_scale = 1.0;

void vertex() {
	// The instance's size (its scale) and place; the quad turned to the camera
	vec3 sc = vec3(MODEL_MATRIX[0].x, MODEL_MATRIX[1].y, MODEL_MATRIX[2].z) * size_scale;
	float core_w = MODEL_MATRIX[0].y;
	float core_h = MODEL_MATRIX[2].y;
	float top = MODEL_MATRIX[1].y;
	vec4 origin = MODEL_MATRIX[3];
	float ground = origin.y - 0.5 * top;
	mat4 basis;
	mat4 upright = mat4(vec4(normalize(cross(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[2].xyz)), 0.0),
			vec4(0.0, 1.0, 0.0, 0.0),
			vec4(normalize(cross(INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))), 0.0), origin);
	if (shape_mode == 1) {                        // core: upright, from the ground to its top
		basis = upright;
		origin.y = ground + 0.5 * core_h;
		basis[3] = origin;
		float cw = max(core_w, stem_width);
		sc = vec3(cw, max(core_h, 0.01), cw);
	} else if (shape_mode == 2) {                 // crown (its body): on its stem, drawn as bodies are
		float dc = sc.x * crown_scale;
		float chh = max(top - core_h, 0.05);
		origin.y = ground + core_h + 0.5 * chh;
		basis = (y_billboard || panels) ? upright : mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], origin);
		basis[3] = origin;
		sc = vec3(dc, chh * size_scale * crown_scale, dc);
	} else if (shape_mode == 3) {                 // the crown's flat top: a disc lying at its top
		float dc = sc.x * crown_scale;
		origin.y = ground + core_h + max(top - core_h, 0.05) * size_scale * crown_scale;
		basis = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 0.0, -1.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), origin);
		sc = vec3(dc, dc, 1.0);
	} else if (y_billboard) {
		basis = upright;
	} else {
		basis = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], origin);
	}
	MODELVIEW_MATRIX = VIEW_MATRIX * basis * mat4(vec4(sc.x, 0.0, 0.0, 0.0), vec4(0.0, sc.y, 0.0, 0.0),
			vec4(0.0, 0.0, sc.z, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	vec2 d = UV * 2.0 - 1.0;
	float r2 = dot(d, d);
	bool rnd = shape_mode == 3 || (shape_mode != 1 && !(shape_mode == 2 && panels) && round_shape);   // (stems, panels: square; tops: round)
	if (rnd && r2 > 1.0) {
		discard;
	}
	// A disc shaded like a ball (its normal bends towards the rim), a darker rim
	vec3 n = rnd ? vec3(d.x, -d.y, sqrt(max(1.0 - r2, 0.0))) : vec3(0.0, 0.0, 1.0);
	vec3 col = COLOR.rgb * (rnd ? 1.0 - 0.3 * smoothstep(0.75, 1.0, r2) : 1.0);
	// A dark border `outline` pixels wide (whatever the size on screen): neighbours and
	// shapes in front of others stay apart
	if (outline > 0.0) {
		float px;
		if (rnd) {
			float r = sqrt(r2);
			px = (1.0 - r) / max(fwidth(r), 1e-5);
		} else {
			px = min((1.0 - abs(d.x)) / max(fwidth(d.x), 1e-5), (1.0 - abs(d.y)) / max(fwidth(d.y), 1e-5));
		}
		col *= 1.0 - 0.75 * (1.0 - smoothstep(outline - 0.5, outline + 0.5, px));
	}
	NORMAL = normalize(n);
	ROUGHNESS = 0.9;
	SPECULAR = 0.2;
	if (lit) {
		ALBEDO = col;
	} else {
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
		EMISSION = col * (rnd ? 0.7 + 0.3 * n.z : 1.0);
	}
}
"""

var _mat := ShaderMaterial.new()
var _stem_mat := ShaderMaterial.new()          # stem + crown: the plants' stems
var _crown_mat := ShaderMaterial.new()         # ... and their crowns
var _movers := MultiMeshInstance3D.new()
var _still: Array[MultiMeshInstance3D] = []
var _crowns: Array[MultiMeshInstance3D] = []   # stem + crown: the same plants again, as crowns
var _lid_mat := ShaderMaterial.new()           # stem + crown as panels: the crowns' flat tops
var _lids: Array[MultiMeshInstance3D] = []     # ... the same plants a third time
var _buf := PackedFloat32Array()
var _still_timer := 0.0
var _chunk := 0                                # plants: the next part to redraw
var _redraw_all := true
## Perturbations: a ring on the ground where each one happened (EvoWorld.event_log),
## fading over FLASH seconds of world time (the whole world: its edge).
const FLASH := 3.0
var _flash := MeshInstance3D.new()
var _flash_mesh := ImmediateMesh.new()


func _init() -> void:
	var sh := Shader.new()
	sh.code = SHADER
	_mat.shader = sh
	_stem_mat.shader = sh
	_stem_mat.set_shader_parameter("shape_mode", 1)
	_crown_mat.shader = sh
	_crown_mat.set_shader_parameter("shape_mode", 2)
	_lid_mat.shader = sh
	_lid_mat.set_shader_parameter("shape_mode", 3)


## A shader setting for every shape.
func _param(name: String, v: Variant) -> void:
	for m in [_mat, _stem_mat, _crown_mat, _lid_mat]:
		m.set_shader_parameter(name, v)


## Plants as one shape, or as stem + crown: the plants' layer drawn as stems, and again
## (the same instances) as crowns.
func _apply_plant_shape() -> void:
	var two := plant_shape >= 1
	_crown_mat.set_shader_parameter("panels", plant_shape == 2)
	for k in _still.size():
		_still[k].material_override = _stem_mat if two else null
		_crowns[k].visible = two and show_still
		_lids[k].visible = plant_shape == 2 and show_still


func _ready() -> void:
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE
	mesh.material = _mat
	var all: Array[MultiMeshInstance3D] = [_movers]
	for k in CHUNKS:
		var mmi := MultiMeshInstance3D.new()
		_still.append(mmi)
		all.append(mmi)
	for mmi in all:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
	for k in CHUNKS:                              # (sharing the plants' instances)
		var c := MultiMeshInstance3D.new()
		c.multimesh = _still[k].multimesh
		c.material_override = _crown_mat
		c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_crowns.append(c)
		add_child(c)
		var l := MultiMeshInstance3D.new()
		l.multimesh = _still[k].multimesh
		l.material_override = _lid_mat
		l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_lids.append(l)
		add_child(l)
	_apply_plant_shape()
	var fm := StandardMaterial3D.new()
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.vertex_color_use_as_albedo = true
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.no_depth_test = true
	_flash.mesh = _flash_mesh
	_flash.material_override = fm
	_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_flash)


## Colours every agent by gene `k` over [lo, hi] (log scale or not); k = -1: back to the
## colours of their elements. Redraws every plant at once.
## Every plant redrawn on the next frame (after a place or erase: shown at once, paused too).
func redraw_now() -> void:
	_redraw_all = true


## By species: {"colours": {lineage: colour index}} (64 lineages at most)
## (index into palette; -1 or missing: grey). By genetic group: {"genes": gene indices, "log":
## [bool], "span": [float], "centres": [PackedFloat32Array, scaled values], "colours": [index per
## group]}: each plant takes its nearest centre's colour (largest gene gap). mode 0: off.
func set_color_scheme(mode: int, scheme := {}, palette: Array = []) -> void:
	color_mode = mode
	_scheme = scheme
	_scheme["palette"] = palette
	if mode != 0:
		color_gene = -1
	draw_table = PackedFloat32Array()
	draw_table.resize(4912)
	if mode == 1:
		var cs: Dictionary = scheme.get("colours", {})   # (pairs: lineage, colour; 64 at most)
		var k := 0
		for ln in cs:
			if k >= 64:
				break
			draw_table[808 + 2 * k] = ln
			draw_table[809 + 2 * k] = cs[ln]
			k += 1
		draw_table[1] = k
	elif mode == 3:
		if world != null and world.engine != null:
			world.engine.set_clade_codes(scheme.get("codes", PackedFloat32Array()))
	elif mode == 2:
		var genes: Array = scheme["genes"]
		var cen: Array = scheme["centres"]
		draw_table[0] = mini(cen.size(), 40)
		draw_table[2] = mini(genes.size(), 17)
		for g in mini(genes.size(), 17):
			draw_table[4 + g] = genes[g]
			draw_table[24 + g] = 1.0 if scheme["log"][g] else 0.0
			draw_table[44 + g] = scheme["span"][g]
		for q in mini(cen.size(), 40):
			draw_table[64 + q] = scheme["colours"][q]
			for g in mini(genes.size(), 17):
				draw_table[104 + q * 17 + g] = cen[q][g]
	for k in mini(palette.size(), 7):
		draw_table[784 + k * 3] = palette[k].r
		draw_table[784 + k * 3 + 1] = palette[k].g
		draw_table[784 + k * 3 + 2] = palette[k].b
	if world != null and world.engine != null:
		world.engine.set_draw_table(draw_table)
	_redraw_all = true


## The colour of agent i by species or genetic group (CPU; as the GPU's dt_color).
func _scheme_color(i: int, gen: PackedFloat32Array, G: int) -> Color:
	var pal: Array = _scheme.get("palette", [])
	var k := -1
	if color_mode == 3:
		var codes: PackedFloat32Array = _scheme.get("codes", PackedFloat32Array())
		var c := world.pop.clade[i]
		return clade_colour(codes[c] if c >= 0 and c < codes.size() else -1.0)
	if color_mode == 1:
		k = _scheme.get("colours", {}).get(world.pop.lineage[i], -1)
	else:
		var genes: Array = _scheme["genes"]
		var cen: Array = _scheme["centres"]
		var bd := INF
		var best := -1
		for q in cen.size():
			var d := 0.0
			var c: PackedFloat32Array = cen[q]
			for g in genes.size():
				var v := gen[i * G + int(genes[g])]
				var x: float = (log(maxf(v, 1e-4)) if _scheme["log"][g] else v) / _scheme["span"][g]
				d = maxf(d, absf(x - c[g]))
			if d < bd:
				bd = d
				best = q
		k = int(_scheme["colours"][best]) if best >= 0 else -1
	return pal[k % pal.size()] if k >= 0 and not pal.is_empty() else Color(0.6, 0.6, 0.6)


## Colour of clade code c (-1: grey): a hue per code, always the same (the GPU's clade_colour).
static func clade_colour(c: float) -> Color:
	if c < 0.0:
		return Color(0.6, 0.6, 0.6)
	var h := fposmod(c * 0.618034, 1.0)
	var k := Vector3(h + 1.0, h + 2.0 / 3.0, h + 1.0 / 3.0)
	var r := Vector3()
	for j in 3:
		r[j] = clampf(absf(fposmod(k[j], 1.0) * 6.0 - 3.0) - 1.0, 0.0, 1.0)
	r = 0.9 * (Vector3.ONE.lerp(r, 0.65))
	return Color(r.x, r.y, r.z)


func set_color_gene(k: int, lo := 0.0, hi := 1.0, use_log := false) -> void:
	if k >= 0:
		color_mode = 0
	color_gene = k
	color_lo = maxf(lo, 1e-6) if use_log else lo
	color_hi = hi
	color_log = use_log
	_redraw_all = true


func _process(delta: float) -> void:
	if world == null:
		_movers.multimesh.visible_instance_count = 0
		for mmi in _still:
			mmi.multimesh.visible_instance_count = 0
		return
	if runner != null:
		runner.sync()                             # the worlds' steps are done: safe to read
	_draw_flash()
	# Plants: one part every still_every / CHUNKS seconds (every part on a new world)
	var parts := PackedInt32Array()
	if _redraw_all:
		_redraw_all = false
		_still_timer = still_every / CHUNKS
		for k in CHUNKS:
			parts.append(k)
	else:
		_still_timer -= delta
		if _still_timer <= 0.0:
			_still_timer = still_every / CHUNKS
			parts.append(_chunk)
			_chunk = (_chunk + 1) % CHUNKS
	var gpu := world.engine
	if gpu != null:                               # GPU engine: it writes the instances
		gpu.draw_color = Vector3(float(color_gene) if color_mode == 0 else -1.0 - color_mode,
				-color_lo if color_log else color_lo, color_hi)
		if color_mode != 0 and gpu._draw_table != draw_table:
			gpu.set_draw_table(draw_table)        # (a new engine: the table again)
		if color_mode == 3 and gpu._clade_codes != _scheme.get("codes", PackedFloat32Array()):
			gpu.set_clade_codes(_scheme.get("codes", PackedFloat32Array()))
		if show_movers:
			_upload(_movers.multimesh, gpu.movers_buffer())
		for k in parts:
			if show_still:
				_upload(_still[k].multimesh, gpu.still_buffer(k))
		if not parts.is_empty():
			gpu.want_still(_chunk)                # the next part: made during the next steps
		return
	var p := world.pop
	if show_movers:
		_fill(_movers.multimesh, p, p.movers, p.movers.size(), -1)
	if show_still:
		for k in parts:
			_fill(_still[k].multimesh, p, PackedInt32Array(), -1, k)


## Rings where the recent perturbations happened (fading).
func _draw_flash() -> void:
	_flash_mesh.clear_surfaces()
	var rings := []
	for e: Array in world.event_log:
		var age: float = world.time - float(e[2])
		if age >= 0.0 and age < FLASH:
			rings.append([e[0], float(e[1]), 1.0 - age / FLASH])
	if rings.is_empty():
		return
	_flash_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for r in rings:
		var col := Color(1.0, 0.35, 0.2, 0.9 * r[2])
		_flash_mesh.surface_set_color(col)
		var c: Vector3 = r[0]
		var rad: float = r[1]
		var pts := PackedVector3Array()
		if rad <= 0.0:                            # the whole world: its edge
			var sx := world.size.x
			var sz := world.size.y
			pts = [Vector3(0, 0.05, 0), Vector3(sx, 0.05, 0), Vector3(sx, 0.05, sz), Vector3(0, 0.05, sz)]
		else:
			for k in 48:
				var a := TAU * k / 48.0
				pts.append(Vector3(c.x + cos(a) * rad, 0.05, c.z + sin(a) * rad))
		for k in pts.size():                      # (3 rings, a little apart: a thicker line)
			for o in [0.0, 0.15, 0.3]:
				var a: Vector3 = pts[k]
				var b: Vector3 = pts[(k + 1) % pts.size()]
				var ca: Vector3 = (a - c).normalized() * o if rad > 0.0 else Vector3.ZERO
				var cb: Vector3 = (b - c).normalized() * o if rad > 0.0 else Vector3.ZERO
				_flash_mesh.surface_set_color(col)
				_flash_mesh.surface_add_vertex(a + ca)
				_flash_mesh.surface_set_color(col)
				_flash_mesh.surface_add_vertex(b + cb)
	_flash_mesh.surface_end()


## A multimesh from an instance buffer made on the GPU ([data, how many]).
func _upload(mm: MultiMesh, got: Array) -> void:
	var data: PackedFloat32Array = got[0]
	var n: int = got[1]
	if mm.instance_count < n or mm.instance_count > maxi(n * 4, 256):
		mm.instance_count = maxi(n * 3 / 2, 64)
	data.resize(mm.instance_count * 16)
	mm.buffer = data
	mm.visible_instance_count = n


## Writes the instances: the slots in `list` (its first n), or with n = -1 every plant and
## corpse of part `chunk` (slots chunk, chunk + CHUNKS...).
func _fill(mm: MultiMesh, p: EvoPopulation, list: PackedInt32Array, n: int, chunk: int) -> void:
	var N := EvoRegistry.ELEMENTS
	var state := p.state
	var tier := p.tier
	var pos := p.pos
	var size := p.size
	var gen := p.genome
	var G := p.genes
	var photo_i := EvoRegistry.index_of("photo")
	var elem := p.elem
	var biomass := p.biomass
	var colors: Array = EvoRegistry.ELEMENT_COLORS
	var total := (p.count + CHUNKS - 1) / CHUNKS if n < 0 else n
	if mm.instance_count < total:
		mm.instance_count = maxi(total * 3 / 2, 64)  # some room to grow
	if _buf.size() < mm.instance_count * 16:
		_buf.resize(mm.instance_count * 16)
	var shown := 0
	for k in total:
		var i := (k * CHUNKS + chunk) if n < 0 else list[k]
		if i >= p.count:
			break
		var st := state[i]
		if st == EvoPopulation.FREE:
			continue
		if n < 0 and st == EvoPopulation.ALIVE and tier[i] != 0:
			continue                              # (movers: the other layer)
		var s := maxf(size[i], 0.15)
		var sw := s                               # width, height: a plant's shape, alive or
		var sh := s                               # dead (EvoLight.body: crown width, top)
		var cw := 0.0                             # its core: width, height
		var ch := 0.0
		if gen[i * G + photo_i] > 0.05:
			var bd := EvoLight.body(gen, i * G, size[i], world.light.stem, world.light.lme)
			sw = maxf(2.0 * bd.z, 0.15)
			sh = maxf(bd.w, 0.15)
			cw = bd.x
			ch = bd.y
		var q := pos[i]
		var o := shown * 16
		# Basis scaled (rows of a 3x4 transform), position lifted by half the height
		_buf[o] = sw; _buf[o + 1] = 0.0; _buf[o + 2] = 0.0; _buf[o + 3] = q.x
		_buf[o + 4] = cw; _buf[o + 5] = sh; _buf[o + 6] = ch; _buf[o + 7] = q.y + sh * 0.5
		_buf[o + 8] = 0.0; _buf[o + 9] = 0.0; _buf[o + 10] = sw; _buf[o + 11] = q.z
		var r := 0.45
		var g := 0.45
		var b := 0.45
		if st == EvoPopulation.ALIVE:
			r = 0.0
			g = 0.0
			b = 0.0
			var m := maxf(biomass[i], 1e-6)
			for e in N:
				var f := elem[i * N + e] / m
				var c: Color = colors[e]
				r += c.r * f
				g += c.g * f
				b += c.b * f
		if st == EvoPopulation.ALIVE and color_mode != 0:   # by species or genetic group
			var c := _scheme_color(i, gen, G)
			r = c.r
			g = c.g
			b = c.b
		elif st == EvoPopulation.ALIVE and color_gene >= 0:   # by a gene (as the GPU's k_draw)
			var v := clampf(gen[i * G + color_gene], color_lo, color_hi)
			var f := (log(v) - log(color_lo)) / maxf(log(color_hi) - log(color_lo), 1e-6) if color_log 					else (v - color_lo) / maxf(color_hi - color_lo, 1e-6)
			var c := Color(1.0, 0.8, 0.25).lerp(Color(0.35, 0.55, 1.0), f)
			r = c.r
			g = c.g
			b = c.b
		_buf[o + 12] = r; _buf[o + 13] = g; _buf[o + 14] = b; _buf[o + 15] = 1.0
		shown += 1
	# The buffer given must be exactly instance_count * 16 long (_buf is shared scratch)
	var need := mm.instance_count * 16
	mm.buffer = _buf if _buf.size() == need else _buf.slice(0, need)
	mm.visible_instance_count = shown

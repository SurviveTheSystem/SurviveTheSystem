class_name EvoView
extends Node3D
## Draws one world: one instance per agent, sized by its body, coloured by its composition
## (the colours of its elements), corpses grey. Each agent is one quad facing the camera
## (billboard), drawn as a shaded disc (or a square): 2 triangles each, so hundreds of
## thousands stay cheap. Options (Settings > Rendering): billboard upright (turns around Y
## only), round or square, lit or flat colours, size, which layers show.
##
## Shapes (Settings > Rendering): a sphere (a disc shaded like a ball), a square, or for plants
## "top + body" (plant_shape 1): shapes from the same instances, drawn as the world's rules
## make plants solid (EvoLight.solid_hit): its body, its core (an upright square from the
## ground to its top, turning around Y to face the camera, core_share x its crown's width, at
## least size_step; x body_scale; with core_share 0: its crown's width x body_scale), its top
## (a flat disc lying on it, its crown's width x top_scale) and, with top_thickness > 0, the
## solid top of its crown under that disc (an upright square, as wide as the disc,
## top_thickness high). Animals stay spheres then.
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
var plant_shape := 0:                          # plants: 0 one shape (sphere or square, as animals), 1 top + body
	set(v):
		plant_shape = clampi(v, 0, 1)
		_apply_plant_shape()
var body_scale := 1.0:                         # top + body: the body square's width x this (its height stays)
	set(v):
		body_scale = v
		_param("body_scale", v)
var top_scale := 1.0:                          # top + body: the top disc's width x this
	set(v):
		top_scale = v
		_param("top_scale", v)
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
uniform int shape_mode = 0;                    // 0 one shape, 2 body (an upright square), 3 its top (a flat disc), 4 its solid top (EvoView.plant_shape)
uniform float body_scale = 1.0;
uniform float top_scale = 1.0;
uniform float core_share = 0.0;                // the world's rules (EvoLight.solid_hit)
uniform float core_min = 0.0;
uniform float top_thickness = 0.0;

void vertex() {
	// The instance's size (its scale) and place; the quad turned to the camera
	vec3 sc = vec3(MODEL_MATRIX[0].x, MODEL_MATRIX[1].y, MODEL_MATRIX[2].z) * size_scale;
	float top = MODEL_MATRIX[1].y;
	vec4 origin = MODEL_MATRIX[3];
	float ground = origin.y - 0.5 * top;
	mat4 basis;
	mat4 upright = mat4(vec4(normalize(cross(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[2].xyz)), 0.0),
			vec4(0.0, 1.0, 0.0, 0.0),
			vec4(normalize(cross(INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))), 0.0), origin);
	float bh = max(top, 0.05) * size_scale;        // top + body: the body's drawn height (its real height)
	if (shape_mode == 2) {                        // body: an upright square from the ground, as wide and tall as it
		float r = 0.5 * sc.x;                     // (its crown's radius)
		float bw = (core_share > 0.0 ? 2.0 * max(core_share * r, min(core_min * 0.5 * size_scale, r)) : sc.x) * body_scale;
		origin.y = ground + 0.5 * bh;
		basis = upright;
		basis[3] = origin;
		sc = vec3(bw, bh, bw);
	} else if (shape_mode == 3) {                 // its top: a flat disc lying on the body's top
		float dc = sc.x * top_scale;
		origin.y = ground + bh + 0.01;
		basis = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 0.0, -1.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), origin);
		sc = vec3(dc, dc, 1.0);
	} else if (shape_mode == 4) {                 // its solid top: an upright square under the disc
		float th = min(top_thickness * size_scale, bh);
		origin.y = ground + bh - 0.5 * th;
		basis = upright;
		basis[3] = origin;
		sc = vec3(sc.x * top_scale, th, 1.0);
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
	bool rnd = shape_mode == 3 || (shape_mode == 0 && round_shape);   // (bodies: square; tops: round)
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
var _body_mat := ShaderMaterial.new()          # top + body: the plants' bodies
var _movers := MultiMeshInstance3D.new()
var _still: Array[MultiMeshInstance3D] = []
var _lid_mat := ShaderMaterial.new()           # top + body: their tops
var _lids: Array[MultiMeshInstance3D] = []     # ... the same plants again, as tops
var _slab_mat := ShaderMaterial.new()          # top + body: their solid tops (rule top_thickness)
var _slabs: Array[MultiMeshInstance3D] = []    # ... and again, as solid tops
var _solid := Vector3(-1.0, -1.0, -1.0)        # the world's core_share, size_step, top_thickness drawn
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
	_body_mat.shader = sh
	_body_mat.set_shader_parameter("shape_mode", 2)
	_lid_mat.shader = sh
	_lid_mat.set_shader_parameter("shape_mode", 3)
	_slab_mat.shader = sh
	_slab_mat.set_shader_parameter("shape_mode", 4)


## A shader setting for every shape.
func _param(name: String, v: Variant) -> void:
	for m in [_mat, _body_mat, _lid_mat, _slab_mat]:
		m.set_shader_parameter(name, v)


## Plants as one shape, or as top + body: the plants' layer drawn as bodies, and again
## (the same instances) as tops. (Corpses in that layer too: drawn the same way.)
func _apply_plant_shape() -> void:
	var two := plant_shape == 1
	for k in _still.size():
		_still[k].material_override = _body_mat if two else null
		_lids[k].visible = two and show_still
		_slabs[k].visible = two and show_still and _solid.z > 0.0


## The world's rules of solid parts (core_share, size_step: the least core, top_thickness).
func _sync_solid() -> void:
	var r := world.rules
	var v := Vector3(float(r.get("core_share", 0.2)), float(r.get("size_step", 0.25)),
			float(r.get("top_thickness", 0.5)))
	if float(r.get("exclusion", 0.0)) > 0.5:
		v = Vector3.ZERO                          # (exclusion 1: the whole crown is solid)
	if v == _solid:
		return
	_solid = v
	_param("core_share", v.x)
	_param("core_min", v.y)
	_param("top_thickness", v.z)
	_apply_plant_shape()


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
		var l := MultiMeshInstance3D.new()
		l.multimesh = _still[k].multimesh
		l.material_override = _lid_mat
		l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_lids.append(l)
		add_child(l)
		var sl := MultiMeshInstance3D.new()
		sl.multimesh = _still[k].multimesh
		sl.material_override = _slab_mat
		sl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_slabs.append(sl)
		add_child(sl)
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
				var v := world.trait_of(i, int(genes[g]), EvoWorld.ana_stage)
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
	_sync_solid()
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
		if n < 0 and st == EvoPopulation.ALIVE and tier[i] == 1:
			continue                              # (movers: the other layer)
		var s := maxf(size[i], 0.15)
		var sw := s                               # width, height: a plant's shape, alive or
		var sh := s                               # dead (EvoLight.body: crown width, top)
		var cw := 0.0                             # its core: width, height
		var ch := 0.0
		if gen[i * G + photo_i] > 0.05:
			var bd := EvoLight.body(gen, i * G, size[i], world.light.lme)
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
			var m := 0.0                      # (all it holds, its stores too: its proportions)
			for e in N:
				m += elem[i * N + e]
			m = maxf(m, 1e-6)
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
			var v := clampf(world.trait_of(i, color_gene, EvoWorld.ana_stage), color_lo, color_hi)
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

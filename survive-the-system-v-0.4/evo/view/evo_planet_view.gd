extends Node3D
## The 3D planet as the map of the main scene: draws the blocks (EvoBlocks) and runs their water,
## rock and air (EvoPlanetRulesGpu) for a terrain that asks for it (EvoLand.planet). It gives the terrain
## its heights, so all that stands on a terrain stands on the blocks. No life of its own there, and the
## world's life doesn't touch the blocks yet. With `alive`, simple plants of its own (the editor's test).

const Blocks := preload("res://evo/core/evo_blocks.gd")
const Land := preload("res://evo/core/evo_land.gd")
const Earths := preload("res://evo/core/evo_earths.gd")
const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const StuffGpu := preload("res://evo/gpu/evo_planet_rules_gpu.gd")
const Screen := preload("res://evo/ui/evo_living_planet_screen.gd")      # (its colours of blocks and water)
const Moment := preload("res://evo/core/evo_moment.gd")
const DRAWS := 6                               # cubes drawn again per frame, at most
const SHEETS := 4                              # of a cloud
const CLOUDS_AT := Blocks.HIGH - 4.0           # m: the lowest of them, near the top of the world (64 m)
const AT_SEA := 0.12                           # over water it rains only when the air is this much fuller (as AT_SEA of the planet's rules): so its clouds show later too
const NOWHERE := Vector3i(-1, -1, -1)
const AGAIN := 1500                            # ms: in the main scene a cube is drawn again no sooner (by hand: at once)...
const AT_ONCE := 3                             # ... and so many at the same time: the time is for the life on it
const LOOK := 1.0                              # seconds between two looks at what the ground holds

## A corner of a block of the ground: to the slope between its four blocks (EvoLand.SLOPE)
const RISE := """
	spot_on = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - here;
	if (slope > 0.0) {
		vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - here;
		vec2 c = round(w.xz);
		if (w.y > corner_ends(tops, c).x - 0.01) {
			VERTEX.y += (corner_mean(tops, c) - w.y) * slope;
			vec3 n = normalize(vec3(corner_mean(tops, c - vec2(1.0, 0.0)) - corner_mean(tops, c + vec2(1.0, 0.0)), 2.0,
					corner_mean(tops, c - vec2(0.0, 1.0)) - corner_mean(tops, c + vec2(0.0, 1.0))));
			NORMAL = normalize(mix(NORMAL, n, slope));
		}
	}
"""
## Dead matter lying on the ground: brown bits on its top, more of them the more lies there (1 unit: more than half covered)
const LITTER := """
		if (face.y > 0.5 && !ice) {
			ivec2 all_ = textureSize(tops, 0);
			ivec2 col = ((ivec2(floor(spot_on.xz)) % all_) + all_) % all_;
			if (abs(texelFetch(tops, col, 0).r - spot_on.y) < 0.6) {
				float cover = 1.0 - exp(-texelFetch(litter, col, 0).r * 255.0 / 1.2);
				vec2 bit = floor(spot_on.xz * 7.0);
				float bits = mix(cover, step(dot_(bit), cover), 1.0 - smoothstep(25.0, 80.0, -VERTEX.z));    // (far: their mean)
				c = mix(c, mix(vec3(0.27, 0.15, 0.06), vec3(0.45, 0.27, 0.11), dot_(bit + 71.0)), 0.85 * bits);
			}
		}
"""
const SKY := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;
uniform sampler2D air : filter_linear, repeat_enable, hint_default_black;      // per place of the air: how full, does it rain
uniform vec2 drift = vec2(0.0);                // how far the wind has carried them, m
uniform float tick = 0.0;
uniform float thick = 0.0;                     // 0: none (the sea is frozen, or boils)
uniform float wide = 256.0;
instance uniform float up = 0.0;               // this sheet's place in the cloud, 0..1
varying vec2 spot;
float hash(vec2 p) { p = mod(p, 64.0); return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
float noise(vec2 p) {
	vec2 c = floor(p), f = smoothstep(0.0, 1.0, fract(p));
	return mix(mix(hash(c), hash(c + vec2(1.0, 0.0)), f.x), mix(hash(c + vec2(0.0, 1.0)), hash(c + 1.0), f.x), f.y);
}
void vertex() { spot = UV * wide; }
void fragment() {
	vec2 full = textureLod(air, (floor(spot / 2.0) * 2.0 + 1.0) / wide, 0.0).rg;
	float c = max(smoothstep(0.75, 1.0, full.r) * 1.6, 0.75 * smoothstep(0.0, 0.25, full.g) + 0.5 * min(full.g, 1.0));      // (the cloud is the water in the air; where it rains there is always one. Over water: less AT_SEA)
	vec2 q = floor((spot - drift) / 2.0) * 0.25;                       // (blocks of 2 m, as the ground is in blocks)
	float puff = noise(q + tick * 0.01) * 0.65 + noise(q * 2.0 - tick * 0.02) * 0.35;
	float in_ = c * (0.6 + 0.8 * puff) - 0.15 - up * 1.1;
	if (in_ <= 0.0) discard;
	ALBEDO = mix(vec3(0.62, 0.67, 0.74), vec3(1.0), 0.35 + 0.65 * up) * mix(1.0, 0.6, clamp(full.g, 0.0, 1.0));      // (dark: it rains)
	ALPHA = clamp(in_ * 3.0, 0.0, 1.0) * 0.42 * thick;
}
"""

signal made                                    # a planet is ready (or can't be: error)

var land: RefCounted = null                    # the terrain it is for
var world: RefCounted = null                   # EvoBlocks, null: not ready
var gpu: RefCounted = null
var error := ""
var rate := 10.0                               # steps per second
var paused := false
var driven := false                             # a world's time runs it (EvoPlanetLink), not this
var alive := 0.0                               # part of the ground sown with simple plants, once made
var own_chemistry := false                     # made of its terrain's chemistry; off: always plain Earth
var stuff: RefCounted = null                   # EvoPlanetChemistry
var clouds := false:                           # drawn: where it rains
	set(v):
		clouds = v
		_sky.visible = v
var edited := 0                                # changes made by hand
var air_at := 0                                # the step of what gpu.air says

var _sky := Node3D.new()                        # the clouds: sheets, one above the other
var _puffs := ShaderMaterial.new()
var _ring := MeshInstance3D.new()              # the brush
var _from := {}                                # the moment it goes on from ({}: a new planet)
var _plants := MultiMeshInstance3D.new()
var _tile := MeshInstance3D.new()              # around the block looked at (mark)

var _mm: MultiMesh = null
var _mat := ShaderMaterial.new()
var _wet := ShaderMaterial.new()
var _rim := MeshInstance3D.new()               # the cut at the map's edges
var _drawn: Array[MeshInstance3D] = []         # per cube
var _litter: ImageTexture = null               # EvoLand.lying
var _seen := PackedInt32Array()                # per cube: the change last fetched
var _busy := {}                                # cubes being fetched or worked out
var _done: Array = []                          # [cube, faces, heights of its columns], from other threads
var _lock := Mutex.new()
var _jobs: Array = []
var _changed := PackedInt32Array()
var _behind := 0.0
var _wait := 0.0
var _near := Vector3.ZERO                      # where the brush worked, how wide, and until when that goes first (ms)
var _near_wide := 0.0
var _near_till := 0
var _moved := false                            # the ground's heights changed
var _moved_wait := 0.0
var _look := 0.0
static var style := 0                          # as EvoView.style: how the ground and the water look
var _slope := -1.0
var _style := 0
var _drawn_at := {}                            # cube -> when it was asked for last (ms)
var _thick := 0.0
var _air: ImageTexture = null                  # for the clouds
var _drift := Vector2.ZERO
var _drift_at := 0.0
var _task := -1
var _asked: RefCounted = null                  # the terrain being made
var _next := {}


func _ready() -> void:
	var sh := Shader.new()
	sh.code = Screen.COLOURS.replace("//SLOPE", "uniform sampler2D tops : filter_linear, repeat_enable;\nuniform sampler2D litter : filter_nearest, hint_default_black;\nuniform vec3 here = vec3(0.0);\nvarying vec3 spot_on;\n" + Land.SLOPE).replace("//RISE", RISE).replace("//LITTER", LITTER)
	_mat.shader = sh
	_mat.set_shader_parameter("shell_ink", Vector3(0.93, 0.91, 0.82))
	sh = Shader.new()
	sh.code = Screen.WATER
	_wet.shader = sh
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_rim.material_override = m
	add_child(_rim)
	m = StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	_plants.material_override = m
	_plants.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_plants)
	_puffs.shader = Shader.new()
	_puffs.shader.code = SKY
	for k in SHEETS:
		var s := MeshInstance3D.new()
		s.mesh = PlaneMesh.new()
		s.material_override = _puffs
		s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		s.set_instance_shader_parameter("up", k / float(SHEETS))
		_puffs.render_priority = 1
		_sky.add_child(s)
	_sky.visible = clouds
	add_child(_sky)
	_span(Blocks.WIDE)
	var r := StandardMaterial3D.new()
	r.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	r.vertex_color_use_as_albedo = true
	r.no_depth_test = true
	r.render_priority = 2
	_ring.material_override = r
	_ring.mesh = ImmediateMesh.new()
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ring)
	var b := BoxMesh.new()
	b.size = Vector3.ONE * 1.06
	r = StandardMaterial3D.new()
	r.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	r.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	r.albedo_color = Color(1.0, 0.9, 0.3, 0.55)
	r.no_depth_test = true
	r.render_priority = 3
	b.material = r
	_tile.mesh = b
	_tile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_tile.visible = false
	add_child(_tile)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	_stop()


## Draws it or not: it runs on.
func see(on: bool) -> void:
	for m in _drawn:
		m.layers = 1 if on else 0
	_sky.visible = clouds and on
	_plants.layers = 1 if on else 0


## All of it as it is now (EvoMoment saves it).
func moment() -> Dictionary:
	var d: Dictionary = gpu.keep()
	d.merge({"planet": land.planet.duplicate(true), "name": land.name, "sea": world.sea, "far": stuff.far, "sky": _sky.position.y})
	return d


## Goes on from a moment (EvoMoment.open).
func go_on(d: Dictionary) -> void:
	_from = d
	var l := Land.new(Moment.side(d))
	l.set_planet(1, 0.0)
	l.planet = d.planet.duplicate(true)
	l.name = d.name
	lay(l)


## The brush, on the planet as it is (see EvoPlanetRulesGpu.hand).
func hand(what: int, at_: Vector3, radius: float, much: float, slot := 0, mask := 0, level := 0.0) -> void:
	if gpu != null:
		edited += 1
		_near = at_
		_near_wide = radius + Blocks.CUBE * world.size
		_near_till = Time.get_ticks_msec() + 3000
		gpu.hand(what, at_, radius, much, slot, mask, level)


## A ring on the ground (radius 0: none).
func brush(at_: Vector3, radius: float, col := Color.WHITE) -> void:
	var m: ImmediateMesh = _ring.mesh
	m.clear_surfaces()
	if radius <= 0.0 or land == null:
		return
	m.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for k in 73:
		var q := at_ + Vector3(cos(k * TAU / 72.0), 0.0, sin(k * TAU / 72.0)) * radius
		q.y = land.heights[land.point_at(q.x - 0.5, q.z - 0.5, Vector2(land.size, land.size))] + 0.3
		m.surface_set_color(col)
		m.surface_add_vertex(q)
	m.surface_end()


## Block p stands out (NOWHERE: none).
func mark(p: Vector3i) -> void:
	_tile.visible = p != NOWHERE
	_tile.position = Vector3(p) + Vector3.ONE * 0.5


## The block a ray (m of the planet) shows where it meets the ground at `at_` (EvoLand.hit): a top, or the side of a step.
## If it meets water before: the water's top block there.
func block_at(from: Vector3, dir: Vector3, at_: Vector3) -> Vector3i:
	var way := dir.normalized()
	var far := (at_ - from).dot(way)
	var t0 := maxf((from.y - world.high) / maxf(-way.y, 1e-3), 0.0) if way.y < 0.0 else 0.0
	for k in ceili(minf(far - t0, 400.0) / 0.2):
		var w := from + way * (t0 + k * 0.2)
		var q := Vector2i(posmod(floori(w.x), world.n), posmod(floori(w.z), world.n))
		var g := int(land.heights[q.x + world.n * q.y]) - 1
		if w.y > g + 1.0:
			var deep := water_over(Vector3i(q.x, g, q.y))
			if deep > 0.05 and w.y <= g + 1.0 + deep:
				return Vector3i(q.x, mini(g + ceili(deep), world.high - 1), q.y)
	var p := at_ + dir.normalized() * 0.001
	var x := floorf(p.x)
	var z := floorf(p.z)
	var t := -INF                                  # (where the ray enters this column)
	if absf(dir.x) > 1e-6:
		t = maxf(t, ((x if dir.x > 0.0 else x + 1.0) - from.x) / dir.x)
	if absf(dir.z) > 1e-6:
		t = maxf(t, ((z if dir.z > 0.0 else z + 1.0) - from.z) / dir.z)
	var c := Vector2i(posmod(int(x), world.n), posmod(int(z), world.n))
	var top_: float = land.heights[c.x + world.n * c.y]
	var y := top_ - 1.0
	if t > -INF:
		y = minf(y, floorf(from.y + dir.y * t))
	return Vector3i(c.x, clampi(int(y), 0, world.high - 1), c.y)


## How deep the water over block p is, m. (As drawn.)
func water_over(p: Vector3i) -> float:
	var out := 0.0
	var w: int = world.cubes_n
	for y in range(p.y + 1, world.high):
		var a: PackedInt32Array = world.cubes[(p.x >> 4) + w * ((p.z >> 4) + w * (y >> 4))]
		var v := a[(p.x & 15) + 16 * ((p.z & 15) + 16 * (y & 15))]
		if v == 0:
			break
		out += (v >> 8 & 255) / float(Blocks.FULL)
	return out


func is_making() -> bool:
	return _task >= 0


## Shows the planet of terrain l, made first if it isn't this one.
func lay(l: RefCounted, moment_ := {}) -> void:
	if l == land or l == _asked or _task >= 0:     # (being made: asked again each frame, see the lab)
		return
	if not moment_.is_empty():
		_from = moment_
	_asked = l
	visible = false
	var out := {}
	_next = out
	var r: Dictionary = l.planet
	var own := own_chemistry
	var wide: int = l.N
	var share: float = l.share()
	var past := _from
	_task = WorkerThreadPool.add_task(func():
		var from: RefCounted = null
		if not r.get("from", {}).is_empty():
			from = Land.new()
			if from.from_dict(r.from) != "":
				from = null
		var s: RefCounted = Earths.stuff(from.chem) if own and from != null and from.chem.has("elements") else Stuff.earth(Stuff.USUAL)
		s.share = share
		for k in s.air.size():
			s.air[k] = roundi(s.air[k] * share)
		if from != null:
			s.air = from.air_units()
			s.far = from.sun
			s.without = from.without
		var w: RefCounted = Blocks.new()
		w.wide = float(wide)
		if not past.is_empty():
			var d: Dictionary = Moment.unpack(past)
			if d.is_empty():
				out.bad = "this moment can't be read"
				d = {"seen": PackedByteArray(), "sea": 0.0, "far": 1.0}
				d.seen.resize(wide * wide * int(Blocks.HIGH) * 4)
			s.far = d.far
			w.from_bytes(d.seen)
			w.sea = d.sea
			var of: Array = []
			var high := PackedFloat32Array()
			high.resize(w.n * w.n)
			of.resize(w.cubes_n * w.cubes_n)
			var g_ := WorkerThreadPool.add_group_task(func(i):
				var pile: Array = []
				for y in w.cubes_h:
					pile.append(w.cubes[i + w.cubes_n * w.cubes_n * y])
				of[i] = _tops(pile, w.size), of.size())
			WorkerThreadPool.wait_for_group_task_completion(g_)
			for i in of.size():
				for k in 256:
					high[i % w.cubes_n * 16 + k % 16 + w.n * (i / w.cubes_n * 16 + k / 16)] = of[i][k]
			var f: Array = []
			f.resize(w.cubes.size())
			g_ = WorkerThreadPool.add_group_task(func(i): f[i] = Blocks.faces(w.around(i), w.size), f.size())
			WorkerThreadPool.wait_for_group_task_completion(g_)
			out.merge({"stuff": s, "world": w, "tops": high, "units": PackedByteArray(), "laid": PackedByteArray(), "faces": f, "bytes": d.seen, "past": d})
			return
		for u in s.ground():
			w.blocks.append(s.seen(u))
		w.own_sea = true
		w.floor_ = s.seen(Stuff.glass())
		if from != null:                              # (its ground holds what the terrain's does)
			var known := {}
			w.skins.resize(from.N * from.N)
			var a: PackedInt32Array = from.units.to_int32_array()
			for c in w.skins.size():
				var key := Vector3i(a[c], a[c + w.skins.size()], a[c + 2 * w.skins.size()])
				if not known.has(key):
					var u: PackedInt32Array = from.at(c)
					known[key] = s.seen(u) if Land.dry(u) >= Land.SOLID else w.blocks[-1]
				w.skins[c] = known[key]
		w.low = bool(r.get("low", false))
		w.make(1.0, from, int(r.get("seed", 1)), float(r.get("wet", 0.3)))
		var tops := PackedFloat32Array()
		tops.resize(w.n * w.n)
		for c in tops.size():
			tops[c] = ceilf(w._heights[c]) * w.size
			if not w.skins.is_empty() and w.skins[c] == w.blocks[-1]:
				tops[c] -= Blocks.POOL * w.size
		var all: Array = []
		all.resize(w.cubes.size())
		var g := WorkerThreadPool.add_group_task(func(i): all[i] = Blocks.faces(w.around(i), w.size), all.size())
		WorkerThreadPool.wait_for_group_task_completion(g)
		out.merge({"stuff": s, "world": w, "tops": tops, "units": from.units if from != null else PackedByteArray(), "laid": Blocks.laid(from) if from != null else PackedByteArray(), "faces": all, "bytes": w.bytes()}))


func _take() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	_stop()
	world = _next.world
	land = _asked
	_asked = null
	edited = 0
	mark(NOWHERE)
	stuff = _next.stuff
	_span(world.n * world.size)
	_mm = no_plants(world.n)
	if alive > 0.0:
		_mm.mesh = _plant()
		_mm.custom_aabb = _plants.custom_aabb
	_plants.multimesh = _mm if alive > 0.0 else null
	gpu = StuffGpu.new(world, _next.bytes, _mm.get_rid(), _next.stuff)
	error = _next.get("bad", gpu.error)
	if error != "":
		gpu.free_all()
		gpu = null
	land.heights = _next.tops
	if not _next.units.is_empty():
		land.units = _next.units
		if gpu != null:
			gpu.lay(_next.laid)
	elif gpu != null and not _next.has("past"):
		gpu.moisten()
	if _next.has("past"):
		if gpu != null:
			gpu.restore(_next.past)
			if driven and gpu.life:                  # (the editor's simple plants: here the world has its own life)
				gpu.run(1, true)
				gpu.life = false
		_from = {}
	elif gpu != null and alive > 0.0:
		gpu.sow(alive)
	_look = 0.0
	_sky.position.y = CLOUDS_AT
	land.sea = world.sea
	land.has_sea = world.sea > 0.0
	land.refresh()
	_mat.set_shader_parameter("tops", land.height_tex())
	_seen.resize(world.cubes.size())
	_seen.fill(0)
	_drawn_at.clear()
	while _drawn.size() > world.cubes.size():      # (a smaller planet)
		_drawn.pop_back().queue_free()
	while _drawn.size() < world.cubes.size():
		var m := MeshInstance3D.new()
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(m)
		_drawn.append(m)
	var w: int = world.cubes_n
	for i in _drawn.size():
		_drawn[i].position = Vector3(i % w, i / (w * w), i / w % w) * Blocks.CUBE * world.size
		_draw_cube(i, _next.faces[i])
	_next = {}
	_draw_rim()
	visible = true
	made.emit()


## Its clouds and plants, for a planet this wide (m).
func _span(wide: float) -> void:
	_plants.custom_aabb = AABB(Vector3.ZERO, Vector3(wide, Blocks.HIGH * 2.0, wide))
	_puffs.set_shader_parameter("wide", wide)
	for k in _sky.get_child_count():
		var s: MeshInstance3D = _sky.get_child(k)
		(s.mesh as PlaneMesh).size = Vector2(wide, wide)
		s.position = Vector3(wide * 0.5, k * 1.5, wide * 0.5)


## Lets go of the planet.
func _stop() -> void:
	var g := gpu
	gpu = null                                     # (answers that still come are dropped: they would start new jobs)
	if g != null:
		g.free_all()
	for t in _jobs:
		WorkerThreadPool.wait_for_task_completion(t)
	_jobs.clear()
	_done.clear()
	_busy.clear()
	_changed = PackedInt32Array()
	_moved = false


## Where the card would draw a planet's plants (it writes there, seen or not).
static func no_plants(n: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = BoxMesh.new()
	mm.instance_count = n * n
	var none := PackedFloat32Array()               # (written once, so that the buffer is there)
	none.resize(mm.instance_count * 16)
	mm.buffer = none
	return mm


## A plant: 1 m high and wide, on its foot.
static func _plant() -> ArrayMesh:
	var c := CylinderMesh.new()
	c.height = 1.0
	c.top_radius = 0.12
	c.bottom_radius = 0.5
	c.radial_segments = 6
	c.rings = 1
	c.cap_bottom = false
	var a := c.get_mesh_arrays()
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	for k in v.size():
		v[k].y += 0.5
	a[Mesh.ARRAY_VERTEX] = v
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m


func _process(d: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_take()
	if gpu == null or not is_visible_in_tree():
		return
	_mat.set_shader_parameter("here", global_position)
	if _style != style:
		_style = style
		_mat.set_shader_parameter("style", style)
		_wet.set_shader_parameter("style", style)
	if _slope != Land.slope:
		_slope = Land.slope
		_mat.set_shader_parameter("slope", _slope)
		_draw_rim()
	if not paused and not driven:
		_behind = minf(_behind + minf(d, 0.05) * rate, 3.0)      # (too slow: it falls behind rather than freezes)
		var count := int(_behind)
		_behind -= count
		if count > 0:
			gpu.run(count)
	_lock.lock()
	var ready_ := _done.slice(0, DRAWS)
	_done = _done.slice(DRAWS)
	_lock.unlock()
	for x in ready_:
		_draw_cube(x[0], x[1])
		_busy.erase(x[0])
		_moved = land.set_columns(x[0] % world.cubes_n * Blocks.CUBE, x[0] / world.cubes_n % world.cubes_n * Blocks.CUBE, Blocks.CUBE, x[2]) or _moved
	_jobs = _jobs.filter(func(t):
		if not WorkerThreadPool.is_task_completed(t):
			return true
		WorkerThreadPool.wait_for_task_completion(t)
		return false)
	_moved_wait -= d
	if _moved and _moved_wait <= 0.0:
		_moved = false
		_moved_wait = 1.0
		land.refresh()
		_draw_rim()
	if not _changed.is_empty():
		_fetch(_changed)
		_changed = PackedInt32Array()
	_look -= d
	if _look <= 0.0:
		_look = LOOK
		var it := land
		gpu.peek(func(units: PackedByteArray, over: PackedByteArray, carried: PackedByteArray, lying: PackedByteArray):
			if land == it:
				land.units = units
				land.over = over
				land.carried = carried
				if EvoGenome.Body.CARBON and (lying != land.lying or _litter == null):      # (only water dies for now: nothing lies there)
					land.lying = lying
					_show_litter())
	if clouds:                                     # (no rain from a frozen or a boiling sea: no clouds)
		_thick = lerpf(_thick, 0.0 if gpu.ice or gpu.boils else 1.0, minf(d * 3.0, 1.0))
		_puffs.set_shader_parameter("thick", _thick)
		var now: float = gpu.tick + (0.0 if paused else _behind)
		_drift += gpu.wind * clampf(now - _drift_at, 0.0, 1000.0)
		_drift = Vector2(fposmod(_drift.x, 512.0), fposmod(_drift.y, 512.0))      # (the puffs repeat every 512 m)
		_drift_at = now
		_puffs.set_shader_parameter("drift", _drift)
		_puffs.set_shader_parameter("tick", now)
	_wait -= d
	if _wait > 0.0:
		return
	_wait = 0.1
	var mine := gpu                                  # (an answer for a planet that is gone is dropped)
	gpu.ask("changed", func(b: PackedByteArray):
		if gpu == mine:
			_changed = b.to_int32_array())
	gpu.ask("warm", func(b: PackedByteArray): mine.take_warm(b))
	gpu.ask("vapour", func(b: PackedByteArray):
		mine.vapour = b.to_int32_array()
		if gpu == mine and clouds:
			_show_air())
	if driven:
		return
	var at: int = gpu.steps
	gpu.ask("air", func(b: PackedByteArray):
		mine.air = b.to_int32_array()
		if gpu == mine:
			air_at = at)


func _show_air() -> void:
	var side: int = world.n / StuffGpu.AIR_CELL
	var v: PackedInt32Array = gpu.vapour
	var a := PackedFloat32Array()
	a.resize(side * side * 2)
	var know: bool = land.over.size() == world.n * world.n * 4
	for k in side * side:
		var sea := 0                               # (how many of four columns there are water, as the planet's rules look)
		if know:
			for q in 4:
				var x := k % side * StuffGpu.AIR_CELL + (q & 1) * 2 + (q >> 1)
				var z := k / side * StuffGpu.AIR_CELL + (q >> 1) * 2 + 1 - (q & 1)
				sea += int(land.over[(z * world.n + x) * 4] >= 40)
		a[k * 2] = float(v[k * 4]) / maxi(v[k * 4 + 1], 1) - AT_SEA * 0.25 * sea
		a[k * 2 + 1] = v[k * 4 + 3] * 0.01             # (1: 10 units on 100 columns in 4 steps, or more)
	var img := Image.create_from_data(side, side, false, Image.FORMAT_RGF, a.to_byte_array())
	if _air != null and _air.get_width() == side:
		_air.update(img)
		return
	_air = ImageTexture.create_from_image(img)
	_puffs.set_shader_parameter("air", _air)


func _show_litter() -> void:
	var img := Image.create_from_data(land.N, land.N, false, Image.FORMAT_RGBA8, land.lying)
	if _litter != null and _litter.get_width() == land.N:
		_litter.update(img)
		return
	_litter = ImageTexture.create_from_image(img)
	_mat.set_shader_parameter("litter", _litter)


## Cube i is under the brush that worked just now.
func _by_hand(i: int) -> bool:
	var w: int = world.cubes_n
	var wide: float = world.n * world.size
	var side: float = Blocks.CUBE * world.size
	var x := absf((i % w + 0.5) * side - fposmod(_near.x, wide))
	var z := absf((i / w % w + 0.5) * side - fposmod(_near.z, wide))
	return maxf(minf(x, wide - x), minf(z, wide - z)) < _near_wide


## The cubes that changed: those under the brush, then the longest ago first.
func _fetch(changed: PackedInt32Array) -> void:
	var list: Array = []
	var now := Time.get_ticks_msec()
	var first := now < _near_till
	for i in changed.size():
		if changed[i] > _seen[i] and not _busy.has(i):
			var mine_ := first and _by_hand(i)
			if mine_ or not driven or now - int(_drawn_at.get(i, -AGAIN)) >= AGAIN:
				list.append([-1 if mine_ else _seen[i], i])
	list.sort()
	var mine := gpu
	for x in list.slice(0, maxi(24 - _busy.size(), 0)):
		if driven and x[0] > 0 and _busy.size() >= AT_ONCE:   # (its first picture, and what is under the brush: at once)
			break
		var i: int = x[1]
		_drawn_at[i] = now
		_busy[i] = true
		_seen[i] = changed[i]
		gpu.ask_cube(i, func(a: PackedInt32Array):
			if gpu != mine:
				return
			world.cubes[i] = a
			world.plain[i] = 0
			var from: Array = world.around(i)
			var side: float = world.size
			var pile: Array = []                          # the cubes of these columns, the lowest first
			for y in world.cubes_h:
				pile.append(world.cubes[i % (world.cubes_n * world.cubes_n) + world.cubes_n * world.cubes_n * y])
			_jobs.append(WorkerThreadPool.add_task(func():
				var f := Blocks.faces(from, side)
				var t := _tops(pile, side)
				_lock.lock()
				_done.append([i, f, t])
				_lock.unlock())))


## The ground's height (m) in each of the 16 x 16 columns.
static func _tops(pile: Array, side: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(256)
	for c in 256:
		for y in range(pile.size() * 16 - 1, -1, -1):
			var a: PackedInt32Array = pile[y >> 4]
			var b := a[c + 256 * (y & 15)]
			if (b & 255) + (b >> 16 & 255) + (b >> 24 & 255) >= Blocks.SOLID:
				out[c] = (y + 1) * side
				break
	return out


func _draw_cube(i: int, f: Array) -> void:
	var m: ArrayMesh = null
	for k in 2:
		if not f[k].is_empty():
			if m == null:
				m = ArrayMesh.new()
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, f[k])
			m.surface_set_material(m.get_surface_count() - 1, _mat if k == 0 else _wet)
	_drawn[i].mesh = m
	_drawn[i].visible = m != null


## The four sides of the map, cut down to its bottom: soil, rock, and the sea over them.
func _draw_rim() -> void:
	var n: int = world.n
	var v := PackedVector3Array()
	var col := PackedColorArray()
	var nor := PackedVector3Array()
	for side in 4:
		var out := [Vector3(0, 0, -1), Vector3(0, 0, 1), Vector3(-1, 0, 0), Vector3(1, 0, 0)][side] as Vector3
		var far := float(n) if side % 2 == 1 else 0.0
		for k in n:
			var line := n - 1 if side % 2 == 1 else 0
			var h: float = land.heights[k + n * line if side < 2 else line + n * k]
			var end := [h, h]                      # (at its two corners: the slope there)
			for q in 2:
				end[q] = maxf(lerpf(h, land.corner(land.heights, k + q, 0) if side < 2 else land.corner(land.heights, 0, k + q), Land.slope), 1.0)
			var parts := [[0.0, 1.0, Color(0.06, 0.05, 0.08)], [1.0, maxf(h - 4.0, 1.0), Color(0.36, 0.35, 0.36)], [maxf(h - 4.0, 1.0), 0.0, Color(0.42, 0.33, 0.24)]]
			if land.has_sea and h < land.sea:
				parts.append([h, land.sea, Color(0.12, 0.30, 0.42)])
			for p in parts:
				for q in [[0, 0], [1, 0], [1, 1], [0, 0], [1, 1], [0, 1]]:
					var y: float = p[q[1]] if p != parts[2] or q[1] == 0 else end[q[0]]
					v.append(Vector3(k + q[0], y, far) if side < 2 else Vector3(far, y, k + q[0]))
					col.append(p[2])
					nor.append(out)
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_COLOR] = col
	a[Mesh.ARRAY_NORMAL] = nor
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	_rim.mesh = m

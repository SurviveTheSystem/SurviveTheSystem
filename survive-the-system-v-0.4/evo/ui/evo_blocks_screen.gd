extends Node3D
## The small living planet (EvoBlocks, EvoBlocksGpu; scene evo_blocks.tscn, run it with F6): walk on
## it, dig it, build with it, cut its plants; water, elements and plants run everywhere, all the
## time. Nothing here touches the simulation.

const Blocks := preload("res://evo/core/evo_blocks.gd")
const Matter := preload("res://evo/core/evo_matter.gd")
const Gpu := preload("res://evo/gpu/evo_blocks_gpu.gd")
const Land := preload("res://evo/core/evo_land.gd")
const EYES := 1.6                              # m
const TALL := 1.8
const HALF := 0.3                              # half as wide
const WALK := 5.0                              # m/s
const FALL := 20.0                             # m/s²
const REACH := 6.0                             # m
const SKY := Color(0.62, 0.74, 0.86)
const LOOKS := ["As it is", "Hard", "Flexible", "Active", "Fuel"]
const SHADER := "
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform int look = 0;
uniform float side = 1.0;
varying vec3 spot;
varying vec4 units;
void vertex() { spot = VERTEX + NORMAL * 0.01; units = COLOR; }
void fragment() {
	vec4 m = units / max(units.r + units.g + units.b + units.a, 0.001);   // carbon, water, nitrogen, mineral
	vec3 c;
	if (look == 0) {
		vec4 u = units * 255.0;
		float dry = max(u.r + u.b + u.a, 1.0);
		vec3 stone = mix(vec3(0.80, 0.70, 0.48), vec3(0.42, 0.42, 0.44), smoothstep(160.0, 185.0, u.a));   // loose: sand, dense: rock
		vec3 dark = mix(vec3(0.24, 0.14, 0.07), vec3(0.05, 0.05, 0.06), smoothstep(110.0, 150.0, u.r));    // loose: humus, dense: coal
		c = (u.a * stone + u.r * dark + u.b * vec3(0.30, 0.50, 0.12)) / dry;
		c *= 1.0 - 0.45 * u.g / max(200.0 - dry, 20.0);          // wet: darker
	} else {
		float v = look == 1 ? 10.0 * m.a * (1.0 - m.g) : look == 2 ? 40.0 * m.r * m.g
				: look == 3 ? 250.0 * m.r * m.b * m.g : 10.0 * (m.r - 0.5 * m.g);
		c = mix(vec3(0.05, 0.14, 0.25), vec3(0.72, 0.83, 0.96), clamp(v / 10.0, 0.0, 1.0));
	}
	vec3 f = abs(fract(spot / side) - 0.5);              // a thin darker line around each block
	vec3 n = abs(NORMAL_WORLD());
	float edge = max(max(f.x * (1.0 - n.x), f.y * (1.0 - n.y)), f.z * (1.0 - n.z));
	ALBEDO = pow(c, vec3(2.2)) * (1.0 - 0.22 * smoothstep(0.46, 0.49, edge) * (1.0 - smoothstep(10.0, 40.0, -VERTEX.z)));
}
"

const WATER := "
shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;
uniform int style = 0;                         // 1 realistic, 2 pixels (EvoView.style)
varying vec3 spot;
void vertex() { spot = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 a = spot.xz;                                       // (waves: only a look, sums of sines)
	vec2 w = vec2(cos(a.x * 1.9 + a.y * 0.7 + TIME * 1.7) + 0.6 * cos(a.x * 3.1 - a.y * 2.3 + TIME * 2.6),
			cos(a.y * 2.1 - a.x * 0.6 + TIME * 1.4) + 0.6 * cos(a.y * 3.7 + a.x * 1.7 - TIME * 2.3)) * 0.05;
	NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(w.x, 0.0, w.y, 0.0)).xyz);
	ALBEDO = vec3(0.03, 0.16, 0.25);
	ALPHA = 0.68;
	ROUGHNESS = 0.12;
	if (style == 1) {                                       // (the sky in it, more when seen from low)
		float low = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 5.0);
		ALBEDO = mix(vec3(0.012, 0.035, 0.035), vec3(0.30, 0.42, 0.52), low);
		ALPHA = mix(0.72, 0.95, low);
		ROUGHNESS = 0.08;
	} else if (style == 2) {
		vec2 q = floor(a * 16.0);
		float beat = floor(TIME * 4.0);
		float wave = sin(q.x * 0.11 + sin(q.y * 0.23) * 2.0 + beat * 0.25) * sin(q.y * 0.61 + beat * 0.12 + sin(q.x * 0.05) * 3.0);
		vec3 c = wave > 0.93 ? vec3(0.92, 0.97, 0.90) : (wave > 0.75 ? vec3(0.52, 0.77, 0.77) : vec3(0.24, 0.50, 0.60));
		ALBEDO = pow(c, vec3(2.2));
		ALPHA = 0.82;
		ROUGHNESS = 1.0;
	}
}
"
const PLANT := "
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform vec3 near_;
uniform float wide;
void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;                            // the planet goes round: drawn at its closest
	vec3 d = round((near_ - o) / wide) * wide;
	VERTEX = (inverse(mat3(VIEW_MATRIX)) * ((VIEW_MATRIX * vec4((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz + vec3(d.x, 0.0, d.z), 1.0)).xyz));
	POSITION = PROJECTION_MATRIX * vec4(mat3(VIEW_MATRIX) * VERTEX, 1.0);
	VERTEX = mat3(VIEW_MATRIX) * VERTEX;
	NORMAL = normalize(mat3(VIEW_MATRIX) * NORMAL);
	if (UV.x > 0.5) COLOR.rgb = vec3(0.30, 0.21, 0.12);
}
void fragment() { ALBEDO = pow(COLOR.rgb, vec3(2.2)); }
"

var world: RefCounted = null
var gpu: RefCounted = null
var bag := {}                                  # name -> [four amounts, how many blocks]
var held := ""                                 # what is in hand
var rate := 10.0                               # steps per second
var behind := 0.0
var kill := false
var spot := Vector3.ZERO                       # the player's feet (m)
var speed_y := 0.0
var turn := Vector2(0.0, -0.3)                 # where it looks: around, up
var fly := false
var facts := {}                                # what was measured

var _cam := Camera3D.new()
var _sun := DirectionalLight3D.new()
var _mat := ShaderMaterial.new()
var _wet := ShaderMaterial.new()
var _leaf := ShaderMaterial.new()
var _plants := MultiMeshInstance3D.new()
var _shape := PackedFloat32Array()             # the plants, as last read
var _drawn: Array[MeshInstance3D] = []         # per cube
var _seen := PackedInt32Array()                # per cube: the change last fetched
var _busy := {}                                # cubes being fetched or drawn
var _done: Array = []                          # [cube, faces]: drawn on other threads
var _lock := Mutex.new()
var _jobs: Array = []
var _wait := 0.0
var _changed := PackedInt32Array()
var _centre := Vector2i(-999, -999)            # the player's cube, when the cubes were last placed
var _box := MeshInstance3D.new()               # around the block aimed at
var _aim := []                                 # what hit() says
var _digging := Vector3i(-1, -1, -1)
var _dug := 0.0                                # s spent on it
var _ground := false
var _task := -1
var _next: RefCounted = null
var _bytes := PackedByteArray()
var _pool := []                                # the water aimed at, as hit() says it
var _filled := 0.0                             # s until the bucket takes again
var _plant := -1                               # the column of the plant aimed at

var _layer := CanvasLayer.new()
var _menu := PanelContainer.new()
var _from := OptionButton.new()
var _seed := SpinBox.new()
var _side := OptionButton.new()
var _look := OptionButton.new()
var _sea := SpinBox.new()
var _speed := OptionButton.new()
var _strong := CheckButton.new()
var _live: Array[Button] = []
var _shadow := CheckButton.new()
var _make_btn := Button.new()
var _said := Label.new()
var _hud := Label.new()
var _bar := ProgressBar.new()
var _cross := Label.new()


func _ready() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = SKY
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.72, 0.8, 0.9)
	env.environment.ambient_light_energy = 0.55
	env.environment.fog_enabled = true               # (the far side of the planet: it goes round)
	env.environment.fog_mode = Environment.FOG_MODE_DEPTH
	env.environment.fog_light_color = SKY
	env.environment.fog_depth_begin = 70.0
	env.environment.fog_depth_end = Blocks.WIDE * 0.5 - 8.0
	env.environment.fog_sky_affect = 0.0
	add_child(env)
	_sun.rotation = Vector3(-0.95, 0.6, 0.0)
	_sun.light_energy = 1.1
	_sun.directional_shadow_max_distance = 60.0
	add_child(_sun)
	_cam.far = Blocks.WIDE * 0.75
	_cam.near = 0.05
	_cam.fov = 75.0
	add_child(_cam)
	var sh := Shader.new()
	sh.code = _ground_code().replace("NORMAL_WORLD()", "(INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz")
	_mat.shader = sh
	sh = Shader.new()
	sh.code = WATER
	_wet.shader = sh
	sh = Shader.new()
	sh.code = PLANT
	_leaf.shader = sh
	_leaf.set_shader_parameter("wide", Blocks.WIDE)
	_plants.material_override = _leaf
	_plants.custom_aabb = AABB(Vector3.ONE * -1000.0, Vector3.ONE * 2000.0)
	add_child(_plants)
	_box.mesh = _frame()
	_box.visible = false
	add_child(_box)
	add_child(_layer)
	_make_menu()
	make()


func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
	_stop()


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


## A plant: a trunk and a crown, 1 m wide and high.
static func _plant_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for part in [[Vector3(-0.07, 0, -0.07), Vector3(0.14, 0.4, 0.14), 1.0], [Vector3(-0.5, 0.3, -0.36), Vector3(1.0, 0.45, 0.72), 0.0], [Vector3(-0.33, 0.45, -0.5), Vector3(0.66, 0.55, 1.0), 0.0]]:
		for f in 6:
			for c in [0, 1, 2, 0, 2, 3]:
				st.set_normal(Vector3(Blocks.SIDES[f]))
				st.set_uv(Vector2(part[2], 0))
				st.set_color(Color.WHITE)
				st.add_vertex(part[0] + Blocks.CORNERS[f][c] * part[1])
	return st.commit()


## The edges of a cube of side 1.
func _frame() -> ImmediateMesh:
	var m := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0, 0, 0)
	m.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	for a in 8:
		for k in 3:
			if not a >> k & 1:
				for c in [a, a | 1 << k]:
					m.surface_add_vertex(Vector3(c & 1, c >> 1 & 1, c >> 2 & 1))
	m.surface_end()
	return m


# --- Making the planet ----------------------------------------------------------------------

func make() -> void:
	if _task >= 0:
		return
	_make_btn.disabled = true
	_said.text = "Making the ground…"
	var land: RefCounted = null
	if _from.selected > 0:
		land = Land.new()
		var wrong: String = land.open(_from.get_item_text(_from.selected))
		if wrong != "":
			_said.text = wrong
			_make_btn.disabled = false
			return
	var side := 1.0 if _side.selected == 0 else 2.0
	var s := int(_seed.value)
	var wet := _sea.value / 100.0
	_next = Blocks.new()
	var w := _next
	var out := {}
	facts = out
	_task = WorkerThreadPool.add_task(func():
		var t := Time.get_ticks_msec()
		_prepare(w)
		w.make(side, land, s, wet)
		_bytes = w.bytes()
		out.make = Time.get_ticks_msec() - t
		t = Time.get_ticks_msec()
		var all: Array = []
		all.resize(w.cubes.size())
		var g := WorkerThreadPool.add_group_task(func(i): all[i] = Blocks.faces(w.around(i), w.size), all.size())
		WorkerThreadPool.wait_for_group_task_completion(g)
		out.faces = all
		out.draw = Time.get_ticks_msec() - t)


func _take_world() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	_make_btn.disabled = false
	_stop()
	world = _next
	bag.clear()
	held = ""
	_shape.clear()
	_plant = -1
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _plant_mesh()
	mm.instance_count = world.n * world.n
	mm.custom_aabb = _plants.custom_aabb
	var none := PackedFloat32Array()               # (written once, so that the buffer is there)
	none.resize(mm.instance_count * 16)
	mm.buffer = none
	_plants.multimesh = mm
	gpu = _new_gpu(mm.get_rid())
	_bytes.clear()
	if gpu.error != "":
		_said.text = gpu.error
		gpu = null
	else:
		gpu.strong = _strong.button_pressed
	_seen.resize(world.cubes.size())
	_seen.fill(0)
	for b in _live:
		b.disabled = gpu == null or world.size > 1.0
	_mat.set_shader_parameter("side", world.size)
	_box.scale = Vector3.ONE * world.size
	for m in _drawn:
		m.queue_free()
	_drawn.clear()
	for i in world.cubes.size():
		var m := MeshInstance3D.new()
		add_child(m)
		_drawn.append(m)
		_draw_cube(i, facts.faces[i])
	facts.erase("faces")
	_centre = Vector2i(-999, -999)
	spot = Vector3(Blocks.WIDE * 0.5, 0.0, Blocks.WIDE * 0.5)
	spot.y = top_at(spot.x, spot.z) + 0.01
	speed_y = 0.0
	_place()
	_said.text = "%s blocks of %d m. Made in %.1f s, drawn in %.1f s." % [_thousands(world.n * world.n * world.high),
			world.size, facts.make / 1000.0, facts.draw / 1000.0]


# What the planet of reactions (EvoLivingPlanetScreen) does its own way:
func _ground_code() -> String:
	return SHADER


func _new_gpu(mm: RID) -> RefCounted:
	return Gpu.new(world, _bytes, mm)


## (On the thread that makes the ground.)
func _prepare(_w: RefCounted) -> void:
	pass


func _called(u: PackedInt32Array) -> String:
	return Blocks.called_units(u)


func _dig_time(p: Vector3i) -> float:
	return Blocks.dig_time(world.at(p.x, p.y, p.z))


## Units that hold as ground.
func _firm(u: PackedInt32Array) -> int:
	return u[0] + u[2] + u[3]


## These amounts as a block of the copy walked on.
func _as_block(u: PackedInt32Array) -> int:
	return Blocks.pack(u[0], u[1], u[2], u[3])


func _looks() -> Array:
	return LOOKS


## [name of this planet, name of the other one, its scene]
func _about() -> Array:
	return ["Small living planet", "The same with real reactions", "res://evo/scenes/evo_living_planet.tscn"]


## More lines in the menu.
func _more(_v: VBoxContainer) -> void:
	pass


static func _thousands(v: int) -> String:
	return "%.1f million" % (v / 1e6)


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


## Height of the ground (m) at (x, z).
func top_at(x: float, z: float) -> float:
	var a := int(floorf(x / world.size))
	var b := int(floorf(z / world.size))
	for y in range(world.high - 1, -1, -1):
		if Blocks.solid(world.at(a, y, b)):
			return (y + 1) * world.size
	return 0.0


## The planet goes round: each cube is drawn where it is closest to the player.
func _place() -> void:
	var c: float = Blocks.CUBE * world.size
	var now := Vector2i(floori(spot.x / c), floori(spot.z / c))
	if now == _centre:
		return
	_centre = now
	var w: int = world.cubes_n
	for i in _drawn.size():
		var x := i % w
		var z := i / w % w
		x += roundi(float(now.x - x) / w) * w
		z += roundi(float(now.y - z) / w) * w
		_drawn[i].position = Vector3(x, i / (w * w), z) * c


# --- The living planet ----------------------------------------------------------------------

## Its steps for d s, and what changed fetched and drawn, the closest first.
func _turn_world(d: float) -> void:
	if gpu == null:
		return
	behind = minf(behind + d * rate, 8.0)            # (too slow: it falls behind rather than freezes)
	var count := int(behind)
	behind -= count
	gpu.run(count, kill)
	if count > 0:
		kill = false
	_lock.lock()
	var ready_ := _done
	_done = []
	_lock.unlock()
	for x in ready_:
		_draw_cube(x[0], x[1])
		_busy.erase(x[0])
	_jobs = _jobs.filter(func(t):
		if not WorkerThreadPool.is_task_completed(t):
			return true
		WorkerThreadPool.wait_for_task_completion(t)
		return false)
	if not _changed.is_empty():
		_fetch(_changed)
		_changed = PackedInt32Array()
	_wait -= d
	if _wait > 0.0:
		return
	_wait = 0.1
	var mine := gpu                                  # (an answer for a planet that is gone is dropped)
	gpu.ask("changed", func(b: PackedByteArray):
		if gpu == mine:
			_changed = b.to_int32_array())           # (asking for more inside an answer gives wrong data)
	gpu.ask("air", func(b: PackedByteArray): mine.air = b.to_int32_array())
	if gpu.life:
		gpu.ask("shape", func(b: PackedByteArray):
			if gpu == mine:
				_shape = b.to_float32_array())


func _fetch(changed: PackedInt32Array) -> void:
	var list: Array = []
	for i in changed.size():
		if changed[i] > _seen[i] and not _busy.has(i):
			var o: Vector3 = _drawn[i].position + Vector3.ONE * Blocks.CUBE * world.size * 0.5 - spot
			list.append([o.length_squared(), i])
	list.sort()
	var mine := gpu
	for x in list.slice(0, 24 - _busy.size()):
		var i: int = x[1]
		_busy[i] = true
		_seen[i] = changed[i]
		gpu.ask_cube(i, func(a: PackedInt32Array):
			if gpu != mine:
				return
			world.cubes[i] = a
			world.plain[i] = 0
			var from: Array = world.around(i)
			var side: float = world.size
			_jobs.append(WorkerThreadPool.add_task(func():
				var f := Blocks.faces(from, side)
				_lock.lock()
				_done.append([i, f])
				_lock.unlock())))


## The column of the plant a ray meets before the ground; -1: none.
func _plant_at(from: Vector3, dir: Vector3) -> int:
	if _shape.is_empty() or world.size > 1.0:
		return -1
	var best: float = REACH
	if _aim[0]:
		best = minf(best, (Vector3(_aim[1]) + Vector3.ONE * 0.5).distance_to(from))
	var out := -1
	var n: int = world.n
	for z in range(int(from.z) - 6, int(from.z) + 7):
		for x in range(int(from.x) - 6, int(from.x) + 7):
			var c := posmod(x, n) + n * posmod(z, n)
			var r := _shape[c * 4 + 1]
			if r <= 0.0:
				continue
			var foot := _shape[c * 4 + 3]
			var top := _shape[c * 4]
			r = maxf(minf(r, 0.5), 0.15)               # (its middle: one can reach past the leaves)
			var hit_ = AABB(Vector3(x + 0.5 - r, foot, z + 0.5 - r), Vector3(2 * r, maxf(top - foot, 0.2), 2 * r)).intersects_ray(from, dir)
			if hit_ != null and from.distance_to(hit_) < best:
				best = from.distance_to(hit_)
				out = c
	return out


# --- Each frame -----------------------------------------------------------------------------

func _process(d: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_take_world()
	if world == null:
		return
	d = minf(d, 0.05)
	var play := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	_menu.visible = not play
	_cross.visible = play
	if play:
		var go := Vector2(float(_down(KEY_D, KEY_RIGHT)) - float(_down(KEY_A, KEY_LEFT)), float(_down(KEY_S, KEY_DOWN)) - float(_down(KEY_W, KEY_UP)))
		walk(go, Input.is_key_pressed(KEY_SPACE), Input.is_key_pressed(KEY_SHIFT), d)
	else:
		walk(Vector2.ZERO, false, false, d)
	_cam.position = spot + Vector3(0, EYES, 0)
	_cam.rotation = Vector3(turn.y, turn.x, 0)
	_place()
	_leaf.set_shader_parameter("near_", spot)
	_turn_world(d)
	_aim = world.hit(_cam.position, -_cam.global_basis.z, REACH)
	_pool = world.hit(_cam.position, -_cam.global_basis.z, REACH, true)
	_plant = _plant_at(_cam.position, -_cam.global_basis.z)
	_box.visible = _aim[0] and _plant < 0
	if _aim[0]:
		_box.position = Vector3(_aim[1]) * world.size
	_filled -= d
	if play and Input.is_physical_key_pressed(KEY_E) and _filled <= 0.0:
		_filled = 0.25
		scoop()
	work(d, play and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT))
	_say()


func _down(a: Key, b: Key) -> bool:
	return Input.is_physical_key_pressed(a) or Input.is_key_pressed(b)


## Moves the player for d s: go: sideways and back (-1..1).
func walk(go: Vector2, jump: bool, down: bool, d: float) -> void:
	var breath := clampf(0.5 + (gpu.oxygen() - 0.3) / 0.8, 0.5, 1.0) if gpu != null else 1.0      # (short of air: slow)
	var v := Vector3(go.x, 0, go.y).limit_length().rotated(Vector3.UP, turn.x) * WALK * (3.0 if fly else breath)
	var p := Vector3i(((spot + Vector3(0, 0.9, 0)) / world.size).floor())
	var swims: bool = Blocks.water(world.at(p.x, p.y, p.z)) > 60
	if fly:
		speed_y = (float(jump) - float(down)) * WALK * 2.0
	elif swims:
		v *= 0.6
		speed_y = 2.5 if jump else maxf(speed_y - 4.0 * d, -1.5)
	else:
		speed_y = maxf(speed_y - FALL * d, -40.0)
		if jump and _ground:                         # (just over one block)
			speed_y = sqrt(2.0 * FALL * 1.25 * world.size)
	_ground = false
	var m := Vector3(v.x, speed_y, v.z) * d
	var parts := ceili(maxf(m.length() / 0.4, 1.0))   # (never through a block)
	for k in parts:
		for axis in [1, 0, 2]:
			var to := spot
			to[axis] += m[axis] / parts
			if _free(to):
				spot = to
			elif axis == 1:
				if speed_y < 0.0:                       # on the ground: right on top of the block
					_ground = true
					var on: float = floorf(spot.y / world.size + 1e-3) * world.size
					if _free(Vector3(spot.x, on, spot.z)):
						spot.y = on
				speed_y = 0.0
				m.y = 0.0
	if spot.y < -5.0 or not _free(spot):             # (a block was put where it stands)
		spot.y = top_at(spot.x, spot.z)
	spot.x = fposmod(spot.x, Blocks.WIDE)
	spot.z = fposmod(spot.z, Blocks.WIDE)


## Is there room for the player here?
func _free(p: Vector3) -> bool:
	var s: float = world.size
	var a := Vector3i(((p - Vector3(HALF, -1e-4, HALF)) / s).floor())
	var b := Vector3i(((p + Vector3(HALF, TALL, HALF)) / s).floor())
	for y in range(a.y, b.y + 1):
		for z in range(a.z, b.z + 1):
			for x in range(a.x, b.x + 1):
				if Blocks.solid(world.at(x, y, z)):
					return false
	return true


## Digs, or cuts, what is aimed at, as long as `on`.
func work(d: float, on: bool) -> void:
	if not on or gpu == null or not (_aim[0] or _plant >= 0):
		_dug = 0.0
		_bar.visible = false
		return
	var what := Vector3i(_plant, -1, 0) if _plant >= 0 else _aim[1] as Vector3i
	if what != _digging:
		_digging = what
		_dug = 0.0
	_dug += d
	var need := 0.5
	if _plant < 0:
		need = _dig_time(what) * world.size
	_bar.visible = what.y != 0
	_bar.value = _dug / need
	if _dug < need:
		return
	_dug = 0.0
	if _plant >= 0:
		_shape[_plant * 4 + 1] = 0.0
		gpu.cut(_plant, func(u): _take("Plant matter", u))
	elif what.y > 0:
		var p := Vector3i(posmod(what.x, world.n), what.y, posmod(what.z, world.n))
		_here(p, 0)
		gpu.dig(p, func(u): _take(_called(u), u))


## The copy walked on, at once (the drawing follows).
func _here(p: Vector3i, b: int) -> void:
	var i: int = (p.x >> 4) + world.cubes_n * ((p.z >> 4) + world.cubes_n * (p.y >> 4))
	if world.plain[i]:
		world.cubes[i] = world.cubes[i].duplicate()
		world.plain[i] = 0
	world.cubes[i][(p.x & 15) + 16 * ((p.z & 15) + 16 * (p.y & 15))] = b


## Takes the water aimed at.
func scoop() -> void:
	var w := _water_aimed()
	if gpu == null or w == 0:
		return
	var p := Vector3i(posmod(_pool[1].x, world.n), _pool[1].y, posmod(_pool[1].z, world.n))
	_here(p, 0)
	gpu.scoop(p, func(u): _take("Water", u))


## Units of water in the block aimed at (0: it is ground, or nothing).
func _water_aimed() -> int:
	if _pool.is_empty() or not _pool[0]:
		return 0
	return Blocks.water(world.at(_pool[1].x, _pool[1].y, _pool[1].z))


func _take(what: String, u: PackedInt32Array, blocks := 1) -> void:
	if u.count(0) == u.size():
		return
	if not bag.has(what):
		var none := PackedInt32Array()
		none.resize(u.size())
		bag[what] = [none, 0]
	var b: Array = bag[what]
	var all := 0
	for e in u.size():
		b[0][e] += u[e]
		all += b[0][e]
	match what:
		"Plant matter": b[1] = all / 100               # (loose: pressed into blocks)
		"Water": b[1] = ceili(float(all) / Blocks.FULL)  # (poured together)
		_: b[1] += blocks
	if held == "":
		held = what


## Puts a block of what is in hand against the one aimed at.
func build() -> void:
	if gpu == null or held == "" or bag[held][1] < 1 or _aim.is_empty() or not _aim[0]:
		return
	var p := Vector3i(posmod(_aim[2].x, world.n), _aim[2].y, posmod(_aim[2].z, world.n))
	if p.y < 0 or p.y >= world.high or Blocks.solid(world.at(p.x, p.y, p.z)):
		return
	var b: Array = bag[held]
	var u := PackedInt32Array()
	for e in b[0].size():
		u.append(b[0][e] / b[1])
	var pours := held == "Water"
	if not pours:
		if _firm(u) < Blocks.SOLID:
			return
		var was: int = world.at(p.x, p.y, p.z)
		_here(p, _as_block(u))
		if not _free(spot):                            # (not into the player)
			_here(p, was)
			return
	var what := held
	for e in u.size():
		b[0][e] -= u[e]
	b[1] -= 1
	if b[0].count(0) == b[0].size():
		bag.erase(held)
		held = "" if bag.is_empty() else bag.keys()[0]
	var rest := func(back): _take(what, back)
	if pours:
		gpu.pour(p, u, rest)
	else:
		gpu.add(p, u, rest)


func _unhandled_input(e: InputEvent) -> void:
	if world == null:
		return
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if e is InputEventMouseMotion:
		turn.x = wrapf(turn.x - e.relative.x * 0.0025, -PI, PI)
		turn.y = clampf(turn.y - e.relative.y * 0.0025, -1.55, 1.55)
	elif e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_RIGHT:
			build()
		elif e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and not bag.is_empty():
			var k: Array = bag.keys()
			held = k[posmod(k.find(held) + (1 if e.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1), k.size())]
	elif e is InputEventKey and e.pressed and not e.echo:
		if e.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		elif e.physical_keycode == KEY_F:
			fly = not fly


# --- On screen ------------------------------------------------------------------------------

func _say() -> void:
	var t := "%d images per second" % Engine.get_frames_per_second()
	if gpu != null:
		var a: PackedInt32Array = gpu.air
		var o: float = gpu.oxygen() * 100.0
		t += "  ·  step %d\n" % gpu.steps
		t += "Oxygen %.0f %%%s\nAir: carbon %s, water %s, nitrogen %s\n" % [o, "" if o >= 70.0 else (": you are short of breath" if o >= 30.0 else ": you can hardly breathe"),
				_short(a[0]), _short(a[1]), _short(a[2])]
		if a[8] > 0:
			var m := PackedFloat64Array()
			for e in 4:
				m.append(a[13 + e] / 1000.0 / a[8])
			t += "%d plants, %.1f m high on average, the tallest %.1f m\nTheir mix: %s\n" % [a[8], a[11] / 100.0 / a[8], a[17] / 100.0, _mix_text(m)]
			t += "In plants %s, dead matter %s\n" % [_short(a[10]), _short(a[21])]
	else:
		t += "\n"
	if _plant >= 0:
		t += "Plant, %.1f m high\n" % (_shape[_plant * 4] - _shape[_plant * 4 + 3])
	elif _aim[0]:
		var b: int = world.at(_aim[1].x, _aim[1].y, _aim[1].z)
		var m: PackedFloat64Array = Blocks.mix(b)
		t += "%s: %s  ·  hardness %.1f\n" % [Blocks.called(b), _mix_text(m), Matter.properties(m)[0]]
	else:
		t += "\n"
	if _water_aimed() > 0:
		t += "Water, %d of %d  ·  E: take it\n" % [_water_aimed(), Blocks.FULL]
	var have := PackedStringArray()
	for b in bag:
		have.append(("[ %s x%d ]" if b == held else "%s x%d") % [b, bag[b][1]])
	t += "In your bag: " + (", ".join(have) if not have.is_empty() else "nothing")
	_hud.text = t


static func _short(v: int) -> String:
	return "%.2f million" % (v / 1e6) if v >= 1000000 else "%d thousand" % (v / 1000)


static func _mix_text(m: PackedFloat64Array) -> String:
	var parts := PackedStringArray()
	for e in 4:
		if m[e] >= 0.005:
			parts.append("%s %.0f %%" % [Matter.ELEMENTS[e].to_lower(), m[e] * 100.0])
	return ", ".join(parts)


func _make_menu() -> void:
	var all := Control.new()
	all.theme = EvoTheme.make()
	all.set_anchors_preset(Control.PRESET_FULL_RECT)
	all.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(all)
	var top := PanelContainer.new()
	top.position = Vector2(10, 10)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.custom_minimum_size.x = 430
	top.add_child(_hud)
	all.add_child(top)
	_cross.text = "+"
	_cross.add_theme_font_size_override("font_size", 22)
	_cross.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	all.add_child(_cross)
	_bar.max_value = 1.0
	_bar.step = 0.01
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(120, 8)
	_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_bar.position.y += 30
	_bar.visible = false
	all.add_child(_bar)
	all.add_child(_menu)
	_menu.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_menu.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_menu.offset_top = 10
	_menu.offset_right = -10
	var v := VBoxContainer.new()
	v.custom_minimum_size.x = 330
	v.add_theme_constant_override("separation", 8)
	_menu.add_child(v)
	var l := Label.new()
	l.text = _about()[0]
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_color", EvoTheme.ACCENT)
	v.add_child(l)
	var other := Button.new()
	other.text = _about()[1]
	other.tooltip_text = "Opens the other planet, to compare. This one is lost"
	other.pressed.connect(func(): get_tree().change_scene_to_file(_about()[2]))
	v.add_child(other)
	_more(v)
	_from.add_item("Hills")
	for n in Land.names():
		_from.add_item(n)
	_from.tooltip_text = "Hills made from a number, or a terrain of the terrain editor"
	_from.item_selected.connect(func(k): _seed.editable = k == 0)
	_line(v, "Ground", _from)
	_seed.max_value = 999999
	_seed.value = 1
	_line(v, "Hills number", _seed)
	_side.add_item("1 m")
	_side.add_item("2 m")
	_line(v, "Blocks", _side)
	_sea.max_value = 90
	_sea.value = 30
	_sea.suffix = "%"
	_sea.tooltip_text = "Part of the planet under water at the start"
	_line(v, "Sea", _sea)
	_make_btn.text = "Make the ground"
	_make_btn.pressed.connect(make)
	v.add_child(_make_btn)
	_said.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_said.modulate = EvoTheme.DIM
	v.add_child(_said)
	v.add_child(HSeparator.new())
	for t in _looks():
		_look.add_item(t)
	_look.item_selected.connect(func(k): _mat.set_shader_parameter("look", k))
	for t in [["Stopped", 0.0], ["10 steps/s", 10.0], ["30 steps/s", 30.0], ["100 steps/s", 100.0]]:
		_speed.add_item(t[0])
		_speed.set_item_metadata(-1, t[1])
	_speed.select(1)
	_speed.item_selected.connect(func(k): rate = _speed.get_item_metadata(k))
	_line(v, "Time", _speed)
	var row := HBoxContainer.new()
	v.add_child(row)
	for t in [["Sow plants", func(): gpu.sow(0.03), "Seeds with chance mixes on 3 % of the ground"], ["Fell them all", func(): kill = true, "Every plant dies and is left to rot. Look at the oxygen"]]:
		var b := Button.new()
		b.text = t[0]
		b.pressed.connect(t[1])
		b.tooltip_text = t[2] + " (needs 1 m blocks)"
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(b)
		_live.append(b)
	_strong.text = "Tall plants need strong matter"
	_strong.button_pressed = true
	_strong.tooltip_text = "Strong: carbon and mineral, weakened by nitrogen. Off: pure leaf can be any height"
	_strong.toggled.connect(func(on):
		if gpu != null:
			gpu.strong = on)
	v.add_child(_strong)
	_look.tooltip_text = "As it is, or a property from the material mixer: dark 0, light 10"
	_line(v, "Colours", _look)
	_shadow.text = "Shadows"
	_shadow.toggled.connect(func(on): _sun.shadow_enabled = on)
	v.add_child(_shadow)
	v.add_child(HSeparator.new())
	var help := Label.new()
	help.text = "Click on the ground to walk. Esc: back here.\nW A S D or arrows: walk, Space: jump\nF: fly (Space up, Shift down)\nHold left: dig or cut. Right: build or pour. Wheel: choose\nE: take water"
	help.modulate = EvoTheme.DIM
	v.add_child(help)


func _line(to: Control, t: String, c: Control) -> void:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = t
	l.custom_minimum_size.x = 110
	row.add_child(l)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(c)
	to.add_child(row)

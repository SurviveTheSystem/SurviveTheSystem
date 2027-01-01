extends Node3D
## The evolution lab: several worlds running in parallel, one shown in 3D, graphs, a designer,
## placing designs and inspecting agents. Build the scene: a Node3D with this script, nothing
## else (everything is created here). Run it.
##
## Camera: WASD move, mouse wheel zoom, right mouse drag turn (down to the ground, then up).
## Left click: Place = the chosen design where you click (drag to paint, if Paint is on);
## Erase = the life under the brush (drag to keep erasing); Inspect = the agent there.

## How many worlds run side by side at the start (one per CPU thread). The + / − buttons
## next to the world list add or remove worlds while it runs.
@export_range(1, 32) var world_count := 4
## Worlds start with no life (place it yourself). Off: each starts with a food chain
## (grass, grazers, hunters).
@export var start_empty := true

const Land := preload("res://evo/core/evo_land.gd")
const PlanetBar := preload("res://evo/ui/evo_planet_bar.gd")
const TileCard := preload("res://evo/ui/evo_tile_card.gd")
const PlanetView := preload("res://evo/view/evo_planet_view.gd")
const LandEditor := preload("res://evo/scenes/evo_terrain_editor.tscn")
const MatterPanel := preload("res://evo/ui/evo_matter_panel.gd")
const BrushBar := preload("res://evo/ui/evo_brush_bar.gd")
const LoopsPanel := preload("res://evo/ui/evo_loops_panel.gd")

var runner := EvoRunner.new()
var planet_bar := PlanetBar.new()             # the Terrain tool: save, load, new, air
var land_editor: Control = null               # the terrain editor, while it is open over the lab
var matter_panel := MatterPanel.new()          # elements and compounds (to look at)
var loops_panel := LoopsPanel.new()            # the cycles of the 3D planet
var view := EvoView.new()
var overlay := EvoOverlay.new()                # a grid drawn on the ground (soil, scent...)
var cam := Camera3D.new()
var graph := EvoGraph.new()
var studio := EvoDesignStudio.new()           # the design studio (full screen, over the lab)
var inspector := EvoInspector.new()
var perf := EvoPerf.new()
var settings := EvoSettings.new()
var strategies := EvoStrategies.new()          # random plant strategies: which win
var perturb := EvoPerturb.new()                # perturbations: events that kill
var runs := EvoRuns.new()                      # replicate runs (EvoBatch)
var analysis := EvoAnalysis.new()              # strategy analysis: a big window
var shown := 0
var designs := {}                              # name -> genome (saved + placed)

var _info := Label.new()
var _world_title := Label.new()
var _status := Label.new()
var _fps := Label.new()                        # in the top bar
var _fps_timer := 0.0
var _status_timer := 0.0
var _world_pick := OptionButton.new()
enum { TOOL_NONE = -1, TOOL_PLACE, TOOL_ERASE, TOOL_INSPECT, TOOL_TERRAIN }
var _tool := TOOL_NONE
var _tool_btns: Array[Button] = []
var tile := TileCard.new()                    # ...and what the block under the mouse holds
var _count_wait := 0.0                         # seconds to the next count of the planet, for the Cycles panel
var _living: Array = []                        # units per slot of what isn't in the planet's own count, at the last one: EvoWorld.matter_parts
var _living_wait := 0
var brush := BrushBar.new()                    # the Terrain tool: it works on the shown world's planet as it runs
var _stroke := false                           # ...its button is held
var _stroke_on := PackedFloat32Array()         # the ground's heights when that started: the mouse aims at them
var _stroke_planet: Node3D = null
var _strip := PanelContainer.new()             # bottom: what the lit tool can do
var _dock_title := Label.new()
var _more := Button.new()                      # opens the world's details
var _place_card := HBoxContainer.new()
var _graph_card := PanelContainer.new()
var _dock := PanelContainer.new()
var _tabs := TabContainer.new()
var _pause_btn := Button.new()
var _design_pick := OptionButton.new()
var _count := SpinBox.new()
var _radius := SpinBox.new()
var _mode_pick := OptionButton.new()
var _gene_pick := OptionButton.new()
var _marker := MeshInstance3D.new()
var _paint := CheckBox.new()
var _replace := CheckBox.new()
var _erase_card := HBoxContainer.new()
var _erase_radius := SpinBox.new()
var _erase_pick := OptionButton.new()
var _erase_how := OptionButton.new()
var _confirm := ConfirmationDialog.new()
var _confirm_all_worlds := false
var _brush := MeshInstance3D.new()             # ring on the ground: where the tool acts
var _hover := MeshInstance3D.new()             # Inspect: ring on the agent a click would pick
var _hover_timer := 0.0
var _hover_mouse := Vector2.INF
var _brush_mat := StandardMaterial3D.new()
var _dragging := false                         # left button held with a painting tool
var _last_dab := Vector3.INF                   # where the brush last acted (while dragging)
var _layer_box := VBoxContainer.new()          # legend, value under the mouse (layer on)
var _depth_row := HBoxContainer.new()          # a planet's layer: of the top block, or of the whole column
var _layer_card := PanelContainer.new()         # shown while a layer is on
var _layer_name := Label.new()
var _layer_btn := MenuButton.new()
var _layer_menus := {}                          # group -> its PopupMenu
var _legend_bar := TextureRect.new()
var _legend_max := Label.new()
var _legend_min := Label.new()
var _legend_note := Label.new()
var _readout := Label.new()
var _matter := 0.0
var _matter_timer := 0.0
var _yaw := 0.0
var _pitch := -0.9                             # below 0: looks down; above: up, from the ground
const EYE := 0.3                               # the camera's lowest height (m)
const PITCH_UP := 1.2                          # how far up it can look (about 70 degrees)
var _dist := 220.0
var _target := Vector3(100, 0, 100)
var _lift := 0.0                               # the ground's height there (followed smoothly)
## Play / control (EvoWorld.take_control): the world whose agent the keys drive (null: none)
const PLAY_LINE := 900000000                   # lineage of the Play entities
var _ctrl_world: EvoWorld = null
var _play_btn := Button.new()
var _ctrl_hint := Label.new()
var _ground_size := Vector2.ZERO               # of the shown world
var _air_at := -1                              # the planet's step the Cycles tab has seen
var _env: Environment
var _sky: ShaderMaterial = null                 # the sky of a style
var _sun := DirectionalLight3D.new()           # follows the world's light (day / night)


func _ready() -> void:
	runner.gpu_first = true
	designs = EvoDesigns.all()
	_build_world_scene()
	add_child(runner)
	view.runner = runner
	add_child(view)
	overlay.runner = runner
	add_child(overlay)
	for k in world_count:
		_add_world()
	if Land.chosen != null:                       # (from the terrain editor)
		_use_land(runner.worlds[0], Land.chosen)
		Land.chosen = null
	_build_ui()
	runner.worlds_changed.connect(_on_worlds_changed)
	_show_world(0)
	if not EvoDesignStudio.pending_genome.is_empty():   # from the studio run on its own
		_use_design(EvoDesignStudio.pending_name, EvoDesignStudio.pending_genome)
		EvoDesignStudio.pending_genome = PackedFloat32Array()


## World number k (from 0): empty, or a food chain (start_empty), each with its own seed; every 4th one has a
## brighter sun (a rule sweep). Change this to set what the worlds start with.
func _add_world() -> void:
	var k := runner.worlds.size()
	var start := []
	if not start_empty:
		for e in [["Grass", 60, 40.0], ["Grazer", 12, 15.0], ["Hunter", 3, 10.0]]:   # (saved designs of these names)
			if designs.has(e[0]):
				start.append([designs[e[0]], e[1], e[2]])
	if k % 4 == 3:
		runner.add_world("Bright sun %d" % (k + 1), k + 1, {"photo_rate": 2.0}, start)
	else:
		runner.add_world("Seed %d" % (k + 1), k + 1, {}, start)


func _remove_world() -> void:
	if runner.worlds.size() <= 1:
		return
	runner.remove_world(runner.worlds[runner.worlds.size() - 1])
	if shown >= runner.worlds.size():
		_show_world(runner.worlds.size() - 1)


## Worlds added or removed (replicate runs come and go): the shown one stays shown; gone,
## the first is.
func _on_worlds_changed() -> void:
	var k := runner.worlds.find(view.world)
	if k < 0:
		_refresh_world_pick()
		_show_world(0)
		return
	shown = k
	_refresh_world_pick()


func _refresh_world_pick() -> void:
	_world_pick.clear()
	for w in runner.worlds:
		_world_pick.add_item(w.name)
	_world_pick.select(clampi(shown, 0, runner.worlds.size() - 1))


func _show_world(k: int) -> void:
	runner.sync()
	shown = clampi(k, 0, runner.worlds.size() - 1)
	view.world = runner.worlds[shown]
	overlay.world = view.world
	graph.world = view.world
	inspector.world = view.world
	inspector.agent = -1
	perf.shown = shown
	settings.world = view.world
	strategies.world = view.world
	perturb.world = view.world
	planet_bar.world = view.world
	runs.world = view.world
	analysis.world = view.world
	_world_title.text = view.world.name
	_matter_timer = 0.0
	_world_pick.select(shown)


## Frames per second, in the top bar: orange under 30, red under 15.
func _show_fps(delta: float) -> void:
	_fps_timer -= delta
	if _fps_timer > 0.0:
		return
	_fps_timer = 0.25
	var n := int(Engine.get_frames_per_second())
	_fps.text = "%d FPS" % n
	_fps.modulate = Color(1, 1, 1, 0.75) if n >= 30 else (Color(1, 0.75, 0.35) if n >= 15 else Color(1, 0.45, 0.4))


func _process(delta: float) -> void:
	_move_camera(delta)
	_show_fps(delta)
	runner.sync()
	var w := view.world
	if w == null:
		return
	_update_control(delta)
	_matter_timer -= delta
	if _matter_timer <= 0.0:                      # (a loop over every agent: once a second)
		_matter_timer = 1.0
		_matter = 0.0
		for v in w.matter_totals():
			_matter += v
	var total := _matter
	var dead := PackedStringArray()
	for cause in w.deaths:
		dead.append("%s %d" % [cause, w.deaths[cause]])
	_more.text = "%s  %d s  ·  %d alive" % ["▾" if _info.get_parent().visible else "▸", int(w.time), _alive(w)]
	_info.text = "time %ds  ·  tick %d\nalive %d  ·  births %d\ndeaths: %s\nmatter %.1f" % [
			int(w.time), w.tick, _alive(w), w.births,
			", ".join(dead) if dead.size() > 0 else "none", total]
	_status_timer -= delta
	if _status_timer <= 0.0:
		_status_timer = 0.25
		var fps := Engine.get_frames_per_second()
		# Real speed: the steps the shown world actually did (the time budget may cut them)
		var speed := 0.0 if runner.paused else fps * w.steps_shown * runner.dt
		var limited := not runner.paused and not runner.fast and w.steps_shown < runner.steps_per_frame - 0.1
		_status.text = "%d FPS  ·  %.1f ms/step  ·  x%.1f%s" % [int(fps), w.step_ms, speed,
				"  (max for this load)" if limited else ""]
		_status.tooltip_text = ("Shown world: frames per second, time per step, speed vs real " +
				"time. 'Max for this load': the world can't do more steps in its time per frame " +
				"(Settings > Frame budget); the screen stays smooth, the world runs slower.")
		_status.modulate = Color(1, 0.55, 0.45) if runner.wait_ms > 4.0 and not runner.fast else Color(1, 1, 1, 0.75)
		if w.engine != null and w.engine.lost:
			_status.text = "GPU lost: switch to GDScript in Settings (back to where it was)"
			_status.tooltip_text = w.engine.error
			_status.modulate = Color(1, 0.55, 0.45)
	# Marker on the inspected agent
	var a := inspector.agent
	overlay.agent = a
	if a >= 0 and w.engine != null:               # GPU engine: fetch that one agent
		runner.sync()
		w.engine.pull_agent(w, a)
	_marker.visible = a >= 0 and a < w.pop.count and w.pop.state[a] != EvoPopulation.FREE
	if _marker.visible:
		_marker.global_position = w.pop.pos[a] + Vector3(0, view.ground(w.pop.pos[a]) + 0.05, 0)
		var s := maxf(w.pop.size[a], 0.3) * 1.4
		_marker.scale = Vector3(s, 1, s)
	_update_brush()
	_tend_brush(delta)
	_place_strip()
	_update_hover(get_process_delta_time())
	_update_layer_info()
	if w.size != _ground_size:
		_fit_ground(w.size)
	for other in runner.worlds:                   # (each world has its planet; the shown one is drawn)
		var v := runner.planet(other)
		if v != null:
			v.visible = other == w and v.land == w.land and land_editor == null
			v.scale = Vector3(w.size.x / v.world.n, 1.0, w.size.y / v.world.n) if v.world != null else Vector3.ONE
	var mine := runner.planet(w)
	loops_panel.use_rules(w.rules)
	if mine != null and mine.gpu != null:
		if loops_panel.gpu != mine.gpu:
			loops_panel.follow(mine.gpu, mine.stuff)
			_living.clear()
			_count_wait = 0.0
		if loops_panel.is_visible_in_tree() and mine.air_at != _air_at:
			_air_at = mine.air_at
			loops_panel.count(_air_at)
		_count_planet(mine, w, delta)
	_sun.light_energy = (0.15 + w.soil.light) * (2.9 if view.style == 1 else 1.0)


## For the Cycles panel: everything on the planet and in what lives on it, counted once a second (every 5 s while the panel is
## closed: its graph goes on).
func _count_planet(v: Node3D, w: EvoWorld, d: float) -> void:
	loops_panel.per_second = float(w.rules.get("planet_rate", 2.0))
	var seen := loops_panel.is_visible_in_tree()
	_count_wait = minf(_count_wait, 1.0 if seen else 5.0) - d
	if _count_wait > 0.0:
		return
	_count_wait = 1.0 if seen else 5.0
	_living_wait -= 1
	if _living_wait < 0 or _living.is_empty() or not seen:    # (every agent is counted: less often)
		_living_wait = 2
		runner.sync()
		_living = w.matter_parts().map(func(m: PackedFloat32Array):
			var u := PackedInt64Array()
			u.resize(24)
			for e in 4:                              # (as EvoPlanetRulesGpu.trade_roots gives them: sugar, water, ammonia, rock)
				u[[0, 1, 10, 4][e]] = roundi(m[e] * w.link.UNIT)
			return u)
	var at: int = v.gpu.steps
	var time := w.time
	var g: RefCounted = v.gpu
	v.gpu.tally(func(parts: Array):
		if loops_panel.gpu == g:
			loops_panel.take(at, parts, _living, time))


## The camera looks at all of the shown world (its size changed,
## or another world of another size is shown).
func _fit_ground(world_size: Vector2) -> void:
	_ground_size = world_size
	_target = Vector3(world_size.x * 0.5, 0, world_size.y * 0.5)
	_dist = clampf(maxf(world_size.x, world_size.y) * 1.1, 20.0, 2000.0)


# --- Scene -------------------------------------------------------------------------------

func _build_world_scene() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.08, 0.1, 0.12)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.6, 0.65)
	env.environment = e
	_env = e
	add_child(env)
	_sun.rotation = Vector3(-0.9, 0.6, 0.0)
	add_child(_sun)
	view.to_sun = _sun.basis.z
	view.style_changed.connect(_style_light)
	_style_light()
	var ring := TorusMesh.new()
	ring.inner_radius = 0.45
	ring.outer_radius = 0.5
	var rm := StandardMaterial3D.new()
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.albedo_color = Color(1, 1, 0.3)
	ring.material = rm
	_marker.mesh = ring
	_marker.visible = false
	add_child(_marker)
	# Brush ring: a thin torus of radius 1, scaled to the tool's radius
	var bring := TorusMesh.new()
	bring.inner_radius = 0.97
	bring.outer_radius = 1.0
	bring.rings = 48
	_brush_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_brush_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bring.material = _brush_mat
	_brush.mesh = bring
	_brush.visible = false
	add_child(_brush)
	var hring := TorusMesh.new()                  # (Inspect: the agent under the mouse)
	hring.inner_radius = 0.8
	hring.outer_radius = 1.0
	hring.rings = 48
	var hm := StandardMaterial3D.new()
	hm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	hm.albedo_color = Color(0.4, 1.0, 1.0)
	hm.no_depth_test = true                       # (seen through the leaves around it)
	hring.material = hm
	_hover.mesh = hring
	_hover.visible = false
	add_child(_hover)
	cam.far = 5000.0
	add_child(cam)
	cam.current = true


## Light, sky and shadows of the plants' style (EvoView.style; as in test_rendering.gd). None: a plain dark background.
func _style_light() -> void:
	var s := view.style
	PlanetView.style = s
	if s != 0 and _sky == null:
		_sky = ShaderMaterial.new()
		_sky.shader = Shader.new()
		_sky.shader.code = load("res://test_rendering/test_rendering.gd").SKY
		_env.sky = Sky.new()
		_env.sky.sky_material = _sky
		_env.sky.radiance_size = Sky.RADIANCE_SIZE_32
	if s != 0:
		_sky.set_shader_parameter("style", 5 if s == 1 else 3)
		_sky.set_shader_parameter("pixels", 90.0)
	_env.background_mode = Environment.BG_SKY if s != 0 else Environment.BG_COLOR
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = [Color(0.6, 0.6, 0.65), Color("9db4cc"), Color("b9cbe0")][s]
	_env.ambient_light_energy = [1.0, 0.8, 0.5][s]
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED if s == 2 else Environment.REFLECTION_SOURCE_BG
	_env.tonemap_mode = Environment.TONE_MAPPER_AGX if s == 1 else Environment.TONE_MAPPER_LINEAR
	_env.tonemap_exposure = 1.3 if s == 1 else 1.0
	_env.adjustment_enabled = s == 1
	_env.adjustment_saturation = 1.15
	_env.adjustment_contrast = 1.06
	_sun.light_color = [Color.WHITE, Color("ffe9c8"), Color("fff0d2")][s]
	_sun.shadow_enabled = s != 0                  # (only the close plants and the ground cast one)
	_sun.shadow_opacity = 1.0 if s == 1 else 0.8
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_sun.directional_shadow_max_distance = 80.0


func _move_camera(delta: float) -> void:
	var f := Vector3(sin(_yaw), 0, cos(_yaw))
	var r := Vector3(cos(_yaw), 0, -sin(_yaw))
	var dir := Vector3.ZERO
	if not _typing() and _ctrl_world == null:     # (controlling: the keys drive the agent)
		if Input.is_physical_key_pressed(KEY_W): dir -= f
		if Input.is_physical_key_pressed(KEY_S): dir += f
		if Input.is_physical_key_pressed(KEY_A): dir -= r
		if Input.is_physical_key_pressed(KEY_D): dir += r
	if dir != Vector3.ZERO:
		_target += dir.normalized() * _dist * 0.6 * delta
	# Around the target, looking at it; at the ground it goes no lower than EYE and looks along
	# its tilt: level, then up
	var down := minf(_pitch, 0.0)
	var at := _target + Vector3(sin(_yaw) * cos(down), -sin(down), cos(_yaw) * cos(down)) * _dist
	_lift = lerpf(_lift, view.ground(_target), 1.0 - exp(-8.0 * delta))
	at.y = maxf(at.y + _lift, view.ground(at) + EYE)
	cam.global_position = at
	cam.look_at(at + Vector3(-sin(_yaw) * cos(_pitch), sin(_pitch), -cos(_yaw) * cos(_pitch)))


# --- Play / control ------------------------------------------------------------------------

## Play: a new entity (a grazer, 1 m x 1 m: EvoDesigns.PLAYER) where the camera looks, driven by the keys; it
## never starves nor dies of old age. Pressed again: let go.
func _play() -> void:
	if _ctrl_world != null:
		_release()
		return
	runner.sync()
	var w := view.world
	var at := w.wrap_pos(Vector3(_target.x, 0.0, _target.z))
	var me := EvoGenome.make(EvoDesigns.PLAYER)   # (the player: a grazer, 1 m x 1 m)
	if w.place(me, at, 1, 0.0, PLAY_LINE) <= 0:
		_ctrl_hint.text = "Could not place it here (the world is full?)"
		_ctrl_hint.visible = true
		return
	_control(_find_line(w, PLAY_LINE), true)


## The newest living agent of a lineage (-1: none).
func _find_line(w: EvoWorld, line: int) -> int:
	if w.engine != null:
		return w.engine.find_lineage(w, line)
	var best := -1
	for i in w.pop.count:
		if w.pop.state[i] == EvoPopulation.ALIVE and w.pop.lineage[i] == line 				and (best < 0 or w.pop.born[i] >= w.pop.born[best]):
			best = i
	return best


## The keys drive agent i of the shown world (immortal: can't starve or die of old age).
func _control(i: int, immortal: bool) -> void:
	runner.sync()
	_release()
	if i < 0:
		return
	var w := view.world
	w.take_control(i, immortal)
	_ctrl_world = w
	_dist = 10.0                                  # (right above it, looking down: right drag tilts)
	_pitch = -1.55
	_play_btn.text = "Stop"
	_play_btn.button_pressed = true
	_ctrl_hint.text = ("%s · WASD move · right drag look · wheel zoom · Esc let go" %
			("Playing" if immortal else "Agent #%d (can die)" % i))
	_ctrl_hint.visible = true


func _release(why := "") -> void:
	if _ctrl_world != null:
		runner.sync()
		_ctrl_world.take_control(-1)
	_ctrl_world = null
	_play_btn.text = "Play"
	_play_btn.set_pressed_no_signal(false)
	_ctrl_hint.text = why
	_ctrl_hint.visible = why != ""
	if why != "":
		get_tree().create_timer(3.0).timeout.connect(func():
			if _ctrl_world == null:
				_ctrl_hint.visible = false)


## Each frame (worlds synced): the keys -> its wanted direction; the camera follows it.
func _update_control(delta: float) -> void:
	if _ctrl_world == null:
		return
	if _ctrl_world != view.world:
		_release()
		return
	var st := _ctrl_world.control_state()
	if not st[0]:
		_release("It died (or is gone).")
		return
	var p: Vector3 = st[1] + Vector3(0, 0.5, 0)   # (centred on its body, not its feet)
	var d := p - _target
	if absf(d.x) > _ctrl_world.size.x * 0.5 or absf(d.z) > _ctrl_world.size.y * 0.5:
		_target = p                               # (across the world's edge: no long glide)
	else:
		_target = _target.lerp(p, minf(1.0, delta * 8.0))
	var f := Vector2(sin(_yaw), cos(_yaw))        # (the camera looks along -f)
	var r := Vector2(cos(_yaw), -sin(_yaw))
	var dir := Vector2.ZERO
	if not _typing():
		if Input.is_physical_key_pressed(KEY_W): dir -= f
		if Input.is_physical_key_pressed(KEY_S): dir += f
		if Input.is_physical_key_pressed(KEY_A): dir -= r
		if Input.is_physical_key_pressed(KEY_D): dir += r
	_ctrl_world.control = dir.normalized()


func _typing() -> bool:
	var f := get_viewport().gui_get_focus_owner()
	return f is LineEdit or f is SpinBox or land_editor != null


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_F3:
			_toggle_tab(perf)
			return
		if event.physical_keycode == KEY_L and not _typing():   # next layer (Shift: previous)
			var n := EvoOverlay.LAYERS.size()
			var to := overlay.layer
			while true:
				to = posmod(to + (-1 if event.shift_pressed else 1), n)
				if not EvoOverlay.asleep(to):
					break
			_set_layer(to)
			return
		if event.physical_keycode == KEY_SPACE and not _typing():
			_pause_btn.button_pressed = not _pause_btn.button_pressed
			return
		if event.physical_keycode == KEY_ESCAPE:                # let go, else no tool
			if _ctrl_world != null:
				_release()
				return
			_set_tool(TOOL_NONE)
			return
	if event is InputEventMouseButton and event.pressed:
		if _over_ui():
			return                                    # (a menu that didn't use it: not the world)
		if _tool == TOOL_TERRAIN and event.ctrl_pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			brush.radius.value *= 1.15 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 0.87
			return
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP: _dist = maxf(_dist * 0.9, 1.0)
			MOUSE_BUTTON_WHEEL_DOWN: _dist = minf(_dist * 1.1, 8000.0)
			MOUSE_BUTTON_LEFT:
				_dragging = _tool == TOOL_ERASE or (_tool == TOOL_PLACE and _paint.button_pressed)
				_last_dab = Vector3.INF
				if _tool == TOOL_TERRAIN:
					_start_stroke(event.position)
				else:
					_click(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = false                         # (released)
	elif event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			_yaw -= event.relative.x * 0.005
			_pitch = clampf(_pitch - event.relative.y * 0.005, -1.55, PITCH_UP)
		if _dragging and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_click(event.position)


## The mouse is over a menu or panel. (Panels let the wheel and clicks they don't use pass
## on to _unhandled_input: without this, scrolling a menu would zoom the world too.)
func _over_ui() -> bool:
	return get_viewport().gui_get_hovered_control() != null


## The point of the ground under a screen position, or null.
func _ground_at(screen: Vector2):
	if view.world != null and view.world.link != null and view.world.link.ready(view.world):
		var got: Array = view.world.land.hit(cam.project_ray_origin(screen), cam.project_ray_normal(screen), view.world.size,
				_stroke_on if _stroke else PackedFloat32Array())
		return got[1] if got[0] else null
	return null                                   # (its planet is being made)


## The Terrain tool, held down from here on.
func _start_stroke(screen: Vector2) -> void:
	var v := runner.planet(view.world)
	var hit = _ground_at(screen)
	if hit == null or v.gpu == null:
		return
	_stroke_planet = v
	_stroke_on = view.world.land.heights.duplicate()
	if not brush.start(v, _on_planet(v, view.world.wrap_pos(hit))):
		brush.said.text = "Obsidian can't be raised or dug: add an element on it"
	_stroke = true
	if brush.tool == BrushBar.ELEMENT:           # (a quick click too)
		sculpt(view.world.wrap_pos(hit), 0.0)


## Each frame: the Terrain tool's ring, what is under it, and its work while the button is held.
func _tend_brush(d: float) -> void:
	var v := runner.planet(view.world)
	if _stroke and (_tool != TOOL_TERRAIN or v != _stroke_planet or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)):
		_stroke = false
	if v == null or v.gpu == null or v.land != view.world.land:
		return
	var hit = null
	if _tool == TOOL_TERRAIN and land_editor == null and (_stroke or not _over_ui()):
		hit = _ground_at(_mouse())
	var looks: bool = hit != null and brush.tool == BrushBar.INSPECT
	var b := PlanetView.NOWHERE
	if looks:
		var in_ := v.global_transform.affine_inverse()
		b = v.block_at(in_ * cam.project_ray_origin(_mouse()), in_.basis * cam.project_ray_normal(_mouse()), in_ * hit)
	tile.tend(v, b, _mouse(), d)
	if hit == null or looks:
		v.brush(Vector3.ZERO, 0.0)
		if _tool == TOOL_TERRAIN and not _stroke:
			_say_brush(("Units per block: 100 fill it" if looks else "Point at a block") if brush.tool == BrushBar.INSPECT else "Pick a tool or an element" if brush.tool == BrushBar.NONE else "Hold the left button on the ground. No undo: Save first")
		return
	var at := view.world.wrap_pos(hit)
	var p := _on_planet(v, at)
	v.brush(p, 0.0 if brush.tool == BrushBar.NONE else brush.radius.value * brush.reach, brush.colour())
	if _stroke:
		sculpt(at, minf(d, 0.05))
	var l: RefCounted = v.land
	var k: int = l.point_at(p.x - 0.5, p.z - 0.5, Vector2(l.size, l.size))
	var t := "Here: %.0f m" % (l.heights[k] - 1.0)
	if brush.tool == BrushBar.ELEMENT:
		t += ", %d atoms of %s in the top block" % [l.atoms(k, brush.element), MatterPanel.called(brush.element)]
	elif BrushBar.DOES.has(brush.tool):
		t += "  ·  " + BrushBar.DOES[brush.tool]
	_say_brush(t)


func _say_brush(t: String) -> void:
	brush.said.text = planet_bar.news if planet_bar.news != "" else t
	brush.said.tooltip_text = brush.said.text


func _mouse() -> Vector2:
	return get_viewport().get_mouse_position()


## The Terrain tool at p for d seconds, on the shown world's planet.
func sculpt(p: Vector3, d: float) -> void:
	var v := runner.planet(view.world)
	brush.hand(v, _on_planet(v, p), d)


## A place of the shown world (m) in the blocks of its planet, which is stretched over it.
func _on_planet(v: Node3D, p: Vector3) -> Vector3:
	var by: float = v.land.N / view.world.size.x
	brush.reach = by
	return Vector3(p.x * by, p.y, p.z * v.land.N / view.world.size.y)


## The brush's radius for the current tool (Place: its spread; Erase: its radius).
func _brush_radius() -> float:
	return _erase_radius.value if _tool == TOOL_ERASE else _radius.value


## The ring under the mouse, for Place and Erase (hidden over the UI).
func _update_brush() -> void:
	_brush.visible = false
	if _tool in [TOOL_INSPECT, TOOL_NONE, TOOL_TERRAIN] or _over_ui():
		return
	var hit = _ground_at(get_viewport().get_mouse_position())
	if hit == null:
		return
	var r := maxf(_brush_radius(), 0.5)
	_brush_mat.no_depth_test = true               # (flat over the hills: seen through them)
	_brush.visible = true
	_brush.global_position = hit + Vector3(0, 0.08, 0)
	_brush.scale = Vector3(r, 1, r)
	_brush_mat.albedo_color = Color(1, 0.35, 0.3, 0.85) if _tool == TOOL_ERASE else Color(0.5, 1, 0.5, 0.7)


## Inspect: the agent drawn under this screen point (EvoView.pick; -1: none).
## GPU: that one agent is read back.
func _pick_at(w: EvoWorld, screen: Vector2) -> int:
	var i := view.pick(cam, screen)
	if w.engine != null:
		w.engine.pull_agent(w, i)
	return i


## Inspect: a ring on the agent a click would pick (on a plant's crown, at its top), a few
## times a second while the mouse moves over the world.
func _update_hover(delta: float) -> void:
	if _tool != TOOL_INSPECT or _over_ui():
		_hover.visible = false
		_hover_mouse = Vector2.INF
		return
	_hover_timer -= delta
	var m := get_viewport().get_mouse_position()
	if _hover_timer > 0.0 or (m == _hover_mouse and runner.paused):
		return                                    # (paused and still: nothing to update)
	_hover_timer = 0.12
	_hover_mouse = m
	_hover_at(m)


## The ring on the agent a click at this screen point would pick (hidden if none).
func _hover_at(m: Vector2) -> void:
	var w := view.world
	if w == null:
		_hover.visible = false
		return
	runner.sync()
	var i := _pick_at(w, m)
	_hover.visible = i >= 0 and i < w.pop.count and w.pop.state[i] != EvoPopulation.FREE
	if not _hover.visible:
		return
	var p := w.pop.pos[i]
	var r := maxf(w.pop.size[i], 0.3) * 0.75
	var up := view.ground(p)
	var y := p.y + up + 0.08
	var G := w.pop.genes
	if w.pop.state[i] == EvoPopulation.ALIVE and w.pop.tier[i] == 0 \
			and w.pop.genome[i * G + EvoRegistry.index_of("photo")] > 0.05:
		var bd := EvoLight.body(w.pop.genome, i * G, w.pop.size[i], w.light.lme)
		r = maxf(bd.z, 0.3) * 1.08                # its crown's edge, at its top
		y = p.y + up + bd.w
	_hover.global_position = Vector3(p.x, y, p.z)
	r = maxf(r, cam.global_position.distance_to(_hover.global_position) * 0.012)   # (seen from far too)
	_hover.scale = Vector3(r, 1, r)


func _click(screen: Vector2) -> void:
	if _tool == TOOL_NONE:
		return
	if _tool == TOOL_INSPECT:                     # (what is drawn there, not the ground behind it)
		if view.world == null:
			return
		runner.sync()
		inspector.agent = _pick_at(view.world, screen)
		if inspector.agent >= 0:
			_open_tab(inspector)
		return
	var hit = _ground_at(screen)
	if hit == null:
		return
	hit.y = 0.0                                   # (the worlds are flat inside: the terrain is drawn)
	if _dragging:
		# Painting: act again only once the mouse has moved about a brush radius
		var gap := maxf(_brush_radius(), 1.0) * 0.8
		if _last_dab != Vector3.INF and view.world.delta(_last_dab, hit).length() < gap:
			return
		_last_dab = hit
	runner.sync()
	var w := view.world
	if _tool == TOOL_PLACE:
		if _design_pick.selected < 0:
			return                                # (no design saved yet)
		var dname := _design_pick.get_item_text(_design_pick.selected)
		w.place(designs[dname], hit, int(_count.value), _radius.value, _design_pick.selected,
				_replace.button_pressed)
	elif _tool == TOOL_ERASE:
		w.erase(hit, _erase_radius.value, _erase_pick.selected, _erase_how.selected == 0)
	view.redraw_now()                             # (shown at once, paused too)


# --- UI ----------------------------------------------------------------------------------
# Top bar: worlds, run, tools, panels. Left: the world, placing, the graph. Right: one dock
# with tabs (Designer, Inspect, Settings, Perf), opened from the bar, closed again with the
# same button.

const DOCK_W := 510.0
const LEFT_W := 340.0


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var root := Control.new()
	root.theme = EvoTheme.make()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	_ctrl_hint.visible = false                    # (Play / control: what the keys do)
	_ctrl_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ctrl_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ctrl_hint.add_theme_font_size_override("font_size", 15)
	_ctrl_hint.add_theme_color_override("font_color", Color(1, 0.9, 0.5))
	_ctrl_hint.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_ctrl_hint.add_theme_constant_override("outline_size", 6)
	root.add_child(_ctrl_hint)
	_ctrl_hint.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_KEEP_WIDTH, 24)
	_ctrl_hint.offset_left = -160                 # (right of the graph card)
	_ctrl_hint.offset_right = 640
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# --- Top bar
	var bar := PanelContainer.new()
	root.add_child(bar)
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE, 8)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	bar.add_child(row)

	for w in runner.worlds:
		_world_pick.add_item(w.name)
	_world_pick.tooltip_text = "The world shown (the others keep running)"
	_world_pick.custom_minimum_size.x = 84
	_world_pick.item_selected.connect(_show_world)
	row.add_child(_world_pick)
	row.add_child(_button("+", "Add a world", func():
		runner.sync()
		_add_world()))
	row.add_child(_button("−", "Remove the last world", _remove_world))
	row.add_child(VSeparator.new())

	_pause_btn.text = "Pause"
	_pause_btn.toggle_mode = true
	_pause_btn.tooltip_text = "Pause every world (Space)"
	_pause_btn.toggled.connect(func(on: bool):
		runner.paused = on
		_pause_btn.text = "Run" if on else "Pause")
	row.add_child(_pause_btn)
	var speed_label := Label.new()
	speed_label.text = "Speed %d" % runner.steps_per_frame
	speed_label.custom_minimum_size.x = 58
	row.add_child(speed_label)
	var speed := HSlider.new()
	speed.min_value = 0
	speed.max_value = 60
	speed.value = runner.steps_per_frame
	speed.custom_minimum_size.x = 60
	speed.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	speed.tooltip_text = ("Most steps per frame, for every world. Heavy worlds may do fewer: " +
			"they get a time budget per frame so the screen stays smooth")
	speed.value_changed.connect(func(v: float):
		runner.steps_per_frame = int(v)
		speed_label.text = "Speed %d" % int(v))
	row.add_child(speed)
	var fast := Button.new()
	fast.text = "Fast"
	fast.toggle_mode = true
	fast.tooltip_text = ("Fast: as many steps as fit in ~%d ms per frame, no speed cap; plants " +
			"redrawn every 2 s. Fewer frames per second, much more simulated time. Same results.") % int(EvoRunner.FAST_BUDGET_MS)
	fast.toggled.connect(func(on: bool):
		runner.fast = on
		view.still_every = 2.0 if on else 0.5
		speed.editable = not on
		speed_label.modulate = Color(1, 1, 1, 0.4) if on else Color.WHITE)
	row.add_child(fast)
	_dt_label.tooltip_text = "Simulated seconds per step (also in Settings)"
	_dt_slider.min_value = 0
	_dt_slider.max_value = DT_CHOICES.size() - 1
	_dt_slider.step = 1
	_dt_slider.custom_minimum_size.x = 90
	_dt_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_dt_slider.tooltip_text = ("Step length (dt): simulated seconds per step. Bigger = fewer " +
			"steps for the same simulated time (faster), but coarser: plants mostly fine, " +
			"movers jump further and react later. 1/30 s: the default")
	_dt_slider.value_changed.connect(func(v: float):
		runner.sync()
		runner.dt = DT_CHOICES[int(v)])
	runner.timing_changed.connect(_show_dt)
	_show_dt()
	row.add_child(VSeparator.new())

	for k in 4:
		var b := Button.new()
		b.text = ["Place", "Erase", "Inspect", "Terrain"][k]
		b.tooltip_text = ["Left click places the chosen design (drag to paint, if Paint is on)",
				"Left click / drag erases the life under the brush",
				"Left click selects an agent",
				"Changes the living planet: hold the left button to raise, dig, or add and remove elements"][k] + ".  Click again (or Esc): no tool"
		b.toggle_mode = true
		# Click the lit one again: no tool. (_set_tool keeps only one lit.)
		b.toggled.connect(func(on: bool): _set_tool(k if on else TOOL_NONE))
		_tool_btns.append(b)
		row.add_child(b)
	_play_btn.text = "Play"
	_play_btn.toggle_mode = true
	_play_btn.tooltip_text = ("Play: a new entity where the camera looks, driven by you in third " +
			"person (WASD; right drag: look; wheel: zoom). It never starves nor dies of old age. " +
			"Any agent: Inspect it, then Control. Esc or Stop: let go")
	_play_btn.pressed.connect(_play)
	row.add_child(_play_btn)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_status.add_theme_font_size_override("font_size", 12)
	_status.tooltip_text = "Shown world: frames per second, time per step, speed vs real time"
	_status.mouse_filter = Control.MOUSE_FILTER_PASS
	_fps.custom_minimum_size.x = 58               # (the bar doesn't move as it changes)
	_fps.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_fps.mouse_filter = Control.MOUSE_FILTER_PASS
	_fps.tooltip_text = "Images per second. Orange: under 30, red: under 15. More in Panels > Performance (F3)"
	row.add_child(_fps)
	_build_layer_menu(row)
	var graph_btn := _button("Graph", "Show / hide the graph", func(): _graph_card.visible = not _graph_card.visible)
	row.add_child(graph_btn)
	row.add_child(_button("Designer", "Design agents: genes, their costs, a test bench", _open_studio))
	row.add_child(_button("Settings", "Show / hide the settings: the world's rules, light, size, engine", func(): _toggle_tab(settings)))
	var panels := MenuButton.new()
	panels.text = "Panels  ▾"
	panels.flat = false
	panels.tooltip_text = "Strategies, the planet's elements and cycles..."
	row.add_child(panels)
	var pop := panels.get_popup()
	var list := [["Elements", matter_panel], ["Cycles", loops_panel], [],
			["Strategies", strategies], ["Runs", runs], ["Analysis (big window)", analysis], ["Perturb", perturb], [],
			["Inspect", inspector], ["Performance (F3)", perf]]
	for x in list:
		if x.is_empty():
			pop.add_separator()
		else:
			pop.add_item(x[0])
	pop.index_pressed.connect(func(k: int):
		if list[k][1] == analysis:
			_toggle_analysis()
		else:
			_toggle_tab(list[k][1]))

	# --- Left column: the world, placing
	var left := VBoxContainer.new()
	left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left.add_theme_constant_override("separation", 8)
	root.add_child(left)
	left.position = Vector2(8, 58)                # (under the top bar)
	left.custom_minimum_size.x = LEFT_W

	var wcard := PanelContainer.new()             # one line; a click opens the rest
	wcard.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	left.add_child(wcard)
	var wcol := VBoxContainer.new()
	wcard.add_child(wcol)
	_more.flat = true
	_more.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_more.focus_mode = Control.FOCUS_NONE
	_more.tooltip_text = "Open / close the world's details"
	wcol.add_child(_more)
	var facts := VBoxContainer.new()
	facts.visible = false
	wcol.add_child(facts)
	_more.pressed.connect(func():
		facts.visible = not facts.visible
		wcard.reset_size())
	facts.add_child(_world_title)
	for l in [_info, _status]:
		l.add_theme_font_size_override("font_size", 12)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = LEFT_W - 24
		facts.add_child(l)
	var drow := HBoxContainer.new()
	drow.add_child(_dt_label)
	drow.add_child(_dt_slider)
	facts.add_child(drow)
	var hint := Label.new()
	hint.text = "Camera: WASD · wheel · right drag\nPause: Space   Layers: L"
	hint.add_theme_font_size_override("font_size", 11)
	hint.modulate = Color(1, 1, 1, 0.5)
	facts.add_child(hint)

	_build_layer_card(left)
	# --- Bottom: the lit tool's options, in a row
	root.add_child(_strip)
	_strip.visible = false
	var rows := VBoxContainer.new()
	_strip.add_child(rows)
	rows.add_child(_place_card)
	rows.add_child(_erase_card)
	rows.add_child(planet_bar)
	rows.add_child(brush)
	brush.live(true)
	brush.remove_child(brush.said)                # (its line goes beside the planet's buttons)
	planet_bar.row.add_child(brush.said)
	brush.said.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brush.said.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	brush.add_child(planet_bar.row)
	planet_bar.runner = runner
	planet_bar.world = view.world
	planet_bar.edit_asked.connect(_open_land_editor)
	tile.formula = brush.formula
	root.add_child(tile)
	brush.out.queue_free()                        # (no undo here: not all of an element at once)
	var pgrid := _place_card
	pgrid.add_child(_label("Design"))
	_refresh_designs()
	_design_pick.custom_minimum_size.x = 150
	_design_pick.clip_text = true
	_design_pick.fit_to_longest_item = false
	pgrid.add_child(_design_pick)
	pgrid.add_child(_label("How many"))
	_count.min_value = 1
	_count.max_value = 5000
	_count.value = 10
	_count.tooltip_text = "Agents placed per click (per brush dab when painting)"
	pgrid.add_child(_count)
	pgrid.add_child(_label("Spread (m)"))
	_radius.min_value = 0
	_radius.max_value = 100
	_radius.value = 8
	_radius.tooltip_text = "Scattered at random within this radius of the click"
	pgrid.add_child(_radius)
	_paint.text = "drag to paint"
	_paint.tooltip_text = "Hold the left button and drag: places again every time the brush moves about its spread"
	pgrid.add_child(_paint)
	_replace.text = "replace plants"
	_replace.tooltip_text = ("Removes the plants rooted in the tiles where the new ones land " +
			"(bodies back to the soil): place anywhere, under a canopy or in a full carpet. " +
			"Off: a plant isn't placed inside another plant (rule exclusion)")
	pgrid.add_child(_replace)

	# --- Erase card (Erase tool)
	var egrid := _erase_card
	egrid.add_child(_label("What"))
	for t in ["Everything", "Plants", "Animals (movers)", "Corpses"]:   # = EvoWorld.Pick
		_erase_pick.add_item(t)
	egrid.add_child(_erase_pick)
	egrid.add_child(_label("How"))
	_erase_how.add_item("Remove")
	_erase_how.add_item("Kill")
	_erase_how.tooltip_text = "Remove: the body goes back to the soil. Kill: leaves corpses. Either way no matter is lost: removed bodies go to the soil at once, corpses decay into it"
	egrid.add_child(_erase_how)
	egrid.add_child(_label("Brush (m)"))
	_erase_radius.min_value = 0.5
	_erase_radius.max_value = 100
	_erase_radius.step = 0.5
	_erase_radius.value = 10
	_erase_radius.tooltip_text = "Erases within this radius of the mouse (click, or hold and drag)"
	egrid.add_child(_erase_radius)
	var erow := _erase_card
	erow.add_child(_button("Clear world", "Erase what is picked above in the whole shown world",
			_ask_clear.bind(false)))
	erow.add_child(_button("Clear all", "Erase what is picked above in every world",
			_ask_clear.bind(true)))
	_confirm.confirmed.connect(_clear)
	root.add_child(_confirm)

	# --- Graph (bottom left)
	root.add_child(_graph_card)
	_graph_card.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 8)
	_graph_card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var gcol := VBoxContainer.new()
	_graph_card.add_child(gcol)
	var grow := HBoxContainer.new()
	gcol.add_child(grow)
	for m in ["population", "behaviour", "gene", "soil", "strategies", "strategies biomass"]:
		_mode_pick.add_item(m)
	_mode_pick.item_selected.connect(func(k: int):
		var m := _mode_pick.get_item_text(k)
		graph.strat_biomass = m == "strategies biomass"
		graph.mode = "strategies" if m.begins_with("strategies") else m
		_gene_pick.visible = graph.mode == "gene")
	grow.add_child(_mode_pick)
	for g in EvoRegistry.GENES:
		_gene_pick.add_item(g["label"])
	_gene_pick.item_selected.connect(func(k: int): graph.gene = k)
	_gene_pick.custom_minimum_size.x = 90
	_gene_pick.clip_text = true
	_gene_pick.fit_to_longest_item = false
	_gene_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gene_pick.visible = false
	grow.add_child(_gene_pick)
	var compare := CheckBox.new()
	compare.text = "all worlds"
	compare.toggled.connect(func(on: bool): graph.compare_worlds = on)
	grow.add_child(compare)
	var log_box := CheckBox.new()
	log_box.text = "log"
	log_box.tooltip_text = "Log scale (up): small numbers show too, e.g. a rare strategy coming back"
	log_box.toggled.connect(func(on: bool): graph.log_scale = on)
	grow.add_child(log_box)
	grow.add_child(_close_button("Hide the graph (the Graph button shows it again)",
			func(): _graph_card.visible = false))
	graph.runner = runner
	graph.custom_minimum_size = Vector2(LEFT_W - 20, 150)
	gcol.add_child(graph)
	_graph_card.visible = false                   # (the Graph button)

	# --- Right dock (tabs), closed at the start
	root.add_child(_dock)
	_dock.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE, Control.PRESET_MODE_MINSIZE, 8)
	_dock.offset_top = 58
	_dock.offset_left = -DOCK_W - 8
	_dock.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_dock.visible = false
	var dcol := VBoxContainer.new()
	_dock.add_child(dcol)
	var dhead := HBoxContainer.new()
	dcol.add_child(dhead)
	_dock_title.add_theme_font_size_override("font_size", 16)
	_dock_title.add_theme_color_override("font_color", EvoTheme.ACCENT)
	_dock_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dhead.add_child(_dock_title)
	dhead.add_child(_close_button("Close this panel", func(): _dock.visible = false))
	_tabs.tabs_visible = false                    # (the Panels menu picks)
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dcol.add_child(_tabs)
	loops_panel.full = true
	for tab in [inspector, settings, perf, strategies, perturb, runs, matter_panel, loops_panel]:
		var c: Control = tab
		c.add_theme_stylebox_override("panel", StyleBoxEmpty.new())  # (the dock draws it)
		_tabs.add_child(c)
	_tabs.set_tab_title(0, "Inspect")
	_tabs.set_tab_title(1, "Settings")
	_tabs.set_tab_title(2, "Perf")
	_tabs.set_tab_title(3, "Strategies")
	_tabs.set_tab_title(4, "Perturb")
	_tabs.set_tab_title(5, "Runs")
	_tabs.set_tab_title(6, "Elements")
	_tabs.set_tab_title(7, "Cycles")
	loops_panel.map.connect(func(e: int):
		for k in EvoOverlay.LAYERS.size():
			if e >= 0 and EvoOverlay.LAYERS[k][1] == "earth" and EvoOverlay.LAYERS[k][2] == e:
				_set_layer(k)
		if e < 0 and EvoOverlay.LAYERS[overlay.layer][1] == "earth":
			_set_layer(0))
	runs.runner = runner
	runs.world = view.world
	runs.strategies = strategies
	settings.strategies = strategies
	strategies.open_runs.connect(func(): _open_tab(runs))
	perturb.runner = runner
	perturb.world = view.world
	strategies.runner = runner
	strategies.view = view
	strategies.world = view.world
	strategies.open_design.connect(func(n: String, g: PackedFloat32Array):
		studio.edit(n, g)
		_open_studio())
	inspector.world = view.world
	settings.runner = runner
	settings.view = view
	perf.runner = runner
	perf.shown = shown
	# The design studio: its own layer, over everything
	var studio_layer := CanvasLayer.new()
	studio_layer.layer = 10
	add_child(studio_layer)
	studio.embedded = true
	studio.visible = false
	studio_layer.add_child(studio)
	var analysis_layer := CanvasLayer.new()
	analysis_layer.layer = 9                      # (under the studio: "Open in the studio" shows over it)
	add_child(analysis_layer)
	analysis.visible = false
	analysis_layer.add_child(analysis)
	analysis.runner = runner
	analysis.world = view.world
	analysis.world_view = view
	strategies.open_analysis.connect(func():
		analysis.world = view.world
		analysis.visible = true
		analysis.refresh())
	analysis.selected.connect(func(ln: int): strategies._select(ln))
	analysis.open_design.connect(func(n: String, g: PackedFloat32Array):
		studio.edit(n, g)
		_open_studio())
	studio.design_saved.connect(func(_n):
		_refresh_designs()
		strategies.refresh_designs())
	studio.design_deleted.connect(func(_n): strategies.refresh_designs())
	studio.design_deleted.connect(func(n):
		designs.erase(n)
		_refresh_designs())
	studio.use_design.connect(_use_design)
	inspector.copy_requested.connect(_copy_agent)
	inspector.control_requested.connect(func(): _control(inspector.agent, false))

	_set_tool(TOOL_NONE)


## Ground layers: which grid to draw, how see-through, cell borders, the legend and the
## value of the cell under the mouse.
func _build_layer_card(parent: Control) -> void:
	var card := _layer_card
	parent.add_child(card)
	card.visible = false
	var col := _fold_card(card, "Ground layer")
	var row := HBoxContainer.new()
	col.add_child(row)
	_layer_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_layer_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(_layer_name)
	row.add_child(_button("✕", "Layer off (L / Shift+L: next / previous layer)", func(): _set_layer(0)))

	col.add_child(_layer_box)
	_layer_box.visible = false
	var orow := HBoxContainer.new()
	_layer_box.add_child(orow)
	orow.add_child(_label("Opacity"))
	var op := HSlider.new()
	op.min_value = 0.1
	op.max_value = 1.0
	op.step = 0.05
	op.value = overlay.opacity
	op.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	op.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	op.value_changed.connect(func(v: float): overlay.opacity = v)
	orow.add_child(op)
	var lines := CheckBox.new()
	lines.text = "cell borders"
	lines.toggled.connect(func(on: bool): overlay.lines = on)
	orow.add_child(lines)
	_layer_box.add_child(_depth_row)
	var depth := ButtonGroup.new()
	for whole in [false, true]:
		var b := Button.new()
		b.text = "Whole depth" if whole else "Top block"
		b.tooltip_text = ("Adds up all the blocks under each point, from the obsidian to the water's surface: groundwater, deep lakes, what is buried" if whole
				else "The ground's top block, and what is on it")
		b.toggle_mode = true
		b.button_group = depth
		b.button_pressed = whole == overlay.whole
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func(): overlay.whole = whole)
		_depth_row.add_child(b)
	# Legend: 0 [colour scale] max
	var lrow := HBoxContainer.new()
	_layer_box.add_child(lrow)
	_legend_min.text = "0"
	lrow.add_child(_legend_min)
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.25, 0.5, 0.75, 1.0])
	grad.colors = PackedColorArray(EvoOverlay.RAMP)
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.width = 256
	gt.height = 8
	_legend_bar.texture = gt
	_legend_bar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_legend_bar.stretch_mode = TextureRect.STRETCH_SCALE
	_legend_bar.custom_minimum_size = Vector2(0, 12)
	_legend_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_legend_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lrow.add_child(_legend_bar)
	_legend_max.custom_minimum_size.x = 70
	lrow.add_child(_legend_max)
	for l in [_legend_note, _readout]:
		l.add_theme_font_size_override("font_size", 11)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = LEFT_W - 24
		_layer_box.add_child(l)
	_legend_note.modulate = Color(1, 0.8, 0.5)


func _set_layer(k: int) -> void:
	overlay.layer = k
	_layer_box.visible = k != 0
	_layer_card.visible = k != 0
	_layer_name.text = EvoOverlay.LAYERS[k][0]
	_depth_row.visible = EvoOverlay.has_whole(k)
	# The menu: the layer's name on it, and ticked in its list
	var short: String = "Layers" if k == 0 else String(EvoOverlay.LAYERS[k][0]).trim_prefix("Element: ")
	_layer_btn.text = (short if short.length() <= 16 else short.left(15).strip_edges() + "…") + "  ▾"      # (the bar has little room; the card says it whole)
	_layer_btn.get_popup().set_item_checked(0, k == 0)
	for g in _layer_menus:
		var pop: PopupMenu = _layer_menus[g]
		for x in pop.item_count:
			pop.set_item_checked(x, pop.get_item_id(x) == k)


## The Layers menu: none, then a list per type of layer (elements, roots, scent, life, light); and what is drawn.
func _build_layer_menu(row: Control) -> void:
	_layer_btn.text = "Layers  ▾"
	_layer_btn.flat = false
	_layer_btn.tooltip_text = "Colours on the ground (L / Shift+L: next / previous layer), and what is drawn"
	row.add_child(_layer_btn)
	var top := _layer_btn.get_popup()
	top.add_radio_check_item("None", 0)
	top.set_item_checked(0, true)
	for g in EvoOverlay.GROUPS:
		if g == "Dead matter" and not EvoGenome.Body.CARBON:      # (there is none for now)
			continue
		var pop := PopupMenu.new()
		for k in EvoOverlay.LAYERS.size():
			if EvoOverlay.LAYERS[k][3] == g:
				pop.add_radio_check_item(EvoOverlay.LAYERS[k][0], k)
				if EvoOverlay.asleep(k):
					pop.set_item_disabled(-1, true)
					pop.set_item_tooltip(-1, EvoPlanetChemistry.LATER)
		pop.id_pressed.connect(_set_layer)
		_layer_menus[g] = pop
		top.add_submenu_node_item(g, pop)
	top.add_separator()
	for k in 3:
		top.add_check_item(["Show plants", "Show animals", "Show clouds"][k], 1000 + k)
		top.set_item_checked(-1, true)
	top.id_pressed.connect(func(id: int):
		if id == 0:
			_set_layer(0)
		elif id >= 1000:
			var x := top.get_item_index(id)
			var on := not top.is_item_checked(x)
			top.set_item_checked(x, on)
			if id == 1000:
				view.show_still = on
			elif id == 1001:
				view.show_movers = on
			else:
				runner.clouds = on)


## Legend scale and the value of the cell under the mouse (every frame, while a layer is on).
func _update_layer_info() -> void:
	if overlay.layer == 0:
		return
	var mix: bool = EvoOverlay.LAYERS[overlay.layer][1] == "soil_mix"
	_legend_bar.visible = not mix
	var m := overlay.max_value
	_legend_max.text = "%d" % roundi(m) if m >= 100.0 else ("%.2f" % m if m >= 1.0 else "%.3f" % m)
	_legend_min.text = "%d" % roundi(overlay.min_value)
	var notes := PackedStringArray()
	if mix:
		notes.append("Colour = the mix of what the roots have ready (only water for now); brighter = more")
	elif overlay.unit != "":
		notes.append("Scale: the coldest to the warmest place now (°C)" if overlay.unit == "°C" else "Scale: 0 to the largest value now (%s)" % overlay.unit)
	if overlay.note != "":
		notes.append(overlay.note)
	notes.append("Redraw: %.1f ms every %.1f s" % [overlay.refresh_ms, overlay.next_s])
	_legend_note.text = "\n".join(notes)
	var hit = null
	if not _over_ui():
		hit = _ground_at(get_viewport().get_mouse_position())
	if hit != null:
		_readout.text = "Under the mouse: " + overlay.value_at(hit)
	else:
		_readout.text = "Under the mouse: (point at the ground)"


## TOOL_NONE: no tool (clicks on the world do nothing; click the lit tool again, or Esc).
func _set_tool(k: int) -> void:
	_tool = k
	_dragging = false
	for b in _tool_btns.size():
		_tool_btns[b].set_pressed_no_signal(b == k)
	_place_card.visible = k == TOOL_PLACE
	_erase_card.visible = k == TOOL_ERASE
	brush.visible = k == TOOL_TERRAIN
	planet_bar.visible = k == TOOL_TERRAIN
	if k != TOOL_TERRAIN:
		tile.tend(null, PlanetView.NOWHERE, Vector2.ZERO, 0.0)
		for v in runner.worlds.map(runner.planet):
			if v != null:
				v.mark(PlanetView.NOWHERE)
	_strip.visible = k in [TOOL_PLACE, TOOL_ERASE, TOOL_TERRAIN]
	if k == TOOL_INSPECT and inspector.agent >= 0:
		_open_tab(inspector)


func _ask_clear(all_worlds: bool) -> void:
	_confirm_all_worlds = all_worlds
	var what := _erase_pick.get_item_text(_erase_pick.selected).to_lower()
	var how := "remove" if _erase_how.selected == 0 else "kill"
	_confirm.title = "Clear"
	_confirm.dialog_text = "%s %s in %s?" % [how.capitalize(), what,
			"EVERY world" if all_worlds else "\"%s\"" % view.world.name]
	_confirm.popup_centered()


func _clear() -> void:
	runner.sync()
	var n := 0
	var targets: Array[EvoWorld] = [view.world]
	if _confirm_all_worlds:
		targets = runner.worlds
	for w in targets:
		n += w.erase_all(_erase_pick.selected, _erase_how.selected == 0)
	print("Cleared %d agents" % n)


## The dt slider's stops (s per step); Settings can set any value (the slider: the nearest).
const DT_CHOICES := [1.0 / 60.0, 1.0 / 30.0, 1.0 / 20.0, 1.0 / 15.0, 0.1, 0.15, 0.2]
var _dt_label := Label.new()
var _dt_slider := HSlider.new()


func _show_dt() -> void:
	var dt := runner.dt
	_dt_label.text = "dt %s" % ("1/%d" % roundi(1.0 / dt) if dt < 0.07 else str(snappedf(dt, 0.01)))
	var best := 0
	for k in DT_CHOICES.size():
		if absf(DT_CHOICES[k] - dt) < absf(DT_CHOICES[best] - dt):
			best = k
	_dt_slider.set_value_no_signal(best)


## The analysis window, on the shown world; open: closes it.
func _toggle_analysis() -> void:
	if analysis.visible:
		analysis.visible = false
		return
	analysis.world = view.world
	analysis.visible = true
	analysis.refresh()


func _open_tab(c: Control) -> void:
	_dock.visible = true
	_tabs.current_tab = c.get_index()
	_dock_title.text = _tabs.get_tab_title(c.get_index())
	_dock.anchor_bottom = 0.0 if c in [inspector, perf] else 1.0      # (short ones: no taller than they are)
	_dock.offset_bottom = _dock.offset_top if _dock.anchor_bottom == 0.0 else -8.0


## The tool's options: at the bottom, in the middle of what the open panels leave; the graph stands above them if they meet.
func _place_strip() -> void:
	var by := 8.0 if not _layer_card.visible or _layer_card.get_global_rect().end.y < _graph_card.position.y else LEFT_W + 24.0
	if _graph_card.offset_left != by:             # (beside the layer's card, not over it)
		_graph_card.offset_left = by
		_graph_card.reset_size()
	if not _strip.visible:
		_graph_card.offset_bottom = -8.0
		_graph_card.offset_top = -8.0
		return
	_strip.size = Vector2.ZERO                    # (as small as it can be)
	var room := _strip.get_parent_area_size()
	var right := room.x - 8.0
	if _dock.visible and _dock.anchor_bottom == 1.0:
		right = _dock.position.x - 8.0
	var left := clampf((8.0 + right - _strip.size.x) * 0.5, 8.0, maxf(room.x - _strip.size.x - 8.0, 8.0))
	_strip.position = Vector2(left, room.y - _strip.size.y - 8.0)
	var up := _strip.size.y + 8.0 if left < _graph_card.position.x + _graph_card.size.x + 8.0 else 0.0
	_graph_card.offset_bottom = -8.0 - up
	_graph_card.offset_top = -8.0 - up


## Opens the dock on this tab; already open on it: closes the dock.
func _toggle_tab(c: Control) -> void:
	if _dock.visible and _tabs.current_tab == c.get_index():
		_dock.visible = false
	else:
		_open_tab(c)


func _button(text: String, tip: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.pressed.connect(on_press)
	return b


func _close_button(tip: String, on_press: Callable) -> Button:
	var b := _button("✕", tip, on_press)
	b.flat = true
	b.custom_minimum_size = Vector2(28, 28)
	return b


## A card with a title bar that folds it: click the title to hide / show its content.
## Returns the box to put the content in.
func _fold_card(card: PanelContainer, title: String) -> VBoxContainer:
	var col := VBoxContainer.new()
	card.add_child(col)
	var head := Button.new()
	head.flat = true
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	head.tooltip_text = "Fold / unfold"
	head.add_theme_font_size_override("font_size", 14)
	col.add_child(head)
	var body := VBoxContainer.new()
	col.add_child(body)
	head.text = "▾  " + title
	head.pressed.connect(func():
		body.visible = not body.visible
		head.text = ("▾  " if body.visible else "▸  ") + title)
	return body


func _label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.modulate = Color(1, 1, 1, 0.75)
	return l


func _refresh_designs() -> void:
	var keep := _design_pick.get_item_text(_design_pick.selected) if _design_pick.item_count > 0 else ""
	var saved := EvoDesigns.all()                 # the saved ones
	for n in saved:
		designs[n] = saved[n]
	_design_pick.clear()
	for n in designs:
		_design_pick.add_item(n)
		if n == keep:
			_design_pick.select(_design_pick.item_count - 1)


## The designer's genome becomes a design to place (not saved unless you press Save).
func _use_design(dname: String, g: PackedFloat32Array) -> void:
	designs[dname] = g
	_refresh_designs()
	for k in _design_pick.item_count:
		if _design_pick.get_item_text(k) == dname:
			_design_pick.select(k)
	_set_tool(TOOL_PLACE)


func _open_studio() -> void:
	if view.world != null:                        # (its costs and bench: by the shown world's rules)
		studio.use_rules(view.world.rules)
	studio.refresh_list()
	studio.visible = true


## Terrain l under world w: a new planet made from it.
func _use_land(w: EvoWorld, l: RefCounted) -> void:
	w.kept = {}
	runner.sync()
	var on := Land.new(l.N)
	on.set_planet(1, 0.3, l)
	w.put_on(on)


## The terrain editor over the lab, on this terrain (null: a new one). The worlds go on.
func _open_land_editor(l: RefCounted) -> void:
	if land_editor != null:
		return
	var w := view.world
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	land_editor = LandEditor.instantiate()
	land_editor.embedded = true
	if l != null:
		land_editor.land = l
		land_editor.opened = true
	else:
		land_editor.land.size = w.size.x
	get_viewport().disable_3d = true
	var shut := func():
		get_viewport().disable_3d = false
		land_editor = null
		layer.queue_free()
	land_editor.used.connect(func(made: RefCounted):
		if runner.worlds.has(w):
			_use_land(w, made)
		shut.call())
	land_editor.closed.connect(shut)
	layer.add_child(land_editor)


func _copy_agent() -> void:
	var i := inspector.agent
	if i < 0 or view.world == null:
		return
	runner.sync()
	if view.world.engine != null:
		view.world.engine.pull_agent(view.world, i)   # (its stage list too)
	studio.edit("Agent %d" % i, view.world.pop.life_of(i))   # (its whole genome: every life stage)
	_open_studio()


## Alive agents of world w, from its last stats sample (counting them all every frame
## would cost a loop over every agent).
func _alive(w: EvoWorld) -> int:
	var a := w.stats.alive
	return int(a[a.size() - 1]) if a.size() > 0 else 0

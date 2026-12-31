class_name EvoRunner
extends Node
## Runs several worlds side by side, one per worker thread, while the frame is drawn. One
## world is shown (EvoView) and graphed; the others keep running headless.
## Each world is independent: its own seed, rules and starting population.
##
## TIME BUDGET: each frame a world does steps until its share of `budget_ms` is used, or
## `steps_per_frame` steps (the speed cap). So the frame rate stays up whatever the load:
## heavy worlds just run slower (fewer steps per frame), they don't freeze the screen. The budget
## shrinks by itself when frames come later than 60 per second (room_ms), and a world whose step costs
## more than its share saves up for it: it does a step only every second, third... frame.
##
## Each world lives on its own planet (EvoPlanetView), made here from its ground (EvoWorld.land).

signal worlds_changed
signal planet_made(w: EvoWorld)                # its planet is there
signal timing_changed                          # dt or fast changed (the controls showing them follow)

## FAST: no speed cap, FAST_BUDGET_MS per frame for the worlds (GPU worlds, run one after
## the other on the main thread, share it): fewer frames, nearly all the time simulating.
const FAST_BUDGET_MS := 45.0
const Land := preload("res://evo/core/evo_land.gd")
const PlanetLink := preload("res://evo/core/evo_planet_link.gd")

@export var dt := 1.0 / 30.0:                  # simulated seconds per step
	set(v):
		dt = v
		timing_changed.emit()
var fast := false:
	set(v):
		fast = v
		timing_changed.emit()
@export var steps_per_frame := 2               # speed cap: at most this many steps per frame
@export var budget_ms := 12.0                  # time the worlds may take per frame (in all)
@export var paused := false

var worlds: Array[EvoWorld] = []
var _gid := -1
var clouds := true:                            # drawn over the planets
	set(on):
		clouds = on
		for v in _planets.values():
			v.clouds = on
var _planets := {}                             # world -> its planet (EvoPlanetView, a child of this)

## Performance: how long the main thread waited for the worlds (smoothed ms per frame).
## Above 0, the worlds take longer than a frame: lower the speed or the number of worlds.
var wait_ms := 0.0
var gpu_first := false                         # new worlds go on the GPU engine if this computer can (the lab's)
var room_ms := 12.0                            # what the worlds may take now, at most budget_ms: less while frames are late
const LATE_MS := 18.0                          # a frame this long is late (60 per second: 16.7)
const LEAST_MS := 5.0
var _frame_at := 0                             # when this frame began (us), 0: not known
var _saved := {}                               # world -> ms of its share not used yet
var _placed := {}                              # worlds that have had their first engine chosen


func _ready() -> void:
	# Last in the frame: the worlds compute while the frame is drawn; whoever reads a
	# world next frame calls sync() first (EvoView, graphs, tools)
	process_priority = 100
	get_tree().process_frame.connect(_frame_begins)


## Late frames: less time for the worlds, at once; then more again, little by little.
func _frame_begins() -> void:
	var now := Time.get_ticks_usec()
	if _frame_at > 0 and not paused and not fast:
		var late := (now - _frame_at) / 1000.0 > LATE_MS
		room_ms = clampf(room_ms * 0.9 if late else room_ms + 0.1, minf(LEAST_MS, budget_ms), budget_ms)
	_frame_at = now


## The life stage whose genes the analysis compares (EvoWorld.ana_stage), in every world.
func set_ana_stage(s: int) -> void:
	EvoWorld.ana_stage = s
	for w in worlds:
		w.stats.groups_now(w)


## Waits for the worlds' current steps: call before reading or changing a world.
func sync() -> void:
	_wait()


const HOME := 128                              # m, a new world's side: its planet has as many blocks of 1 m


## A new world (seed, rules overrides), seeded with designs: [[genome, count, radius], ...]
## placed around random points, once its planet is made (hills number: the seed). Returns it.
func add_world(world_name: String, world_seed: int, rules := {}, seeds := []) -> EvoWorld:
	var w := EvoWorld.new(world_seed, Vector2(HOME, HOME))
	w.name = world_name
	if not rules.is_empty():
		w.set_rules(rules)
	var l := Land.new(HOME)
	l.set_planet(world_seed, 0.3)
	w.put_on(l)
	for s in seeds:
		var at := Vector3(w.rng.randf() * w.size.x, 0.0, w.rng.randf() * w.size.y)
		w.when_ready(func(): w.place(s[0], at, s[1], s[2]))
	worlds.append(w)
	worlds_changed.emit()
	return w


func remove_world(w: EvoWorld) -> void:
	_wait()
	if w.engine != null:
		w.engine.stop()
		w.engine = null
	worlds.erase(w)
	_saved.erase(w)
	_placed.erase(w)
	w.link = null
	if _planets.has(w):
		_planets[w].queue_free()
		_planets.erase(w)
	worlds_changed.emit()


## The planet of world w (null: it has no ground yet).
func planet(w: EvoWorld) -> Node3D:
	return _planets.get(w)


## Makes the planets that are missing. A world waits for its own.
func _tend_planets() -> void:
	for w in _planets.keys():
		if not worlds.has(w):
			_planets[w].queue_free()
			_planets.erase(w)
	for w in worlds:
		if w.land == null:
			continue
		var v: Node3D = _planets.get(w)
		if v == null:
			v = load("res://evo/view/evo_planet_view.gd").new()   # (not preload: it leads back here)
			v.driven = true
			v.clouds = clouds
			v.visible = false
			_planets[w] = v
			add_child(v)
			w.link = PlanetLink.new(v)
			v.made.connect(func(): planet_made.emit(w))
		if gpu_first and not _placed.has(w) and w.link.ready(w):
			_placed[w] = true
			if w.engine == null:
				w.use_gpu(true)                       # (it can't: it stays on the CPU)
		if w.link.ready(w) and not w.waiting.is_empty():
			w.link.tend(w)
			var todo := w.waiting
			w.waiting = []
			for f in todo:
				f.call()
		if v.land != w.land and not v.is_making():
			v.lay(w.land, w.kept)
			w.kept = {}


func _process(_delta: float) -> void:
	_wait()                                       # last frame's steps: done before anything reads
	_tend_planets()
	if paused or worlds.is_empty() or steps_per_frame <= 0:
		for w in worlds:
			w.frame_steps = 0
		return
	# More worlds than threads: some run one after the other, so each gets a smaller share
	var threads := maxi(OS.get_processor_count() - 1, 1)    # (one is left to the main thread)
	_world_budget_us = int(minf(room_ms, budget_ms) * 1000.0 * minf(1.0, float(threads) / worlds.size()))
	_cap = steps_per_frame
	_gpu_budget_us = _world_budget_us
	if fast:
		_cap = 1000000
		var n_gpu := 0
		for w in worlds:
			if w.engine != null:
				n_gpu += 1
		_world_budget_us = int(FAST_BUDGET_MS * 1000.0 * minf(1.0, float(threads) / worlds.size()))
		_gpu_budget_us = int(FAST_BUDGET_MS * 1000.0 / maxi(n_gpu, 1))
	# GDScript worlds on the worker threads; GPU worlds here, on the main thread (a GPU
	# device only takes orders from the thread that made it), meanwhile
	_cpu_worlds.clear()
	for k in worlds.size():
		worlds[k].frame_steps = 0
		if not _saved.has(worlds[k]):
			_saved[worlds[k]] = 0.0
		if worlds[k].link == null or not worlds[k].link.ready(worlds[k]):
			continue
		if worlds[k].engine == null:
			worlds[k].link.tend(worlds[k])        # (the planet: on this thread only)
			_cpu_worlds.append(k)
	if not _cpu_worlds.is_empty():
		_gid = WorkerThreadPool.add_group_task(_run_cpu_world, _cpu_worlds.size(), -1, true, "evo_worlds")
	for k in worlds.size():
		if worlds[k].engine != null and worlds[k].link != null and worlds[k].link.ready(worlds[k]):
			_run_world(k)


var _cpu_worlds := PackedInt32Array()


func _run_cpu_world(j: int) -> void:
	_run_world(_cpu_worlds[j])


var _world_budget_us := 12000
var _gpu_budget_us := 12000                    # (fast: the GPU worlds share the budget)
var _cap := 2                                  # steps per frame at most, this frame


## Worker thread: world k steps until its time is used or the speed cap is reached (worlds
## share nothing: no locks needed). A step is begun only if there is time for it: what a world didn't
## use it keeps, up to one step, so every world always moves on.
func _run_world(k: int) -> void:
	var w := worlds[k]
	var t0 := Time.get_ticks_usec()
	var n := 0
	var budget := _gpu_budget_us if w.engine != null else _world_budget_us
	var saved: float = _saved[w] + budget
	while n < _cap:
		var used := Time.get_ticks_usec() - t0
		if fast:
			if n > 0 and used >= budget:
				break
		elif saved - used < w.step_ms * (600.0 if n == 0 else 1000.0):   # (the first may borrow a part from the next frames)
			break
		if w.engine != null:
			w.link.tend(w)
			if not fast and Time.get_ticks_usec() - t0 - used > budget / 2:
				break                             # (the planet took this frame's time: the step in the next)
		w.step(dt)
		n += 1
	_saved[w] = clampf(saved - (Time.get_ticks_usec() - t0), -2.0 * budget, maxf(w.step_ms * 1000.0 - budget, 0.0))
	w.frame_steps = n
	w.steps_shown = lerpf(w.steps_shown, n, 0.05)


## Waits for the worlds' steps of this frame (call before reading a world).
func _wait() -> void:
	if _gid != -1:
		var t0 := Time.get_ticks_usec()
		WorkerThreadPool.wait_for_group_task_completion(_gid)
		_gid = -1
		wait_ms = lerpf(wait_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.1)


func _exit_tree() -> void:
	_wait()
	for w in worlds:
		if w.engine != null:
			w.engine.stop()
			w.engine = null
	EvoGpu.shutdown()

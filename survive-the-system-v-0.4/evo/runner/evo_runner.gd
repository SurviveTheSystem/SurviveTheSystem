class_name EvoRunner
extends Node
## Runs several worlds side by side, one per worker thread, while the frame is drawn. One
## world is shown (EvoView) and graphed; the others keep running headless.
## Each world is independent: its own seed, rules and starting population.
##
## TIME BUDGET: each frame a world does steps until its share of `budget_ms` is used, or
## `steps_per_frame` steps (the speed cap). So the frame rate stays up whatever the load:
## heavy worlds just run slower (fewer steps per frame), they don't freeze the screen. Only
## one step longer than the budget makes the frame wait (lower its cost: fewer agents...).

signal worlds_changed
signal timing_changed                          # dt or fast changed (the controls showing them follow)

## FAST: no speed cap, FAST_BUDGET_MS per frame for the worlds (GPU worlds, run one after
## the other on the main thread, share it): fewer frames, nearly all the time simulating.
const FAST_BUDGET_MS := 45.0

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

## Performance: how long the main thread waited for the worlds (smoothed ms per frame).
## Above 0, the worlds take longer than a frame: lower the speed or the number of worlds.
var wait_ms := 0.0


func _ready() -> void:
	# Last in the frame: the worlds compute while the frame is drawn; whoever reads a
	# world next frame calls sync() first (EvoView, graphs, tools)
	process_priority = 100


## The life stage whose genes the analysis compares (EvoWorld.ana_stage), in every world.
func set_ana_stage(s: int) -> void:
	EvoWorld.ana_stage = s
	for w in worlds:
		w.stats.groups_now(w)


## Waits for the worlds' current steps: call before reading or changing a world.
func sync() -> void:
	_wait()


## A new world (seed, rules overrides), seeded with designs: [[genome, count, radius], ...]
## placed around random points. Returns it.
func add_world(world_name: String, world_seed: int, rules := {}, seeds := []) -> EvoWorld:
	var w := EvoWorld.new(world_seed)
	w.name = world_name
	if not rules.is_empty():
		w.set_rules(rules)
	for s in seeds:
		var at := Vector3(w.rng.randf() * w.size.x, 0.0, w.rng.randf() * w.size.y)
		w.place(s[0], at, s[1], s[2])
	worlds.append(w)
	worlds_changed.emit()
	return w


func remove_world(w: EvoWorld) -> void:
	_wait()
	if w.engine != null:
		w.engine.stop()
		w.engine = null
	worlds.erase(w)
	worlds_changed.emit()


func _process(_delta: float) -> void:
	_wait()                                       # last frame's steps: done before anything reads
	if paused or worlds.is_empty() or steps_per_frame <= 0:
		for w in worlds:
			w.frame_steps = 0
		return
	# More worlds than threads: some run one after the other, so each gets a smaller share
	var threads := maxi(OS.get_processor_count() - 1, 1)    # (one is left to the main thread)
	_world_budget_us = int(budget_ms * 1000.0 * minf(1.0, float(threads) / worlds.size()))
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
		if worlds[k].engine == null:
			_cpu_worlds.append(k)
	if not _cpu_worlds.is_empty():
		_gid = WorkerThreadPool.add_group_task(_run_cpu_world, _cpu_worlds.size(), -1, true, "evo_worlds")
	for k in worlds.size():
		if worlds[k].engine != null:
			_run_world(k)


var _cpu_worlds := PackedInt32Array()


func _run_cpu_world(j: int) -> void:
	_run_world(_cpu_worlds[j])


var _world_budget_us := 12000
var _gpu_budget_us := 12000                    # (fast: the GPU worlds share the budget)
var _cap := 2                                  # steps per frame at most, this frame


## Worker thread: world k steps until its time is used or the speed cap is reached (worlds
## share nothing: no locks needed). At least one step, so every world always moves on.
func _run_world(k: int) -> void:
	var w := worlds[k]
	var t0 := Time.get_ticks_usec()
	var n := 0
	var budget := _gpu_budget_us if w.engine != null else _world_budget_us
	while n < _cap:
		w.step(dt)
		n += 1
		if Time.get_ticks_usec() - t0 >= budget:
			break
	w.frame_steps = n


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

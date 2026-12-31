class_name EvoGpu
extends RefCounted
## The GPU engine of one world: the whole world lives on the GPU (agents, genomes, soil,
## scent, light, contact grids) and a step is a chain of compute passes (EvoGpuShader),
## mirroring the GDScript systems. The CPU only reads back small things: the counters
## every step, what to draw, the stats every few steps, and the inspected agent.
##
## Switching engines moves the whole state: push_all() (GDScript -> GPU, on switching to the
## GPU) and pull_all() (GPU -> GDScript, on switching back, or before a reshape).
## One local RenderingDevice per world: the world's thread steps it; the main thread uses it
## only after EvoRunner.sync() (never both at once).

const AFS := 52
const AIS := 16
const F_POS := 0
const F_VEL := 4
const F_ELEM := 8
const F_KIN := 12
const F_SDIR := 16
const F_ENERGY := 24
const F_BIOMASS := 25
const F_SIZE := 26
const F_AGE := 27
const F_LIGHT := 28
const F_SHARE := 33
const F_RESERVE := 34                           # seed reserve
const F_STOCK := 35                             # its element stock (EvoPopulation.stock; its elements are in F_ELEM)
const F_SREQ := 48                              # stock it asks the soil for this step
const F_STAGET := 50                            # time in its life stage (EvoPopulation.stage_t)
const F_WANDER := 29
const F_INPUTS := 36
const I_STATE := 0
const I_TIER := 1
const I_STAGE := 2
const I_LINEAGE := 3
const I_PARENT := 4
const I_BORN := 5
const I_MODE := 6
const I_FOOD := 7
const I_THREAT := 8
const I_KIDS := 11
const I_CLADE := 12
const I_BROOD := 14                             # children made so far (EvoPopulation.brood)
const I_NST := 13                               # how many life stages its genome has (EvoPopulation.nstages)
const H_CLADES := 26                           # clades in "clade" (may pass CLADE_MAX: full)
const CLH := 40                                # "clade": header floats, then CLS per clade
const CLS := 3 + EvoWorld.CLADE_NF
const LINS := 4                                # per strategy in "lin": births, deaths, kids of the dead, light x100

const H_COUNT := 0
const H_FREE_N := 1
const H_FREE_TAKEN := 2
const H_QUEUE_N := 3
const H_BIRTHS := 4
const H_DRAW_M := 5
const H_DRAW_S := 6
const H_SAMPLE_N := 7
const H_DEATH := 8
const H_SPAWN_FAIL := 14
const H_ERASED := 15
const H_SEED_FAIL := 16
const H_SEED_DUD := 17
const H_PLACE_ROOM := 18
const H_SEED_SPACE := 24
const H_SEED_WET := 30
const H_SEED_HEAVY := 28
const H_ADULT_OUTER := 27                      # the widest adult's radius (float bits; rule adult_room)
const H_PERTURB := 19                          # died in perturbations (EvoWorld.PERTURBED)
const H_MOVERS := 20                           # movers alive in the last step
const H_DLOG := 22                             # plants that died, in "dlog" (EvoWorld.death_log)
const H_GATHER := 23
const GATH_MAX := 4096
const H_PICK := 29                             # the agent under the mouse (pick()): its key, its slot
const P_PICK := 80                             # ... and where the mouse ray is in "p"
const HDR_SIZE := 32
const DEATH_CAUSES := ["starved", "eaten", "old age", "erased", "cut off", "shaded out"]

const QFS := 8
const QIS := 4
const QCAP := 4096                             # births + placements per step, at most
const SAMPLE_MAX := 512                        # agents sampled for the gene means
var _nl := 21                                  # height layers in use (EvoLight.nb, at push_all)
const SCS := 10000.0
const LS := 100000.0

enum { K_GRID_CLEAR, K_GRID_COUNT, K_GRID_SCAN, K_GRID_SCATTER, K_LIGHT_CLEAR, K_LIGHT_ADD,
		K_LIGHT_CELLS, K_LIGHT_PLANTS, K_SCENT_DEPOSIT, K_SCENT_SPREAD, K_SCENT_COPY, K_BRAIN,
		K_ACT, K_BITE_RESOLVE, K_EAT, K_METAB_REQUEST, K_SOIL_SCALE, K_METAB_APPLY, K_LIFE,
		K_REPRO, K_DECAY, K_SPAWN, K_FIXUP, K_DRAW, K_STATS, K_SAMPLE, K_ERASE, K_PERTURB,
		K_LIN_CLEAR, K_LIN_LIGHT, K_GATHER, K_EXCL_CULL, K_CLADE_CLEAR, K_CLADE_COUNT,
		K_JUMP_CHECK, K_JUMP_UNDO, K_GRID_SCAN3, K_PICK, K_SUGAR }
const SF := 4096.0                             # sugar, per unit, in "soil" (the shader's SF, SE)
const SE := 256.0
const GBLK := 256                              # cells per block of the grids' scan (shader GBLK)

## Buffers, in binding order (EvoGpuShader: binding = index here)
const BINDINGS := ["af", "ai", "gen", "hdr", "free", "qf", "qi", "qgen", "soil", "sdem",
		"sscale", "lai", "ltab", "labove", "ltotal", "scf", "sct", "scd", "mgs", "mgf", "mgi",
		"sgs", "sgf", "sgi", "drawm", "draws", "part", "samp", "p", "pi", "ginfo", "lin", "dlog", "gath", "clade", "cladn",
		"life"]

var rd: RenderingDevice
var error := ""
var cap := 0                                   # agent slots on the GPU
var count := 0                                 # slots in use (last read)
var G := 0
var ss := 200000.0                             # soil units per 1.0 of an element
var gpu_ms := 0.0                              # last step: record + run + wait (smoothed)

var _shader: RID
var _pipeline: RID
var _uset: RID
var _buf := {}                                 # name -> RID
var _hdr := PackedInt32Array()
var _births0 := 0                              # world.births when the GPU took over
var _deaths0 := {}
var _redo_light := true
var _redo_still := true
var _barrier := false
var _pc := PackedByteArray()
# grid sizes (cells)
var _soil := Vector2i.ONE
var _lg := Vector2i.ONE
var _sc := Vector2i.ONE
var _mg := Vector2i.ONE
var _sg := Vector2i.ONE


## One GPU device for every GPU world, made (and its shader compiled) once, kept until
## shutdown(): making and freeing a device per world while the screen renders can make
## the driver drop the GPU. Every GPU world steps on the main thread (EvoRunner), so they
## never use it at the same time.
static var _dev: RenderingDevice = null
static var _dev_shader: RID
static var _dev_pipeline: RID
static var _dev_error := ""

## True once the GPU device was lost (the driver reset it): this world's GPU state is gone.
var lost := false
var _told := false                             # it has the world's rules and sizes (since push_all)


static func _device() -> RenderingDevice:
	if _dev != null or _dev_error != "":
		return _dev
	if EvoRegistry.ELEMENTS != 4:
		_dev_error = "the GPU engine is written for 4 elements"
		return null
	var d := RenderingServer.create_local_rendering_device()
	if d == null:
		_dev_error = "no GPU compute here (needs the Forward+ or Mobile renderer, and a window)"
		return null
	var src := RDShaderSource.new()
	src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	var code := EvoGpuShader.CODE.replace("\r\n", "\n")      # (the file may have Windows line ends)
	src.source_compute = code.replace("#version 450\n", "#version 450\n" + _defines())
	var spirv := d.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		_dev_error = "shader: " + spirv.compile_error_compute
		push_error(_dev_error)
		d.free()
		return null
	_dev_shader = d.shader_create_from_spirv(spirv)
	_dev_pipeline = d.compute_pipeline_create(_dev_shader)
	if not _dev_pipeline.is_valid():
		_dev_error = "the GPU refused the compute pipeline"
		d.free()
		return null
	_dev = d
	return _dev


## Frees the shared device (at exit, once no world uses it).
static func shutdown() -> void:
	if _dev == null:
		return
	_dev.free_rid(_dev_pipeline)
	_dev.free_rid(_dev_shader)
	_dev.free()
	_dev = null


## Sets up the GPU for world w and moves its state there. False (see `error`) if this
## computer can't (no compute: the Compatibility renderer, or headless).
func start(w: EvoWorld) -> bool:
	rd = _device()
	if rd == null:
		error = _dev_error
		return false
	G = EvoRegistry.gene_count()
	_shader = _dev_shader
	_pipeline = _dev_pipeline
	_barrier = rd.has_method("compute_list_add_barrier")
	_pc.resize(32)
	push_all(w)
	return true


## Frees this world's buffers (the shared device stays).
func stop() -> void:
	if rd == null:
		return
	if not lost:
		if _uset.is_valid() and rd.uniform_set_is_valid(_uset):
			rd.free_rid(_uset)
		for k in _buf:
			if _buf[k].is_valid():
				rd.free_rid(_buf[k])
	_uset = RID()
	_buf.clear()
	rd = null


## A buffer's bytes; empty (and `lost` set) if the GPU device was lost.
## Agent i now: [alive, born tick, position] (a small read: the controlled agent, each frame).
func agent_state(_w: EvoWorld, i: int) -> Array:
	if lost or i < 0 or i >= cap:
		return [false, -1, Vector3.ZERO]
	var a := _read("ai", i * AIS * 4, AIS * 4).to_int32_array()
	var f := _read("af", i * AFS * 4, 12).to_float32_array()
	if a.size() < AIS or f.size() < 3:
		return [false, -1, Vector3.ZERO]
	return [a[I_STATE] == EvoPopulation.ALIVE, a[I_BORN], Vector3(f[0], f[1], f[2])]


func born_of(w: EvoWorld, i: int) -> int:
	return int(agent_state(w, i)[1])


## The newest living agent of lineage `line` (-1: none): finds a placed one.
func find_lineage(_w: EvoWorld, line: int) -> int:
	var ai := _read("ai", 0, maxi(count, 1) * AIS * 4).to_int32_array()
	var best := -1
	var born := -1
	for i in count:
		if ai[i * AIS + I_STATE] == EvoPopulation.ALIVE and ai[i * AIS + I_LINEAGE] == line 				and ai[i * AIS + I_BORN] >= born:
			best = i
			born = ai[i * AIS + I_BORN]
	return best


func _read(buf_name: String, offset := 0, bytes := 0) -> PackedByteArray:
	if lost:
		return PackedByteArray()
	var out := rd.buffer_get_data(_buf[buf_name], offset, bytes)
	if out.is_empty():
		lost = true
		error = "the GPU device was lost (the driver reset it): this world's GPU state is gone"
		push_error(error)
	return out


# --- one world step -------------------------------------------------------------------------

func step(w: EvoWorld, dt: float) -> void:
	if lost:
		return
	var t0 := Time.get_ticks_usec()
	_room(QCAP)                                   # (a step's births need free slots)
	_write_params(w, dt)
	var n := maxi(count, 1)
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipeline)
	rd.compute_list_bind_uniform_set(cl, _uset, 0)
	# Movers' grid: every step, unless there were none in the last step and it is already
	# empty (plant-only worlds: skipped). Anything done from outside (placing, erasing,
	# perturbations: _redo_still) rebuilds it too.
	var movers_now := _movers_alive > 0 or _redo_still
	var g_movers := movers_now or not _mgrid_empty
	if g_movers:
		_mgrid_empty = not movers_now
	# (plants take room: every step, so plants check the ones born in the last step too)
	var g_still := _redo_still or w.solid or (w.tick - 1) % maxi(w.plant_grid_every, 1) == 0
	if g_still:
		_redo_still = false                       # (plants and corpses: now and then)
	if g_movers or g_still:
		_grid(cl, 2 if g_movers and g_still else (0 if g_movers else 1), n)   # (both: in the same dispatches)
	if w.solid:
		_k(cl, K_EXCL_CULL, n)                    # seeds born side by side in the last step
	if _redo_light or (w.tick - 1) % maxi(w.light.every, 1) == 0:
		_k(cl, K_LIGHT_CLEAR, _lg.x * _lg.y * _nl)
		_k(cl, K_LIGHT_ADD, n)
		_k(cl, K_LIGHT_CELLS, _lg.x * _lg.y)
		_k(cl, K_LIGHT_PLANTS, n)
		_redo_light = false
	_k(cl, K_SCENT_DEPOSIT, n)
	if w.tick % maxi(w.scent.every, 1) == 0:
		_k(cl, K_SCENT_SPREAD, _sc.x * _sc.y)
		_k(cl, K_SCENT_COPY, _sc.x * _sc.y * (EvoRegistry.ELEMENTS + 1))
	_k(cl, K_BRAIN, n)
	_k(cl, K_ACT, n)
	_k(cl, K_BITE_RESOLVE, n)
	_k(cl, K_EAT, n)
	_k(cl, K_METAB_REQUEST, n)
	_k(cl, K_SOIL_SCALE, _soil.x * _soil.y * EvoRegistry.ELEMENTS)
	_k(cl, K_METAB_APPLY, n)
	_k(cl, K_LIFE, n)
	if w.solid:                                   # plants that jumped side by side (k_jump_check)
		_k(cl, K_JUMP_CHECK, n)
		_k(cl, K_JUMP_UNDO, n)
	_k(cl, K_REPRO, n)
	_k(cl, K_DECAY, n)
	_k(cl, K_SPAWN, QCAP)
	_k(cl, K_FIXUP, 1)
	# In the same submit: the movers to draw and the stats sample when one is due (no extra
	# wait for them). The plants are drawn in their own small submit (still_buffer): folded
	# in here, that pass made the Intel driver time out (device lost) in the lab.
	var n2 := count + QCAP                        # (with this step's births)
	# The movers to draw: only for a world on screen (asked for them in the last second)
	# that has movers; else movers_buffer() draws them when asked.
	var draw_m := _movers_alive > 0 and Time.get_ticks_msec() - _movers_asked < 1000
	if draw_m:
		_k(cl, K_DRAW, n2, 0, 0, draw_color.x, draw_color.y, draw_color.z)
	_stats_ready = w.tick % maxi(w.stats.every, 1) == 0
	if _stats_ready:
		_k(cl, K_STATS, n2)
		_k(cl, K_SAMPLE, n2)
		if w.lin_base >= 0:                       # light per strategy, for the stats
			_k(cl, K_LIN_CLEAR, EvoWorld.LIN_MAX)
			_k(cl, K_LIN_LIGHT, n2)
	rd.compute_list_end()
	rd.submit()
	rd.sync()
	_read_header(w)
	_movers_n = _hdr[H_DRAW_M] if draw_m else 0
	_movers_fresh = draw_m or _hdr[H_MOVERS] == 0
	_movers_alive = _hdr[H_MOVERS]
	gpu_ms = lerpf(gpu_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.1)


## Rebuilds contact grid `which` (0 movers, 1 plants and corpses, 2 both in the same
## dispatches): counting sort, its scan over many threads (blocks of GBLK cells).
func _grid(cl: int, which: int, n: int) -> void:
	var cm := _mg.x * _mg.y
	var cs := _sg.x * _sg.y
	var cells := cm + 1 if which == 0 else (cs + 1 if which == 1 else cm + cs + 2)
	var blocks := _blocks(_mg) if which == 0 else (_blocks(_sg) if which == 1 else _blocks(_mg) + _blocks(_sg))
	_k(cl, K_GRID_CLEAR, cells, which)
	_k(cl, K_GRID_COUNT, n, which)
	_k(cl, K_GRID_SCAN, blocks, which, 0)
	_k(cl, K_GRID_SCAN, 2 if which == 2 else 1, which, 1)
	_k(cl, K_GRID_SCAN3, blocks, which)
	_k(cl, K_GRID_SCATTER, n, which)


static func _blocks(g: Vector2i) -> int:
	return (g.x * g.y + GBLK - 1) / GBLK


## One kernel over n items (a0, a1, f0..f2: its arguments).
func _k(cl: int, kernel: int, n: int, a0 := 0, a1 := 0, f0 := 0.0, f1 := 0.0, f2 := 0.0) -> void:
	_pc.encode_s32(0, kernel)
	_pc.encode_s32(4, n)
	_pc.encode_s32(8, a0)
	_pc.encode_s32(12, a1)
	_pc.encode_float(16, f0)
	_pc.encode_float(20, f1)
	_pc.encode_float(24, f2)
	var groups := maxi(ceili(n / 64.0), 1)       # in 2D past the GPU's 65535 per axis
	var gx := mini(groups, 32768)
	_pc.encode_s32(28, gx)
	rd.compute_list_set_push_constant(cl, _pc, 32)
	rd.compute_list_dispatch(cl, gx, ceili(float(groups) / gx), 1)
	if _barrier:
		rd.call("compute_list_add_barrier", cl)


## Runs some kernels now (outside a step): [[kernel, n, a0, a1, f0, f1, f2], ...]
var _ana_sent := -1                            # the life stage analysed the GPU knows (EvoWorld.ana_stage)
func _run(list: Array) -> void:
	if _ana_sent != EvoWorld.ana_stage:            # (changed while paused)
		_ana_sent = EvoWorld.ana_stage
		rd.buffer_update(_buf["pi"], 62 * 4, 4, PackedInt32Array([_ana_sent]).to_byte_array())
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipeline)
	rd.compute_list_bind_uniform_set(cl, _uset, 0)
	for k in list:
		_k(cl, k[0], k[1], k[2] if k.size() > 2 else 0, k[3] if k.size() > 3 else 0,
				k[4] if k.size() > 4 else 0.0, k[5] if k.size() > 5 else 0.0, k[6] if k.size() > 6 else 0.0)
	rd.compute_list_end()
	rd.submit()
	rd.sync()


func _read_header(w: EvoWorld) -> void:
	var hb := _read("hdr").to_int32_array()
	if hb.size() < HDR_SIZE:
		return
	_hdr = hb
	count = _hdr[H_COUNT]
	w.births = _births0 + _hdr[H_BIRTHS]
	for k in DEATH_CAUSES.size():
		var c: String = DEATH_CAUSES[k]
		var n: int = _deaths0.get(c, 0) + _hdr[H_DEATH + k]
		if n > 0:
			w.deaths[c] = n
	var sf: int = _deaths0.get(EvoWorld.SEED_FAIL, 0) + _hdr[H_SEED_FAIL]
	if sf > 0:
		w.deaths[EvoWorld.SEED_FAIL] = sf
	var sd: int = _deaths0.get(EvoWorld.SEED_DUD, 0) + _hdr[H_SEED_DUD]
	if sd > 0:
		w.deaths[EvoWorld.SEED_DUD] = sd
	var sp: int = _deaths0.get(EvoWorld.SEED_SPACE, 0) + _hdr[H_SEED_SPACE]
	if sp > 0:
		w.deaths[EvoWorld.SEED_SPACE] = sp
	var sw: int = _deaths0.get(EvoWorld.SEED_WET, 0) + _hdr[H_SEED_WET]
	if sw > 0:
		w.deaths[EvoWorld.SEED_WET] = sw
	var sh: int = _deaths0.get(EvoWorld.SEED_HEAVY, 0) + _hdr[H_SEED_HEAVY]
	if sh > 0:
		w.deaths[EvoWorld.SEED_HEAVY] = sh
	var pd: int = _deaths0.get(EvoWorld.PERTURBED, 0) + _hdr[H_PERTURB]
	if pd > 0:
		w.deaths[EvoWorld.PERTURBED] = pd


## After bodies are removed: the slots past the last one in use are dropped (every kernel
## runs over `count` slots: a world emptied from 40k plants to 2k kept paying for 40k), and
## the free list is rebuilt from the free slots left below it.
func _trim() -> void:
	if count <= 0:
		return
	var ai := _read("ai", 0, count * AIS * 4).to_int32_array()
	var n := count
	while n > 0 and ai[(n - 1) * AIS + I_STATE] == EvoPopulation.FREE:
		n -= 1
	if n == count:
		return
	var free := PackedInt32Array()
	for i in n:
		if ai[i * AIS + I_STATE] == EvoPopulation.FREE:
			free.append(i)
	if not free.is_empty():
		var fb := free.to_byte_array()
		rd.buffer_update(_buf["free"], 0, fb.size(), fb)
	_set_hdr(H_COUNT, n)
	_set_hdr(H_FREE_N, free.size())
	_set_hdr(H_FREE_TAKEN, 0)
	_hdr[H_COUNT] = n
	_hdr[H_FREE_N] = free.size()
	count = n


func _set_hdr(k: int, v: int) -> void:
	var b := PackedByteArray()
	b.resize(4)
	b.encode_s32(0, v)
	rd.buffer_update(_buf["hdr"], k * 4, 4, b)


# --- params --------------------------------------------------------------------------------

func _write_params(w: EvoWorld, dt: float) -> void:
	_told = true
	var r := w.rules
	var p := PackedFloat32Array()
	p.resize(80)
	p[0] = dt
	p[1] = w.time
	p[2] = w.soil.light
	p[3] = w.size.x
	p[4] = w.size.y
	var keys := ["photo_rate", "upkeep_base", "move_cost", "flight_cost", "defence_cost",
			"photo_cost", "grow_rate", "uptake_rate", "grow_cost", "child_energy", "decay_rate",
			"max_speed", "fly_height", "energy_cap", "bite_rate", "sugar_energy", "scent_scale",
			"mutation_scale", "crown_darkness"]
	for k in keys.size():
		p[5 + k] = float(r.get(keys[k], 0.0))
	p[12] *= float(r.get("flow_roots", 1.0))
	p[24] = w.soil.cell
	p[25] = ss
	p[26] = w.light.cell
	p[27] = w.scent.cell
	p[28] = w.scent.fade
	p[29] = w.scent.spread
	p[30] = w.grid_movers.cell
	p[31] = w.grid_still.cell
	p[33] = float(r.get("germ_window", 1.5))
	p[38] = float(r.get("light_layer", 2.0))
	p[39] = float(r.get("exclusion", 0.0))
	p[64] = float(r.get("core_share", 0.2))
	p[65] = float(r.get("size_step", 0.25))     # (a core is at least one size step wide)
	p[66] = float(r.get("top_thickness", 0.5))
	p[67] = float(r.get("adult_room", 1.0))
	p[68] = float(r.get("linked_mutation", 0.5))
	p[49] = float(r.get("shape_slope", 0.8))
	p[37] = float(r.get("leaf_mass_exp", 0.5))
	p[57] = float(r.get("max_age", EvoRegistry.MAX_AGE))
	p[53] = float(r.get("seed_reach", 5.0))
	p[54] = 0.0                                   # (unused: was germ_mass)
	p[55] = float(r.get("growth_upkeep", 0.3))
	p[56] = clampf(float(r.get("aging_max_saving", 0.5)), 0.0, 1.0)
	p[58] = float(r.get("min_age", EvoRegistry.MIN_AGE))
	p[60] = maxf(float(r.get("shape_height", 0.9)), 1e-3)
	p[61] = float(r.get("shape_strictness", 0.1))
	p[34] = float(r.get("light_spread", 0.25))
	p[35] = float(r.get("leaf_cost_exp", 0.5))
	p[36] = float(r.get("size_step", 0.25))
	p[32] = float(r.get("side_light", 1.0))
	p[62] = float(r.get("seed_keep", 0.5))
	p[63] = float(r.get("element_cap", 50.0))
	p[52] = float(r.get("stage_mutation", 0.02))
	p[69] = w.soil.breath
	p[70] = float(r.get("decay_time", 30.0))
	for k in _pert.size():                        # the perturbation being run (perturb())
		p[40 + k] = _pert[k]
	p[50] = w.control.x                           # (EvoPlay)
	p[51] = w.control.y
	var pi := PackedInt32Array()
	pi.resize(64)
	pi[0] = w.tick
	pi[1] = cap
	pi[2] = w.max_agents if w.max_agents > 0 else 2147483647
	pi[3] = w.world_seed
	pi[4] = _soil.x
	pi[5] = _soil.y
	pi[6] = _lg.x
	pi[7] = _lg.y
	pi[8] = _sc.x
	pi[9] = _sc.y
	pi[10] = _mg.x
	pi[11] = _mg.y
	pi[12] = _sg.x
	pi[13] = _sg.y
	pi[14] = _every(w, "brain")
	pi[15] = _every(w, "metabolism")
	pi[16] = _every(w, "lifecycle")
	pi[17] = _every(w, "reproduction")
	pi[18] = _every(w, "decay")
	pi[19] = w.scent.every
	pi[20] = QCAP
	pi[21] = maxi(count / SAMPLE_MAX, 1)
	pi[22] = SAMPLE_MAX
	pi[23] = w.lin_base
	pi[24] = _nl
	pi[40] = w.controlled
	pi[41] = w.immortal
	for g in EvoWorld.DLOG_NG:
		pi[42 + g] = EvoWorld.DLOG_GENES[g]
	pi[62] = EvoWorld.ana_stage
	_ana_sent = EvoWorld.ana_stage
	var pb := p.to_byte_array()
	var ib := pi.to_byte_array()
	rd.buffer_update(_buf["p"], 0, pb.size(), pb)
	rd.buffer_update(_buf["pi"], 0, ib.size(), ib)


static func _every(w: EvoWorld, sys_name: String) -> int:
	for sy in w.systems:
		if sy.name == sys_name:
			return maxi(sy.every, 1)
	return 1


## The registries as #defines: genes, inputs, actions, colours (the shader follows them).
static func _defines() -> String:
	var d := PackedStringArray()
	d.append("#define G %d" % EvoRegistry.gene_count())
	d.append("#define MS %d" % EvoRegistry.MAX_STAGES)
	d.append("#define LG %d" % (EvoRegistry.gene_count() * EvoRegistry.MAX_STAGES))
	d.append("#define NE %d" % EvoRegistry.ELEMENTS)
	d.append("#define NI %d" % EvoPopulation.NI)
	d.append("#define NA %d" % EvoBrainDefs.ACTIONS.size())
	d.append("#define NCONS %d" % EvoBrainDefs.CONSIDERATIONS)
	var genes := {"G_PHOTO": "photo", "G_LOPT": "light_opt", "G_SPEC": "specialisation", "G_UPTAKE": "uptake", "G_BITE": "bite",
			"G_DIGEST": "digest", "G_SCAV": "scavenge", "G_RANGE": "sense_range",
			"G_SMELL": "smell", "G_GROWTH": "growth",
			"G_SEEDS": "seeds", "G_DORM": "dormant", "G_STIME": "stage_time", "G_SRES": "stage_reserve", "G_LITTER": "litter",
			"G_MUTATION": "mutation", "G_AGING": "age_speed",
			"G_COMMIT": "commitment", "G_THINK": "think_every", "G_MAXS": "max_size",
			"G_MOB": "mobility", "G_FLY": "flight", "G_DEF": "defence", "G_WIDTH": "width"}
	for k in genes:
		d.append("#define %s %d" % [k, EvoRegistry.index_of(genes[k])])
	for inp in ["hunger", "grown", "food_near", "food_quality", "food_scent", "food_any",
			"threat_near", "kin_near", "crowd", "light", "age"]:
		d.append("#define IN_%s %d" % [inp.to_upper(), EvoBrainDefs.input_index(inp)])
	for a in ["wander", "forage", "flee", "flock", "rest"]:
		var k := -1
		for x in EvoBrainDefs.ACTIONS.size():
			if EvoBrainDefs.ACTIONS[x]["id"] == a:
				k = x
		d.append("#define ACT_%s %d" % [a.to_upper(), k])
	var w := PackedStringArray()
	var c := PackedStringArray()
	for a in EvoBrainDefs.ACTIONS.size():
		w.append(str(EvoRegistry.action_weight_index(a)))
		for k in EvoBrainDefs.CONSIDERATIONS:
			c.append(str(EvoRegistry.consideration_index(a, k)))
	d.append("const int ACT_W[NA] = int[](%s);" % ", ".join(w))
	d.append("const int CONS_IDX[NA * NCONS] = int[](%s);" % ", ".join(c))
	for e in EvoRegistry.ELEMENTS:
		var col: Color = EvoRegistry.ELEMENT_COLORS[e]
		d.append("#define EL_COL%d vec3(%f, %f, %f)" % [e, col.r, col.g, col.b])
	return "\n".join(d) + "\n" + EvoGenome.Body.glsl()


# --- moving the state: GDScript <-> GPU -------------------------------------------------------

## The world's state (EvoPopulation, soil, scent) to the GPU. Rebuilds every buffer.
func push_all(w: EvoWorld) -> void:
	_told = false
	var p := w.pop
	var N := EvoRegistry.ELEMENTS
	var NI := EvoPopulation.NI
	count = p.count
	cap = maxi(1024, nearest_po2(maxi(count * 2, 1024)))
	var af := PackedFloat32Array()
	af.resize(cap * AFS)
	var ai := PackedInt32Array()
	ai.resize(cap * AIS)
	for i in count:
		var st: int = p.state[i]
		ai[i * AIS + I_STATE] = st
		if st == EvoPopulation.FREE:
			continue
		var b := i * AFS
		var q: Vector3 = p.pos[i]
		af[b] = q.x; af[b + 1] = q.y; af[b + 2] = q.z
		var v: Vector3 = p.vel[i]
		af[b + 4] = v.x; af[b + 5] = v.y; af[b + 6] = v.z
		for e in N:
			af[b + F_ELEM + e] = p.elem[i * N + e]
		var ko: Vector3 = p.kin_off[i]
		af[b + F_KIN] = ko.x; af[b + F_KIN + 1] = ko.y; af[b + F_KIN + 2] = ko.z
		var sd: Vector3 = p.scent_dir[i]
		af[b + F_SDIR] = sd.x; af[b + F_SDIR + 1] = sd.y; af[b + F_SDIR + 2] = sd.z
		af[b + F_ENERGY] = p.energy[i]
		af[b + F_RESERVE] = p.reserve[i]
		af[b + F_STOCK] = p.stock[i]
		af[b + F_STAGET] = p.stage_t[i]
		af[b + F_BIOMASS] = p.biomass[i]
		af[b + F_SIZE] = p.size[i]
		af[b + F_AGE] = p.age[i]
		af[b + F_LIGHT] = p.light[i]
		af[b + F_SHARE] = p.share[i]
		af[b + F_WANDER] = p.wander[i]
		for k in NI:
			af[b + F_INPUTS + k] = p.inputs[i * NI + k]
		var bi := i * AIS
		ai[bi + I_TIER] = p.tier[i]
		ai[bi + I_STAGE] = p.stage[i]
		ai[bi + I_NST] = p.nstages[i]
		ai[bi + I_LINEAGE] = p.lineage[i]
		ai[bi + I_PARENT] = p.parent[i]
		ai[bi + I_BORN] = p.born[i]
		ai[bi + I_MODE] = p.mode[i]
		ai[bi + I_FOOD] = p.food[i]
		ai[bi + I_THREAT] = p.threat[i]
		ai[bi + I_KIDS] = p.kids[i]
		ai[bi + I_BROOD] = p.brood[i]
		ai[bi + I_CLADE] = p.clade[i]
	var gen := p.genome.slice(0, count * G)
	gen.resize(cap * G)
	var life := p.life.slice(0, count * G * EvoRegistry.MAX_STAGES)
	life.resize(cap * G * EvoRegistry.MAX_STAGES)
	var free := PackedInt32Array()
	free.resize(cap)
	var nf := 0
	for i in count:
		if p.state[i] == EvoPopulation.FREE:
			free[nf] = i
			nf += 1
	var hdr := PackedInt32Array()
	hdr.resize(HDR_SIZE)
	hdr[H_COUNT] = count
	hdr[H_FREE_N] = nf
	var ao := 0.0
	for i in count:
		if p.state[i] == EvoPopulation.ALIVE:
			ao = maxf(ao, w.adult_of(i).z)
	hdr[H_ADULT_OUTER] = PackedFloat32Array([ao]).to_byte_array().to_int32_array()[0]
	hdr[H_DLOG] = w.death_n
	hdr[H_CLADES] = w.clade_parent.size()
	_births0 = w.births
	_deaths0 = w.deaths.duplicate()
	# Grids
	_soil = Vector2i(w.soil.W, w.soil.H)
	_lg = Vector2i(w.light.W, w.light.H)
	_nl = w.light.nb
	_sc = Vector2i(w.scent.W, w.scent.H)
	_mg = Vector2i(w.grid_movers.W, w.grid_movers.H)
	_sg = Vector2i(w.grid_still.W, w.grid_still.H)
	_movers_n = 0                                 # (what the last step drew: another state)
	_movers_fresh = false
	# Soil in whole units (up to 10,000 per patch)
	var soil := _soil_bytes(w)
	var C := N + 1
	var ginfo := _ginfo(w)
	var scf := w.scent.field.duplicate()
	if scf.size() != _sc.x * _sc.y * C:
		scf.resize(_sc.x * _sc.y * C)
	_make("af", af.to_byte_array())
	_make("ai", ai.to_byte_array())
	_make("gen", gen.to_byte_array())
	_make("life", life.to_byte_array())
	_make("hdr", hdr.to_byte_array())
	_make("free", free.to_byte_array())
	_make_empty("qf", QCAP * QFS * 4)
	_make_empty("qi", QCAP * QIS * 4)
	_make_empty("qgen", QCAP * G * EvoRegistry.MAX_STAGES * 4)   # (every life stage)
	_make("soil", soil)
	_make_empty("sdem", _soil.x * _soil.y * N * 4)
	_make_empty("sscale", _soil.x * _soil.y * N * 4)
	_make_empty("lai", _lg.x * _lg.y * _nl * 4)
	_make_empty("ltab", _lg.x * _lg.y * _nl * 4)   # LDARK: darkness per cell and layer
	_make_empty("labove", _lg.x * _lg.y * _nl * 4)
	_make_empty("ltotal", _lg.x * _lg.y * 4)
	_make("scf", scf.to_byte_array())
	_make_empty("sct", scf.size() * 4)
	_make_empty("scd", scf.size() * 4)
	_make_empty("mgs", (_mg.x * _mg.y + 1 + _blocks(_mg)) * 4)   # (+ the scan's block sums)
	_make_empty("mgf", (_mg.x * _mg.y + 1) * 4)
	_make_empty("mgi", cap * 4)
	_make_empty("sgs", (_sg.x * _sg.y + 1 + _blocks(_sg)) * 4)
	_make_empty("sgf", (_sg.x * _sg.y + 1) * 4)
	_make_empty("sgi", cap * 4)
	_make_empty("drawm", cap * 64)
	_make_empty("draws", cap * 64)
	_make_empty("part", (cap / 64 + 1) * 80)
	_make_empty("samp", SAMPLE_MAX * (G + 1) * 4)   # genes, then biomass
	_make_empty("p", (P_PICK + EvoView.PICK_N) * 4)
	_make_empty("pi", 64 * 4)
	_make("ginfo", ginfo.to_byte_array())
	_make("lin", _lin_bytes(w))
	var dl := w.death_log.duplicate()
	dl.resize(EvoWorld.DLOG_MAX * EvoWorld.DLS)
	_make("dlog", dl.to_byte_array())
	_make_empty("gath", GATH_MAX * EvoWorld.DLS * 4)
	_make("clade", _clade_bytes(w))
	_make_empty("cladn", EvoWorld.CLADE_MAX * 4)
	_cl_read = w.clade_parent.size()
	_make_set()
	_hdr = hdr
	_redo_light = true
	_redo_still = true


## The GPU's state back into the world (EvoPopulation, soil, scent, light): the GDScript
## systems carry on from there.
func pull_all(w: EvoWorld) -> void:
	if lost:
		return                                    # (nothing to pull: the world keeps what it had)
	var hb := _read("hdr").to_int32_array()
	if hb.size() < HDR_SIZE:
		return
	_hdr = hb
	count = _hdr[H_COUNT]
	_read_header(w)
	var af := _read("af").to_float32_array()
	var ai := _read("ai").to_int32_array()
	var gen := _read("gen").to_float32_array()
	var life := _read("life").to_float32_array()
	var N := EvoRegistry.ELEMENTS
	var NI := EvoPopulation.NI
	var p := EvoPopulation.new(maxi(1024, nearest_po2(count + 1)))
	p.count = count
	for i in count:
		var bi := i * AIS
		var st := ai[bi + I_STATE]
		p.state[i] = st
		if st == EvoPopulation.FREE:
			p._free.append(i)
			continue
		var b := i * AFS
		p.pos[i] = Vector3(af[b], af[b + 1], af[b + 2])
		p.vel[i] = Vector3(af[b + 4], af[b + 5], af[b + 6])
		for e in N:
			p.elem[i * N + e] = af[b + F_ELEM + e]
		p.kin_off[i] = Vector3(af[b + F_KIN], af[b + F_KIN + 1], af[b + F_KIN + 2])
		p.scent_dir[i] = Vector3(af[b + F_SDIR], af[b + F_SDIR + 1], af[b + F_SDIR + 2])
		p.energy[i] = af[b + F_ENERGY]
		p.reserve[i] = af[b + F_RESERVE]
		p.stock[i] = af[b + F_STOCK]
		p.stage_t[i] = af[b + F_STAGET]
		p.biomass[i] = af[b + F_BIOMASS]
		p.size[i] = af[b + F_SIZE]
		p.age[i] = af[b + F_AGE]
		p.light[i] = af[b + F_LIGHT]
		p.share[i] = af[b + F_SHARE]
		p.wander[i] = af[b + F_WANDER]
		for k in NI:
			p.inputs[i * NI + k] = af[b + F_INPUTS + k]
		var t := ai[bi + I_TIER]
		p.tier[i] = t
		p.stage[i] = ai[bi + I_STAGE]
		p.nstages[i] = clampi(ai[bi + I_NST], 1, EvoRegistry.MAX_STAGES)
		p.lineage[i] = ai[bi + I_LINEAGE]
		p.parent[i] = ai[bi + I_PARENT]
		p.born[i] = ai[bi + I_BORN]
		p.mode[i] = ai[bi + I_MODE]
		p.food[i] = ai[bi + I_FOOD]
		p.threat[i] = ai[bi + I_THREAT]
		p.kids[i] = ai[bi + I_KIDS]
		p.brood[i] = ai[bi + I_BROOD]
		p.clade[i] = ai[bi + I_CLADE]
		p._mover_at[i] = -1
		if st == EvoPopulation.ALIVE and t == 1:
			p._mover_at[i] = p.movers.size()
			p.movers.append(i)
	var g2 := gen.slice(0, count * G)
	g2.resize(p.capacity * G)
	p.genome = g2
	var l2 := life.slice(0, count * G * EvoRegistry.MAX_STAGES)
	l2.resize(p.capacity * G * EvoRegistry.MAX_STAGES)
	p.life = l2
	w.adult_outer = -1.0                          # (the widest adult: found again)
	w.pop = p
	clades_sync(w)
	w.death_log = dlog_read(w)                    # (the death record, back)
	w.death_n = dlog_count()
	w.lin_stats = {}                              # (the per-strategy counts, back)
	var lr := lin_read(w)
	for line in lr:
		var r: PackedFloat64Array = lr[line]
		w.lin_stats[line] = [int(r[0]), int(r[1]), int(r[2])]
	pull_grids(w)


## Soil, scent and light grids back into the world (for the overlay, or before switching).
func pull_grids(w: EvoWorld) -> void:
	if lost:
		return
	pull_soil(w)
	pull_scent(w)
	var lai := _read("lai").to_int32_array()
	if lai.size() == w.light.lai.size():
		var l := w.light.lai
		for k in lai.size():
			l[k] = lai[k] / LS
		w.light.lai = l
	var dk := _read("ltab").to_int32_array()
	if dk.size() == w.light.dark.size():
		var dd := w.light.dark
		for k in dk.size():
			dd[k] = dk[k] / LS
		w.light.dark = dd
	var tot := light_total()
	if tot.size() == w.light.total.size():
		w.light.total = tot
	w.light.k = float(w.rules.crown_darkness)
	w.light.restart()                             # (written here: the CPU's canopy built whole when it steps again)


## In "soil": what is ready for the roots, what died, then which places are under water (EvoSoil).
func _soil_bytes(w: EvoWorld) -> PackedByteArray:
	var s := w.soil
	var out := PackedInt32Array()
	var n := s.amount.size()
	out.resize(2 * n)
	for k in n:
		out[k] = roundi(s.amount[k] * ss)
		out[n + k] = roundi(s.litter[k] * ss)
	out.append_array(s.wet)
	var c := s.wet.size()
	var more := PackedInt32Array()
	more.resize(9 * c)
	for k in c:
		more[k] = roundi(s.made[k] * SF)
		more[c + k] = roundi(s.moved[k] * SF)
		more[2 * c + k] = roundi(s.power[k] * 1000.0)
		more[4 * c + k] = roundi(s.price[k] * 1000.0)
		more[5 * c + k] = roundi(s.deep[k] * SF)
		more[6 * c + k] = roundi(s.mist[k] * ss)
		more[7 * c + k] = roundi(s.drying[k] * 1000.0)
		more[8 * c + k] = roundi(s.sunk[k] * ss)
	out.append_array(more)
	out.append_array(s.under)
	return out.to_byte_array()


func push_soil(w: EvoWorld) -> void:
	if lost:
		return
	var b := _soil_bytes(w)
	rd.buffer_update(_buf["soil"], 0, b.size(), b)


## The soil only (into w.soil).
func pull_soil(w: EvoWorld) -> void:
	if lost:
		return
	var soil := _read("soil").to_int32_array()
	var a := w.soil.amount
	var l := w.soil.litter
	var n := a.size()
	if soil.size() < 2 * n:
		return
	var inv := 1.0 / ss
	for k in n:
		a[k] = soil[k] * inv
		l[k] = soil[n + k] * inv
	w.soil.amount = a
	w.soil.litter = l
	var c := w.soil.wet.size()
	var made := w.soil.made
	var moved := w.soil.moved
	var deep := w.soil.deep
	var mist := w.soil.mist
	var sunk := w.soil.sunk
	for k in c:
		made[k] = soil[2 * n + c + k] / SF
		moved[k] = soil[2 * n + 2 * c + k] / SF
		deep[k] = soil[2 * n + 6 * c + k] / SF
		mist[k] = soil[2 * n + 7 * c + k] * inv
		sunk[k] = soil[2 * n + 9 * c + k] * inv
	w.soil.made = made
	w.soil.moved = moved
	w.soil.deep = deep
	w.soil.mist = mist
	w.soil.sunk = sunk
	w.soil.under = soil.slice(2 * n + 10 * c, 2 * n + 26 * c)


## What all living hold as energy, per patch.
func held(w: EvoWorld) -> PackedFloat32Array:
	var c := w.soil.wet.size()
	var out := PackedFloat32Array()
	out.resize(c)
	if lost:
		return out
	var from := (2 * w.soil.amount.size() + 4 * c) * 4
	var none := PackedByteArray()
	none.resize(c * 4)
	rd.buffer_update(_buf["soil"], from, c * 4, none)
	if not _told:                                 # (no step yet: it doesn't know the patches)
		_write_params(w, 0.0)
	_run([[K_SUGAR, maxi(count, 1)]])
	var a := _read("soil", from, c * 4).to_int32_array()
	for k in a.size():
		out[k] = a[k] / SE
	return out


## The scent only (into w.scent.field).
func pull_scent(w: EvoWorld) -> void:
	if lost:
		return
	var scf := _read("scf").to_float32_array()
	if scf.size() == w.scent.field.size():
		w.scent.field = scf


## Leaf area per light cell (every layer), as the last canopy update made it.
func light_total() -> PackedFloat32Array:
	if lost:
		return PackedFloat32Array()
	return _read("ltotal").to_float32_array()


## Agent i's values (and genome) into the world's EvoPopulation, for the inspector.
## EvoWorld.lineage_summary, read from the GPU (agents' state, lineage, biomass, genes).
func lineage_summary(genes: PackedInt32Array) -> Dictionary:
	var out := {}
	if lost:
		return out
	var hb := _read("hdr").to_int32_array()
	if hb.size() < HDR_SIZE:
		return out
	var n: int = hb[H_COUNT]
	if n <= 0:
		return out
	var af := _read("af", 0, n * AFS * 4).to_float32_array()
	var ai := _read("ai", 0, n * AIS * 4).to_int32_array()
	var ng := genes.size()
	var L := G * EvoRegistry.MAX_STAGES
	var life := PackedFloat32Array()              # (every life stage's genes: read a part at a time)
	for i in n:
		if ng > 0 and i % 65536 == 0:
			life = _read("life", i * L * 4, mini(65536, n - i) * L * 4).to_float32_array()
		if ai[i * AIS + I_STATE] != EvoPopulation.ALIVE:
			continue
		var ln := ai[i * AIS + I_LINEAGE]
		var r: PackedFloat64Array = out.get(ln, PackedFloat64Array())
		if r.is_empty():
			r.resize(2 + ng)
		r[0] += 1.0
		r[1] += af[i * AFS + F_BIOMASS]
		var ns := maxi(ai[i * AIS + I_NST], 1)
		var o := (i % 65536) * L + (ns - 1 if EvoWorld.ana_stage < 0 else mini(EvoWorld.ana_stage, ns - 1)) * G
		for k in ng:
			r[2 + k] += life[o + genes[k]] if genes[k] < G else float(ns)
		out[ln] = r
	return out


func pull_agent(w: EvoWorld, i: int) -> void:
	if lost:
		return
	if i < 0 or i >= count:
		return
	var p := w.pop
	if i >= p.capacity:
		p._grow(nearest_po2(i + 1))
	p.count = maxi(p.count, i + 1)
	var af := _read("af", i * AFS * 4, AFS * 4).to_float32_array()
	var ai := _read("ai", i * AIS * 4, AIS * 4).to_int32_array()
	var gen := _read("gen", i * G * 4, G * 4).to_float32_array()
	var LG := G * EvoRegistry.MAX_STAGES
	var life := _read("life", i * LG * 4, LG * 4).to_float32_array()
	var N := EvoRegistry.ELEMENTS
	p.state[i] = ai[I_STATE]
	p.tier[i] = ai[I_TIER]
	p.stage[i] = ai[I_STAGE]
	p.nstages[i] = clampi(ai[I_NST], 1, EvoRegistry.MAX_STAGES)
	for k in mini(life.size(), LG):
		p.life[i * LG + k] = life[k]
	p.lineage[i] = ai[I_LINEAGE]
	p.clade[i] = ai[I_CLADE]
	p.mode[i] = ai[I_MODE]
	p.food[i] = ai[I_FOOD]
	p.threat[i] = ai[I_THREAT]
	p.pos[i] = Vector3(af[0], af[1], af[2])
	p.vel[i] = Vector3(af[4], af[5], af[6])
	for e in N:
		p.elem[i * N + e] = af[F_ELEM + e]
	p.energy[i] = af[F_ENERGY]
	p.reserve[i] = af[F_RESERVE]
	p.stock[i] = af[F_STOCK]
	p.stage_t[i] = af[F_STAGET]
	p.biomass[i] = af[F_BIOMASS]
	p.size[i] = af[F_SIZE]
	p.age[i] = af[F_AGE]
	p.light[i] = af[F_LIGHT]
	p.share[i] = af[F_SHARE]
	for k in EvoPopulation.NI:
		p.inputs[i * EvoPopulation.NI + k] = af[F_INPUTS + k]
	for k in G:
		p.genome[i * G + k] = gen[k]


# --- tools: place, erase, draw, stats -----------------------------------------------------------

## Places a design (as EvoWorld.place): the agents are queued, then born on the GPU.
func place(w: EvoWorld, design: PackedFloat32Array, pts: PackedVector3Array, line: int, clade := -1) -> int:
	if lost:
		return 0
	var comp := EvoGenome.composition(design)
	var m := EvoLight.adult_mass(design, 0, w.light.lme)   # (born with its first life stage's body)
	var nst := EvoGenome.stage_count(design)
	var LG := G * EvoRegistry.MAX_STAGES
	var made := 0
	var left := pts.size()
	var first := 0
	if _redo_light:                               # who is rooted where, before placing plants
		_write_params(w, 0.0)
		var nn := maxi(count, 1)
		_run([[K_LIGHT_CLEAR, _lg.x * _lg.y * _nl], [K_LIGHT_ADD, nn],
				[K_LIGHT_CELLS, _lg.x * _lg.y], [K_LIGHT_PLANTS, nn]])
	while left > 0:
		var batch := mini(left, QCAP)
		left -= batch
		_room(batch)
		var qf := PackedFloat32Array()
		qf.resize(batch * QFS)
		var qi := PackedInt32Array()
		qi.resize(batch * QIS)
		var qg := PackedFloat32Array()
		qg.resize(batch * LG)
		for k in batch:
			var p := pts[first + k]
			qf[k * QFS] = p.x
			qf[k * QFS + 1] = 0.0
			qf[k * QFS + 2] = p.z
			qf[k * QFS + 3] = m * w.rules.child_energy
			for e in EvoRegistry.ELEMENTS:
				qf[k * QFS + 4 + e] = comp[e] * m
			qi[k * QIS] = line
			qi[k * QIS + 1] = -1
			qi[k * QIS + 2] = clade
			qi[k * QIS + 3] = nst
			for g in nst * G:
				qg[k * LG + g] = design[g]
		var b1 := qf.to_byte_array()
		var b2 := qi.to_byte_array()
		var b3 := qg.to_byte_array()
		rd.buffer_update(_buf["qf"], 0, b1.size(), b1)
		rd.buffer_update(_buf["qi"], 0, b2.size(), b2)
		rd.buffer_update(_buf["qgen"], 0, b3.size(), b3)
		var fail0 := _hdr[H_SPAWN_FAIL] + _hdr[H_PLACE_ROOM]
		_set_hdr(H_QUEUE_N, batch)
		_write_params(w, 0.0)
		_run([[K_SPAWN, batch], [K_FIXUP, 1]])
		_read_header(w)
		made += batch - (_hdr[H_SPAWN_FAIL] + _hdr[H_PLACE_ROOM] - fail0)
		first += batch
	_redo_still = true
	_redo_light = true
	return made


## Removes the living plants rooted in the light tiles of these points (EvoWorld.place with
## replace): one erase pass per tile (radius -2: its tile only), in one submit.
func clear_tiles(w: EvoWorld, pts: PackedVector3Array) -> int:
	if lost or pts.is_empty():
		return 0
	var seen := {}
	var jobs := []
	var nn := maxi(count, 1)
	for q in pts:
		var c := w.light.cell_of(q)
		if seen.has(c):
			continue
		seen[c] = true
		jobs.append([K_ERASE, nn, EvoWorld.Pick.PLANTS, 1, q.x, q.z, -2.0])
	var before := _hdr[H_ERASED]
	_write_params(w, 0.0)
	_run(jobs)
	_read_header(w)
	_trim()
	_redo_still = true
	_redo_light = true
	return _hdr[H_ERASED] - before


## Erases (as EvoWorld.erase); radius < 0 = the whole world. Returns how many.
func erase(w: EvoWorld, at: Vector3, radius: float, pick: int, remove_body: bool) -> int:
	if lost:
		return 0
	var before := _hdr[H_ERASED]
	_write_params(w, 0.0)
	_run([[K_ERASE, maxi(count, 1), pick, 1 if remove_body else 0, at.x, at.z, radius]])
	_read_header(w)
	if remove_body:
		_trim()
	_redo_still = true
	_redo_light = true
	return _hdr[H_ERASED] - before


## A perturbation (EvoWorld.perturb) around `at`: the living it picks, within its radius
## (0: everywhere), each dies with its chance. Returns how many died.
func perturb(w: EvoWorld, pt: Dictionary, at: Vector3) -> int:
	if lost:
		return 0
	_read_header(w)                               # (the count before, fresh)
	var before := _hdr[H_PERTURB]
	_pert_calls += 1                              # (a fresh draw each time, even in one tick)
	_pert = PackedFloat32Array([pt.strength, pt.target, pt.lo, pt.hi, 1.0 if pt.log else 0.0,
			1.0 if pt.high else 0.0, pt.sharp, float((_pert_calls * 7919 + w.tick) % 1000000)])
	_write_params(w, 0.0)
	var r: float = pt.radius
	_run([[K_PERTURB, maxi(count, 1), int(pt.who), 1 if pt.remove else 0, at.x, at.z,
			r if r > 0.0 else -1.0]])
	_read_header(w)
	if pt.remove:
		_trim()
	_redo_still = true
	_redo_light = true
	return _hdr[H_PERTURB] - before


## Per strategy counts (EvoWorld.lineage_stats): lineage -> [births, deaths, kids of the
## dead, light] (light: at the last graph sample).
func lin_read(w: EvoWorld) -> Dictionary:
	var out := {}
	if lost or w.lin_base < 0:
		return out
	var b := _read("lin").to_int32_array()
	for k in mini(b.size() / LINS, EvoWorld.LIN_MAX):
		var o := k * LINS
		if b[o] == 0 and b[o + 1] == 0 and b[o + 3] == 0:
			continue
		out[w.lin_base + k] = PackedFloat64Array([b[o], b[o + 1], b[o + 2], b[o + 3] / 100.0])
	return out


## The death record (EvoWorld.deaths_logged): the whole ring.
func dlog_read(_w: EvoWorld) -> PackedFloat32Array:
	if lost:
		return PackedFloat32Array()
	return _read("dlog").to_float32_array()


func dlog_count() -> int:
	return _hdr[H_DLOG] if _hdr.size() > H_DLOG else 0


## About n living plants (EvoWorld.sample_living), gathered on the GPU.
func gather(w: EvoWorld, n: int) -> PackedFloat32Array:
	if lost:
		return PackedFloat32Array()
	var alive: float = w.stats.alive[w.stats.alive.size() - 1] if w.stats.alive.size() > 0 else float(count)
	_set_hdr(H_GATHER, 0)
	_write_params(w, 0.0)
	var buf := PackedFloat32Array()
	var p_ := PackedFloat32Array([minf(float(n) / maxf(alive, 1.0), 1.0)])
	rd.buffer_update(_buf["p"], 48 * 4, 4, p_.to_byte_array())
	_run([[K_GATHER, maxi(count, 1)]])
	var hb := _read("hdr").to_int32_array()
	if hb.size() < HDR_SIZE:
		return buf
	_hdr = hb
	var k := mini(_hdr[H_GATHER], GATH_MAX)
	if k <= 0:
		return buf
	return _read("gath", 0, k * EvoWorld.DLS * 4).to_float32_array()


## A new sowing (EvoWorld.reset_lineage_stats): the counts from the world (zero).
func reset_lin(w: EvoWorld) -> void:
	if lost:
		return
	rd.buffer_update(_buf["lin"], 0, EvoWorld.LIN_MAX * LINS * 4, _lin_bytes(w))


func _lin_bytes(w: EvoWorld) -> PackedByteArray:
	var a := PackedInt32Array()
	a.resize(EvoWorld.LIN_MAX * LINS)
	if w.lin_base >= 0:
		for line in w.lin_stats:
			var k: int = line - w.lin_base
			if k >= 0 and k < EvoWorld.LIN_MAX:
				var r: Array = w.lin_stats[line]
				a[k * LINS] = r[0]
				a[k * LINS + 1] = r[1]
				a[k * LINS + 2] = r[2]
	return a.to_byte_array()


## The movers to draw, as a MultiMesh buffer (16 floats each: transform 3x4 + colour):
## [buffer, how many]. Made by the last step (or now, if no step ran since: paused).
func movers_buffer() -> Array:
	if lost:
		return [PackedFloat32Array(), 0]
	_movers_asked = Time.get_ticks_msec()
	var n := _movers_n
	if not _movers_fresh:
		if _movers_alive == 0 and not _redo_still:    # (no step since, nothing placed: still none)
			return [PackedFloat32Array(), 0]
		n = _draw_now(false, -1)
	_movers_fresh = false
	if n <= 0:
		return [PackedFloat32Array(), 0]
	return [_read("drawm", 0, n * 64).to_float32_array(), n]


## Part `chunk` of the plants and corpses (slots chunk, chunk + 4...) to draw, made now.
func still_buffer(chunk: int) -> Array:
	if lost:
		return [PackedFloat32Array(), 0]
	var n := _draw_now(true, chunk)
	if n <= 0:
		return [PackedFloat32Array(), 0]
	return [_read("draws", 0, n * 64).to_float32_array(), n]


## (Kept for EvoView: the plants are no longer drawn inside a step, see step().)
func want_still(_chunk: int) -> void:
	pass


## Colour by a gene (EvoView.color_gene): x = gene index (-1: by the body's elements),
## y = low end of its range (negative: log scale, -low), z = high end.
var draw_color := Vector3(-1.0, 0.0, 1.0)
## perturb(): strength, target (-1 alike, -2 height now, k gene), lo, hi, log (1/0), high
## (1/0), sharp, salt (params 40..47)
var _pert := PackedFloat32Array([0, -1, 0, 1, 0, 1, 1, 0])
var _pert_calls := 0
var _movers_n := 0
var _movers_fresh := false
var _movers_alive := 1                         # movers in the last step (H_MOVERS); 1: unknown yet
var _mgrid_empty := false                      # the movers' grid holds nobody (built with none)
var _movers_asked := -100000                   # last movers_buffer() (ms): the world is on screen
var _stats_ready := false


func _draw_now(still: bool, chunk: int) -> int:
	_set_hdr(H_DRAW_S if still else H_DRAW_M, 0)
	_run([[K_DRAW, maxi(count, 1), 1 if still else 0, chunk, draw_color.x, draw_color.y, draw_color.z]])
	var hb := _read("hdr").to_int32_array()
	if hb.size() < HDR_SIZE:
		return 0
	_hdr = hb
	return _hdr[H_DRAW_S if still else H_DRAW_M]


## Every plant and corpse at once (for tests): [buffer, how many].
func draw_buffer(still: bool) -> Array:
	if not still:
		return movers_buffer()
	_set_hdr(H_DRAW_S, 0)
	_run([[K_DRAW, maxi(count, 1), 1, -1, draw_color.x, draw_color.y, draw_color.z]])
	var hb := _read("hdr").to_int32_array()
	if hb.size() < HDR_SIZE:
		return [PackedFloat32Array(), 0]
	_hdr = hb
	var n := _hdr[H_DRAW_S]
	if n <= 0:
		return [PackedFloat32Array(), 0]
	var data := _read("draws" if still else "drawm", 0, n * 64).to_float32_array()
	return [data, n]


## Sums over every agent: [alive, corpses, movers, eaters, biomass, elements x4, modes x7, elements of the corpses x4]
func _sums(ran := false) -> PackedFloat32Array:
	var groups := maxi(ceili(count / 64.0), 1)
	if not ran:
		_run([[K_STATS, groups * 64]])
	var part := _read("part", 0, groups * 80).to_float32_array()
	var out := PackedFloat32Array()
	out.resize(20)
	for g in groups:
		for k in 20:
			out[k] += part[g * 20 + k]
	return out


## Elements in the soil + in every body (the conservation check).
func matter_totals() -> PackedFloat32Array:
	if lost:
		var z := PackedFloat32Array()
		z.resize(EvoRegistry.ELEMENTS)
		return z
	var s := _sums()
	var t := _soil_totals()
	for e in EvoRegistry.ELEMENTS:
		t[e] += s[5 + e]
	return t


## The same, apart: EvoWorld.matter_parts.
func matter_parts(w: EvoWorld) -> Array:
	var out := [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	for a in out:
		a.resize(EvoRegistry.ELEMENTS)
	if lost:
		return out
	var s := _sums()
	pull_soil(w)
	for e in EvoRegistry.ELEMENTS:
		out[1][e] = s[16 + e]
		out[2][e] = s[5 + e] - s[16 + e]
	return out


func _soil_totals() -> PackedFloat32Array:
	var soil := _read("soil").to_int32_array()
	var N := EvoRegistry.ELEMENTS
	var t := PackedFloat32Array()
	t.resize(N)
	var acc := PackedFloat64Array()
	acc.resize(N)
	for c in _soil.x * _soil.y * 2:
		for e in N:
			acc[e] += soil[c * N + e]
	for e in N:
		t[e] = acc[e] / ss
	var cells := _soil.x * _soil.y
	var moved := 0.0                              # (sugar on its way between bodies and stores: EvoSoil.moved)
	for c in cells:
		moved += soil[cells * (2 * N + 2) + c]
		t[1] += soil[cells * (2 * N + 7) + c] / ss
	for k in range(cells * (2 * N + 10), soil.size()):
		t[1] += soil[k]
	t[0] += moved / SF
	return t


## A stats sample (EvoStats) from the GPU: sums, and gene means from SAMPLE_MAX agents.
func sample_stats(w: EvoWorld) -> void:
	if lost:
		return
	var s := _sums(_stats_ready)                  # (done by the step when it was due)
	if not _stats_ready:
		_set_hdr(H_SAMPLE_N, 0)
		_run([[K_SAMPLE, maxi(count, 1)]])
		var hb := _read("hdr").to_int32_array()
		if hb.size() < HDR_SIZE:
			return
		_hdr = hb
	_stats_ready = false
	var gn := mini(_hdr[H_SAMPLE_N], SAMPLE_MAX)
	var sum := PackedFloat64Array()
	var sum2 := PackedFloat64Array()
	var wsum := PackedFloat64Array()
	var wtot := 0.0
	sum.resize(G)
	sum2.resize(G)
	wsum.resize(G)
	if gn > 0:
		var samp := _read("samp", 0, gn * (G + 1) * 4).to_float32_array()
		for k in gn:
			var m := samp[k * (G + 1) + G]
			wtot += m
			for g in G:
				var v := samp[k * (G + 1) + g]
				sum[g] += v
				sum2[g] += v * v
				wsum[g] += m * v
	var modes := PackedInt32Array()
	modes.resize(EvoBrainDefs.ACTIONS.size())
	for a in modes.size():
		modes[a] = int(s[9 + a]) if a < 7 else 0
	w.stats.record(w, int(s[0]), int(s[1]), s[4], int(s[2]), int(s[3]), modes, sum, sum2, gn,
			_soil_totals(), wsum, wtot)


## The agent under the mouse (EvoView.pick; pp: EvoView.pick_params); -1 = none.
## Two passes: the smallest key, then whose it is.
func pick(pp: PackedFloat32Array) -> int:
	if lost or count <= 0:
		return -1
	var pb := pp.to_byte_array()
	rd.buffer_update(_buf["p"], P_PICK * 4, pb.size(), pb)
	_set_hdr(H_PICK, 0x7f7fffff)                  # (the largest float)
	_set_hdr(H_PICK + 1, -1)
	_run([[K_PICK, count, 0], [K_PICK, count, 1]])
	var got := _read("hdr", (H_PICK + 1) * 4, 4).to_int32_array()
	return got[0] if got.size() == 1 else -1


## Per cell of a grid (w x h cells of `cell` m): plants' mass (what 0), animals (1),
## corpses' mass (2). For the overlay.
func density(what: int, gw: int, gh: int, cell: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(gw * gh)
	if lost:
		return out
	var af := _read("af", 0, maxi(count, 1) * AFS * 4).to_float32_array()
	var ai := _read("ai", 0, maxi(count, 1) * AIS * 4).to_int32_array()
	var inv := 1.0 / cell
	for i in count:
		var st := ai[i * AIS]
		var t := ai[i * AIS + I_TIER]
		var hit := false
		match what:
			0: hit = st == EvoPopulation.ALIVE and t == 0
			1: hit = st == EvoPopulation.ALIVE and t == 1
			2: hit = st == EvoPopulation.CORPSE
		if not hit:
			continue
		var b := i * AFS
		var c := clampi(int(af[b] * inv), 0, gw - 1) + gw * clampi(int(af[b + 2] * inv), 0, gh - 1)
		out[c] += 1.0 if what == 1 else af[b + F_BIOMASS]
	return out


# --- buffers ---------------------------------------------------------------------------------

## Per gene: min, max, mutation size, flags (1 int, 2 mutable, 4 by a factor). A gene
## locked in the world (EvoWorld.locked) is not mutable.
## After the gene info (ng x 4): the draw colour table (EvoView.draw_table, DRAW_TABLE floats).
const DRAW_TABLE := 4912
var _draw_table := PackedFloat32Array()


## The colours by species or genetic group (EvoView): written after the gene info.
func set_draw_table(t: PackedFloat32Array) -> void:
	_draw_table = t
	if lost or not _buf.has("ginfo") or t.size() != DRAW_TABLE:
		return
	var data := t.to_byte_array()
	rd.buffer_update(_buf["ginfo"], EvoRegistry.gene_count() * 16, data.size(), data)


func _ginfo(w: EvoWorld) -> PackedFloat32Array:
	var ng := EvoRegistry.gene_count()
	var ginfo := PackedFloat32Array()
	ginfo.resize(ng * 4 + DRAW_TABLE)
	if _draw_table.size() == DRAW_TABLE:
		for k in DRAW_TABLE:
			ginfo[ng * 4 + k] = _draw_table[k]
	for k in ng:
		var gd: Dictionary = EvoRegistry.GENES[k]
		var mutable: bool = gd.get("mutable", true) and not (k < w.locked.size() and w.locked[k] != 0)
		ginfo[k * 4] = gd["min"]
		ginfo[k * 4 + 1] = gd["max"]
		ginfo[k * 4 + 2] = gd["mut"]
		ginfo[k * 4 + 3] = (1 if gd.get("int", false) else 0) + (2 if mutable else 0) 				+ (4 if gd.get("log", false) else 0) + (8 if gd.has("step") else 0) + (16 if gd.get("whole", false) else 0) \
				+ (32 if gd.get("steps", false) else 0)
	return ginfo


## The world's gene locks changed: the next births follow them.
func set_locked(w: EvoWorld) -> void:
	if lost or not _buf.has("ginfo"):
		return
	var data := _ginfo(w).to_byte_array()
	rd.buffer_update(_buf["ginfo"], 0, data.size(), data)


func _make(name: String, data: PackedByteArray) -> void:
	if _buf.has(name) and _buf[name].is_valid():
		rd.free_rid(_buf[name])
	if data.size() == 0:
		data.resize(16)
	_buf[name] = rd.storage_buffer_create(data.size(), data)


func _make_empty(name: String, bytes: int) -> void:
	var data := PackedByteArray()
	data.resize(maxi(bytes, 16))
	_make(name, data)


func _make_set() -> void:
	var list: Array[RDUniform] = []
	for k in BINDINGS.size():
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = k
		u.add_id(_buf[BINDINGS[k]])
		list.append(u)
	if _uset.is_valid() and rd.uniform_set_is_valid(_uset):
		rd.free_rid(_uset)
	_uset = rd.uniform_set_create(list, _shader, 0)


## Enough slots for n more agents (the free ones aren't counted: they may all be taken).
func _room(n: int) -> void:
	if count + n > cap:
		_grow(nearest_po2(count + n) * 2)


## More agent slots: the agent buffers are copied on the GPU into bigger ones.
func _grow(new_cap: int) -> void:
	var old := cap
	cap = new_cap
	for spec in [["af", AFS * 4], ["ai", AIS * 4], ["gen", G * 4], ["free", 4],
			["life", G * EvoRegistry.MAX_STAGES * 4]]:
		var name: String = spec[0]
		var per: int = spec[1]
		var data := PackedByteArray()
		data.resize(cap * per)
		var nb := rd.storage_buffer_create(data.size(), data)
		rd.buffer_copy(_buf[name], nb, 0, 0, old * per)
		rd.free_rid(_buf[name])
		_buf[name] = nb
	_make_empty("mgi", cap * 4)
	_make_empty("sgi", cap * 4)
	_make_empty("drawm", cap * 64)
	_make_empty("draws", cap * 64)
	_make_empty("part", (cap / 64 + 1) * 80)
	_make_set()
	_redo_still = true


## Clades (EvoWorld): the table as the GPU keeps it (header: per sown gene, log and 1 /
## span; then per clade: parent, founded, lineage, founder's scaled genes).
var _cl_read := 0                              # clades already copied into the world
var _clade_codes := PackedFloat32Array()        # per clade: its colour code (EvoView; -1 grey)


## The colour code of every clade (EvoView, colouring by clade).
func set_clade_codes(codes: PackedFloat32Array) -> void:
	_clade_codes = codes
	if lost or not _buf.has("clade"):
		return
	var a := codes.slice(0, mini(codes.size(), EvoWorld.CLADE_MAX))
	if a.is_empty():
		return
	rd.buffer_update(_buf["clade"], (CLH + EvoWorld.CLADE_MAX * CLS) * 4, a.size() * 4, a.to_byte_array())


func _clade_bytes(w: EvoWorld) -> PackedByteArray:
	var a := PackedFloat32Array()
	a.resize(CLH + EvoWorld.CLADE_MAX * CLS + EvoWorld.CLADE_MAX)
	var cd := CLH + EvoWorld.CLADE_MAX * CLS
	for c in EvoWorld.CLADE_MAX:
		a[cd + c] = _clade_codes[c] if c < _clade_codes.size() else -1.0
	for k in EvoWorld.CLADE_SCALE.size():
		a[k] = EvoWorld.CLADE_SCALE[k]
	var NG := EvoWorld.CLADE_NF
	for c in w.clade_parent.size():
		var b := CLH + c * CLS
		a[b] = w.clade_parent[c]
		a[b + 1] = w.clade_born[c]
		a[b + 2] = w.clade_line[c]
		for k in NG:
			a[b + 3 + k] = w.clade_found[c * NG + k]
	return a.to_byte_array()


## The clades founded on the GPU since the last call, into the world's table.
func clades_sync(w: EvoWorld) -> void:
	if lost:
		return
	var hb := _read("hdr").to_int32_array()
	if hb.size() < HDR_SIZE:
		return
	var n := mini(hb[H_CLADES], EvoWorld.CLADE_MAX)
	if n <= _cl_read:
		return
	var NG := EvoWorld.CLADE_NF
	var a := _read("clade", (CLH + _cl_read * CLS) * 4, (n - _cl_read) * CLS * 4).to_float32_array()
	for j in n - _cl_read:
		var b := j * CLS
		w.clade_parent.append(int(a[b]))
		w.clade_born.append(a[b + 1])
		w.clade_line.append(int(a[b + 2]))
		w.clade_found.append_array(a.slice(b + 3, b + 3 + NG))
	_cl_read = n


## Agents alive per clade (the world's clades: clades_sync first).
func clade_counts(n: int) -> PackedInt32Array:
	if lost or n <= 0:
		return PackedInt32Array()
	_run([[K_CLADE_CLEAR, EvoWorld.CLADE_MAX], [K_CLADE_COUNT, maxi(count, 1)]])
	return _read("cladn", 0, mini(n, EvoWorld.CLADE_MAX) * 4).to_int32_array()

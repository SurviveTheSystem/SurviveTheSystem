class_name EvoWorld
extends RefCounted
## One complete simulation, with no nodes: several can run at the same time (EvoRunner,
## one per worker thread) and faster than real time. Reproducible: same seed, same run.
##
## A step: every system in `systems`, in order, then the stats every few steps.
## Matter is conserved: what bodies are made of comes out of the ground and air of the world's planet, and goes
## back there (EvoSoil, EvoPlanetLink), never created or lost (except placing a design, which brings its own body).

const MetabolismSys := preload("res://evo/systems/sys_metabolism.gd")
const LifecycleSys := preload("res://evo/systems/sys_lifecycle.gd")
const ReproductionSys := preload("res://evo/systems/sys_reproduction.gd")
const DecaySys := preload("res://evo/systems/sys_decay.gd")
const BrainSys := preload("res://evo/systems/sys_brain.gd")
const ActSys := preload("res://evo/systems/sys_act.gd")

var name := "World"
var world_seed := 1
var rng := RandomNumberGenerator.new()
var size := Vector2(256, 256)
var tick := 0
var time := 0.0
var max_agents := 0                           # 0 = no limit (the arrays grow as needed)
## Per gene, 1 = never mutates in this world (the strategy panel: only some genes evolve).
## Empty: every gene may. Changed through set_locked() (the GPU engine keeps a copy).
var locked := PackedByteArray()
## Strategies sown by the strategy panel: lineage -> {"name", "genome"} (EvoStrategies).
var strategies := {}
## Per strategy (lineages lin_base .. lin_base + LIN_MAX - 1, from the last sowing; -1: none):
## lineage -> [offspring established, deaths, offspring of the dead]. reset_lineage_stats()
## at sowing. GPU engine: kept there (lineage_stats() reads it).
const LIN_MAX := 4096
## Individuals (the strategy analysis): every plant that dies is written in death_log, a
## ring of the last DLOG_MAX deaths, DLS floats each: the DLOG_GENES traits of its last life stage,
## then lineage, offspring established, age, mass, size, time of death, height, 0.
## sample_living(): living plants, the same layout but ... size, light, height, crown,
## and the traits of the life stage analysed (ana_stage).
const DLOG_MAX := 32768
const DLS := 28
const DLOG_NG := 20                            # traits per record (EvoStrategies.TRAITS)
static var DLOG_GENES := _dlog_genes()
var death_log := PackedFloat32Array()          # (sized at the first death)
var death_n := 0                               # deaths written so far (the ring: death_n % DLOG_MAX)
var sow_time := 0.0                            # the last sowing (reset_lineage_stats)
var lin_base := -1
var lin_stats := {}
## Clades (descent): every agent carries one, inherited at birth. A child whose genes, in any
## life stage, drifted more than CLADE_R (the DLOG_GENES traits, each scaled to its sowing range
## as the genetic groups: EvoStats) from its clade's founder founds a new clade, a branch of its
## parent's. Another number of life stages: always a new clade. A placed design starts a root clade (one per lineage and genome). Per clade:
## its parent (-1: a root), when it was founded, its founder's scaled genes (CLADE_NF:
## CLADE_NG per life stage, 0 past its last).
## GPU engine: the table is kept there too (EvoGpu: "clade"), read back by clades_sync().
const CLADE_MAX := 8192
const CLADE_NG := DLOG_NG
const CLADE_NF := CLADE_NG * EvoRegistry.MAX_STAGES
const CLADE_R := 0.2
static var CLADE_SCALE := _clade_scale()      # per gene: log (1/0), 1 / span (0: unused slot)
var clade_parent := PackedInt32Array()
var clade_born := PackedFloat32Array()
var clade_line := PackedInt32Array()           # the lineage it descends from (its root's)
var clade_found := PackedFloat32Array()        # CLADE_NF per clade


static func _clade_scale() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(CLADE_NG * 2)
	for g in mini(CLADE_NG, EvoStrategies.TRAITS.size()):
		var r: Array = EvoStrategies.TRAITS[g]
		var lg: bool = r[3] == "log"
		var lo := float(r[1])
		var hi := float(r[2])
		out[2 * g] = 1.0 if lg else 0.0
		out[2 * g + 1] = 1.0 / maxf(log(maxf(hi, 1e-4)) - log(maxf(lo, 1e-4)) if lg else hi - lo, 1e-6)
	return out


## Genome g (at offset o, n life stages) scaled as clades compare genes (CLADE_NF).
static func clade_genes(g: PackedFloat32Array, o: int, n: int) -> PackedFloat32Array:
	var x := PackedFloat32Array()
	x.resize(CLADE_NF)
	var G := EvoRegistry.gene_count()
	for s in n:
		for k in EvoStrategies.TRAITS.size():
			var gi := DLOG_GENES[k]
			var v := g[o + s * G + gi] if gi < G else float(n)
			x[s * CLADE_NG + k] = (log(maxf(v, 1e-4)) if CLADE_SCALE[2 * k] > 0.5 else v) * CLADE_SCALE[2 * k + 1]
	return x


## Most a scaled gene of x (n life stages) differs from clade c's founder, in any stage (another
## number of stages: that trait differs already in the first).
func clade_dist(x: PackedFloat32Array, n: int, c: int) -> float:
	var d := 0.0
	var b := c * CLADE_NF
	for s in n:
		for k in EvoStrategies.TRAITS.size():
			d = maxf(d, absf(x[s * CLADE_NG + k] - clade_found[b + s * CLADE_NG + k]))
	return d


func _clade_new(x: PackedFloat32Array, parent_clade: int, line: int) -> int:
	if clade_parent.size() >= CLADE_MAX:
		return parent_clade                        # (table full: it stays in its parent's)
	clade_parent.append(parent_clade)
	clade_born.append(time)
	clade_line.append(line)
	clade_found.append_array(x)
	return clade_parent.size() - 1


## A child's clade: its parent's, or a new branch of it if it drifted far from its founder.
func clade_for_birth(g: PackedFloat32Array, o: int, n: int, parent_clade: int, line: int) -> int:
	var x := clade_genes(g, o, n)
	if parent_clade < 0 or parent_clade >= clade_parent.size():
		return _clade_new(x, -1, line)
	if clade_dist(x, n, parent_clade) <= CLADE_R:
		return parent_clade
	return _clade_new(x, parent_clade, line)


## A placed design's clade: a root of this lineage as alike, or a new root.
func clade_for_place(design: PackedFloat32Array, line: int) -> int:
	var n := EvoGenome.stage_count(design)
	var x := clade_genes(design, 0, n)
	for c in clade_parent.size():
		if clade_parent[c] < 0 and clade_line[c] == line and clade_dist(x, n, c) <= 1e-4:
			return c
	return _clade_new(x, -1, line)


## The clade table up to date (GPU engine: the clades founded there copied in).
func clades_sync() -> void:
	if engine != null:
		engine.clades_sync(self)


## Agents alive per clade (index: clade), the table synced first.
func clade_counts() -> PackedInt32Array:
	clades_sync()
	var n := clade_parent.size()
	if engine != null:
		return engine.clade_counts(n)
	var out := PackedInt32Array()
	out.resize(n)
	for i in pop.count:
		if pop.state[i] == EvoPopulation.ALIVE:
			var c := pop.clade[i]
			if c >= 0 and c < n:
				out[c] += 1
	return out


## Only the clades marked in keep stay (renumbered in order; a kept one's parent must be
## kept too); the agents of the others: -1. Returns old -> new (-1: gone).
func clades_keep(keep: PackedByteArray) -> PackedInt32Array:
	if engine != null:
		engine.pull_all(self)
	var n := clade_parent.size()
	var map := PackedInt32Array()
	map.resize(n)
	var np := PackedInt32Array()
	var nb := PackedFloat32Array()
	var nl := PackedInt32Array()
	var nf := PackedFloat32Array()
	for c in n:
		map[c] = -1
		if c < keep.size() and keep[c] != 0:
			map[c] = np.size()
			var pa := clade_parent[c]
			np.append(map[pa] if pa >= 0 else -1)
			nb.append(clade_born[c])
			nl.append(clade_line[c])
			nf.append_array(clade_found.slice(c * CLADE_NF, (c + 1) * CLADE_NF))
	clade_parent = np
	clade_born = nb
	clade_line = nl
	clade_found = nf
	for i in pop.count:
		var c := pop.clade[i]
		pop.clade[i] = map[c] if c >= 0 and c < n else -1
	if engine != null:
		engine.push_all(self)
	return map


func clades_clear() -> void:
	clade_parent = PackedInt32Array()
	clade_born = PackedFloat32Array()
	clade_line = PackedInt32Array()
	clade_found = PackedFloat32Array()


## Time back to 0: the clades of the living kept as roots founded at 0 (renumbered), the
## rest forgotten.
func clades_compact() -> void:
	var map := {}
	var np := PackedInt32Array()
	var nb := PackedFloat32Array()
	var nl := PackedInt32Array()
	var nf := PackedFloat32Array()
	for i in pop.count:
		if pop.state[i] != EvoPopulation.ALIVE:
			continue
		var c := pop.clade[i]
		if c < 0 or c >= clade_parent.size():
			pop.clade[i] = -1
			continue
		if not map.has(c):
			map[c] = np.size()
			np.append(-1)
			nb.append(0.0)
			nl.append(clade_line[c])
			nf.append_array(clade_found.slice(c * CLADE_NF, (c + 1) * CLADE_NF))
		pop.clade[i] = map[c]
	clade_parent = np
	clade_born = nb
	clade_line = nl
	clade_found = nf
## Perturbations (the lab's Perturbation tab): events that kill part of the living in an
## area, now and then, for everyone alike or aimed at a gene. Each a Dictionary:
##   on, every (s, mean time between two), random (bool: random times, else regular),
##   radius (m; 0 = the whole world), strength (0..1: chance each one hit dies),
##   who (0 all alive, 1 plants, 2 movers), target (-1 everyone alike, -2 height now, k:
##   gene k), lo / hi / log (the target's range), high (bool: high values hit more, else
##   low), sharp (how much more: chance x f^sharp, f = 0..1 along the range), remove (bool:
##   bodies back to the soil, else corpses). Kept up to date here: next (time of the next
##   one), events, killed.
var perturbations: Array = []
## Control (EvoPlay): the agent the player's keys drive instead of its brain (-1: none; the
## one born at controlled_born: its slot, reused later, is another agent), the way it is
## asked to go on the ground (x, z; length 0..1 of its top speed), and the one that can't
## die of hunger or old age (the Play entity; -1: none).
var controlled := -1
var controlled_born := -1
var control := Vector2.ZERO
var immortal := -1


## The player takes agent i (-1: lets go). Plants are only followed (they don't move).
func take_control(i: int, cannot_starve := false) -> void:
	controlled = i
	control = Vector2.ZERO
	immortal = i if cannot_starve else -1
	controlled_born = -1
	if i >= 0:
		controlled_born = engine.born_of(self, i) if engine != null else pop.born[i]


## Where the controlled agent is and whether it is still that one, alive: [ok, position].
## Gone (died, slot reused): control ends.
func control_state() -> Array:
	if controlled < 0:
		return [false, Vector3.ZERO]
	var r: Array
	if engine != null:
		r = engine.agent_state(self, controlled)
	else:
		var i := controlled
		r = [i < pop.count and pop.state[i] == EvoPopulation.ALIVE, pop.born[i], pop.pos[i] if i < pop.count else Vector3.ZERO]
	if not r[0] or int(r[1]) != controlled_born:
		take_control(-1)
		return [false, Vector3.ZERO]
	return [true, r[2]]
var event_log: Array = []                      # recent events: [centre, radius, time] (drawn)
const PERTURBED := "perturbation"

## Plants don't move: their contact grid is rebuilt every `plant_grid_every` steps. (Plant
## metabolism, life stages, reproduction and decay have their own `every`, per system:
## EvoSystem.every. Movers think and act every step.) All tunable in the lab's Settings.
var plant_grid_every := 8

var pop: EvoPopulation
var soil := EvoSoil.new()
var land: RefCounted = null                   # its planet's ground (EvoLand, with a `planet`)
var link: RefCounted = null                   # to its planet, once it is made (EvoRunner). It lives on nothing else
var waiting: Array[Callable] = []             # what waits for its planet (when_ready)
var kept := {}                                # a loaded world's planet as it was saved, until it is made
var grid_movers := EvoSpatial.new()           # alive movers
var grid_still := EvoSpatial.new()            # plants and corpses
var scent := EvoScent.new()
var light := EvoLight.new()                   # canopy shade (plants shade each other)
var stats := EvoStats.new()
var systems: Array[EvoSystem] = []

## The physics of this world: change them per world to compare runs (EvoRunner sweeps).
var rules := {
	"photo_rate": 1.2,        # energy per second per unit of leaf: x light_opt x its light curve (EvoLight.response: a Gaussian on the log of light, peak at light_opt, as high as its specialisation)
	"upkeep_base": 0.25,      # energy per second per unit of mass
	"move_cost": 0.6,         # extra upkeep per unit of mass at mobility 1 (x how fast it goes)
	"flight_cost": 1.2,       # extra upkeep per unit of mass at flight 1
	"defence_cost": 0.8,
	"photo_cost": 0.2,        # leaves cost too, x light_opt (sun leaves: more machinery to keep)
	"grow_rate": 1.0,         # growth per second, x growth gene x mass
	"uptake_rate": 0.5,       # max element uptake per second per unit of leaf
	"grow_cost": 0.4,         # energy burnt per unit of mass built, besides the sugar it is made of
	"child_energy": 0.0,      # energy given to offspring per unit of their mass (above its energy_cap: its seed reserve). 0: off, a child starts with none (plants live on light at once; animals starve at birth: they need some, 6)
	"decay_rate": 0.1,        # part of a dead body that goes back per second: its water into the air, as fast in dry air, slower in moist air
	"decay_time": 30.0,       # seconds until a dead body is gone: the water it still holds goes into the ground under it
	"max_speed": 8.0,
	"fly_height": 12.0,
	"planet_rate": 2.0,       # steps of the planet (rain, rot, rivers...) per second of the world
	"wind_speed": 0.5,        # m per second: how fast the wind carries the air's water
	"wind_to": 70.0,          # where the wind goes, in degrees: 0 along x (right on the map), 90 along z (down), 180 left, 270 up
	"shade_cools": 8.0,       # °C colder where no sun comes through the leaves (half as dark: half of it)
	"dry_cools": 3.0,         # °C colder for each unit of water that goes into the air per step on 4 x 4 m (8 at most)
	"air_rises": 0.1,         # m per second: moist air is light, its water goes up this much faster than down
	"high_cools": 20.0,       # °C colder in the air at the top of the world (64 m) than at 0 m: cold air holds less water, so clouds form high
	"deep_cools": 4.0,        # °C colder deep in the ground than bare ground in the sun
	"rot_speed": 5.0,         # how fast dead matter rots on and in the ground, and goes into it, x this (1: as on a planet without the lab's life)
	"humus": 0.1,             # part of what rots in the ground that becomes humus: it rots 10 x slower and helps the ground hold water
	"dead_roots": 0.25,       # part of a dead plant's carbon that was its roots: it goes into the ground below, the deeper the taller it was
	"flow_sea_dries": 1.0,    # how fast each step of the planet's cycles goes, x its usual speed (EvoPlanetRulesGpu.FLOWS; set in the Cycles panel)
	"flow_ground_dries": 1.0,
	"flow_leaves": 1.0,
	"flow_dead_dry": 1.0,
	"flow_rain": 1.0,
	"flow_soaks": 1.0,
	"flow_springs": 1.0,
	"flow_roots": 1.0,
	"flow_rot": 1.0,
	"flow_humus": 1.0,
	"flow_humus_rots": 1.0,
	"flow_gas_in": 1.0,
	"flow_gas_out": 1.0,
	"nitrogen_fixing": 0.02,  # what lives on the roots takes up to this much nitrogen from the air per m² per second, where leaves work and the ground has too little (0: off)
	"fixing_cost": 1.6,       # sugar a plant burns per unit of nitrogen fixed from the air (at least 0.75: the reaction itself)
	"root_weathering": 0.02,  # roots dissolve up to this much rock per m² per second, when the water holds too little of it (0: off)
	"energy_cap": 50.0,       # energy a body can hold, per unit of mass
	"element_cap": 50.0,      # elements a body can hold beyond its own (its stock), per unit of mass: for its next stage's body and its seeds
	"seed_keep": 0.5,         # an adult plant keeps this share of its energy store; what it has above goes into seeds
	"bite_rate": 1.5,         # mass bitten per second, x bite gene x size
	"sugar_energy": 4.0,      # energy in a unit of sugar (EvoBody): leaves make it, bodies burn it or are built of it
	"transpiration": 4.0,     # units of water leaves let into the air per unit of sugar they make (less in moist air)
	"scent_scale": 0.5,       # how strong a smell reads (food scent input)
	"light": 1.0,             # sunlight at noon (0..1)
	"day_length": 0.0,        # seconds of a day / night cycle (0 = always noon)
	"night_light": 0.1,       # sunlight at midnight (0..1), with a day / night cycle
	"shape_height": 0.9,      # the best height (m) of a plant 1 m wide: its shape costs nothing there (EvoCosts.shape_cost)
	"shape_slope": 0.8,       # ... and of any width: shape_height x width^this (1: the same proportions at every size; below: big plants are flatter)
	"shape_strictness": 0.1,  # a plant off its best height costs its working leaves x this x ln(height / best height)² per second: higher = fewer shapes live
	"core_share": 0.2,        # a plant's core (solid, from the ground to its top): this x its crown's width, at least size_step, at most its crown (0: none); nothing sprouts or grows into another's core or top (EvoLight.solid_hit)
	"top_thickness": 0.5,     # the top of its crown, this many m thick, is solid too (0: none); below it, its crown is open: plants live in its shade
	"adult_room": 1.0,        # 1: a plant sprouts only where its adult body (its last life stage's) would fit among its neighbours' adult bodies (their cores and tops: EvoWorld.room_to_grow); 0: only its newborn body needs room
	"exclusion": 0.0,         # 0 (default): crowns overlap; the same light layer shares, a lower one gets the shade of those above, seeds sprout under crowns. 1: overlapping crowns: the lower gets no light there; no seed sprouts in a crown
	"crown_darkness": 1.5,    # how dark one crown is, whatever its size: light under n crowns = exp(-this x n) (1.5: 22%)
	"light_spread": 0.25,     # how wide plants' light curve is: width = this / specialisation, on the log of light (EvoLight.response)
	"leaf_cost_exp": 0.5,     # leaf costs (photo_cost, growth_upkeep) x best light^this; income x best light (below 1: shade plants stay small)
	"size_step": 0.25,        # widths and heights in steps of this many m, at least one step (0: off)
	"side_light": 1.0,        # its sides make energy too: working area = top area + this x side area (π width x height), in the light at its top (0: top only)
	"light_layer": 2.0,       # height layers this thick (m): tops in the same layer share its light, lower ones get the shade of those above
	"leaf_mass_exp": 0.5,     # thin shade leaves weigh less: a plant crown's mass = H x W x min(best light, 1)^this (0: all alike; EvoLight.leaf_density)
	"seed_reach": 5.0,        # offspring land up to this / their size (sqrt of mass) beyond the parent's crown (from its centre: random 0 .. crown radius + that): heavy seeds fall close
	"growth_upkeep": 0.3,     # a plant's growth capacity costs this x its growth gene per m² of leaf per second, always, x its best light (fast growth: costly in shade)
	"max_age": 2000.0,        # the lifespan (s) at aging speed 0.1 (gene age_speed; 0: immortal) ...
	"min_age": 200.0,         # ... and at aging speed 1 (between: a straight line)
	"aging_max_saving": 0.5,  # a plant's upkeep x (1 - this x its aging speed): 0 pays 100 %, 1 pays 1 - this (0.5: half)
	"germ_window": 1.5,       # a plant sprouts (born, or out of a seed) only where the light is between its best light (light_opt) / this and x this, at specialisation 0.5 (EvoLight.germ_factor: specialists closer, generalists further)
	"mutation_scale": 1.0,    # x every agent's mutation gene (0 = no mutation)
	"linked_mutation": 0.5,   # chance that a gene that mutates changes alike in every life stage; else in one stage only (EvoGenome.mutate)
	"stage_mutation": 0.02,   # chance per child (x mutation_scale) that its genome gains a life stage (a copy of one) or loses one (EvoGenome.mutate)
}

var deaths := {}             # cause -> count (since the start)
var births := 0

## Performance, measured inside step() (on the world's own thread): smoothed milliseconds
## per part of a step (spatial grid, scent, each system, stats) and for the whole step.
const PERF_SMOOTH := 0.05
var perf_names := PackedStringArray()
var perf_ms := PackedFloat64Array()
var step_ms := 0.0
var frame_steps := 0                          # steps done in the last frame (EvoRunner budget)
var steps_shown := 0.0                         # ...smoothed over the last frames
## The GPU engine (EvoGpu), or null: the GDScript systems. While it runs, `pop`, the soil
## and the scent here are stale: read them through it (pull_agent, pull_grids...).
var engine: EvoGpu = null


func _init(seed_value := 1, world_size := Vector2(256, 256)) -> void:
	world_seed = seed_value
	size = world_size
	rng.seed = world_seed
	pop = EvoPopulation.new()
	soil.setup(size)
	grid_movers.setup(size, 8.0)
	grid_still.setup(size, 4.0)                   # dense: smaller cells
	scent.setup(size, 10.0)
	light.setup(size, 1.0)                        # 1 m tiles: a crown shades the ground under it
	_body_rules()
	systems = [BrainSys.new(), ActSys.new(), MetabolismSys.new(), LifecycleSys.new(),
			ReproductionSys.new(), DecaySys.new()]
	# New systems: add them here (order = the order they run in)
	perf_names = PackedStringArray(["grids + scent + light", "scent spread"])
	for sy in systems:
		perf_names.append(sy.name)
	perf_names.append("births + stats")
	perf_ms.resize(perf_names.size())


## Switches engine: true = the GPU (EvoGpu), false = the GDScript systems. The whole state
## moves over, the run goes on. Call from the main thread, worlds not stepping
## (EvoRunner.sync()). Returns "" or why the GPU can't be used.
func use_gpu(on: bool) -> String:
	if on == (engine != null):
		return ""
	if on:
		_sync_layers()
		var g := EvoGpu.new()
		if not g.start(self):
			return g.error
		engine = g
		_cpu_perf_names = perf_names
		perf_names = PackedStringArray(["GPU step (every pass)", "GPU stats sample"])
	else:
		engine.pull_all(self)
		for i in pop.count:
			if pop.state[i] != EvoPopulation.FREE:
				pop.find_mix(i)
		engine.stop()
		engine = null
		light.restart()                           # (its canopy: built whole at the next step)
		perf_names = _cpu_perf_names
	perf_ms.resize(perf_names.size())
	perf_ms.fill(0.0)
	step_ms = 0.0
	return ""

var _cpu_perf_names := PackedStringArray()


## Calls f once its planet is made and it knows where the water is: at once, if it is.
func when_ready(f: Callable) -> void:
	if land == null or (link != null and link.known(self)):
		f.call()
	else:
		waiting.append(f)


## Of the shown kind: a planet made like that of l, for this world alone.
func new_planet(l: RefCounted) -> void:
	kept = {}
	if l == null:
		land = null
		return
	var n: RefCounted = l.get_script().new(l.N)
	n.planet = l.planet.duplicate(true)
	n.name = l.name
	n.size = l.size
	put_on(n)


## On the ground l from now on. A planet with another number of blocks: the world gets its size, 1 m per block.
## Returns how many agents were cut off.
func put_on(l: RefCounted) -> int:
	var cut := 0
	if l.N / 4 != soil.W:
		cut = reshape(Vector2(l.N, l.N), scent.cell, grid_movers.cell, grid_still.cell, -1.0, l.N / 4)
	for a in [soil.amount, soil.litter, soil.made, soil.moved, soil.deep, soil.mist]:      # (what lay ready was the other planet's)
		a.fill(0.0)
	soil.under.fill(0)
	if engine != null:
		engine.push_soil(self)
	land = l
	return cut


## Changes rules then rebuilds the soil (before any agent is placed).
## Per lineage of the living: [count, biomass, then the sum of each trait in `genes`
## (trait_index), in the life stage analysed (ana_stage)]
## (PackedFloat64Array). Reads the GPU when on it (not the whole state).
func lineage_summary(genes: PackedInt32Array) -> Dictionary:
	if engine != null:
		return engine.lineage_summary(genes)
	var out := {}
	var p := pop
	var ng := genes.size()
	for i in p.count:
		if p.state[i] != EvoPopulation.ALIVE:
			continue
		var ln := p.lineage[i]
		var r: PackedFloat64Array = out.get(ln, PackedFloat64Array())
		if r.is_empty():
			r.resize(2 + ng)
		r[0] += 1.0
		r[1] += p.biomass[i]
		for k in ng:
			r[2 + k] += trait_of(i, genes[k], ana_stage)
		out[ln] = r
	return out


## The life stage whose genes the analysis reads (the Analyser and Strategies panel's Stage
## menu, every world): 0 the first..., -1 the last (adult). The same for every plant, whatever
## its age: what differs is then genetic. One with fewer stages: its last. Only for show:
## nothing that lives reads it.
static var ana_stage := -1


static func ana_name() -> String:
	return "adult" if ana_stage < 0 else "stage %d" % (ana_stage + 1)


## Index of an EvoStrategies.TRAITS id: its gene's, or gene_count() for the number of stages.
static func trait_index(id: String) -> int:
	return EvoRegistry.gene_count() if id == "stages" else EvoRegistry.index_of(id)


## Trait gi (trait_index) of a whole genome, in the life stage analysed.
static func trait_in(g: PackedFloat32Array, gi: int, s := ana_stage) -> float:
	var n := EvoGenome.stage_count(g)
	var G := EvoRegistry.gene_count()
	return float(n) if gi >= G else g[(n - 1 if s < 0 else mini(s, n - 1)) * G + gi]


## The same of agent i (as the GPU's trait).
func trait_of(i: int, gi: int, s: int) -> float:
	var n := maxi(pop.nstages[i], 1)
	var G := pop.genes
	if gi >= G:
		return float(n)
	return pop.life[(i * EvoRegistry.MAX_STAGES + (n - 1 if s < 0 else mini(s, n - 1))) * G + gi]


static func _dlog_genes() -> PackedInt32Array:
	var out := PackedInt32Array()
	for r in EvoStrategies.TRAITS:
		out.append(trait_index(r[0]))
	assert(out.size() <= DLOG_NG, "more traits than DLOG_NG")
	out.resize(DLOG_NG)                         # (spare slots: gene 0, never read as a gene)
	return out


func _log_death(i: int) -> void:
	if death_log.is_empty():
		death_log.resize(DLOG_MAX * DLS)
	var b := (death_n % DLOG_MAX) * DLS
	death_n += 1
	for g in EvoStrategies.TRAITS.size():
		death_log[b + g] = trait_of(i, DLOG_GENES[g], -1)
	b += DLOG_NG
	death_log[b] = pop.lineage[i]
	death_log[b + 1] = pop.kids[i]
	death_log[b + 2] = pop.age[i]
	death_log[b + 3] = pop.biomass[i]
	death_log[b + 4] = pop.size[i]
	death_log[b + 5] = time
	death_log[b + 6] = body_of(i).w
	death_log[b + 7] = 0.0


## The plants that died (the last DLOG_MAX at most), oldest first: DLS floats each.
func deaths_logged() -> PackedFloat32Array:
	var log_ := engine.dlog_read(self) if engine != null else death_log
	var n_ := engine.dlog_count() if engine != null else death_n
	if n_ <= 0 or log_.is_empty():
		return PackedFloat32Array()
	if n_ <= DLOG_MAX:
		return log_.slice(0, n_ * DLS)
	var k := (n_ % DLOG_MAX) * DLS                 # (the oldest: where the next one goes)
	return log_.slice(k) + log_.slice(0, k)


## A random sample of about n living plants: DLS floats each (DLOG_GENES, lineage,
## offspring, age, mass, size, light, height, crown). Doesn't touch the world's rng.
func sample_living(n: int) -> PackedFloat32Array:
	if engine != null:
		return engine.gather(self, n)
	var p := pop
	var plants := 0
	for i in p.count:
		if p.state[i] == EvoPopulation.ALIVE and p.tier[i] == 0:
			plants += 1
	var chance := float(n) / maxf(plants, 1.0)
	var r := RandomNumberGenerator.new()
	r.seed = tick * 7919 + 13
	var out := PackedFloat32Array()
	for i in p.count:
		if p.state[i] != EvoPopulation.ALIVE or p.tier[i] != 0 or r.randf() >= chance:
			continue
		var b := out.size()
		out.resize(b + DLS)
		for g in EvoStrategies.TRAITS.size():
			out[b + g] = trait_of(i, DLOG_GENES[g], ana_stage)
		var bd := body_of(i)
		b += DLOG_NG
		out[b] = p.lineage[i]
		out[b + 1] = p.kids[i]
		out[b + 2] = p.age[i]
		out[b + 3] = p.biomass[i]
		out[b + 4] = p.size[i]
		out[b + 5] = p.light[i]
		out[b + 6] = bd.w
		out[b + 7] = 2.0 * bd.z
	return out


## The whole genome (every life stage) of the plant that sample_living() recorded as `rec` (DLS
## floats) at time t: of the living with its lineage, its number of stages and its recorded genes,
## the one born closest to it. Empty: none is alive any more. (GPU: reads the world back.)
func genome_of_record(rec: PackedFloat32Array, t: float) -> PackedFloat32Array:
	if engine != null:
		engine.pull_all(self)
	var p := pop
	var born := t - rec[DLOG_NG + 2]
	var best := -1
	var best_d := INF
	for i in p.count:
		if p.state[i] != EvoPopulation.ALIVE or p.lineage[i] != int(rec[DLOG_NG]):
			continue
		var d := absf(time - p.age[i] - born)
		if d >= best_d:
			continue
		var same := true
		for g in EvoStrategies.TRAITS.size():
			if absf(trait_of(i, DLOG_GENES[g], ana_stage) - rec[g]) > 1e-5 * maxf(absf(rec[g]), 1.0):
				same = false
				break
		if same:
			best = i
			best_d = d
	if best < 0:
		return PackedFloat32Array()
	var o := best * p.genes * EvoRegistry.MAX_STAGES
	return p.life.slice(o, o + maxi(p.nstages[best], 1) * p.genes)


func _lin(line: int) -> Array:
	var r: Array = lin_stats.get(line, [])
	if r.is_empty():
		r = [0, 0, 0]
		lin_stats[line] = r
	return r


## A new sowing: its lineages start at base; their counts start at 0.
func reset_lineage_stats(base: int) -> void:
	lin_base = base
	sow_time = time
	lin_stats.clear()
	if engine != null:
		engine.reset_lin(self)


## Per strategy: [offspring established, deaths, offspring of the dead, light intercepted]
## (light: sum over its living plants of light x leaf area; GPU engine: at the last graph
## sample). Lifetime reproductive success = offspring of the dead / deaths.
func lineage_stats() -> Dictionary:
	if engine != null:
		return engine.lin_read(self)
	var out := {}
	for line in lin_stats:
		var r: Array = lin_stats[line]
		out[line] = PackedFloat64Array([r[0], r[1], r[2], 0.0])
	if lin_base < 0:
		return out
	var p := pop
	var G := p.genes
	for i in p.count:
		if p.state[i] != EvoPopulation.ALIVE or p.tier[i] != 0:
			continue
		var line := p.lineage[i]
		if line - lin_base < 0 or line - lin_base >= LIN_MAX:
			continue
		var leaf := EvoLight.leaf_areas(body_of(i), float(rules.get("side_light", 1.0))).y
		var o: PackedFloat64Array = out.get(line, PackedFloat64Array([0.0, 0.0, 0.0, 0.0]))
		o[3] += p.light[i] * p.share[i] * leaf
		out[line] = o
	return out


func set_locked(mask: PackedByteArray) -> void:
	locked = mask
	if engine != null:
		engine.set_locked(self)


func set_rules(overrides: Dictionary) -> void:
	for k in overrides:
		rules[k] = overrides[k]
	soil.setup(size)


## A new empty world set up like this one: size, grid cells, rules, timing, perturbations
## (a planet of its own, made alike, no agents, time 0). For replicate runs (EvoBatch).
func blank_copy(seed_value: int, world_name: String) -> EvoWorld:
	var w := EvoWorld.new(seed_value, size)
	w.name = world_name
	w.apply_config(get_config())
	w.new_planet(land)
	return w


## Everything that sets this world up (not what lives in it), as plain data (JSON-safe):
## size, grid cells, rules, timing, limits, perturbations. Presets and replicate runs keep it.
func get_config() -> Dictionary:
	var timing := {}
	for sy in systems:
		timing[sy.name] = sy.every
	var perts: Array = []
	for pt: Dictionary in perturbations:
		var c := pt.duplicate(true)
		c.erase("next")
		c.erase("events")
		c.erase("killed")
		perts.append(c)
	return {"size": [size.x, size.y], "cells": {"scent": scent.cell,
			"movers": grid_movers.cell, "still": grid_still.cell, "light": light.cell},
			"rules": rules.duplicate(true), "timing": timing, "plant_grid_every": plant_grid_every,
			"scent_every": scent.every, "light_every": light.every, "scent_fade": scent.fade,
			"scent_spread": scent.spread, "max_agents": max_agents, "perturbations": perts}


## Sets this world up from get_config() data (keys missing: left as they are). A new size
## or new cells reshape it (EvoWorld.reshape); the rest applies at once. Call with the
## world not stepping (EvoRunner.sync()).
func apply_config(c: Dictionary) -> void:
	if c.has("rules"):
		for k in c.rules:
			if rules.has(k):
				rules[k] = c.rules[k]
	if c.has("timing"):
		for sy in systems:
			if c.timing.has(sy.name):
				sy.every = maxi(int(c.timing[sy.name]), 1)
	plant_grid_every = int(c.get("plant_grid_every", plant_grid_every))
	scent.every = int(c.get("scent_every", scent.every))
	light.every = int(c.get("light_every", light.every))
	scent.fade = float(c.get("scent_fade", scent.fade))
	scent.spread = float(c.get("scent_spread", scent.spread))
	max_agents = int(c.get("max_agents", max_agents))
	if c.has("perturbations"):
		perturbations.clear()
		for pt in c.perturbations:
			var p := new_perturbation()
			for k in pt:
				p[k] = pt[k]
			p["target"] = int(p["target"])
			p["who"] = int(p["who"])
			perturbations.append(p)
	if c.has("cells"):                            # (its size is its planet's: a preset doesn't change it)
		var ce: Dictionary = c.get("cells", {})
		var cs := [float(ce.get("scent", scent.cell)),
				float(ce.get("movers", grid_movers.cell)), float(ce.get("still", grid_still.cell)),
				float(ce.get("light", light.cell))]
		if cs != [scent.cell, grid_movers.cell, grid_still.cell, light.cell]:
			reshape(size, cs[0], cs[1], cs[2], cs[3])


## Starts again from nothing: no agents, a fresh planet, no scent, time 0, the same seed.
## Keeps the size, grids, rules and timing settings.
func reset() -> void:
	pop = EvoPopulation.new()
	clades_clear()
	soil.setup(size)
	if land != null:
		new_planet(land)
	scent.setup(size, scent.cell)
	light.setup(size, light.cell)
	grid_movers.setup(size, grid_movers.cell)
	grid_still.setup(size, grid_still.cell)
	var every := stats.every
	stats = EvoStats.new()
	stats.every = every
	_births.clear()
	tick = 0
	time = 0.0
	deaths = {}
	births = 0
	rng.seed = world_seed
	if engine != null:
		engine.push_all(self)


## Time back to 0, with what is counted over time (deaths, births, the graph): the agents
## and the soil stay as they are (sowing on a cleared world).
## After the agents were replaced (a world loaded: EvoWorldSave): the grids, the canopy
## and the plants' bodies rebuilt from them.
func rebuild_caches() -> void:
	adult_outer = -1.0
	_born.clear()
	_births.clear()
	grid_movers.build_movers(pop)                 # (the grids first: the canopy reads them)
	grid_still.build_still(pop)
	light.bodies = PackedVector4Array()
	_light_update()


func restart_clock() -> void:
	if engine != null:
		engine.pull_all(self)
	clades_compact()
	var every := stats.every
	stats = EvoStats.new()
	stats.every = every
	_births.clear()
	tick = 0
	time = 0.0
	deaths = {}
	births = 0
	if engine != null:
		engine.push_all(self)


## New size and grid cells, while it runs. Its planet is stretched over the new size. patches: of the soil, per side. Agents beyond it are gone (counted as "cut off"). The scent starts
## again. Returns how many agents were cut off.
func reshape(new_size: Vector2, scent_cell: float, movers_cell: float,
		still_cell: float, light_cell := -1.0, patches := 0) -> int:
	new_size = new_size.max(Vector2(10, 10))
	if engine != null:
		engine.pull_all(self)                     # done here in GDScript, then back to the GPU
	# Agents on ground cut off: gone (their matter too)
	var cut := 0
	var N := EvoRegistry.ELEMENTS
	for i in pop.count:
		if pop.state[i] == EvoPopulation.FREE:
			continue
		var q := pop.pos[i]
		if q.x < new_size.x and q.z < new_size.y:
			continue
		kill(i, "cut off")
		for e in N:
			pop.elem[i * N + e] = 0.0
		pop.biomass[i] = 0.0
		pop.free_slot(i)
		cut += 1
	if patches > 0 and patches != soil.W:         # (another planet: its patches start empty)
		soil.W = patches
		soil.H = patches
		soil.setup(new_size)
	soil.size = new_size
	soil.cell = maxf(new_size.x, new_size.y) / soil.W
	size = new_size
	scent.setup(size, maxf(scent_cell, 1.0))
	grid_movers.setup(size, maxf(movers_cell, 1.0))
	grid_still.setup(size, maxf(still_cell, 1.0))
	light.setup(size, light.cell if light_cell <= 0.0 else maxf(light_cell, 0.5))
	_light_update()
	grid_movers.build_movers(pop)
	grid_still.build_still(pop)
	_born.clear()
	if engine != null:
		engine.push_all(self)
	return cut


## A new perturbation with its defaults (see `perturbations`).
static func new_perturbation() -> Dictionary:
	return {"on": true, "every": 30.0, "random": true, "radius": 20.0, "strength": 0.9,
			"who": 1, "target": -1, "lo": 0.0, "hi": 1.0, "log": false, "high": true,
			"sharp": 2.0, "remove": true, "gradient": 0.0, "next": -1.0, "events": 0, "killed": 0}


## Chance that agent i dies in perturbation `pt` (its strength, aimed or not).
func perturb_chance(pt: Dictionary, i: int) -> float:
	var t: int = pt.target
	if t == -1:
		return pt.strength
	var v: float
	if t == -2:                                   # its height now
		v = body_of(i).w
	else:
		v = pop.genome[i * pop.genes + t]
	var lo: float = pt.lo
	var hi: float = pt.hi
	v = clampf(v, lo, hi)
	var f := (log(v) - log(lo)) / maxf(log(hi) - log(lo), 1e-6) if pt.log 			else (v - lo) / maxf(hi - lo, 1e-6)
	if not pt.high:
		f = 1.0 - f
	return pt.strength * pow(f, pt.sharp)


## Perturbation `pt` happens now, around `at` (random if INF). Returns how many died.
func perturb(pt: Dictionary, at := Vector3.INF) -> int:
	if at == Vector3.INF:
		at = Vector3(_perturb_x(float(pt.get("gradient", 0.0))), 0.0, rng.randf() * size.y)
	var radius: float = pt.radius
	var n := 0
	if engine != null:
		n = engine.perturb(self, pt, at)
	else:
		var r2 := radius * radius
		var who: int = pt.who
		for i in pop.count:
			if pop.state[i] != EvoPopulation.ALIVE:
				continue
			if (who == 1 and pop.tier[i] != 0) or (who == 2 and pop.tier[i] != 1):
				continue
			if radius > 0.0:
				var d := delta(at, pop.pos[i])
				if d.x * d.x + d.z * d.z > r2:
					continue
			if rng.randf() >= perturb_chance(pt, i):
				continue
			if pt.remove:
				remove(i, PERTURBED)
			else:
				kill(i, PERTURBED)
			n += 1
	pt.events = int(pt.events) + 1
	pt.killed = int(pt.killed) + n
	event_log.append([at, radius, time])
	if event_log.size() > 16:
		event_log.pop_front()
	return n


## Where along x a perturbation lands. gradient 0: anywhere alike. Above 0: more often near
## x = 0 (the world wraps: also near its far edge) and less in the middle (x = half the
## width), as 1 + gradient x cos(2 pi x / width): 1, the middle is never hit and the band at
## x = 0 twice as often as without. Same number of events: only where they land changes.
func _perturb_x(gradient: float) -> float:
	var g := clampf(gradient, 0.0, 1.0)
	for k in 1000:
		var x := rng.randf() * size.x
		if rng.randf() * (1.0 + g) <= 1.0 + g * cos(TAU * x / size.x):
			return x
	return 0.0


## The perturbations due by now happen (each at most once per step).
func _perturbations_due() -> void:
	for pt: Dictionary in perturbations:
		if not pt.on:
			continue
		var every := maxf(float(pt.every), 0.1)
		if pt.next < 0.0:                         # (new: its first one)
			pt.next = time + (-log(maxf(rng.randf(), 1e-6)) * every if pt.random else every)
		if time >= pt.next:
			perturb(pt)
			pt.next = time + (-log(maxf(rng.randf(), 1e-6)) * every if pt.random else every)


## One step of dt seconds.
func step(dt: float) -> void:
	tick += 1
	time += dt
	if link != null:
		link.behind += dt * float(rules.planet_rate)
	if not perturbations.is_empty():
		_perturbations_due()
	var day: float = rules.day_length
	if day > 0.0:                                 # day / night: noon at a quarter day
		soil.light = lerpf(rules.night_light, rules.light, 0.5 + 0.5 * sin(TAU * time / day))
	else:
		soil.light = rules.light
	_body_rules()
	_sync_layers()
	var t0 := Time.get_ticks_usec()
	if engine != null:
		if engine.lost:
			return                                # (GPU lost: nothing runs; see engine.error)
		engine.step(self, dt)
		var t1 := _lap(0, t0)
		if tick % stats.every == 0:
			engine.sample_stats(self)
			if tick % (stats.every * EvoStats.GENO_EVERY) == 0:
				stats.record_genotypes(self)
		t1 = _lap(1, t1)
		step_ms = lerpf(step_ms, (t1 - t0) / 1000.0, PERF_SMOOTH)
		return
	grid_movers.build_movers(pop)                 # who is where (senses)
	if (tick - 1) % maxi(plant_grid_every, 1) == 0:
		grid_still.build_still(pop)               # plants don't move: rebuilt now and then
		_born.clear()
	if light.part(pop, rules.crown_darkness, tick) and _excl:
		_crowd_shares()                           # canopy: who shades whom (built over light.every steps)
	scent.deposit_part(pop, tick)
	var t := _lap(0, t0)
	if tick % scent.every == 0:
		scent.update(pop)
	t = _lap(1, t)
	for k in systems.size():
		systems[k].tick(self, dt)
		t = _lap(2 + k, t)
	_flush_births()
	stats.maybe_sample(self)
	if tick % (stats.every * EvoStats.GENO_EVERY) == 0:
		stats.record_genotypes(self)
	t = _lap(perf_ms.size() - 1, t)
	step_ms = lerpf(step_ms, (t - t0) / 1000.0, PERF_SMOOTH)


## Performance: the time since `since` goes to part k (smoothed). Returns now.
func _lap(k: int, since: int) -> int:
	var now := Time.get_ticks_usec()
	perf_ms[k] = lerpf(perf_ms[k], (now - since) / 1000.0, PERF_SMOOTH)
	return now


func step_many(n: int, dt: float) -> void:
	for k in n:
		step(dt)


## A child to be born at the end of this step. Systems queue births instead of spawning:
## spawn() writes the population's packed arrays (genome...), and a system still holding
## them in its variables would make every birth copy those arrays whole (copy-on-write).
var _births: Array = []

func queue_birth(g: PackedFloat32Array, at: Vector3, body: PackedFloat32Array, e: float,
		line: int, from: int) -> void:
	_births.append([g, at, body, e, line, from])


func _flush_births() -> void:
	for b in _births:
		var why := _sprouts(b[0], b[1], b[2], b[5])
		if why != "":
			deaths[why] = deaths.get(why, 0) + 1
			var c0 := soil.cell_at(b[1])
			var body0: PackedFloat32Array = b[2]
			for k in EvoRegistry.ELEMENTS:
				soil.give(c0, k, body0[k])
			continue
		if spawn(b[0], b[1], b[2], b[3], b[4], b[5]) < 0:
			# World full: the child's matter goes to the soil (nothing lost)
			var body: PackedFloat32Array = b[2]
			var c := soil.cell_at(b[1])
			for k in EvoRegistry.ELEMENTS:
				soil.give(c, k, body[k])
	_births.clear()


## A new agent (from a parent, or placed). Returns its slot or -1 (world full).
const SEED_FAIL := "seed: light off its best"
const SEED_DUD := "seed: didn't germinate"     # a seed (dormant stage) with no room or light off its best when its time was over
const SEED_SPACE := "seed: no room"
const SEED_WET := "seed: in water"
const SEED_HEAVY := "seed: too heavy for its mother"   # more than her stores can ever pay (sys_reproduction)
const SHADED_OUT := "shaded out"

## Does this child sprout? "" = yes, else why not (a death cause). No dice: where it lands.
## - A seed (its first stage dormant) lands anywhere: it waits there (sys_lifecycle).
## - Anything else born that lives on light (photo > 0.05) needs light near its best where
##   it's born (light_ok: its best light, rule germ_window, its specialisation). Placed agents (from < 0)
##   don't.
## - A plant (doesn't move nor fly) doesn't sprout inside another plant's solid parts, nor
##   where its adult body wouldn't fit among its neighbours' (rule adult_room).
## One that sprouts puts its leaves in the canopy at once.
func _sprouts(g: PackedFloat32Array, at: Vector3, body: PackedFloat32Array, from: int) -> String:
	if g[_gi_dorm] > 0.5:
		return ""                                 # a seed: waits where it lands
	var plant := g[_gi_mob] <= 0.05 and g[_gi_fly] <= 0.05
	if plant and soil.under_water(at):
		return SEED_WET
	var sunny := g[_gi_photo] > 0.05
	if not plant and not sunny:
		return ""
	var m := 0.0
	for v in body:
		m += v
	var s := EvoPopulation.size_of(m)
	var bd := EvoLight.body(g, 0, s, light.lme)
	if from >= 0 and sunny and not light_ok(light.sprout_light(at, bd.w), g[_gi_lo], g[_gi_spec]):
		return SEED_FAIL
	if plant and solid and not (fits(-1, at, bd) and room_to_grow(-1, at, adult_body(g, 0, EvoGenome.stage_count(g)))):
		return SEED_SPACE                         # it would sprout inside another plant, or never have room to grow
	light.add_seedling(at, bd)
	return ""


## The whole light pass at once (EvoLight.update) with this world's rules.
func _light_update() -> void:
	_sync_layers()
	light.update(pop, rules.crown_darkness, tick)
	if _excl:
		_crowd_shares()


## Rule light_layer: the layers' thickness, and so how many (EvoLight.layers_for). A new
## count: new light grids (on the GPU: the world pulled back and sent again).
func _sync_layers() -> void:
	var th := float(rules.get("light_layer", 2.0))
	if th == light.lh:
		return
	if EvoLight.layers_for(th) == light.nb or engine == null:
		light.set_layers(th)
		return
	engine.pull_all(self)
	light.set_layers(th)
	engine.push_all(self)


## Exclusion: crowns may grow into each other, and the part of a crown inside another crown
## (their heights overlapping) gets no light, for the lower one: the taller crown (its top
## higher) keeps its light there; two as tall both lose it. Its share (what its leaves make, x this) is
## 1 - that part / its whole crown, as seen from above; it still pays for all its leaves.
func _crowd_shares() -> void:
	var sh := pop.share
	var bodies := light.bodies
	for i in pop.count:
		if pop.state[i] != EvoPopulation.ALIVE or pop.tier[i] != 0:
			continue
		var a := bodies[i]
		var area := PI * a.z * a.z
		if area <= 0.0:
			continue
		var lost := 0.0
		var at := pop.pos[i]
		var n := grid_still.cells_around(at, a.z + light.max_outer + 0.01)
		var cells := grid_still.around
		var starts := grid_still.cell_start
		var items := grid_still.items
		for c in n:
			var cl := cells[c]
			for t in range(starts[cl], starts[cl + 1]):
				var j := items[t]
				if j != i:
					lost += _crown_overlap(j, at, a)
		for j in _born:
			if j != i:
				lost += _crown_overlap(j, at, a)
		sh[i] = clampf(1.0 - lost / area, 0.0, 1.0)


## How much of crown a (at `at`) plant j's crown covers, seen from above (m²; 0 if their
## heights don't overlap, or if a's top is higher: it overtops j).
func _crown_overlap(j: int, at: Vector3, a: Vector4) -> float:
	if pop.state[j] != EvoPopulation.ALIVE or pop.tier[j] != 0:
		return 0.0
	var b := light.bodies[j]
	if not (a.y < b.w and b.y < a.w) or a.w > b.w:
		return 0.0
	var q := pop.pos[j]
	var dx := q.x - at.x
	var dz := q.z - at.z
	dx -= size.x * roundf(dx / size.x)
	dz -= size.y * roundf(dz / size.y)
	return EvoLight.disc_overlap(a.z, b.z, sqrt(dx * dx + dz * dz))



## The rules of bodies (leaf mass, light layers, exclusion), read each step.
var _excl := false
var solid := false                             # plants take room: exclusion, or a core or a top (fits)
var _cs := 0.0
var _cm := 0.0
var _tt := 0.0
var _aroom := false
func _body_rules() -> void:
	_aroom = float(rules.get("adult_room", 1.0)) > 0.5
	light.lme = float(rules.get("leaf_mass_exp", 0.5))     # (light_layer: _sync_layers)
	_excl = float(rules.get("exclusion", 0.0)) > 0.5
	light.excl = _excl
	_cs = float(rules.get("core_share", 0.2))
	_cm = float(rules.get("size_step", 0.25))
	_tt = float(rules.get("top_thickness", 0.5))
	solid = _excl or _cs > 0.0 or _tt > 0.0


## Agent i's body now (EvoLight.body): core width, core height, crown radius, top.
func body_of(i: int) -> Vector4:
	return EvoLight.body(pop.genome, i * pop.genes, pop.size[i], light.lme)


## Room (rules core_share, size_step, top_thickness, exclusion): would a plant with body bd
## (EvoLight.body) at `at` hit a solid part of another living plant (not moving)? Its core and
## its top are solid (EvoLight.solid_hit; exclusion 1: its whole crown). i: the plant itself
## (skipped; -1: a seed).
## Looks in grid_still (plants, rebuilt every few steps) and at the plants born since.
var _born := PackedInt32Array()                # plants born since grid_still was rebuilt
## crowns (exclusion 1 only): crown against crown counts (seeds); growing, crowns may overlap.
func fits(i: int, at: Vector3, bd: Vector4, crowns := true) -> bool:
	var reach := maxf(bd.x * 0.5, bd.z)
	var n := grid_still.cells_around(at, reach + light.max_outer + 0.01)
	var cells := grid_still.around
	var starts := grid_still.cell_start
	var items := grid_still.items
	for c in n:
		var cl := cells[c]
		for t in range(starts[cl], starts[cl + 1]):
			var j := items[t]
			if j != i and not _fits_with(j, at, bd, crowns):
				return false
	for j in _born:
		if j != i and not _fits_with(j, at, bd, crowns):
			return false
	return true


func _fits_with(j: int, at: Vector3, a: Vector4, crowns := true) -> bool:
	if pop.state[j] != EvoPopulation.ALIVE or pop.tier[j] != 0:
		return true
	var q := pop.pos[j]
	var dx := q.x - at.x
	var dz := q.z - at.z
	dx -= size.x * roundf(dx / size.x)
	dz -= size.y * roundf(dz / size.y)
	var d2 := dx * dx + dz * dz
	var b := light.bodies[j]                      # (its body: kept up to date, see body_moved)
	var far := maxf(a.x * 0.5, a.z) + maxf(b.x * 0.5, b.z)
	if d2 >= far * far:
		return true
	return not EvoLight.solid_hit(a, b, d2, _excl, crowns, _cs, _cm, _tt)


## Rule adult_room: the solid parts of the adult body `a` (adult_body) at `at` against those of
## its neighbours' adult bodies (whatever their life stage now): would it have room once all are
## grown? i: the plant itself (skipped; -1: a newborn). Adults of other heights still fit under
## or over each other (solid_hit). The same on the GPU (room_to_grow).
var adult_outer := -1.0                        # the widest adult's radius (-1: to be found again)
func room_to_grow(i: int, at: Vector3, a: Vector4) -> bool:
	if not _aroom or a.w <= 0.0:
		return true
	if adult_outer < 0.0:
		adult_outer = 0.0
		for j in pop.count:
			if pop.state[j] == EvoPopulation.ALIVE:
				adult_outer = maxf(adult_outer, adult_of(j).z)
	var n := grid_still.cells_around(at, a.z + adult_outer + 0.01)
	var cells := grid_still.around
	var starts := grid_still.cell_start
	var items := grid_still.items
	for c in n:
		var cl := cells[c]
		for t in range(starts[cl], starts[cl + 1]):
			var j := items[t]
			if j != i and not _grows_with(j, at, a):
				return false
	for j in _born:
		if j != i and not _grows_with(j, at, a):
			return false
	return true


func _grows_with(j: int, at: Vector3, a: Vector4) -> bool:
	if pop.state[j] != EvoPopulation.ALIVE or pop.tier[j] != 0:
		return true
	var q := pop.pos[j]
	var dx := q.x - at.x
	var dz := q.z - at.z
	dx -= size.x * roundf(dx / size.x)
	dz -= size.y * roundf(dz / size.y)
	var d2 := dx * dx + dz * dz
	var far := a.z + adult_outer
	if d2 >= far * far:
		return true
	var b := adult_of(j)
	return b.w <= 0.0 or not EvoLight.solid_hit(a, b, d2, _excl, true, _cs, _cm, _tt)


## The adult body of a genome (at offset o, n life stages): its last stage's, full size (0:
## that stage isn't a plant in place: it moves, flies or is dormant).
func adult_body(g: PackedFloat32Array, o: int, n: int) -> Vector4:
	var b := o + (n - 1) * pop.genes
	if g[b + _gi_mob] > 0.05 or g[b + _gi_fly] > 0.05 or g[b + _gi_dorm] > 0.5:
		return Vector4.ZERO
	return Vector4(0.0, 0.0, 0.5 * g[b + _gi_w], g[b + _gi_h])


func adult_of(i: int) -> Vector4:
	return adult_body(pop.life, i * pop.genes * EvoRegistry.MAX_STAGES, pop.nstages[i])


## Plant i's body changed (it grew, or was born): its cached body (light.bodies).
func body_moved(i: int, bd: Vector4) -> void:
	if light.bodies.size() < pop.capacity:
		light.bodies.resize(pop.capacity)
	light.bodies[i] = bd

## Agent i jumps to life stage s (sys_lifecycle decides when): its body becomes that
## stage's (its genes too). Bigger: the extra matter comes from its element stock and costs
## grow_cost per unit; smaller: what it loses drops to the soil under it (litter, no energy
## back), and what its stock can no longer hold (element_cap x its mass). Its tier (moves or not) follows its new genes. Out of a seed (dormant): what its
## new store (energy_cap x its mass) can't hold of its energy goes to its reserve (kept).
func change_stage(i: int, s: int) -> void:
	var was_seed := pop.tier[i] == 2
	var m := pop.biomass[i]
	var m2 := pop.stage_mass(i, s, light.lme)
	var N := EvoRegistry.ELEMENTS
	if m2 > m:
		var take := minf(m2 - m, pop.stock[i])
		pop.stock[i] -= take
		pop.biomass[i] = m + take
		pop.energy[i] = maxf(pop.energy[i] - take * float(rules.grow_cost), 0.0)
	elif m2 < m:
		# (its body and its stock: the same proportions)
		var over := maxf(pop.stock[i] - EvoCosts.holds(m2, rules).x, 0.0)
		var tot := 0.0
		for k in N:
			tot += pop.elem[i * N + k]
		var f := (m - m2 + over) / maxf(tot, 1e-6)
		var c := soil.cell_at(pop.pos[i])
		for k in N:
			var v := pop.elem[i * N + k] * f
			pop.elem[i * N + k] -= v
			soil.give(c, k, v)
		pop.biomass[i] = m2
		pop.stock[i] -= over
	pop.set_stage(i, s)
	pop.stage_t[i] = 0.0
	pop.size[i] = EvoPopulation.size_of(pop.biomass[i])
	var cap := float(rules.energy_cap) * pop.biomass[i]
	if pop.energy[i] > cap:
		if was_seed:
			pop.reserve[i] += pop.energy[i] - cap
		pop.energy[i] = cap
	if pop.update_tier(i) and pop.tier[i] == 0:
		_born.append(i)                           # (a new plant: not in grid_still yet)
	if pop.tier[i] == 0:
		body_moved(i, body_of(i))


var _gi_photo := EvoRegistry.index_of("photo")
var _gi_dorm := EvoRegistry.index_of("dormant")


## Germination (rule germ_window): light L (0..1, EvoLight.sprout_light) near best light lo:
## lo / w <= L <= lo x w, w from its specialisation s (EvoLight.germ_factor; as the GPU's light_ok, EvoCosts).
func light_ok(l: float, lo: float, s: float) -> bool:
	var wdw := EvoLight.germ_factor(s, float(rules.get("germ_window", 1.5)))
	return l >= lo / wdw - 1e-6 and l <= lo * wdw + 1e-6
var _gi_lo := EvoRegistry.index_of("light_opt")
var _gi_spec := EvoRegistry.index_of("specialisation")
var _gi_h := EvoRegistry.index_of("max_size")
var _gi_w := EvoRegistry.index_of("width")
var _gi_mob := EvoRegistry.index_of("mobility")
var _gi_fly := EvoRegistry.index_of("flight")


func spawn(g: PackedFloat32Array, at: Vector3, body: PackedFloat32Array, e: float,
		line := 0, from := -1) -> int:
	g = EvoGenome.snap_size(g, float(rules.get("size_step", 0.25)), rng if from >= 0 else null)
	var i := pop.spawn(g, at, body, e, line, from, tick, max_agents)
	if i >= 0:
		births += 1
		if adult_outer >= 0.0:
			adult_outer = maxf(adult_outer, adult_of(i).z)
		if from >= 0:                             # (placed: place() sets it)
			pop.clade[i] = clade_for_birth(pop.life, i * pop.genes * EvoRegistry.MAX_STAGES, pop.nstages[i],
					pop.clade[from], line)
		var cap := float(rules.energy_cap) * pop.biomass[i]   # what it can't hold: its reserve
		if e > cap:
			pop.energy[i] = cap
			pop.reserve[i] = e - cap
		if pop.tier[i] == 0:
			_born.append(i)                       # (exclusion: not in grid_still yet)
			body_moved(i, body_of(i))
		if from >= 0 and lin_base >= 0 and line - lin_base >= 0 and line - lin_base < LIN_MAX:
			if pop.lineage[from] == line:
				pop.kids[from] += 1
			_lin(line)[0] += 1
		for s in systems:
			s.on_birth(self, i)
	return i


## Places a design: `count` agents scattered around `at` (radius), each a newborn of the
## design (its offspring mass, made of its composition). New matter: a placement.
## replace: the plants rooted in the light tiles the new ones land in are removed first
## (bodies back to the soil), so they can be put anywhere, under a canopy too (else a
## plant only takes a tile where it gets more light than the one rooted in it).
func place(design: PackedFloat32Array, at: Vector3, count := 1, radius := 0.0, line := 0,
		replace := false) -> int:
	_body_rules()                                 # (the rules as they are now: changed since the last step?)
	var pts := PackedVector3Array()
	for k in count:
		var a := rng.randf() * TAU
		var d := sqrt(rng.randf()) * radius
		var q := wrap_pos(at + Vector3(cos(a) * d, 0.0, sin(a) * d))
		q.y = 0.0
		pts.append(q)
	if replace:
		_clear_tiles(pts)
	design = EvoGenome.snap_size(design, float(rules.get("size_step", 0.25)))
	var cl := clade_for_place(design, line)
	if engine != null:
		return engine.place(self, design, pts, line, cl)
	var made := 0
	var comp := EvoGenome.composition(design)
	var m := EvoLight.adult_mass(design, 0, light.lme)   # (born with its first life stage's body)
	for p in pts:
		var body := PackedFloat32Array()
		body.resize(EvoRegistry.ELEMENTS)
		for e in EvoRegistry.ELEMENTS:
			body[e] = comp[e] * m
		if _sprouts(design, p, body, -1) != "":
			continue                              # (a plant, its light tile full: not made)
		var j := spawn(design, p, body, m * rules.child_energy, line)
		if j >= 0:
			pop.clade[j] = cl
			made += 1
	return made


## Removes the living plants rooted in the light tiles of these points (bodies back to the
## soil); the canopy is rebuilt without them.
func _clear_tiles(pts: PackedVector3Array) -> int:
	if engine != null:
		return engine.clear_tiles(self, pts)
	var tiles := {}
	for q in pts:
		tiles[light.cell_of(q)] = true
	var n := 0
	for i in pop.count:
		if pop.state[i] == EvoPopulation.ALIVE and pop.tier[i] == 0 and tiles.has(light.cell_of(pop.pos[i])):
			remove(i)
			n += 1
	if n > 0:
		_light_update()
	return n


## Agent i dies: it becomes a corpse (decays back into the soil).
func kill(i: int, cause := "") -> void:
	if pop.state[i] != EvoPopulation.ALIVE:
		return
	var line := pop.lineage[i]
	if lin_base >= 0 and line - lin_base >= 0 and line - lin_base < LIN_MAX:
		var r := _lin(line)
		r[1] += 1
		r[2] += pop.kids[i]
	if pop.tier[i] == 0:
		_log_death(i)
	pop.die(i)                                    # a corpse, on the ground
	deaths[cause] = deaths.get(cause, 0) + 1
	for s in systems:
		s.on_death(self, i)


## Agent i is gone at once (alive or corpse): its whole body goes back to the soil under it
## (nothing lost), its slot is free. An alive one counts as a death (`cause`).
func remove(i: int, cause := "erased") -> void:
	if pop.state[i] == EvoPopulation.FREE:
		return
	kill(i, cause)                                # (alive: out of the movers list, systems told)
	var N := EvoRegistry.ELEMENTS
	var c := soil.cell_at(pop.pos[i])
	for e in N:
		soil.give(c, e, pop.elem[i * N + e])
		pop.elem[i * N + e] = 0.0
	pop.biomass[i] = 0.0
	pop.size[i] = 0.0
	pop.free_slot(i)


## What erase() and erase_all() take: everything, or only one kind.
enum Pick { ALL, PLANTS, MOVERS, CORPSES }


## Does agent i match `pick`? (FREE slots never do.)
func picked(i: int, pick: int) -> bool:
	var st := pop.state[i]
	match pick:
		Pick.ALL: return st != EvoPopulation.FREE
		Pick.PLANTS: return st == EvoPopulation.ALIVE and pop.tier[i] == 0
		Pick.MOVERS: return st == EvoPopulation.ALIVE and pop.tier[i] == 1
		Pick.CORPSES: return st == EvoPopulation.CORPSE
	return false


## Erases the agents within `radius` of `at` (through the wrapping edges) that match `pick`.
## remove_body: true = gone, body back to the soil (remove()); false = they die and leave
## corpses (kill()). Returns how many.
func erase(at: Vector3, radius: float, pick: int = Pick.ALL, remove_body := true) -> int:
	if engine != null:
		return engine.erase(self, at, radius, pick, remove_body)
	var n := 0
	var r2 := radius * radius
	for i in pop.count:
		if not picked(i, pick):
			continue
		var d := delta(at, pop.pos[i])
		if d.x * d.x + d.z * d.z > r2:
			continue
		if remove_body:
			remove(i)
		elif pop.state[i] == EvoPopulation.ALIVE:
			kill(i, "erased")
		else:
			continue                              # (a corpse can't die again)
		n += 1
	return n


## Erases every agent of the world that matches `pick` (see erase()). Returns how many.
func erase_all(pick: int = Pick.ALL, remove_body := true) -> int:
	if engine != null:
		return engine.erase(self, Vector3.ZERO, -1.0, pick, remove_body)
	var n := 0
	for i in pop.count:
		if not picked(i, pick):
			continue
		if remove_body:
			remove(i)
		elif pop.state[i] == EvoPopulation.ALIVE:
			kill(i, "erased")
		else:
			continue
		n += 1
	return n


## Shortest way from a to b, through the wrapping edges (x, z).
func delta(a: Vector3, b: Vector3) -> Vector3:
	var d := b - a
	d.x -= size.x * roundf(d.x / size.x)
	d.z -= size.y * roundf(d.z / size.y)
	return d


## The world wraps on x and z.
func wrap_pos(p: Vector3) -> Vector3:
	return Vector3(fposmod(p.x, size.x), p.y, fposmod(p.z, size.y))


## matter_totals, apart: [what roots have ready (it is the ground's), what died and isn't on the planet yet, the living,
## sugar burnt that isn't in the air yet (< 0: made, and not taken from it yet)].
func matter_parts() -> Array:
	var out: Array
	var N := EvoRegistry.ELEMENTS
	if engine != null:
		out = engine.matter_parts(self)
	else:
		out = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
		for a in out:
			a.resize(N)
		for i in pop.count:
			if pop.state[i] != EvoPopulation.FREE:
				var to: PackedFloat32Array = out[1 if pop.state[i] == EvoPopulation.CORPSE else 2]
				for e in N:
					to[e] += pop.elem[i * N + e]
	for c in soil.W * soil.H:
		for e in N:
			out[0][e] += soil.amount[c * N + e]
			out[1][e] += soil.litter[c * N + e]
		out[2][0] += soil.moved[c]
		out[1][1] += soil.mist[c]
	if soil.under.count(0) < soil.under.size():
		for v in soil.under:
			out[1][1] += v
	out.append(PackedFloat32Array([0.0, 0.0, 0.0, 0.0]))
	if link != null:
		for c in link.held.size():
			out[2][0] += link.held[c]             # (their energy)
			out[3][0] -= link.due[c]
	return out


## Elements in bodies and between them and the planet (EvoSoil).
func matter_totals() -> PackedFloat32Array:
	var t := engine.matter_totals() if engine != null else soil.totals()
	if link != null:
		t[0] += link.sugar_total()                # (and the sugar the living hold: it is their energy)
	if engine != null:
		return t
	var N := EvoRegistry.ELEMENTS
	var state := pop.state
	var elem := pop.elem
	for i in pop.count:
		if state[i] != EvoPopulation.FREE:
			for e in N:
				t[e] += elem[i * N + e]
	return t

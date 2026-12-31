class_name EvoPopulation
## Every agent of one world, stored as one array per value (fast loops, easy to move to
## native code later). Slot i is one agent; a dead and decayed agent's slot is reused.
##
## state: FREE (empty slot), ALIVE, CORPSE (dead, decaying: gives its elements back)
## tier:  0 = doesn't move nor think (plants: cheap, ticked every few steps), 1 = moves,
##        2 = dormant (a seed or an egg, gene dormant: no leaves, no room, no costs; it waits)
##
## TO ADD A PER-AGENT VALUE: declare the array below, add it to PER_AGENT (name, items per
## agent, value of a new agent: it's then grown with the others) and reset it in _reset().
##
## SPEED: values that systems WRITE are typed Arrays (Array[float]...), not Packed arrays.
## Writing `pop.energy[i] = x` from another script reads the array out of `pop`, changes it,
## and sets it back: a Packed array is copied whole on every such write (copy-on-write), an
## Array is shared, so the write costs nothing. Values only written in here (genome, tier,
## lineage...) stay Packed (4 bytes per float instead of a Variant).

enum { FREE, ALIVE, CORPSE }

const N := EvoRegistry.ELEMENTS
const Body := preload("res://evo/core/evo_body.gd")
const NI := 12                                 # >= EvoBrainDefs.INPUTS.size()

var capacity := 0
var count := 0                                 # slots in use (alive + corpses)
var genes := 0                                 # floats per genome

var state: Array[int] = []
var tier := PackedByteArray()
var pos: Array[Vector3] = []
var vel: Array[Vector3] = []
var energy: Array[float] = []
var elem: Array[float] = []               # N element masses per agent (its body)
var biomass: Array[float] = []            # sum of its elements (cached)
var size: Array[float] = []               # body size, from biomass
var stage: Array[int] = []
var age: Array[float] = []
var genome := PackedFloat32Array()             # genes floats per agent: its current life stage's genes (what the systems read)
var life := PackedFloat32Array()               # MAX_STAGES x genes floats per agent: every life stage's genes (EvoGenome), the unused ones 0
var nstages := PackedByteArray()               # how many life stages its genome has (1..MAX_STAGES)
var lineage := PackedInt32Array()              # id of the design it descends from
var parent := PackedInt32Array()               # slot of its parent at birth (-1 = placed)
var born := PackedInt32Array()                 # tick of birth
var clade := PackedInt32Array()                # its clade (EvoWorld: descent; inherited, a new one when it drifted far)
var kids: Array[int] = []                      # offspring it had that established (EvoWorld.spawn)
# Brain / actions
var mode: Array[int] = []                 # current action (EvoBrainDefs.ACTIONS index)
var food: Array[int] = []                 # slot of the food it goes for (-1 = none)
var threat: Array[int] = []               # slot of the closest danger (-1 = none)
var wander: Array[float] = []             # wandering direction (radians)
var kin_off: Array[Vector3] = []            # offset to its family's centre
var scent_dir: Array[Vector3] = []          # direction of the best food smell
var inputs: Array[float] = []             # NI brain inputs per agent (last think)
var light: Array[float] = []              # shade (0..1): light passing the leaves above it (EvoLight)
var reserve: Array[float] = []            # its seed reserve: energy it was born with above its cap, used when it runs short
var share: Array[float] = []              # its share of what its layer makes (1: alone; 1/n: n crowns as tall)
var stock: Array[float] = []              # its element stock: matter it holds beyond its body (at most rule element_cap x its mass), for its next life stage's body and its seeds (from the soil, from food); its elements are in elem
var stage_t: Array[float] = []            # time (s) in its current life stage
var mix: Array[float] = []                # N parts: what its body is made of (EvoGenome.composition), sum 1
var brood: Array[int] = []                # children made so far: picks its next child's mutations, the same until it can pay for it

## The alive movers' slots, as one list (systems for movers loop over it, not over every
## slot: with 100k plants, that's most of the saving). Kept up to date by spawn() and die().
## Looping over it while agents die: loop over a copy (`var list := pop.movers` is one).
var movers := PackedInt32Array()
var _mover_at := PackedInt32Array()            # per slot: its index in movers (-1 = none)

## name, items per agent, value of a new agent (see "TO ADD A PER-AGENT VALUE")
const PER_AGENT := [
	["kids", 1, 0], ["state", 1, FREE], ["tier", 1, 0], ["pos", 1, Vector3.ZERO], ["vel", 1, Vector3.ZERO],
	["energy", 1, 0.0], ["elem", N, 0.0], ["biomass", 1, 0.0], ["size", 1, 0.0],
	["stage", 1, 0], ["nstages", 1, 1], ["age", 1, 0.0], ["lineage", 1, 0], ["parent", 1, -1], ["born", 1, 0], ["clade", 1, -1],
	["mode", 1, 0], ["food", 1, -1], ["threat", 1, -1], ["wander", 1, 0.0],
	["kin_off", 1, Vector3.ZERO], ["scent_dir", 1, Vector3.ZERO], ["inputs", NI, 0.0],
	["light", 1, 1.0], ["share", 1, 1.0], ["reserve", 1, 0.0], ["_mover_at", 1, -1],
	["stock", 1, 0.0], ["stage_t", 1, 0.0], ["brood", 1, 0], ["mix", N, 0.0],
]

var _free := PackedInt32Array()                # reusable slots


func _init(start_capacity := 1024) -> void:
	genes = EvoRegistry.gene_count()
	_grow(start_capacity)


func _grow(n: int) -> void:
	var old := capacity
	capacity = n
	for d in PER_AGENT:
		var a = get(d[0])
		a.resize(n * d[1])
		for k in range(old * d[1], n * d[1]):
			a[k] = d[2]
		set(d[0], a)
	genome.resize(n * genes)
	life.resize(n * genes * EvoRegistry.MAX_STAGES)


## A new agent: its genome (every life stage: EvoGenome; it starts in the first), where,
## its starting body (elements) and energy.
## Returns its slot, or -1 if max_agents is reached (0 = no limit).
func spawn(g: PackedFloat32Array, p: Vector3, body: PackedFloat32Array, e: float,
		line: int, from: int, tick: int, max_agents: int) -> int:
	var i: int
	if _free.size() > 0:
		i = _free[_free.size() - 1]
		_free.resize(_free.size() - 1)
	else:
		if max_agents > 0 and count >= max_agents:
			return -1
		if count >= capacity:
			_grow(capacity * 2)
		i = count
		count += 1
	_reset(i)
	state[i] = ALIVE
	pos[i] = p
	energy[i] = e
	var b := 0.0
	for k in N:
		elem[i * N + k] = body[k]
		b += body[k]
	biomass[i] = b
	size[i] = size_of(b)
	for k in genes:
		genome[i * genes + k] = g[k]
	var n := EvoGenome.stage_count(g)
	nstages[i] = n
	var L := genes * EvoRegistry.MAX_STAGES
	for k in n * genes:
		life[i * L + k] = g[k]
	find_mix(i)
	for k in range(n * genes, L):
		life[i * L + k] = 0.0
	tier[i] = _tier_of(i)
	lineage[i] = line
	parent[i] = from
	born[i] = tick
	wander[i] = float(i % 628) * 0.01
	_mover_at[i] = -1
	if tier[i] == 1:
		_mover_at[i] = movers.size()
		movers.append(i)
	return i


## What its body is made of, from its genes.
func find_mix(i: int) -> void:
	var c := Body.mix_of(Body.tissues_at(life, (i * EvoRegistry.MAX_STAGES + nstages[i] - 1) * genes))
	for k in N:
		mix[i * N + k] = c[k]


## Agent i dies: a corpse on the ground (EvoWorld.kill calls this, then tells the systems).
func die(i: int) -> void:
	state[i] = CORPSE
	biomass[i] += stock[i]                        # its stock goes with its body: back to the soil as it decays, or eaten
	stock[i] = 0.0
	stage_t[i] = 0.0                              # (from now on: since when it is dead)
	vel[i] = Vector3.ZERO
	var q := pos[i]
	q.y = 0.0
	pos[i] = q
	var k := _mover_at[i]
	if k >= 0:                                    # out of the movers list (swap with the last)
		var last := movers[movers.size() - 1]
		movers[k] = last
		_mover_at[last] = k
		movers.resize(movers.size() - 1)
		_mover_at[i] = -1


## Every per-agent value back to a new agent's. Written one by one (see SPEED above).
## (A new per-agent array: reset it here too.)
func _reset(i: int) -> void:
	vel[i] = Vector3.ZERO
	stage[i] = 0
	age[i] = 0.0
	mode[i] = 0
	food[i] = -1
	threat[i] = -1
	kin_off[i] = Vector3.ZERO
	scent_dir[i] = Vector3.ZERO
	light[i] = 1.0
	share[i] = 1.0
	reserve[i] = 0.0
	stock[i] = 0.0
	stage_t[i] = 0.0
	kids[i] = 0
	brood[i] = 0
	for k in NI:
		inputs[i * NI + k] = 0.0


## The slot is empty again (the agent decayed completely).
func free_slot(i: int) -> void:
	state[i] = FREE
	_free.append(i)


func gene(i: int, id: String) -> float:
	return genome[i * genes + EvoRegistry.index_of(id)]


## Its current life stage's genes.
func genome_of(i: int) -> PackedFloat32Array:
	return genome.slice(i * genes, (i + 1) * genes)


## Its whole genome: every life stage (EvoGenome).
func life_of(i: int) -> PackedFloat32Array:
	var L := genes * EvoRegistry.MAX_STAGES
	return life.slice(i * L, i * L + nstages[i] * genes)


## Agent i's genome becomes life stage s's genes (it is now in stage s).
func set_stage(i: int, s: int) -> void:
	s = clampi(s, 0, nstages[i] - 1)
	stage[i] = s
	var L := genes * EvoRegistry.MAX_STAGES
	for k in genes:
		genome[i * genes + k] = life[i * L + s * genes + k]


## The adult body mass of its life stage s (EvoLight.adult_mass of that stage's genes).
func stage_mass(i: int, s: int, lme: float) -> float:
	return EvoLight.adult_mass(life, i * genes * EvoRegistry.MAX_STAGES + clampi(s, 0, nstages[i] - 1) * genes, lme)


## Its tier from its current genes: 2 dormant (a seed or an egg: gene dormant), 1 moves, 0 not.
func _tier_of(i: int) -> int:
	if gene(i, "dormant") > 0.5:
		return 2
	return 1 if gene(i, "mobility") > 0.05 or gene(i, "flight") > 0.05 else 0


## Agent i moves (or stops moving): tier from its current genes, the movers list kept up
## to date. Returns true if its tier changed.
func update_tier(i: int) -> bool:
	var t := _tier_of(i)
	if t == tier[i]:
		return false
	tier[i] = t
	if t == 1:
		_mover_at[i] = movers.size()
		movers.append(i)
	else:
		var k := _mover_at[i]
		if k >= 0:
			var last := movers[movers.size() - 1]
			movers[k] = last
			_mover_at[last] = k
			movers.resize(movers.size() - 1)
		_mover_at[i] = -1
	return true


## A whole population's life arrays from its genomes alone (a world saved, or run on the
## GPU, before life stages: every agent has one stage, its genome).
func life_from_genome() -> void:
	var L := genes * EvoRegistry.MAX_STAGES
	life.resize(capacity * L)
	life.fill(0.0)
	for i in capacity:
		nstages[i] = 1
		for k in genes:
			life[i * L + k] = genome[i * genes + k]


func body_of(i: int) -> PackedFloat32Array:
	return PackedFloat32Array(elem.slice(i * N, (i + 1) * N))


## Size grows with the square root of the mass (mass is height x width: a body twice as big weighs 4 times more).
static func size_of(mass: float) -> float:
	return sqrt(maxf(mass, 0.0))


func alive_count() -> int:
	var n := 0
	for i in count:
		if state[i] == ALIVE:
			n += 1
	return n

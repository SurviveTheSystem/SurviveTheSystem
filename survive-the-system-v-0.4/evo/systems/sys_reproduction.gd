extends EvoSystem
## Asexual reproduction (partners come later): in a life stage that makes seeds (gene seeds),
## once its litter store holds a litter (filled at its growth rate: sys_metabolism, sys_act)
## it makes `litter` offspring. Each is born with its first life stage's body (that mass of
## the parent's own elements: matter is conserved), a share of its energy, and a mutated copy
## of its genome (EvoGenome.mutate, at the mutation rate of the stage it is in now); it lands at random up
## to its crown's radius + seed_reach / its size from its centre (heavy seeds fall close; a wide
## crown spreads them further).

var _seeds := EvoRegistry.index_of("seeds")
var _litter := EvoRegistry.index_of("litter")
var _fly := EvoRegistry.index_of("flight")
var _mut := EvoRegistry.index_of("mutation")


func _init() -> void:
	name = "reproduction"
	every = 8
	every_label = "Reproduction"


func tick(w: EvoWorld, _dt: float) -> void:
	var p: EvoPopulation = w.pop
	var r: Dictionary = w.rules
	var G := p.genes
	var N := EvoRegistry.ELEMENTS
	var gen := p.genome
	var state := p.state
	var energy := p.energy
	var biomass := p.biomass
	var elem := p.elem
	var size := p.size
	var pos := p.pos
	var lineage := p.lineage
	# Every `every` steps per agent (each on its own step). The children are queued
	# (EvoWorld.queue_birth) and born at the end of the step.
	var reach := float(r.get("seed_reach", 5.0))
	var mscale := float(r.mutation_scale)
	var linked := float(r.get("linked_mutation", 0.5))
	var S := maxi(every, 1)
	for i in range(w.tick % S, p.count, S):
		if state[i] != EvoPopulation.ALIVE or p.tier[i] == 2:
			continue                              # (dormant: makes nothing)
		var o := i * G
		if gen[o + _seeds] < 0.5:
			continue                              # this life stage makes no seeds (its store waits)
		var litter := maxi(int(gen[o + _litter]), 1)
		var child_mass := p.stage_mass(i, 0, w.light.lme)   # (a child: born with its first stage's body)
		var mass_cost := child_mass * litter
		var energy_cost: float = mass_cost * r.child_energy
		if p.seed_store[i] < mass_cost - 1e-4:
			continue                              # its litter store holds a litter yet? (paid as it filled)
		# every whole litter it holds (a plant's store can hold more than one: seeds from spare energy)
		var litters := maxi(int(floor((p.seed_store[i] + 1e-4) / mass_cost)), 1) if p.tier[i] == 0 else 1
		var g := p.life_of(i)                     # (its whole genome: every life stage)
		var share := child_mass / biomass[i]
		# how far, from its centre: 0 .. its crown's radius + seed_reach / seed size (heavy seeds
		# fall close; at most `reach` beyond its crown's edge)
		var disp := EvoLight.body(gen, o, size[i], w.light.lme).z + reach / pow(child_mass, 1.0 / 3.0)
		for c in litter * litters:
			# The child's body: a slice of the parent's (same proportions)
			var body := PackedFloat32Array()
			body.resize(N)
			share = child_mass / maxf(biomass[i] + p.seed_store[i] + p.build[i], 1e-6)   # (from its store; its body stays)
			for k in N:
				var v := elem[i * N + k] * share
				body[k] = v
				elem[i * N + k] -= v
			p.seed_store[i] = maxf(p.seed_store[i] - child_mass, 0.0)
			var a := w.rng.randf() * TAU
			var d := w.rng.randf() * disp
			var at := pos[i] + Vector3(cos(a) * d, 0.0, sin(a) * d)
			at.y = 0.0
			w.queue_birth(EvoGenome.mutate(g, w.rng, gen[o + _mut] * mscale, linked, w.locked,
					float(w.rules.get("immortal_below", 0.01)), float(w.rules.get("stage_mutation", 0.02)) * mscale),
					w.wrap_pos(at), body,
					energy_cost / litter, lineage[i], i)
		# (its body stays: it paid its litter's energy as it filled)

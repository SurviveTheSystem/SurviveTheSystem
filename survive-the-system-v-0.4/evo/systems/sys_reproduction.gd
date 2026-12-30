extends EvoSystem
## Asexual reproduction (partners come later): in a life stage that makes seeds (gene seeds),
## once its element stock and its energy can pay a whole litter (EvoCosts.seed_mass: beyond what
## its next life stage needs, if its stores can hold that, and above seed_keep of its energy
## store) it makes `litter` offspring, grow_cost + child_energy per unit of their mass. Each is born with its own first life stage's body, as its mutated
## genes make it: the parent pays that mass (its own elements: matter is conserved), and goes on
## saving for the same child while its stores can't pay it, a share of its energy, and a mutated copy
## of its genome (EvoGenome.mutate, at the mutation rate of the stage it is in now); it lands at random up
## to its crown's radius + seed_reach / its size from its centre (heavy seeds fall close; a wide
## crown spreads them further).

var _seeds := EvoRegistry.index_of("seeds")
var _sres := EvoRegistry.index_of("stage_reserve")
var _litter := EvoRegistry.index_of("litter")
var _fly := EvoRegistry.index_of("flight")
var _mut := EvoRegistry.index_of("mutation")
var _dice := RandomNumberGenerator.new()      # the next child's mutations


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
	var per := maxf(float(r.grow_cost) + float(r.child_energy), 1e-6)   # energy per unit of offspring mass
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
		var m := p.stage_mass(i, p.stage[i], w.light.lme)
		if biomass[i] < m * 0.999:
			continue                              # bitten: it heals first
		m = maxf(m, biomass[i])
		var keep := Vector2.ZERO                  # what its next life stage needs: served first
		if p.stage[i] < p.nstages[i] - 1:
			keep = EvoCosts.jump_needs(m, p.stage_mass(i, p.stage[i] + 1, w.light.lme), gen[o + _sres], r)
			if not EvoCosts.can_hold(m, keep, r):
				keep = Vector2.ZERO               # (it can never store that: it stays in this stage)
		var have := EvoCosts.seed_mass(m, p.stock[i], energy[i], keep, r)
		if have < mass_cost - 1e-4:
			continue                              # can't pay a litter yet
		# every whole litter it can pay (a plant: up to 20 at once)
		var litters := clampi(int(floor((have + 1e-4) / mass_cost)), 1, 20) if p.tier[i] == 0 else 1
		var g := p.life_of(i)                     # (its whole genome: every life stage)
		var full := EvoCosts.holds(m, r)
		var most := EvoCosts.seed_mass(m, full.x, full.y, keep, r) * 0.99   # (all it can ever pay at once)
		var crown := EvoLight.body(gen, o, size[i], w.light.lme).z
		for c in litter * litters:
			# The child: its dice from its number, so it's the same child until its parent can pay
			_dice.seed = hash([w.rng.seed, i, p.born[i], p.brood[i]])
			var kid := EvoGenome.snap_size(EvoGenome.mutate(g, _dice, gen[o + _mut] * mscale, linked, w.locked,
					float(w.rules.get("stage_mutation", 0.02)) * mscale, float(r.get("size_step", 0.25))),
					float(r.get("size_step", 0.25)), _dice)
			var own := EvoLight.adult_mass(kid, 0, w.light.lme)
			if own > most:                        # more than its stores can ever pay: never born
				w.deaths[EvoWorld.SEED_HEAVY] = w.deaths.get(EvoWorld.SEED_HEAVY, 0) + 1
				p.brood[i] += 1
				continue
			if have < own - 1e-4:
				break                             # not enough yet: it goes on saving for it
			p.brood[i] += 1
			# Its body: a slice of the parent's (same proportions)
			var body := PackedFloat32Array()
			body.resize(N)
			var share := own / maxf(biomass[i] + p.stock[i], 1e-6)   # (from its stock; its body stays)
			for k in N:
				var v := elem[i * N + k] * share
				body[k] = v
				elem[i * N + k] -= v
			p.stock[i] = maxf(p.stock[i] - own, 0.0)
			energy[i] = maxf(energy[i] - own * per, 0.0)
			have -= own
			# how far, from its centre: 0 .. its crown's radius + seed_reach / seed size (heavy
			# seeds fall close; at most `reach` beyond its crown's edge)
			var a := w.rng.randf() * TAU
			var d := w.rng.randf() * (crown + reach / EvoPopulation.size_of(own))
			var at := pos[i] + Vector3(cos(a) * d, 0.0, sin(a) * d)
			at.y = 0.0
			w.queue_birth(kid, w.wrap_pos(at), body, own * float(r.child_energy), lineage[i], i)

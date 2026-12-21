extends EvoSystem
## Life stages and aging, every `every` steps per agent.
## Life stages (EvoGenome): it moves on to its next stage (EvoWorld.change_stage) once it
## has spent at least stage_time s in this one and, if the next body is bigger, its building
## store holds the extra matter and it can pay it (grow_cost per unit) and still keep
## stage_reserve x the next body's store (energy_cap x its mass). A plant also waits while
## its next body has no room (exclusion). A smaller next body: after stage_time, always.
## Aging: if the agent's wear, age x aging gene x rule aging_speed, reaches 1: dies (aging 0: never).

var _aging := EvoRegistry.index_of("aging")
var _stime := EvoRegistry.index_of("stage_time")
var _sres := EvoRegistry.index_of("stage_reserve")


func _init() -> void:
	name = "lifecycle"
	every = 8
	every_label = "Life stages and aging"


func tick(w: EvoWorld, dt: float) -> void:
	var p: EvoPopulation = w.pop
	var G := p.genes
	var gen := p.genome
	var state := p.state
	var age := p.age
	var stage := p.stage
	var stage_t := p.stage_t
	var biomass := p.biomass
	var _agesp := float(w.rules.get("aging_speed", 0.05))
	var gc := float(w.rules.grow_cost)
	var cap := float(w.rules.energy_cap)
	var lme := w.light.lme
	# Every `every` steps for each agent (each on its own step), with that much time
	var S := maxi(every, 1)
	var step := dt * S
	for i in range(w.tick % S, p.count, S):
		if state[i] != EvoPopulation.ALIVE:
			continue
		var o := i * G
		age[i] += step
		stage_t[i] += step
		if age[i] * gen[o + _aging] * _agesp >= 1.0 and i != w.immortal:   # worn out (wear: age x aging x aging_speed)
			w.kill(i, "old age")
			continue
		if stage[i] < p.nstages[i] - 1 and stage_t[i] >= gen[o + _stime]:
			var s := stage[i] + 1
			var m2 := p.stage_mass(i, s, lme)
			var d := m2 - biomass[i]
			if d > 0.0:
				if p.build[i] < d - 1e-4:
					continue                      # its building store isn't full yet
				if p.energy[i] + 1e-4 < d * gc + gen[o + _sres] * cap * m2:   # (its store holds exactly that: float rounding)
					continue                      # can't pay it and keep its reserve yet
				if w.light.excl and p.tier[i] == 0:
					var L := G * EvoRegistry.MAX_STAGES
					var bd := EvoLight.body(p.life, i * L + s * G, EvoPopulation.size_of(m2), lme)
					if not w.fits(i, p.pos[i], bd, false):
						continue                  # no room for its next body
			w.change_stage(i, s)

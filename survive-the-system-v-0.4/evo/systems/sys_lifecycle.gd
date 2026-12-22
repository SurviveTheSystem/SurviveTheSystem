extends EvoSystem
## Life stages and aging, every `every` steps per agent.
## Life stages (EvoGenome): it moves on to its next stage (EvoWorld.change_stage) once it
## has spent at least stage_time s in this one and, if the next body is bigger, its building
## store holds the extra matter and it can pay it (grow_cost per unit) and still keep
## stage_reserve x the next body's store (energy_cap x its mass). A plant also waits while
## its next body has no room (its solid parts). A smaller next body: after stage_time, always.
## Dormant (a seed or an egg, gene dormant, tier 2): it builds nothing, so it only leaves
## for a next body no heavier than itself (the rest drops to the soil; its energy goes with
## it, the next body keeps what its store holds); a plant only where that body has room and
## light near its best (EvoWorld.light_ok, rule germ_window): checked once, when its
## stage_time is over; if it can't, it dies there ("seed: didn't germinate"). Into a dormant
## stage: as any jump (no room needed).
## Aging: at the end of its lifespan (gene age_speed: rule max_age .. min_age) it dies.

var _aging := EvoRegistry.index_of("age_speed")
var _stime := EvoRegistry.index_of("stage_time")
var _sres := EvoRegistry.index_of("stage_reserve")
var _dorm := EvoRegistry.index_of("dormant")
var _photo := EvoRegistry.index_of("photo")
var _lo := EvoRegistry.index_of("light_opt")
var _mob := EvoRegistry.index_of("mobility")
var _fly := EvoRegistry.index_of("flight")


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
	var _life0 := float(w.rules.get("max_age", EvoRegistry.MAX_AGE))   # (EvoRegistry.life_of, written out)
	var _life1 := float(w.rules.get("min_age", EvoRegistry.MIN_AGE))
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
		if age[i] >= maxf(lerpf(_life0, _life1, gen[o + _aging]), 1.0) and i != w.immortal:   # worn out
			w.kill(i, "old age")
			continue
		if stage[i] < p.nstages[i] - 1 and stage_t[i] >= gen[o + _stime]:
			var s := stage[i] + 1
			var m2 := p.stage_mass(i, s, lme)
			var d := m2 - biomass[i]
			var L := G * EvoRegistry.MAX_STAGES
			var b := i * L + s * G                # (its next stage's genes)
			if p.tier[i] == 2:                    # dormant: germinates (hatches)?
				if d > 1e-4:
					w.kill(i, EvoWorld.SEED_DUD)  # its next body is heavier than itself: never
					continue
				var nd := p.life[b + _dorm] > 0.5
				var nplant := p.life[b + _mob] <= 0.05 and p.life[b + _fly] <= 0.05
				if not nd and nplant:
					var bd := EvoLight.body(p.life, b, EvoPopulation.size_of(m2), lme)
					if (w.solid and not (w.fits(i, p.pos[i], bd, true) and w.room_to_grow(i, p.pos[i], w.adult_of(i)))) or (p.life[b + _photo] > 0.05
							and not w.light_ok(w.light.sprout_light(p.pos[i], bd.w), p.life[b + _lo])):
						w.kill(i, EvoWorld.SEED_DUD)  # no room, or light off its best: it dies
						continue
				w.change_stage(i, s)
				continue
			if d > 0.0:
				if p.build[i] < d - 1e-4:
					continue                      # its building store isn't full yet
				if p.energy[i] + 1e-4 < d * gc + gen[o + _sres] * cap * m2:   # (its store holds exactly that: float rounding)
					continue                      # can't pay it and keep its reserve yet
				if w.solid and p.tier[i] == 0 and p.life[b + _dorm] <= 0.5:
					var bd := EvoLight.body(p.life, b, EvoPopulation.size_of(m2), lme)
					if not w.fits(i, p.pos[i], bd, false):
						continue                  # no room for its next body
			w.change_stage(i, s)

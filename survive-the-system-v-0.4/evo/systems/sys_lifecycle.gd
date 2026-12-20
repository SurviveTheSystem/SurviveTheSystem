extends EvoSystem
## Life stages (next stage once the body reached this one's mass; a mover breeds in its last;
## a plant breeds once big enough for a litter, whatever its stage) and aging (if the
## agent's wear, age x aging gene x rule aging_speed, reaches 1: dies; aging 0: never). Every `every` steps per agent.

var _maxs := EvoRegistry.index_of("max_size")
var _wid := EvoRegistry.index_of("width")
var _stages := EvoRegistry.index_of("stages")
var _aging := EvoRegistry.index_of("aging")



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
	var biomass := p.biomass
	var _agesp := float(w.rules.get("aging_speed", 0.05))
	# Every `every` steps for each agent (each on its own step), with that much time
	var S := maxi(every, 1)
	var step := dt * S
	for i in range(w.tick % S, p.count, S):
		if state[i] != EvoPopulation.ALIVE:
			continue
		var o := i * G
		age[i] += step
		var stages := maxi(int(gen[o + _stages]), 1)
		if stage[i] < stages - 1:
			var target := EvoLight.adult_mass(gen, o, w.light.stem, w.light.lme) * float(stage[i] + 1) / stages
			if biomass[i] >= target * 0.95:       # (a plant too: its stages come with its mass)
				stage[i] += 1
		if age[i] * gen[o + _aging] * _agesp >= 1.0 and i != w.immortal:   # worn out (wear: age x aging x aging_speed)
			w.kill(i, "old age")

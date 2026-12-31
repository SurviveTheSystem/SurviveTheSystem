extends EvoSystem
## Corpses decay: each step they give a part of their elements back to the soil under
## them. Fully gone: the slot is freed. (Later: scavengers eat them first.)
## Without carbon (EvoBody.CARBON) bodies are water: it goes into the air above, the drier the air the faster. After
## decay_time the body is gone, and the water left in it goes into the ground under it, over the room it still takes.

## A corpse lighter than this goes to the soil whole and disappears (same on the GPU)
const GONE := 0.02


func _init() -> void:
	name = "decay"
	every = 8
	every_label = "Corpse decay"


func tick(w: EvoWorld, dt: float) -> void:
	var p: EvoPopulation = w.pop
	var soil: EvoSoil = w.soil
	var N := EvoRegistry.ELEMENTS
	var state := p.state
	var pos := p.pos
	var elem := p.elem
	var biomass := p.biomass
	var size := p.size
	# Every `every` steps for each corpse (each on its own step), with that much time
	var S := maxi(every, 1)
	var f := clampf(w.rules.decay_rate * dt * S, 0.0, 1.0)
	for i in range(w.tick % S, p.count, S):
		if state[i] != EvoPopulation.CORPSE:
			continue
		var c := soil.cell_at(pos[i])
		var gone := biomass[i] < GONE
		if not EvoPopulation.Body.CARBON:
			p.stage_t[i] += dt * S
			var v := elem[i * N + 1]
			var up := v if gone else v * clampf(f * soil.drying[c], 0.0, 1.0)
			soil.mist[c] += up
			v -= up
			biomass[i] = v
			size[i] = minf(size[i], EvoPopulation.size_of(v))
			if gone or p.stage_t[i] >= float(w.rules.get("decay_time", 30.0)):
				soil.sink(pos[i], w.body_of(i).z, v)
				elem[i * N + 1] = 0.0
				biomass[i] = 0.0
				p.free_slot(i)
			else:
				elem[i * N + 1] = v
			continue
		var left := 0.0
		for k in N:
			var v := elem[i * N + k]
			var out := v if gone else v * f
			soil.give(c, k, out)
			if k == 0 and p.tier[i] == 0:
				soil.deep[c] += out * EvoPopulation.Body.roots(w.body_of(i).w)
			elem[i * N + k] = v - out
			left += v - out
		biomass[i] = left
		size[i] = minf(size[i], EvoPopulation.size_of(left))   # (its stores are in `left` too: never bigger than when it died)
		if gone:
			p.free_slot(i)

extends RefCounted
## The five plants (drafts): name -> stages (gene dicts; each stage: its own genes).

static func base(d: Dictionary) -> Dictionary:
	var c := {"photo": 1.0, "uptake": 0.6, "mobility": 0.0, "flight": 0.0, "bite": 0.0, "defence": 0.0}
	c.merge(d, true)
	return c

static func stages() -> Dictionary:
	return {
		"Big tree": [
			base({"max_size": 0.5, "width": 0.5, "light_opt": 1.0, "seeds": 0, "stage_time": 10.0, "growth": 0.25, "aging": 0.33}),
			base({"max_size": 1.0, "width": 1.0, "light_opt": 1.0, "seeds": 0, "stage_time": 20.0, "growth": 0.2, "aging": 0.1}),
			base({"max_size": 3.0, "width": 2.0, "light_opt": 1.0, "seeds": 0, "stage_time": 40.0, "growth": 0.15, "aging": 0.02}),
			base({"max_size": 6.0, "width": 3.0, "light_opt": 1.0, "seeds": 1, "litter": 3, "growth": 0.1, "aging": 0.01}),
		],
		"Shade-sun bush": [
			base({"max_size": 0.5, "width": 0.5, "light_opt": 0.4, "seeds": 0, "stage_time": 10.0, "growth": 0.2, "aging": 0.008}),
			base({"max_size": 1.0, "width": 1.0, "light_opt": 0.5, "seeds": 0, "stage_time": 20.0, "growth": 0.2, "aging": 0.008}),
			base({"max_size": 2.0, "width": 2.0, "light_opt": 0.5, "seeds": 1, "litter": 6, "growth": 0.15, "aging": 0.008}),
		],
		"Shade herb": [
			base({"max_size": 0.5, "width": 0.5, "light_opt": 0.2, "seeds": 0, "stage_time": 5.0, "growth": 0.15, "aging": 0.02}),
			base({"max_size": 0.5, "width": 1.0, "light_opt": 0.1, "seeds": 1, "litter": 8, "growth": 0.1, "aging": 0.02}),
		],
		"Fast sun herb": [
			base({"max_size": 0.25, "width": 0.5, "light_opt": 1.0, "seeds": 0, "stage_time": 3.0, "growth": 0.6, "aging": 0.1}),
			base({"max_size": 0.5, "width": 0.75, "light_opt": 1.0, "seeds": 1, "litter": 8, "growth": 0.6, "aging": 0.1}),
		],
		"Sun bush": [
			base({"max_size": 0.5, "width": 0.5, "light_opt": 1.0, "seeds": 0, "stage_time": 10.0, "growth": 0.25, "aging": 0.02}),
			base({"max_size": 1.0, "width": 1.0, "light_opt": 1.0, "seeds": 0, "stage_time": 15.0, "growth": 0.2, "aging": 0.02}),
			base({"max_size": 2.0, "width": 2.0, "light_opt": 1.0, "seeds": 0, "stage_time": 20.0, "growth": 0.2, "aging": 0.02}),
			base({"max_size": 3.0, "width": 3.0, "light_opt": 1.0, "seeds": 1, "litter": 8, "growth": 0.15, "aging": 0.02}),
		],
	}

static func genome(name: String) -> PackedFloat32Array:
	return EvoGenome.make({"life_stages": stages()[name]})

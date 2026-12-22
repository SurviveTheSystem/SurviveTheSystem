class_name EvoBrainDefs
## The utility AI's building blocks: INPUTS (what an agent perceives, each 0..1), CURVES
## (how an input becomes a score) and ACTIONS (what it can do). Every action's score =
##   weight x curve(input 1) x curve(input 2)        (an unused consideration counts as 1)
## and the highest score wins (the current action gets a commitment bonus: no flickering).
##
## The genes of each action (weight, and per consideration: input, curve, mid, steepness,
## invert) are made from these lists (EvoRegistry), so they mutate and show in the designer.
##
## TO ADD AN INPUT: an entry here + its value in sys_brain.gd (_compute_inputs).
## TO ADD AN ACTION: an entry here + what it does in sys_act.gd (_desired_velocity).

const INPUTS := [
	{"id": "none", "label": "—"},
	{"id": "hunger", "label": "Hunger"},
	{"id": "grown", "label": "Grown up (mass / adult mass)"},
	{"id": "food_near", "label": "Food close"},
	{"id": "food_quality", "label": "Food quality"},
	{"id": "food_any", "label": "Food (close or smelled)"},
	{"id": "food_scent", "label": "Food smell"},
	{"id": "threat_near", "label": "Danger close"},
	{"id": "kin_near", "label": "Family around"},
	{"id": "crowd", "label": "Crowding"},
	{"id": "light", "label": "Daylight"},
	{"id": "age", "label": "Wear (age / its lifespan; dies at 1)"},
]

const CURVES := [
	{"id": "linear", "label": "Linear"},
	{"id": "power", "label": "Power (steepness = exponent)"},
	{"id": "sigmoid", "label": "S-curve (around mid)"},
]

## Each action: id, label, and its default genes (a design starts with these):
##   w: weight, c: up to 2 considerations [input id, curve id, mid, steepness, invert]
const ACTIONS := [
	{"id": "wander", "label": "Wander", "w": 0.25, "c": []},
	{"id": "forage", "label": "Forage (find food, eat)", "w": 1.0,
			"c": [["hunger", "sigmoid", 0.35, 10.0, false], ["food_any", "power", 0.5, 0.5, false]]},
	{"id": "flee", "label": "Flee danger", "w": 1.6,
			"c": [["threat_near", "power", 0.5, 0.6, false]]},
	{"id": "flock", "label": "Stay with family", "w": 0.4,
			"c": [["kin_near", "linear", 0.5, 1.0, false], ["crowd", "linear", 0.5, 1.0, true]]},
	{"id": "rest", "label": "Rest (save energy)", "w": 0.35,
			"c": [["hunger", "sigmoid", 0.3, 10.0, true], ["threat_near", "linear", 0.5, 1.0, true]]},
]

const CONSIDERATIONS := 2                     # per action (genes are made for this many)


static func input_index(id: String) -> int:
	for k in INPUTS.size():
		if INPUTS[k]["id"] == id:
			return k
	return 0


static func curve_index(id: String) -> int:
	for k in CURVES.size():
		if CURVES[k]["id"] == id:
			return k
	return 0


static func action_index(id: String) -> int:
	for k in ACTIONS.size():
		if ACTIONS[k]["id"] == id:
			return k
	return 0


## A curve's value for input x (0..1). Fast: called for every action of every thinking agent.
static func curve(kind: int, x: float, mid: float, steep: float, invert: bool) -> float:
	x = clampf(x, 0.0, 1.0)
	if invert:
		x = 1.0 - x
	match kind:
		1:
			return pow(x, maxf(steep, 0.01))
		2:
			return 1.0 / (1.0 + exp(-steep * (x - mid)))
	return x

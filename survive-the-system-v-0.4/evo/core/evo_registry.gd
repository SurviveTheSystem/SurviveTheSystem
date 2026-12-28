class_name EvoRegistry
## Everything that can vary between agents is declared HERE (and in EvoBrainDefs for the
## behaviour). The genome layout, mutation, the designer UI and the graphs are built from
## these lists: adding a gene = adding one entry to BASE_GENES.
##
## Gene entry:
##   id        name used in code: EvoRegistry.index_of("photo")
##   group     designer tab: body, composition, metabolism, senses, lifecycle,
##             reproduction, aging, behaviour
##   min, max  range (mutation stays inside)
##   default   value of a new design
##   mut       mutation size, as a fraction of (max - min)
##   int       true = whole numbers (stages, litter, choices...)
##   mutable   false = never mutates (a design choice)
##   step      its values go in steps of this (the GPU knows 0.1 only)
##   whole     true = one value for the whole plant: the same in every life stage
##   log       true = mutates by a factor (x e^N(0, mut)) instead of by a step
##   steps     true = a width or a height: mutates by whole steps of the rule size_step, at least one
##             (EvoGenome._moved_size); a change linked across life stages leaves the first one alone
##   label     shown in the UI
##   choices   (optional) labels of an int gene's values: shown as a drop-down

## Number of abstract elements: bodies, soil and food are made of them.
const ELEMENTS := 4
const GREEK := ["α", "β", "γ", "δ"]
static var ELEMENT_NAMES: Array = GREEK        # on a terrain with a chemistry: "α (C)"... (the lab, for the shown world)
const ELEMENT_COLORS := [Color(0.3, 0.85, 0.35), Color(0.9, 0.35, 0.3), Color(0.35, 0.5, 0.95), Color(0.95, 0.85, 0.3)]

## Most life stages a genome can have (EvoGenome: a genome = 1..MAX_STAGES stages of
## gene_count() genes each, one after the other).
const MAX_STAGES := 5

## Defaults of the rules max_age and min_age (s): the lifespans at aging speed 0.1 and 1.
const MAX_AGE := 2000.0
const MIN_AGE := 200.0

const GROUPS := ["body", "composition", "metabolism", "senses", "lifecycle", "reproduction",
		"aging", "behaviour"]

const BASE_GENES := [
	# BODY
	# The adult's body (an upright cylinder: an animal's body, a plant's crown), height and
	# width (m), from the ground (no stem). Adult mass = height x width² (x leaf density:
	# EvoLight.adult_mass).
	# "log": mutation by a factor (small and big alike).
	{"id": "max_size", "group": "body", "min": 0.1, "max": 40.0, "default": 1.0, "mut": 0.06, "log": true, "steps": true, "label": "Adult height (m)"},
	{"id": "width", "group": "body", "min": 0.1, "max": 40.0, "default": 1.0, "mut": 0.06, "log": true, "steps": true, "label": "Adult width (m)"},
	{"id": "mobility", "group": "body", "min": 0.0, "max": 1.0, "default": 0.0, "mut": 0.04, "label": "Mobility (speed)"},
	{"id": "flight", "group": "body", "min": 0.0, "max": 1.0, "default": 0.0, "mut": 0.03, "label": "Flight"},
	{"id": "defence", "group": "body", "min": 0.0, "max": 1.0, "default": 0.0, "mut": 0.04, "label": "Defence"},
	# COMPOSITION: proportions of the elements in the body (normalised when used)
	{"id": "comp_0", "group": "composition", "min": 0.01, "max": 1.0, "default": 0.6, "mut": 0.05, "label": "Body α"},
	{"id": "comp_1", "group": "composition", "min": 0.01, "max": 1.0, "default": 0.1, "mut": 0.05, "label": "Body β"},
	{"id": "comp_2", "group": "composition", "min": 0.01, "max": 1.0, "default": 0.2, "mut": 0.05, "label": "Body γ"},
	{"id": "comp_3", "group": "composition", "min": 0.01, "max": 1.0, "default": 0.1, "mut": 0.05, "label": "Body δ"},
	# METABOLISM
	{"id": "photo", "group": "metabolism", "min": 0.0, "max": 1.0, "default": 0.8, "mut": 0.04, "label": "Photosynthesis"},
	# Its leaves' light curve (EvoLight.response), a Gaussian on the log of light: where it
	# peaks (also their capacity: low: shade leaves, cheap, scorched in full sun; high: sun leaves)
	{"id": "light_opt", "group": "metabolism", "min": 0.05, "max": 3.0, "default": 1.0, "mut": 0.06, "log": true, "label": "Best light for its leaves (1 = full sun)"},
	# ... and its peak's height (at most 1); its width follows: twice as high, half as wide
	{"id": "specialisation", "group": "metabolism", "min": 0.05, "max": 1.0, "default": 0.5, "mut": 0.06, "log": true, "label": "Specialisation to its best light (peak height; higher = narrower)"},
	{"id": "uptake", "group": "metabolism", "min": 0.0, "max": 1.0, "default": 0.6, "mut": 0.04, "label": "Root uptake (soil)"},
	{"id": "bite", "group": "metabolism", "min": 0.0, "max": 1.0, "default": 0.0, "mut": 0.04, "label": "Bite (eating others)"},
	{"id": "digest", "group": "metabolism", "min": 0.05, "max": 1.0, "default": 0.6, "mut": 0.04, "label": "Digestion efficiency"},
	# Diet: how much energy each element gives when eaten (what it can digest)
	{"id": "diet_0", "group": "metabolism", "min": 0.0, "max": 1.0, "default": 0.0, "mut": 0.05, "label": "Digests α"},
	{"id": "diet_1", "group": "metabolism", "min": 0.0, "max": 1.0, "default": 0.0, "mut": 0.05, "label": "Digests β"},
	{"id": "diet_2", "group": "metabolism", "min": 0.0, "max": 1.0, "default": 0.0, "mut": 0.05, "label": "Digests γ"},
	{"id": "diet_3", "group": "metabolism", "min": 0.0, "max": 1.0, "default": 0.0, "mut": 0.05, "label": "Digests δ"},
	{"id": "scavenge", "group": "metabolism", "min": 0.0, "max": 1.0, "default": 0.0, "mut": 0.04, "label": "Eats corpses (rot tolerance)"},
	# SENSES
	{"id": "sense_range", "group": "senses", "min": 2.0, "max": 40.0, "default": 10.0, "mut": 0.05, "label": "Sense range"},
	{"id": "smell", "group": "senses", "min": 0.0, "max": 1.0, "default": 0.5, "mut": 0.04, "label": "Smell (food scent from afar)"},
	# LIFE CYCLE
	{"id": "growth", "group": "lifecycle", "min": 0.01, "max": 1.0, "default": 0.2, "mut": 0.05, "label": "Growth speed"},
	# Life stages (EvoGenome: a genome is a list of stages, each a full set of these genes).
	# Leaving this stage for the next: after at least stage_time s in it, once its
	# stores (element_cap, energy_cap x its mass at most) can pay the next body and still keep stage_reserve x the next body's store. seeds: this stage
	# makes seeds (0: it doesn't).
	{"id": "seeds", "group": "lifecycle", "min": 0, "max": 1, "default": 1, "mut": 0.02, "int": true, "label": "Makes seeds in this stage"},
	{"id": "stage_time", "group": "lifecycle", "min": 1.0, "max": 2000.0, "default": 20.0, "mut": 0.06, "log": true, "label": "Min time in this stage (s)"},
	# dormant: this stage is a seed (or an egg): no leaves, takes no room nor light, costs
	# nothing, can't make seeds; it only waits its stage_time. Then it grows into the next stage
	# if that has room and light near its best (germ_window), and only into a next body no
	# heavier than it (no leaves, no roots: built from itself); else it dies.
	{"id": "dormant", "group": "lifecycle", "min": 0, "max": 1, "default": 0, "mut": 0.01, "int": true, "label": "Seed: dormant in this stage"},
	{"id": "stage_reserve", "group": "lifecycle", "min": 0.0, "max": 1.0, "default": 0.2, "mut": 0.04, "label": "Energy kept after the next jump (share of its store)"},
	# REPRODUCTION
	{"id": "litter", "group": "reproduction", "min": 1, "max": 1000, "default": 2, "mut": 0.1, "int": true, "log": true, "label": "Offspring per birth"},
	{"id": "mutation", "group": "reproduction", "min": 0.0, "max": 0.3, "default": 0.05, "mut": 0.02, "label": "Mutation rate"},
	# AGING
	# age_speed: how fast it ages. 0: never (immortal: no death of old age). From 0.1 its
	# lifespan goes in a straight line from rule max_age (0.1) to rule min_age (1) (life_of), and a plant's upkeep from 100 % (0) to 1 - rule
	# aging_max_saving (1) (EvoCosts.age_cost). In steps of 0.1, one value for all life stages
	{"id": "age_speed", "group": "aging", "min": 0.0, "max": 1.0, "default": 0.5, "mut": 0.1, "step": 0.1, "whole": true, "label": "Aging speed (all stages)"},
	# BEHAVIOUR (the action genes are added after these, from EvoBrainDefs)
	{"id": "commitment", "group": "behaviour", "min": 1.0, "max": 2.0, "default": 1.25, "mut": 0.04, "label": "Commitment (keeps doing what it does)"},
	{"id": "think_every", "group": "behaviour", "min": 2, "max": 30, "default": 6, "mut": 0.05, "int": true, "label": "Thinks every N steps (cheaper when slow)"},
]

## Every gene: BASE_GENES + the behaviour genes of every action (built once).
static var GENES: Array[Dictionary] = _build()
static var _index := {}


static func _build() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g in BASE_GENES:
		out.append(g)
	var n_in := EvoBrainDefs.INPUTS.size()
	var n_cu := EvoBrainDefs.CURVES.size()
	for a in EvoBrainDefs.ACTIONS:
		var aid: String = a["id"]
		out.append({"id": "act_%s_w" % aid, "group": "behaviour", "min": 0.0, "max": 3.0,
				"default": a["w"], "mut": 0.05, "label": "%s: weight" % a["label"], "action": aid})
		for c in EvoBrainDefs.CONSIDERATIONS:
			var d: Array = a["c"][c] if c < a["c"].size() else ["none", "linear", 0.5, 1.0, false]
			var pre := "act_%s_%d_" % [aid, c]
			var lab := "%s: consideration %d " % [a["label"], c + 1]
			out.append({"id": pre + "in", "group": "behaviour", "min": 0, "max": n_in - 1,
					"default": EvoBrainDefs.input_index(d[0]), "mut": 0.02, "int": true,
					"label": lab + "input", "action": aid, "choices": "inputs"})
			out.append({"id": pre + "curve", "group": "behaviour", "min": 0, "max": n_cu - 1,
					"default": EvoBrainDefs.curve_index(d[1]), "mut": 0.03, "int": true,
					"label": lab + "curve", "action": aid, "choices": "curves"})
			out.append({"id": pre + "mid", "group": "behaviour", "min": 0.0, "max": 1.0,
					"default": d[2], "mut": 0.05, "label": lab + "mid", "action": aid})
			out.append({"id": pre + "steep", "group": "behaviour", "min": 0.2, "max": 20.0,
					"default": d[3], "mut": 0.04, "label": lab + "steepness", "action": aid})
			out.append({"id": pre + "inv", "group": "behaviour", "min": 0, "max": 1,
					"default": 1 if d[4] else 0, "mut": 0.02, "int": true,
					"label": lab + "invert", "action": aid})
	return out


static func gene_count() -> int:
	return GENES.size()


static func index_of(id: String) -> int:
	if _index.is_empty():
		for k in GENES.size():
			_index[GENES[k]["id"]] = k
	return _index.get(id, -1)


static func genes_in(group: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g in GENES:
		if g["group"] == group and not g.has("action"):
			out.append(g)
	return out


## Gene index of action a's weight, and of consideration c's first gene (input; then curve,
## mid, steep, inv follow).
static func action_weight_index(a: int) -> int:
	return index_of("act_%s_w" % EvoBrainDefs.ACTIONS[a]["id"])


static func consideration_index(a: int, c: int) -> int:
	return index_of("act_%s_%d_in" % [EvoBrainDefs.ACTIONS[a]["id"], c])


## Lifespan (s) at aging speed a (gene age_speed): 0: INF (immortal); from rule max_age (0.1)
## to min_age (1), in a straight line; at least 1 s. Its wear = age / this; at 1 it dies.
static func life_of(a: float, rules: Dictionary) -> float:
	if a < 0.05:
		return INF
	return maxf(lerpf(float(rules.get("max_age", MAX_AGE)), float(rules.get("min_age", MIN_AGE)), (a - 0.1) / 0.9), 1.0)


## The aging speed (in its steps) whose lifespan is nearest to `life` s, at the default rules:
## for designs and worlds saved with the old aging gene (INF: immortal, 0).
static func age_speed_for(life: float) -> float:
	return snappedf(clampf(0.1 + 0.9 * (MAX_AGE - life) / (MAX_AGE - MIN_AGE), 0.1, 1.0), 0.1) if is_finite(life) else 0.0

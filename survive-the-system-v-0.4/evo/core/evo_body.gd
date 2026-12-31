extends RefCounted
## What a body is made of (it isn't a gene: it follows from what the body is), and its sugar. The reactions of
## the planet's cycles (EvoPlanetChemistry, EvoLoopsPanel):
##   its leaves     CO2 + H2O + light -> CH2O (sugar) + O2
##   what it spends CH2O + O2 -> CO2 + H2O
##   its body       sugar, with water from its roots (or all of it from what it eats); and ammonia, once nitrogen is awake
## An agent's energy is sugar: rule sugar_energy per unit. EvoPlanetLink settles it with the planet.
##
## A body is a mix of four tissues, by its size (its last life stage's height), how it gets its energy and how
## it moves. No rock and no defence for now.

const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const CARBON := false                          # false, for now: what lives needs only water. Bodies are water, energy is only a number (no sugar), and the
                                               # planet's carbon and oxygen take no part in life. true: as the rest of this file says
const SUGAR_PART := 0.33                       # without carbon: building a unit of body still costs the energy of this much sugar
const N := 4                                   # carbon (as CH2O), water, nitrogen (as NH3), rock: EvoSoil
## name, part of water, carbon atoms per nitrogen atom in the rest, what it is for
const TISSUES := [
	["Leaves", 0.70, 20.0, "Catch light"],
	["Wood", 0.45, 150.0, "Holds a tall body up. Dry, nearly all carbon"],
	["Muscle", 0.70, 5.0, "Moves the body"],
	["Soft body", 0.80, 10.0, "A body that neither moves nor catches light"],
]
const TINTS := [Color(0.33, 0.80, 0.27), Color(0.52, 0.34, 0.18), Color(0.86, 0.40, 0.38), Color(0.90, 0.78, 0.58)]   # how they are drawn
const WOOD_H := 4.0                            # m: a body this high is half wood
const USUAL_AIR := 800000.0                    # units of carbon gas with which leaves make what rule photo_rate says
const HALF_AIR := 400000.0                     # ...more of it helps less and less
const ROOTS_DEEP := 0.3                       # roots reach this x the plant's height down...
const ROOTS_MOST := 7.0                        # ...at most so many m
const AIR_NEEDS := 100000.0                    # units of oxygen under which breathing gets hard


## The four tissues' parts of a body this high (m); photo, moves (mobility or flight): 0..1.
static func tissues(high: float, photo: float, moves: float) -> PackedFloat32Array:
	var m := clampf(moves, 0.0, 1.0)
	var w := (1.0 - m) * high / (high + WOOD_H)
	var green := clampf(photo * 2.0, 0.0, 1.0)
	var rest := 1.0 - m - w
	return PackedFloat32Array([rest * green, w, m, rest * (1.0 - green)])


## Whether bodies are made of this one for now: carbon and water; nitrogen when it is awake; no rock.
static func uses(e: int) -> bool:
	return e == 1 or (CARBON and (e == 0 or (e == 2 and not Stuff.plain())))


## The elements of a mix of tissues (sum 1). Without nitrogen all that isn't water is sugar.
static func mix_of(t: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array([0, 0, 0, 0])
	if not CARBON:
		for v in t:
			out[1] += v
		return out
	for k in TISSUES.size():
		var dry: float = 1.0 - TISSUES[k][1]
		var n: float = dry / (TISSUES[k][2] + 1.0) if uses(2) else 0.0
		out[0] += t[k] * (dry - n)
		out[1] += t[k] * TISSUES[k][1]
		out[2] += t[k] * n
	return out


## Of the genes that start at o in g (one life stage's).
static func tissues_at(g: PackedFloat32Array, o := 0) -> PackedFloat32Array:
	return tissues(g[o + EvoRegistry.index_of("max_size")], g[o + EvoRegistry.index_of("photo")],
			maxf(g[o + EvoRegistry.index_of("mobility")], g[o + EvoRegistry.index_of("flight")]))


## How deep (m) the roots of a plant this high (m) go. (The GPU: K_DECAY.)
static func roots(height: float) -> float:
	return minf(ROOTS_DEEP * height, ROOTS_MOST)


## How much of rule photo_rate leaves make in this air.
static func air_gives(co2: float) -> float:
	return 1.0 if not CARBON else maxf(co2, 0.0) / (maxf(co2, 0.0) + HALF_AIR) * (USUAL_AIR + HALF_AIR) / USUAL_AIR


## What a body spends, x this: with little oxygen in the air it gets less out of its sugar.
static func breath(o2: float) -> float:
	return 1.0 if not CARBON else 1.0 + 3.0 * (1.0 - clampf(o2 / AIR_NEEDS, 0.0, 1.0))


## Sugar whose energy goes into a unit of a body with this much carbon.
static func sugar_part(carbon: float) -> float:
	return carbon if CARBON else SUGAR_PART


## Energy in the sugar built into a unit of this body.
static func sugar_in(comp: PackedFloat32Array, rules: Dictionary) -> float:
	return sugar_part(comp[0]) * float(rules.get("sugar_energy", 4.0))


## The colour of a mix of tissues.
static func tint(t: PackedFloat32Array) -> Color:
	var c := Color(0, 0, 0)
	for k in TISSUES.size():
		c += TINTS[k] * t[k]
	c.a = 1.0
	return c


## mix_of(tissues()) and tint(tissues()) for the shader.
static func glsl() -> String:
	var rows := PackedStringArray()
	var hues := PackedStringArray()
	for k in TISSUES.size():
		var one := PackedFloat32Array([0, 0, 0, 0])
		one[k] = 1.0
		var c := mix_of(one)
		hues.append("vec3(%.3f, %.3f, %.3f)" % [TINTS[k].r, TINTS[k].g, TINTS[k].b])
		rows.append("vec4(%.6f, %.6f, %.6f, 0.0)" % [c[0], c[1], c[2]])
	return """
vec4 body_tissues(float high, float photo, float moves) {
	float m = clamp(moves, 0.0, 1.0), w = (1.0 - m) * high / (high + %.4f), green = clamp(photo * 2.0, 0.0, 1.0), rest = 1.0 - m - w;
	return vec4(rest * green, w, m, rest * (1.0 - green));
}
vec4 body_mix(float high, float photo, float moves) {
	vec4 t = body_tissues(high, photo, moves);
	return t.x * %s + t.y * %s + t.z * %s + t.w * %s;
}
vec3 body_tint(vec4 t) { return t.x * %s + t.y * %s + t.z * %s + t.w * %s; }
const bool WATERY = %s;                       // bodies are only water: dead ones dry up (EvoBody.CARBON off)
float sugar_part(vec4 comp) { return %s; }
""" % ([WOOD_H] + Array(rows) + Array(hues) + ["false" if CARBON else "true", "comp.x" if CARBON else "%.4f" % SUGAR_PART])

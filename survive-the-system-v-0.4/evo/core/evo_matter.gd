class_name EvoMatter
## What a mix of the four elements is good for. A mix: parts of carbon (air), water (rivers, sea),
## nitrogen (soil) and mineral (rock), summing to 1. One organism, one mix: a tree is between
## pure leaf and pure wood. Used by the living planet with four elements
## (EvoBlocks); the simulation doesn't use it.
##
##                as it is                    melted (mostly mineral only; its water and nitrogen are gone)
##   hard         10 x M x (1 - W)            5 x M + 40 x C x M: a little carbon makes steel
##   flexible     40 x C x W                  8 x M - 20 x C: too much carbon makes it brittle
##   active       250 x C x N x W             0          (needs all three: most at a third of each)
##   fuel         10 x (C - W / 2)            0
## All from 0 to 10. Active matter catches light and moves, but costs upkeep and rots as much.

enum { C, W, N, M }
const ELEMENTS := ["Carbon", "Water", "Nitrogen", "Mineral"]
const FROM := ["air", "rivers and sea", "soil", "rock"]
const PROPERTIES := ["Hard", "Flexible", "Active", "Fuel"]
## name, mix, melted
const NAMED := [
	["Leaf", [0.4, 0.4, 0.2, 0.0], false],
	["Wood", [0.6, 0.3, 0.0, 0.1], false],
	["Tree", [0.5, 0.35, 0.1, 0.05], false],     # (half leaf, half wood)
	["Seed", [0.6, 0.1, 0.2, 0.1], false],
	["Flesh", [0.5, 0.3, 0.2, 0.0], false],
	["Shell", [0.1, 0.1, 0.0, 0.8], false],
	["Charcoal", [0.9, 0.0, 0.0, 0.1], false],
	["Stone", [0.0, 0.0, 0.0, 1.0], false],
	["Iron", [0.0, 0.0, 0.0, 1.0], true],
	["Steel", [0.08, 0.0, 0.0, 0.92], true],
	["Cast iron", [0.25, 0.0, 0.0, 0.75], true],
]


## Hard, flexible, active, fuel (PROPERTIES).
static func properties(m: PackedFloat64Array, melted := false) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if melted:
		m = melt(m)
		out.append_array([5.0 * m[M] + 40.0 * m[C] * m[M], 8.0 * m[M] - 20.0 * m[C], 0.0, 0.0])
	else:
		out.append_array([10.0 * m[M] * (1.0 - m[W]), 40.0 * m[C] * m[W], 250.0 * m[C] * m[N] * m[W], 10.0 * (m[C] - 0.5 * m[W])])
	for k in out.size():
		out[k] = clampf(out[k], 0.0, 10.0)
	return out


## What is left once melted: the water and the nitrogen go to the air.
static func melt(m: PackedFloat64Array) -> PackedFloat64Array:
	var left := maxf(m[C] + m[M], 1e-9)
	return PackedFloat64Array([m[C] / left, 0.0, 0.0, m[M] / left])


## The named mixes from the closest on: [[number in NAMED, distance (0: the same, 1: nothing in common)]].
static func closest(m: PackedFloat64Array, melted := false) -> Array:
	if melted:
		m = melt(m)
	var out: Array = []
	for k in NAMED.size():
		if NAMED[k][2] == melted:
			var d := 0.0
			for e in 4:
				d += 0.5 * absf(m[e] - NAMED[k][1][e])
			out.append([k, d])
	out.sort_custom(func(a, b): return a[1] < b[1])
	return out

class_name EvoTerrain
## Makes a land from a seed: a height map whose edges meet (like the world), carved by rain.
## On its own for now (screen evo_terrain.tscn): the simulation doesn't use it.
##
##   0. plates     (param plates > 0) the crust is cut into plates, each with its own way to go
##                 and its own rock (see _rocks). Light plates float high, heavy ones low. Where
##                 two meet: light ones fold into mountains; else the heavier dives under the
##                 other (a trench, and a line of volcanoes behind it). Where they part: a valley,
##                 or a ridge under the sea. They don't slide step by step: their speeds only
##                 say what each border becomes
##   1. noise      periodic (it wraps), several sizes on top of each other; ridges; volcanoes
##   2. sea        the lowest part (rule sea) is under water: all rivers end there
##   3. erosion    `steps` times: land rises where it is high; each cell drains to its lowest
##                 neighbour; a river cuts deeper with the water it carries and its slope;
##                 slopes slump; closed hollows fill with mud
##   4. water      lakes (hollows still closed), rivers (enough land drains through the cell)
##   5. maps       steepness, soil depth, wetness, temperature
##
## Arrays: one value per cell, x + n * z. Heights in m, 0 = the sea's level.

const DEFAULTS := {
	"seed": 1, "size": 200.0, "n": 128,           # world's side (m), cells per side
	"relief": 12.0,                               # the highest top above the sea (m)
	"features": 2,                                # large hills across the world
	"rough": 0.4,                                 # how much each smaller size counts
	"ridges": 0.3,                                # 0 round hills .. 1 sharp crests
	"volcanoes": 0,
	"plates": 0,                                  # 0: none, the noise alone makes the land
	"sea": 0.25,                                  # part of the world under the sea
	"erosion": 0.5, "slump": 0.5, "steps": 20,
	"rain": 1.0,                                  # more: more rivers
	"sea_temp": 290.0, "cooling": 2.0,            # K at the sea's level; K lost per 10 m up
	"soil": 1.5,                                  # deepest soil (m)
}
const PRESETS := {
	"Hills": {},
	"Mountains": {"relief": 24.0, "ridges": 0.6, "sea": 0.1, "erosion": 0.8, "slump": 1.0},
	"Islands": {"features": 3, "sea": 0.65, "relief": 8.0},
	"Plains": {"relief": 4.0, "ridges": 0.0, "sea": 0.12, "erosion": 0.3},
	"Plates": {"plates": 7, "relief": 20.0, "sea": 0.45, "volcanoes": 4, "features": 3},
	"Volcanoes": {"volcanoes": 3, "relief": 30.0, "sea": 0.4, "ridges": 0.2, "erosion": 0.35},
}
const NX := [1, 1, 0, -1, -1, -1, 0, 1]
const NZ := [0, 1, 1, 1, 0, -1, -1, -1]
const RIVER := 0.006                           # part of the world draining through a cell: a river
const SEA_FLOOR := 0.4                         # the sea floor is this much flatter than the land
const DEEP := 0.05                             # lakes shallower than this (m) are just wet ground

var p := DEFAULTS.duplicate()
var n := 128
var cell := 1.0                                # m
var height := PackedFloat32Array()
var level := PackedFloat32Array()              # the water's surface over the cell (= height: dry)
var drains_to := PackedInt32Array()            # the cell its water goes to (itself: the sea)
var flow := PackedFloat32Array()               # part of the world draining through it
var steep := PackedFloat32Array()              # m per m
var soil := PackedFloat32Array()               # m
var wet := PackedFloat32Array()                # 0 dry .. 1 soaked
var temp := PackedFloat32Array()               # K
var plate := PackedInt32Array()                # per cell: its plate (empty: no plates)
var border := PackedByteArray()                # per cell: NONE, FOLD, DIVE, APART
var vents := PackedInt32Array()                # cells where volcanoes stand
var chem: RefCounted = null                    # an EvoChemistry: what the rock is made of
var rock := PackedFloat32Array()               # part of each compound in the cell's rock (sums to 1), compounds.size() per cell; empty: the same everywhere
var record := false                            # keep the steps in `story` (before generate; for a replay)
var story: Array[Dictionary] = []              # stage (STAGES), height (m, at the final scale), flow (empty before the rain)
var progress := 0.0                            # 0..1 (read from another thread)

var _lift := PackedFloat32Array()              # the plates' own heights
var _arc := PackedFloat32Array()               # 0..1: how close to a line of volcanoes
var _order := PackedInt32Array()               # cells, each after the one it drains to
var _near := PackedInt32Array()                # 8 neighbours per cell (wrapped)
var _rng := RandomNumberGenerator.new()


enum { NONE, FOLD, DIVE, APART }
enum { CRUST, BORDERS, HILLS, VOLCANO, RAIN }


func generate(params := {}, chemistry: RefCounted = null) -> void:
	chem = chemistry
	p = DEFAULTS.duplicate()
	p.merge(params, true)
	n = int(p.n)
	cell = float(p.size) / n
	_rng.seed = hash("terrain %d" % int(p.seed))
	_near.resize(n * n * 8)
	for z in n:
		for x in n:
			for k in 8:
				_near[(x + n * z) * 8 + k] = posmod(x + NX[k], n) + n * posmod(z + NZ[k], n)
	if int(p.plates) > 1:
		_plates()
	_shape()
	# The sea: its part of the lowest cells. Heights: 0 at its level, about 1 at the top
	var sorted := height.duplicate()
	sorted.sort()
	var at := sorted[clampi(int(float(p.sea) * n * n), 1, n * n - 1)]
	var top := maxf(sorted[n * n - 1] - at, 1e-6)
	for i in n * n:
		height[i] = (height[i] - at) / top
	var rise := PackedFloat32Array()              # (high land rises more, against the rivers)
	rise.resize(n * n)
	for i in n * n:
		rise[i] = maxf(height[i], 0.0) * 0.5 / maxf(float(p.steps), 1.0)
	for s in story:                               # (the steps so far: at the same scale)
		for i in n * n:
			s.height[i] = (s.height[i] - at) / top
	for s in int(p.steps):
		_drain()
		_keep(RAIN)
		_erode(rise)
		progress = (s + 1.0) / (int(p.steps) + 1.0)
	# In metres: the land up to `relief`, the sea floor flatter
	var high := 1e-6
	for h in height:
		high = maxf(high, h)
	for i in n * n:
		height[i] *= float(p.relief) / high * (1.0 if height[i] > 0.0 else SEA_FLOOR)
	for s in story:
		for i in n * n:
			s.height[i] *= float(p.relief) / high * (1.0 if s.height[i] > 0.0 else SEA_FLOOR)
	_drain()
	_keep(RAIN)
	_maps()
	progress = 1.0


func _keep(stage: int) -> void:
	if not record:
		return
	var h := height.duplicate()
	if stage < RAIN and stage != CRUST and not _lift.is_empty():   # (_shape adds the plates' heights last)
		for i in h.size():
			h[i] += _lift[i]
	story.append({"stage": stage, "height": h, "flow": flow.duplicate() if stage == RAIN else PackedFloat32Array()})


# --- Shape ----------------------------------------------------------------------------------

func _shape() -> void:
	height.resize(n * n)
	height.fill(0.0)
	_keep(CRUST)
	if not plate.is_empty():
		_keep(BORDERS)
	var arcs := PackedInt32Array()                # (with plates: volcanoes stand behind the trenches)
	if not plate.is_empty():
		for i in n * n:
			if _arc[i] > 0.7:
				arcs.append(i)
	var f := maxi(int(p.features), 1)
	var amp := 1.0 if plate.is_empty() else 0.4
	var bend_x := _noise(f)                       # (bends the land, so hills aren't all round)
	var bend_z := _noise(f)
	while f <= n / 4:
		var g := _grads(f)
		var sx := _rng.randf()                       # (each size shifted: or their squares line up)
		var sz := _rng.randf()
		for z in n:
			for x in n:
				var i := x + n * z
				var v := _at(g, f, (float(x) / n + sx + bend_x[i] * 0.12) * f, (float(z) / n + sz + bend_z[i] * 0.12) * f)
				height[i] += amp * lerpf(v, 0.6 - 2.0 * absf(v), float(p.ridges))
		_keep(HILLS)
		f *= 2
		amp *= float(p.rough)
	for k in int(p.volcanoes):
		var c := Vector2(_rng.randf(), _rng.randf())
		if not plate.is_empty():
			if arcs.is_empty():
				break                                 # (no plate dives here: no volcano)
			var at := arcs[_rng.randi_range(0, arcs.size() - 1)]
			c = Vector2(at % n, at / n) / n
		vents.append(int(c.x * n) % n + n * (int(c.y * n) % n))
		var r := _rng.randf_range(0.12, 0.22)       # its foot, part of the world's side
		var tall := _rng.randf_range(1.0, 1.8)
		if not plate.is_empty():
			r *= 0.5
			tall *= 0.6
		for z in n:
			for x in n:
				var dx := absf(float(x) / n - c.x)
				var dz := absf(float(z) / n - c.y)
				var d := Vector2(minf(dx, 1.0 - dx), minf(dz, 1.0 - dz)).length() / r
				if d < 1.0:
					var cone := pow(1.0 - d, 1.4)
					if d < 0.16:                       # its crater
						cone = pow(0.84, 1.4) * (0.75 + 0.25 * pow(d / 0.16, 2.0))
					height[x + n * z] += tall * cone
		_keep(VOLCANO)
	if not plate.is_empty():
		for i in n * n:
			height[i] += _lift[i]


# --- Plates ---------------------------------------------------------------------------------

func _plates() -> void:
	var m := n * n
	var count := int(p.plates)
	var at := PackedVector2Array()                 # its middle, 0..1
	var way := PackedVector2Array()                # its speed
	var big := PackedFloat32Array()                # (some are larger)
	var heavy: Array = []                          # how much heavy rock it got as the crust set, -1..1
	for k in count:
		# (the farthest of a few random places from the others: plates of about the same size)
		var best := Vector2.ZERO
		var far := -1.0
		for turn in 12:
			var q := Vector2(_rng.randf(), _rng.randf())
			var near := 9.0
			for o in at:
				near = minf(near, _way(q, o).length())
			if near > far:
				far = near
				best = q
		at.append(best)
		way.append(Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(0.4, 1.0))
		big.append(_rng.randf_range(-0.05, 0.05))
		heavy.append(2.0 * k / (count - 1) - 1.0)
	for k in range(count - 1, 0, -1):              # (shuffled by this land's own dice)
		var o := _rng.randi_range(0, k)
		var t: float = heavy[k]
		heavy[k] = heavy[o]
		heavy[o] = t
	var bend_x := _noise(4)
	var bend_z := _noise(4)
	plate.resize(m)
	border.resize(m)
	_arc.resize(m)
	_lift.resize(m)
	var other := PackedInt32Array()                # the nearest other plate,
	var edge := PackedFloat32Array()               # how far its border is,
	var meet := PackedFloat32Array()               # and how fast they come together (< 0: part)
	other.resize(m)
	edge.resize(m)
	meet.resize(m)
	for i in m:
		var q := Vector2(float(i % n) / n + bend_x[i] * 0.12, float(i / n) / n + bend_z[i] * 0.12)
		var d1 := 9.0
		var d2 := 9.0
		for k in count:
			var d := _way(q, at[k]).length() + big[k]
			if d < d1:
				d2 = d1
				other[i] = plate[i]
				d1 = d
				plate[i] = k
			elif d < d2:
				d2 = d
				other[i] = k
		edge[i] = (d2 - d1) * 0.5
		var a := plate[i]
		var b := other[i]
		var side := (_way(q, at[b]).normalized() - _way(q, at[a]).normalized()).normalized()
		meet[i] = (way[a] - way[b]).dot(side)
	# Its rock, then how heavy each plate really is
	var weight := PackedFloat32Array()
	weight.resize(count)
	var float_ := PackedFloat32Array()
	float_.resize(m)
	for i in m:                                    # (the arcs are needed first: they change the rock)
		var a := plate[i]
		var b := other[i]
		float_[i] = lerpf(0.5 * (float(heavy[a]) + float(heavy[b])), heavy[a], smoothstep(0.0, 0.04, edge[i]))
		if meet[i] > 0.0 and not (heavy[a] < 0.0 and heavy[b] < 0.0) and heavy[a] < heavy[b]:
			_arc[i] = minf(meet[i] * 1.5, 1.0) * exp(-pow((edge[i] - 0.05) / 0.025, 2.0))
	_rocks(float_)
	var cells := PackedInt32Array()
	cells.resize(count)
	var mean := 0.0
	var per := _densities()
	for i in m:
		var w := 0.0
		if per.is_empty():
			w = heavy[plate[i]]
		else:
			for c in per.size():
				w += rock[i * per.size() + c] * per[c]
		weight[plate[i]] += w
		cells[plate[i]] += 1
		mean += w / m
	var dev := 0.0
	for k in count:
		weight[k] = weight[k] / maxi(cells[k], 1) - mean
		dev = maxf(dev, absf(weight[k]))
	for k in count:
		weight[k] /= maxf(dev, 1e-6)                # -1 the lightest .. 1 the heaviest
	# Heights: how high each plate floats, and its borders
	for i in m:
		var a := plate[i]
		var b := other[i]
		var e := edge[i]
		var h := -0.55 * lerpf(0.5 * (weight[a] + weight[b]), weight[a], smoothstep(0.0, 0.08, e))
		var c := meet[i]
		var close := exp(-pow(e / 0.06, 2.0))
		var kind := NONE
		if c > 0.1:
			if weight[a] < 0.0 and weight[b] < 0.0:
				kind = FOLD
				h += 0.9 * c * close
			else:
				kind = DIVE
				if weight[a] > weight[b]:
					h -= 0.6 * c * exp(-pow(e / 0.03, 2.0))
				else:
					h += 0.5 * _arc[i]
		elif c < -0.1:
			kind = APART
			h += c * (0.4 if weight[a] < 0.0 and weight[b] < 0.0 else -0.2) * close
		border[i] = kind if e < 0.6 / n + 0.004 else NONE
		_lift[i] = h


## From a to b the short way round (the world wraps).
func _way(a: Vector2, b: Vector2) -> Vector2:
	var d := b - a
	return d - d.round()


## Per compound: how heavy its rock is, around 0 (in standard deviations over the planet).
func _densities() -> PackedFloat32Array:
	return _score(func(c): return log(c.weight / c.atoms.size()) + (0.3 if c.crystal else 0.0))


func _score(what: Callable) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if chem == null:
		return out
	var mean := 0.0
	for c in chem.compounds:
		out.append(what.call(c))
		mean += c.share * out[-1]
	var dev := 0.0
	for k in out.size():
		dev += chem.compounds[k].share * pow(out[k] - mean, 2.0)
	for k in out.size():
		out[k] = clampf((out[k] - mean) / maxf(sqrt(dev), 1e-6), -2.5, 2.5)
	return out


## Each place's rock, from what the planet is made of: as the crust set, heavy compounds went
## to some plates and light ones to others (heavy: per cell, -1..1); volcanoes bring up what
## melts first; and each compound has its own veins. Nothing is made or lost: over the world
## each compound keeps its share, and each cell holds as much rock as any other.
func _rocks(heavy: PackedFloat32Array) -> void:
	if chem == null:
		return
	var m := n * n
	var k := chem.compounds.size() as int
	var dense := _densities()
	var melts := _score(func(c): return log(c.melts))
	rock.resize(m * k)
	rock.fill(0.0)
	var there := PackedInt32Array()
	for c in k:
		if chem.compounds[c].share > 1e-6:
			there.append(c)
			var vein := _noise(5)
			for i in m:
				rock[i * k + c] = chem.compounds[c].share * exp(1.2 * heavy[i] * dense[c] - 1.0 * _arc[i] * melts[c] + 1.5 * vein[i])
	for turn in 30:
		for i in m:
			var sum := 0.0
			for c in there:
				sum += rock[i * k + c]
			for c in there:
				rock[i * k + c] /= sum
		var worst := 0.0
		for c in there:
			var sum := 0.0
			for i in m:
				sum += rock[i * k + c]
			var f: float = chem.compounds[c].share * m / sum
			worst = maxf(worst, absf(f - 1.0))
			if turn < 29:
				for i in m:
					rock[i * k + c] *= f
		if worst < 1e-3:
			break


## The rock of a cell: part of each compound (sums to 1).
func rock_at(i: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for c in chem.compounds.size():
		out.append(chem.compounds[c].share if rock.is_empty() else rock[i * chem.compounds.size() + c])
	return out


## The same, as elements.
func elements_at(i: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(chem.elements.size())
	var r := rock_at(i)
	for c in r.size():
		if r[c] > 0.0:
			var x: Dictionary = chem.compounds[c]
			for e in out.size():
				out[e] += r[c] * x.n[e] / x.atoms.size()
	return out


func _noise(f: int) -> PackedFloat32Array:
	var g := _grads(f)
	var out := PackedFloat32Array()
	out.resize(n * n)
	for z in n:
		for x in n:
			out[x + n * z] = _at(g, f, float(x) / n * f, float(z) / n * f)
	return out


func _grads(f: int) -> PackedVector2Array:
	var g := PackedVector2Array()
	for k in f * f:
		g.append(Vector2.from_angle(_rng.randf() * TAU))
	return g


## Gradient noise on f x f squares that wrap: about -0.7 .. 0.7.
func _at(g: PackedVector2Array, f: int, x: float, z: float) -> float:
	var x0 := floori(x)
	var z0 := floori(z)
	var u := x - x0
	var v := z - z0
	var xa := posmod(x0, f)
	var xb := posmod(x0 + 1, f)
	var za := posmod(z0, f) * f
	var zb := posmod(z0 + 1, f) * f
	var su := u * u * u * (u * (u * 6.0 - 15.0) + 10.0)
	var sv := v * v * v * (v * (v * 6.0 - 15.0) + 10.0)
	return lerpf(
			lerpf(g[xa + za].dot(Vector2(u, v)), g[xb + za].dot(Vector2(u - 1.0, v)), su),
			lerpf(g[xa + zb].dot(Vector2(u, v - 1.0)), g[xb + zb].dot(Vector2(u - 1.0, v - 1.0)), su), sv)


# --- Water ----------------------------------------------------------------------------------

## From the sea up, lowest cells first: each cell drains to its lowest neighbour already
## reached, so every drop ends in the sea; a cell lower than its way out is under a lake
## (level). Cells wait in BINS height slices (a sorted queue would be much slower).
const BINS := 2048

func _drain() -> void:
	var m := n * n
	var lo := INF
	var hi := -INF
	for h in height:
		lo = minf(lo, h)
		hi = maxf(hi, h)
	var per := (BINS - 1) / maxf(hi - lo, 1e-9)
	var head := PackedInt32Array()
	head.resize(BINS)
	head.fill(-1)
	var next := PackedInt32Array()
	next.resize(m)
	var seen := PackedByteArray()                 # 1 waiting, 2 done
	seen.resize(m)
	level = height.duplicate()
	drains_to.resize(m)
	_order.resize(m)
	var got := 0
	var lowest := 0
	for i in m:
		drains_to[i] = i
		if height[i] < height[lowest]:
			lowest = i
	for i in m:
		if height[i] <= 0.0 or i == lowest:
			level[i] = maxf(height[i], 0.0)
			seen[i] = 1
			var b := int((level[i] - lo) * per)
			next[i] = head[b]
			head[b] = i
	var bin := 0
	while bin < BINS:
		var i := head[bin]
		if i < 0:
			bin += 1
			continue
		head[bin] = next[i]
		seen[i] = 2
		_order[got] = i
		got += 1
		if height[i] > 0.0:                         # its way down: the steepest one already done
			var best := 0.0
			for k in 8:
				var j := _near[i * 8 + k]
				if seen[j] == 2 and j != i:
					var s := (level[i] - level[j]) * (1.0 if k % 2 == 0 else 0.7071)
					if s > best:
						best = s
						drains_to[i] = j
		for k in 8:
			var j := _near[i * 8 + k]
			if seen[j] == 0:
				seen[j] = 1
				drains_to[j] = i
				level[j] = maxf(height[j], level[i])
				var b := maxi(int((level[j] - lo) * per), bin)
				next[j] = head[b]
				head[b] = j
	flow.resize(m)
	flow.fill(1.0 / m)
	for q in range(m - 1, -1, -1):
		var i := _order[q]
		if drains_to[i] != i:
			flow[drains_to[i]] += flow[i]


## One step: each river cell lowers towards the one it drains to (worked out from the sea up,
## so big steps stay stable), then slopes slump.
func _erode(rise: PackedFloat32Array) -> void:
	var m := n * n
	var cut := float(p.erosion) * 0.12
	for i in _order:
		var to := drains_to[i]
		if height[i] <= 0.0 or to == i:
			continue
		var h := height[i] + rise[i]
		var low := maxf(height[to], 0.0)
		if h > low:
			var f := cut * sqrt(flow[i] * m)
			h = (h + f * low) / (1.0 + f)
		else:
			h = lerpf(h, level[i], 0.3)               # a hollow: mud fills it
		height[i] = h
	var was := height.duplicate()
	var k := float(p.slump) * 0.2
	for i in m:
		var o := i * 8
		height[i] = was[i] + k * (0.25 * (was[_near[o]] + was[_near[o + 2]] + was[_near[o + 4]] + was[_near[o + 6]]) - was[i])


# --- Maps -----------------------------------------------------------------------------------

func _maps() -> void:
	var m := n * n
	steep.resize(m)
	soil.resize(m)
	wet.resize(m)
	temp.resize(m)
	for i in m:
		var o := i * 8
		var gx := (height[_near[o]] - height[_near[o + 4]]) / (2.0 * cell)
		var gz := (height[_near[o + 2]] - height[_near[o + 6]]) / (2.0 * cell)
		var s := sqrt(gx * gx + gz * gz)
		steep[i] = s
		# Wet: much land drains through it, on a gentle slope (the usual wetness index)
		var w := log(flow[i] * m * float(p.rain) / maxf(s, 0.02))
		wet[i] = 1.0 if is_water(i) else clampf(w / 9.0, 0.0, 1.0)
		# Soil stays on gentle slopes, and gathers in the valleys
		soil[i] = float(p.soil) * exp(-s / 0.35) * (0.5 + 0.5 * wet[i])
		temp[i] = float(p.sea_temp) - float(p.cooling) * maxf(height[i], 0.0) / 10.0


func is_sea(i: int) -> bool:
	return height[i] <= 0.0


func is_lake(i: int) -> bool:
	return height[i] > 0.0 and level[i] - height[i] > DEEP


func is_river(i: int) -> bool:
	return height[i] > 0.0 and flow[i] * float(p.rain) > RIVER


func is_water(i: int) -> bool:
	return is_sea(i) or is_lake(i) or is_river(i)


## Parts of the world: sea, lakes, rivers; the land's mean height and steepness.
func summary() -> Dictionary:
	var out := {"sea": 0.0, "lakes": 0.0, "rivers": 0.0, "height": 0.0, "steep": 0.0, "top": 0.0, "deep": 0.0}
	var land := 0
	for i in n * n:
		out.top = maxf(out.top, height[i])
		out.deep = minf(out.deep, height[i])
		if is_sea(i):
			out.sea += 1.0
			continue
		land += 1
		out.height += height[i]
		out.steep += steep[i]
		if is_lake(i):
			out.lakes += 1.0
		elif is_river(i):
			out.rivers += 1.0
	for k in ["sea", "lakes", "rivers"]:
		out[k] /= n * n
	for k in ["height", "steep"]:
		out[k] /= maxi(land, 1)
	return out

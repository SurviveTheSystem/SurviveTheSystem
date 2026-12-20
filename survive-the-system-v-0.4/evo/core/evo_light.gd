class_name EvoLight
extends RefCounted
## Light under the canopy: a fine grid (x, z) where plants shade each other. A plant's
## shape: a core and a crown on top (body()); its height (layer) is its crown's top.
## Its leaves fill its crown (leaf_volume: what they cost, and the part that works). The grid counts
## crowns: a crown puts one crown's worth on each cell it covers (a crown smaller than a
## cell: its fraction of the cell), in the height layer of the plant's height (lai), and its
## darkness there (dark): crown_density x its crown's height (rule shade_by_depth on: a deep
## crown casts deep shade), or crown_darkness (off: every crown alike, 1.5 lets 22% through).
## In each cell of its crown a plant gets the light that reaches its layer: exp(-the
## darkness of the crowns above). Plants in its layer (as tall) on
## that cell share what it makes: n crowns there, 1/n each (pop.share). Its shade and share
## are the averages over its crown; its energy is EvoLight.response(sky x shade) x share.
## A plant's seed only sprouts where enough light reaches it (sprout_light(), rule
## germ_light, less for shade lovers): not under or in another crown. Plants space out.
## The shade (0..1) is written per plant to pop.light; the light it actually gets is
## sky light (EvoSoil.light, day / night) x shade.
## A plant under a taller crown lives on: little light, little energy, it grows slowly or
## starves, and grows up when the crown above it goes (a waiting sapling). Everything that
## photosynthesizes is in
## the canopy (casts shade, gets shaded), moving or not: a mover that lives on light
## competes for it like a plant. Rebuilt every `every` steps (plants grow slowly).

const B := 32                                  # height layers per cell (layer_of)
const TOP := 44.0                              # height of the top layer's top (m)
const MAX_CROWN := 40.0                        # widest crown (m)

var cell := 1.0
var W := 1
var H := 1
var every := 8                                 # steps between two updates
var k := 1.5                                   # how dark one crown is (rule crown_darkness), shade_by_depth off
var dens := 0.5                                # rule crown_density: shade_by_depth on, a crown's darkness = this x its height
var by_depth := true                           # rule shade_by_depth
var stem := Vector2(0.02, 0.05)               # stem width rules (stem_thickness, stem_per_width): body()
var lme := 0.5                                 # rule leaf_mass_exp: body()
var excl := true                               # rule exclusion: crowns don't overlap, no sharing (share 1)
var max_outer := 0.0                           # update(): the widest plant's radius (core or crown), m
var bodies := PackedVector4Array()             # per slot: its body (body()), kept by update() and EvoWorld
var lai := PackedFloat32Array()                # B per cell: LAI of each layer (crowns: their share of the layer)
var dark := PackedFloat32Array()               # B per cell: the darkness of each layer (light under it: x exp(-this))
var total := PackedFloat32Array()              # per cell: darkness, every layer (the overlay; ground light exp(-this))
var _who := PackedInt32Array()                 # update(): the plants' slots
var _where := PackedInt32Array()               # update(): their centre cell x B + layer
var _own := PackedFloat32Array()               # update(): their own crowns in that cell
var _above := PackedFloat32Array()             # update(): crowns above their layer
var _rad := PackedFloat32Array()               # update(): their crown radius, in cells
var labove := PackedFloat32Array()             # B per cell: crowns in the layers above that one
var _top := PackedInt32Array()                 # update(): per cell, its highest layer with leaves


func setup(world_size: Vector2, cell_size: float) -> void:
	cell = cell_size
	W = maxi(int(ceil(world_size.x / cell)), 1)
	H = maxi(int(ceil(world_size.y / cell)), 1)
	lai.resize(W * H * B)
	dark.resize(W * H * B)
	lai.fill(0.0)
	labove.resize(W * H * B)
	labove.fill(0.0)
	total.resize(W * H)
	total.fill(0.0)


func cell_of(p: Vector3) -> int:
	return clampi(int(p.x / cell), 0, W - 1) + W * clampi(int(p.z / cell), 0, H - 1)


## Height layers: 0.5 m up to 4 m, 1 m up to 12 m, 2 m up to TOP (the last takes the rest).
## (+1 mm: a plant grown to a round height lands in the same layer on both engines)
static func layer_of(h: float) -> int:
	h += 0.001
	if h < 4.0:
		return maxi(int(h * 2.0), 0)
	if h < 12.0:
		return 8 + int(h - 4.0)
	return mini(16 + int((h - 12.0) * 0.5), B - 1)


## A body: its main body (an upright cylinder, genes max_size = its height H, width = its
## width W: an animal's body, a plant's crown, its leaves) and, below it, a stem (an upright
## cylinder, gene stem_height Hs, its width Ws worked out (stem_width); Hs 0: none, it sits on the ground).
## Adult mass = H W² x leaf density + Ws² Hs. Leaf density (leaf_density): thin shade leaves
## weigh less, min(best light, 1)^lme (rule leaf_mass_exp; 0: all 1), blended by photo as
## upkeep_mass (photo 0.5 or more: all of it; an animal's body: 1). Growing, every part keeps its proportions: at mass m every
## length is f = (m / adult mass)^(1/3) of the adult's.
## Stem width (stem_width): as thick as it must be, to hold the whole plant up (McMahon 1973:
## stem.x x (Hs + H)^1.5, its total height, rule stem_thickness) and to carry its crown
## (stem.y x W, rule stem_per_width).
static var GI_H := EvoRegistry.index_of("max_size")
static var GI_W := EvoRegistry.index_of("width")
static var GI_SH := EvoRegistry.index_of("stem_height")
static var GI_LO := EvoRegistry.index_of("light_opt")
static var GI_PH := EvoRegistry.index_of("photo")


## Mass per unit of crown volume (x H W²): min(best light, 1)^lme for a plant (photo 0.5 or
## more), 1 for an animal's body, blended between.
static func leaf_density(g: PackedFloat32Array, o: int, lme: float) -> float:
	if lme <= 0.0:
		return 1.0
	var b := minf(g[o + GI_PH] * 2.0, 1.0)
	return 1.0 - b * (1.0 - pow(clampf(g[o + GI_LO], 1e-4, 1.0), lme))


## An adult's stem width: stem.x x (Hs + H)^1.5 (holds the whole plant up: its total height,
## stem + crown) + stem.y x W (carries its crown, W wide); no stem (Hs 0): 0.
static func stem_width(Hs: float, H: float, W: float, stem: Vector2) -> float:
	return stem.x * pow(Hs + H, 1.5) + stem.y * W if Hs > 0.0 else 0.0


static func adult_mass(g: PackedFloat32Array, o: int, stem: Vector2, lme: float) -> float:
	var W := g[o + GI_W]
	var Hs := g[o + GI_SH]
	var Ws := stem_width(Hs, g[o + GI_H], W, stem)
	return maxf(g[o + GI_H] * W * W * leaf_density(g, o, lme) + Ws * Ws * Hs, 1e-6)


## The body at size s (cube root of its mass): (stem width, stem height, crown (body)
## radius, top: its height).
static func body(g: PackedFloat32Array, o: int, s: float, stem: Vector2, lme: float) -> Vector4:
	var W := g[o + GI_W]
	var Hs := g[o + GI_SH]
	var H := g[o + GI_H]
	var Ws := stem_width(Hs, H, W, stem)
	var f := s / pow(maxf(H * W * W * leaf_density(g, o, lme) + Ws * Ws * Hs, 1e-6), 1.0 / 3.0)
	return Vector4(f * Ws, f * Hs, f * 0.5 * W, f * (Hs + H))


## Leaf area (what makes and costs energy): its crown seen from above, a disc of radius r.
## Area two discs (radii r1, r2, centres d apart) share (m²).
static func disc_overlap(r1: float, r2: float, d: float) -> float:
	if d >= r1 + r2:
		return 0.0
	var rm := minf(r1, r2)
	if d <= absf(r1 - r2):
		return PI * rm * rm
	var a1 := r1 * r1 * acos(clampf((d * d + r1 * r1 - r2 * r2) / (2.0 * d * r1), -1.0, 1.0))
	var a2 := r2 * r2 * acos(clampf((d * d + r2 * r2 - r1 * r1) / (2.0 * d * r2), -1.0, 1.0))
	var a3 := 0.5 * sqrt(maxf((-d + r1 + r2) * (d + r1 - r2) * (d - r1 + r2) * (d + r1 + r2), 0.0))
	return a1 + a2 - a3


## Its leaves fill its crown (bd: body()): x = their volume (top area x crown height: what
## they cost), y = the part that works (light fades inside the crown, exp(-k z) at depth z,
## k = rule crown_density): top area x (1 - exp(-k h)) / k, all of it in a shallow crown,
## at most top area / k in a deep one (its bottom in the dark). What they make: x the light
## at its top (EvoLight.response).
static func leaf_volume(bd: Vector4, k: float) -> Vector2:
	var A := PI * bd.z * bd.z
	var h := maxf(bd.w - bd.y, 0.0)
	var kh := k * h
	return Vector2(A * h, A * h * (1.0 - 0.5 * kh) if kh < 1e-3 else A * (1.0 - exp(-kh)) / k)


## Its crown's top area (π r², its footprint: what it shades, where it gets light).
static func leaf_area(r: float) -> float:
	return PI * r * r


## Mass that costs upkeep: all of it for an animal. A plant pays none: its leaves cost by
## their volume (rule photo_cost and the other leaf costs), its stem by its height (rule
## stem_cost, EvoCosts.shape_cost). Blended by photo (half or more: all plant).
static func upkeep_mass(m: float, photo: float) -> float:
	return m - minf(photo * 2.0, 1.0) * m


## Rebuilds the canopy from the plants, then every plant's shade (pop.light).
func update(pop: EvoPopulation, darkness: float) -> void:
	k = darkness
	var state := pop.state
	var tier := pop.tier
	var pos := pop.pos
	var size := pop.size
	var shade := pop.light
	var gen := pop.genome
	var G := pop.genes
	var photo_i := EvoRegistry.index_of("photo")
	var mo := 0.0
	var inv := 1.0 / cell
	var leaf_per := PI * 0.25 * inv * inv          # x crown width²: its crowns per cell (disc / cell)
	if dark.size() != lai.size():
		dark.resize(lai.size())
	dark.fill(0.0)
	var dk := dark
	lai.fill(0.0)
	total.fill(0.0)
	var tot := total
	if _top.size() != W * H:
		_top.resize(W * H)
	_top.fill(-1)
	var top := _top
	if _who.size() < pop.count:
		_who.resize(pop.capacity)
		_where.resize(pop.capacity)
		_own.resize(pop.capacity)
		_rad.resize(pop.capacity)
	if bodies.size() < pop.capacity:
		bodies.resize(pop.capacity)
	if _above.size() < pop.count:
		_above.resize(pop.capacity)
	var who := _who
	var where := _where
	var own := _own
	var rad := _rad
	if _start.size() < pop.capacity:
		_start.resize(pop.capacity)
	var start := _start
	var cells := _cells
	var nc := 0
	var ek := EXP_N / EXP_MAX                     # exp(-x) = _exp[int(x * ek)] (table below)
	if _exp.is_empty():
		_fill_exp()
	var ex := _exp
	var n := 0
	for i in pop.count:
		if state[i] != EvoPopulation.ALIVE or (tier[i] != 0 and gen[i * G + photo_i] <= 0.05):
			continue                              # (movers: only those living on light)
		var q := pos[i]
		var bd := body(gen, i * G, size[i], stem, lme)
		bodies[i] = bd
		if tier[i] == 0:
			mo = maxf(mo, maxf(bd.x * 0.5, bd.z))
		var b := layer_of(bd.w)
		var cx := clampi(int(q.x * inv), 0, W - 1)
		var cz := clampi(int(q.z * inv), 0, H - 1)
		var o := (cx + W * cz) * B + b
		var dd := 2.0 * bd.z
		var leaf := dd * dd * leaf_per
		var wt := dens * maxf(bd.w - bd.y, 0.0) if by_depth else k   # its darkness per crown
		var r := 0.5 * dd * inv                   # crown radius, in cells
		if r <= 0.5:                              # within about one cell: all in it
			lai[o] += leaf
			dk[o] += leaf * wt
			tot[cx + W * cz] += leaf * wt
			top[cx + W * cz] = maxi(top[cx + W * cz], b)
			own[n] = leaf
			start[n] = nc                         # (no cells listed: its own only)
			r = 0.0
		else:                                     # over the cells whose centre it covers
			# (found once, kept in `cells` for the shade below; per row of the crown only
			# the cells within reach of the circle are tested)
			var R := ceili(r)
			var fx := q.x * inv - 0.5
			var fz := q.z * inv - 0.5
			var r2 := r * r
			if cells.size() < nc + (2 * R + 1) * (2 * R + 1):
				cells.resize(maxi(cells.size() * 2, nc + (2 * R + 1) * (2 * R + 1)))
			var first := nc
			for dz in range(-R, R + 1):
				var ddz := float(cz + dz) - fz
				var rem := r2 - ddz * ddz
				var dx0 := 0
				var dx1 := 0
				if rem >= 0.0:
					var sq := sqrt(rem)
					dx0 = maxi(-R, floori(fx - cx - sq))
					dx1 = mini(R, ceili(fx - cx + sq))
					if dz == 0:
						dx0 = mini(dx0, 0)
						dx1 = maxi(dx1, 0)
				elif dz != 0:
					continue                      # (dz 0: its own cell, always)
				var row := W * posmod(cz + dz, H)
				for dx in range(dx0, dx1 + 1):
					var ddx := float(cx + dx) - fx
					if ddx * ddx + ddz * ddz <= r2 or (dx == 0 and dz == 0):
						cells[nc] = posmod(cx + dx, W) + row
						nc += 1
			var m := nc - first
			var per := minf(leaf / m, 1.0)             # (one crown per cell at most: its cells
													  # are those whose centre it covers, a bit fewer than its area)
			for t in range(first, nc):
				var cc := cells[t]
				lai[cc * B + b] += per
				dk[cc * B + b] += per * wt
				tot[cc] += per * wt
				top[cc] = maxi(top[cc], b)
			own[n] = per
			start[n] = first
		rad[n] = r
		who[n] = i
		where[n] = o
		n += 1
	# Per cell and layer: the leaves above it
	var lab := labove
	lab.fill(0.0)
	for c in W * H:
		var tb := top[c]
		if tb <= 0:
			continue                              # leaves in the lowest layer at most: none above
		var acc := 0.0
		var oc := c * B
		for b in range(tb, -1, -1):               # (nothing above its highest leaves)
			lab[oc + b] = acc
			acc += dk[oc + b]
	# Each plant, in each cell of its crown: the light reaching its layer there (what the
	# crowns above let through), and its share of what its layer makes there: 1 / the number
	# of crowns in it (its own too; side by side, less than one crown's worth: 1). Its
	# shade and its share are the averages over its crown.
	var sh := pop.share
	for j in n:
		var o := where[j]
		_above[j] = lab[o]
		var r := rad[j]
		var b := o % B
		var sum := 0.0
		var part := 0.0
		var c0 := start[j]
		var t1 := (start[j + 1] if j + 1 < n else nc) if r > 0.0 else c0 + 1
		for t in range(c0, t1):
			var cc := (cells[t] * B + b) if r > 0.0 else o
			var ea := int(lab[cc] * ek)
			if ea < EXP_N:
				sum += ex[ea] if ea > 0 else 1.0   # (nothing above: full light)
			part += 1.0 / maxf(lai[cc], 1.0)
		shade[who[j]] = sum / (t1 - c0)
		sh[who[j]] = 1.0 if excl else part / (t1 - c0)
	max_outer = mo * 1.1 + 0.05                   # (+ growth until the next update)
	_cells = cells
	_who = who
	_where = where
	_own = own
	_rad = rad
	_top = top
	labove = lab
	total = tot
	dark = dk


## exp(-x) as a table (the shade of every crown cell: the light pass's costliest line):
## EXP_N steps over x in 0..EXP_MAX, each the value at its step's middle (off by 0.02% at most).
const EXP_N := 65536
const EXP_MAX := 24.0
var _exp := PackedFloat32Array()
var _start := PackedInt32Array()               # per plant (as listed): its first cell in _cells
var _cells := PackedInt32Array()               # the cells of the crowns, one plant after the other


func _fill_exp() -> void:
	_exp.resize(EXP_N)
	for i in EXP_N:
		_exp[i] = exp(-EXP_MAX * (i + 0.5) / EXP_N)


## Its leaves' light curve, one gene (lo: light_opt, their capacity). Per unit of leaf and
## of photo, at light L (sky x the leaves above):
##     energy in  = photo_rate x lo x L / (L + lo)     (response: L / (L + lo))
##     costs      = photo_cost x lo                    (and the other upkeep x lo)
##     damage     = light_damage x L² / lo             (damage: L² / lo)
## It saturates at photo_rate x lo, half of it at L = lo. Each light has its best leaf: with
## c = the costs x lo / (photo x photo_rate) per unit of lo, the best lo in light L is about
## L x (1/√c - 1) (= L at c 0.25); too much light for its leaves scorches them (damage:
## shade leaves in full sun), too little doesn't pay their costs (sun leaves in shade).
static func response(L: float, lo: float) -> float:
	return L / (L + maxf(lo, 1e-3)) if L > 0.0 else 0.0


static func damage(L: float, lo: float) -> float:
	return L * L / maxf(lo, 1e-3)


## Shade (0..1) at p for a body this tall (movers: they get the leaves above them).
func shade_at(p: Vector3, height: float) -> float:
	var o := cell_of(p) * B
	var acc := 0.0
	for b in range(layer_of(height) + 1, B):
		acc += dark[o + b]
	return exp(-acc)


## Light (0..1) reaching a seed this tall at p: every leaf at its height or above
## (the seed is under them, or among them).
func sprout_light(p: Vector3, height: float) -> float:
	var o := cell_of(p) * B
	var acc := 0.0
	for b in range(layer_of(height), B):
		acc += dark[o + b]
	return exp(-acc)


## A new plant's leaves, at once (in its cell): the next seeds see it before the next
## update() (which redoes the whole canopy).
func add_seedling(p: Vector3, bd: Vector4) -> void:
	var c := cell_of(p)
	var leaf := bd.z * bd.z * PI / (cell * cell)
	var wt := dens * maxf(bd.w - bd.y, 0.0) if by_depth else k
	lai[c * B + layer_of(bd.w)] += leaf
	if dark.size() == lai.size():
		dark[c * B + layer_of(bd.w)] += leaf * wt
	max_outer = maxf(max_outer, maxf(bd.x * 0.5, bd.z) * 1.1 + 0.05)
	total[c] += leaf * wt


## Darkness of cell c (every layer): the ground there gets exp(-this).
func canopy(c: int) -> float:
	return total[c]


## Shade at the ground of cell c (under every leaf).
func ground(c: int) -> float:
	return exp(-canopy(c))

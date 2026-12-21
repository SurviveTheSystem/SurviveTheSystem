class_name EvoLight
extends RefCounted
## Light under the canopy: a fine grid (x, z) where plants shade each other. A plant's
## shape: a core and a crown on top (body()); its height (layer) is its crown's top.
## Its leaves are its top (leaf_volume: they cost by its volume, work by its top area). The grid
## counts crowns: a crown puts one crown's worth on each cell it covers (a crown smaller than a
## cell: its fraction of the cell), in the height layer of its top (lai: layers rule light_layer
## thick), and its darkness there (dark): crown_darkness, every crown alike (1.5 lets 22% through).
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

const B := 64                                  # height layers per cell (layer_of)
const MAX_CROWN := 40.0                        # widest crown (m)

var cell := 1.0
var W := 1
var H := 1
var every := 8                                 # steps between two updates
var k := 1.5                                   # how dark one crown is (rule crown_darkness)
var lh := 1.0                                  # rule light_layer: each height layer's thickness (m)
var lme := 0.5                                 # rule leaf_mass_exp: body()
var excl := false                              # rule exclusion: crowns don't overlap, no sharing (share 1)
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


## Height layers, each `thick` m (rule light_layer): 0 to thick, thick to 2 thick, ... (the
## last, B - 1, takes the rest). Tops in the same layer share its light; lower ones get the
## shade of the crowns above. (+1 mm: a plant grown to a round height lands in the same layer
## on both engines)
static func layer_of(h: float, thick := 1.0) -> int:
	return clampi(int((h + 0.001) / maxf(thick, 0.01)), 0, B - 1)


func layer(h: float) -> int:
	return layer_of(h, lh)


## A plant's body: one upright cylinder, genes max_size = its height H (from the ground: no
## stem) and width = its width W. Its leaves are its top (what makes energy: its top area);
## its mass and its leaves' costs are its volume, H W² x leaf density. Leaf density
## (leaf_density): thin shade leaves weigh less, min(best light, 1)^lme (rule leaf_mass_exp;
## 0: all 1), blended by photo (photo 0.5 or more: all of it; an animal's body: 1). Growing,
## it keeps its proportions: at mass m every length is f = (m / adult mass)^(1/3) of the adult's.
static var GI_H := EvoRegistry.index_of("max_size")
static var GI_W := EvoRegistry.index_of("width")
static var GI_LO := EvoRegistry.index_of("light_opt")
static var GI_PH := EvoRegistry.index_of("photo")


## Mass per unit of volume (x H W²): min(best light, 1)^lme for a plant (photo 0.5 or
## more), 1 for an animal's body, blended between.
static func leaf_density(g: PackedFloat32Array, o: int, lme: float) -> float:
	if lme <= 0.0:
		return 1.0
	var b := minf(g[o + GI_PH] * 2.0, 1.0)
	return 1.0 - b * (1.0 - pow(clampf(g[o + GI_LO], 1e-4, 1.0), lme))


## A plant's solid parts (rules core_share, top_thickness; exclusion 0): its core, an upright
## cylinder in its centre from the ground to its top, core_share x its crown's width wide (at
## least size_step, the smallest width, at most its crown), and its top, the top_thickness m of its
## crown under its top, as wide as its crown. The rest of its crown is open (light shared or
## shaded, EvoLight.update). Two plants (bodies a, b, centres sqrt(d2) apart on the ground)
## hit when a solid part of one meets a solid part of the other: two upright cylinders meet
## when closer than their radii and their heights overlap (by more than 1 cm: a top ending
## where another begins doesn't). whole (rule exclusion 1): its
## whole crown is solid instead (crowns: crown against crown counts; growing, crowns may
## overlap). The same test on the GPU (evo_gpu_shader touches).
static func core_radius(r: float, cs: float, cm: float) -> float:
	return maxf(cs * r, minf(cm * 0.5, r)) if cs > 0.0 else 0.0


static func solid_hit(a: Vector4, b: Vector4, d2: float, whole: bool, crowns: bool,
		cs: float, cm: float, tt: float) -> bool:
	if whole:                                     # its crown and its stem under it
		var sa := a.x * 0.5
		var sb := b.x * 0.5
		if crowns and a.y < b.w and b.y < a.w and d2 < (a.z + b.z) * (a.z + b.z):
			return true                           # crown and crown
		if a.y > 0.0 and b.y > 0.0 and d2 < (sa + sb) * (sa + sb):
			return true                           # stem and stem
		if a.y > b.y and d2 < (sa + b.z) * (sa + b.z):
			return true                           # its stem into the other's crown
		return b.y > a.y and d2 < (a.z + sb) * (a.z + sb)   # its crown into the other's stem
	var ra := core_radius(a.z, cs, cm)
	var rb := core_radius(b.z, cs, cm)
	var ta := minf(tt, a.w)
	var tb := minf(tt, b.w)
	if ra > 0.0 and rb > 0.0 and d2 < (ra + rb) * (ra + rb):
		return true                               # core and core (both from the ground)
	if ra > 0.0 and tb > 0.0 and a.w > b.w - tb + 0.01 and d2 < (ra + b.z) * (ra + b.z):
		return true                               # its core up into the other's top
	if rb > 0.0 and ta > 0.0 and b.w > a.w - ta + 0.01 and d2 < (a.z + rb) * (a.z + rb):
		return true                               # the other's core up into its top
	if ta > 0.0 and tb > 0.0 and a.w - ta < b.w - 0.01 and b.w - tb < a.w - 0.01 and d2 < (a.z + b.z) * (a.z + b.z):
		return true                               # top and top
	return false


static func adult_mass(g: PackedFloat32Array, o: int, lme: float) -> float:
	var W := g[o + GI_W]
	return maxf(g[o + GI_H] * W * W * leaf_density(g, o, lme), 1e-6)


## The body at size s (cube root of its mass): (0, 0, its radius, its height). (x, y: what
## was a stem's width and height: none)
static func body(g: PackedFloat32Array, o: int, s: float, lme: float) -> Vector4:
	var W := g[o + GI_W]
	var H := g[o + GI_H]
	var f := s / pow(maxf(H * W * W * leaf_density(g, o, lme), 1e-6), 1.0 / 3.0)
	return Vector4(0.0, 0.0, f * 0.5 * W, f * H)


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


## Its leaves (bd: body()): x = its volume (top area x height: what they cost), y = the area
## that works: its top area + side x its side area (π width x height; rule side_light), in the
## light that reaches its top.
static func leaf_volume(bd: Vector4, side: float) -> Vector2:
	var A := PI * bd.z * bd.z
	var h := maxf(bd.w - bd.y, 0.0)
	return Vector2(A * h, A + side * 2.0 * PI * bd.z * h)


## Its crown's top area (π r², its footprint: what it shades, where it gets light).
static func leaf_area(r: float) -> float:
	return PI * r * r


## Mass that costs upkeep: all of it for an animal. A plant pays none: its leaves cost by
## their volume (rule photo_cost and the other leaf costs) and its shape (EvoCosts.shape_cost). Blended by photo (half or more: all plant).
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
		var bd := body(gen, i * G, size[i], lme)
		bodies[i] = bd
		if tier[i] == 0:
			mo = maxf(mo, maxf(bd.x * 0.5, bd.z))
		var b := layer(bd.w)
		var cx := clampi(int(q.x * inv), 0, W - 1)
		var cz := clampi(int(q.z * inv), 0, H - 1)
		var o := (cx + W * cz) * B + b
		var dd := 2.0 * bd.z
		var leaf := dd * dd * leaf_per
		var wt := k                               # its darkness per crown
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


## Its leaves' light curve, one gene (lo: light_opt, their best light). Per unit of leaf and
## of photo, at light L (sky x the leaves above), x = L / lo, k = rule light_falloff:
##     energy in  = photo_rate x lo x 0.5 x x x exp((1 - x^k) / k)   (response)
##     costs      = photo_cost x lo^leaf_cost_exp      (and the other leaf upkeep)
## It peaks exactly at L = lo (photo_rate x lo / 2), and falls on both sides: too little light
## for its leaves, or too much (shade leaves in full sun), the faster the higher k.
static func response(L: float, lo: float, k: float) -> float:
	if L <= 0.0:
		return 0.0
	var x := L / maxf(lo, 1e-3)
	k = maxf(k, 0.05)
	return 0.5 * x * exp((1.0 - pow(x, k)) / k)


## Shade (0..1) at p for a body this tall (movers: they get the leaves above them).
func shade_at(p: Vector3, height: float) -> float:
	var o := cell_of(p) * B
	var acc := 0.0
	for b in range(layer(height) + 1, B):
		acc += dark[o + b]
	return exp(-acc)


## Light (0..1) reaching a seed this tall at p: every leaf at its height or above
## (the seed is under them, or among them).
func sprout_light(p: Vector3, height: float) -> float:
	var o := cell_of(p) * B
	var acc := 0.0
	for b in range(layer(height), B):
		acc += dark[o + b]
	return exp(-acc)


## A new plant's leaves, at once (in its cell): the next seeds see it before the next
## update() (which redoes the whole canopy).
func add_seedling(p: Vector3, bd: Vector4) -> void:
	var c := cell_of(p)
	var leaf := bd.z * bd.z * PI / (cell * cell)
	var wt := k
	lai[c * B + layer(bd.w)] += leaf
	if dark.size() == lai.size():
		dark[c * B + layer(bd.w)] += leaf * wt
	max_outer = maxf(max_outer, maxf(bd.x * 0.5, bd.z) * 1.1 + 0.05)
	total[c] += leaf * wt


## Darkness of cell c (every layer): the ground there gets exp(-this).
func canopy(c: int) -> float:
	return total[c]


## Shade at the ground of cell c (under every leaf).
func ground(c: int) -> float:
	return exp(-canopy(c))

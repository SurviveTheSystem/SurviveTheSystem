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
## A plant only sprouts where the light that reaches it (sprout_light()) is near its best
## (rule germ_window, EvoWorld.light_ok).
## The shade (0..1) is written per plant to pop.light; the light it actually gets is
## sky light (EvoSoil.light, day / night) x shade.
## A plant under a taller crown lives on: little light, little energy, it grows slowly or
## starves, and grows up when the crown above it goes (a waiting sapling). Everything that
## photosynthesizes is in
## the canopy (casts shade, gets shaded), moving or not: a mover that lives on light
## competes for it like a plant. Rebuilt every `every` steps (plants grow slowly).

const B := 64                                  # most height layers per cell
const TALLEST := 40.0                          # the tallest plant (gene max_size's max): layers up to it
const MAX_CROWN := 40.0                        # widest crown (m)

var cell := 1.0
var W := 1
var H := 1
var nb := 21                                   # height layers in use: layers_for(lh) (setup, set_layers)
var every := 8                                 # steps between two canopies (each built over that many steps)
var k := 1.5                                   # how dark one crown is (rule crown_darkness)
var lh := 2.0                                  # rule light_layer: each height layer's thickness (m)
var lme := 0.5                                 # rule leaf_mass_exp: body()
var excl := false                              # rule exclusion: crowns don't overlap, no sharing (share 1)
var max_outer := 0.0                           # the widest plant's radius (core or crown), m
var bodies := PackedVector4Array()             # per slot: its body (body()), kept by update() and EvoWorld
# THE CANOPY (what plants and seeds see now): per cell, nb layers
var lai := PackedFloat32Array()                # nb per cell: LAI of each layer (crowns: their share of the layer)
var dark := PackedFloat32Array()               # nb per cell: the darkness of each layer (light under it: x exp(-this))
var total := PackedFloat32Array()              # per cell: darkness, every layer (the overlay; ground light exp(-this))
var labove := PackedFloat32Array()             # nb per cell: darkness of the layers above that one
## THE NEXT CANOPY, built over the steps of a cycle (part()): an `every`-th of the plants
## each step, while the plants of the canopy get their shade from it, an `every`-th each
## step. At the cycle's end the two swap. Cells with leaves are listed (tc), so a canopy is
## cleared and summed over those only (not the whole world: big worlds, few plants).
var _top := PackedInt32Array()                 # per cell: its highest layer with leaves (-1: none)
var _tc := PackedInt32Array()                  # cells with leaves
var _ntc := 0
var _all := false                              # every cell may hold leaves (cleared whole)
var _lai2 := PackedFloat32Array()
var _dark2 := PackedFloat32Array()
var _tot2 := PackedFloat32Array()
var _lab2 := PackedFloat32Array()
var _top2 := PackedInt32Array()
var _tc2 := PackedInt32Array()
var _ntc2 := 0
var _all2 := false
var _mo2 := 0.0                                # the next canopy's widest plant
# Its plants (the canopy's: shaded over the cycle; 2: the next one's, being listed)
var _who := PackedInt32Array()                 # slot
var _where := PackedInt32Array()               # its centre cell x nb + layer
var _rad := PackedFloat32Array()               # crown radius, in cells (0: within its cell)
var _start := PackedInt32Array()               # its first cell in _cells
var _cells := PackedInt32Array()               # the cells of the crowns, one plant after the other
var _n := 0
var _nc := 0
var _t0 := 0                                   # its plants were born at this tick or before
var _who2 := PackedInt32Array()
var _where2 := PackedInt32Array()
var _rad2 := PackedFloat32Array()
var _start2 := PackedInt32Array()
var _cells2 := PackedInt32Array()
var _n2 := 0
var _nc2 := 0
var _ph := 0                                   # step in the cycle (0: the next canopy started)
var _len := 8                                  # the cycle's length (every, when it started)
var _cnt := 0                                  # slots at the cycle's start
var _cyc := 0                                  # tick at the cycle's start (born then or after: added at birth)
var built := false                             # a canopy was made (else: the next part() makes it whole)


func setup(world_size: Vector2, cell_size: float) -> void:
	cell = cell_size
	W = maxi(int(ceil(world_size.x / cell)), 1)
	H = maxi(int(ceil(world_size.y / cell)), 1)
	nb = layers_for(lh)
	_alloc()


## Rule light_layer: layers this thick, as many as reach TALLEST. A new count: new grids.
func set_layers(thick: float) -> void:
	lh = thick
	if layers_for(thick) != nb:
		nb = layers_for(thick)
		_alloc()


func _alloc() -> void:
	for a in [lai, dark, labove, _lai2, _dark2, _lab2]:
		a.resize(W * H * nb)
		a.fill(0.0)
	for a in [total, _tot2]:
		a.resize(W * H)
		a.fill(0.0)
	_tc.resize(W * H)
	_tc2.resize(W * H)
	for a in [_top, _top2]:
		a.resize(W * H)
		a.fill(-1)
	_ntc = 0
	_ntc2 = 0
	_all = false
	_all2 = false
	_n = 0
	_ph = 0
	built = false


## After the grids were written from outside (the GPU's, pulled back): the next part()
## builds the canopy whole, and both are cleared whole first.
func restart() -> void:
	_all = true
	_all2 = true
	_n = 0
	_ph = 0
	built = false


func cell_of(p: Vector3) -> int:
	return clampi(int(p.x / cell), 0, W - 1) + W * clampi(int(p.z / cell), 0, H - 1)


## Height layers in use for layers this thick: up to TALLEST (1 m: 41), B at most.
static func layers_for(thick: float) -> int:
	return clampi(int((TALLEST + 0.001) / maxf(thick, 0.01)) + 1, 1, B)


## Height layers, each `thick` m (rule light_layer): 0 to thick, thick to 2 thick, ... (the
## last, layers_for(thick) - 1, takes the rest). Tops in the same layer share its light; lower
## ones get the shade of the crowns above. (+1 mm: a plant grown to a round height lands in
## the same layer on both engines)
static func layer_of(h: float, thick := 2.0) -> int:
	return clampi(int((h + 0.001) / maxf(thick, 0.01)), 0, layers_for(thick) - 1)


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


## The whole canopy at once (a new world, a loaded one, grids changed): every plant
## listed, the canopy swapped in, every plant's shade (pop.light, pop.share).
func update(pop: EvoPopulation, darkness: float, tick := 0) -> void:
	k = darkness
	_begin(pop, tick + 1)
	_add(pop, 0, pop.count, 1 << 62)
	_finish(tick)
	_shade(pop, 0, _n)
	_ph = 0


## One step of the canopy's cycle (every step): an `every`-th of the plants into the next
## canopy, an `every`-th of the canopy's plants shaded. Returns true when a new canopy came
## in (its shares: EvoWorld's rule exclusion). every 1: the whole canopy, every step.
func part(pop: EvoPopulation, darkness: float, tick: int) -> bool:
	k = darkness
	if not built or maxi(every, 1) == 1:
		update(pop, darkness, tick - 1)
		return true
	if _ph == 0:
		_begin(pop, tick)
	var a := _cnt * _ph / _len
	var b := pop.count if _ph == _len - 1 else _cnt * (_ph + 1) / _len
	_add(pop, a, b, _cyc)
	_shade(pop, _n * _ph / _len, _n * (_ph + 1) / _len)
	_ph += 1
	if _ph < _len:
		return false
	_ph = 0
	_finish(_cyc - 1)
	return true


## The next canopy starts: cleared, no plants (born from `tick` on: added at birth).
func _begin(pop: EvoPopulation, tick: int) -> void:
	_len = maxi(every, 1)
	_cnt = pop.count
	_cyc = tick
	if _all2:
		_lai2.fill(0.0)
		_dark2.fill(0.0)
		_tot2.fill(0.0)
		_top2.fill(-1)
	else:
		for t in _ntc2:
			var c := _tc2[t]
			for o in range(c * nb, c * nb + _top2[c] + 1):
				_lai2[o] = 0.0
				_dark2[o] = 0.0
			_tot2[c] = 0.0
			_top2[c] = -1
	_all2 = false
	_ntc2 = 0
	_n2 = 0
	_nc2 = 0
	_mo2 = 0.0
	if _who2.size() < pop.capacity:
		_who2.resize(pop.capacity)
		_where2.resize(pop.capacity)
		_rad2.resize(pop.capacity)
		_start2.resize(pop.capacity)
	if bodies.size() < pop.capacity:
		bodies.resize(pop.capacity)
	if _tc2.size() < W * H:
		_tc2.resize(W * H)


## Plants in slots i0..i1 (alive, in the canopy, born before tick `born_before`) into the
## next canopy: their crowns (one crown's worth on each cell whose centre they cover; within
## about one cell: all in it), listed for their shade.
func _add(pop: EvoPopulation, i0: int, i1: int, born_before: int) -> void:
	var state := pop.state
	var tier := pop.tier
	var born := pop.born
	var pos := pop.pos
	var size := pop.size
	var gen := pop.genome
	var G := pop.genes
	var photo_i := EvoRegistry.index_of("photo")
	var inv := 1.0 / cell
	var leaf_per := PI * 0.25 * inv * inv          # x crown width²: its crowns per cell (disc / cell)
	# (taken over, the members emptied meanwhile: a packed array written through a second
	# name is copied whole first)
	var lai2 := _lai2
	_lai2 = PackedFloat32Array()
	var dk := _dark2
	_dark2 = PackedFloat32Array()
	var tot := _tot2
	_tot2 = PackedFloat32Array()
	var top := _top2
	_top2 = PackedInt32Array()
	var tc := _tc2
	_tc2 = PackedInt32Array()
	var ntc := _ntc2
	var who := _who2
	_who2 = PackedInt32Array()
	var where := _where2
	_where2 = PackedInt32Array()
	var rad := _rad2
	_rad2 = PackedFloat32Array()
	var start := _start2
	_start2 = PackedInt32Array()
	var cells := _cells2
	_cells2 = PackedInt32Array()
	var n := _n2
	var nc := _nc2
	var mo := _mo2
	var L := nb
	if bodies.size() < pop.capacity:
		bodies.resize(pop.capacity)
	if who.size() < pop.capacity:
		who.resize(pop.capacity)
		where.resize(pop.capacity)
		rad.resize(pop.capacity)
		start.resize(pop.capacity)
	for i in range(i0, mini(i1, pop.count)):
		if state[i] != EvoPopulation.ALIVE or tier[i] == 2 or (tier[i] != 0 and gen[i * G + photo_i] <= 0.05):
			continue                              # (movers: only those living on light; seeds: none)
		if born[i] >= born_before:
			continue                              # (born this cycle: in by add_seedling)
		var q := pos[i]
		var bd := body(gen, i * G, size[i], lme)
		bodies[i] = bd
		if tier[i] == 0:
			mo = maxf(mo, maxf(bd.x * 0.5, bd.z))
		var b := layer(bd.w)
		var cx := clampi(int(q.x * inv), 0, W - 1)
		var cz := clampi(int(q.z * inv), 0, H - 1)
		var o := (cx + W * cz) * L + b
		var dd := 2.0 * bd.z
		var leaf := dd * dd * leaf_per
		var wt := k                               # its darkness per crown
		var r := 0.5 * dd * inv                   # crown radius, in cells
		if r <= 0.5:                              # within about one cell: all in it
			var c := cx + W * cz
			lai2[o] += leaf
			dk[o] += leaf * wt
			tot[c] += leaf * wt
			if top[c] < 0:
				tc[ntc] = c
				ntc += 1
			top[c] = maxi(top[c], b)
			start[n] = nc                         # (no cells listed: its own only)
			r = 0.0
		else:                                     # over the cells whose centre it covers
			# (found once, kept in `cells` for the shade; per row of the crown only the
			# cells within reach of the circle are tested)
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
			var per := minf(leaf / m, 1.0)        # (one crown per cell at most: its cells
												  # are those whose centre it covers, a bit fewer than its area)
			for t in range(first, nc):
				var cc := cells[t]
				lai2[cc * L + b] += per
				dk[cc * L + b] += per * wt
				tot[cc] += per * wt
				if top[cc] < 0:
					tc[ntc] = cc
					ntc += 1
				top[cc] = maxi(top[cc], b)
			start[n] = first
		rad[n] = r
		who[n] = i
		where[n] = o
		n += 1
	_lai2 = lai2
	_dark2 = dk
	_tot2 = tot
	_top2 = top
	_tc2 = tc
	_ntc2 = ntc
	_who2 = who
	_where2 = where
	_rad2 = rad
	_start2 = start
	_cells2 = cells
	_n2 = n
	_nc2 = nc
	_mo2 = mo


## The next canopy is done: per cell and layer, the darkness of the layers above it (cells
## with leaves only); then it becomes the canopy (its plants born at tick t0 or before).
func _finish(t0: int) -> void:
	var L := nb
	var top := _top2
	var dk := _dark2
	var lab := _lab2
	_lab2 = PackedFloat32Array()                  # (taken over: see _add)
	var tc := _tc2
	var cs := range(W * H) if _all2 else range(_ntc2)
	for t in cs:
		var c: int = t if _all2 else tc[t]
		var tb := top[c]
		var acc := 0.0
		var oc := c * L
		for b in range(tb, -1, -1):               # (nothing above its highest leaves)
			lab[oc + b] = acc
			acc += dk[oc + b]
	_lab2 = lab
	var sw: Variant
	sw = lai; lai = _lai2; _lai2 = sw
	sw = dark; dark = _dark2; _dark2 = sw
	sw = total; total = _tot2; _tot2 = sw
	sw = labove; labove = _lab2; _lab2 = sw
	sw = _top; _top = _top2; _top2 = sw
	sw = _tc; _tc = _tc2; _tc2 = sw
	var ni := _ntc; _ntc = _ntc2; _ntc2 = ni
	var ab := _all; _all = _all2; _all2 = ab
	sw = _who; _who = _who2; _who2 = sw
	sw = _where; _where = _where2; _where2 = sw
	sw = _rad; _rad = _rad2; _rad2 = sw
	sw = _start; _start = _start2; _start2 = sw
	sw = _cells; _cells = _cells2; _cells2 = sw
	_n = _n2
	_nc = _nc2
	_t0 = t0
	max_outer = _mo2 * 1.1 + 0.05                 # (+ growth until the next canopy)
	built = true


## The canopy's plants j0..j1 (as listed): in each cell of its crown, the light reaching
## its layer there (what the crowns above let through), and its share of what its layer
## makes there: 1 / the number of crowns in it (its own too; side by side, less than one
## crown's worth: 1). Its shade and its share are the averages over its crown. (A plant
## dead since, or its slot taken by a newer one: skipped.)
func _shade(pop: EvoPopulation, j0: int, j1: int) -> void:
	var ek := EXP_N / EXP_MAX                     # exp(-x) = _exp[int(x * ek)] (table below)
	if _exp.is_empty():
		_fill_exp()
	var ex := _exp
	var lab := labove
	var la := lai
	var cells := _cells
	var L := nb
	var shade := pop.light
	var sh := pop.share
	var state := pop.state
	var born := pop.born
	for j in range(j0, j1):
		var i := _who[j]
		if state[i] != EvoPopulation.ALIVE or born[i] > _t0:
			continue
		var o := _where[j]
		var r := _rad[j]
		var b := o % L
		var sum := 0.0
		var part := 0.0
		var c0 := _start[j]
		var t1 := (_start[j + 1] if j + 1 < _n else _nc) if r > 0.0 else c0 + 1
		for t in range(c0, t1):
			var cc := (cells[t] * L + b) if r > 0.0 else o
			var ea := int(lab[cc] * ek)
			if ea < EXP_N:
				sum += ex[ea] if ea > 0 else 1.0   # (nothing above: full light)
			part += 1.0 / maxf(la[cc], 1.0)
		shade[i] = sum / (t1 - c0)
		sh[i] = 1.0 if excl else part / (t1 - c0)


## exp(-x) as a table (the shade of every crown cell: the light pass's costliest line):
## EXP_N steps over x in 0..EXP_MAX, each the value at its step's middle (off by 0.02% at most).
const EXP_N := 65536
const EXP_MAX := 24.0
var _exp := PackedFloat32Array()


func _fill_exp() -> void:
	_exp.resize(EXP_N)
	for i in EXP_N:
		_exp[i] = exp(-EXP_MAX * (i + 0.5) / EXP_N)


## Its leaves' light curve: a Gaussian on the log of light (half its best light and twice it
## count the same; no light: nothing). Per unit of leaf and of photo, at light L (sky x the
## leaves above), lo = gene light_opt, s = gene specialisation:
##     energy in  = photo_rate x lo x s x exp(-(ln(L / lo) / width)² / 2)     (response)
##     width      = SPREAD / s
##     costs      = photo_cost x lo^leaf_cost_exp      (and the other leaf upkeep)
## It peaks at L = lo, s high: a specialist (s 1) makes the most there and little elsewhere, a
## generalist less, but in more lights. (0.52: s 0.5 is close to the curve used before.)
const SPREAD := 0.52


static func response(L: float, lo: float, s: float) -> float:
	if L <= 0.0:
		return 0.0
	var z := log(L / maxf(lo, 1e-3)) * s / SPREAD
	return s * exp(-0.5 * z * z)


## How far from its best light a plant sprouts (x or /): rule germ_window at specialisation
## 0.5, wider for generalists, narrower for specialists (as its curve: always down to the same
## share of its peak).
static func germ_factor(s: float, germ_window: float) -> float:
	return pow(maxf(germ_window, 1.0), 0.5 / maxf(s, 1e-3))


## Shade (0..1) at p for a body this tall (movers: they get the leaves above them).
func shade_at(p: Vector3, height: float) -> float:
	var o := cell_of(p) * nb
	var acc := 0.0
	for b in range(layer(height) + 1, nb):
		acc += dark[o + b]
	return exp(-acc)


## Light (0..1) reaching a seed this tall at p: every leaf at its height or above
## (the seed is under them, or among them).
func sprout_light(p: Vector3, height: float) -> float:
	var o := cell_of(p) * nb
	var acc := 0.0
	for b in range(layer(height), nb):
		acc += dark[o + b]
	return exp(-acc)


## A new plant's leaves, at once (in its cell): the next seeds see it before the next
## canopy, and the next canopy has it (it was born after that canopy's plants were chosen).
func add_seedling(p: Vector3, bd: Vector4) -> void:
	var c := cell_of(p)
	var leaf := bd.z * bd.z * PI / (cell * cell)
	var o := c * nb + layer(bd.w)
	lai[o] += leaf
	dark[o] += leaf * k
	total[c] += leaf * k
	if not _all:
		if _top[c] < 0:
			_tc[_ntc] = c
			_ntc += 1
		_top[c] = maxi(_top[c], layer(bd.w))
	if built and _ph > 0:                         # (a cycle under way: the next canopy too)
		_lai2[o] += leaf
		_dark2[o] += leaf * k
		_tot2[c] += leaf * k
		if not _all2:
			if _top2[c] < 0:
				_tc2[_ntc2] = c
				_ntc2 += 1
			_top2[c] = maxi(_top2[c], layer(bd.w))
		_mo2 = maxf(_mo2, maxf(bd.x * 0.5, bd.z))
	max_outer = maxf(max_outer, maxf(bd.x * 0.5, bd.z) * 1.1 + 0.05)


## Darkness of cell c (every layer): the ground there gets exp(-this).
func canopy(c: int) -> float:
	return total[c]


## Shade at the ground of cell c (under every leaf).
func ground(c: int) -> float:
	return exp(-canopy(c))

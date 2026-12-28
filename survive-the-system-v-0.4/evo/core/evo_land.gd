extends RefCounted
## A terrain made by hand (the terrain editor): a height and a material per point of a square
## grid, and a sea level. Saved in user://terrains/<name>.terrain. A world can carry one
## (EvoWorld.land): it is drawn under its life. Its edges meet, as the world's do.
## Its materials are made of a planet's compounds (EvoChemistry, use_chemistry): life uses the
## planet's USED most common elements, as α, β, γ, δ. No chemistry: equal parts of each.
## It is stretched over whatever it is laid on (`span`, m): heights stay as they are.

const DIR := "user://terrains"
const VERSION := 1
const N := 256                                 # points per side
const LOWEST := -30.0
const HIGHEST := 100.0
const CREST := 15.0
enum { SOIL, RICH, SAND, ROCK, WATER, ICE }
## name, colour, how much of it roots can take (x the world's own soil: EvoWorld.lay_soil), at first
const KINDS := [
	["Soil", Color(0.36, 0.27, 0.18), 1.0],
	["Rich soil", Color(0.17, 0.12, 0.08), 2.0],
	["Sand", Color(0.78, 0.68, 0.46), 0.25],
	["Rock", Color(0.47, 0.47, 0.49), 0.0],
	["Water", Color(0.1, 0.33, 0.55), 0.0],
	["Ice", Color(0.82, 0.91, 0.97), 0.0],
]

const USED := 4                                # elements life uses (EvoRegistry.ELEMENTS)

static var chosen: RefCounted = null           # from the editor to the main scene

var name := ""
var size := 200.0                              # side (m)
var heights := PackedFloat32Array()            # m, N x N, point (x, z) at x + N z
var kinds := PackedByteArray()
var has_sea := true
var sea := -1.0                                # everything lower is under water (m)

var amounts := PackedFloat32Array()            # per material (KINDS' third at first)
var mixes := PackedFloat32Array()              # per material: part of each used element (USED each; the rest: unused ones)
## The chemistry it is made of ({}: none): name (its preset; older terrains: only a seed), temperature, used and unused ([name, share]), made_of (per material)
var chem := {}

var _height_tex: ImageTexture = null
var _kind_tex: ImageTexture = null


func _init() -> void:
	heights.resize(N * N)
	kinds.resize(N * N)
	for k in KINDS:
		amounts.append(k[2])
	no_chemistry()


# --- What its materials are made of -----------------------------------------------------------

func no_chemistry() -> void:
	chem = {}
	mixes.resize(KINDS.size() * USED)
	mixes.fill(1.0 / USED)


## Materials from chemistry c (one fit for life), at its temperature:
##   soil, rich soil   all the planet has, ground and mixed: rock, liquid and air
##   rock              its solids, each by its share
##   sand              the solid that resists most (melts last)
##   water, ice        its main liquid
func use_chemistry(c: RefCounted) -> void:
	var order := range(c.elements.size())
	order.sort_custom(func(a, b): return c.elements[a].share > c.elements[b].share)
	var solids := {}
	var sand := -1
	var water := -1
	for i in c.compounds.size():
		var x: Dictionary = c.compounds[i]
		if x.share <= 0.001:
			continue
		var st: int = c.state(x, c.temperature)
		if st == 0:
			solids[i] = x.share
			if sand < 0 or x.melts > c.compounds[sand].melts:
				sand = i
		elif st == 1 and (water < 0 or x.share > c.compounds[water].share):
			water = i
	var all := {}
	for i in c.compounds.size():
		all[i] = c.compounds[i].share
	var of := [all, all, {sand: 1.0} if sand >= 0 else {}, solids,
			{water: 1.0} if water >= 0 else {}, {water: 1.0} if water >= 0 else {}]
	mixes.fill(0.0)
	var made := []
	for k in KINDS.size():
		var sum := 0.0
		for i in of[k]:
			sum += of[k][i]
		for i in of[k]:
			var x: Dictionary = c.compounds[i]
			for e in USED:
				mixes[k * USED + e] += of[k][i] / sum * x.n[order[e]] / x.atoms.size()
		var names: Array = of[k].keys()
		names.sort_custom(func(a, b): return of[k][a] > of[k][b])
		made.append(", ".join(names.slice(0, 3).map(func(i): return c.compounds[i].name))
				+ ("…" if names.size() > 3 else "") if k > RICH else "rock, liquid and air")
	var parts := order.map(func(e): return [c.elements[e].name, c.elements[e].share])
	chem = {"name": c.label, "seed": c.seed_value, "temperature": c.temperature, "used": parts.slice(0, USED),
			"unused": parts.slice(USED), "made_of": made}


func chem_name() -> String:
	var n := String(chem.get("name", ""))
	return n if n != "" else "Seed %d (older terrain)" % chem.seed


## What material k gives the soil: per used element, x the rule soil_per_cell.
func holds(k: int, e: int) -> float:
	return amounts[k] * mixes[k * USED + e] * USED


## "α (C)" ...: the names of the elements life uses ([]: no chemistry, the usual ones).
func element_names() -> Array:
	return range(USED).map(func(e): return "%s (%s)" % ["αβγδ"[e], chem.used[e][0]]) if not chem.is_empty() else []



## The ground's height at (x, z), the terrain laid over `span` m.
func height_at(x: float, z: float, span: Vector2) -> float:
	return _height(heights, x, z, span)


static func _height(h: PackedFloat32Array, x: float, z: float, span: Vector2) -> float:
	var u := fposmod(x / span.x, 1.0) * N
	var v := fposmod(z / span.y, 1.0) * N
	var a := int(u)
	var b := int(v)
	u -= a
	v -= b
	a %= N
	b = (b % N) * N
	var a2 := (a + 1) % N
	var b2 := (b + N) % (N * N)
	return lerpf(lerpf(h[a + b], h[a2 + b], u), lerpf(h[a + b2], h[a2 + b2], u), v)


## The nearest point to (x, z).
func point_at(x: float, z: float, span: Vector2) -> int:
	return posmod(roundi(x / span.x * N), N) + N * posmod(roundi(z / span.y * N), N)


func wet(k: int) -> bool:
	return kinds[k] == WATER or (has_sea and heights[k] < sea)


func top() -> float:
	var t := -INF
	for v in heights:
		t = maxf(t, v)
	return t


func bottom() -> float:
	var t := INF
	for v in heights:
		t = minf(t, v)
	return t


## Where a ray meets the ground: [met, the point (not met: where it passed closest), the crests
## it passed less than CREST m above on its way, nearest first].
## `on`: other heights to look at (the editor: those before the stroke).
func hit(from: Vector3, dir: Vector3, span: Vector2, on := PackedFloat32Array()) -> Array:
	var h := heights if on.is_empty() else on
	var least := minf(span.x, span.y) / N * 0.5
	var t := 0.0
	if from.y > HIGHEST:                          # (nothing above that)
		if dir.y >= 0.0:
			return [false, from, []]
		t = (HIGHEST - from.y) / dir.y
	var last := t
	var near := INF
	var closest := from
	var crests := []
	var gap0 := INF                               # the last step's gap, and whether it was shrinking
	var falling := false
	var before := from
	for k in 4000:
		var p := from + dir * t
		var gap := p.y - _height(h, p.x, p.z, span)
		if gap <= 0.0:
			for j in 16:
				var m := (last + t) * 0.5
				p = from + dir * m
				if p.y > _height(h, p.x, p.z, span):
					last = m
				else:
					t = m
			p = from + dir * t
			p.y = _height(h, p.x, p.z, span)
			return [true, p, crests]
		if gap > gap0 and falling and gap0 < CREST and crests.size() < 6:
			crests.append(before)
		falling = gap < gap0
		gap0 = gap
		before = p
		if gap < near:
			near = gap
			closest = p
		if t > 10000.0 or (dir.y >= 0.0 and p.y > HIGHEST):
			break
		last = t
		t += clampf(gap * 0.4, least, 40.0)
	return [false, closest, crests]


# --- On the graphics card -------------------------------------------------------------------

func height_tex() -> ImageTexture:
	if _height_tex == null:
		refresh()
	return _height_tex


func kind_tex() -> ImageTexture:
	if _kind_tex == null:
		refresh()
	return _kind_tex


## After a change of heights or kinds.
func refresh() -> void:
	var a := Image.create_from_data(N, N, false, Image.FORMAT_RF, heights.to_byte_array())
	var b := Image.create_from_data(N, N, false, Image.FORMAT_R8, kinds)
	if _height_tex == null:
		_height_tex = ImageTexture.create_from_image(a)
		_kind_tex = ImageTexture.create_from_image(b)
	else:
		_height_tex.update(a)
		_kind_tex.update(b)


# --- Files ----------------------------------------------------------------------------------

## (Copies: a packed array handed over is shared, its later changes too.)
func to_dict() -> Dictionary:
	return {"version": VERSION, "name": name, "size": size, "n": N, "heights": heights.duplicate(),
			"kinds": kinds.duplicate(), "has_sea": has_sea, "sea": sea,
			"amounts": amounts.duplicate(), "mixes": mixes.duplicate(), "chem": chem.duplicate(true)}


## Fills this terrain from to_dict() data. Returns "" or what is wrong with it.
func from_dict(d: Variant) -> String:
	if not d is Dictionary or int(d.get("version", 0)) != VERSION or int(d.get("n", 0)) != N:
		return "not a terrain file (or another version)"
	var h = d.get("heights")
	var k = d.get("kinds")
	if not h is PackedFloat32Array or not k is PackedByteArray or h.size() != N * N or k.size() != N * N:
		return "this terrain file is damaged"
	for v: int in k:
		if v >= KINDS.size():
			return "this terrain has a material this version doesn't know"
	name = String(d.get("name", ""))
	size = float(d.get("size", 200.0))
	heights = h.duplicate()
	kinds = k.duplicate()
	has_sea = bool(d.get("has_sea", true))
	sea = float(d.get("sea", -1.0))
	no_chemistry()                                # (files from before: equal parts)
	var am = d.get("amounts")
	var mi = d.get("mixes")
	if am is PackedFloat32Array and mi is PackedFloat32Array and am.size() == KINDS.size() \
			and mi.size() == KINDS.size() * USED:
		amounts = am.duplicate()
		mixes = mi.duplicate()
		chem = d.get("chem", {}).duplicate(true)
	if _height_tex != null:
		refresh()
	return ""


static func names() -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(DIR)
	if da == null:
		return out
	for f in da.get_files():
		if f.ends_with(".terrain"):
			out.append(f.get_basename())
	out.sort()
	return out


## The name as its file will have it ("" if nothing is left of it).
static func clean(n: String) -> String:
	return n.strip_edges().validate_filename()


static func path_of(n: String) -> String:
	return "%s/%s.terrain" % [DIR, clean(n)]


static func remove(n: String) -> void:
	DirAccess.remove_absolute(path_of(n))


## Saves it under its name. Returns "" or what went wrong.
func save() -> String:
	name = clean(name)
	if name == "":
		return "give it a name first"
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open(path_of(name), FileAccess.WRITE)
	if f == null:
		return "can't write " + path_of(name)
	f.store_var(to_dict())
	f.close()
	return ""


func open(n: String) -> String:
	var f := FileAccess.open(path_of(n), FileAccess.READ)
	if f == null:
		return "can't open " + path_of(n)
	var d = f.get_var()
	f.close()
	var e := from_dict(d)
	if e == "":
		name = clean(n)                           # (a file copied or renamed: its new name)
	return e

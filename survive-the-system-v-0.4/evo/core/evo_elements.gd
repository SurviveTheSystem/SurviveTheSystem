class_name EvoElements
## Sets of elements for a chemistry (EvoChemistry.from_elements): built-in ones, and any found in
## user://chemistries/<name>.json.
## The planet, terrain and terrain editor screens choose from them too.

const Chem := preload("res://evo/core/evo_chemistry.gd")
const DIR := "user://chemistries"
const VERSION := 1
## property, least, most (share: part of all atoms)
const LIMITS := {"weight": [1.0, 250.0], "bonds": [1, 4], "pull": [0.5, 4.0], "strength": [20.0, 1000.0], "share": [0.0, 1.0]}
## Real weights, usual number of bonds, and pulls (Pauling's scale; nitrogen's is 3.04, a bit
## more here, or the air would burn by itself). Strengths: hydrogen, carbon and silicon as measured;
## oxygen, nitrogen and iron so that O2, N2 and solid iron are as strong as the real ones (this chemistry
## makes a double or triple bond only 2 or 3 times a single one: their real single bonds, 146
## and 167, would make far too weak an air).
const REAL := [["H", 1.0, 1, 2.2, 436.0], ["C", 12.0, 4, 2.55, 346.0], ["N", 14.0, 3, 3.2, 295.0],
		["O", 16.0, 2, 3.44, 239.0], ["Si", 28.1, 4, 1.9, 222.0], ["Fe", 55.8, 3, 1.83, 275.0]]
## Shares of H, C, N, O, Si, Fe.
##   Earth      its crust, sea and air; oxygen without what other metals hold; the air and
##              carbon much more than the real ones (0.05 % of all), or they'd be too rare to count
##   Earth's cloud   for the planet screen: planets keep little of a cloud's gas (EvoPlanet.TRACE),
##              so one with much more carbon, nitrogen and water than Earth makes planets like it
##   Universe   the Sun's, without helium (it makes no bond)
const BUILT_IN := {
	"Earth": [0.15, 0.003, 0.012, 0.552, 0.21, 0.03],
	"Earth's cloud": [0.13, 0.07, 0.20, 0.52, 0.10, 0.02],
	"Universe": [0.99895, 0.00030, 0.00008, 0.00060, 0.00004, 0.00003],
}

static var current := "Earth"                  # the preset chosen, the same on every screen


## The chemistry of a preset; null if it can't be read. (A fifth of a second: on a thread if it can be.)
static func chemistry(n: String) -> RefCounted:
	var list := open(n)
	if list.is_empty():
		return null
	var c := Chem.from_elements(list)
	c.label = n
	return c


## A list of all presets, the current one picked; `then` is called when another (or the same) is.
static func picker(b: OptionButton, then: Callable) -> void:
	b.allow_reselect = true
	b.tooltip_text = "What the planet is made of: a set of elements"
	for n in BUILT_IN.keys() + Array(names()):
		b.add_item(n)
	show_in(b, current)
	b.item_selected.connect(func(k):
		current = b.get_item_text(k)
		then.call())


## Picks preset n in the list, without calling anything (nothing picked: it isn't there).
static func show_in(b: OptionButton, n: String) -> void:
	b.select(-1)
	for k in b.item_count:
		if b.get_item_text(k) == n:
			b.select(k)


static func built_in(n: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k in REAL.size():
		var r: Array = REAL[k]
		out.append({"name": r[0], "weight": r[1], "bonds": r[2], "pull": r[3], "strength": r[4], "share": BUILT_IN[n][k]})
	return check(out)


## The same list with every value within its limits and shares that sum to 1; [] if it can't be used.
static func check(list: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not list is Array or list.size() != Chem.N:
		return out
	var sum := 0.0
	var names_ := {}
	for x in list:
		if not x is Dictionary or not good_name(str(x.get("name", ""))) or names_.has(x.name):
			return [] as Array[Dictionary]
		names_[x.name] = true
		var el := {"name": str(x.name)}
		for k in LIMITS:
			var v = x.get(k)
			if not (v is float or v is int) or not is_finite(v):
				return [] as Array[Dictionary]
			el[k] = clampf(v, LIMITS[k][0], LIMITS[k][1])
		el.bonds = roundi(el.bonds)
		sum += el.share
		out.append(el)
	if sum <= 0.0:
		return [] as Array[Dictionary]
	for el in out:
		el.share /= sum
	return out


## As in a formula: a capital, then at most two small letters.
static func good_name(n: String) -> bool:
	return RegEx.create_from_string("^[A-Z][a-z]{0,2}$").search(n) != null


# --- Files ----------------------------------------------------------------------------------

static func clean(n: String) -> String:
	return n.strip_edges().validate_filename()


static func path_of(n: String) -> String:
	return "%s/%s.json" % [DIR, clean(n)]


static func names() -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(DIR)
	if da != null:
		for f in da.get_files():
			if f.ends_with(".json"):
				out.append(f.get_basename())
	out.sort()
	return out


## [] if it can't be read.
static func open(n: String) -> Array[Dictionary]:
	if BUILT_IN.has(n):
		return built_in(n)
	var d = JSON.parse_string(FileAccess.get_file_as_string(path_of(n)))
	if not d is Dictionary or int(d.get("version", 0)) != VERSION:
		return [] as Array[Dictionary]
	return check(d.get("elements"))

extends RefCounted
## Chemistries of the nine elements of Earth (EvoPlanetChemistry.earth): Earth itself, and changed ones saved in
## user://chemistries/earth/<name>.json. Each: name, temperature (K), elements (name, weight, bonds,
## pull, strength), as a terrain keeps it (EvoLand.chem).

const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const DIR := "user://chemistries/earth"
const VERSION := 1
const EARTH := "Earth"
const TEMPERATURE := Stuff.USUAL                     # the 3D planet's
const COLDEST := 20.0
const HOTTEST := 2500.0
const OLDER := 250.0                           # the same planet, before water froze and boiled where it really does
## property: least, most, step
const LIMITS := {"weight": [1.0, 250.0, 0.1], "bonds": [1.0, 4.0, 1.0], "pull": [0.5, 4.0, 0.01], "strength": [20.0, 1000.0, 1.0]}


static func earth() -> Dictionary:
	var list := []
	for e in Stuff.EARTH:
		list.append({"name": e[0], "weight": e[1], "bonds": e[2], "pull": e[3], "strength": e[4]})
	return {"name": EARTH, "temperature": TEMPERATURE, "elements": list, "real": true}


## Its compounds and reactions.
static func stuff(c: Dictionary) -> RefCounted:
	return Stuff.earth(c.temperature, c.elements)


## The same with every value within its limits; {} if it can't be used.
static func check(d: Variant) -> Dictionary:
	if not d is Dictionary or not d.get("elements") is Array or d.elements.size() != Stuff.EARTH.size():
		return {}
	var temp = d.get("temperature")
	if not (temp is float or temp is int) or not is_finite(temp):
		return {}
	var list := []
	for k in Stuff.EARTH.size():
		var x = d.elements[k]
		if not x is Dictionary or str(x.get("name", "")) != Stuff.EARTH[k][0]:
			return {}
		var e := {"name": Stuff.EARTH[k][0]}
		for p in LIMITS:
			var v = x.get(p)
			if not (v is float or v is int) or not is_finite(v):
				return {}
			e[p] = clampf(v, LIMITS[p][0], LIMITS[p][1])
		e.bonds = roundi(e.bonds)
		list.append(e)
	return {"name": str(d.get("name", "")), "temperature": clampf(temp + (0.0 if d.get("real", false) else TEMPERATURE - OLDER), COLDEST, HOTTEST), "elements": list, "real": true}


static func degrees(k: float) -> String:
	return "%.0f K (%.0f °C)" % [k, k - 273.15]


# --- Files ----------------------------------------------------------------------------------

static func clean(n: String) -> String:
	return n.strip_edges().validate_filename()


static func path_of(n: String) -> String:
	return "%s/%s.json" % [DIR, clean(n)]


## The saved ones (without Earth).
static func names() -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(DIR)
	if da != null:
		for f in da.get_files():
			if f.ends_with(".json"):
				out.append(f.get_basename())
	out.sort()
	return out


## {} if it can't be read.
static func open(n: String) -> Dictionary:
	if n == EARTH:
		return earth()
	var d = JSON.parse_string(FileAccess.get_file_as_string(path_of(n)))
	if not d is Dictionary or int(d.get("version", 0)) != VERSION:
		return {}
	var c := check(d)
	if not c.is_empty():
		c.name = n
	return c


## Returns "" or what went wrong.
static func save(c: Dictionary) -> String:
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open(path_of(c.name), FileAccess.WRITE)
	if f == null:
		return error_string(FileAccess.get_open_error())
	f.store_string(JSON.stringify({"version": VERSION, "name": c.name, "temperature": c.temperature, "elements": c.elements, "real": true}, "\t"))
	return ""


static func remove(n: String) -> void:
	DirAccess.remove_absolute(path_of(n))

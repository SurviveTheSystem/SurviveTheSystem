extends RefCounted
class_name EvoMoment
## A running 3D planet as it was at one moment (EvoPlanetView.moment): every block, plant and gas, and the
## step it was at. Saved in user://moments/<name>.moment, to go on from there later.

const DIR := "user://moments"
const VERSION := 3                            # (1: before water held anything dissolved; 2: with all of Earth's elements)


static func path_of(n: String) -> String:
	return "%s/%s.moment" % [DIR, n.strip_edges().validate_filename()]


static func names() -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(DIR)
	if da != null:
		for f in da.get_files():
			if f.ends_with(".moment"):
				out.append(f.get_basename())
	out.sort()
	return out


static func exists(n: String) -> bool:
	return FileAccess.file_exists(path_of(n))


static func remove(n: String) -> void:
	DirAccess.remove_absolute(path_of(n))


## Saves it. Returns "" or what went wrong. (On any thread: packing takes a moment.)
static func save(n: String, d: Dictionary) -> String:
	if n.strip_edges().validate_filename() == "":
		return "give it a name first"
	var out := pack(d)
	DirAccess.make_dir_recursive_absolute(DIR)
	var part := path_of(n) + ".part"               # (an older one stays whole until this one is)
	var f := FileAccess.open(part, FileAccess.WRITE)
	if f == null:
		return "can't write " + path_of(n)
	f.store_var(out)
	var bad := f.get_error() != OK
	f.close()
	if bad or DirAccess.rename_absolute(part, path_of(n)) != OK:
		DirAccess.remove_absolute(part)
		return "can't write " + path_of(n)
	return ""


static func pack(d: Dictionary) -> Dictionary:
	var out := d.duplicate()
	out["version"] = VERSION
	out["sizes"] = {}
	for k in d:
		if d[k] is PackedByteArray:
			out.sizes[k] = d[k].size()
			out[k] = d[k].compress(FileAccess.COMPRESSION_ZSTD)
	return out


## What was saved ({}: it can't be read). Its big parts stay packed: unpack().
static func open(n: String) -> Dictionary:
	var f := FileAccess.open(path_of(n), FileAccess.READ)
	if f == null:
		return {}
	var d = f.get_var()
	if not d is Dictionary or d.get("version", 0) != VERSION or not d.has("sizes"):
		return {}
	return d


## Blocks per side of its planet.
static func side(d: Dictionary) -> int:
	return roundi(sqrt((d.sizes.seen if d.has("sizes") else d.seen.size()) / 256.0))


static func unpack(d: Dictionary) -> Dictionary:
	var out := d.duplicate()
	for k in d.sizes:
		out[k] = d[k].decompress(d.sizes[k], FileAccess.COMPRESSION_ZSTD)
		if out[k].size() != d.sizes[k]:
			return {}
	return out

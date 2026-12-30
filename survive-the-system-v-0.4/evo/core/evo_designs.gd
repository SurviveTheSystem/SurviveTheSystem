class_name EvoDesigns
## Designs: a name and the genes that differ from the registry defaults ({gene id: value}). Some come
## with the project (OURS); the designer saves yours in user://evo_designs/<name>.json (of the same name: yours counts).
## Saved by gene id, so a design still loads after genes are added or reordered (new genes
## take their default).

const DIR := "user://evo_designs"
const OURS := "res://evo/designs"

## The player's body (the lab's Play): a grazer (not a design: none is built in).
const PLAYER := {"photo": 0.0, "uptake": 0.0, "mobility": 0.5, "bite": 0.5, "digest": 0.6,
		"max_size": 1.0, "width": 1.0, "litter": 2,
		"sense_range": 12.0, "age_speed": 1.0}


## Every design: the project's, then yours.
## name -> genome
static func all() -> Dictionary:
	var out := {}
	for place in [OURS, DIR]:
		var dir := DirAccess.open(place)
		if dir == null:
			continue
		for f in dir.get_files():
			if f.ends_with(".json") and not out.has(f.get_basename()):
				var g := load_design(f.get_basename())
				if not g.is_empty():
					out[f.get_basename()] = g
	return out


static func save_design(design_name: String, g: PackedFloat32Array) -> bool:
	DirAccess.make_dir_recursive_absolute(DIR)
	var d := EvoGenome.to_dict(g)                 # (1 stage: the old format; more: "life_stages")
	var f := FileAccess.open("%s/%s.json" % [DIR, _safe(design_name)], FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(d, "\t"))
	return true


## Deletes a saved design's file. True if it was there.
static func delete_design(design_name: String) -> bool:
	var path := "%s/%s.json" % [DIR, _safe(design_name)]
	if not FileAccess.file_exists(path):
		return false
	return DirAccess.remove_absolute(path) == OK


static func is_saved(design_name: String) -> bool:
	return FileAccess.file_exists("%s/%s.json" % [DIR, _safe(design_name)])


## Does it come with the project? (It can't be deleted from the designer.)
static func is_ours(design_name: String) -> bool:
	return FileAccess.file_exists("%s/%s.json" % [OURS, _safe(design_name)])


static func load_design(design_name: String) -> PackedFloat32Array:
	var f := FileAccess.open("%s/%s.json" % [DIR if is_saved(design_name) else OURS, _safe(design_name)], FileAccess.READ)
	if f == null:
		return PackedFloat32Array()
	var d = JSON.parse_string(f.get_as_text())
	if not (d is Dictionary):
		return PackedFloat32Array()
	return EvoGenome.make(d)


static func _safe(s: String) -> String:
	return s.validate_filename()

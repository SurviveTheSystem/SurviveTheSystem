class_name EvoDesigns
## Designs: a name and the genes that differ from the registry defaults. None is built in:
## the designer saves yours in user://evo_designs/<name>.json ({gene id: value}).
## Saved by gene id, so a design still loads after genes are added or reordered (new genes
## take their default).

const DIR := "user://evo_designs"

## The player's body (the lab's Play): a grazer (not a design: none is built in).
const PLAYER := {"photo": 0.0, "uptake": 0.0, "mobility": 0.5, "bite": 0.5, "digest": 0.6,
		"diet_0": 0.9, "diet_2": 0.3, "comp_0": 0.05, "comp_1": 0.6, "comp_2": 0.1,
		"comp_3": 0.1, "max_size": 1.0, "width": 1.0, "offspring_mass": 0.25, "litter": 2,
		"sense_range": 12.0, "aging": 0.1}


## Every saved design (none is built in).
## name -> genome
static func all() -> Dictionary:
	var out := {}
	var dir := DirAccess.open(DIR)
	if dir != null:
		for f in dir.get_files():
			if f.ends_with(".json"):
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


static func load_design(design_name: String) -> PackedFloat32Array:
	var f := FileAccess.open("%s/%s.json" % [DIR, _safe(design_name)], FileAccess.READ)
	if f == null:
		return PackedFloat32Array()
	var d = JSON.parse_string(f.get_as_text())
	if not (d is Dictionary):
		return PackedFloat32Array()
	return EvoGenome.make(d)


static func _safe(s: String) -> String:
	return s.validate_filename()

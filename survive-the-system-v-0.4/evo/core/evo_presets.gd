class_name EvoPresets
extends RefCounted
## Saved settings (user://presets/<name>.json): a world's set-up (EvoWorld.get_config), the
## sowing (EvoStrategies.get_sow_settings) and the step length. Plain JSON: readable, editable.

const DIR := "user://presets"


## The settings now: {world, sowing, dt} (sowing: when a Strategies panel is given).
static func capture(w: EvoWorld, strategies: EvoStrategies, dt: float) -> Dictionary:
	var d := {"world": w.get_config(), "dt": dt, "saved": Time.get_datetime_string_from_system()}
	if strategies != null:
		d["sowing"] = strategies.get_sow_settings()
	return d


static func save(preset_name: String, data: Dictionary) -> String:
	DirAccess.make_dir_recursive_absolute(DIR)
	var path := "%s/%s.json" % [DIR, _safe(preset_name)]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return ProjectSettings.globalize_path(path)


static func load_preset(preset_name: String) -> Dictionary:
	var f := FileAccess.open("%s/%s.json" % [DIR, _safe(preset_name)], FileAccess.READ)
	if f == null:
		return {}
	var d = JSON.parse_string(f.get_as_text())
	return d if d is Dictionary else {}


static func names() -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(DIR)
	if da == null:
		return out
	for f in da.get_files():
		if f.ends_with(".json"):
			out.append(f.get_basename())
	out.sort()
	return out


static func remove(preset_name: String) -> void:
	DirAccess.remove_absolute("%s/%s.json" % [DIR, _safe(preset_name)])


static func _safe(n: String) -> String:
	var s := n.strip_edges().validate_filename()
	return s if s != "" else "preset"

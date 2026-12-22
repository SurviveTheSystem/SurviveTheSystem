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
	return _update(d) if d is Dictionary else {}


## A preset from before the aging speed: its aging gene (1 / (aging x 0.05) s of life) becomes
## age_speed, the nearest lifespan. (Its old rules, aging_speed, life_upkeep ..., are left out.)
static func _update(d: Dictionary) -> Dictionary:
	var conv := func(a) -> float:
		return EvoRegistry.age_speed_for(1.0 / (float(a) * 0.05) if float(a) > 0.0 else INF)
	var sow: Dictionary = d.get("sowing", {})
	var spec: Dictionary = sow.get("spec", {})
	if spec.has("aging"):
		var sp: Dictionary = spec["aging"]
		for k in ["lo", "hi", "value"]:
			if sp.has(k):
				sp[k] = conv.call(sp[k])
		spec["age_speed"] = sp
		spec.erase("aging")
	if sow.get("evolve", []) is Array and "aging" in sow.get("evolve", []):
		sow["evolve"][sow["evolve"].find("aging")] = "age_speed"
	var m: Dictionary = d.get("energy_map", {})
	if m.get("values", {}).has("aging"):
		m["values"]["age_speed"] = conv.call(m["values"]["aging"])
		m["values"].erase("aging")
	for k in ["x", "y"]:
		if m.get(k, "") == "aging":
			m[k] = "age_speed"
	return d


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

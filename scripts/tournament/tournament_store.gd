extends RefCounted

const DIR := "user://tournaments"
const Replay = preload("res://scripts/core/replay.gd")


static func save(tournament: Dictionary) -> Error:
	var err := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	if err != OK and err != ERR_ALREADY_EXISTS:
		return err
	var id := String(tournament.get("id", ""))
	if id == "" or id.contains("/") or id.contains("\\") or id.contains(".."):
		return ERR_INVALID_PARAMETER
	var file := FileAccess.open("%s/%s.json" % [DIR, id], FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(tournament, "\t"))
	err = file.get_error()
	if err != OK:
		return err
	file.flush()
	return file.get_error()


static func ids() -> Array[String]:
	var result: Array[String] = []
	var dir := DirAccess.open(DIR)
	if dir == null:
		return result
	for file_name in dir.get_files():
		if file_name.ends_with(".json"):
			result.append(file_name.trim_suffix(".json"))
	result.sort()
	result.reverse()
	return result


static func load_tournament(id: String) -> Dictionary:
	if id == "" or id.contains("/") or id.contains("\\") or id.contains(".."):
		return {}
	var file := FileAccess.open("%s/%s.json" % [DIR, id], FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary or int(parsed.get("format", 0)) != 1:
		return {}
	return Replay._ints(parsed)


const BANS_DIR := "user://tournament_bans"


static func _safe_name(name: String) -> String:
	var clean := name.strip_edges()
	for bad in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|", ".."]:
		clean = clean.replace(bad, "_")
	return clean


## Saves a ban list to its own file, so it can be loaded into any tournament. Returns the file name or "".
static func save_bans(name: String, cards: Array, heroes: Array) -> String:
	var clean := _safe_name(name)
	if clean == "":
		return ""
	var err := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(BANS_DIR))
	if err != OK and err != ERR_ALREADY_EXISTS:
		return ""
	var file := FileAccess.open("%s/%s.json" % [BANS_DIR, clean], FileAccess.WRITE)
	if file == null:
		return ""
	file.store_string(JSON.stringify({"format": 1, "name": clean, "banned_cards": cards, "banned_heroes": heroes}, "\t"))
	return clean


static func ban_names() -> Array[String]:
	var result: Array[String] = []
	var dir := DirAccess.open(BANS_DIR)
	if dir == null:
		return result
	for file_name in dir.get_files():
		if file_name.ends_with(".json"):
			result.append(file_name.trim_suffix(".json"))
	result.sort()
	return result


## {"banned_cards": [], "banned_heroes": []}, {} when the file is missing or broken.
static func load_bans(name: String) -> Dictionary:
	var clean := _safe_name(name)
	if clean == "":
		return {}
	var file := FileAccess.open("%s/%s.json" % [BANS_DIR, clean], FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary or not parsed.get("banned_cards") is Array or not parsed.get("banned_heroes") is Array:
		return {}
	return {"banned_cards": parsed["banned_cards"], "banned_heroes": parsed["banned_heroes"]}

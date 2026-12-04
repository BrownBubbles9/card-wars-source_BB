extends Node

signal changed(match_id: String)
signal game_finished(match_id: String, watch_code: String, game_id: int, winner_seat: int, names: Array)
signal game_head(match_id: String)
signal steps_updated(match_id: String, cut_at: int)
signal disconnected(match_id: String, reason: String)

const NetScript = preload("res://scripts/net/net.gd")
const Replay = preload("res://scripts/core/replay.gd")
const CardDB = preload("res://scripts/core/card_db.gd")
const TournamentData = preload("res://scripts/tournament/tournament_data.gd")

var match_id := ""
var watch_code := ""
var banned_cards := {}
var banned_heroes := {}
var data: Dictionary = {}
var game_id := -1
var violations: Array = []
var status := "idle"
var _net: Node
var _analysis_game
var _player
var _analysis_waiting := false
var _analysis_scheduled := false
var _finished_games := {}


func start(p_match_id: String, code: String, cards: Array, heroes: Array) -> Error:
	stop()
	match_id = p_match_id
	watch_code = code.strip_edges().to_upper()
	banned_cards = _id_set(cards)
	banned_heroes = _id_set(heroes)
	status = "connecting"
	_net = NetScript.new()
	_net.name = "TournamentWatch_" + match_id
	add_child(_net)
	_net.watch_ready.connect(_on_ready)
	_net.spec_head.connect(_on_head)
	_net.spec_steps.connect(_on_steps)
	_net.disconnected.connect(_on_disconnected)
	var err: Error = _net.watch(watch_code)
	if err != OK:
		status = "failed"
		changed.emit(match_id)
		return err
	changed.emit(match_id)
	return OK


func stop() -> void:
	if _net != null and is_instance_valid(_net):
		_net.close()
		_net.queue_free()
	_net = null
	match_id = ""
	watch_code = ""
	data = {}
	game_id = -1
	_analysis_game = null
	_player = null
	_analysis_waiting = false
	_analysis_scheduled = false
	_finished_games.clear()
	violations.clear()
	status = "idle"


func summary() -> Dictionary:
	var names: Array = data.get("nicks", data.get("names", []))
	var heroes: Array = data.get("heroes", [])
	return {
		"names": names.duplicate(),
		"heroes": heroes.duplicate(),
		"turn": int(_analysis_game.turn_number) if _analysis_game != null else 0,
		"phase": String(_analysis_game.phase) if _analysis_game != null else "waiting",
		"winner": int(_analysis_game.winner) if _analysis_game != null else -1,
		"steps": data.get("steps", []).size(),
		"status": status
	}


func _on_ready() -> void:
	status = "watching"
	changed.emit(match_id)


func _on_head(new_game_id: int, head: Dictionary) -> void:
	# The host sends the same game's head again when a watcher joins or the link blinks; the steps
	# already collected stay, or the table would replay the game from the start.
	if new_game_id == game_id and not data.is_empty():
		return
	var heroes = head.get("heroes")
	if int(head.get("rules", -1)) != Replay.RULES or not heroes is Array or heroes.size() != 2 \
			or not heroes.all(func(hero): return hero is String and CardDB.valid_loadout(hero)) \
			or not (head.get("seed") is int and head.get("first") is int):
		status = "incompatible"
		changed.emit(match_id)
		return
	game_id = new_game_id
	data = head.duplicate(true)
	data["steps"] = []
	_analysis_game = null
	_player = null
	_analysis_waiting = false
	violations.clear()
	_check_heroes()
	_schedule_analysis()
	game_head.emit(match_id)
	changed.emit(match_id)


func _on_steps(from_game_id: int, at: int, incoming: Array) -> void:
	if from_game_id != game_id or data.is_empty():
		return
	var steps: Array = data["steps"]
	if at < 0 or at > steps.size():
		status = "bad_stream"
		changed.emit(match_id)
		return
	var cut := -1
	if incoming.is_empty():
		if at < steps.size():
			cut = at
	else:
		var overlap := mini(incoming.size(), steps.size() - at)
		for i in overlap:
			if steps[at + i] != incoming[i]:
				cut = at + i
				break
	if cut >= 0:
		steps.resize(cut)
	for i in incoming.size():
		if at + i >= steps.size():
			steps.append(incoming[i])
	if cut >= 0:
		_reset_analysis()
		_check_heroes()
	_schedule_analysis()
	steps_updated.emit(match_id, cut)
	changed.emit(match_id)


func _schedule_analysis() -> void:
	if _analysis_scheduled:
		return
	_analysis_scheduled = true
	call_deferred("_analyze")


func _analyze() -> void:
	_analysis_scheduled = false
	if data.is_empty():
		return
	if _analysis_waiting:
		_reset_analysis()
		_check_heroes()
	if _analysis_game == null:
		_reset_analysis()
		_check_heroes()
		var heroes: Array = data.get("heroes", [])
		if heroes.size() < 2:
			return
		_analysis_game = Replay.new_game(data)
		_analysis_game.fast_mode = true
		_player = Replay.Player.new(data["steps"])
		_analysis_game.chooser = _player
	var steps: Array = data["steps"]
	while _player.pos < steps.size():
		var at: int = int(_player.pos)
		var step: Dictionary = steps[at]
		if step.get("t") == "pick":
			break
		_player.pos += 1
		if step.has("h") and int(step["h"]) != _analysis_game.state_hash():
			status = "invalid_replay"
			changed.emit(match_id)
			return
		if step.get("t") == "cmd" and step.get("c") is Dictionary:
			var command: Dictionary = step["c"]
			if String(command.get("cmd", "")) == "play":
				var card_id: String = _analysis_game.command_card(int(step.get("p", 0)), command)
				if banned_cards.has(card_id):
					_add_violation({"kind": "card", "id": card_id, "player": int(step.get("p", -1)),
						"turn": _analysis_game.turn_number, "step": at})
		await Replay.apply(_analysis_game, step)
		if _player.broken != "":
			_analysis_waiting = true
			return
	if _analysis_game.phase == "over" and not _finished_games.has(game_id):
		_finished_games[game_id] = true
		var names: Array = data.get("nicks", data.get("names", []))
		game_finished.emit(match_id, watch_code, game_id, int(_analysis_game.winner), names)
	changed.emit(match_id)


func _reset_analysis() -> void:
	_analysis_game = null
	_player = null
	_analysis_waiting = false
	violations.clear()
	status = "watching"


func _check_heroes() -> void:
	var picks: Array = data.get("heroes", [])
	var nicks: Array = data.get("nicks", data.get("names", []))
	for seat in picks.size():
		var pick := String(picks[seat])
		var deck := CardDB.loadout_deck(pick).to_lower()
		var hero := CardDB.loadout_card(pick).to_lower()
		if TournamentData.is_hero_banned(banned_heroes, hero, deck):
			_add_violation({"kind": "hero", "id": hero, "deck": deck, "player": seat,
				"nick": String(nicks[seat]) if seat < nicks.size() else "", "turn": 0, "step": -1})


func _add_violation(violation: Dictionary) -> void:
	for existing: Dictionary in violations:
		if existing.get("kind") == violation.get("kind") and existing.get("step") == violation.get("step") \
				and existing.get("player") == violation.get("player") and existing.get("id") == violation.get("id"):
			return
	violations.append(violation)
	changed.emit(match_id)


func _on_disconnected(reason: String) -> void:
	status = reason
	disconnected.emit(match_id, reason)
	changed.emit(match_id)


static func _id_set(values: Array) -> Dictionary:
	var result := {}
	for value in values:
		var id := String(value).strip_edges().to_lower()
		if id != "":
			result[id] = true
	return result

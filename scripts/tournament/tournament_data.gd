extends RefCounted

const FORMAT := 1
const BEST_OF := 3
const KINDS := ["double", "single", "swiss", "round_robin"]
const KIND_NAMES := {
	"double": "Двойное выбывание",
	"single": "Олимпийская (на выбывание)",
	"swiss": "Швейцарская система",
	"round_robin": "Круговая система"
}


static func create(name: String, kind := "double", wins_count := 2) -> Dictionary:
	var clean := name.strip_edges().substr(0, 80)
	var wins := 1 if wins_count <= 1 else 2
	return {
		"format": FORMAT,
		"kind": kind if KINDS.has(kind) else "double",
		"wins_needed": wins,
		"id": "%d-%d" % [Time.get_unix_time_from_system(), randi_range(0, 999999)],
		"name": clean if clean != "" else "Турнир",
		"created": Time.get_unix_time_from_system(),
		"started": false,
		"best_of": wins * 2 - 1,
		"penalty": "match_loss",
		"players": [],
		"late_entries": [],
		"upper": [],
		"lower": [],
		"eliminated": [],
		"stages": [],
		"current_stage": -1,
		"phase": "registration",
		"champion": -1,
		"banned_cards": [],
		"banned_heroes": [],
		"changes": []
	}


static func add_player(tournament: Dictionary, nick: String) -> String:
	if bool(tournament.get("started", false)):
		return "Турнир уже начался"
	var clean := nick.strip_edges().substr(0, 24)
	if clean == "":
		return "Введи ник игрока"
	for player: Dictionary in tournament.get("players", []):
		if String(player.get("nick", "")).to_lower() == clean.to_lower():
			return "Этот игрок уже добавлен"
	var players: Array = tournament["players"]
	var next_id := 1
	for player: Dictionary in players:
		next_id = maxi(next_id, int(player.get("id", 0)) + 1)
	players.append({"id": next_id, "nick": clean, "w": 0, "l": 0})
	return ""


static func kind_of(tournament: Dictionary) -> String:
	return String(tournament.get("kind", "double"))


static func wins_needed(tournament: Dictionary) -> int:
	if tournament.has("wins_needed"):
		return 1 if int(tournament["wins_needed"]) <= 1 else 2
	return ceili(float(tournament.get("best_of", BEST_OF)) / 2.0)


static func set_format(tournament: Dictionary, kind: String, wins: int) -> bool:
	if bool(tournament.get("started", false)) or not KINDS.has(kind):
		return false
	tournament["kind"] = kind
	tournament["wins_needed"] = 1 if wins <= 1 else 2
	tournament["best_of"] = int(tournament["wins_needed"]) * 2 - 1
	return true


static func can_add_late_player(tournament: Dictionary) -> bool:
	var kind := kind_of(tournament)
	if kind == "round_robin":
		return false
	if not tournament.get("started", false) or String(tournament.get("phase", "")) in ["final", "final_reset", "complete"]:
		return false
	var index := int(tournament.get("current_stage", -1))
	var stages: Array = tournament.get("stages", [])
	if index < 0 or index >= stages.size():
		return false
	var stage: Dictionary = stages[index]
	if kind == "swiss":
		return not stage.get("complete", false) and stages.size() < int(tournament.get("swiss_rounds", 1))
	if kind == "single":
		return not stage.get("complete", false) and stage.get("byes", []).size() + stage.get("matches", []).size() >= 2
	if stage.get("complete", false) or stage.get("matches", []).is_empty():
		return false
	if String(stage.get("bracket", "")) in ["single", "swiss", "round_robin"]:
		return false
	var current_byes: Array = stage.get("byes", [])
	var current_matches: Array = stage.get("matches", [])
	var advancers: int = current_byes.size() + current_matches.size()
	if String(stage.get("bracket", "")) == "upper":
		var lower_before: Array = stage.get("lower_before", [])
		var lower_after: int = lower_before.size() + current_matches.size()
		return not (advancers == 1 and lower_after == 1)
	if String(stage.get("bracket", "")) == "lower":
		var upper_before: Array = stage.get("upper_before", [])
		return not (upper_before.size() == 1 and advancers == 1)
	return false


static func add_late_player(tournament: Dictionary, nick: String) -> String:
	if not can_add_late_player(tournament):
		return "Позднего игрока нельзя добавить: следующая стадия уже финальная или турнир завершён"
	var clean := nick.strip_edges().substr(0, 24)
	if clean == "":
		return "Введи ник игрока"
	var players: Array = tournament.get("players", [])
	var next_id := 1
	for player: Dictionary in players:
		if String(player.get("nick", "")).to_lower() == clean.to_lower():
			return "Этот игрок уже добавлен"
		next_id = maxi(next_id, int(player.get("id", 0)) + 1)
	players.append({"id": next_id, "nick": clean, "w": 0, "l": 0})
	tournament["players"] = players
	var late_entries: Array = tournament.get("late_entries", []).duplicate()
	late_entries.append(next_id)
	tournament["late_entries"] = late_entries
	tournament["changes"].append({
		"at": Time.get_unix_time_from_system(),
		"reason": "late_entry",
		"player": next_id,
		"nick": clean
	})
	return ""


static func remove_player(tournament: Dictionary, player_id: int) -> bool:
	if bool(tournament.get("started", false)):
		return false
	var players: Array = tournament.get("players", [])
	for i in players.size():
		if int(players[i].get("id", -1)) == player_id:
			players.remove_at(i)
			return true
	return false


static func start(tournament: Dictionary, shuffle_players := false) -> bool:
	if bool(tournament.get("started", false)) or tournament.get("players", []).size() < 2:
		return false
	var ids: Array = []
	for player: Dictionary in tournament["players"]:
		ids.append(int(player["id"]))
	if shuffle_players:
		ids.shuffle()
	tournament["started"] = true
	tournament["upper"] = ids
	tournament["late_entries"] = []
	tournament["lower"] = []
	tournament["eliminated"] = []
	tournament["stages"] = []
	tournament["round_counts"] = {"upper": 0, "lower": 0}
	tournament["next_match_id"] = 1
	tournament["current_stage"] = -1
	tournament["phase"] = "upper"
	tournament["champion"] = -1
	tournament.erase("rr_schedule")
	match kind_of(tournament):
		"single":
			tournament["phase"] = "single"
		"swiss":
			tournament["phase"] = "swiss"
			tournament["upper"] = []
			tournament["swiss_order"] = ids.duplicate()
			tournament["swiss_rounds"] = _swiss_round_count(ids.size())
		"round_robin":
			tournament["phase"] = "round_robin"
			tournament["upper"] = []
			tournament["rr_schedule"] = _round_robin_schedule(ids)
			tournament["swiss_order"] = ids.duplicate()
	for player: Dictionary in tournament["players"]:
		player["w"] = 0
		player["l"] = 0
	_open_next_stage(tournament)
	return true


static func regenerate(tournament: Dictionary, shuffle_players := false) -> bool:
	tournament["started"] = false
	tournament["stages"] = []
	tournament["late_entries"] = []
	tournament["current_stage"] = -1
	tournament["phase"] = "registration"
	tournament["champion"] = -1
	return start(tournament, shuffle_players)


static func active_matches(tournament: Dictionary) -> Array:
	var stages: Array = tournament.get("stages", [])
	var index := int(tournament.get("current_stage", -1))
	if index < 0 or index >= stages.size():
		return []
	return stages[index].get("matches", [])


static func find_match(tournament: Dictionary, match_id: String) -> Dictionary:
	for stage: Dictionary in tournament.get("stages", []):
		for game_match: Dictionary in stage.get("matches", []):
			if String(game_match.get("id", "")) == match_id:
				return game_match
	return {}


static func record_game(tournament: Dictionary, match_id: String, winner_id: int) -> bool:
	var game_match := find_match(tournament, match_id)
	if game_match.is_empty() or game_match.get("status", "") != "playing":
		return false
	var p1 := int(game_match["p1"])
	var p2 := int(game_match["p2"])
	if winner_id != p1 and winner_id != p2:
		return false
	game_match["games"] = int(game_match.get("games", 0)) + 1
	var key := "p1_wins" if winner_id == p1 else "p2_wins"
	game_match[key] = int(game_match.get(key, 0)) + 1
	var needed := wins_needed(tournament)
	if int(game_match[key]) >= needed:
		game_match["winner"] = winner_id
		game_match["status"] = "complete"
		_refresh_player_records(tournament)
		_complete_if_ready(tournament)
	return true


static func set_inferred_score(tournament: Dictionary, match_id: String, p1_wins: int, p2_wins: int) -> bool:
	var game_match := find_match(tournament, match_id)
	if game_match.is_empty() or game_match.get("status", "") != "playing" or game_match.has("review_game") \
			or game_match.get("result_review_required", false):
		return false
	var needed := wins_needed(tournament)
	if p1_wins < int(game_match.get("p1_wins", 0)) or p2_wins < int(game_match.get("p2_wins", 0)) \
			or p1_wins > needed or p2_wins > needed or (p1_wins == needed and p2_wins == needed):
		return false
	var proposal := {"p1": p1_wins, "p2": p2_wins}
	if game_match.get("profile_pending", {}) == proposal:
		return true
	game_match["profile_pending"] = proposal
	tournament["changes"].append({
		"at": Time.get_unix_time_from_system(),
		"match": match_id,
		"reason": "profile_proposal",
		"score": [p1_wins, p2_wins]
	})
	return true


static func has_played_later_matches(tournament: Dictionary, match_id: String) -> bool:
	var found := false
	for stage: Dictionary in tournament.get("stages", []):
		if found:
			for game_match: Dictionary in stage.get("matches", []):
				var proposal: Dictionary = game_match.get("profile_pending", {})
				if int(game_match.get("games", 0)) > 0 or game_match.get("status", "") == "complete" \
						or game_match.has("review_game") or int(proposal.get("p1", 0)) + int(proposal.get("p2", 0)) > 0:
					return true
		else:
			for game_match: Dictionary in stage.get("matches", []):
				if String(game_match.get("id", "")) == match_id:
					found = true
					break
	return false


static func set_result(tournament: Dictionary, match_id: String, winner_id: int, loser_wins := 0) -> bool:
	var stages: Array = tournament.get("stages", [])
	var stage_index := -1
	var found: Dictionary = {}
	for i in stages.size():
		for game_match: Dictionary in stages[i].get("matches", []):
			if String(game_match.get("id", "")) == match_id:
				stage_index = i
				found = game_match
				break
		if stage_index >= 0:
			break
	if stage_index < 0 or has_played_later_matches(tournament, match_id):
		return false
	var p1 := int(found.get("p1", -1))
	var p2 := int(found.get("p2", -1))
	if winner_id != p1 and winner_id != p2:
		return false
	var stage: Dictionary = stages[stage_index]
	var late_entries: Array = tournament.get("late_entries", []).duplicate()
	for i in range(stage_index + 1, stages.size()):
		late_entries.append_array(stages[i].get("late_byes", []))
		late_entries.append_array(stages[i].get("late_joined", []))
	var unique_late_entries: Array = []
	for player_id in late_entries:
		if not unique_late_entries.has(int(player_id)):
			unique_late_entries.append(int(player_id))
	tournament["late_entries"] = unique_late_entries
	var old_winner := int(found.get("winner", -1))
	var old_score := [int(found.get("p1_wins", 0)), int(found.get("p2_wins", 0))]
	var new_score := _score_for(winner_id, p1, loser_wins, wins_needed(tournament))
	tournament["changes"].append({
		"at": Time.get_unix_time_from_system(),
		"match": match_id,
		"old_winner": old_winner,
		"winner": winner_id,
		"old_score": old_score,
		"score": new_score.duplicate(),
		"reason": "manual"
	})
	if stage_index < stages.size() - 1:
		stages.resize(stage_index + 1)
	tournament["champion"] = -1
	tournament["upper"] = stage.get("upper_before", []).duplicate()
	tournament["lower"] = stage.get("lower_before", []).duplicate()
	tournament["eliminated"] = stage.get("eliminated_before", []).duplicate()
	tournament["current_stage"] = stage_index
	tournament["phase"] = String(stage.get("bracket", "upper"))
	_recount_stages(tournament)
	found["p1_wins"] = int(new_score[0])
	found["p2_wins"] = int(new_score[1])
	found["games"] = int(new_score[0]) + int(new_score[1])
	found["winner"] = winner_id
	found["status"] = "complete"
	found["manual"] = true
	stage["complete"] = _all_complete(stage)
	_refresh_player_records(tournament)
	_complete_if_ready(tournament)
	return true


static func edit_pair(tournament: Dictionary, match_id: String, p1: int, p2: int) -> bool:
	var stages: Array = tournament.get("stages", [])
	var index := int(tournament.get("current_stage", -1))
	if index < 0 or index >= stages.size():
		return false
	var stage: Dictionary = stages[index]
	if kind_of(tournament) == "round_robin":
		return false
	var matches: Array = stage.get("matches", [])
	var target_index := -1
	for i in matches.size():
		if String(matches[i].get("id", "")) == match_id:
			target_index = i
			break
	if target_index < 0 or p1 == p2:
		return false
	var target: Dictionary = matches[target_index]
	if target.get("status", "") == "complete" or int(target.get("games", 0)) > 0 \
			or target.has("review_game") or target.has("profile_pending"):
		return false
	var positions: Array = []
	for game_match: Dictionary in matches:
		positions.append(int(game_match["p1"]))
		positions.append(int(game_match["p2"]))
	positions.append_array(stage.get("byes", []))
	var p1_slot := target_index * 2
	var p2_slot := p1_slot + 1
	var old_pair := [int(positions[p1_slot]), int(positions[p2_slot])]
	var participant_ids: Array = stage.get("participants", [])
	if not participant_ids.has(p1) or not participant_ids.has(p2):
		return false
	var incoming: Array = []
	for player_id in [p1, p2]:
		if not old_pair.has(player_id):
			incoming.append(player_id)
	var displaced: Array = []
	for player_id in old_pair:
		if not [p1, p2].has(player_id):
			displaced.append(player_id)
	var updated: Array = positions.duplicate()
	updated[p1_slot] = p1
	updated[p2_slot] = p2
	for i in incoming.size():
		var origin := positions.find(incoming[i])
		if origin < 0:
			return false
		updated[origin] = displaced[i]
	for i in matches.size():
		var changed := int(updated[i * 2]) != int(matches[i]["p1"]) or int(updated[i * 2 + 1]) != int(matches[i]["p2"])
		if changed and (matches[i].get("status", "") == "complete" or int(matches[i].get("games", 0)) > 0 \
				or matches[i].has("review_game") or matches[i].has("profile_pending")):
			return false
	var changed_pairs: Array = []
	for i in matches.size():
		var game_match: Dictionary = matches[i]
		if int(updated[i * 2]) == int(game_match["p1"]) and int(updated[i * 2 + 1]) == int(game_match["p2"]):
			continue
		game_match["p1"] = int(updated[i * 2])
		game_match["p2"] = int(updated[i * 2 + 1])
		_reset_match_pair(game_match)
		changed_pairs.append({
			"match": String(game_match.get("id", "")),
			"p1": int(game_match["p1"]),
			"p2": int(game_match["p2"])
		})
	stage["byes"] = updated.slice(matches.size() * 2)
	var late_byes: Array = []
	for player_id in stage.get("late_byes", []):
		if stage["byes"].has(int(player_id)):
			late_byes.append(int(player_id))
	stage["late_byes"] = late_byes
	tournament["changes"].append({
		"at": Time.get_unix_time_from_system(),
		"match": match_id,
		"reason": "pairing",
		"p1": p1,
		"p2": p2,
		"pairs": changed_pairs
	})
	return true


static func _reset_match_pair(game_match: Dictionary) -> void:
	game_match["room_code"] = ""
	game_match["watch_code"] = ""
	game_match["watch_status"] = ""
	game_match["room_status"] = ""
	game_match["watch_retry_at"] = 0
	game_match["p1_wins"] = 0
	game_match["p2_wins"] = 0
	game_match["games"] = 0
	game_match["winner"] = -1
	game_match["status"] = "playing"
	game_match["violations"] = []
	game_match["processed_games"] = []
	for key in ["profile_baseline", "profile_observed", "profile_applied", "profile_status", "profile_pending", "profile_rejected",
			"review_game", "result_review_required", "result_source", "manual"]:
		game_match.erase(key)


static func set_stage_order(tournament: Dictionary, ordered_ids: Array) -> bool:
	var index := int(tournament.get("current_stage", -1))
	var stages: Array = tournament.get("stages", [])
	if index < 0 or index >= stages.size():
		return false
	var stage: Dictionary = stages[index]
	if stage.get("complete", false) or kind_of(tournament) == "round_robin":
		return false
	for game_match: Dictionary in stage.get("matches", []):
		if game_match.get("status", "") == "complete" or int(game_match.get("games", 0)) > 0 \
				or game_match.has("review_game") or game_match.has("profile_pending"):
			return false
	var requested := ordered_ids.duplicate()
	var expected: Array = stage.get("participants", []).duplicate()
	requested.sort()
	expected.sort()
	if requested != expected:
		return false
	var ordered: Array = ordered_ids.duplicate()
	var fixed_byes: Array = stage.get("late_byes", []).duplicate()
	stage["byes"] = fixed_byes.duplicate()
	var match_order: Array = []
	for player_id in ordered:
		if not fixed_byes.has(int(player_id)):
			match_order.append(int(player_id))
	var matches: Array = stage.get("matches", [])
	if match_order.size() % 2 == 1:
		stage["byes"].append(int(match_order.pop_back()))
	for i in matches.size():
		matches[i]["p1"] = int(match_order[i * 2])
		matches[i]["p2"] = int(match_order[i * 2 + 1])
		matches[i]["room_code"] = ""
		matches[i]["watch_code"] = ""
		matches[i]["watch_status"] = ""
		matches[i]["room_status"] = ""
		matches[i]["violations"] = []
		matches[i]["processed_games"] = []
		matches[i].erase("profile_baseline")
		matches[i].erase("profile_observed")
		matches[i].erase("profile_applied")
		matches[i].erase("profile_pending")
		matches[i].erase("profile_rejected")
		matches[i].erase("review_game")
		matches[i].erase("result_review_required")
	tournament["changes"].append({
		"at": Time.get_unix_time_from_system(),
		"stage": int(stage["id"]),
		"reason": "stage_order",
		"order": ordered_ids.duplicate()
	})
	return true


static func player_name(tournament: Dictionary, player_id: int) -> String:
	for player: Dictionary in tournament.get("players", []):
		if int(player.get("id", -1)) == player_id:
			return String(player.get("nick", ""))
	return "—"


static func match_result_text(game_match: Dictionary) -> String:
	return "%d:%d" % [int(game_match.get("p1_wins", 0)), int(game_match.get("p2_wins", 0))]


static func set_bans(tournament: Dictionary, cards: Array, heroes: Array) -> void:
	tournament["banned_cards"] = _unique_strings(cards)
	tournament["banned_heroes"] = _unique_strings(heroes)


static func is_hero_banned(bans: Dictionary, hero_id: String, deck_id: String) -> bool:
	return bans.has("hero:" + hero_id) or bans.has("deck:" + deck_id) \
		or bans.has(hero_id) or bans.has(deck_id)


static func _unique_strings(values: Array) -> Array:
	var out := []
	for value in values:
		var clean := String(value).strip_edges().to_lower()
		if clean != "" and not out.has(clean):
			out.append(clean)
	return out


static func _score_for(winner: int, p1: int, loser_wins: int, needed := 2) -> Array:
	var lw := clampi(loser_wins, 0, needed - 1)
	return [needed, lw] if winner == p1 else [lw, needed]


static func _recount_stages(tournament: Dictionary) -> void:
	var counts := {"upper": 0, "lower": 0}
	for stage: Dictionary in tournament.get("stages", []):
		var bracket := String(stage.get("bracket", ""))
		if counts.has(bracket):
			counts[bracket] = int(counts[bracket]) + 1
	tournament["round_counts"] = counts


static func _refresh_player_records(tournament: Dictionary) -> void:
	for player: Dictionary in tournament.get("players", []):
		player["w"] = 0
		player["l"] = 0
	for stage: Dictionary in tournament.get("stages", []):
		for game_match: Dictionary in stage.get("matches", []):
			if game_match.get("status", "") != "complete":
				continue
			var winner := int(game_match.get("winner", -1))
			var loser := int(game_match["p2"]) if winner == int(game_match["p1"]) else int(game_match["p1"])
			for player: Dictionary in tournament.get("players", []):
				if int(player.get("id", -1)) == winner:
					player["w"] = int(player.get("w", 0)) + 1
				elif int(player.get("id", -1)) == loser:
					player["l"] = int(player.get("l", 0)) + 1


static func _open_next_stage(tournament: Dictionary) -> void:
	if int(tournament.get("champion", -1)) >= 0:
		tournament["phase"] = "complete"
		tournament["current_stage"] = -1
		return
	match kind_of(tournament):
		"single":
			_open_single_stage(tournament)
			return
		"swiss":
			_open_swiss_stage(tournament)
			return
		"round_robin":
			_open_round_robin_stage(tournament)
			return
	var upper: Array = tournament.get("upper", [])
	var lower: Array = tournament.get("lower", [])
	if upper.size() == 1 and lower.size() == 1:
		_create_stage(tournament, "final", [int(upper[0]), int(lower[0])])
	elif upper.size() > 1:
		if lower.size() >= 2:
			_create_stage(tournament, "lower", lower)
		else:
			_create_stage(tournament, "upper", upper)
	elif lower.size() > 1:
		_create_stage(tournament, "lower", lower)
	elif upper.size() == 1:
		tournament["champion"] = int(upper[0])
		_open_next_stage(tournament)
	elif lower.size() == 1:
		tournament["champion"] = int(lower[0])
		_open_next_stage(tournament)
	else:
		tournament["phase"] = "complete"
		tournament["current_stage"] = -1


static func _create_stage(tournament: Dictionary, bracket: String, participants: Array) -> void:
	var late_byes: Array = tournament.get("late_entries", []).duplicate()
	tournament["late_entries"] = []
	var entrants: Array = participants.duplicate()
	var byes: Array = late_byes.duplicate()
	if entrants.size() % 2 == 1:
		byes.append(int(entrants.pop_back()))
	var pairs: Array = []
	for i in range(0, entrants.size(), 2):
		pairs.append([int(entrants[i]), int(entrants[i + 1])])
	var stage_participants: Array = participants.duplicate()
	stage_participants.append_array(late_byes)
	_add_stage(tournament, bracket, pairs, byes, stage_participants, late_byes, [])


static func _add_stage(tournament: Dictionary, bracket: String, pairs: Array, byes: Array,
		participants: Array, late_byes: Array, late_joined: Array) -> void:
	var round_number := 1
	for existing: Dictionary in tournament.get("stages", []):
		if String(existing.get("bracket", "")) == bracket:
			round_number += 1
	var stage_id := int(tournament.get("stages", []).size()) + 1
	var stage := {
		"id": stage_id,
		"bracket": bracket,
		"round": round_number,
		"participants": participants,
		"upper_before": tournament.get("upper", []).duplicate(),
		"lower_before": tournament.get("lower", []).duplicate(),
		"eliminated_before": tournament.get("eliminated", []).duplicate(),
		"byes": byes.duplicate(),
		"late_byes": late_byes.duplicate(),
		"late_joined": late_joined.duplicate(),
		"matches": [],
		"complete": false
	}
	for pair: Array in pairs:
		stage["matches"].append({
			"id": "M%d" % (tournament.get("next_match_id", 1)),
			"p1": int(pair[0]),
			"p2": int(pair[1]),
			"p1_wins": 0,
			"p2_wins": 0,
			"games": 0,
			"winner": -1,
			"status": "playing",
			"room_code": "",
			"watch_code": "",
			"watch_status": "",
			"violations": [],
			"manual": false
		})
		tournament["next_match_id"] = int(tournament.get("next_match_id", 1)) + 1
	stage["complete"] = stage["matches"].is_empty()
	var stages: Array = tournament.get("stages", [])
	stages.append(stage)
	tournament["stages"] = stages
	tournament["current_stage"] = stages.size() - 1
	tournament["phase"] = bracket
	if stage["complete"]:
		_complete_if_ready(tournament)


static func _complete_if_ready(tournament: Dictionary) -> void:
	var stages: Array = tournament.get("stages", [])
	var index := int(tournament.get("current_stage", -1))
	if index < 0 or index >= stages.size():
		return
	var stage: Dictionary = stages[index]
	if not _all_complete(stage):
		return
	stage["complete"] = true
	var winners: Array = stage.get("byes", []).duplicate()
	var losers: Array = []
	for game_match: Dictionary in stage.get("matches", []):
		var winner := int(game_match.get("winner", -1))
		if winner < 0:
			return
		winners.append(winner)
		losers.append(int(game_match["p2"]) if winner == int(game_match["p1"]) else int(game_match["p1"]))
	match String(stage["bracket"]):
		"single":
			tournament["upper"] = winners
			var knocked_out: Array = tournament.get("eliminated", []).duplicate()
			knocked_out.append_array(losers)
			tournament["eliminated"] = knocked_out
		"upper":
			tournament["upper"] = winners
			var pool: Array = tournament.get("lower", []).duplicate()
			pool.append_array(losers)
			tournament["lower"] = pool
		"lower":
			tournament["lower"] = winners
			var out: Array = tournament.get("eliminated", []).duplicate()
			out.append_array(losers)
			tournament["eliminated"] = out
		"final":
			var winner := int(winners[0])
			if winner == int(stage["upper_before"][0]):
				tournament["champion"] = winner
			else:
				_create_stage(tournament, "final_reset", [int(stage["upper_before"][0]), int(stage["lower_before"][0])])
				return
		"final_reset":
			tournament["champion"] = int(winners[0])
	if int(tournament.get("champion", -1)) >= 0:
		tournament["phase"] = "complete"
		tournament["current_stage"] = -1
		return
	_open_next_stage(tournament)


static func _open_single_stage(tournament: Dictionary) -> void:
	var alive: Array = tournament.get("upper", [])
	var late: Array = tournament.get("late_entries", [])
	if alive.size() + late.size() <= 1:
		var winner: int = int(alive[0]) if alive.size() == 1 else (int(late[0]) if late.size() == 1 else -1)
		tournament["champion"] = winner
		tournament["phase"] = "complete"
		tournament["current_stage"] = -1
		return
	_create_stage(tournament, "single", alive)


static func _swiss_round_count(player_count: int) -> int:
	var rounds := 1
	while (1 << rounds) < player_count:
		rounds += 1
	return rounds


static func _round_robin_schedule(ids: Array) -> Array:
	var ring: Array = ids.duplicate()
	if ring.size() % 2 == 1:
		ring.append(-1)
	var count := ring.size()
	var rounds: Array = []
	for _r in range(count - 1):
		var pairs: Array = []
		for i in range(count / 2):
			pairs.append([int(ring[i]), int(ring[count - 1 - i])])
		rounds.append(pairs)
		ring.insert(1, ring.pop_back())
	return rounds


static func _open_round_robin_stage(tournament: Dictionary) -> void:
	var schedule: Array = tournament.get("rr_schedule", [])
	var index: int = tournament.get("stages", []).size()
	if index >= schedule.size():
		_finish_by_standings(tournament)
		return
	var pairs: Array = []
	var byes: Array = []
	for pair: Array in schedule[index]:
		if int(pair[0]) < 0:
			byes.append(int(pair[1]))
		elif int(pair[1]) < 0:
			byes.append(int(pair[0]))
		else:
			pairs.append([int(pair[0]), int(pair[1])])
	_add_stage(tournament, "round_robin", pairs, byes, tournament.get("swiss_order", []).duplicate(), [], [])


static func _open_swiss_stage(tournament: Dictionary) -> void:
	var stages: Array = tournament.get("stages", [])
	if stages.size() >= int(tournament.get("swiss_rounds", 1)):
		_finish_by_standings(tournament)
		return
	var joined: Array = tournament.get("late_entries", []).duplicate()
	tournament["late_entries"] = []
	var order: Array = tournament.get("swiss_order", []).duplicate()
	for player_id in joined:
		if not order.has(int(player_id)):
			order.append(int(player_id))
	tournament["swiss_order"] = order
	var ranked: Array = []
	for row: Dictionary in standings(tournament):
		ranked.append(int(row["id"]))
	var played := _played_pairs(tournament)
	var byes: Array = []
	if ranked.size() % 2 == 1:
		var bye_history := _bye_players(tournament)
		var bye_index := ranked.size() - 1
		for i in range(ranked.size() - 1, -1, -1):
			if not bye_history.has(int(ranked[i])):
				bye_index = i
				break
		byes.append(int(ranked[bye_index]))
		ranked.remove_at(bye_index)
	var pairs := _swiss_pairs(ranked, played)
	_add_stage(tournament, "swiss", pairs, byes, order, [], joined)


static func _swiss_pairs(ranked: Array, played: Dictionary) -> Array:
	var result := _pair_recursive(ranked, played, true)
	if result.is_empty():
		result = _pair_recursive(ranked, played, false)
	return result[0] if not result.is_empty() else []


static func _pair_recursive(remaining: Array, played: Dictionary, avoid_repeats: bool) -> Array:
	if remaining.is_empty():
		return [[]]
	var first := int(remaining[0])
	for i in range(1, remaining.size()):
		var other := int(remaining[i])
		if avoid_repeats and played.has(_pair_key(first, other)):
			continue
		var rest: Array = remaining.duplicate()
		rest.remove_at(i)
		rest.remove_at(0)
		var tail := _pair_recursive(rest, played, avoid_repeats)
		if tail.is_empty():
			continue
		var pairs: Array = [[first, other]]
		pairs.append_array(tail[0])
		return [pairs]
	return []


static func _pair_key(a: int, b: int) -> String:
	return "%d-%d" % [mini(a, b), maxi(a, b)]


static func _played_pairs(tournament: Dictionary) -> Dictionary:
	var played := {}
	for stage: Dictionary in tournament.get("stages", []):
		for game_match: Dictionary in stage.get("matches", []):
			played[_pair_key(int(game_match["p1"]), int(game_match["p2"]))] = true
	return played


static func _bye_players(tournament: Dictionary) -> Array:
	var out: Array = []
	for stage: Dictionary in tournament.get("stages", []):
		out.append_array(stage.get("byes", []))
	return out


static func standings(tournament: Dictionary) -> Array:
	var rows := {}
	var order: Array = tournament.get("swiss_order", [])
	for player: Dictionary in tournament.get("players", []):
		var id := int(player["id"])
		rows[id] = {"id": id, "points": 0, "wins": 0, "losses": 0, "game_diff": 0, "buchholz": 0,
			"seed": order.find(id) if order.has(id) else 9999 + id, "opponents": []}
	for stage: Dictionary in tournament.get("stages", []):
		for id in stage.get("byes", []):
			if rows.has(int(id)):
				rows[int(id)]["points"] += 1
		for game_match: Dictionary in stage.get("matches", []):
			var p1 := int(game_match["p1"])
			var p2 := int(game_match["p2"])
			if not rows.has(p1) or not rows.has(p2):
				continue
			if game_match.get("status", "") != "complete":
				continue
			rows[p1]["opponents"].append(p2)
			rows[p2]["opponents"].append(p1)
			var diff := int(game_match.get("p1_wins", 0)) - int(game_match.get("p2_wins", 0))
			rows[p1]["game_diff"] += diff
			rows[p2]["game_diff"] -= diff
			var winner := int(game_match.get("winner", -1))
			var loser := p2 if winner == p1 else p1
			rows[winner]["points"] += 1
			rows[winner]["wins"] += 1
			rows[loser]["losses"] += 1
	for id in rows:
		for opponent in rows[id]["opponents"]:
			rows[id]["buchholz"] += int(rows[opponent]["points"])
	var list: Array = rows.values()
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["points"] != b["points"]:
			return a["points"] > b["points"]
		if a["buchholz"] != b["buchholz"]:
			return a["buchholz"] > b["buchholz"]
		if a["game_diff"] != b["game_diff"]:
			return a["game_diff"] > b["game_diff"]
		return a["seed"] < b["seed"])
	return list


static func _finish_by_standings(tournament: Dictionary) -> void:
	var table := standings(tournament)
	tournament["champion"] = int(table[0]["id"]) if not table.is_empty() else -1
	tournament["phase"] = "complete"
	tournament["current_stage"] = -1


static func _all_complete(stage: Dictionary) -> bool:
	for game_match: Dictionary in stage.get("matches", []):
		if game_match.get("status", "") != "complete":
			return false
	return true

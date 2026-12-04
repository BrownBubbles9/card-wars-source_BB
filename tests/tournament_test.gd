extends SceneTree

const Data = preload("res://scripts/tournament/tournament_data.gd")
const Store = preload("res://scripts/tournament/tournament_store.gd")
const Organizer = preload("res://scripts/ui/tournament_organizer.gd")

class FakeSocial extends RefCounted:
	signal changed
	var link_up := true
	var messages := []
	var response := {}
	var requests := []
	var request_calls := []
	var friend_responses := {}
	var profile_responses := {}

	func say(nick: String, text: String) -> void:
		messages.append({"nick": nick, "text": text})

	func ask(request: Dictionary) -> Dictionary:
		request_calls.append(request)
		if request.get("op") == "s_friend" and friend_responses.has(request.get("nick")):
			return friend_responses[request["nick"]]
		if request.get("op") == "s_profile" and profile_responses.has(request.get("nick")):
			return {"op": "s_profile", "p": profile_responses[request["nick"]]}
		return response


class FakeAccount extends RefCounted:
	var nick := "Organizer"


class PausedSocial extends FakeSocial:
	signal resume_query
	var pause_next := true

	func ask(request: Dictionary) -> Dictionary:
		if request.get("op") == "s_profile" and pause_next:
			pause_next = false
			await resume_query
		return super.ask(request)


class FakeSocialUI extends RefCounted:
	var notes := []
	var dropped := []

	func toast(text: String, _buttons: Array, _seconds: float) -> void:
		notes.append(text)

	func drop_toasts(key: String) -> void:
		dropped.append(key)


class FakeMain extends RefCounted:
	var social := FakeSocial.new()
	var social_ui := FakeSocialUI.new()
	var account := FakeAccount.new()


class TestOrganizer extends Organizer:
	var saves := 0
	var fail_save_on := -1

	func _save() -> bool:
		saves += 1
		return saves != fail_save_on

	func _render() -> void:
		pass

	func _capture_profile_baseline(_match_id: String) -> void:
		pass


class FakeObserver extends Node:
	var violations := []
	var data := {}
	var game_id := 42
	var status := "watching"

	func stop() -> void:
		pass


func _initialize() -> void:
	_run()


func _play_all(t: Dictionary, p1_wins_always := true) -> int:
	var matches_played := 0
	var guard := 0
	while String(t["phase"]) != "complete" and guard < 100:
		guard += 1
		for match: Dictionary in Data.active_matches(t).duplicate():
			if match["status"] != "playing":
				continue
			var winner := int(match["p1"]) if p1_wins_always else int(match["p2"])
			while match["status"] == "playing":
				assert(Data.record_game(t, String(match["id"]), winner))
			matches_played += 1
	return matches_played


func _make(kind: String, wins: int, count: int) -> Dictionary:
	var t := Data.create(kind, kind, wins)
	for i in count:
		assert(Data.add_player(t, "P%d" % i) == "")
	assert(Data.start(t))
	return t


func _test_formats() -> void:
	var single := _make("single", 1, 5)
	assert(single["phase"] == "single" and Data.wins_needed(single) == 1)
	assert(Data.can_add_late_player(single))
	assert(Data.add_late_player(single, "Late") == "")
	assert(_play_all(single) == 5)
	assert(int(single["champion"]) >= 0)

	var rr := _make("round_robin", 2, 5)
	assert(not Data.can_add_late_player(rr))
	assert(_play_all(rr) == 10)
	assert(rr["stages"].size() == 5)
	var table := Data.standings(rr)
	assert(table.size() == 5 and int(rr["champion"]) == int(table[0]["id"]))

	var swiss := _make("swiss", 1, 6)
	assert(int(swiss["swiss_rounds"]) == 3)
	assert(Data.add_late_player(swiss, "Late") == "")
	assert(_play_all(swiss) >= 9)
	assert(swiss["stages"].size() == 3 and int(swiss["champion"]) >= 0)
	var seen := {}
	for stage: Dictionary in swiss["stages"]:
		for m: Dictionary in stage["matches"]:
			var key := "%d-%d" % [mini(int(m["p1"]), int(m["p2"])), maxi(int(m["p1"]), int(m["p2"]))]
			assert(not seen.has(key))
			seen[key] = true

	var edited := _make("single", 1, 4)
	var first: Dictionary = Data.active_matches(edited)[0]
	assert(Data.set_result(edited, String(first["id"]), int(first["p2"])))
	assert(first["p2_wins"] == 1 and first["p1_wins"] == 0)


func _test_round_room_requests() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 2, 10)
	organizer._running = true
	var matches := Data.active_matches(organizer.tournament)
	matches[1]["room_code"] = "ABCD"
	matches[2]["room_status"] = "awaiting_code"
	matches[3]["status"] = "complete"
	organizer.m.social.link_up = false
	organizer._request_round_room_codes()
	assert(organizer.m.social.messages.is_empty() and organizer.saves == 0)
	organizer.m.social.link_up = true
	organizer._request_round_room_codes()
	assert(organizer.m.social.messages.size() == 2 and organizer.saves == 1)
	assert(organizer.m.social.messages[0]["nick"] == Data.player_name(organizer.tournament, int(matches[0]["p1"])))
	assert(matches[0]["room_status"] == "awaiting_code")
	assert(organizer.m.social.messages[1]["nick"] == Data.player_name(organizer.tournament, int(matches[4]["p1"])))
	assert(matches[4]["room_status"] == "awaiting_code")
	organizer._request_round_room_codes()
	assert(organizer.m.social.messages.size() == 2 and organizer.saves == 1)
	var p1 := Data.player_name(organizer.tournament, int(matches[0]["p1"]))
	var p2 := Data.player_name(organizer.tournament, int(matches[0]["p2"]))
	organizer._on_social_message(p1, {"live": true, "text": "AB12"})
	assert(matches[0]["room_code"] == "AB12" and matches[0]["room_status"] == "forwarded")
	assert(organizer.m.social.messages.size() == 3 and organizer.m.social.messages[2]["nick"] == p2)
	organizer._status.free()
	organizer.free()


func _test_round_readiness() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 1, 5)
	organizer._running = true
	var stage: Dictionary = organizer.tournament["stages"][0]
	var matches: Array = Data.active_matches(organizer.tournament)
	var p1 := Data.player_name(organizer.tournament, int(matches[0]["p1"]))
	var bye := int(stage["byes"][0])
	var bye_nick := Data.player_name(organizer.tournament, bye)
	var pair_label := Label.new()
	organizer._match_rows[String(matches[0]["id"])] = {"readiness": pair_label}
	organizer._readiness_byes = Label.new()
	matches[0]["room_status"] = "awaiting_code"
	organizer._on_social_message(p1, {"live": true, "text": "+"})
	assert(stage.get("readiness", {}).is_empty())
	organizer.m.social.link_up = false
	organizer._request_round_readiness()
	assert(organizer.m.social.messages.is_empty() and organizer.saves == 0)
	organizer.m.social.link_up = true
	organizer._request_round_readiness()
	assert(organizer.m.social.messages.size() == 5 and organizer.saves == 1)
	assert(organizer._readiness_text(stage, bye) == "ожидается ответ")
	assert(pair_label.text.contains(p1 + " — ожидается ответ"))
	assert(organizer._readiness_byes.text.contains(bye_nick + " — ожидается ответ"))
	organizer._on_social_message("unknown", {"live": true, "text": "+"})
	organizer._on_social_message(p1, {"live": false, "text": "+"})
	organizer._on_social_message(p1, {"live": true, "me": true, "text": "+"})
	organizer._on_social_message(p1, {"live": true, "text": "+ please"})
	assert(organizer._readiness_text(stage, int(matches[0]["p1"])) == "ожидается ответ")
	organizer._on_social_message(p1, {"live": true, "text": " + "})
	organizer._on_social_message(bye_nick, {"live": true, "text": "+"})
	assert(organizer._readiness_text(stage, int(matches[0]["p1"])) == "готов")
	assert(organizer._readiness_text(stage, bye) == "готов")
	assert(pair_label.text.contains(p1 + " — готов"))
	assert(organizer._readiness_byes.text.contains(bye_nick + " — готов"))
	assert(matches[0]["room_status"] == "awaiting_code")
	organizer._on_social_message(p1, {"live": true, "text": "AB12"})
	assert(matches[0]["room_code"] == "AB12")
	var count: int = organizer.m.social.messages.size()
	organizer._request_round_readiness()
	assert(organizer.m.social.messages.size() == count + 3)
	assert(Store.save(organizer.tournament) == OK)
	var restored := Store.load_tournament(String(organizer.tournament["id"]))
	assert(restored["stages"][0]["readiness"][str(bye)] == "ready")
	assert(DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s.json" % [Store.DIR, organizer.tournament["id"]])) == OK)
	for game_match: Dictionary in matches.duplicate():
		assert(Data.record_game(organizer.tournament, String(game_match["id"]), int(game_match["p1"])))
	var next_stage: Dictionary = organizer._current_stage()
	assert(not next_stage.is_empty() and next_stage != stage)
	assert(organizer._readiness_text(next_stage, bye) == "не запрошено")
	organizer._on_social_message(bye_nick, {"live": true, "text": "+"})
	assert(organizer._readiness_text(next_stage, bye) == "не запрошено")
	pair_label.free()
	organizer._readiness_byes.free()
	organizer._status.free()
	organizer.free()


func _test_phone_requests() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 1, 3)
	organizer._running = true
	var stage: Dictionary = organizer._current_stage()
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var p1 := int(game_match["p1"])
	var p2 := int(game_match["p2"])
	var bye := int(stage["byes"][0])
	var p1_name := Data.player_name(organizer.tournament, p1)
	var p2_name := Data.player_name(organizer.tournament, p2)
	var bye_name := Data.player_name(organizer.tournament, bye)
	var pair_label := Label.new()
	organizer._match_rows[String(game_match["id"])] = {"readiness": pair_label}
	organizer._readiness_byes = Label.new()
	organizer.m.social.link_up = false
	organizer._request_round_phone()
	assert(organizer.m.social.messages.is_empty() and organizer.saves == 0)
	organizer.m.social.link_up = true
	organizer._request_round_readiness()
	organizer._request_round_phone()
	assert(organizer.m.social.messages.size() == 3)
	assert(organizer._phone_text(stage, p1) == "не запрошено")
	organizer._on_social_message(p1_name, {"live": true, "text": "+"})
	organizer._request_round_phone()
	assert(organizer.m.social.messages.size() == 4)
	assert(organizer._phone_text(stage, p1) == "ожидается ответ")
	assert(pair_label.text.contains(p1_name + " — ожидается ответ"))
	organizer._on_social_message(p1_name, {"live": true, "text": "-"})
	assert(organizer._phone_text(stage, p1) == "не с телефона")
	assert(organizer._readiness_text(stage, p1) == "готов")
	organizer._on_social_message(p2_name, {"live": true, "text": "+"})
	organizer._on_social_message(bye_name, {"live": true, "text": "+"})
	organizer._request_round_phone()
	assert(organizer.m.social.messages.size() == 6)
	organizer._on_social_message(p2_name, {"live": false, "text": "+"})
	organizer._on_social_message("unknown", {"live": true, "text": "+"})
	assert(organizer._phone_text(stage, p2) == "ожидается ответ")
	organizer._on_social_message(p2_name, {"live": true, "text": " + "})
	organizer._on_social_message(bye_name, {"live": true, "text": "-"})
	assert(organizer._phone_text(stage, p2) == "с телефона")
	assert(organizer._phone_text(stage, bye) == "не с телефона")
	assert(pair_label.text.contains(p2_name + " — с телефона"))
	assert(organizer._readiness_byes.text.contains("устройство: не с телефона"))
	assert(Store.save(organizer.tournament) == OK)
	var restored := Store.load_tournament(String(organizer.tournament["id"]))
	assert(restored["stages"][0]["phones"][str(p2)] == "phone")
	assert(DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s.json" % [Store.DIR, organizer.tournament["id"]])) == OK)
	organizer._request_round_phone()
	assert(organizer.m.social.messages.size() == 6)
	pair_label.free()
	organizer._readiness_byes.free()
	organizer._status.free()
	organizer.free()

	var second := TestOrganizer.new()
	second.m = FakeMain.new()
	second._status = Label.new()
	second.tournament = _make("single", 1, 2)
	second._running = true
	var second_stage := second._current_stage()
	second._request_round_phone()
	second._request_round_readiness()
	assert(second.m.social.messages.size() == 2)
	var id := int(Data.active_matches(second.tournament)[0]["p1"])
	assert(second._readiness_text(second_stage, id) == "не запрошено")
	second._on_social_message(Data.player_name(second.tournament, id), {"live": true, "text": "+"})
	assert(second._phone_text(second_stage, id) == "с телефона")
	assert(second._readiness_text(second_stage, id) == "не запрошено")
	second._request_round_readiness()
	assert(second.m.social.messages.size() == 3)
	second._status.free()
	second.free()


func _test_friend_invitations() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer._running = true
	organizer.tournament = Data.create("Invites")
	organizer._friend_names.assign(["Alice", "BOB", "alice", "Carol"])
	assert(Data.add_player(organizer.tournament, "carol") == "")
	organizer.m.social.link_up = false
	organizer._invite_friends()
	assert(organizer.m.social.messages.is_empty())
	organizer.m.social.link_up = true
	organizer._invite_friends()
	assert(organizer.m.social.messages.size() == 2 and organizer.saves == 1)
	assert(organizer.tournament["invitations"].size() == 2)
	organizer._invite_friends()
	assert(organizer.m.social.messages.size() == 2)
	organizer._on_social_message("Alice", {"live": false, "text": "+"})
	organizer._on_social_message("Alice", {"live": true, "me": true, "text": "+"})
	organizer._on_social_message("Stranger", {"live": true, "text": "+"})
	assert(organizer.tournament["players"].size() == 1)
	organizer._on_social_message("ALICE", {"live": true, "text": " + "})
	assert(organizer.tournament["players"].size() == 2)
	assert(organizer.tournament["invitations"]["alice"]["status"] == "accepted")
	organizer._on_social_message("Alice", {"live": true, "text": "+"})
	assert(organizer.tournament["players"].size() == 2)
	assert(Store.save(organizer.tournament) == OK)
	var restored := Store.load_tournament(String(organizer.tournament["id"]))
	assert(restored["invitations"]["bob"]["status"] == "waiting")
	assert(DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s.json" % [Store.DIR, organizer.tournament["id"]])) == OK)
	organizer._on_social_message("Bob", {"live": true, "text": "+"})
	assert(organizer.tournament["players"].size() == 3)
	organizer._status.free()
	organizer.free()

	var fetched := TestOrganizer.new()
	fetched.m = FakeMain.new()
	fetched._status = Label.new()
	fetched._running = true
	fetched.tournament = Data.create("Fetched")
	fetched.m.social.response = {"op": "s_friends", "players": [
		{"nick": "Online", "st": "on"}, {"nick": "Offline", "st": "off"}],
		"requests": [{"nick": "NotFriend"}]}
	fetched._load_friends(true)
	assert(fetched.m.social.request_calls.size() == 1 and fetched.m.social.request_calls[0]["op"] == "s_friends")
	assert(fetched.m.social.messages.size() == 2 and not fetched.tournament["invitations"].has("notfriend"))
	fetched._add_player_nick("Online")
	assert(fetched.tournament["invitations"]["online"]["status"] == "accepted")
	fetched._on_social_message("Online", {"live": true, "text": "+"})
	assert(fetched.tournament["players"].size() == 1)
	fetched.m.social.response = {"op": "s_error", "r": "timeout"}
	fetched._load_friends(true)
	assert(fetched.m.social.messages.size() == 2 and fetched._status.text.contains("Не удалось загрузить друзей"))
	fetched._status.free()
	fetched.free()

	var late := TestOrganizer.new()
	late.m = FakeMain.new()
	late._status = Label.new()
	late._running = true
	late.tournament = Data.create("Late")
	for nick in ["P1", "P2", "P3", "P4"]:
		assert(Data.add_player(late.tournament, nick) == "")
	late._friend_names.assign(["Guest"])
	late._invite_friends()
	assert(Data.start(late.tournament))
	late._on_social_message("Guest", {"live": true, "text": "+"})
	assert(late.tournament["players"].size() == 5)
	assert(late.tournament["invitations"]["guest"]["status"] == "accepted")
	assert(late.tournament["late_entries"].size() == 1)
	late._status.free()
	late.free()

	var closed := TestOrganizer.new()
	closed.m = FakeMain.new()
	closed._status = Label.new()
	closed._running = true
	closed.tournament = Data.create("Closed", "round_robin")
	for nick in ["P1", "P2"]:
		assert(Data.add_player(closed.tournament, nick) == "")
	closed._friend_names.assign(["Guest"])
	closed._invite_friends()
	assert(Data.start(closed.tournament))
	closed._on_social_message("Guest", {"live": true, "text": "+"})
	assert(closed.tournament["players"].size() == 2)
	assert(closed.tournament["invitations"]["guest"]["status"] == "closed")
	assert(closed._status.text.contains("Не удалось добавить"))
	closed._status.free()
	closed.free()


func _test_auto_accept_friends() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.m.social.requests.assign(["Alice", "Bob"])
	organizer.m.social.friend_responses = {
		"Alice": {"op": "s_done", "r": "", "fr": "friend"},
		"Bob": {"op": "s_error", "r": "rate"}
	}
	organizer._accept_friend_requests()
	assert(organizer.m.social.request_calls.is_empty())
	organizer._running = true
	organizer.m.social.link_up = false
	organizer._accept_friend_requests()
	assert(organizer.m.social.request_calls.is_empty())
	organizer.m.social.link_up = true
	organizer._accept_friend_requests()
	assert(organizer.m.social.request_calls.size() == 2)
	assert(organizer.m.social.request_calls[0] == {"op": "s_friend", "nick": "Alice", "act": "accept"})
	assert(organizer.m.social.requests == ["Bob"] and organizer._friend_names.has("Alice"))
	assert(organizer.m.social_ui.dropped == ["friend:Alice"])
	assert(organizer.m.social_ui.notes.size() == 2)
	organizer._accept_friend_requests()
	assert(organizer.m.social.request_calls.size() == 2)
	organizer._friend_retry_at["bob"] = 0
	organizer.m.social.friend_responses["Bob"] = {"op": "s_friend", "r": "", "fr": "friend"}
	organizer._accept_friend_requests()
	assert(organizer.m.social.requests.is_empty() and organizer._friend_names.has("Bob"))
	organizer.m.social.requests.append("Carol")
	organizer.m.social.friend_responses["Carol"] = {"op": "unexpected"}
	organizer._accept_friend_requests()
	assert(organizer.m.social.requests == ["Carol"])
	assert(organizer.m.social_ui.notes[-1].contains("Некорректный ответ"))
	organizer._status.free()
	organizer.free()


func _test_bracket_graph() -> void:
	var organizer := TestOrganizer.new()
	organizer.tournament = _make("single", 1, 4)
	var first_matches := Data.active_matches(organizer.tournament).duplicate()
	var graph := organizer._bracket_graph(organizer.tournament["stages"])
	assert(graph["nodes"].size() == 2 and graph["links"].is_empty())
	for game_match: Dictionary in first_matches:
		assert(Data.record_game(organizer.tournament, String(game_match["id"]), int(game_match["p1"])))
	graph = organizer._bracket_graph(organizer.tournament["stages"])
	assert(graph["nodes"].size() == 3 and graph["links"].size() == 2)
	for link: Dictionary in graph["links"]:
		assert(link["outcome"] == "winner")
		assert(int(graph["nodes"][link["from"]]["match"]["winner"]) == int(link["player"]))
		assert(link["to"] == 2)
	var final_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	assert(Data.edit_pair(organizer.tournament, String(final_match["id"]), int(final_match["p2"]), int(final_match["p1"])))
	graph = organizer._bracket_graph(organizer.tournament["stages"])
	for link: Dictionary in graph["links"]:
		var seat := "p1" if int(link["seat"]) == 0 else "p2"
		assert(int(final_match[seat]) == int(link["player"]))
	organizer.tournament = _make("double", 1, 4)
	for game_match: Dictionary in Data.active_matches(organizer.tournament).duplicate():
		assert(Data.record_game(organizer.tournament, String(game_match["id"]), int(game_match["p1"])))
	graph = organizer._bracket_graph(organizer.tournament["stages"])
	assert(graph["links"].size() == 2)
	for link: Dictionary in graph["links"]:
		assert(link["outcome"] == "loser")
	organizer.tournament = _make("single", 1, 3)
	var bye: int = organizer.tournament["stages"][0]["byes"][0]
	var only_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	assert(Data.record_game(organizer.tournament, String(only_match["id"]), int(only_match["p1"])))
	graph = organizer._bracket_graph(organizer.tournament["stages"])
	var bye_links := 0
	for link: Dictionary in graph["links"]:
		if int(link["player"]) == bye:
			assert(link["outcome"] == "bye")
			bye_links += 1
	assert(bye_links == 1)
	organizer._content = VBoxContainer.new()
	organizer._elimination_graph(organizer.tournament["stages"])
	assert(organizer._content.get_child_count() == 2)
	var scroll: ScrollContainer = organizer._content.get_child(1)
	var canvas: Control = scroll.get_child(0)
	assert(canvas.get_child(0).links.size() == graph["links"].size())
	assert(canvas.get_child_count() == 1 + organizer.tournament["stages"].size() + graph["nodes"].size())
	organizer._content.free()
	organizer.free()


func _test_message_queue() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 1, 3)
	organizer.m.social.link_up = false
	organizer._broadcast_to_players("")
	organizer._broadcast_to_players("x".repeat(201))
	assert(organizer.tournament.get("pending_messages", []).is_empty())
	organizer._broadcast_to_players("Всем привет!")
	var pending: Array = organizer.tournament["pending_messages"]
	assert(pending.size() == 3)
	for message: Dictionary in pending:
		assert(message["text"] == "Всем привет!")
	organizer._flush_pending_messages()
	assert(organizer.m.social.messages.is_empty() and pending.size() == 3)
	assert(Store.save(organizer.tournament) == OK)
	var restored := Store.load_tournament(String(organizer.tournament["id"]))
	assert(restored["pending_messages"] == pending)
	assert(DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s.json" % [Store.DIR, organizer.tournament["id"]])) == OK)
	organizer.tournament = restored
	pending = organizer.tournament["pending_messages"]
	organizer.m.social.link_up = true
	organizer.m.account.nick = "Another"
	organizer._flush_pending_messages()
	assert(organizer.m.social.messages.is_empty() and pending.size() == 3)
	organizer.m.account.nick = "Organizer"
	organizer.fail_save_on = organizer.saves + 1
	organizer._flush_pending_messages()
	assert(organizer.m.social.messages.is_empty() and pending.size() == 3)
	organizer.fail_save_on = -1
	for _i in 3:
		organizer._flush_pending_messages()
	assert(pending.is_empty() and organizer.m.social.messages.size() == 3)
	for i in 3:
		assert(organizer.m.social.messages[i]["nick"] == organizer.tournament["players"][i]["nick"])
		assert(organizer.m.social.messages[i]["text"] == "Всем привет!")
	organizer._broadcast_to_players("Повтор при ошибке сохранения")
	organizer.fail_save_on = organizer.saves + 2
	organizer._flush_pending_messages()
	assert(pending.size() == 3 and organizer.m.social.messages.size() == 4)
	organizer.fail_save_on = -1
	organizer._flush_pending_messages()
	assert(pending.size() == 2 and organizer.m.social.messages.size() == 5)
	organizer._status.free()
	organizer.free()


func _test_round_notifications() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 2, 4)
	var stage: Dictionary = organizer.tournament["stages"][0]
	var matches: Array = Data.active_matches(organizer.tournament).duplicate()
	var controls := HBoxContainer.new()
	organizer._add_manual_score_controls(controls, String(matches[0]["id"]))
	organizer._add_manual_score_controls(controls, String(matches[1]["id"]))
	for button_index in [1, 3]:
		var button: Button = controls.get_child(button_index)
		button.pressed.disconnect(button.pressed.get_connections()[0]["callable"])
	controls.get_child(0).select(1)
	controls.get_child(1).pressed.emit()
	assert(organizer.tournament.get("pending_messages", []).is_empty())
	controls.get_child(3).pressed.emit()
	var pending: Array = organizer.tournament["pending_messages"]
	assert(pending.size() == 4 and stage["complete"])
	for message: Dictionary in pending:
		var is_p1: bool = message["nick"] == Data.player_name(organizer.tournament, int(matches[0]["p1"]))
		var is_p2: bool = message["nick"] == Data.player_name(organizer.tournament, int(matches[0]["p2"]))
		if is_p1:
			assert(message["text"].contains("победа") and message["text"].contains("(2:1)"))
		if is_p2:
			assert(message["text"].contains("поражение") and message["text"].contains("(1:2)"))
			assert(message["text"].contains("выбыли"))
	organizer._queue_round_results(stage)
	assert(pending.size() == 4)
	organizer._queue_message("P0", "Старый результат", "round:2:0")
	organizer._queue_message("P0", "Старое нарушение", "violation:M3:42:card:0:1")
	organizer._queue_message("P0", "Личное сообщение")
	organizer._apply_manual_result(String(matches[0]["id"]), int(matches[0]["p2"]), 0)
	assert(pending.size() == 5)
	assert(pending[-1]["text"] == "Личное сообщение")
	var corrected := false
	for message: Dictionary in pending:
		if message["nick"] == Data.player_name(organizer.tournament, int(matches[0]["p2"])):
			assert(message["text"].contains("Уточнение:") and message["text"].contains("победа"))
			corrected = true
	assert(corrected)
	organizer._discard_pending_prefixes(["round:", "violation:"])
	assert(pending.size() == 1 and pending[0]["text"] == "Личное сообщение")
	controls.free()
	organizer._status.free()
	organizer.free()


func _test_round_notification_formats() -> void:
	for kind in ["double", "round_robin", "swiss", "single"]:
		var organizer := TestOrganizer.new()
		organizer.m = FakeMain.new()
		organizer._status = Label.new()
		organizer.tournament = _make(kind, 1, 3 if kind == "single" else 4)
		var stage: Dictionary = organizer.tournament["stages"][0]
		var matches: Array = Data.active_matches(organizer.tournament).duplicate()
		for game_match: Dictionary in matches:
			assert(Data.record_game(organizer.tournament, String(game_match["id"]), int(game_match["p1"])))
		organizer._queue_round_results(stage)
		var pending: Array = organizer.tournament["pending_messages"]
		assert(pending.size() == stage["participants"].size())
		if kind == "single":
			var bye_nick := Data.player_name(organizer.tournament, int(stage["byes"][0]))
			for message: Dictionary in pending:
				if message["nick"] == bye_nick:
					assert(message["text"].contains("BYE") and message["text"].contains("продолжаете"))
		else:
			var loser_nick := Data.player_name(organizer.tournament, int(matches[0]["p2"]))
			for message: Dictionary in pending:
				if message["nick"] == loser_nick:
					assert(message["text"].contains("поражение") and message["text"].contains("продолжаете"))
		organizer._status.free()
		organizer.free()
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("round_robin", 1, 2)
	var stage: Dictionary = organizer.tournament["stages"][0]
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	assert(Data.record_game(organizer.tournament, String(game_match["id"]), int(game_match["p1"])))
	organizer._queue_round_results(stage)
	for message: Dictionary in organizer.tournament["pending_messages"]:
		assert(message["text"].contains("Турнир завершён"))
	organizer._status.free()
	organizer.free()


func _test_observer_notifications() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 1, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var match_id := String(game_match["id"])
	var p1 := Data.player_name(organizer.tournament, int(game_match["p1"]))
	var p2 := Data.player_name(organizer.tournament, int(game_match["p2"]))
	var observer := FakeObserver.new()
	root.add_child(observer)
	organizer._observers[match_id] = observer
	observer.violations = [
		{"kind": "card", "id": "test_card", "player": 1, "step": 3},
		{"kind": "hero", "id": "test_hero", "player": 1, "step": -1}
	]
	observer.data = {"nicks": [p2, "unknown"]}
	organizer._on_observer_changed(match_id)
	assert(game_match["violations"].is_empty() and organizer.tournament.get("pending_messages", []).is_empty())
	observer.data = {"nicks": [p2, p1]}
	organizer._on_observer_changed(match_id)
	organizer._on_observer_changed(match_id)
	var pending: Array = organizer.tournament["pending_messages"]
	assert(pending.size() == 2)
	assert(game_match["violations"][0]["nick"] == p1)
	for message: Dictionary in pending:
		assert(message["nick"] == p1)
	assert(pending[0]["text"].contains("карт") and pending[1]["text"].contains("герой"))
	organizer._on_game_finished(match_id, "", 42, 1, [p2, p1])
	assert(int(game_match["winner"]) == int(game_match["p2"]) and pending.size() == 4)
	assert(game_match["violations"][0]["notification_queued"])
	organizer.m.social.link_up = false
	organizer._flush_pending_messages()
	assert(pending.size() == 4 and organizer.m.social.messages.is_empty())
	organizer.m.social.link_up = true
	organizer._flush_pending_messages()
	assert(organizer.m.social.messages[0]["nick"] == p1 and pending.size() == 3)
	organizer._status.free()
	organizer.free()


func _test_both_violation_review() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 2, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var match_id := String(game_match["id"])
	var names := [Data.player_name(organizer.tournament, int(game_match["p1"])),
		Data.player_name(organizer.tournament, int(game_match["p2"]))]
	var first := FakeObserver.new()
	root.add_child(first)
	first.violations = [
		{"kind": "card", "id": "test_card", "player": 0, "step": 3},
		{"kind": "hero", "id": "test_hero", "player": 1, "step": -1}
	]
	organizer._observers[match_id] = first
	organizer._on_game_finished(match_id, "", 42, 0, names)
	assert(game_match.has("review_game") and game_match["status"] == "playing" and game_match["games"] == 0)
	assert(organizer.tournament["pending_messages"].size() == 2)
	organizer._on_game_finished(match_id, "", 42, 0, names)
	assert(game_match["games"] == 0)
	organizer._resolve_review_game(match_id, int(game_match["p1"]))
	assert(not game_match.has("review_game") and game_match["p1_wins"] == 1)
	var second := FakeObserver.new()
	root.add_child(second)
	second.game_id = 43
	organizer._observers[match_id] = second
	organizer._on_game_finished(match_id, "", 43, 0, names)
	var pending: Array = organizer.tournament["pending_messages"]
	assert(pending.size() == 4)
	assert(not pending[2]["text"].contains("Предварительно") and not pending[3]["text"].contains("Предварительно"))
	organizer._status.free()
	organizer.free()


func _test_profile_notification() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 1, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var p1 := Data.player_name(organizer.tournament, int(game_match["p1"]))
	var p2 := Data.player_name(organizer.tournament, int(game_match["p2"]))
	game_match["profile_baseline"] = {"p1": {"w": 0, "l": 0}, "p2": {"w": 0, "l": 0}}
	organizer.m.social.profile_responses = {p1: {"w": 1, "l": 0}, p2: {"w": 0, "l": 1}}
	organizer._check_profile_match(game_match)
	assert(game_match["status"] == "playing" and game_match["games"] == 0)
	assert(game_match["profile_pending"] == {"p1": 1, "p2": 0})
	assert(organizer.tournament.get("pending_messages", []).is_empty())
	var controls := VBoxContainer.new()
	organizer._add_result_review_controls(controls, game_match)
	var actions: HBoxContainer = controls.get_child(1)
	var confirm: Button = actions.get_child(0)
	confirm.pressed.disconnect(confirm.pressed.get_connections()[0]["callable"])
	confirm.pressed.emit()
	assert(organizer.tournament["pending_messages"].size() == 2)
	assert(game_match["result_source"] == "profile_confirmed" and organizer.tournament["phase"] == "complete")
	for message: Dictionary in organizer.tournament["pending_messages"]:
		assert(not message["text"].contains("Предварительно"))
	controls.free()
	organizer._status.free()
	organizer.free()


func _test_observer_pair_validation() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 1, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var match_id := String(game_match["id"])
	var p1 := Data.player_name(organizer.tournament, int(game_match["p1"]))
	var p2 := Data.player_name(organizer.tournament, int(game_match["p2"]))
	var observer := FakeObserver.new()
	root.add_child(observer)
	organizer._observers[match_id] = observer
	observer.violations = [{"kind": "card", "id": "test_card", "player": 0, "step": 3}]
	observer.data = {"nicks": [p1, "Other"]}
	organizer._on_observer_changed(match_id)
	organizer._on_game_finished(match_id, "", 42, 0, [p1, "Other"])
	organizer._on_game_finished(match_id, "", 42, 0, [p1, p1])
	organizer._on_game_finished(match_id, "", 42, 0, [p1, p2, "Other"])
	assert(game_match["games"] == 0 and game_match["violations"].is_empty())
	assert(organizer.tournament.get("pending_messages", []).is_empty())
	observer.violations = []
	organizer._on_game_finished(match_id, "", 42, 0, [p2.to_lower(), p1.to_lower()])
	assert(game_match["winner"] == game_match["p2"] and organizer.tournament["phase"] == "complete")
	organizer._status.free()
	organizer.free()


func _test_stats_observer_deduplication() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 2, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var match_id := String(game_match["id"])
	var p1 := Data.player_name(organizer.tournament, int(game_match["p1"]))
	var p2 := Data.player_name(organizer.tournament, int(game_match["p2"]))
	game_match["profile_baseline"] = {"p1": {"w": 0, "l": 0}, "p2": {"w": 0, "l": 0}}
	organizer.m.social.profile_responses = {p1: {"w": 1, "l": 0}, p2: {"w": 0, "l": 1}}
	organizer._check_profile_match(game_match)
	assert(game_match["profile_pending"] == {"p1": 1, "p2": 0} and game_match["games"] == 0)
	assert(Store.save(organizer.tournament) == OK)
	var restored := Store.load_tournament(String(organizer.tournament["id"]))
	var restored_proposal: Dictionary = Data.find_match(restored, match_id)["profile_pending"]
	assert(int(restored_proposal["p1"]) == 1 and int(restored_proposal["p2"]) == 0)
	assert(DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s.json" % [Store.DIR, organizer.tournament["id"]])) == OK)
	organizer._confirm_profile_result(match_id)
	assert(game_match["games"] == 0)
	organizer._on_game_finished(match_id, "", 42, 0, [p1, p2])
	assert(game_match["p1_wins"] == 1 and game_match["status"] == "playing")
	assert(not game_match.has("profile_pending"))
	organizer._check_profile_match(game_match)
	assert(game_match["p1_wins"] == 1 and not game_match.has("profile_pending"))
	organizer.m.social.profile_responses = {p1: {"w": 2, "l": 0}, p2: {"w": 0, "l": 2}}
	organizer._check_profile_match(game_match)
	assert(game_match["profile_pending"] == {"p1": 2, "p2": 0})
	assert(game_match["status"] == "playing" and organizer.tournament.get("pending_messages", []).is_empty())
	organizer._confirm_profile_result(match_id)
	assert(game_match["p1_wins"] == 2 and organizer.tournament["phase"] == "complete")
	assert(organizer.tournament["pending_messages"].size() == 2)
	organizer._status.free()
	organizer.free()


func _test_legacy_profile_review() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 2, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var match_id := String(game_match["id"])
	var p1 := Data.player_name(organizer.tournament, int(game_match["p1"]))
	var p2 := Data.player_name(organizer.tournament, int(game_match["p2"]))
	game_match["p1_wins"] = 1
	game_match["games"] = 1
	game_match["profile_applied"] = {"p1": 1, "p2": 0}
	organizer._on_game_finished(match_id, "", 42, 0, [p1, p2])
	assert(game_match["review_game"]["reason"] == "legacy_profile" and game_match["p1_wins"] == 1)
	assert(Store.save(organizer.tournament) == OK)
	var saved_id := String(organizer.tournament["id"])
	organizer.tournament = Store.load_tournament(saved_id)
	game_match = Data.find_match(organizer.tournament, match_id)
	assert(DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s.json" % [Store.DIR, saved_id])) == OK)
	organizer._resolve_review_game(match_id, -1)
	assert(game_match["p1_wins"] == 1 and not game_match.has("review_game"))
	organizer._on_game_finished(match_id, "", 42, 0, [p1, p2])
	assert(not game_match.has("review_game"))
	organizer._on_game_finished(match_id, "", 43, 0, [p1, p2])
	assert(game_match.has("review_game") and game_match["p1_wins"] == 1)
	organizer._resolve_review_game(match_id, int(game_match["p1"]))
	assert(game_match["p1_wins"] == 2 and game_match["status"] == "complete")
	organizer._status.free()
	organizer.free()


func _test_rejected_profile_proposal() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 2, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var p1 := Data.player_name(organizer.tournament, int(game_match["p1"]))
	var p2 := Data.player_name(organizer.tournament, int(game_match["p2"]))
	game_match["profile_baseline"] = {"p1": {"w": 0, "l": 0}, "p2": {"w": 0, "l": 0}}
	organizer.m.social.profile_responses = {p1: {"w": 1, "l": 0}, p2: {"w": 0, "l": 1}}
	organizer._check_profile_match(game_match)
	var controls := VBoxContainer.new()
	organizer._add_result_review_controls(controls, game_match)
	var actions: HBoxContainer = controls.get_child(1)
	var reject: Button = actions.get_child(0)
	reject.pressed.disconnect(reject.pressed.get_connections()[0]["callable"])
	reject.pressed.emit()
	assert(not game_match.has("profile_pending") and game_match["games"] == 0)
	organizer._check_profile_match(game_match)
	assert(not game_match.has("profile_pending"))
	organizer.m.social.profile_responses = {p1: {"w": 2, "l": 0}, p2: {"w": 0, "l": 2}}
	organizer._check_profile_match(game_match)
	assert(game_match["profile_pending"] == {"p1": 2, "p2": 0} and not game_match.has("profile_rejected"))
	controls.free()
	organizer._status.free()
	organizer.free()


func _test_legacy_disputed_result() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 2, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var match_id := String(game_match["id"])
	var names := [Data.player_name(organizer.tournament, int(game_match["p1"])),
		Data.player_name(organizer.tournament, int(game_match["p2"]))]
	game_match["p1_wins"] = 1
	game_match["games"] = 1
	game_match["result_review_required"] = true
	organizer._on_game_finished(match_id, "", 42, 0, names)
	assert(game_match["games"] == 1 and game_match["status"] == "playing")
	var controls := VBoxContainer.new()
	organizer._add_result_review_controls(controls, game_match)
	var button: Button = controls.get_child(1)
	button.pressed.disconnect(button.pressed.get_connections()[0]["callable"])
	button.pressed.emit()
	assert(not game_match.has("result_review_required"))
	organizer._on_game_finished(match_id, "", 42, 0, names)
	assert(game_match["p1_wins"] == 2 and game_match["status"] == "complete")
	controls.free()
	organizer._status.free()
	organizer.free()


func _test_profile_request_race() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer.m.social = PausedSocial.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 1, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var match_id := String(game_match["id"])
	var p1 := Data.player_name(organizer.tournament, int(game_match["p1"]))
	var p2 := Data.player_name(organizer.tournament, int(game_match["p2"]))
	game_match["profile_baseline"] = {"p1": {"w": 0, "l": 0}, "p2": {"w": 0, "l": 0}}
	organizer.m.social.profile_responses = {p1: {"w": 1, "l": 0}, p2: {"w": 0, "l": 1}}
	organizer._check_profile_match(game_match)
	organizer._on_game_finished(match_id, "", 42, 0, [p1, p2])
	organizer.m.social.resume_query.emit()
	assert(game_match["games"] == 1 and game_match["status"] == "complete")
	assert(not game_match.has("profile_pending"))
	organizer._status.free()
	organizer.free()


func _test_void_review_and_penalty_stats() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 2, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var match_id := String(game_match["id"])
	var p1 := Data.player_name(organizer.tournament, int(game_match["p1"]))
	var p2 := Data.player_name(organizer.tournament, int(game_match["p2"]))
	game_match["profile_baseline"] = {"p1": {"w": 0, "l": 0}, "p2": {"w": 0, "l": 0}}
	var observer := FakeObserver.new()
	root.add_child(observer)
	observer.violations = [
		{"kind": "card", "id": "test_card", "player": 0, "step": 3},
		{"kind": "hero", "id": "test_hero", "player": 1, "step": -1}
	]
	organizer._observers[match_id] = observer
	organizer._on_game_finished(match_id, "", 42, 0, [p1, p2])
	assert(game_match.has("review_game") and game_match["games"] == 0)
	assert(Store.save(organizer.tournament) == OK)
	var restored := Store.load_tournament(String(organizer.tournament["id"]))
	assert(Data.find_match(restored, match_id).has("review_game"))
	assert(DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s.json" % [Store.DIR, organizer.tournament["id"]])) == OK)
	organizer._resolve_review_game(match_id, -1)
	assert(game_match["games"] == 0 and not game_match.has("review_game"))
	assert(organizer.tournament["changes"][-1]["winner"] == -1)
	organizer.m.social.profile_responses = {p1: {"w": 1, "l": 0}, p2: {"w": 0, "l": 1}}
	organizer._check_profile_match(game_match)
	assert(not game_match.has("profile_pending"))
	var second := FakeObserver.new()
	root.add_child(second)
	second.game_id = 43
	second.violations = [{"kind": "card", "id": "test_card", "player": 0, "step": 5}]
	organizer._observers[match_id] = second
	organizer._on_game_finished(match_id, "", 43, 0, [p1, p2])
	assert(game_match["p2_wins"] == 1 and game_match["profile_observed"]["p1"] == 2)
	organizer.m.social.profile_responses = {p1: {"w": 2, "l": 0}, p2: {"w": 0, "l": 2}}
	organizer._check_profile_match(game_match)
	assert(not game_match.has("profile_pending") and game_match["games"] == 1)
	organizer._status.free()
	organizer.free()


func _test_review_controls() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 1, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var match_id := String(game_match["id"])
	var names := [Data.player_name(organizer.tournament, int(game_match["p1"])),
		Data.player_name(organizer.tournament, int(game_match["p2"]))]
	var observer := FakeObserver.new()
	root.add_child(observer)
	observer.violations = [
		{"kind": "card", "id": "test_card", "player": 0, "step": 3},
		{"kind": "hero", "id": "test_hero", "player": 1, "step": -1}
	]
	organizer._observers[match_id] = observer
	organizer._on_game_finished(match_id, "", 42, 0, names)
	var controls := VBoxContainer.new()
	organizer._add_result_review_controls(controls, game_match)
	var actions: HBoxContainer = controls.get_child(1)
	var p2_button: Button = actions.get_child(1)
	p2_button.pressed.disconnect(p2_button.pressed.get_connections()[0]["callable"])
	p2_button.pressed.emit()
	assert(game_match["winner"] == game_match["p2"] and organizer.tournament["phase"] == "complete")
	assert(organizer.tournament["changes"][-1]["reason"] == "review_game")
	controls.free()
	organizer.tournament = _make("single", 1, 2)
	game_match = Data.active_matches(organizer.tournament)[0]
	match_id = String(game_match["id"])
	names = [Data.player_name(organizer.tournament, int(game_match["p1"])),
		Data.player_name(organizer.tournament, int(game_match["p2"]))]
	var bad_seat := FakeObserver.new()
	root.add_child(bad_seat)
	bad_seat.violations = [{"kind": "card", "id": "test_card", "player": -1, "step": 3}]
	organizer._observers[match_id] = bad_seat
	organizer._on_game_finished(match_id, "", 42, 0, names)
	assert(game_match["games"] == 0 and game_match["review_game"]["reason"] == "unmapped_violation")
	organizer._resolve_review_game(match_id, int(game_match["p2"]))
	assert(game_match["winner"] == game_match["p2"])
	organizer._status.free()
	organizer.free()


func _test_historical_corrections() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer._confirm = ConfirmationDialog.new()
	root.add_child(organizer._confirm)
	organizer.tournament = _make("single", 2, 4)
	var first_stage: Dictionary = organizer.tournament["stages"][0]
	var matches: Array = Data.active_matches(organizer.tournament).duplicate()
	for game_match: Dictionary in matches:
		assert(Data.record_game(organizer.tournament, String(game_match["id"]), int(game_match["p1"])))
		assert(Data.record_game(organizer.tournament, String(game_match["id"]), int(game_match["p1"])))
	var first: Dictionary = matches[0]
	var next_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	organizer._queue_message("P0", "Старый раунд", "round:2:1")
	organizer._queue_message("P0", "Старое нарушение", "violation:%s:42:card:0:1" % next_match["id"])
	organizer._queue_message("P0", "Личное сообщение")
	organizer._request_manual_result(String(first["id"]), int(first["p2"]), 0)
	assert(first["winner"] == first["p1"] and not organizer._confirm.confirmed.get_connections().is_empty())
	organizer._confirm.confirmed.emit()
	assert(first["winner"] == first["p2"] and organizer.tournament["stages"][0] == first_stage)
	assert(organizer.tournament["pending_messages"].size() == 5)
	for message: Dictionary in organizer.tournament["pending_messages"]:
		assert(not String(message.get("event_key", "")).begins_with("round:2:"))
		assert(not String(message.get("event_key", "")).begins_with("violation:"))
	var next_after: Dictionary = Data.active_matches(organizer.tournament)[0]
	organizer._request_manual_result(String(first["id"]), int(first["p1"]), 0)
	assert(Data.record_game(organizer.tournament, String(next_after["id"]), int(next_after["p1"])))
	var snapshot := JSON.stringify(organizer.tournament)
	organizer._confirm.confirmed.emit()
	assert(JSON.stringify(organizer.tournament) == snapshot)
	organizer._request_manual_result(String(first["id"]), int(first["p1"]), 0)
	assert(JSON.stringify(organizer.tournament) == snapshot and organizer._status.text.contains("запрещено"))
	assert(not Data.set_result(organizer.tournament, String(first["id"]), int(first["p1"])))
	assert(JSON.stringify(organizer.tournament) == snapshot)
	organizer._confirm.free()
	organizer._status.free()
	organizer.free()


func _test_historical_corrections_by_format() -> void:
	for kind in ["single", "double", "swiss", "round_robin"]:
		var organizer := TestOrganizer.new()
		organizer.m = FakeMain.new()
		organizer._status = Label.new()
		organizer.tournament = _make(kind, 1, 4)
		var stage: Dictionary = organizer.tournament["stages"][0]
		var matches: Array = Data.active_matches(organizer.tournament).duplicate()
		for game_match: Dictionary in matches:
			assert(Data.record_game(organizer.tournament, String(game_match["id"]), int(game_match["p1"])))
		var first: Dictionary = matches[0]
		organizer._apply_manual_result(String(first["id"]), int(first["p2"]), 0)
		assert(first["winner"] == first["p2"] and stage["complete"] and organizer.tournament["stages"].size() == 2)
		assert(not Data.active_matches(organizer.tournament).is_empty())
		var later: Dictionary = Data.active_matches(organizer.tournament)[0]
		later["profile_pending"] = {"p1": 1, "p2": 0}
		assert(Data.has_played_later_matches(organizer.tournament, String(first["id"])))
		assert(not Data.set_result(organizer.tournament, String(first["id"]), int(first["p1"])))
		organizer._status.free()
		organizer.free()


func _test_finished_final_correction() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer._content = VBoxContainer.new()
	organizer.tournament = _make("single", 1, 2)
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	assert(Data.record_game(organizer.tournament, String(game_match["id"]), int(game_match["p1"])))
	organizer._history_corrections(organizer.tournament["stages"])
	var row: HBoxContainer = organizer._content.get_child(1)
	var choices: OptionButton = row.get_child(0)
	var scores: OptionButton = row.get_child(1)
	var button: Button = row.get_child(2)
	assert(choices.get_item_metadata(0) == game_match["id"])
	scores.select(1)
	button.pressed.disconnect(button.pressed.get_connections()[0]["callable"])
	button.pressed.emit()
	assert(organizer.tournament["phase"] == "complete" and organizer.tournament["champion"] == game_match["p2"])
	organizer._content.free()
	organizer._status.free()
	organizer.free()


func _test_loaded_tournament_ids() -> void:
	var organizer := TestOrganizer.new()
	organizer.m = FakeMain.new()
	organizer._status = Label.new()
	organizer.tournament = _make("single", 1, 3)
	var saved_id := String(organizer.tournament["id"])
	assert(Store.save(organizer.tournament) == OK)
	organizer.tournament = Store.load_tournament(saved_id)
	assert(DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s.json" % [Store.DIR, saved_id])) == OK)
	var stage: Dictionary = organizer.tournament["stages"][0]
	var game_match: Dictionary = Data.active_matches(organizer.tournament)[0]
	var previous_p1 := int(game_match["p1"])
	var bye := int(stage["byes"][0])
	assert(Data.edit_pair(organizer.tournament, String(game_match["id"]), bye, int(game_match["p2"])))
	assert(Data.record_game(organizer.tournament, String(game_match["id"]), bye))
	organizer._queue_round_results(stage)
	var found_bye := false
	for message: Dictionary in organizer.tournament["pending_messages"]:
		if message["nick"] == Data.player_name(organizer.tournament, previous_p1):
			found_bye = String(message["text"]).contains("BYE")
	assert(found_bye)
	organizer._status.free()
	organizer.free()




func _run() -> void:
	assert(Data.is_hero_banned({"hero:pb": true}, "pb", "finn"))
	assert(not Data.is_hero_banned({"hero:pb": true}, "finn", "finn"))
	assert(Data.is_hero_banned({"deck:finn": true}, "pb", "finn"))
	assert(Data.is_hero_banned({"finn": true}, "pb", "finn"))
	var t := Data.create("Test")
	for nick in ["A", "B", "C", "D"]:
		assert(Data.add_player(t, nick) == "")
	assert(Data.add_player(t, "a") != "")
	assert(Data.start(t))
	assert(t["phase"] == "upper")
	assert(Data.active_matches(t).size() == 2)
	var participants: Array = t["stages"][0]["participants"].duplicate()
	var reordered: Array = participants.duplicate()
	reordered.reverse()
	assert(Data.set_stage_order(t, reordered))
	assert(not Data.set_stage_order(t, [reordered[0], reordered[0], reordered[2], reordered[3]]))
	var partial := Data.create("Partial")
	for nick in ["E", "F", "G", "H"]:
		assert(Data.add_player(partial, nick) == "")
	assert(Data.start(partial))
	var partial_match: Dictionary = Data.active_matches(partial)[0]
	assert(Data.record_game(partial, String(partial_match["id"]), int(partial_match["p1"])))
	var partial_order: Array = partial["stages"][0]["participants"].duplicate()
	partial_order.reverse()
	assert(not Data.set_stage_order(partial, partial_order))

	var swapped := Data.create("Swapped")
	for nick in ["I", "J", "P", "Q"]:
		assert(Data.add_player(swapped, nick) == "")
	assert(Data.start(swapped))
	var swap_matches: Array = Data.active_matches(swapped)
	var swap_match: Dictionary = swap_matches[0]
	var other_match: Dictionary = swap_matches[1]
	var swap_id := String(swap_match["id"])
	var original_p1 := int(swap_match["p1"])
	var original_p2 := int(swap_match["p2"])
	var other_p1 := int(other_match["p1"])
	swap_match["room_code"] = "ROOM"
	swap_match["profile_baseline"] = {"p1": [0, 0]}
	assert(Data.edit_pair(swapped, swap_id, other_p1, original_p2))
	assert(int(swap_match["p1"]) == other_p1 and int(swap_match["p2"]) == original_p2)
	assert(int(other_match["p1"]) == original_p1)
	assert(String(swap_match["room_code"]) == "" and not swap_match.has("profile_baseline"))
	assert(Data.record_game(swapped, String(other_match["id"]), int(other_match["p1"])))
	assert(not Data.edit_pair(swapped, swap_id, int(other_match["p1"]), original_p2))

	var late := Data.create("Late entry")
	for nick in ["K", "L", "M", "N"]:
		assert(Data.add_player(late, nick) == "")
	assert(Data.start(late))
	assert(Data.can_add_late_player(late))
	assert(Data.add_late_player(late, "O") == "")
	var late_id := int(late["players"][-1]["id"])
	var opening_matches: Array = Data.active_matches(late).duplicate(true)
	for game_match: Dictionary in opening_matches:
		for _game in 2:
			assert(Data.record_game(late, String(game_match["id"]), int(game_match["p1"])))
	var next_stage: Dictionary = late["stages"][int(late["current_stage"])]
	assert(next_stage["participants"].has(late_id))
	assert(next_stage["late_byes"].has(late_id))
	var next_order: Array = next_stage["participants"].duplicate()
	next_order.reverse()
	assert(Data.set_stage_order(late, next_order))
	assert(next_stage["byes"].has(late_id))
	var first_match_id := String(opening_matches[0]["id"])
	var first_match: Dictionary = Data.find_match(late, first_match_id)
	var changed_winner := int(first_match["p2"])
	assert(Data.set_result(late, first_match_id, changed_winner, 1))
	next_stage = late["stages"][int(late["current_stage"])]
	assert(next_stage["late_byes"].has(late_id))

	var first_stage: Array = Data.active_matches(t).duplicate(true)
	for match: Dictionary in first_stage:
		assert(Data.set_result(t, String(match["id"]), int(match["p1"])))
	assert(t["phase"] == "lower")
	assert(Data.active_matches(t).size() == 1)

	var correction := String(first_stage[0]["id"])
	var corrected_winner := int(first_stage[0]["p2"])
	assert(Data.set_result(t, correction, corrected_winner, 1))
	assert(t["phase"] == "lower")
	assert(t["stages"].size() == 2)

	while String(t["phase"]) != "complete":
		var matches: Array = Data.active_matches(t).duplicate()
		assert(not matches.is_empty())
		for match: Dictionary in matches:
			var winner := int(match["p1"])
			if String(t["phase"]) in ["final", "final_reset"]:
				winner = int(match["p2"])
			assert(Data.record_game(t, String(match["id"]), winner))
			assert(Data.record_game(t, String(match["id"]), winner))
	assert(int(t["champion"]) >= 0)
	assert(t["phase"] == "complete")
	assert(not Data.can_add_late_player(t))
	assert(Data.add_late_player(t, "Late") != "")

	var champ := int(t["champion"])
	assert(not Data.set_result(t, "missing", champ))

	var inferred := Data.create("Inferred")
	assert(Data.add_player(inferred, "One") == "")
	assert(Data.add_player(inferred, "Two") == "")
	assert(Data.start(inferred))
	var inferred_match: Dictionary = Data.active_matches(inferred)[0]
	var inferred_id := String(inferred_match["id"])
	assert(Data.set_inferred_score(inferred, inferred_id, 1, 0))
	assert(inferred_match["status"] == "playing" and inferred_match["games"] == 0)
	assert(Data.set_inferred_score(inferred, inferred_id, 2, 1))
	assert(inferred_match["status"] == "playing" and inferred_match["profile_pending"] == {"p1": 2, "p2": 1})
	assert(not Data.set_inferred_score(inferred, inferred_id, 2, 2))
	_test_formats()
	_test_round_room_requests()
	_test_round_readiness()
	_test_phone_requests()
	_test_friend_invitations()
	_test_bracket_graph()
	_test_auto_accept_friends()
	_test_message_queue()
	_test_round_notifications()
	_test_round_notification_formats()
	_test_observer_notifications()
	_test_both_violation_review()
	_test_profile_notification()
	_test_observer_pair_validation()
	_test_stats_observer_deduplication()
	_test_legacy_profile_review()
	_test_rejected_profile_proposal()
	_test_legacy_disputed_result()
	_test_profile_request_race()
	_test_void_review_and_penalty_stats()
	_test_review_controls()
	_test_historical_corrections()
	_test_historical_corrections_by_format()
	_test_finished_final_correction()
	_test_loaded_tournament_ids()
	var stored := Data.create("Stored")
	assert(Store.save(stored) == OK)
	var restored := Store.load_tournament(String(stored["id"]))
	assert(String(restored.get("name", "")) == "Stored")
	var saved_path := ProjectSettings.globalize_path("%s/%s.json" % [Store.DIR, String(stored["id"])])
	assert(DirAccess.remove_absolute(saved_path) == OK)
	var bans_name := Store.save_bans("test_bans_tmp", ["a_card"], ["deck:finn"])
	assert(bans_name == "test_bans_tmp")
	var loaded_bans := Store.load_bans("test_bans_tmp")
	assert(loaded_bans["banned_cards"] == ["a_card"] and loaded_bans["banned_heroes"] == ["deck:finn"])
	assert(Store.load_bans("../x").is_empty())
	assert(DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/test_bans_tmp.json" % Store.BANS_DIR)) == OK)
	print("tournament model tests passed")
	quit()

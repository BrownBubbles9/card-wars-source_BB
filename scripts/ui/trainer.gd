extends "res://scripts/ui/basic_tutorial.gd"

const EXERCISES := 2
const FIRST_TURN := 3

var exercise := 0
var turn_limit := 1
var finished := false


static func prepare(g, number: int) -> bool:
	if number < 0 or number >= EXERCISES:
		push_error("Trainer: invalid exercise %d." % number)
		return false
	g.setup(["finn", "jake"], 0, 1, false)
	g.phase = "main"
	g.turn_player = 0
	g.turn_number = FIRST_TURN
	g.players[0].actions = 2
	for player in g.players:
		player.discard.append_array(player.hand)
		player.discard.append_array(player.deck)
		player.hand.clear()
		player.deck.clear()
	if number == 0:
		var jinn = g._take_tutorial_card(g.players[0].discard, "struzann_jinn")
		var claw = g._take_tutorial_card(g.players[0].discard, "dragon_claw")
		var baby = g._take_tutorial_card(g.players[0].discard, "nice_ice_baby")
		var storm = g._take_tutorial_card(g.players[0].discard, "cerebral_bloodstorm")
		var talisman = g._take_tutorial_card(g.players[0].discard, "woad_talisman")
		var fortress = g._take_tutorial_card(g.players[0].discard, "blood_fortress")
		var enemy = g._take_tutorial_card(g.players[1].discard, "evil_eye")
		var archer = g._take_tutorial_card(g.players[1].discard, "archer_dan")
		if jinn == null or claw == null or baby == null or storm == null \
				or talisman == null or fortress == null or enemy == null or archer == null:
			return false
		g.players[0].creatures[0] = jinn
		g.players[0].creatures[1] = claw
		g.players[0].creatures[2] = baby
		g.players[0].hand.append_array([storm, talisman, fortress])
		g.players[1].creatures[0] = enemy
		g.players[1].creatures[2] = archer
		archer.damage = 5
		g.players[1].hp = 7
	else:
		var cat = g._take_tutorial_card(g.players[0].discard, "punk_cat")
		var teleport = g._take_tutorial_card(g.players[0].discard, "teleport")
		var next_teleport = g._take_tutorial_card(g.players[0].discard, "teleport")
		var fortress = g._take_tutorial_card(g.players[0].discard, "blood_fortress")
		var talisman = g._take_tutorial_card(g.players[0].discard, "woad_talisman")
		var enemy = g._take_tutorial_card(g.players[1].discard, "evil_eye")
		var phyllis = g._take_tutorial_card(g.players[1].discard, "phyllis")
		var archer = g._take_tutorial_card(g.players[1].discard, "archer_dan")
		if cat == null or teleport == null or next_teleport == null or fortress == null \
				or talisman == null or enemy == null or phyllis == null or archer == null:
			return false
		g.players[0].creatures[0] = cat
		g.players[0].hand.append_array([teleport, fortress, talisman])
		g.players[0].deck.append(next_teleport)
		g.players[1].creatures[0] = enemy
		g.players[1].hand.append(phyllis)
		g.players[1].deck.append(archer)
		g.players[0].hp = 10
		g.players[1].hp = 10
	return true


func start_exercise(g, b, tutorial_language: String, number: int) -> void:
	game = g
	board = b
	language = tutorial_language
	exercise = number
	turn_limit = 1 if number == 0 else 2
	board.tutorial = self
	_build_ui()
	_exit_intro_layout()
	phase_panel.visible = false
	dialogue_layer.visible = false
	next_button.visible = false
	_update_objective()


func _update_objective() -> void:
	var turn := mini(turn_limit, maxi(1, (game.turn_number - FIRST_TURN) / 2 + 1))
	if exercise == 0:
		guide_text.text = _text("trainer_one", "Упражнение 1: победи за один свой ход. Изучи позиции и свойства карт: все обычные действия доступны.")
	else:
		guide_text.text = _text("trainer_two", "Упражнение 2: победи не позднее конца второго своего хода. Соперник ответит по обычным правилам.") \
				+ "\n" + (_text("trainer_turn", "Твой ход: %d из %d") % [turn, turn_limit])


func allow_command(_p: int, _command: Dictionary) -> bool:
	return not finished


func allow_choice(_req: Dictionary, _result) -> bool:
	return not finished


func optional_choice_skip_allowed() -> bool:
	return true


func hold_combat_end(_p: int) -> bool:
	return false


func command_resolved(_p: int, _command: Dictionary) -> void:
	pass


func after_ai_command(_p: int, _command: Dictionary) -> void:
	pass


func on_game_event(event: Dictionary) -> void:
	if finished:
		return
	if event.get("type") == "game_over":
		_finish(int(event.get("winner", -1)) == 0)
	elif event.get("type") == "phase" and event.get("phase") == "handoff" \
			and game.turn_player == 1 and game.turn_number >= FIRST_TURN + turn_limit * 2 - 1:
		_finish(false)
	elif event.get("type") == "turn_start" and int(event.get("p", -1)) == 0:
		_update_objective()


func _finish(won: bool) -> void:
	finished = true
	var main = board.get_parent().get_parent()
	main.show_trainer_result(exercise, language, won)

extends SceneTree

const MainScene = preload("res://scenes/main.tscn")
const Trainer = preload("res://scripts/ui/trainer.gd")
const TutorialText = preload("res://scripts/ui/tutorial_text.gd")
const Phone = preload("res://scripts/ui/phone.gd")

signal command_done

var main: Control
var failures := 0
var finished := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_watchdog.call_deferred()
	main = MainScene.instantiate()
	root.add_child(main)
	await process_frame
	main.show_tutorial_menu()
	await process_frame
	var trainer_button := _button("Тренажёр")
	_check(trainer_button != null and not trainer_button.disabled, "trainer is available from the tutorial menu")
	if trainer_button == null:
		quit(1)
		return
	trainer_button.pressed.emit()
	await create_timer(0.3).timeout
	_check(_button("Русский") != null and _button("English") != null and _button("한국어") != null,
			"trainer offers all tutorial languages")
	_button("Русский").pressed.emit()
	await create_timer(0.3).timeout
	_check(_button("Упражнение 1 — один ход") != null and _button("Упражнение 2 — два хода") != null,
			"trainer offers both exercises")
	_button("Упражнение 1 — один ход").pressed.emit()
	if not await _wait_board(0):
		quit(1)
		return
	main.board.turn_speed = 4.0
	_check(main.board.views[_hand_uid("cerebral_bloodstorm")].face_up,
			"the player's hand is visible")
	_check(not main.board.views[main.game.players[1].hand[0].uid].face_up
			if not main.game.players[1].hand.is_empty() else true,
			"the opponent's hand remains hidden")
	_check(main.board.tutorial.allow_command(0, {"cmd": "draw"})
			and main.board.tutorial.allow_choice({}, null)
			and main.board.tutorial.optional_choice_skip_allowed(),
			"trainer permits normal commands and optional choices")
	await _command({"cmd": "end_turn"})
	await create_timer(0.3).timeout
	_check(main.board.tutorial.finished and _button("Повторить") != null
			and main.game.winner != 0, "missing the one-turn deadline offers a retry")
	_button("Повторить").pressed.emit()
	if not await _wait_board(0):
		quit(1)
		return
	main.board.turn_speed = 4.0
	_check(not main.board.tutorial.finished and main.game.players[1].hp == 7,
			"retry restores the first position")
	_start_command({"cmd": "floop", "kind": "creature", "lane": 1})
	if not await _choose("creature", {"p": 0, "lane": 0}):
		quit(1)
		return
	await _wait_command()
	_check(main.game.players[0].creatures[3].id == "struzann_jinn"
			and main.game.atk_of(0, 3) == 3, "floop moves and strengthens the jinn")
	await _command({"cmd": "play", "uid": _hand_uid("cerebral_bloodstorm"), "lane": -1})
	_check(main.game.players[1].creatures[2] == null, "storm clears the damaged blocker")
	await _command({"cmd": "begin_attack"})
	await _command({"cmd": "attack", "lane": 2})
	await _command({"cmd": "attack", "lane": 3})
	await create_timer(0.3).timeout
	_check(main.game.winner == 0 and main.board.tutorial.finished and _button("Упражнения") != null,
			"first exercise is won under the normal combat rules")
	_button("Упражнения").pressed.emit()
	await create_timer(0.3).timeout
	_button("Упражнение 2 — два хода").pressed.emit()
	if not await _wait_board(1):
		quit(1)
		return
	main.board.turn_speed = 4.0
	main.board.ai_speed = 4.0
	_check(main.board.ai_agent != null and not main.board.views[main.game.players[1].hand[0].uid].face_up,
			"the second exercise uses AI and hides its hand")
	_start_command({"cmd": "play", "uid": _hand_uid("teleport"), "lane": -1})
	if not await _choose("lane", {"p": 0, "lane": 1, "row": "creature"}):
		quit(1)
		return
	await _wait_command()
	await _command({"cmd": "play", "uid": _hand_uid("blood_fortress"), "lane": 1})
	_check(main.game.atk_of(0, 1) == 5, "moving and building set up five damage")
	await _command({"cmd": "end_turn"})
	if not await _wait_second_turn():
		quit(1)
		return
	_check(not main.board.tutorial.finished and main.game.players[1].hp == 5,
			"the opponent's normal AI turn occurs between the player's turns")
	var lane := -1
	for i in 4:
		if main.game.players[0].creatures[i] == null and main.game.players[1].creatures[i] == null:
			lane = i
			break
	_check(lane >= 0, "a lane is open after the AI turn")
	if lane < 0:
		quit(1)
		return
	_start_command({"cmd": "play", "uid": _hand_uid("teleport"), "lane": -1})
	if not await _choose("lane", {"p": 0, "lane": lane, "row": "creature"}):
		quit(1)
		return
	await _wait_command()
	await _command({"cmd": "play", "uid": _hand_uid("woad_talisman"), "lane": -1})
	_check(main.game.atk_of(0, lane) == 6, "second-turn movement and talisman provide lethal damage")
	await _command({"cmd": "end_turn"})
	await create_timer(0.3).timeout
	_check(main.game.winner == 0 and main.board.tutorial.finished and _button("Повторить") != null,
			"second exercise is won in two turns against the AI")
	_button("Повторить").pressed.emit()
	if not await _wait_board(1):
		quit(1)
		return
	main.board.turn_speed = 4.0
	main.board.ai_speed = 4.0
	_check(main.board.tutorial.exercise == 1 and not main.board.tutorial.finished,
			"retry returns to the selected exercise")
	await _command({"cmd": "end_turn"})
	if not await _wait_second_turn():
		quit(1)
		return
	await _command({"cmd": "end_turn"})
	await create_timer(0.3).timeout
	_check(main.board.tutorial.finished and main.game.winner != 0 and _button("Повторить") != null,
			"the second deadline fails without declaring a game victory")
	_button("Главное меню").pressed.emit()
	await create_timer(0.3).timeout
	_check(main.game == null and _button("Обучение") != null, "result returns to the main menu")
	for language: String in ["en", "ko"]:
		main.show_trainer_exercises(language)
		await process_frame
		_check(_button(TutorialText.TEXT[language]["trainer_exercise_one"]) != null
				and _button(TutorialText.TEXT[language]["trainer_exercise_two"]) != null,
				"exercise selection is translated in " + language)
		_button(TutorialText.TEXT[language]["trainer_exercise_one"]).pressed.emit()
		if not await _wait_board(0):
			quit(1)
			return
		_check(main.board.tutorial.guide_text.text == TutorialText.TEXT[language]["trainer_one"],
				"exercise objective is translated in " + language)
		await process_frame
		await process_frame
		_check(main.board.tutorial.guide_text.get_visible_line_count()
				== main.board.tutorial.guide_text.get_line_count(),
				"translated objective fits in " + language)
		main.board.turn_speed = 4.0
		await main.board.run_engine(func(): await main.game.damage_player(0, 100))
		await process_frame
		_check(main.game.winner == 1 and main.board.tutorial.finished
				and _button(TutorialText.TEXT[language]["trainer_retry"]) != null
				and _button(TutorialText.TEXT[language]["trainer_menu"]) != null,
				"defeat shows translated result buttons in " + language)
		_button(TutorialText.TEXT[language]["trainer_menu"]).pressed.emit()
		await create_timer(0.3).timeout
	var old_phone := Phone.active
	var old_layout: bool = main.phone_layout
	Phone.active = true
	main.phone_layout = true
	main.show_trainer_exercises("ru")
	await process_frame
	_check(_button("Упражнение 1 — один ход") != null and _button("Упражнение 2 — два хода") != null,
			"exercise selection is available on phone")
	main.phone_layout = old_layout
	_button("Упражнение 1 — один ход").pressed.emit()
	if not await _wait_board(0):
		quit(1)
		return
	main.board.set_side_room(0.0, true)
	await process_frame
	await process_frame
	_check(main.board.tutorial.guide_text.get_visible_line_count()
			== main.board.tutorial.guide_text.get_line_count(), "trainer objective fits on phone")
	Phone.active = old_phone
	main.phone_layout = old_layout
	if failures == 0:
		print("PASS: trainer exercises, deadlines, retry and translations")
	quit(1 if failures else 0)


func _watchdog() -> void:
	await create_timer(90.0).timeout
	if main != null and main.board != null:
		print("trainer timeout state: choice=", main.board._choice, " busy=", main.board._busy,
				" phase=", main.game.phase, " turn=", main.game.turn_number)
	push_error("FAIL: trainer test timed out")
	quit(1)


func _button(text: String) -> Button:
	for node: Node in main.find_children("*", "Button", true, false):
		var button := node as Button
		if button.text == text and button.is_visible_in_tree() \
				and button.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			return button
	return null


func _wait_board(number: int) -> bool:
	for i in 400:
		if main.board != null and main.board.tutorial != null \
				and main.board.tutorial is Trainer and main.board.tutorial.exercise == number \
				and not main.board.tutorial.finished:
			return true
		await create_timer(0.05).timeout
	_check(false, "exercise %d opened" % number)
	return false


func _wait_second_turn() -> bool:
	for i in 1000:
		if main.game != null and main.game.turn_player == 0 and main.game.turn_number == 5 \
				and main.game.phase == "main" and not main.board._busy:
			return true
		await create_timer(0.05).timeout
	_check(false, "AI finished its turn")
	return false


func _hand_uid(id: String) -> int:
	for card in main.game.players[0].hand:
		if card.id == id:
			return card.uid
	return -1


func _start_command(command: Dictionary) -> void:
	finished = false
	_run_command.call_deferred(command)


func _run_command(command: Dictionary) -> void:
	await main.board._issue_as(0, command)
	finished = true
	command_done.emit()


func _wait_command() -> void:
	while not finished:
		await command_done


func _command(command: Dictionary) -> void:
	_start_command(command)
	await _wait_command()


func _choose(kind: String, result) -> bool:
	for i in 400:
		if main.board._choice != null and main.board._choice.get("kind") == kind:
			await process_frame
			await process_frame
			main.board._resolve_choice(result)
			return true
		if finished:
			break
		await create_timer(0.05).timeout
	_check(false, "expected %s choice" % kind)
	return false


func _check(condition: bool, description: String) -> void:
	if not condition:
		failures += 1
		push_error("FAIL: " + description)

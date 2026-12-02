extends SceneTree

const MainScene = preload("res://scenes/main.tscn")
const CardDB = preload("res://scripts/core/card_db.gd")
const CardView = preload("res://scripts/ui/card_view.gd")
const Phone = preload("res://scripts/ui/phone.gd")

var failures := 0


func _initialize() -> void:
	var main = MainScene.instantiate()
	root.add_child(main)
	_run.call_deferred(main)


func _check(condition: bool, message: String) -> void:
	if condition:
		print("ok   ", message)
	else:
		failures += 1
		printerr("FAIL ", message)


func _run(main) -> void:
	await process_frame
	main.show_play_menu()
	await process_frame
	var darklands_tile: Button
	for button: Button in main.overlay.find_children("*", "Button", true, false):
		if button.get_meta("game", "") == "DarkLands":
			darklands_tile = button
			break
	_check(darklands_tile != null, "Play menu exposes the DarkLands entry")
	if darklands_tile == null:
		await _finish(main)
		return
	darklands_tile.pressed.emit()
	await process_frame
	var hero_grid: Node = main.overlay.find_child("HeroGrid", true, false)
	_check(hero_grid != null, "DarkLands entry opens hero selection")
	var next: Button
	for button: Button in main.overlay.find_children("*", "Button", true, false):
		if button.text == "Далее":
			next = button
			break
	_check(next != null, "hero selection has a continue action")
	if next == null:
		await _finish(main)
		return
	next.pressed.emit()
	await process_frame

	var options: Array = main.overlay.find_children("*", "OptionButton", true, false)
	_check(options.size() == 2, "setup offers overlord and difficulty selectors")
	if options.size() != 2:
		await _finish(main)
		return

	_check(options[0].item_count == 5, "all five overlords are available")
	_check(options[1].item_count == 4, "all four difficulties are available")
	var overlord_index := _select_option(options[0], "crushasaurus")
	var difficulty_index := _select_option(options[1], "tough_guys")
	_check(overlord_index >= 0 and difficulty_index >= 0, "catalog options have selectable IDs")
	if overlord_index < 0 or difficulty_index < 0:
		await _finish(main)
		return
	options[0].item_selected.emit(overlord_index)
	options[1].item_selected.emit(difficulty_index)

	var details_found := false
	for label: Label in main.overlay.find_children("*", "Label", true, false):
		if label.text.contains("Барьер:"):
			details_found = label.text.contains("Барьер: 2") and label.text.contains("Угроза:")
			break
	_check(details_found, "difficulty details show the configured barrier and threat HP")

	var prepare: Button
	for button: Button in main.overlay.find_children("*", "Button", true, false):
		if button.text == "Подготовить тестовую партию":
			prepare = button
			break
	_check(prepare != null, "setup provides a prepare action")
	if prepare == null:
		await _finish(main)
		return
	prepare.pressed.emit()

	for _frame in 600:
		await process_frame
		if main.darklands_game != null and main.darklands_game.phase == "main":
			break
	_check(main.darklands_game != null and main.darklands_game.phase == "main",
		"selected setup initializes the first invasion and planning phase")
	_check(main.darklands_setup.get("overlord", "") == "crushasaurus"
		and main.darklands_setup.get("difficulty", "") == "tough_guys",
		"selected overlord and difficulty are retained")
	var launch: Button
	for button: Button in main.overlay.find_children("*", "Button", true, false):
		if button.text == "Начать игровой тест":
			launch = button
			break
	_check(launch != null, "prepared game offers a playable table")
	if launch == null:
		await _finish(main)
		return
	launch.pressed.emit()
	for _frame in 30:
		await process_frame
		if main.darklands_board != null:
			break
	_check(main.darklands_board != null and main.game == main.darklands_game,
		"playable table is attached to the prepared game")
	if main.darklands_board != null:
		var board_art: TextureRect = main.darklands_board.find_child(
			"DarklandsBoardArt", true, false)
		var board_art_is_full_background: bool = board_art != null and board_art.texture != null \
			and board_art.size.x > main.darklands_board.FIELD_SIZE.x \
			and is_equal_approx(board_art.size.x / board_art.size.y,
				float(board_art.texture.get_width()) / board_art.texture.get_height())
		_check(board_art_is_full_background,
			"the DarkLands tablet fills the table background without distorting")
		var field: Control = main.darklands_board.find_child("DarklandsField", true, false)
		var tablet_fits_field: bool = board_art != null and field != null \
			and main.darklands_board._zoom < 1.0 \
			and is_equal_approx(main.darklands_board.world.scale.x,
				main.darklands_board._zoom) \
			and main.darklands_board._zoom * board_art.size.x <= field.size.x + 0.1 \
			and field.clip_contents
		_check(tablet_fits_field,
			"the whole tablet, including its right-side pile spaces, fits the initial view")
		var threat_label: Label = main.darklands_board.find_child(
			"DarklandsThreatLabel", true, false)
		var threat_visible := threat_label != null and threat_label.text.contains("Угроза")
		_check(threat_visible, "table shows the current threat state")
		var guidance: Label = main.darklands_board.find_child(
			"DarklandsGuidance", true, false)
		var guidance_visible := guidance != null \
			and guidance.text.contains("подходящие линии")
		_check(guidance_visible, "table explains how to play a card")
		_check(guidance != null and guidance.size.x > 500,
			"guidance text expands across the table instead of wrapping one character at a time")
		var hand_views: Array = []
		for uid in main.darklands_board.views:
			var view = main.darklands_board.views[uid]
			var location: Dictionary = main.darklands_game.where(int(uid))
			if location.get("zone", "") == "hand" \
					and int(location.get("p", -1)) == main.darklands_game.turn_player:
				hand_views.append(view)
		hand_views.sort_custom(func(a, b): return a.target_pos.x < b.target_pos.x)
		var hand_is_horizontal: bool = hand_views.size() > 0
		for view in hand_views:
			hand_is_horizontal = hand_is_horizontal and view.get_script() == CardView \
				and view.target_scale > 0.0
		if hand_views.size() >= 2:
			hand_is_horizontal = hand_is_horizontal \
				and hand_views[1].target_pos.x > hand_views[0].target_pos.x
		_check(hand_is_horizontal,
			"hand uses the shared CardView fan instead of a separate card-button layer")
		var army_stock_visible := false
		for label: Label in main.darklands_board.find_children("*", "Label", true, false):
			army_stock_visible = army_stock_visible or (
				label.text.contains("Армия") and label.text.contains("Теневые"))
		_check(army_stock_visible, "overlord panel shows remaining enemy reserves")
		var cooperative_field: bool = not main.darklands_board.tri \
			and main.darklands_board._panel_seats("bottom") == [0, 1] \
			and main.darklands_board._panel_seats("top") == [2, 2]
		for lane in main.darklands_game.LANES:
			var hero_left: Vector2 = main.darklands_board.land_pos(0, lane)
			var hero_right: Vector2 = main.darklands_board.land_pos(1, lane)
			var overlord: Vector2 = main.darklands_board.land_pos(2, lane)
			cooperative_field = cooperative_field \
				and is_equal_approx(hero_left.y, hero_right.y) \
				and is_equal_approx(overlord.x, (hero_left.x + hero_right.x) * 0.5) \
				and overlord.y < hero_left.y
		var hero_land_size: Vector2 = main.darklands_board._land_shape(0, 0)["s"]
		var dark_land_size: Vector2 = main.darklands_board._land_shape(2, 0)["s"]
		var dark_land_spans_hero_pair := is_equal_approx(
			dark_land_size.x, hero_land_size.x * 2.0) \
			and is_equal_approx(dark_land_size.y, hero_land_size.y * 2.0)
		var dark_land_on_tablet: bool = board_art != null \
			and main.darklands_board.land_pos(2, 0).y - dark_land_size.y * 0.5 >= -3.0 \
			and main.darklands_board.land_pos(2, 0).y + dark_land_size.y * 0.5 \
				<= board_art.size.y + 3.0
		var dark_land_images_upright_and_ordered := true
		for lane in main.darklands_game.LANES:
			var dark_land_sprite: Sprite2D = main.darklands_board.land_sprites[2][lane]
			dark_land_images_upright_and_ordered = dark_land_images_upright_and_ordered \
				and is_equal_approx(dark_land_sprite.rotation, 0.0) \
				and is_equal_approx(dark_land_sprite.position.x,
					main.darklands_board.DARK_LANE_X[lane]) \
				and dark_land_sprite.texture.resource_path.ends_with(
					main.darklands_board.LAND_IMAGES[lane])
		for lane in range(1, main.darklands_game.LANES):
			dark_land_images_upright_and_ordered = dark_land_images_upright_and_ordered \
				and main.darklands_board.DARK_LANE_X[lane - 1] \
					> main.darklands_board.DARK_LANE_X[lane]
		var hero_land_y: float = main.darklands_board.land_pos(0, 0).y
		var dark_land_y: float = main.darklands_board.land_pos(2, 0).y
		var lands_touch := is_equal_approx(hero_land_y - dark_land_y,
			(dark_land_size.y + hero_land_size.y) * 0.5)
		var overlord_creatures_scaled := false
		for lane in main.darklands_game.LANES:
			var overlord_creature = main.darklands_game.players[2].creatures[lane]
			if overlord_creature == null:
				continue
			var overlord_creature_view = main.darklands_board.views.get(overlord_creature.uid)
			if overlord_creature_view != null:
				overlord_creatures_scaled = is_equal_approx(overlord_creature_view.target_scale,
					main.darklands_board.T_S_BOARD * main.darklands_board.DARK_LAND_SCALE)
				break
		var hero_panel: Dictionary = main.darklands_board.hero_ui["bottom"]
		var overlord_panel: Dictionary = main.darklands_board.hero_ui["top"]
		var teams_presented_correctly: bool = hero_panel["name"].text \
			== main.darklands_game.players[0].name \
			and hero_panel["name2"].text == main.darklands_game.players[1].name \
			and overlord_panel["name"].text == main.darklands_game.players[2].name \
			and not overlord_panel["name2"].visible
		var overlord_card: TextureRect = main.darklands_board.find_child(
			"DarklandsOverlordCard", true, false)
		var overlord_art_is_visible: bool = overlord_card != null and overlord_card.visible \
			and not overlord_panel["portrait"].visible \
			and is_equal_approx(overlord_card.rotation, 0.0) \
			and overlord_card.texture != null \
			and overlord_card.texture.resource_path \
				== main.darklands_board._overlord_art_path()
		var right_hud: bool = main.darklands_board.hud != null \
			and main.darklands_board.main_button.position.x >= 1500 \
			and main.darklands_board.draw_button.position.x >= 1500
		_check(cooperative_field and field != null,
			"each lane places both allied heroes together opposite the Overlord")
		_check(dark_land_spans_hero_pair,
			"the DarkLand scales proportionally to span both allied lands")
		_check(dark_land_on_tablet,
			"the enlarged DarkLands now sit within the tablet instead of below it")
		_check(dark_land_images_upright_and_ordered,
			"DarkLand images face the heroes and match the tablet's reversed lane order")
		_check(lands_touch, "hero lands meet the DarkLands without a gap")
		_check(overlord_creatures_scaled,
			"Overlord creatures scale with the enlarged DarkLands")
		_check(teams_presented_correctly,
			"the status panels group the allied heroes against the solo Overlord")
		_check(overlord_art_is_visible,
			"the Overlord card occupies its marked tablet spot instead of the right-side portrait")
		main.darklands_board._hover_hero = 2
		main.darklands_board._update_preview()
		_check(main.darklands_board.preview_rect.texture != null
			and main.darklands_board.preview_rect.texture.resource_path
				== main.darklands_board._overlord_art_path(),
			"hovering the Crushasaurus Overlord shows its card face, not a card back")
		main.darklands_board._hover_hero = -1
		main.darklands_board._overlord_card_hovered = true
		main.darklands_board._update_preview()
		_check(main.darklands_board.preview_rect.texture != null
			and main.darklands_board.preview_rect.texture.resource_path
				== main.darklands_board._overlord_art_path(),
			"hovering the relocated Overlord card opens its enlarged face")
		main.darklands_board._overlord_card_hovered = false
		main.darklands_board._update_preview()
		_check(not main.darklands_board._show_building_zone(),
			"DarkLands does not draw an unused building zone")
		_check(right_hud,
			"standard hero panels and action buttons remain docked on the right")
		var piles_functional := true
		var pile_backs := {
			"curses": "image (14).png",
			"barriers": "image (15).png",
			"army": "image (16).png",
			"darklings": "image (16).png",
		}
		for pile_name in ["curses", "barriers", "army", "darklings"]:
			var pile: Button = main.darklands_board.find_child(
				"DarklandsPile_" + pile_name, true, false)
			var top_card: TextureRect = pile.get_node("PileArt") if pile != null else null
			piles_functional = piles_functional and pile != null \
				and pile.get_meta("darklands_pile_kind", "") == pile_name \
				and pile.get_meta("darklands_card_pile", false) \
				and top_card != null and top_card.texture != null \
				and top_card.texture.resource_path.ends_with(String(pile_backs[pile_name])) \
				and pile.get_node_or_null("PileCardBack0") != null \
				and pile.get_node_or_null("PileCardBack1") != null
		_check(piles_functional,
			"all special piles are stacked face-down cards on their marked tablet spaces")
		var curse_pile: Button = main.darklands_board.find_child(
			"DarklandsPile_curses", true, false)
		if curse_pile != null:
			var curse_art: TextureRect = curse_pile.get_node("PileArt")
			curse_pile.mouse_entered.emit()
			await create_timer(0.2).timeout
			_check(curse_pile.scale.x > 1.0 and curse_art.texture.resource_path.ends_with(
				"image (14).png"),
				"hovering a face-down curse stack enlarges its card back")
			curse_pile.mouse_exited.emit()
			await create_timer(0.2).timeout
			curse_pile.pressed.emit()
			await process_frame
			var pile_peek: Node = main.darklands_board.find_child("DarklandsPilePeek", true, false)
			var pile_peek_card: TextureRect = pile_peek.find_child(
				"PileBackPreview", true, false) if pile_peek != null else null
			_check(pile_peek_card != null and pile_peek_card.texture != null
				and pile_peek_card.texture.resource_path.ends_with("image (14).png")
				and (pile_peek as Control).find_children("*", "Label", true, false)
					.any(func(label: Label): return label.text.contains("карт")),
				"opening a pile shows only its card back and remaining count")
			if pile_peek != null:
				for button: Button in pile_peek.find_children("*", "Button", true, false):
					if button.text == "Закрыть":
						button.pressed.emit()
						break
				await process_frame
		var camera_zoom_before: float = main.darklands_board._zoom
		main.darklands_board._zoom_at(Vector2(700, 500), 1.5)
		_check(main.darklands_board._zoom > camera_zoom_before
			and is_equal_approx(main.darklands_board._world.scale.x,
				main.darklands_board._zoom),
			"camera zoom transforms the field without moving the HUD")
		var zoom_after_input: float = main.darklands_board._zoom
		main.darklands_board._refresh()
		_check(is_equal_approx(main.darklands_board._zoom, zoom_after_input),
			"game refreshes preserve the user's camera zoom and pan")
		main.darklands_board._zoom_home()
		await create_timer(0.3).timeout
		_check(is_equal_approx(main.darklands_board._zoom,
			main.darklands_board._home_zoom) and field.clip_contents,
			"camera home restores the fitted tablet and keeps its right edge clipped")
		main.darklands_board._set_camera(1.0, Vector2.ZERO)
		var hand_card_options := []
		for card in main.darklands_game.players[0].hand:
			hand_card_options.append(card.uid)
			if hand_card_options.size() == 2:
				break
		_check(not hand_card_options.is_empty(), "prepared hero has cards for direct hand selection")
		if not hand_card_options.is_empty():
			var hand_card_choice := []
			_run_board_choice.call_deferred(main.darklands_board, {
				"kind": "card", "player": 0, "options": hand_card_options,
				"prompt": "Выберите карту из руки",
			}, hand_card_choice)
			for _frame in 30:
				await process_frame
				if main.darklands_board._choice != null:
					break
			await process_frame
			var hand_card_uid: int = int(hand_card_options[0])
			var hand_card_view = main.darklands_board.views.get(hand_card_uid)
			var hand_card_choice_inline: bool = main.darklands_board._choice != null \
				and main.darklands_board._choice.kind == "hand_card" \
				and main.darklands_board.find_child("DarklandsChoice", true, false) == null \
				and not main.darklands_board.picker_layer.visible \
				and hand_card_view != null
			_check(hand_card_choice_inline,
				"card choices from a hero hand highlight the card instead of opening a menu")
			if hand_card_choice_inline:
				main.darklands_board._choice_click(Vector2.ZERO, hand_card_view)
			for _frame in 30:
				await process_frame
				if not hand_card_choice.is_empty():
					break
			_check(hand_card_choice.size() == 1 and hand_card_choice[0] == hand_card_uid,
				"clicking a highlighted hand card resolves its choice")
		var field_card_lane := -1
		for lane in main.darklands_game.LANES:
			if main.darklands_game.players[0].creatures[lane] == null:
				field_card_lane = lane
				break
		var field_card = main.darklands_game._make_card("evil_eye", 0)
		main.darklands_game.players[0].creatures[field_card_lane] = field_card
		main.darklands_board.sync()
		var field_uid_choice := []
		_run_board_choice.call_deferred(main.darklands_board, {
			"kind": "card", "player": 0, "options": [field_card.uid],
			"prompt": "Выберите карту на поле",
		}, field_uid_choice)
		for _frame in 30:
			await process_frame
			if main.darklands_board._choice != null:
				break
		await process_frame
		var field_uid_choice_inline: bool = main.darklands_board._choice != null \
			and main.darklands_board._choice.kind == "hand_card" \
			and main.darklands_board.find_child("DarklandsChoice", true, false) == null \
			and not main.darklands_board.picker_layer.visible \
			and main.darklands_board.views.has(field_card.uid)
		_check(field_uid_choice_inline,
			"card choices from the field highlight the actual card")
		if field_uid_choice_inline:
			main.darklands_board._choice_click(
				Vector2.ZERO, main.darklands_board.views[field_card.uid])
		for _frame in 30:
			await process_frame
			if not field_uid_choice.is_empty():
				break
		_check(field_uid_choice.size() == 1 and field_uid_choice[0] == field_card.uid,
			"clicking a highlighted field card resolves its choice")
		var field_card_choice := []
		var field_card_option := {"p": 0, "lane": field_card_lane}
		_run_board_choice.call_deferred(main.darklands_board, {
			"kind": "creature", "player": 0, "options": [field_card_option],
			"prompt": "Выберите существо на поле",
		}, field_card_choice)
		for _frame in 30:
			await process_frame
			if main.darklands_board._choice != null:
				break
		await process_frame
		var field_card_view = main.darklands_board.views.get(field_card.uid)
		var card_choice_inline: bool = main.darklands_board._choice != null \
			and main.darklands_board.prompt_panel.visible \
			and main.darklands_board.find_child("DarklandsChoice", true, false) == null \
			and field_card_view != null
		_check(card_choice_inline, "field-card choices highlight the actual card, not a menu")
		if card_choice_inline:
			main.darklands_board._choice_click(Vector2.ZERO, field_card_view)
		for _frame in 30:
			await process_frame
			if not field_card_choice.is_empty():
				break
		_check(field_card_choice.size() == 1 and field_card_choice[0] == field_card_option,
			"clicking the highlighted field card resolves its choice")
		main.darklands_game.players[0].creatures[field_card_lane] = null
		main.darklands_board.sync()
		var land_choice := []
		var land_option := {"p": 0, "lane": 0}
		_run_board_choice.call_deferred(main.darklands_board, {
			"kind": "land", "player": 0, "options": [land_option],
			"prompt": "Выберите землю",
		}, land_choice)
		for _frame in 30:
			await process_frame
			if main.darklands_board._choice != null:
				break
		await process_frame
		var land_choice_inline: bool = main.darklands_board._choice != null \
			and main.darklands_board.find_child("DarklandsChoice", true, false) == null
		_check(land_choice_inline, "land choices highlight the actual field land")
		if land_choice_inline:
			main.darklands_board._choice_click(main.darklands_board.land_pos(0, 0))
		for _frame in 30:
			await process_frame
			if not land_choice.is_empty():
				break
		_check(land_choice.size() == 1 and land_choice[0] == land_option,
			"clicking the highlighted land resolves its choice")
		var phone_layout := Phone.active
		Phone.active = true
		main.darklands_board._refresh()
		var phone_field: Control = main.darklands_board.find_child("DarklandsField", true, false)
		_check(phone_field != null and main.darklands_board.hud != null
			and main.darklands_board._ph and main.darklands_board.views.size() > 0,
			"the shared table, HUD, and card views survive phone layout changes")
		Phone.active = phone_layout
		main.darklands_board._refresh()
		_check(main.darklands_board.LANE_NAMES.size() == main.darklands_game.LANES,
			"DarkLands line labels stay aligned with the game's lane count")
		var choice_options := []
		for i in 12:
			choice_options.append("Тестовый вариант %d" % (i + 1))
		var choice_result := []
		var phone_choice_layout := Phone.active
		Phone.active = true
		_run_board_choice.call_deferred(main.darklands_board,
			{"prompt": "Выберите тестовый вариант", "options": choice_options}, choice_result)
		var choice_popup: Node
		for _frame in 30:
			await process_frame
			choice_popup = main.darklands_board.find_child("DarklandsChoice", true, false)
			if choice_popup != null:
				break
		var choice_scroll: ScrollContainer
		if choice_popup != null:
			var scrolls: Array = choice_popup.find_children("*", "ScrollContainer", true, false)
			if not scrolls.is_empty():
				choice_scroll = scrolls[0]
		_check(choice_scroll != null and choice_scroll.custom_minimum_size.y > 0
			and choice_scroll.custom_minimum_size.y <= 360,
			"long choice lists scroll within the phone-height limit")
		if choice_popup != null:
			var choice_buttons: Array = choice_popup.find_children("*", "Button", true, false)
			if not choice_buttons.is_empty():
				(choice_buttons[0] as Button).pressed.emit()
		for _frame in 30:
			await process_frame
			if not choice_result.is_empty():
				break
		_check(choice_result.size() == 1 and choice_result[0] == "Тестовый вариант 1",
			"scrollable choice still returns the selected option")
		Phone.active = phone_choice_layout
		var second_hero: Button = main.darklands_board.find_child(
			"DarklandsSwitchHero", true, false)
		_check(second_hero != null, "table can switch control to the allied hero")
		if second_hero != null:
			second_hero.pressed.emit()
			for _frame in 30:
				await process_frame
				if main.darklands_game.turn_player == 1:
					break
			_check(main.darklands_game.turn_player == 1, "hero switching follows the game command")
			var draw: Button
			for button: Button in main.darklands_board.find_children("*", "Button", true, false):
				if button.text == "Взять карту":
					draw = button
					break
			if draw != null:
				var before_actions: int = main.darklands_game.players[1].actions
				draw.pressed.emit()
				for _frame in 600:
					await process_frame
					if main.darklands_game.players[1].actions < before_actions:
						break
				_check(main.darklands_game.players[1].actions < before_actions,
					"draw control spends an action for the active hero")
			await _wait_board_idle(main.darklands_board)
			var play: Dictionary = {}
			for command: Dictionary in main.darklands_game.legal_commands(1):
				if command.get("cmd", "") == "play" and int(command.get("lane", -1)) >= 0:
					play = command
					break
			var uid := int(play.get("uid", -1))
			var playable_card = main.darklands_board.views.get(uid)
			_check(playable_card != null and playable_card.get_script() == CardView,
				"active hand uses the shared animated CardView")
			if playable_card != null:
				main.darklands_board._hover_view = playable_card
				main.darklands_board._update_preview()
				_check(not main.darklands_board.preview_info.text.is_empty(),
					"hovering a shared hand card opens its standard preview")
				_check(main.darklands_board.preview_rect.size == Vector2(490, 686)
					and main.darklands_board.preview_rect.position == Vector2(15, 115),
					"card preview uses the normal large left-side preview, not the table center")
				main.darklands_board._hover_view = null
				main.darklands_board._update_preview()
				main.darklands_board._click_view(playable_card)
				await _wait_board_idle(main.darklands_board)
				_check(main.darklands_board._selected_uid == uid
					and not main.darklands_board._drop_targets.is_empty(),
					"shared card selection highlights legal DarkLands lanes")
				var target: Dictionary = main.darklands_board._drop_targets[0] \
					if not main.darklands_board._drop_targets.is_empty() else {}
				_check(not target.is_empty()
					and main.darklands_board._drop_target_at(target["shape"]["c"]) != null,
					"legal lane hit-testing uses the shared board geometry")
				main.darklands_board._click_view(playable_card)
				_check(main.darklands_board._selected_uid == -1,
					"clicking the selected card clears the shared selection")
				main.darklands_board._click_view(playable_card)
				await _wait_board_idle(main.darklands_board)
				if not target.is_empty():
					main.darklands_board._click_empty(target["shape"]["c"])
					await _wait_board_idle(main.darklands_board)
				_check(main.darklands_game.where(uid)["zone"] != "hand",
					"playing through the shared table applies through the DarkLands engine")
			var confirm: Button
			for button: Button in main.darklands_board.find_children("*", "Button", true, false):
				if button.text == "Подтвердить план":
					confirm = button
					break
			_check(confirm != null, "active hero can confirm planning")
			if confirm != null:
				confirm.pressed.emit()
				await _wait_board_idle(main.darklands_board)
				_check(main.darklands_game.dark_planning_ready[1]
					and main.darklands_game.turn_player == 0,
					"planning confirmation switches to the other hero")
				var confirm_first: Button
				for button: Button in main.darklands_board.find_children("*", "Button", true, false):
					if button.text == "Подтвердить план":
						confirm_first = button
						break
				if confirm_first != null:
					confirm_first.pressed.emit()
					var curse_popup: Node
					for _frame in 3600:
						await process_frame
						curse_popup = main.darklands_board.find_child(
							"DarklandsCurseReveal", true, false)
						if curse_popup != null:
							break
					_check(curse_popup != null,
						"curse reveal opens")
					for _frame in 30:
						await process_frame
					_check(curse_popup != null and is_instance_valid(curse_popup),
						"curse stays visible until the player confirms")
					if curse_popup != null and is_instance_valid(curse_popup):
						var curse_image: TextureRect = curse_popup.find_child(
							"DarklandsCurseCard", true, false)
						_check(curse_image != null and curse_image.texture != null
							and curse_image.size.x > 300.0 and curse_image.size.y > 400.0
							and curse_popup.find_children("*", "Button", true, false).is_empty()
							and curse_popup.find_children("*", "Label", true, false).is_empty(),
							"curse reveal shows only the enlarged card, without a title or button")
						var confirm_click := InputEventMouseButton.new()
						confirm_click.button_index = MOUSE_BUTTON_LEFT
						confirm_click.pressed = true
						main.darklands_board._on_curse_reveal_input(confirm_click)
					await _wait_board_idle(main.darklands_board)
					for _frame in 600:
						await process_frame
						if main.darklands_game.turn_number > 1:
							break
					_check(main.darklands_game.phase == "main"
						and main.darklands_game.turn_number > 1,
						"both confirmations resolve the round and begin the next invasion")
	await _finish(main)


func _select_option(option: OptionButton, id: String) -> int:
	for index in option.item_count:
		if String(option.get_item_metadata(index)) == id:
			option.select(index)
			return index
	return -1


func _wait_board_idle(board: Control) -> void:
	for _frame in 3600:
		if not board._busy:
			return
		var popup: Node = board.find_child("DarklandsChoice", true, false)
		if popup != null:
			var choices: Array = popup.find_children("*", "Button", true, false)
			if not choices.is_empty():
				(choices[0] as Button).pressed.emit()
		var curse_popup: Node = board.find_child("DarklandsCurseReveal", true, false)
		if curse_popup != null:
			board._request_curse_continue()
		await process_frame


func _run_board_choice(board: Control, request: Dictionary, result: Array) -> void:
	result.append(await board.choose(request))


func _finish(main) -> void:
	main.queue_free()
	await process_frame
	print("DarkLands setup tests: %d failures" % failures)
	quit(1 if failures else 0)

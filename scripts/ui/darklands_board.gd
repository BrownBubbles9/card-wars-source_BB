extends "res://scripts/ui/board.gd"
## DarkLands adapts the shared board while keeping its own round and curse flow.

const DarkRules = preload("res://scripts/darklands/darklands_rules.gd")

const LANE_NAMES := ["Ров", "Дорога", "Лес", "Портал"]
const LAND_IMAGES := ["image (22).png", "image (19).png", "image (20).png", "image (21).png"]
const DARKLANDS_ART := "res://assets/darklands/"
const CATALOG_PATH := "res://data/darklands.json"
const TABLE_SIZE := Vector2(1920, 1080)
const FIELD_SIZE := Vector2(1500, 1080)
const LANE_TOP := 272.0
const LANE_WIDTH := 350.0
const LANE_GAP := 15.0
const DARKLANDS_BOARD_WIDTH := 2048.0
const DARK_LANE_X := [1360.0, 1120.0, 880.0, 640.0]
const DARK_LAND_Y := 200.0
const HERO_LAND_DX := 64.0
const DARK_LAND_SCALE := 2.0
const DARKLANDS_MIN_ZOOM := 0.5
static var _art_cache: Dictionary = {}
static var _overlord_art_paths: Dictionary = {}
static var _overlord_art_loaded := false
static var _catalog_cache: Dictionary = {}
static var _catalog_loaded := false

var _body: Control
var _field: Control
var _world: Node2D
var _hand_layer: Control
var _log_text: RichTextLabel
var _game_over_reported := false
var _curse_continue_pending := false
var _curse_reveal_active := false
var _force_direct_card_choice := false
var _card_preview_panel: PanelContainer
var _card_preview_image: TextureRect
var _card_preview_info: Label
var _preview_uid := -1
var _action_popup: PanelContainer
var _dark_pile_controls := {}
var _overlord_board_card: TextureRect
var _overlord_card_hovered := false
var _switch_hero_button: Button
var _threat_label: Label
var _guidance_label: Label

signal _curse_continue_requested


func _ready() -> void:
	super._ready()
	_body = self
	_create_darklands_hud()


func start(dark_game) -> void:
	game = dark_game
	humans = [0, 1]
	local_player = 0
	teams = true
	tri = true
	seated = true
	super.start(dark_game)
	_refresh()


func play(event: Dictionary) -> void:
	if event.get("type", "") == "curse_reveal":
		_refresh()
		await _show_curse_reveal(String(event.get("id", "")))
		return
	if event.get("type", "") == "phase":
		await super.play(event)
		await _show_phase_banner(String(event.get("phase", "")))
		return
	if game.turn_player < 2:
		viewer = game.turn_player
	await super.play(event)


func _build_world() -> void:
	super._build_world()
	_field = world.get_parent() as Control
	_field.name = "DarklandsField"
	_world = world

	var board_art := TextureRect.new()
	board_art.name = "DarklandsBoardArt"
	board_art.position = Vector2.ZERO
	board_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	board_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	board_art.texture = _load_art(DARKLANDS_ART + "board/Планшет.png")
	if board_art.texture != null:
		board_art.size = Vector2(DARKLANDS_BOARD_WIDTH,
			DARKLANDS_BOARD_WIDTH * board_art.texture.get_height() / board_art.texture.get_width())
	board_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board_art.z_index = -13
	world.add_child(board_art)
	_overlord_board_card = TextureRect.new()
	_overlord_board_card.name = "DarklandsOverlordCard"
	_overlord_board_card.position = Vector2(48.0, 72.0)
	_overlord_board_card.size = Vector2(130.0, 182.0)
	_overlord_board_card.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_overlord_board_card.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_overlord_board_card.material = CardView.SHARP
	_overlord_board_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_overlord_board_card.z_index = 10
	_overlord_board_card.mouse_entered.connect(func():
		_overlord_card_hovered = true
		_update_preview())
	_overlord_board_card.mouse_exited.connect(func():
		_overlord_card_hovered = false
		_update_preview())
	world.add_child(_overlord_board_card)
	_create_darklands_piles()


func _fit_table() -> void:
	teams = true
	tri = false
	seated = true
	_setup_teams_table()
	_room_key = ""
	_apply_room()


func _apply_room() -> void:
	var previous_room_key := _room_key
	super._apply_room()
	if game == null or world == null or previous_room_key == _room_key:
		return
	_home_zoom = minf(1.0, FIELD_VIEW.size.x / DARKLANDS_BOARD_WIDTH)
	_home_pan = Vector2.ZERO
	_set_cam(_home_zoom, _home_pan)


func _center() -> Vector2:
	return Vector2(875.0, 488.0)


func land_pos(side: int, lane: int) -> Vector2:
	var x: float = DARK_LANE_X[lane]
	if side == 0:
		x -= HERO_LAND_DX
	elif side == 1:
		x += HERO_LAND_DX
	var y := DARK_LAND_Y
	if side != 2:
		y += _tile_size().y * 1.5
	return Vector2(x, y)


func _land_shape(side: int, lane: int) -> Dictionary:
	var size := _tile_size()
	if side == 2:
		size *= 2.0
	return _shape(land_pos(side, lane), size, _land_rot(side, lane))


func _land_rot(side: int, _lane: int) -> float:
	return 0.0


func _card_rot(_side: int, _lane: int) -> float:
	return 0.0


func _show_building_zone() -> bool:
	return false


func _choice_lane_shape(option: Dictionary) -> Dictionary:
	return _land_shape(int(option["p"]), int(option["lane"]))


func deck_pos(side: int) -> Vector2:
	if side == 0:
		return Vector2(145.0, 820.0)
	if side == 1:
		return Vector2(270.0, 820.0)
	return Vector2(755.0, 74.0)


func discard_pos(side: int) -> Vector2:
	if side == 0:
		return Vector2(145.0, 980.0)
	if side == 1:
		return Vector2(270.0, 980.0)
	return Vector2(960.0, 74.0)


func _panel_seats(key: String) -> Array:
	return [viewer, 1 - viewer] if key == "bottom" else [2, 2]


func _seat_hand_layout(side: int, i: int, n: int) -> Array:
	var spacing := minf(150.0, 760.0 / maxf(float(n), 1.0))
	var dx := (float(i) - (float(n) - 1.0) * 0.5) * spacing
	if side == viewer:
		return [Vector2(795.0 + _screen_dx + dx, 984.0 + pow(dx / 420.0, 2.0) * 46.0),
			dx * 0.00075]
	var mate_spacing := minf(24.0, 220.0 / maxf(float(n), 1.0))
	var mate_dx := (float(i) - (float(n) - 1.0) * 0.5) * mate_spacing
	var mate_x := 1430.0 if side < 2 else 250.0
	return [Vector2(mate_x + mate_dx, 145.0), mate_dx * 0.004]


func _draw_table_bg() -> void:
	pass


func sync() -> void:
	super.sync()
	if game == null:
		return
	for lane in LANES:
		var creature = game.players[2].creatures[lane]
		if creature != null and views.has(creature.uid):
			views[creature.uid].target_scale *= DARK_LAND_SCALE


func _update_lands() -> void:
	for side in game.players.size():
		var active: bool = game.sides().has(side)
		for lane in LANES:
			var sprite: Sprite2D = land_sprites[side][lane]
			var icon: Sprite2D = land_icons[side][lane]
			sprite.visible = active
			icon.visible = false
			if not active:
				continue
			sprite.position = land_pos(side, lane)
			sprite.rotation = _land_rot(side, lane)
			if side == 2:
				var path := "%slands/%s" % [DARKLANDS_ART, LAND_IMAGES[lane]]
				if not _art_cache.has(path):
					_art_cache[path] = _load_art(path)
				sprite.texture = _art_cache[path]
				if sprite.texture == null:
					sprite.visible = false
					continue
				var scale := _tile_scale() * 360.0 / sprite.texture.get_width()
				sprite.scale = Vector2.ONE * scale * 2.0
				continue

			var land: Dictionary = game.players[side].lands[lane]
			var key := "%s_%d%s" % [land["type"], land["art"],
				"_flipped" if land["flipped"] else ""]
			if not _land_tex.has(key):
				var land_path := "res://assets/lands/%s.png" % key
				if not ResourceLoader.exists(land_path):
					push_warning("DarkLands player land artwork is missing: " + land_path)
					_land_tex[key] = null
				else:
					_land_tex[key] = load(land_path)
			sprite.texture = _land_tex[key]
			if sprite.texture == null:
				sprite.visible = false
				continue
			sprite.scale = Vector2.ONE * _tile_scale() * LAND_TEX_W / sprite.texture.get_width()
			var shown: String = land["override"] if land.get("override", "") != "" else land["type"]
			if _symbols.has(shown):
				icon.texture = _symbols[shown]
				icon.visible = not land["flipped"]
				icon.modulate = Color(1.0, 0.85, 0.4) if shown != land["type"] else Color.WHITE
				icon.scale = Vector2.ONE * 0.27
				var inset := 26.0
				var corner := Vector2(-_tile_size().x * 0.5 + inset, -_tile_size().y * 0.5 + inset)
				icon.position = sprite.position + corner.rotated(sprite.rotation)
				icon.rotation = sprite.rotation


func _update_piles() -> void:
	super._update_piles()
	if piles.size() > 2:
		piles[2].visible = false
	_refresh_darklands_piles()


func _view_for(card, spawn: Vector2):
	if views.has(card.uid):
		return views[card.uid]
	var custom_texture: Texture2D
	if not CardDB.has_def(card.id):
		custom_texture = _card_art(card)
	var view = CardView.new()
	world.add_child(view)
	view.setup(card.uid, card.id, false, custom_texture)
	view.target_pos = spawn
	view.target_scale = S_PILE
	view.snap()
	views[card.uid] = view
	return view


func _prefetch_cards() -> void:
	var ids: Array[String] = []
	for side in [0, 1]:
		for card in game.players[side].hand + game.players[side].deck:
			if CardDB.has_def(card.id) and not ids.has(card.id):
				ids.append(card.id)
	CardView.prefetch(ids, true)
	for side in [0, 1]:
		_hero_card_texture(game.players[side].hero_card, true)


func _draw_decor() -> void:
	super._draw_decor()


func _show_preview() -> void:
	if game != null and (_hover_hero == 2 or _overlord_card_hovered):
		preview_rect.texture = _load_art(_overlord_art_path())
		preview_info.text = game.players[2].name
		return
	var view = _hover_view
	if view == null and not TouchInput.hovers():
		view = _peek_view
	if view != null and not CardDB.has_def(view.card_id):
		var card = game.card(view.uid)
		if card != null and view.face_up:
			preview_rect.texture = _card_art(card)
			var definition: Dictionary = card.def()
			preview_info.text = "%s · %d / %d" % [
				String(definition.get("name", card.card_name())),
				int(definition.get("atk", 0)), int(definition.get("def", 0))]
			var summary := String(definition.get("summary", ""))
			if summary != "":
				preview_info.text += "\n" + summary
			return
	super._show_preview()


func _update_preview() -> void:
	_show_preview()
	preview_rect.position = Vector2(15.0, 115.0)
	preview_rect.size = Vector2(490.0, 686.0)
	preview_rect.pivot_offset = preview_rect.size * 0.5
	preview_info.position = Vector2(15.0, 805.0)
	preview_info.size = Vector2(490.0, 90.0)


func _unhandled_input(event: InputEvent) -> void:
	if _curse_reveal_active and event is InputEventKey and event.pressed \
			and not event.echo and event.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_ESCAPE]:
		_request_curse_continue()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT \
			and event.pressed:
		var view = _view_at(get_global_mouse_position())
		if view != null and view.face_up and not CardDB.has_def(view.card_id):
			var card = game.card(view.uid)
			var texture := _card_art(card) if card != null else null
			if texture != null:
				_open_inspect_texture(texture)
			get_viewport().set_input_as_handled()
			return
	super._unhandled_input(event)


func _create_darklands_hud() -> void:
	_switch_hero_button = WoodUI.button_fixed("", UI.PURPLE, 18, Vector2(HUD_W, 44))
	_switch_hero_button.name = "DarklandsSwitchHero"
	_switch_hero_button.pressed.connect(_switch_hero)
	hud.add_child(_switch_hero_button)

	_threat_label = WoodUI.label_fixed("", 18, UI.CREAM, 4)
	_threat_label.name = "DarklandsThreatLabel"
	_threat_label.position = Vector2(520, 116)
	_threat_label.size = Vector2(1000, 28)
	_threat_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	world.add_child(_threat_label)

	_guidance_label = WoodUI.label_fixed("", 16, UI.CREAM, 4)
	_guidance_label.name = "DarklandsGuidance"
	_guidance_label.position = Vector2(520, 147)
	_guidance_label.size = Vector2(1000, 34)
	_guidance_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_guidance_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	world.add_child(_guidance_label)


func _create_darklands_piles() -> void:
	var kinds := ["curses", "barriers", "army", "darklings"]
	var titles := ["Проклятия", "Барьеры", "Армия", "Теневые"]
	var pile_centers := [Vector2(320.0, 245.0), Vector2(1535.0, 245.0),
		Vector2(480.0, 245.0), Vector2(1700.0, 245.0)]
	var pile_sizes := [Vector2(82.0, 114.0), Vector2(66.0, 92.0),
		Vector2(112.0, 64.0), Vector2(80.0, 60.0)]
	for index in kinds.size():
		var kind: String = kinds[index]
		var is_card_pile: bool = kind in ["curses", "barriers"]
		var card_size: Vector2 = pile_sizes[index] if is_card_pile else Vector2.ZERO
		var button := Button.new()
		button.name = "DarklandsPile_" + kind
		button.set_meta("darklands_pile_kind", kind)
		button.set_meta("darklands_card_pile", is_card_pile)
		button.size = Vector2(card_size.x, card_size.y + 22.0) if is_card_pile else pile_sizes[index]
		button.position = pile_centers[index] - Vector2(button.size.x * 0.5,
			card_size.y * 0.5 if is_card_pile else button.size.y * 0.5)
		button.pivot_offset = Vector2(button.size.x * 0.5,
			card_size.y * 0.5 if is_card_pile else button.size.y * 0.5)
		var empty_style := StyleBoxEmpty.new()
		button.add_theme_stylebox_override("normal",
			empty_style if is_card_pile else _pile_style(false))
		button.add_theme_stylebox_override("hover",
			empty_style if is_card_pile else _pile_style(true))
		button.add_theme_stylebox_override("pressed",
			empty_style if is_card_pile else _pile_style(true))
		button.mouse_filter = Control.MOUSE_FILTER_STOP
		if is_card_pile:
			button.mouse_entered.connect(_set_pile_card_hover.bind(button, true))
			button.mouse_exited.connect(_set_pile_card_hover.bind(button, false))
		world.add_child(button)
		var icon := TextureRect.new()
		icon.name = "PileArt"
		icon.position = Vector2.ZERO if is_card_pile else Vector2(5, 5)
		icon.size = card_size if is_card_pile else Vector2(38, 54)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED \
			if is_card_pile else TextureRect.STRETCH_KEEP_ASPECT_COVERED
		icon.material = CardView.SHARP
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(icon)
		var label := WoodUI.label("", 15, UI.CREAM, 3)
		label.name = "PileLabel"
		label.position = Vector2(0.0, card_size.y + 1.0) \
			if is_card_pile else Vector2(45.0, 4.0)
		label.size = Vector2(button.size.x, 20.0) \
			if is_card_pile else Vector2(88.0, 56.0)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(label)
		button.tooltip_text = titles[index]
		button.pressed.connect(_show_pile_peek.bind(kind))
		_dark_pile_controls[kind] = button


func _set_pile_card_hover(button: Button, hovered: bool) -> void:
	button.z_index = 40 if hovered else 0
	var tween := button.create_tween()
	var scale := Vector2.ONE * (1.25 if hovered else 1.0)
	tween.tween_property(button, "scale", scale, 0.12) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _refresh_darklands_piles() -> void:
	if game == null:
		return
	var counts := {
		"curses": game.dark_curses.size(),
		"barriers": game.dark_barriers.size(),
		"army": game.players[2].deck.size(),
		"darklings": game.darklings.size(),
	}
	var titles := {
		"curses": "Проклятия",
		"barriers": "Барьеры",
		"army": "Армия",
		"darklings": "Теневые",
	}
	for kind: String in _dark_pile_controls:
		var button: Button = _dark_pile_controls[kind]
		var label: Label = button.get_node("PileLabel")
		label.text = str(counts[kind]) if button.get_meta("darklands_card_pile", false) \
			else "%s\n%d" % [titles[kind], counts[kind]]
		(button.get_node("PileArt") as TextureRect).texture = _pile_art(kind)


func _update_hud() -> void:
	if game == null:
		return
	if game.turn_player < 2:
		viewer = game.turn_player
	super._update_hud()
	var active: bool = game.turn_player < 2
	var player: int = game.turn_player if active else 0
	var ready: bool = active and game.dark_planning_ready[player]
	turn_label.text = "Раунд %d · %s" % [maxi(game.turn_number, 1), game.players[player].name]
	phase_label.text = "Планирование · %d из 2 готовы" % int(
		game.dark_planning_ready.count(true))
	if game.phase != "main":
		phase_label.text = "DarkLands · %s" % String(game.phase)
	main_button.text = "Отменить готовность" if ready else "Подтвердить план"
	main_button.disabled = not active or not _plays(player) or _busy or game.phase != "main"
	draw_button.text = "Взять карту"
	draw_button.disabled = not active or ready or _busy or game.phase != "main" \
		or not game.can_draw_for_action(player)
	hero_button.disabled = not active or ready or _busy or game.phase != "main" \
		or not game.can_hero_power(player)
	_switch_hero_button.visible = true
	_switch_hero_button.text = "К герою %s" % game.players[1 - player].name
	_switch_hero_button.disabled = not active or _busy or game.phase != "main" \
		or game.dark_planning_ready.all(func(is_ready): return is_ready)
	_update_darklands_status()

	_guidance_label.text = _guidance_text()
	_layout_darklands_hud()


func _update_team_panel(key: String) -> void:
	super._update_team_panel(key)
	var ui: Dictionary = hero_ui[key]
	var seats: Array = _panel_seats(key)
	if key == "bottom":
		for index in 2:
			var side := int(seats[index])
			var name_key := "name" if index == 0 else "name2"
			var suffix := " · ГОТОВ" if game.dark_planning_ready[side] else ""
			ui[name_key].text = game.players[side].name + suffix
		ui["info"].text = "Готовы: %d / 2\nРуки: %d · %d" % [
			int(game.dark_planning_ready.count(true)),
			game.players[seats[0]].hand.size(), game.players[seats[1]].hand.size()]
		return
	ui["name"].text = game.players[2].name
	ui["info"].text = "Проклятия %d\nБарьеры %d\nАрмия %d · Теневые %d" % [
		game.dark_curses.size(), game.dark_barriers.size(), game.players[2].deck.size(),
		game.darklings.size()]
	var overlord_portrait: TextureRect = ui["portrait"]
	overlord_portrait.hide()
	_update_overlord_board_card()
	if not _ph:
		ui["name"].position = Vector2(14.0, 8.0)
		ui["name"].size = Vector2(292.0, 40.0)
		ui["name"].horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var heart := _heart(ui["panel"])
		heart.position = Vector2(112.0, 56.0)
		ui["hp"].position = Vector2(148.0, 40.0)
		ui["hp"].size = Vector2(140.0, 82.0)
		ui["info"].position = Vector2(14.0, 108.0)
		ui["info"].size = Vector2(292.0, 62.0)
		ui["info"].horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for control_key in ["portrait2", "name2", "turn2", "hpb2"]:
		ui[control_key].hide()


func _update_overlord_board_card() -> void:
	if _overlord_board_card == null or game == null:
		return
	_overlord_board_card.texture = _load_art(_overlord_art_path())
	_overlord_board_card.visible = _overlord_board_card.texture != null


func _layout_darklands_hud() -> void:
	if _ph:
		var y := draw_button.position.y + P_ROW + P_GAP
		if hero_button.visible:
			var half := (P_W - P_GAP) * 0.5
			hero_button.position = Vector2(P_X + _side, y)
			hero_button.custom_minimum_size = Vector2(half, P_ROW)
			hero_button.size = Vector2(half, P_ROW)
			_switch_hero_button.position = Vector2(P_X + _side + half + P_GAP, y)
			_switch_hero_button.size = Vector2(half, P_ROW)
		else:
			_switch_hero_button.position = Vector2(P_X + _side, y)
			_switch_hero_button.size = Vector2(P_W, P_ROW)
		log_panel.position = Vector2(P_X + _side, y + P_ROW + P_GAP)
		log_panel.size = Vector2(P_W, maxf(60.0, 1070.0 - P_PANEL_H - P_GAP - log_panel.position.y))
	else:
		var y := 522.0
		if hero_button.visible:
			y += 52.0
		_switch_hero_button.position = Vector2(HUD_X, y)
		_switch_hero_button.size = Vector2(HUD_W, 44)
		log_panel.position.y = y + 54.0
		log_panel.size.y = maxf(130.0, 830.0 - log_panel.position.y)


func _update_darklands_status() -> void:
	if _threat_label == null:
		return
	var threat := DarkRules.threat_state(game.dark_difficulty, game.players[2].hp)
	var difficulty := String(game.dark_difficulty.get("name", ""))
	var state := "Угроза неактивна"
	_threat_label.label_settings.font_color = UI.CREAM
	if threat["dire_threat"]:
		state = "Грозная угроза"
		_threat_label.label_settings.font_color = WoodUI.RED
	elif threat["threat"]:
		state = "Угроза активна"
		_threat_label.label_settings.font_color = UI.ORANGE
	_threat_label.text = "%s · %s" % [difficulty, state]


func _guidance_text() -> String:
	if game.phase == "over":
		return "Партия завершена."
	if game.phase != "main":
		return "Выполняется фаза: %s" % game.phase
	if game.turn_player >= 2:
		return "Сейчас действует Повелитель."
	if _selected_uid >= 0:
		return "%s: нажмите на подсвеченную линию или снимите выбор карты." \
			% game.players[game.turn_player].name
	return "%s: выберите карту; подходящие линии подсветятся." \
		% game.players[game.turn_player].name


func _on_main_button() -> void:
	if not _can_act():
		return
	if game.dark_planning_ready[viewer]:
		_issue({"cmd": "cancel_ready"})
	else:
		await _confirm_plan(viewer)


func _on_draw_button() -> void:
	if _can_act() and not game.dark_planning_ready[viewer]:
		_issue({"cmd": "draw"})


func _on_hero_button() -> void:
	if _can_act() and not game.dark_planning_ready[viewer]:
		_issue({"cmd": "hero"})


func _switch_hero() -> void:
	if game != null and game.turn_player < 2 and not _busy \
			and not game.dark_planning_ready.all(func(is_ready): return is_ready):
		_issue({"cmd": "select_hero", "player": 1 - game.turn_player})


func choose(request: Dictionary):
	var kind := String(request.get("kind", ""))
	var direct_card_choice := kind == "card" and _card_options_on_table(request)
	if direct_card_choice:
		request = request.duplicate()
		request["kind"] = "hand_card"
		kind = "hand_card"
		_force_direct_card_choice = true
	if kind in ["creature", "building", "hand_card", "land", "lane"]:
		var previous_viewer := viewer
		if kind == "hand_card":
			var chooser := int(request.get("player", viewer))
			if chooser >= 0 and chooser < 2 and chooser != viewer:
				viewer = chooser
				sync()
				_update_hud()
		var result = await super.choose(request)
		_force_direct_card_choice = false
		if viewer != previous_viewer:
			viewer = previous_viewer
			sync()
			_update_hud()
		return result
	if kind in ["card", "discard_card"]:
		return await super.choose(request)
	return await _choose_menu(request)


func _card_options_on_table(request: Dictionary) -> bool:
	var options: Array = request.get("options", [])
	if options.is_empty():
		return false
	for uid in options:
		if not uid is int:
			return false
		var zone := String(game.where(int(uid)).get("zone", ""))
		if zone not in ["hand", "creature", "building"]:
			return false
	return true


func _hand_crowded() -> bool:
	return false if _force_direct_card_choice else super._hand_crowded()


func _choose_menu(request: Dictionary):
	_hide_card_preview()
	var overlay := ColorRect.new()
	overlay.name = "DarklandsChoice"
	overlay.color = Color(0.01, 0.02, 0.03, 0.84)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.z_index = 100
	add_child(overlay)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", WoodUI.window())
	panel.custom_minimum_size.x = 420
	center.add_child(panel)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 10)
	panel.add_child(content)
	var prompt := String(request.get("prompt", "Выбери действие"))
	var prompt_label := WoodUI.label(prompt, 28, UI.CREAM, 5, UI.UI_FONT)
	prompt_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	prompt_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(prompt_label)
	var choices_scroll := ScrollContainer.new()
	choices_scroll.custom_minimum_size = Vector2(420,
		minf(360.0 if Phone.active else 600.0, get_viewport_rect().size.y * 0.72))
	choices_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_child(choices_scroll)
	var options_box := VBoxContainer.new()
	options_box.add_theme_constant_override("separation", 10)
	options_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choices_scroll.add_child(options_box)

	for option in request.get("options", []):
		var button := WoodUI.button(_choice_label(option, String(request.get("kind", ""))),
			UI.BLUE, 22, Vector2(420, Phone.TOUCH if Phone.active else 54))
		options_box.add_child(button)
		button.pressed.connect(_finish_choice.bind(option))
	if request.get("optional", false):
		var skip := WoodUI.button("Пропустить", WoodUI.BACK, 22,
			Vector2(240, Phone.TOUCH if Phone.active else 54))
		options_box.add_child(skip)
		skip.pressed.connect(func(): _finish_choice(null))

	_choice_result = null
	await _choice_done
	var result = _choice_result
	if is_instance_valid(overlay):
		overlay.queue_free()
	return result


func _finish_choice(result) -> void:
	_choice_result = result
	_choice_done.emit()


func _choice_label(option, kind: String) -> String:
	if option is Dictionary:
		if option.has("p") and option.has("lane"):
			var side := int(option["p"])
			var side_name: String = game.players[side].name if side >= 0 and side < game.players.size() else "?"
			return "%s · %s %d" % [side_name, _kind_name(String(option.get("kind", kind))),
				int(option["lane"]) + 1]
		if option.has("uid"):
			return _card_name(int(option["uid"]))
		if option.has("name"):
			return String(option["name"])
	if option is int:
		return _card_name(option)
	if option is String and CardDB.has_def(option):
		return String(CardDB.get_def(option)["name"])
	return str(option)


func _card_name(uid: int) -> String:
	var card = game.card(uid)
	return card.card_name() if card != null else "Карта %d" % uid


func _kind_name(kind: String) -> String:
	match kind:
		"creature":
			return "существо"
		"building":
			return "строение"
		_:
			return kind


func _refresh() -> void:
	if game == null:
		return
	if game.turn_player < 2:
		viewer = game.turn_player
	_apply_room()
	sync()
	_update_hud()
	_refresh_darklands_piles()
	if game.phase == "over" and not _game_over_reported:
		_game_over_reported = true
		game_finished.emit(game.winner)


func _create_card_preview() -> void:
	_card_preview_panel = PanelContainer.new()
	_card_preview_panel.name = "DarklandsCardPreview"
	_card_preview_panel.add_theme_stylebox_override("panel", WoodUI.window())
	_card_preview_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card_preview_panel.z_index = 80
	_card_preview_panel.hide()
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 6)
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card_preview_panel.add_child(content)
	_card_preview_image = TextureRect.new()
	_card_preview_image.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_card_preview_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_card_preview_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_card_preview_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(_card_preview_image)
	_card_preview_info = WoodUI.label("", 18, UI.CREAM, 4)
	_card_preview_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_card_preview_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_card_preview_info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(_card_preview_info)
	add_child(_card_preview_panel)


func _layout_card_preview() -> void:
	var width := minf(310.0, TABLE_SIZE.y * 0.48 / 1.45)
	var preview_size := Vector2(width, width * 1.45)
	_card_preview_panel.size = preview_size
	_card_preview_panel.position = Vector2(18.0, 118.0)


func _show_card_preview(uid: int) -> void:
	if game == null or _card_preview_panel == null:
		return
	var card = game.card(uid)
	if card == null:
		_hide_card_preview(uid)
		return
	_preview_uid = uid
	_card_preview_image.texture = _card_art(card)
	_card_preview_image.visible = _card_preview_image.texture != null
	var definition: Dictionary = card.def()
	var details := String(definition.get("name", card.card_name()))
	if definition.get("kind", "") == "creature":
		details += " · %d/%d" % [
			int(definition.get("atk", definition.get("attack", 0))),
			int(definition.get("def", definition.get("defense", 0)))]
	var cost := int(definition.get("cost", 0))
	if cost > 0:
		details += " · цена %d" % cost
	var description := String(definition.get("summary", definition.get("text", "")))
	if description != "":
		details += "\n" + description
	_card_preview_info.text = details
	_layout_card_preview()
	_card_preview_panel.show()


func _card_preview_mouse_exited(uid: int) -> void:
	if uid != _selected_uid:
		_hide_card_preview(uid)


func _hide_card_preview(uid: int = -1) -> void:
	if uid >= 0 and uid != _preview_uid:
		return
	_preview_uid = -1
	if is_instance_valid(_card_preview_panel):
		_card_preview_panel.hide()


func _zoom_at(at: Vector2, factor: float) -> void:
	var zoom := clampf(_zoom * factor, DARKLANDS_MIN_ZOOM, ZOOM_MAX)
	_set_cam(zoom, at - (at - _pan) * (zoom / _zoom))


func _zoom_to(at: Vector2, zoom: float) -> void:
	var target := clampf(zoom, DARKLANDS_MIN_ZOOM, ZOOM_MAX)
	var pan := at - (at - _pan) * (target / _zoom)
	var start_zoom := _zoom
	var start_pan := _pan
	create_tween().tween_method(
		func(t: float): _set_cam(lerpf(start_zoom, target, t), start_pan.lerp(pan, t)),
		0.0, 1.0, 0.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _set_camera(zoom: float, pan: Vector2) -> void:
	_set_cam(zoom, pan)


func _set_cam(zoom: float, pan: Vector2) -> void:
	super._set_cam(zoom, pan)
	if _field != null:
		_field.clip_contents = true


func _zoom_home() -> void:
	var start_zoom := _zoom
	var start_pan := _pan
	create_tween().tween_method(
		func(t: float): _set_cam(lerpf(start_zoom, _home_zoom, t),
			start_pan.lerp(_home_pan, t)),
		0.0, 1.0, 0.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _add_board_art() -> void:
	_field = Control.new()
	_field.name = "DarklandsField"
	_field.position = Vector2.ZERO
	_field.size = FIELD_SIZE
	_field.clip_contents = true
	_field.mouse_filter = Control.MOUSE_FILTER_PASS
	_body.add_child(_field)
	_world = Node2D.new()
	_world.name = "DarklandsWorld"
	_field.add_child(_world)
	var field_glass := Panel.new()
	field_glass.name = "DarklandsTableSurface"
	field_glass.position = Vector2(10.0, 8.0)
	field_glass.size = Vector2(FIELD_SIZE.x - 20.0, FIELD_SIZE.y - 16.0)
	var surface_style := StyleBoxFlat.new()
	surface_style.bg_color = Color(0.08, 0.1, 0.12, 0.22)
	surface_style.border_color = Color(0.77, 0.62, 0.86, 0.52)
	surface_style.set_border_width_all(3)
	surface_style.set_corner_radius_all(24)
	field_glass.add_theme_stylebox_override("panel", surface_style)
	field_glass.mouse_filter = Control.MOUSE_FILTER_IGNORE
	field_glass.z_index = -10
	_world.add_child(field_glass)
	var banner := TextureRect.new()
	banner.name = "DarklandsBoardArt"
	banner.position = Vector2(28.0, 14.0)
	banner.size = Vector2(FIELD_SIZE.x - 56.0, 70.0)
	banner.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	banner.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED \
		if Phone.active else TextureRect.STRETCH_KEEP_ASPECT_COVERED
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.texture = _load_art(DARKLANDS_ART + "board/Планшет.png")
	banner.z_index = -5
	_world.add_child(banner)


func _add_header() -> void:
	var row := HBoxContainer.new()
	row.name = "DarklandsHeader"
	row.position = Vector2(24.0, 88.0)
	row.size = Vector2(FIELD_SIZE.x - 48.0, 42.0)
	row.add_theme_constant_override("separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(row)
	var title := WoodUI.label("DarkLands · раунд %d" % maxi(game.turn_number, 1),
		32, UI.CREAM, 6, UI.UI_FONT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(title)
	var status := "Готовься к раунду" if game.phase == "main" else "Фаза: %s" % game.phase
	if game.phase == "over":
		status = "Игра окончена"
	var status_label := WoodUI.label(status, 23, WoodUI.GOLD, 5)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(status_label)
	var threat := DarkRules.threat_state(game.dark_difficulty, game.players[2].hp)
	var threat_text := "Угроза неактивна"
	var threat_color := UI.CREAM
	if threat["dire_threat"]:
		threat_text = "Грозная угроза"
		threat_color = WoodUI.RED
	elif threat["threat"]:
		threat_text = "Угроза активна"
		threat_color = WoodUI.ORANGE
	var difficulty_name := String(game.dark_difficulty.get("name", ""))
	var menu := WoodUI.button("Меню", UI.PURPLE, 22, Vector2(130, 48))
	row.add_child(menu)
	menu.pressed.connect(func(): menu_requested.emit())
	var threat_label := WoodUI.label("%s · %s" % [difficulty_name, threat_text],
		18, threat_color, 4)
	threat_label.name = "DarklandsThreatLabel"
	threat_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	threat_label.position = Vector2(30.0, 134.0)
	threat_label.size = Vector2(FIELD_SIZE.x - 60.0, 30.0)
	_body.add_child(threat_label)
	var guidance := WoodUI.label(_guidance_text(), 16, UI.CREAM, 4)
	guidance.name = "DarklandsGuidance"
	guidance.position = Vector2(34.0, 166.0)
	guidance.size = Vector2(FIELD_SIZE.x - 68.0, 40.0)
	guidance.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	guidance.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(guidance)


func _legacy_guidance_text() -> String:
	if game.phase == "over":
		return "Партия завершена."
	if game.phase != "main":
		return "Выполняется фаза: %s" % game.phase
	if game.turn_player >= 2:
		return "Сейчас действует Повелитель."
	var hero_name: String = game.players[game.turn_player].name
	if _selected_uid >= 0:
		return "%s: нажмите на подсвеченную линию или снимите выбор карты." % hero_name
	return "%s: выберите карту; подходящие линии подсветятся. Затем подтвердите план." % hero_name


func _add_hero_row() -> void:
	var hud := Panel.new()
	hud.name = "DarklandsHUD"
	hud.position = Vector2(HUD_X, 0)
	hud.size = Vector2(HUD_W, TABLE_SIZE.y)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_theme_stylebox_override("panel", WoodUI.window(20, 16))
	_body.add_child(hud)
	var row := VBoxContainer.new()
	row.name = "DarklandsPlayerStatus"
	row.position = Vector2(14.0, 12.0)
	row.size = Vector2(HUD_W - 28.0, 478.0)
	row.add_theme_constant_override("separation", 9)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(row)
	var sides := [game.turn_player if game.turn_player < 2 else 0, 2,
		1 - game.turn_player if game.turn_player < 2 else 1]
	for side in sides:
		var player = game.players[side]
		var text := "%s  ·  %d HP" % [player.name, player.hp]
		if side < 2:
			text += "  ·  %d действий  ·  рука %d" % [player.actions, player.hand.size()]
			text += "\nКолода %d · Сброс %d" % [player.deck.size(), player.discard.size()]
			text += "  ·  готов" if game.dark_planning_ready[side] else ""
		else:
			text = "%s · %d HP\nБарьеры %d · Проклятия %d\nАрмия %d · Теневые %d" \
				% [player.name, player.hp, game.dark_barriers.size(), game.dark_curses.size(),
					player.deck.size(), game.darklings.size()]
		var plate: Control = Button.new() if side < 2 else PanelContainer.new()
		plate.name = "DarklandsStatus_%d" % side
		plate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		plate.custom_minimum_size.y = 150
		plate.size = Vector2(HUD_W - 28.0, 150.0)
		plate.add_theme_stylebox_override("panel", WoodUI.plate(
			UI.hero_color(player.hero) if side < 2 else UI.PURPLE, 3, 10 + side))
		if plate is Button:
			plate.name = "DarklandsHero_%d" % side
			plate.add_theme_stylebox_override("normal", WoodUI.plate(
				UI.hero_color(player.hero), 3, 10 + side))
			plate.add_theme_stylebox_override("hover", WoodUI.plate(
				UI.hero_color(player.hero).lightened(0.1), 3, 10 + side))
			plate.add_theme_stylebox_override("pressed", WoodUI.plate(
				UI.hero_color(player.hero).darkened(0.12), 3, 10 + side))
			plate.disabled = _busy or game.phase != "main" or game.turn_player == side
			plate.pressed.connect(_select_hero.bind(side))
		row.add_child(plate)
		if side < 2:
			var content := _status_content(text, _load_art(_hero_art_path(player)))
			content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT,
				Control.PRESET_MODE_MINSIZE, 6)
			content.mouse_filter = Control.MOUSE_FILTER_IGNORE
			plate.add_child(content)
		else:
			var content := _status_content(text, _load_art(_overlord_art_path()))
			content.alignment = BoxContainer.ALIGNMENT_CENTER
			plate.add_child(content)


func _status_content(text: String, portrait: Texture2D) -> HBoxContainer:
	var content := HBoxContainer.new()
	content.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_theme_constant_override("separation", 8)
	if portrait != null:
		var image := TextureRect.new()
		image.custom_minimum_size = Vector2(76, 106)
		image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		image.texture = portrait
		image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(image)
	var label := WoodUI.label(text, 17, UI.CREAM, 5)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(label)
	return content


func _hero_art_path(player) -> String:
	var hero_id := String(player.hero_card)
	if hero_id == CardDB.NO_HERO:
		return CardDB.hero_thumb(hero_id)
	if not CardDB.has_hero_card(hero_id):
		return ""
	return CardDB.hero_thumb(hero_id)


func _overlord_art_path() -> String:
	if not _overlord_art_loaded:
		_overlord_art_loaded = true
		var file := FileAccess.open(CATALOG_PATH, FileAccess.READ)
		if file == null:
			push_warning("Unable to read DarkLands overlord artwork catalog: " + CATALOG_PATH)
			return ""
		var catalog = JSON.parse_string(file.get_as_text())
		if not catalog is Dictionary or not catalog.get("overlords", []) is Array:
			push_warning("Invalid DarkLands overlord artwork catalog: " + CATALOG_PATH)
			return ""
		for overlord: Dictionary in catalog["overlords"]:
			_overlord_art_paths[String(overlord.get("id", ""))] = String(overlord.get("image", ""))
	return String(_overlord_art_paths.get(game.dark_overlord_id, ""))


func _add_lanes() -> void:
	var lanes := Control.new()
	lanes.name = "DarkLandsLanes"
	lanes.position = Vector2.ZERO
	lanes.size = FIELD_SIZE
	lanes.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_world.add_child(lanes)
	var legal_targets := _selected_play_targets()
	for lane in game.LANES:
		var button := Button.new()
		button.name = "Lane_%d" % lane
		button.position = Vector2(18.0 + lane * (LANE_WIDTH + LANE_GAP), LANE_TOP)
		button.size = Vector2(LANE_WIDTH, 660.0)
		var is_target: bool = legal_targets.has(lane)
		button.add_theme_stylebox_override("normal", _lane_style(lane, is_target, false))
		button.add_theme_stylebox_override("hover", _lane_style(lane, is_target, true))
		button.add_theme_stylebox_override("pressed", _lane_style(lane, is_target, true))
		button.add_theme_color_override("font_color", UI.CREAM)
		button.add_theme_font_size_override("font_size", 22)
		if is_target:
			button.tooltip_text = "Сюда можно разыграть выбранную карту"
		lanes.add_child(button)
		var land_art := TextureRect.new()
		land_art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		land_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		land_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		land_art.texture = _load_art(DARKLANDS_ART + "lands/" + LAND_IMAGES[lane])
		land_art.modulate = Color(0.8, 0.8, 0.8, 0.3)
		land_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(land_art)
		var title := WoodUI.label(LANE_NAMES[lane] + (" · ПОДХОДИТ" if is_target else ""),
			22, WoodUI.GOLD if is_target else UI.CREAM, 5)
		title.position = Vector2(8.0, 7.0)
		title.size = Vector2(LANE_WIDTH - 16.0, 34.0)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(title)
		_lane_side(2, lane, Vector2(95.0, 48.0), Vector2(160.0, 226.0))
		_lane_side(0, lane, Vector2(8.0, 288.0), Vector2(164.0, 350.0))
		_lane_side(1, lane, Vector2(178.0, 288.0), Vector2(164.0, 350.0))
		button.pressed.connect(_play_selected_in_lane.bind(lane))


func _lane_style(lane: int, is_target: bool, hovered: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.08, 0.48 if not hovered else 0.6)
	style.border_color = WoodUI.GOLD if is_target else Color(0.77, 0.62, 0.86, 0.72)
	style.set_border_width_all(4 if is_target else 2)
	style.set_corner_radius_all(18)
	style.content_margin_left = 7
	style.content_margin_right = 7
	style.content_margin_top = 7
	style.content_margin_bottom = 7
	if hovered:
		style.bg_color = Color(0.12, 0.1, 0.16, 0.64)
	return style


func _selected_play_targets() -> Dictionary:
	var targets := {}
	if _selected_uid < 0 or game.turn_player >= 2:
		return targets
	for command in game.legal_commands(game.turn_player):
		if command["cmd"] == "play" and int(command["uid"]) == _selected_uid:
			var lane := int(command.get("lane", -1))
			if lane >= 0:
				targets[lane] = true
	return targets


func _lane_side(side: int, lane: int, offset: Vector2, slot_size: Vector2) -> Control:
	var player = game.players[side]
	var land: Dictionary = player.lands[lane]
	var row := Control.new()
	row.name = "Lane_%d_Side_%d" % [lane, side]
	row.position = Vector2(18.0 + lane * (LANE_WIDTH + LANE_GAP), LANE_TOP) + offset
	row.size = slot_size
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_world.add_child(row)
	var land_name := "Тёмная земля"
	if side < 2:
		var type := String(land.get("type", ""))
		land_name = CardDB.land_name(type) if CardDB.land_types().has(type) else "земля"
		var override := String(land.get("override", ""))
		if override != "":
			var override_name := CardDB.land_name(override) \
				if CardDB.land_types().has(override) else override
			land_name += " → " + override_name
		if land.get("flipped", false):
			land_name += " · перевёрнута"
	if land.get("frozen", false):
		land_name += " · замёрзла"
	var name := WoodUI.label("%s · %s" % [player.name, land_name], 14, UI.CREAM, 4)
	name.position = Vector2.ZERO
	name.size = Vector2(slot_size.x, 34.0)
	name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(name)
	var cards := HFlowContainer.new()
	cards.name = "LaneCards_%d_Side_%d" % [lane, side]
	cards.position = Vector2(0, 34.0)
	cards.size = Vector2(slot_size.x, slot_size.y - 36.0)
	cards.alignment = FlowContainer.ALIGNMENT_CENTER
	cards.add_theme_constant_override("h_separation", 3)
	cards.add_theme_constant_override("v_separation", 3)
	cards.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(cards)
	var creature = player.creatures[lane]
	if creature != null:
		var stats := "%d / %d" % [game.atk_of(side, lane), game.def_of(side, lane) - creature.damage]
		_add_field_card(cards, creature, side, lane, "creature", Vector2(102, 143),
			"%s\n%s" % [creature.card_name(), stats])
	for building in game.buildings_at(side, lane):
		_add_field_card(cards, building[0], side, lane, "building", Vector2(68, 96),
			String(building[0].card_name()))
	if creature == null and game.buildings_at(side, lane).is_empty():
		var empty := WoodUI.label("Пусто", 16, UI.CREAM, 4)
		empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cards.add_child(empty)
	return row


func _add_field_card(parent: Control, card, side: int, lane: int,
		kind: String, card_size: Vector2, label: String) -> void:
	var button := _make_card_button(card, card_size)
	button.name = "DarklandsCard_%d" % card.uid
	button.set_meta("darklands_card_uid", card.uid)
	button.set_meta("darklands_player", side)
	button.set_meta("darklands_lane", lane)
	button.set_meta("darklands_kind", kind)
	button.tooltip_text = label
	button.mouse_entered.connect(_show_card_preview.bind(card.uid))
	button.mouse_exited.connect(_card_preview_mouse_exited.bind(card.uid))
	button.focus_entered.connect(_show_card_preview.bind(card.uid))
	button.focus_exited.connect(_card_preview_mouse_exited.bind(card.uid))
	button.pressed.connect(_show_card_actions.bind(card.uid, side, kind, lane))
	parent.add_child(button)


func _add_piles() -> void:
	var piles := [
		{"kind": "curses", "title": "Проклятия", "count": game.dark_curses.size(),
			"texture": _pile_art("curses")},
		{"kind": "barriers", "title": "Барьеры", "count": game.dark_barriers.size(),
			"texture": _pile_art("barriers")},
		{"kind": "army", "title": "Армия", "count": game.players[2].deck.size(),
			"texture": _pile_art("army")},
		{"kind": "darklings", "title": "Теневые", "count": game.darklings.size(),
			"texture": _pile_art("darklings")},
	]
	for index in piles.size():
		var data: Dictionary = piles[index]
		var slot := Button.new()
		slot.name = "DarklandsPile_%s" % data["kind"]
		slot.set_meta("darklands_pile_kind", data["kind"])
		slot.position = Vector2(18.0 + index * (LANE_WIDTH + LANE_GAP), 190.0)
		slot.size = Vector2(LANE_WIDTH, 76.0)
		slot.add_theme_stylebox_override("normal", _pile_style(false))
		slot.add_theme_stylebox_override("hover", _pile_style(true))
		slot.add_theme_stylebox_override("pressed", _pile_style(true))
		_world.add_child(slot)
		var art := TextureRect.new()
		art.name = "PileArt"
		art.position = Vector2(7.0, 5.0)
		art.size = Vector2(46.0, 66.0)
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		art.texture = data["texture"]
		art.material = CardView.SHARP
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(art)
		var label := WoodUI.label("%s\n%d карт" % [data["title"], data["count"]],
			17, UI.CREAM, 4)
		label.position = Vector2(60.0, 7.0)
		label.size = Vector2(LANE_WIDTH - 68.0, 60.0)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(label)
		slot.pressed.connect(_show_pile_peek.bind(String(data["kind"])))


func _pile_style(hovered: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.06, 0.11, 0.82 if hovered else 0.7)
	style.border_color = Color(0.73, 0.55, 0.86, 0.85)
	style.set_border_width_all(2)
	style.set_corner_radius_all(12)
	if hovered:
		style.bg_color = Color(0.17, 0.11, 0.2, 0.94)
	return style


func _pile_art(kind: String) -> Texture2D:
	match kind:
		"curses":
			if not game.dark_curses.is_empty():
				var entry := _curse_entry(String(game.dark_curses.back()))
				return _load_art(DARKLANDS_ART + "curses/" + String(entry.get("image", "")))
		"barriers":
			if not game.dark_barriers.is_empty():
				var entry := _barrier_entry(String(game.dark_barriers.back()))
				return _load_art(DARKLANDS_ART + "barriers/" + String(entry.get("image", "")))
		"army":
			var deck: Array = game.players[2].deck
			return _card_art(deck.back()) if not deck.is_empty() else null
		"darklings":
			return _card_art(game.darklings.back()) if not game.darklings.is_empty() else null
	return null


func _barrier_entry(id: String) -> Dictionary:
	var catalog := _read_catalog()
	for entry: Dictionary in catalog.get("barriers", []):
		if String(entry.get("id", "")) == id:
			return entry
	push_warning("DarkLands barrier is missing from catalog: " + id)
	return {}


func _show_pile_peek(kind: String) -> void:
	var title := ""
	var name := ""
	var description := ""
	var texture: Texture2D
	match kind:
		"curses":
			title = "Колода Проклятий · %d" % game.dark_curses.size()
			if not game.dark_curses.is_empty():
				var entry := _curse_entry(String(game.dark_curses.back()))
				name = String(entry.get("name", entry.get("id", "Проклятие")))
				texture = _pile_art(kind)
				for effect: Dictionary in entry.get("effects", []):
					if description != "":
						description += "\n"
					description += String(effect.get("summary", ""))
		"barriers":
			title = "Колода Барьеров · %d" % game.dark_barriers.size()
			if not game.dark_barriers.is_empty():
				var entry := _barrier_entry(String(game.dark_barriers.back()))
				name = String(entry.get("name", entry.get("id", "Барьер")))
				description = String(entry.get("summary", ""))
				texture = _pile_art(kind)
		"army":
			var deck: Array = game.players[2].deck
			title = "Армия Повелителя · %d" % deck.size()
			if not deck.is_empty():
				var card = deck.back()
				name = card.card_name()
				description = "%d атака · %d защита" % [
					int(card.def().get("attack", 0)), int(card.def().get("defense", 0))]
				texture = _card_art(card)
		"darklings":
			title = "Теневые существа · %d" % game.darklings.size()
			if not game.darklings.is_empty():
				var card = game.darklings.back()
				name = card.card_name()
				description = String(card.def().get("summary", "Запас Теневых существ"))
				texture = _card_art(card)
	if title == "":
		return
	var overlay := ColorRect.new()
	overlay.name = "DarklandsPilePeek"
	overlay.color = Color(0.01, 0.02, 0.04, 0.78)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.z_index = 100
	_body.add_child(overlay)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(680.0, 440.0)
	panel.add_theme_stylebox_override("panel", WoodUI.window())
	center.add_child(panel)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	panel.add_child(content)
	content.add_child(WoodUI.label(title, 23, WoodUI.GOLD, 5))
	var card_row := HBoxContainer.new()
	card_row.add_theme_constant_override("separation", 18)
	card_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(card_row)
	if texture != null:
		var image := TextureRect.new()
		image.custom_minimum_size = Vector2(220.0, 310.0)
		image.size_flags_vertical = Control.SIZE_EXPAND_FILL
		image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		image.texture = texture
		image.material = CardView.SHARP
		card_row.add_child(image)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_child(WoodUI.label(name, 25, UI.CREAM, 5))
	var summary := WoodUI.label(description if description != "" else "Стопка пуста.",
		18, UI.CREAM, 4)
	summary.size_flags_vertical = Control.SIZE_EXPAND_FILL
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_child(summary)
	card_row.add_child(info)
	var close := WoodUI.button("Закрыть", UI.BLUE, 20, Vector2(200.0, 52.0))
	content.add_child(close)
	close.pressed.connect(overlay.queue_free)


func _show_card_actions(uid: int, side: int, kind: String, lane: int) -> void:
	if is_instance_valid(_action_popup):
		_action_popup.queue_free()
	_action_popup = null
	var actions: Array = []
	if side == game.turn_player and side < 2:
		for command: Dictionary in game.legal_commands(side):
			var matches_slot: bool = command.get("kind", "") == kind \
				and int(command.get("lane", -1)) == lane
			if matches_slot and command["cmd"] in ["floop", "activate"]:
				actions.append(command)
			elif command["cmd"] == "move_mr_pisk" and int(command.get("uid", -1)) == uid:
				actions.append(command)
	if actions.is_empty():
		_show_card_preview(uid)
		return
	var popup := PanelContainer.new()
	_action_popup = popup
	popup.name = "DarklandsCardActions"
	popup.add_theme_stylebox_override("panel", WoodUI.window())
	popup.z_index = 70
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 6)
	popup.add_child(list)
	for command: Dictionary in actions:
		var action: Dictionary = command.duplicate()
		var button := WoodUI.button(_command_label(action), UI.BLUE, 17,
			Vector2(270.0, Phone.TOUCH if Phone.active else 48.0))
		list.add_child(button)
		button.pressed.connect(func():
			popup.queue_free()
			await _execute(side, action))
	_body.add_child(popup)
	popup.reset_size()
	var anchor := Vector2(HUD_X - popup.size.x - 16.0, 520.0)
	var card_control := _card_control(uid)
	if card_control != null:
		anchor = get_global_transform_with_canvas().affine_inverse() \
			* card_control.get_global_rect().get_center() + Vector2(24.0, -24.0)
	var max_position := Vector2(HUD_X - popup.size.x - 16.0,
		TABLE_SIZE.y - popup.size.y - 16.0)
	popup.position = anchor.clamp(Vector2(12.0, 80.0), max_position)


func _card_art(card) -> Texture2D:
	if card == null:
		return null
	if String(card.id).begins_with("darklands_"):
		return _load_art(DARKLANDS_ART + "creatures/" + String(card.def().get("image", "")).get_file())
	if not CardDB.has_def(card.id):
		return null
	var path := CardDB.image_path(card.id)
	return _load_art(path)


func _load_art(path: String) -> Texture2D:
	if path == "":
		return null
	if not _art_cache.has(path):
		if not ResourceLoader.exists(path):
			push_warning("DarkLands artwork is missing: " + path)
			_art_cache[path] = null
			return null
		var texture = load(path)
		if texture is Texture2D:
			_art_cache[path] = texture
		else:
			push_warning("DarkLands artwork is not a texture: " + path)
			_art_cache[path] = null
			return null
	return _art_cache.get(path)


func _add_actions() -> void:
	var actions := VBoxContainer.new()
	actions.name = "DarklandsActions"
	actions.position = Vector2(HUD_X + 14.0, 504.0)
	actions.size = Vector2(HUD_W - 28.0, 278.0)
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 7)
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(actions)
	var player: int = game.turn_player
	if game.phase == "main" and player < 2:
		if _selected_uid >= 0:
			_add_action(actions, "Снять выбор карты", _clear_selected_card)
		if game.dark_planning_ready[player]:
			_add_action(actions, "Отменить готовность", func():
				await _execute(player, {"cmd": "cancel_ready"}))
		else:
			if game.can_draw_for_action(player):
				_add_action(actions, "Взять карту", func():
					await _execute(player, {"cmd": "draw"}))
			_add_action(actions, "Подтвердить план", func(): await _confirm_plan(player), true)
		for command in game.legal_commands(player):
			if command["cmd"] in ["thaw", "move_mr_pisk"]:
				var action: Dictionary = command.duplicate()
				_add_action(actions, _command_label(action), _execute.bind(player, action))
	if game.phase == "over":
		_add_action(actions, "К настройкам", func(): menu_requested.emit(), true)


func _command_label(command: Dictionary) -> String:
	match command["cmd"]:
		"floop":
			return "Флюп зоны %d%s" % [int(command["lane"]) + 1,
				" героя" if command.get("hero", false) else ""]
		"activate":
			return "Приём зоны %d" % (int(command["lane"]) + 1)
		"thaw":
			return "Растопить зону %d" % (int(command["lane"]) + 1)
		"move_mr_pisk":
			return "Передвинуть Мистера Писка в зону %d" % (int(command["lane"]) + 1)
	return String(command["cmd"])


func _add_action(parent: Control, text: String, action: Callable, primary := false) -> void:
	var button := WoodUI.button(text, WoodUI.GO if primary else UI.BLUE, 20,
		Vector2(HUD_W - 28.0, 54 if Phone.active else 50))
	button.disabled = _busy
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(button)
	button.pressed.connect(action)


func _clear_selected_card() -> void:
	if _selected_uid < 0:
		return
	_selected_uid = -1
	_hide_card_preview()
	_refresh()


func _add_hand() -> void:
	var player: int = game.turn_player
	if player >= 2:
		return
	_hand_layer = Control.new()
	_hand_layer.name = "DarklandsHand"
	_hand_layer.size = Vector2(FIELD_SIZE.x, TABLE_SIZE.y)
	_hand_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(_hand_layer)
	var cards := Control.new()
	cards.name = "DarklandsHandCards"
	cards.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cards.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hand_layer.add_child(cards)
	var commands: Array = game.legal_commands(player)
	var hand: Array = game.players[player].hand
	var spacing := minf(150.0, 760.0 / maxf(float(hand.size()), 1.0))
	for index in hand.size():
		var card = hand[index]
		var playable: Array = commands.filter(func(command):
			return command["cmd"] == "play" and int(command["uid"]) == card.uid)
		var card_width := 180.0
		var card_height := 252.0
		var dx := (float(index) - (float(hand.size()) - 1.0) * 0.5) * spacing
		var card_x := FIELD_SIZE.x * 0.5 + dx - card_width * 0.5
		var card_y := TABLE_SIZE.y - 96.0 - card_height * 0.5 \
			+ pow(dx / 420.0, 2.0) * 46.0
		if card.uid == _selected_uid:
			card_y -= 42.0
		var button := _make_card_button(card, Vector2(card_width, card_height))
		button.name = "DarklandsCard_%d" % card.uid
		button.position = Vector2(card_x, card_y)
		button.z_index = 20 + index
		button.set_meta("darklands_card_uid", card.uid)
		button.set_meta("darklands_hand_y", card_y)
		button.set_meta("darklands_playable", not playable.is_empty())
		button.disabled = _busy
		button.pressed.connect(_select_card.bind(card.uid, playable))
		button.mouse_entered.connect(_hand_card_enter.bind(button, card.uid))
		button.mouse_exited.connect(_hand_card_exit.bind(button, card.uid))
		button.focus_entered.connect(_show_card_preview.bind(card.uid))
		button.focus_exited.connect(_card_preview_mouse_exited.bind(card.uid))
		if card.uid == _selected_uid:
			button.add_theme_stylebox_override("normal", _card_selected_style())
			button.add_theme_stylebox_override("hover", _card_selected_style())
		cards.add_child(button)


func _make_card_button(card, card_size: Vector2) -> Button:
	var button := Button.new()
	button.custom_minimum_size = card_size
	button.size = card_size
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	button.add_theme_stylebox_override("hover", _card_hover_style())
	button.add_theme_stylebox_override("pressed", _card_selected_style())
	button.add_theme_stylebox_override("focus", _card_hover_style())
	var texture := _card_art(card)
	if texture != null:
		var image := TextureRect.new()
		image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT,
			Control.PRESET_MODE_MINSIZE, 2)
		image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		image.texture = texture
		image.material = CardView.SHARP
		image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(image)
	else:
		var definition: Dictionary = card.def()
		button.text = String(definition.get("name", card.card_name()))
		button.add_theme_font_size_override("font_size", 15)
		button.add_theme_color_override("font_color", UI.CREAM)
	return button


func _card_hover_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.07, 0.12, 0.4)
	style.border_color = WoodUI.GOLD
	style.set_border_width_all(4)
	style.set_corner_radius_all(8)
	return style


func _card_selected_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.12, 0.1, 0.06, 0.5)
	style.border_color = WoodUI.GOLD
	style.set_border_width_all(5)
	style.set_corner_radius_all(8)
	return style


func _hand_card_enter(button: Button, uid: int) -> void:
	_show_card_preview(uid)
	button.z_index = 220
	button.position.y = float(button.get_meta("darklands_hand_y")) - 28.0


func _hand_card_exit(button: Button, uid: int) -> void:
	if uid != _selected_uid:
		button.position.y = float(button.get_meta("darklands_hand_y"))
		button.z_index = 20 + int(button.get_index())
	_card_preview_mouse_exited(uid)


func _add_darklands_log() -> void:
	var panel := PanelContainer.new()
	panel.name = "DarklandsLog"
	panel.position = Vector2(HUD_X + 14.0, 795.0)
	panel.size = Vector2(HUD_W - 28.0, 270.0)
	panel.add_theme_stylebox_override("panel", WoodUI.plate(UI.CREAM, 2, 24))
	_body.add_child(panel)
	_log_text = RichTextLabel.new()
	_log_text.bbcode_enabled = true
	_log_text.fit_content = true
	_log_text.scroll_active = false
	_log_text.add_theme_color_override("default_color", UI.CREAM)
	panel.add_child(_log_text)
	_log_text.text = "\n".join(_recent_logs())


func _recent_logs() -> PackedStringArray:
	var lines := PackedStringArray()
	for i in range(maxi(0, game.log_lines.size() - 5), game.log_lines.size()):
		lines.append(String(game.log_lines[i]))
	return lines


func _select_card(uid: int, legal: Array) -> void:
	if _busy:
		return
	if legal.is_empty():
		_show_card_preview(uid)
		return
	var command: Dictionary = legal[0]
	if int(command.get("lane", -1)) < 0:
		await _execute(game.turn_player, command)
		return
	_selected_uid = uid
	_refresh()


func _play_selected_in_lane(lane: int) -> void:
	if _selected_uid < 0 or _busy:
		return
	for command in game.legal_commands(game.turn_player):
		if command["cmd"] == "play" and int(command["uid"]) == _selected_uid \
				and int(command["lane"]) == lane:
			_selected_uid = -1
			await _execute(game.turn_player, command)
			return


func _select_hero(target: int) -> void:
	if _busy or target == game.turn_player or target >= 2:
		return
	_issue({"cmd": "select_hero", "player": target})


func _confirm_plan(player: int) -> void:
	if player != game.turn_player or player >= 2:
		return
	await _issue_as(player, {"cmd": "end_turn"})
	if game.phase == "main" and game.dark_planning_ready[player] \
			and not game.dark_planning_ready.all(func(is_ready): return is_ready):
		await _issue_as(player, {"cmd": "select_hero", "player": 1 - player})


func _execute(player: int, command: Dictionary) -> void:
	if _busy or game == null or game.phase == "over":
		return
	_busy = true
	_selected_uid = -1
	_hide_card_preview()
	_refresh()
	await game.run_command(player, command)
	_busy = false
	_refresh()


func _animate_game_event(event: Dictionary, flight: Control = null) -> void:
	var kind := String(event.get("type", ""))
	if kind == "actions" and not event.has("gain"):
		return
	var lane := int(event.get("lane", -1))
	var side := int(event.get("p", -1))
	var target: Control
	var flight_target: Control
	var color := UI.CREAM
	var text := ""
	var duration := 0.22

	match kind:
		"play":
			target = _lane_side_control(side, lane) if lane >= 0 else _status_control(side)
			color = WoodUI.GOLD
			text = "СЫГРАНО"
		"attack":
			target = _lane_side_control(side, lane)
			flight_target = _attack_target(event)
			color = UI.ORANGE
			text = "АТАКА"
		"damage":
			target = _lane_side_control(side, lane)
			color = WoodUI.RED
			text = "−%d" % int(event.get("amount", 0))
		"heal":
			target = _lane_side_control(side, lane)
			color = UI.GREEN
			text = "+%d" % int(event.get("amount", 0))
		"player_damage":
			target = _status_control(side)
			color = WoodUI.RED
			text = "−%d HP" % int(event.get("amount", 0))
		"player_heal":
			target = _status_control(side)
			color = UI.GREEN
			text = "+%d HP" % int(event.get("amount", 0))
		"flip_land":
			target = _lane_control(lane)
			color = UI.BLUE
			text = "ЗЕМЛЯ ПЕРЕВЁРНУТА"
		"freeze":
			target = _lane_control(lane)
			color = UI.BLUE
			text = "ЗАМОРОЖЕНО" if event.get("frozen", false) else "ОТТАЯЛО"
		"draw":
			target = _card_control(int(event.get("uid", -1)))
			color = UI.BLUE
			text = "ВЗЯТА КАРТА"
		"draw_fail":
			target = _body
			color = WoodUI.RED
			text = "КОЛОДА ПУСТА"
		"ready":
			target = _card_control_in_play(int(event.get("uid", -1)))
			color = UI.GREEN
			text = "ГОТОВ"
			duration = 0.1
		"floop":
			target = _lane_side_control(side, lane)
			color = UI.GREEN
			text = "ФЛЮП!"
		"activate":
			target = _lane_side_control(side, lane)
			color = UI.BLUE
			text = "СПОСОБНОСТЬ"
		"buff":
			target = _card_control_in_play(int(event.get("uid", -1)))
			color = UI.GREEN if event.get("good", true) else UI.ORANGE
			text = String(event.get("text", "ИЗМЕНЕНИЕ"))
		"move", "move_building":
			target = _lane_side_control(side, int(event.get("to", -1)))
			color = UI.BLUE
			text = "ПЕРЕМЕЩЕНИЕ"
		"spell":
			target = _body
			color = UI.PURPLE
			text = "ЗАКЛИНАНИЕ"
		"steal":
			target = _body
			color = UI.PURPLE
			text = "УКРАДЕНО"
		"land":
			target = _lane_side_control(side, lane)
			color = WoodUI.GOLD
			text = "НОВАЯ ЗЕМЛЯ"
		"hero_text":
			target = _status_control(side)
			color = UI.GREEN if event.get("good", true) else UI.ORANGE
			text = String(event.get("text", ""))
		"hero_power":
			target = _status_control(side)
			color = UI.PURPLE
			text = "СПОСОБНОСТЬ ГЕРОЯ"
		"leave":
			target = _lane_side_control(side, lane)
			if String(event.get("reason", "")) == "destroy":
				color = WoodUI.RED
				text = "УНИЧТОЖЕНО"
			elif String(event.get("reason", "")) == "bounce":
				color = UI.BLUE
				text = "ВОЗВРАТ В РУКУ"
		"actions":
			target = _status_control(side)
			color = UI.ORANGE
			text = "+%d ДЕЙСТВИЕ" % int(event["gain"])
			duration = 0.1
		"turn_start":
			target = _status_control(side)
			color = UI.hero_color(game.players[side].hero) if side >= 0 and side < game.players.size() else UI.CREAM
			text = "ХОДИТ %s" % game.players[side].name.to_upper() if side >= 0 and side < game.players.size() else "НОВЫЙ ХОД"
		"phase":
			await _show_phase_banner(String(event.get("phase", "")))
			return
		"curse_reveal":
			await _show_curse_reveal(String(event.get("id", "")))
			return
		"lands":
			await _show_phase_banner("lands")
			return
		_:
			return

	if target == null or not is_instance_valid(target):
		if is_instance_valid(flight):
			flight.queue_free()
		return
	match kind:
		"play":
			UI.sfx("place")
		"attack":
			UI.sfx("attack")
		"damage", "player_damage":
			UI.sfx("hit")
		"heal", "player_heal":
			UI.sfx("heal")
		"draw":
			UI.sfx("draw")
		"flip_land", "freeze":
			UI.sfx("flip")
		"floop":
			UI.sfx("floop")
		"activate", "buff":
			UI.sfx("buff")
		"spell":
			UI.sfx("spell")
		"steal":
			UI.sfx("spell")
		"actions":
			UI.sfx("chip")
		"leave":
			UI.sfx("death" if String(event.get("reason", "")) == "destroy" else "card")
		"move", "move_building":
			UI.sfx("card")
		"land":
			UI.sfx("land")
		"hero_power":
			UI.sfx("hero_power")
	if is_instance_valid(flight):
		await _animate_flight(flight, flight_target if flight_target != null else target)
	await _animate_target(target, color, text, duration)


func _capture_event_flight(event: Dictionary) -> Control:
	var kind := String(event.get("type", ""))
	var side := int(event.get("p", -1))
	var lane := int(event.get("lane", -1))
	var source: Control
	match kind:
		"play":
			source = _card_control(int(event.get("uid", -1)))
		"spell":
			source = _card_control(int(event.get("uid", -1)))
		"attack":
			source = _lane_side_control(side, lane)
		"leave":
			source = _lane_side_control(side, lane)
		"move":
			source = _lane_side_control(side, int(event.get("from", -1)))
		"move_building":
			source = _lane_side_control(side, int(event.get("from", -1)))
		_:
			return null
	if source == null or not is_instance_valid(source) or not source.is_inside_tree():
		return null
	var source_rect := source.get_global_rect()
	var transform := get_global_transform_with_canvas().affine_inverse()
	var flight := source.duplicate() as Control
	if flight == null:
		return null
	flight.name = "DarklandsCardFlight"
	flight.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	flight.position = transform * source_rect.position
	flight.size = source_rect.size
	flight.z_index = 120
	flight.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flight.focus_mode = Control.FOCUS_NONE
	add_child(flight)
	return flight


func _attack_target(event: Dictionary) -> Control:
	if event.get("target", "") == "creature":
		var location: Dictionary = game.where(int(event.get("target_uid", -1)))
		return _lane_side_control(int(location.get("p", -1)), int(location.get("lane", -1)))
	if event.has("target_player"):
		return _status_control(int(event["target_player"]))
	return null


func _lane_control(lane: int) -> Control:
	if lane < 0 or lane >= game.LANES:
		return null
	return find_child("Lane_%d" % lane, true, false) as Control


func _lane_side_control(side: int, lane: int) -> Control:
	if side < 0 or side >= game.players.size() or lane < 0 or lane >= game.LANES:
		return null
	return find_child("Lane_%d_Side_%d" % [lane, side], true, false) as Control


func _status_control(side: int) -> Control:
	if side < 0 or side >= game.players.size():
		return null
	return find_child("DarklandsStatus_%d" % side, true, false) as Control


func _card_control(uid: int) -> Control:
	if uid < 0:
		return null
	for button: Button in find_children("*", "Button", true, false):
		if int(button.get_meta("darklands_card_uid", -1)) == uid:
			return button
	return find_child("DarklandsHand", true, false) as Control


func _card_control_in_play(uid: int) -> Control:
	if uid < 0:
		return null
	var location: Dictionary = game.where(uid)
	if location.get("zone", "") in ["creature", "building"]:
		return _lane_side_control(int(location.get("p", -1)), int(location.get("lane", -1)))
	return null


func _animate_target(target: Control, color: Color, text: String, duration := 0.22) -> void:
	var point: Vector2 = get_global_transform_with_canvas().affine_inverse() \
		* target.get_global_rect().get_center()
	if text != "":
		UI.float_text(self, point, text, color, 30, 48, 0.55)
	UI.burst(self, point, color, 14, 300.0, 7.0)
	var base_scale := target.scale
	var base_modulate := target.modulate
	target.pivot_offset = target.size * 0.5
	var tween := target.create_tween().set_parallel()
	tween.tween_property(target, "scale", base_scale * 1.045, duration * 0.45) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(target, "modulate", color.lightened(0.35), duration * 0.4)
	tween.chain().tween_property(target, "scale", base_scale, duration * 0.55) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(target, "modulate", base_modulate, duration * 0.55)
	await tween.finished


func _animate_flight(flight: Control, target: Control) -> void:
	if not is_instance_valid(flight) or not is_instance_valid(target):
		if is_instance_valid(flight):
			flight.queue_free()
		return
	var transform := get_global_transform_with_canvas().affine_inverse()
	var target_center: Vector2 = transform * target.get_global_rect().get_center()
	var tween := flight.create_tween().set_parallel()
	tween.tween_property(flight, "position", target_center - flight.size * 0.5, 0.28) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tween.tween_property(flight, "scale", Vector2.ONE * 0.58, 0.28) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tween.tween_property(flight, "modulate:a", 0.35, 0.28)
	await tween.finished
	if is_instance_valid(flight):
		flight.queue_free()


func _show_phase_banner(phase: String) -> void:
	var labels := {
		"invasion": "ВТОРЖЕНИЕ",
		"main": "СОВМЕСТНОЕ ПЛАНИРОВАНИЕ",
		"curse": "ФАЗА ПРОКЛЯТИЙ",
		"curse_complete": "ПРОКЛЯТИЯ ЗАВЕРШЕНЫ",
		"attack": "БОЙ",
		"fight_complete": "БОЙ ЗАВЕРШЁН",
		"round_cleanup": "ЗАВЕРШЕНИЕ РАУНДА",
		"round_end": "НОВЫЙ РАУНД",
		"over": "ПАРТИЯ ОКОНЧЕНА",
		"lands": "ЗЕМЛИ ОБНОВЛЕНЫ",
	}
	if not labels.has(phase):
		return
	var banner := WoodUI.label(String(labels[phase]), 34 if not Phone.active else 25,
		WoodUI.GOLD, 7)
	banner.name = "DarklandsPhaseBanner"
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	banner.size = Vector2(minf(size.x - 24.0, 720.0), 90.0)
	banner.position = Vector2((size.x - banner.size.x) * 0.5, size.y * 0.42)
	banner.pivot_offset = banner.size * 0.5
	banner.modulate.a = 0.0
	banner.scale = Vector2.ONE * 0.82
	banner.z_index = 90
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(banner)
	var tween := create_tween().set_parallel()
	tween.tween_property(banner, "modulate:a", 1.0, 0.1)
	tween.tween_property(banner, "scale", Vector2.ONE, 0.18) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.chain().tween_interval(0.12)
	tween.chain().tween_property(banner, "modulate:a", 0.0, 0.12)
	tween.chain().tween_callback(banner.queue_free)
	await tween.finished


func _show_curse_reveal(id: String) -> void:
	_curse_continue_pending = false
	_curse_reveal_active = true
	var entry := _curse_entry(id)
	var image_path := String(entry.get("image", ""))
	if image_path == "":
		push_error("DarkLands curse has no artwork: " + id)
		_curse_reveal_active = false
		return
	var texture := _load_art(DARKLANDS_ART + "curses/" + image_path)
	if texture == null:
		push_error("Unable to display DarkLands curse card: " + id)
		_curse_reveal_active = false
		return

	var overlay := ColorRect.new()
	overlay.name = "DarklandsCurseReveal"
	overlay.color = Color(0.02, 0.01, 0.04, 0.0)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.z_index = 100
	overlay.gui_input.connect(_on_curse_reveal_input)
	add_child(overlay)

	var viewport := get_viewport_rect().size
	var max_size := Vector2(viewport.x * 0.72, viewport.y * 0.9)
	var texture_size := Vector2(texture.get_size())
	var image_size := texture_size * minf(max_size.x / texture_size.x,
		max_size.y / texture_size.y)
	var image := TextureRect.new()
	image.name = "DarklandsCurseCard"
	image.position = (viewport - image_size) * 0.5
	image.size = image_size
	image.pivot_offset = image_size * 0.5
	image.scale = Vector2.ONE * 0.86
	image.modulate.a = 0.0
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.texture = texture
	image.mouse_filter = Control.MOUSE_FILTER_STOP
	image.gui_input.connect(_on_curse_reveal_input)
	overlay.add_child(image)
	await get_tree().process_frame
	var tween := create_tween().set_parallel()
	tween.tween_property(overlay, "color:a", 0.55, 0.14)
	tween.tween_property(image, "modulate:a", 1.0, 0.14)
	tween.tween_property(image, "scale", Vector2.ONE, 0.2) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	UI.sfx("deal")
	await tween.finished
	if not _curse_continue_pending:
		await _curse_continue_requested
	_curse_reveal_active = false
	_curse_continue_pending = false
	var fade := create_tween().set_parallel()
	fade.tween_property(overlay, "color:a", 0.0, 0.14)
	fade.tween_property(image, "modulate:a", 0.0, 0.14)
	fade.chain().tween_callback(overlay.queue_free)
	await fade.finished


func _on_curse_reveal_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		_request_curse_continue()


func _request_curse_continue() -> void:
	if not _curse_reveal_active or _curse_continue_pending:
		return
	_curse_continue_pending = true
	_curse_continue_requested.emit()


func _curse_entry(id: String) -> Dictionary:
	var catalog := _read_catalog()
	var effect_catalog: Dictionary = catalog.get("card_effect_summaries", {})
	if not effect_catalog.get("curses", []) is Array:
		push_warning("Invalid DarkLands curse catalog: " + CATALOG_PATH)
		return {}
	for entry: Dictionary in effect_catalog["curses"]:
		if String(entry.get("id", "")) == id:
			return entry
	push_warning("DarkLands curse is missing from catalog: " + id)
	return {}


func _read_catalog() -> Dictionary:
	if _catalog_loaded:
		return _catalog_cache
	_catalog_loaded = true
	var file := FileAccess.open(CATALOG_PATH, FileAccess.READ)
	if file == null:
		push_warning("Unable to read DarkLands catalog: " + CATALOG_PATH)
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		push_warning("Invalid DarkLands catalog: " + CATALOG_PATH)
		return {}
	_catalog_cache = parsed
	return _catalog_cache

extends CanvasLayer

const Data = preload("res://scripts/tournament/tournament_data.gd")
const Store = preload("res://scripts/tournament/tournament_store.gd")
const Observer = preload("res://scripts/tournament/match_observer.gd")
const Social = preload("res://scripts/net/social.gd")
const UI = preload("res://scripts/ui/ui_kit.gd")
const WoodUI = preload("res://scripts/ui/wood_ui.gd")
const Board = preload("res://scripts/ui/board.gd")
const Replay = preload("res://scripts/core/replay.gd")
const CardDB = preload("res://scripts/core/card_db.gd")

const POLL_SECONDS := 6.0
const PROFILE_POLL_SECONDS := 18.0
const WATCH_RETRY_SECONDS := 12.0
const FRIEND_RETRY_MS := 30000

class BracketLinks extends Control:
	var links: Array = []

	func _draw() -> void:
		for link: Dictionary in links:
			var start: Vector2 = link["start"]
			var finish: Vector2 = link["end"]
			var mid_x := (start.x + finish.x) / 2.0
			var color: Color = link["color"]
			draw_polyline(PackedVector2Array([start, Vector2(mid_x, start.y),
				Vector2(mid_x, finish.y), finish]), color, 2.0, true)


var m
var tournament: Dictionary = {}
var _organizer_open := false
var _running := false
var _root: Control
var _reopen_button: Button
var _content: VBoxContainer
var _status: Label
var _name_input: LineEdit
var _player_input: LineEdit
var _broadcast_input: LineEdit
var _pending_messages_label: Label
var _message_next_at := 0
var _friend_select: OptionButton
var _friend_names: Array[String] = []
var _friend_filter := ""
var _inviting := false
var _accepting_friends := false
var _friend_retry_at := {}
var _friend_errors := {}
var _friend_check_at := 0
var _order_input: LineEdit
var _ban_selected := {"cards": {}, "heroes": {}}
var _ban_searches := {}
var _ban_lists := {}
var _ban_selected_labels := {}
var _ban_catalogs := {}
var _ban_name_input: LineEdit
var _ban_preset_select: OptionButton
var _ban_refreshing := false
var _saved_select: OptionButton
var _kind_select: OptionButton
var _wins_select: OptionButton
var _match_rows := {}
var _readiness_byes: Label
var _observers := {}
var _watch_requested := {}
var _monitor_grid: GridContainer
var _monitor_cards := {}
var _open_monitor_ids := {}
var _mini_boards := {}
const MINI_CATCH_UP := 12
var _mini_generation := 0
var _mini_tokens := {}
var _poll_elapsed := 0.0
var _matches_polling := false
var _profile_elapsed := 0.0
var _profile_polling := false
var _confirm: ConfirmationDialog


func setup(main) -> void:
	m = main
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	m.social.message.connect(_on_social_message)
	m.social.changed.connect(_on_social_changed)


func _ready() -> void:
	_build_shell()
	_running = OS.get_cmdline_user_args().has("--tournament-organizer")
	_reopen_button.visible = _running
	var ids := Store.ids()
	if not ids.is_empty():
		tournament = Store.load_tournament(ids[0])
	_render()


func _process(delta: float) -> void:
	if not _running:
		return
	if m.social.link_up and Time.get_ticks_msec() >= _friend_check_at:
		_friend_check_at = Time.get_ticks_msec() + 5000
		_accept_friend_requests.call_deferred()
	if tournament.is_empty():
		return
	if Time.get_ticks_msec() >= _message_next_at:
		_flush_pending_messages()
	_poll_elapsed += delta
	if _poll_elapsed >= POLL_SECONDS and not _matches_polling:
		_poll_elapsed = 0.0
		_poll_active_matches.call_deferred()
	_profile_elapsed += delta
	if _profile_elapsed >= PROFILE_POLL_SECONDS and not _profile_polling:
		_profile_elapsed = 0.0
		_poll_profiles.call_deferred()


func open() -> void:
	_running = true
	_organizer_open = true
	_root.visible = true
	_reopen_button.visible = false
	_render()
	_accept_friend_requests.call_deferred()


func close() -> void:
	_organizer_open = false
	_root.visible = false
	_reopen_button.visible = true


func handle_watch_message(ch: String, msg: Dictionary) -> bool:
	if not _running or tournament.is_empty():
		return false
	if msg.get("me", false) or msg.get("sys", false) or ch == Social.COMMON or ch == Social.GAME:
		return false
	if not msg.get("live", false):
		return false
	var text := String(msg.get("text", "")).strip_edges()
	if text == Social.WATCH_NONE:
		for match_id in _watch_requested.keys():
			var pending: Dictionary = _watch_requested[match_id]
			if _same_nick(ch, String(pending.get("nick", ""))):
				_watch_requested.erase(match_id)
				var game_match := Data.find_match(tournament, String(match_id))
				if not game_match.is_empty():
					game_match["watch_retry_at"] = Time.get_ticks_msec() + 30000
				_set_watch_status(String(match_id), "Игру пока нельзя смотреть")
				return true
		return false
	var code := Social.watch_code_in(text)
	if code == "":
		return false
	for match_id in _watch_requested.keys():
		var pending: Dictionary = _watch_requested[match_id]
		if _same_nick(ch, String(pending.get("nick", ""))):
			_watch_requested.erase(match_id)
			_start_observer(Data.find_match(tournament, String(match_id)), code)
			return true
	return false


func _build_shell() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.visible = false
	add_child(_root)
	_reopen_button = WoodUI.button("Турнир", UI.PURPLE, 18, Vector2(130, 42))
	_reopen_button.position = Vector2(18, 18)
	_reopen_button.visible = false
	_reopen_button.pressed.connect(open)
	add_child(_reopen_button)
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.01, 0.05, 0.88)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(shade)
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 36
	panel.offset_top = 30
	panel.offset_right = -36
	panel.offset_bottom = -30
	panel.add_theme_stylebox_override("panel", _panel_style())
	_root.add_child(panel)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	panel.add_child(outer)
	var header := HBoxContainer.new()
	outer.add_child(header)
	header.add_child(WoodUI.label("Турнирный организатор", 34, UI.CREAM, 5))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	var login := WoodUI.button("Войти", UI.BLUE, 22, Vector2(130, 48))
	login.pressed.connect(func(): m.show_login())
	header.add_child(login)
	var exit := WoodUI.button("Закрыть", UI.RED, 22, Vector2(130, 48))
	exit.pressed.connect(close)
	header.add_child(exit)
	_status = WoodUI.label("", 18, UI.CREAM, 3)
	outer.add_child(_status)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 12)
	scroll.add_child(_content)
	_confirm = ConfirmationDialog.new()
	_confirm.title = "Подтвердить изменение"
	_root.add_child(_confirm)


func _render() -> void:
	if _content == null:
		return
	_clear_mini_boards()
	for child in _content.get_children():
		child.queue_free()
	_match_rows.clear()
	_readiness_byes = null
	_pending_messages_label = null
	_monitor_cards.clear()
	_monitor_grid = null
	_saved_section()
	if tournament.is_empty():
		_status.text = "Создай новый турнир или загрузи сохранённый."
		return
	_status.text = _connection_status()
	_tournament_section()
	_players_section()
	_bans_section()
	_bracket_section()


func _saved_section() -> void:
	var row := HBoxContainer.new()
	_content.add_child(row)
	_name_input = LineEdit.new()
	_name_input.placeholder_text = "Название нового турнира"
	_name_input.custom_minimum_size.x = 280
	row.add_child(_name_input)
	_kind_select = _make_kind_select("double")
	row.add_child(_kind_select)
	_wins_select = _make_wins_select(2)
	row.add_child(_wins_select)
	var create := WoodUI.button("Создать турнир", UI.GREEN, 20, Vector2(190, 46))
	create.pressed.connect(_create_tournament)
	row.add_child(create)
	_saved_select = OptionButton.new()
	_saved_select.custom_minimum_size.x = 280
	_saved_select.add_item("Загрузить сохранённый турнир")
	for id in Store.ids():
		var saved := Store.load_tournament(id)
		if not saved.is_empty():
			_saved_select.add_item("%s — %s" % [String(saved.get("name", "Турнир")), id], _saved_select.item_count)
			_saved_select.set_item_metadata(_saved_select.item_count - 1, id)
	row.add_child(_saved_select)
	var load_button := WoodUI.button("Открыть", UI.BLUE, 20, Vector2(120, 46))
	load_button.pressed.connect(_load_selected)
	row.add_child(load_button)


func _fill_friend_select() -> void:
	if _friend_select == null or not is_instance_valid(_friend_select):
		return
	_friend_select.clear()
	_friend_select.add_item("Выбрать друга")
	var needle := _friend_filter.to_lower()
	for nick in _friend_names:
		if needle == "" or nick.to_lower().contains(needle):
			_friend_select.add_item(nick)
			_friend_select.set_item_metadata(_friend_select.item_count - 1, nick)
	if needle != "" and _friend_select.item_count > 1:
		_friend_select.select(1)


func _make_kind_select(current: String) -> OptionButton:
	var select := OptionButton.new()
	for kind in Data.KINDS:
		select.add_item(String(Data.KIND_NAMES[kind]))
		select.set_item_metadata(select.item_count - 1, kind)
		if kind == current:
			select.select(select.item_count - 1)
	return select


func _make_wins_select(current: int) -> OptionButton:
	var select := OptionButton.new()
	select.add_item("До 1 победы")
	select.set_item_metadata(0, 1)
	select.add_item("До 2 побед")
	select.set_item_metadata(1, 2)
	select.select(0 if current <= 1 else 1)
	return select


func _selected_kind(select: OptionButton) -> String:
	return String(select.get_item_metadata(select.selected)) if select.selected >= 0 else "double"


func _selected_wins(select: OptionButton) -> int:
	return int(select.get_item_metadata(select.selected)) if select.selected >= 0 else 2


func _tournament_section() -> void:
	var row := HBoxContainer.new()
	_content.add_child(row)
	row.add_child(WoodUI.label("%s  ·  %s" % [String(tournament.get("name", "Турнир")), _phase_text()], 26, UI.CREAM, 4))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	var save := WoodUI.button("Сохранить", UI.BLUE, 18, Vector2(125, 42))
	save.pressed.connect(_save)
	row.add_child(save)
	if not tournament.get("started", false):
		var kind_select := _make_kind_select(Data.kind_of(tournament))
		var wins_select := _make_wins_select(Data.wins_needed(tournament))
		var apply_format := func(_index: int) -> void:
			Data.set_format(tournament, _selected_kind(kind_select), _selected_wins(wins_select))
			_save()
			_render()
		kind_select.item_selected.connect(apply_format)
		wins_select.item_selected.connect(apply_format)
		row.add_child(kind_select)
		row.add_child(wins_select)
		var start := WoodUI.button("Начать турнир", UI.GREEN, 18, Vector2(165, 42))
		start.pressed.connect(_start_tournament)
		row.add_child(start)
	else:
		row.add_child(WoodUI.label("%s · до %s" % [Data.KIND_NAMES.get(Data.kind_of(tournament), ""), _wins_text()], 17, UI.ORANGE, 3))
		var recreate := WoodUI.button("Пересоздать", UI.RED, 18, Vector2(145, 42))
		recreate.pressed.connect(_confirm_regenerate)
		row.add_child(recreate)


func _players_section() -> void:
	_add_section_title("Игроки")
	var row := HBoxContainer.new()
	_content.add_child(row)
	_player_input = LineEdit.new()
	_player_input.placeholder_text = "Ник игрока (можно добавить офлайн)"
	_player_input.custom_minimum_size.x = 320
	row.add_child(_player_input)
	var add := WoodUI.button("Добавить игрока", UI.GREEN, 18, Vector2(160, 42))
	add.disabled = bool(tournament.get("started", false)) and not Data.can_add_late_player(tournament)
	add.pressed.connect(_add_player)
	row.add_child(add)
	var friends_row := HBoxContainer.new()
	_content.add_child(friends_row)
	_friend_select = OptionButton.new()
	_friend_select.custom_minimum_size.x = 320
	var friend_search := LineEdit.new()
	friend_search.placeholder_text = "Поиск друга по имени"
	friend_search.clear_button_enabled = true
	friend_search.custom_minimum_size.x = 220
	friend_search.text = _friend_filter
	friend_search.text_changed.connect(func(t: String):
		_friend_filter = t.strip_edges()
		_fill_friend_select())
	friends_row.add_child(friend_search)
	_fill_friend_select()
	friends_row.add_child(_friend_select)
	var refresh_friends := WoodUI.button("Обновить список друзей", UI.BLUE, 17, Vector2(220, 42))
	refresh_friends.pressed.connect(_load_friends)
	friends_row.add_child(refresh_friends)
	var add_friend := WoodUI.button("Добавить выбранного", UI.GREEN, 17, Vector2(200, 42))
	add_friend.disabled = _friend_names.is_empty() or (bool(tournament.get("started", false)) and not Data.can_add_late_player(tournament))
	add_friend.pressed.connect(_add_selected_friend)
	friends_row.add_child(add_friend)
	if not tournament.get("started", false):
		var invite := WoodUI.button("Пригласить всех друзей", UI.BLUE, 17, Vector2(250, 42))
		invite.disabled = not m.social.link_up or _inviting
		invite.tooltip_text = "Загружает актуальный список друзей и просит ответить + для участия."
		invite.pressed.connect(func(): _load_friends(true))
		_content.add_child(invite)
		var waiting_invites := 0
		for entry: Dictionary in tournament.get("invitations", {}).values():
			if entry.get("status", "") == "waiting":
				waiting_invites += 1
		_content.add_child(WoodUI.label("Приглашения: ожидают ответа — %d" % waiting_invites, 16, UI.CREAM, 2))
	var names := PackedStringArray()
	for player: Dictionary in tournament.get("players", []):
		var result := "%s  (%d–%d)" % [String(player.get("nick", "")), int(player.get("w", 0)), int(player.get("l", 0))]
		names.append(result)
	_content.add_child(WoodUI.label(",  ".join(names) if not names.is_empty() else "Пока нет игроков.", 18, UI.CREAM, 3))
	var broadcast_row := HBoxContainer.new()
	_content.add_child(broadcast_row)
	_broadcast_input = LineEdit.new()
	_broadcast_input.placeholder_text = "Сообщение всем участникам"
	_broadcast_input.max_length = Social.TEXT_MAX
	_broadcast_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	broadcast_row.add_child(_broadcast_input)
	var broadcast := WoodUI.button("Отправить всем", UI.BLUE, 17, Vector2(180, 42))
	broadcast.disabled = tournament.get("players", []).is_empty()
	broadcast.pressed.connect(func(): _broadcast_to_players(_broadcast_input.text))
	broadcast_row.add_child(broadcast)
	_pending_messages_label = WoodUI.label("", 15, UI.CREAM, 2)
	_content.add_child(_pending_messages_label)
	_refresh_pending_messages()
	if tournament.get("started", false):
		var late_hint := "Поздний участник получит bye в следующей стадии; добавление недоступно перед финалом."
		match Data.kind_of(tournament):
			"swiss":
				late_hint = "Поздний участник включается в жеребьёвку следующего тура с нулём очков."
			"round_robin":
				late_hint = "В круговой системе добавлять игроков после старта нельзя."
			"single":
				late_hint = "Поздний участник получит bye в следующем раунде; добавление недоступно перед финалом."
		_content.add_child(WoodUI.label(late_hint, 15, UI.CREAM, 2))
		var waiting: Array = tournament.get("late_entries", [])
		if not waiting.is_empty():
			var waiting_names := PackedStringArray()
			for player_id in waiting:
				waiting_names.append(Data.player_name(tournament, int(player_id)))
			_content.add_child(WoodUI.label("Ожидают следующую стадию с bye: %s" % ", ".join(waiting_names), 16, UI.BLUE, 2))


func _bans_section() -> void:
	_add_section_title("Запрещённые карты и герои")
	_ban_selected = {
		"cards": _id_map(tournament.get("banned_cards", [])),
		"heroes": _normalize_hero_bans(tournament.get("banned_heroes", []))
	}
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	_content.add_child(row)
	row.add_child(_ban_picker("cards", "Карты"))
	row.add_child(_ban_picker("heroes", "Герои и колоды"))
	var apply := WoodUI.button("Применить", UI.BLUE, 18, Vector2(125, 42))
	apply.pressed.connect(_save_bans)
	_content.add_child(apply)
	var preset_row := HBoxContainer.new()
	preset_row.add_theme_constant_override("separation", 8)
	_content.add_child(preset_row)
	_ban_name_input = LineEdit.new()
	_ban_name_input.placeholder_text = "Название набора банов"
	_ban_name_input.custom_minimum_size.x = 240
	preset_row.add_child(_ban_name_input)
	var save_preset := WoodUI.button("Сохранить в файл", UI.GREEN, 16, Vector2(190, 38))
	save_preset.pressed.connect(_save_ban_preset)
	preset_row.add_child(save_preset)
	_ban_preset_select = OptionButton.new()
	_ban_preset_select.custom_minimum_size.x = 240
	for preset_name in Store.ban_names():
		_ban_preset_select.add_item(preset_name)
	preset_row.add_child(_ban_preset_select)
	var load_preset := WoodUI.button("Загрузить набор", UI.BLUE, 16, Vector2(190, 38))
	load_preset.disabled = _ban_preset_select.item_count == 0
	load_preset.pressed.connect(_load_ban_preset)
	preset_row.add_child(load_preset)
	_content.add_child(WoodUI.label("Баны только фиксируют нарушение в локальной сетке; сам клиент не может остановить игру.", 15, UI.CREAM, 2))


func _ban_picker(kind: String, title: String) -> VBoxContainer:
	var picker := VBoxContainer.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.add_child(WoodUI.label(title, 19, UI.CREAM, 2))
	var search := LineEdit.new()
	search.placeholder_text = "Поиск по названию (русский или английский)"
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(_text: String) -> void: _refresh_ban_list(kind))
	picker.add_child(search)
	_ban_searches[kind] = search
	var item_list := ItemList.new()
	item_list.select_mode = ItemList.SELECT_MULTI
	item_list.custom_minimum_size = Vector2(0, 150)
	item_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	item_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	item_list.multi_selected.connect(_on_ban_item_changed.bind(kind))
	picker.add_child(item_list)
	_ban_lists[kind] = item_list
	var selected_label := WoodUI.label("", 14, UI.CREAM, 2)
	selected_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	picker.add_child(selected_label)
	_ban_selected_labels[kind] = selected_label
	var clear := WoodUI.button("Очистить список", UI.RED, 15, Vector2(160, 34))
	clear.pressed.connect(_clear_bans.bind(kind))
	picker.add_child(clear)
	_refresh_ban_list(kind)
	return picker


func _ban_catalog(kind: String) -> Array:
	if _ban_catalogs.has(kind):
		return _ban_catalogs[kind]
	var catalog: Array = []
	if kind == "cards":
		for id: String in CardDB.card_ids():
			var card := CardDB.get_def(id)
			var name := String(card.get("name", id))
			var english := String(card.get("en", ""))
			catalog.append({
				"key": id.to_lower(),
				"label": name,
				"search": (name + " " + english).to_lower()
			})
	else:
		for id: String in CardDB.hero_ids():
			var hero := CardDB.hero(id)
			var name := String(hero.get("full", hero.get("name", id)))
			catalog.append({
				"key": "deck:" + id.to_lower(),
				"label": name + " — колода",
				"search": (name + " " + String(hero.get("name", ""))).to_lower()
			})
		for id: String in CardDB.hero_card_ids():
			var hero_card := CardDB.hero_card(id)
			var name := String(hero_card.get("name", id))
			catalog.append({
				"key": "hero:" + id.to_lower(),
				"label": name + " — карта героя",
				"search": (name + " " + String(hero_card.get("en", ""))).to_lower()
			})
	catalog.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a["label"]).to_lower() < String(b["label"]).to_lower())
	_ban_catalogs[kind] = catalog
	return catalog


func _refresh_ban_list(kind: String) -> void:
	var item_list: ItemList = _ban_lists[kind]
	var query := String(_ban_searches[kind].text).strip_edges().to_lower()
	var selected: Dictionary = _ban_selected[kind]
	_ban_refreshing = true
	item_list.clear()
	for item: Dictionary in _ban_catalog(kind):
		if query != "" and not String(item["search"]).contains(query):
			continue
		var index := item_list.add_item(String(item["label"]))
		item_list.set_item_metadata(index, String(item["key"]))
		if selected.has(String(item["key"])):
			item_list.select(index)
	_ban_refreshing = false
	_update_ban_selected_label(kind)


func _on_ban_item_changed(index: int, selected: bool, kind: String) -> void:
	if _ban_refreshing:
		return
	var item_list: ItemList = _ban_lists[kind]
	var key := String(item_list.get_item_metadata(index))
	var selection: Dictionary = _ban_selected[kind]
	if selected:
		selection[key] = true
	else:
		selection.erase(key)
	_update_ban_selected_label(kind)


func _update_ban_selected_label(kind: String) -> void:
	var selected: Dictionary = _ban_selected[kind]
	var names := PackedStringArray()
	var found := {}
	for item: Dictionary in _ban_catalog(kind):
		var key := String(item["key"])
		if selected.has(key):
			names.append(String(item["label"]))
			found[key] = true
	for key: String in selected:
		if not found.has(key):
			names.append("Старый сохранённый бан")
	var count := selected.size()
	_ban_selected_labels[kind].text = "Выбрано: %d%s" % [
		count, " — " + ", ".join(names) if not names.is_empty() else ""
	]


func _clear_bans(kind: String) -> void:
	_ban_selected[kind].clear()
	_refresh_ban_list(kind)


func _normalize_hero_bans(values: Array) -> Dictionary:
	var normalized := {}
	for value in values:
		var id := String(value).strip_edges().to_lower()
		if id.begins_with("hero:") or id.begins_with("deck:"):
			normalized[id] = true
		elif CardDB.has_hero_card(id) or CardDB.has_hero(id):
			if CardDB.has_hero_card(id):
				normalized["hero:" + id] = true
			if CardDB.has_hero(id):
				normalized["deck:" + id] = true
		elif id != "":
			normalized[id] = true
	return normalized


func _bracket_section() -> void:
	_add_section_title("Текущая стадия")
	if not tournament.get("started", false):
		_content.add_child(WoodUI.label("Добавь не менее двух игроков и создай сетку.", 18, UI.CREAM, 3))
		return
	if String(tournament.get("phase", "")) == "complete":
		_content.add_child(WoodUI.label("Турнир завершён. Чемпион: %s" % Data.player_name(tournament, int(tournament.get("champion", -1))), 22, UI.GREEN, 3))
	var active: Array = Data.active_matches(tournament)
	if active.is_empty():
		_content.add_child(WoodUI.label("В этой стадии нет матчей.", 18, UI.CREAM, 3))
	else:
		var stage: Dictionary = tournament["stages"][int(tournament["current_stage"])]
		_content.add_child(WoodUI.label("%s — раунд %d" % [_bracket_name(String(stage.get("bracket", ""))), int(stage.get("round", 0))], 22, UI.CREAM, 4))
		var request_all := WoodUI.button("Запросить коды у всех пар", UI.GREEN, 17, Vector2(260, 42))
		request_all.tooltip_text = "Запрос отправляется игроку 1 каждой пары без кода и без ожидающего запроса."
		request_all.disabled = not m.social.link_up
		request_all.pressed.connect(_request_round_room_codes)
		_content.add_child(request_all)
		var request_ready := WoodUI.button("Запросить готовность игроков", UI.BLUE, 17, Vector2(280, 42))
		request_ready.tooltip_text = "Отправляет запрос всем ещё не подтвердившим участникам, включая BYE. Повторное нажатие напоминает ожидающим."
		request_ready.disabled = not m.social.link_up
		request_ready.pressed.connect(_request_round_readiness)
		_content.add_child(request_ready)
		var request_phone := WoodUI.button("Спросить, кто играет с телефона", UI.BLUE, 17, Vector2(310, 42))
		request_phone.tooltip_text = "Отправляет вопрос участникам раунда, включая BYE. Ответ: + или -."
		request_phone.disabled = not m.social.link_up
		request_phone.pressed.connect(_request_round_phone)
		_content.add_child(request_phone)
		_readiness_byes = WoodUI.label("", 16, UI.CREAM, 2)
		_readiness_byes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_content.add_child(_readiness_byes)
		_order_input = LineEdit.new()
		_order_input.placeholder_text = "Ники по порядку пар, через запятую"
		var order_names := PackedStringArray()
		for player_id in stage.get("participants", []):
			order_names.append(Data.player_name(tournament, int(player_id)))
		_order_input.text = ", ".join(order_names)
		var order_row := HBoxContainer.new()
		_content.add_child(order_row)
		order_row.add_child(_order_input)
		var apply_order := WoodUI.button("Сохранить пары", UI.BLUE, 17, Vector2(150, 42))
		apply_order.pressed.connect(_apply_stage_order)
		order_row.add_child(apply_order)
		order_row.visible = Data.kind_of(tournament) != "round_robin"
		_monitor_grid = GridContainer.new()
		_monitor_grid.columns = 1 if get_viewport().get_visible_rect().size.x < 1400 else 2
		_monitor_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_monitor_grid.add_theme_constant_override("h_separation", 10)
		_monitor_grid.add_theme_constant_override("v_separation", 10)
		_content.add_child(_monitor_grid)
		_monitor_cards.clear()
		for game_match: Dictionary in active:
			_add_match_row(game_match)
		_refresh_readiness()
	_history_section()
	_standings_section()


func _history_section() -> void:
	var stages: Array = tournament.get("stages", [])
	if stages.is_empty():
		return
	_add_section_title("Сетка турнира")
	if Data.kind_of(tournament) in ["single", "double"]:
		_elimination_graph(stages)
		_history_corrections(stages)
		return
	for bracket in ["single", "swiss", "round_robin", "upper", "lower", "final", "final_reset"]:
		var bracket_stages: Array = []
		for stage: Dictionary in stages:
			if String(stage.get("bracket", "")) == bracket:
				bracket_stages.append(stage)
		if bracket_stages.is_empty():
			continue
		_content.add_child(WoodUI.label(_bracket_name(bracket), 20, UI.ORANGE, 3))
		var rounds_scroll := ScrollContainer.new()
		rounds_scroll.custom_minimum_size.y = 360
		rounds_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		rounds_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		_content.add_child(rounds_scroll)
		var rounds := HBoxContainer.new()
		rounds.add_theme_constant_override("separation", 12)
		rounds_scroll.add_child(rounds)
		for stage: Dictionary in bracket_stages:
			var round_box := VBoxContainer.new()
			round_box.custom_minimum_size.x = 250
			round_box.add_theme_constant_override("separation", 8)
			rounds.add_child(round_box)
			var round_title := "Раунд %d" % int(stage.get("round", 0)) if bracket in ["upper", "lower", "single", "swiss", "round_robin"] else _bracket_name(bracket)
			round_box.add_child(WoodUI.label(round_title, 17, UI.CREAM, 2))
			for game_match: Dictionary in stage.get("matches", []):
				var match_card := PanelContainer.new()
				match_card.add_theme_stylebox_override("panel", _panel_style())
				round_box.add_child(match_card)
				var match_lines := VBoxContainer.new()
				match_lines.add_theme_constant_override("separation", 2)
				match_card.add_child(match_lines)
				match_lines.add_child(WoodUI.label(String(game_match.get("id", "")), 12, UI.CREAM, 1))
				var p1_id := int(game_match.get("p1", -1))
				var p2_id := int(game_match.get("p2", -1))
				var winner_id := int(game_match.get("winner", -1))
				match_lines.add_child(WoodUI.label("%s  %d" % [
					Data.player_name(tournament, p1_id), int(game_match.get("p1_wins", 0))], 15,
					UI.GREEN if winner_id == p1_id else UI.CREAM, 2))
				match_lines.add_child(WoodUI.label("%s  %d" % [
					Data.player_name(tournament, p2_id), int(game_match.get("p2_wins", 0))], 15,
					UI.GREEN if winner_id == p2_id else UI.CREAM, 2))
				if winner_id >= 0:
					match_lines.add_child(WoodUI.label("Победитель: %s" % Data.player_name(tournament, winner_id), 13, UI.GREEN, 1))
				else:
					var match_state := "Идёт" if int(game_match.get("games", 0)) > 0 else "Ожидает"
					match_lines.add_child(WoodUI.label("Матч: %s" % match_state, 13, UI.CREAM, 1))
			for player_id in stage.get("byes", []):
				var bye_name := Data.player_name(tournament, int(player_id))
				var bye_label := "BYE · %s" % bye_name
				if stage.get("late_byes", []).has(int(player_id)):
					bye_label = "Поздний вход · BYE · %s" % bye_name
				round_box.add_child(WoodUI.label(bye_label, 14, UI.BLUE, 2))
	_history_corrections(stages)


func _history_corrections(stages: Array) -> void:
	var choices := OptionButton.new()
	var legacy_results := false
	for stage: Dictionary in stages:
		for game_match: Dictionary in stage.get("matches", []):
			if game_match.get("status", "") != "complete":
				continue
			if String(game_match.get("result_source", "")) == "profile_stats" or game_match.get("result_review_required", false):
				legacy_results = true
			choices.add_item("%s · %s — %s (%s)" % [
				String(game_match["id"]), Data.player_name(tournament, int(game_match["p1"])),
				Data.player_name(tournament, int(game_match["p2"])), Data.match_result_text(game_match)])
			choices.set_item_metadata(choices.item_count - 1, String(game_match["id"]))
	if choices.item_count == 0:
		choices.free()
		return
	_content.add_child(WoodUI.label("Исправить завершённый матч", 17, UI.ORANGE, 2))
	if legacy_results:
		_content.add_child(WoodUI.label("В старом сохранении есть автоматически засчитанные предположения; проверь результаты вручную.", 15, UI.RED, 2))
	var row := HBoxContainer.new()
	_content.add_child(row)
	choices.custom_minimum_size.x = 280
	row.add_child(choices)
	_add_manual_score_controls(row, "", choices)


func _bracket_graph(stages: Array) -> Dictionary:
	var nodes: Array = []
	var links: Array = []
	var last := {}
	var max_rows := 0
	for column in stages.size():
		var stage: Dictionary = stages[column]
		var next := {}
		var row := 0
		for game_match: Dictionary in stage.get("matches", []):
			var node_index := nodes.size()
			var p1 := int(game_match.get("p1", -1))
			var p2 := int(game_match.get("p2", -1))
			nodes.append({"column": column, "row": row, "match": game_match})
			for seat in 2:
				var id := p1 if seat == 0 else p2
				if last.has(id):
					links.append({"from": int(last[id]["node"]), "to": node_index, "seat": seat,
						"player": id, "outcome": String(last[id]["outcome"])})
			var winner := int(game_match.get("winner", -1))
			if game_match.get("status", "") == "complete" and winner in [p1, p2]:
				next[p1] = {"node": node_index, "outcome": "winner" if winner == p1 else "loser"}
				next[p2] = {"node": node_index, "outcome": "winner" if winner == p2 else "loser"}
			row += 1
		for player_id in stage.get("byes", []):
			var id := int(player_id)
			var node_index := nodes.size()
			nodes.append({"column": column, "row": row, "bye": id})
			if last.has(id):
				links.append({"from": int(last[id]["node"]), "to": node_index, "seat": 0,
					"player": id, "outcome": String(last[id]["outcome"])})
			next[id] = {"node": node_index, "outcome": "bye"}
			row += 1
		for id in next:
			last[id] = next[id]
		max_rows = maxi(max_rows, row)
	return {"nodes": nodes, "links": links, "rows": max_rows}


func _elimination_graph(stages: Array) -> void:
	_content.add_child(WoodUI.label("Переходы по сыгранным стадиям: победа — зелёный, поражение — красный, BYE — синий. Будущие пары не показаны.", 15, UI.CREAM, 2))
	var graph := _bracket_graph(stages)
	var nodes: Array = graph["nodes"]
	var scale_factor := maxf(1.0, float(WoodUI.text_px(15)) / 15.0)
	var width := 250.0 * scale_factor
	var height := 94.0 * scale_factor
	var step_x := 330.0 * scale_factor
	var step_y := 108.0 * scale_factor
	var top := 58.0 * scale_factor
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 400
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_content.add_child(scroll)
	var canvas := Control.new()
	canvas.custom_minimum_size = Vector2(stages.size() * step_x, top + int(graph["rows"]) * step_y + 12)
	scroll.add_child(canvas)
	var lines := BracketLinks.new()
	lines.size = canvas.custom_minimum_size
	lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(lines)
	for link: Dictionary in graph["links"]:
		var source: Dictionary = nodes[int(link["from"])]
		var target: Dictionary = nodes[int(link["to"])]
		var color: Color = UI.GREEN if link["outcome"] == "winner" else (UI.RED if link["outcome"] == "loser" else UI.BLUE)
		lines.links.append({
			"start": Vector2(float(source["column"]) * step_x + width, top + float(source["row"]) * step_y + height / 2),
			"end": Vector2(float(target["column"]) * step_x, top + float(target["row"]) * step_y + (38 + int(link["seat"]) * 23) * scale_factor),
			"color": color
		})
	for column in stages.size():
		var stage: Dictionary = stages[column]
		var title := WoodUI.label("%s · раунд %d" % [_bracket_name(String(stage.get("bracket", ""))), int(stage.get("round", 0))], 17, UI.ORANGE, 2)
		title.position = Vector2(column * step_x, 8 * scale_factor)
		title.size = Vector2(width, 45 * scale_factor)
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		canvas.add_child(title)
	for node: Dictionary in nodes:
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", _panel_style())
		card.position = Vector2(float(node["column"]) * step_x, top + float(node["row"]) * step_y)
		card.size = Vector2(width, height)
		canvas.add_child(card)
		var content := VBoxContainer.new()
		content.add_theme_constant_override("separation", 1)
		card.add_child(content)
		if node.has("bye"):
			content.add_child(WoodUI.label("BYE", 14, UI.BLUE, 1))
			content.add_child(WoodUI.label(Data.player_name(tournament, int(node["bye"])), 15, UI.CREAM, 2))
		else:
			var game_match: Dictionary = node["match"]
			var winner := int(game_match.get("winner", -1))
			var state := "завершён" if game_match.get("status", "") == "complete" else "идёт / ожидает"
			content.add_child(WoodUI.label("%s · %s" % [String(game_match.get("id", "")), state], 13, UI.CREAM, 1))
			card.tooltip_text = "%s — %s" % [Data.player_name(tournament, int(game_match.get("p1", -1))),
				Data.player_name(tournament, int(game_match.get("p2", -1)))]
			for seat in ["p1", "p2"]:
				var id := int(game_match.get(seat, -1))
				var color: Color = UI.GREEN if winner == id else UI.CREAM
				var row := HBoxContainer.new()
				content.add_child(row)
				var line := WoodUI.label(Data.player_name(tournament, id), 15, color, 2)
				line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				line.clip_text = true
				row.add_child(line)
				row.add_child(WoodUI.label(str(int(game_match.get(seat + "_wins", 0))), 15, color, 2))
	lines.queue_redraw()


func _standings_section() -> void:
	if Data.kind_of(tournament) not in ["swiss", "round_robin"] or tournament.get("stages", []).is_empty():
		return
	_add_section_title("Турнирная таблица")
	var table := Data.standings(tournament)
	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 24)
	_content.add_child(grid)
	for header in ["#", "Игрок", "Очки", "П–П", "Разница партий", "Бухгольц"]:
		grid.add_child(WoodUI.label(header, 16, UI.ORANGE, 2))
	for i in table.size():
		var row: Dictionary = table[i]
		var color: Color = UI.GREEN if i == 0 and String(tournament.get("phase", "")) == "complete" else UI.CREAM
		for text in [str(i + 1), Data.player_name(tournament, int(row["id"])), str(row["points"]),
				"%d–%d" % [row["wins"], row["losses"]], str(row["game_diff"]), str(row["buchholz"])]:
			grid.add_child(WoodUI.label(String(text), 16, color, 2))
	if Data.kind_of(tournament) == "swiss":
		_content.add_child(WoodUI.label("Раунд %d из %d. Пары по очкам без повторных встреч; нечётный игрок получает BYE (очко)." % [
			tournament["stages"].size(), int(tournament.get("swiss_rounds", 1))], 15, UI.CREAM, 2))
	_content.add_child(WoodUI.label("Порядок: очки, затем Бухгольц, затем разница партий.", 14, UI.CREAM, 1))


func _add_manual_score_controls(parent: Container, match_id: String, choices: OptionButton = null) -> void:
	var scores := OptionButton.new()
	var needed := Data.wins_needed(tournament)
	for side in 2:
		for loser_wins in needed:
			scores.add_item("P%d: %d:%d" % [side + 1, needed, loser_wins])
	parent.add_child(scores)
	var apply := WoodUI.button("Задать счёт", UI.RED, 14, Vector2(115, 36))
	apply.pressed.connect(func():
		var selected_id := match_id
		if choices != null:
			if choices.selected < 0:
				return
			selected_id = String(choices.get_item_metadata(choices.selected))
		var game_match := Data.find_match(tournament, selected_id)
		if game_match.is_empty():
			return
		var winner := int(game_match["p1"]) if scores.selected < needed else int(game_match["p2"])
		var loser_wins := scores.selected % needed
		_request_manual_result(selected_id, winner, loser_wins))
	parent.add_child(apply)


func _request_manual_result(match_id: String, winner: int, loser_wins: int, source := "manual") -> void:
	var stage := _stage_for_match(match_id)
	if stage.is_empty():
		_status.text = "Матч не найден."
		return
	if Data.has_played_later_matches(tournament, match_id):
		_status.text = "Исправление запрещено: в следующих стадиях уже есть сыгранные или ожидающие проверки матчи."
		return
	var stages: Array = tournament.get("stages", [])
	if stages.find(stage) < stages.size() - 1:
		var tournament_id := String(tournament.get("id", ""))
		_confirm.dialog_text = "Следующие стадии ещё не сыграны и будут пересозданы. Их комнаты, наблюдение и неотправленные автоматические сообщения будут сброшены. Уже отправленные сообщения отозвать нельзя. Продолжить?"
		for connection in _confirm.confirmed.get_connections():
			_confirm.confirmed.disconnect(connection["callable"])
		_confirm.confirmed.connect(func():
			if String(tournament.get("id", "")) == tournament_id:
				_apply_manual_result(match_id, winner, loser_wins, source))
		_confirm.popup_centered()
	else:
		_apply_manual_result(match_id, winner, loser_wins, source)


func _apply_manual_result(match_id: String, winner: int, loser_wins: int, source := "manual") -> void:
	var game_match := Data.find_match(tournament, match_id)
	var stage := _stage_for_match(match_id)
	if game_match.is_empty() or stage.is_empty():
		_status.text = "Матч больше не найден."
		return
	var obsolete_prefixes := _later_stage_message_prefixes(stage)
	if not Data.set_result(tournament, match_id, winner, loser_wins):
		_status.text = "Результат не изменён: проверь участников и сыгранные последующие стадии."
		return
	if source == "profile_confirmed":
		tournament["changes"][-1]["reason"] = "profile_confirmed"
	game_match["result_source"] = source
	game_match.erase("result_review_required")
	game_match.erase("review_game")
	game_match.erase("profile_pending")
	game_match.erase("profile_rejected")
	if game_match.has("profile_baseline"):
		game_match["profile_status"] = "Итоговый счёт подтверждён организатором"
	_discard_pending_prefixes(obsolete_prefixes)
	_queue_round_results(stage)
	_release_observer(match_id)
	_prune_observers()
	_save()
	_render()


func _add_match_row(game_match: Dictionary) -> void:
	var match_id := String(game_match.get("id", ""))
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _panel_style())
	_content.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	var p1 := Data.player_name(tournament, int(game_match.get("p1", -1)))
	var p2 := Data.player_name(tournament, int(game_match.get("p2", -1)))
	var state := "Завершён" if game_match.get("status", "") == "complete" else String(game_match.get("watch_status", "Ожидает"))
	var title := WoodUI.label("%s  %s  %s  —  %s" % [match_id, p1, Data.match_result_text(game_match), p2], 22, UI.CREAM, 4)
	box.add_child(title)
	var info := WoodUI.label("Комната: %s    Просмотр: %s    Источник: %s    %s" % [
		String(game_match.get("room_code", "—")) if String(game_match.get("room_code", "")) != "" else "не создана",
		String(game_match.get("watch_status", "не запрошен")),
		String(game_match.get("result_source", "ожидает")),
		String(game_match.get("profile_status", state))], 16, UI.CREAM, 2)
	box.add_child(info)
	var readiness := WoodUI.label("", 16, UI.CREAM, 2)
	readiness.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(readiness)
	var actions := HBoxContainer.new()
	box.add_child(actions)
	var room := WoodUI.button("Запросить код комнаты у игрока 1", UI.GREEN, 16, Vector2(250, 40))
	room.disabled = game_match.get("status", "") == "complete" or not m.social.link_up \
		or game_match.has("review_game") or game_match.get("result_review_required", false)
	room.pressed.connect(func(): _request_room_code(match_id))
	actions.add_child(room)
	var watch := WoodUI.button("Запросить просмотр", UI.BLUE, 16, Vector2(165, 40))
	watch.disabled = String(game_match.get("room_code", "")) == "" or game_match.get("status", "") == "complete" \
		or game_match.has("review_game") or game_match.get("result_review_required", false)
	watch.pressed.connect(func(): _request_watch(match_id))
	actions.add_child(watch)
	var swap := WoodUI.button("Поменять P1/P2", UI.ORANGE, 16, Vector2(150, 40))
	swap.disabled = game_match.get("status", "") == "complete" or int(game_match.get("games", 0)) > 0 \
		or game_match.has("review_game") or game_match.has("profile_pending")
	swap.tooltip_text = "Меняет, кто создаёт комнату. Доступно до первой сыгранной партии."
	swap.pressed.connect(func(): _swap_match_sides(match_id))
	actions.add_child(swap)
	var monitor := WoodUI.button("Окно матча", UI.PURPLE, 16, Vector2(125, 40))
	monitor.pressed.connect(func(): _toggle_monitor(match_id))
	actions.add_child(monitor)
	_add_manual_score_controls(actions, match_id)
	_add_result_review_controls(box, game_match)
	var assignment := HBoxContainer.new()
	box.add_child(assignment)
	var stage: Dictionary = tournament["stages"][int(tournament["current_stage"])]
	var p1_select := _match_player_select(stage, int(game_match.get("p1", -1)), "Игрок 1")
	var p2_select := _match_player_select(stage, int(game_match.get("p2", -1)), "Игрок 2")
	assignment.add_child(p1_select)
	assignment.add_child(p2_select)
	var apply_pair := WoodUI.button("Назначить игроков", UI.ORANGE, 16, Vector2(190, 38))
	apply_pair.tooltip_text = "Если выбрать игрока из другой пары, его прежний соперник займёт его место."
	apply_pair.disabled = game_match.get("status", "") == "complete" or int(game_match.get("games", 0)) > 0 \
		or game_match.has("review_game") or game_match.has("profile_pending")
	apply_pair.pressed.connect(func():
		if p1_select.selected < 0 or p2_select.selected < 0:
			_status.text = "Выбери обоих игроков."
			return
		_assign_match_players(match_id, int(p1_select.get_item_metadata(p1_select.selected)),
			int(p2_select.get_item_metadata(p2_select.selected)))
	)
	assignment.add_child(apply_pair)
	var violations_label := WoodUI.label("", 17, UI.RED, 3)
	violations_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(violations_label)
	_match_rows[match_id] = {"title": title, "info": info, "violations": violations_label, "readiness": readiness}
	if _open_monitor_ids.has(match_id):
		_add_monitor_card(match_id)
	_refresh_match(match_id)


func _add_result_review_controls(parent: Container, game_match: Dictionary) -> void:
	var match_id := String(game_match.get("id", ""))
	var review: Dictionary = game_match.get("review_game", {})
	if review.is_empty() and game_match.get("result_review_required", false):
		parent.add_child(WoodUI.label("В старом сохранении спорная партия уже включена в счёт. Проверь счёт перед продолжением.", 16, UI.RED, 2))
		var legacy := WoodUI.button("Подтвердить текущий счёт", UI.GREEN, 15, Vector2(220, 38))
		legacy.pressed.connect(func(): _confirm_legacy_review(match_id))
		parent.add_child(legacy)
	if not review.is_empty():
		var reason := "Партия может уже быть учтена по статистике"
		if review.get("reason", "") == "both_violations":
			reason = "Нарушения у обоих игроков"
		elif review.get("reason", "") == "unmapped_violation":
			reason = "Не удалось определить нарушителя"
		if review.get("legacy_profile", false) and review.get("reason", "") != "legacy_profile":
			reason += "; партия может уже быть учтена по статистике"
		parent.add_child(WoodUI.label("%s. Выбери результат партии или не учитывай её:" % reason, 16, UI.RED, 2))
		var row := HBoxContainer.new()
		parent.add_child(row)
		for side in ["p1", "p2"]:
			var player_id := int(game_match[side])
			var button := WoodUI.button("Засчитать " + Data.player_name(tournament, player_id), UI.GREEN, 15, Vector2(180, 38))
			button.pressed.connect(func(): _resolve_review_game(match_id, player_id))
			row.add_child(button)
		var skip := WoodUI.button("Не учитывать партию", UI.BLUE, 15, Vector2(200, 38))
		skip.pressed.connect(func(): _resolve_review_game(match_id, -1))
		row.add_child(skip)
	var proposal: Dictionary = game_match.get("profile_pending", {})
	if not proposal.is_empty():
		var p1 := int(proposal.get("p1", 0))
		var p2 := int(proposal.get("p2", 0))
		parent.add_child(WoodUI.label("Предположение по статистике: %d:%d. Проверь с игроками; счёт ещё не засчитан." % [p1, p2], 16, UI.ORANGE, 2))
		var actions := HBoxContainer.new()
		parent.add_child(actions)
		var needed := Data.wins_needed(tournament)
		if review.is_empty() and ((p1 == needed and p2 < needed) or (p2 == needed and p1 < needed)):
			var accept := WoodUI.button("Подтвердить счёт по статистике", UI.GREEN, 15, Vector2(260, 38))
			accept.pressed.connect(func(): _confirm_profile_result(match_id))
			actions.add_child(accept)
		var reject := WoodUI.button("Отклонить предположение", UI.RED, 15, Vector2(220, 38))
		reject.pressed.connect(func(): _reject_profile_result(match_id))
		actions.add_child(reject)


func _add_section_title(text: String) -> void:
	var label := WoodUI.label(text, 24, UI.ORANGE, 4)
	_content.add_child(label)


func _match_player_select(stage: Dictionary, selected_id: int, placeholder: String) -> OptionButton:
	var select := OptionButton.new()
	select.custom_minimum_size.x = 220
	select.add_item(placeholder)
	for player_id in stage.get("participants", []):
		select.add_item(Data.player_name(tournament, int(player_id)))
		select.set_item_metadata(select.item_count - 1, int(player_id))
		if int(player_id) == selected_id:
			select.select(select.item_count - 1)
	return select


func _assign_match_players(match_id: String, p1: int, p2: int) -> void:
	var old_pairs := {}
	for game_match: Dictionary in Data.active_matches(tournament):
		old_pairs[String(game_match.get("id", ""))] = [int(game_match["p1"]), int(game_match["p2"])]
	if not Data.edit_pair(tournament, match_id, p1, p2):
		_status.text = "Пара не изменена: проверь участников; матчи с уже сыгранными партиями нельзя переставлять."
		return
	for game_match: Dictionary in Data.active_matches(tournament):
		var id := String(game_match.get("id", ""))
		if old_pairs.get(id, []) != [int(game_match["p1"]), int(game_match["p2"])]:
			_release_observer(id)
			_discard_pending_prefixes(["violation:" + id + ":"])
	_save()
	_render()


func _create_tournament() -> void:
	_stop_observers()
	_open_monitor_ids.clear()
	tournament = Data.create(_name_input.text, _selected_kind(_kind_select), _selected_wins(_wins_select))
	_save()
	_render()


func _load_selected() -> void:
	if _saved_select.selected <= 0:
		return
	var id := String(_saved_select.get_item_metadata(_saved_select.selected))
	var loaded := Store.load_tournament(id)
	if loaded.is_empty():
		_status.text = "Не удалось загрузить турнир %s." % id
		return
	_stop_observers()
	_open_monitor_ids.clear()
	tournament = loaded
	_render()


func _add_player() -> void:
	_add_player_nick(_player_input.text)


func _swap_match_sides(match_id: String) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty():
		_status.text = "Стороны нельзя поменять после начала матча."
		return
	_assign_match_players(match_id, int(game_match.get("p2", -1)), int(game_match.get("p1", -1)))


func _add_player_nick(nick: String) -> void:
	var error := Data.add_late_player(tournament, nick) if tournament.get("started", false) else Data.add_player(tournament, nick)
	if error != "":
		_status.text = error
		return
	var invitations: Dictionary = tournament.get("invitations", {})
	var key := nick.strip_edges().to_lower()
	if invitations.has(key):
		invitations[key]["status"] = "accepted"
	if _player_input != null:
		_player_input.clear()
	_save()
	_render()


func _load_friends(invite := false) -> void:
	if invite and (_inviting or tournament.get("started", false)):
		return
	if not m.social.link_up:
		_status.text = "Подключись к личным сообщениям, чтобы загрузить список друзей."
		return
	var tournament_id := String(tournament.get("id", ""))
	if invite:
		_inviting = true
		_status.text = "Загружаем список друзей для приглашения..."
	var answer: Dictionary = await m.social.ask({"op": "s_friends"})
	if invite:
		_inviting = false
		if String(tournament.get("id", "")) != tournament_id or tournament.get("started", false):
			_status.text = "Приглашения не отправлены: турнир изменился или уже начался."
			return
		if not m.social.link_up:
			_status.text = "Приглашения не отправлены: нет связи с личными сообщениями."
			return
	if answer.get("op") == "s_error":
		_status.text = "Не удалось загрузить друзей: %s" % Social.reason(String(answer.get("r", "")))
		return
	if not answer.get("players") is Array:
		_status.text = "Сервер вернул некорректный список друзей."
		return
	var names: Array[String] = []
	for player in answer.get("players", []):
		if player is Dictionary:
			var nick := String(player.get("nick", "")).strip_edges()
			if nick != "" and not names.has(nick):
				names.append(nick)
	_friend_names = names
	if invite:
		_invite_friends()
	else:
		_render()
		if _friend_names.is_empty():
			_status.text = "В списке нет подтверждённых друзей."


func _invite_friends() -> void:
	if not m.social.link_up or tournament.get("started", false):
		_status.text = "Приглашения не отправлены: нет связи или турнир уже начался."
		return
	var invitations: Dictionary = tournament.get("invitations", {})
	var sent := 0
	for nick in _friend_names:
		var key := nick.strip_edges().to_lower()
		if key == "" or _player_id_by_nick(nick) >= 0 or invitations.has(key):
			continue
		invitations[key] = {"nick": nick, "status": "waiting"}
		m.social.say(nick, "Приглашаю в турнир «%s». Если хочешь участвовать, ответь одним сообщением +." % \
			String(tournament.get("name", "Турнир")).substr(0, 80))
		sent += 1
	tournament["invitations"] = invitations
	_render()
	_status.text = "Приглашения отправлены: %d. Уже приглашённые и участники пропущены." % sent
	if sent > 0:
		_save()


func _player_id_by_nick(nick: String) -> int:
	for player: Dictionary in tournament.get("players", []):
		if _same_nick(nick, String(player.get("nick", ""))):
			return int(player.get("id", -1))
	return -1


func _add_selected_friend() -> void:
	if _friend_select == null or _friend_select.selected <= 0:
		_status.text = "Выбери друга из списка."
		return
	_add_player_nick(String(_friend_select.get_item_metadata(_friend_select.selected)))


func _start_tournament() -> void:
	if not Data.start(tournament, true):
		_status.text = "Для старта нужны минимум два игрока."
		return
	_save()
	_render()


func _confirm_regenerate() -> void:
	_confirm.dialog_text = "Пересоздать всю сетку? Существующие результаты раундов будут заменены."
	for connection in _confirm.confirmed.get_connections():
		_confirm.confirmed.disconnect(connection["callable"])
	_confirm.confirmed.connect(func():
		_stop_observers()
		if Data.regenerate(tournament, true):
			_discard_pending_prefixes(["round:", "violation:"])
			_save()
			_render())
	_confirm.popup_centered()


func _apply_stage_order() -> void:
	var ids_by_nick := {}
	for player: Dictionary in tournament.get("players", []):
		ids_by_nick[String(player.get("nick", "")).to_lower()] = int(player.get("id", -1))
	var ordered: Array = []
	for part in _order_input.text.split(","):
		var nick := String(part).strip_edges()
		if not ids_by_nick.has(nick.to_lower()):
			_status.text = "В порядке указан неизвестный ник: %s" % nick
			return
		ordered.append(int(ids_by_nick[nick.to_lower()]))
	if not Data.set_stage_order(tournament, ordered):
		_status.text = "Пары не изменены: проверь ники и убедись, что в этой стадии ещё не сыграли ни одной партии."
		return
	for game_match: Dictionary in Data.active_matches(tournament):
		var id := String(game_match.get("id", ""))
		_release_observer(id)
		_discard_pending_prefixes(["violation:" + id + ":"])
	_save()
	_render()


func _save_ban_preset() -> void:
	var saved := Store.save_bans(_ban_name_input.text, _ban_selected["cards"].keys(), _ban_selected["heroes"].keys())
	if saved == "":
		_status.text = "Введи название набора банов (без служебных символов)."
		return
	_render()
	_status.text = "Баны сохранены в файл «%s.json» (%s)." % [saved, ProjectSettings.globalize_path(Store.BANS_DIR)]


func _load_ban_preset() -> void:
	if _ban_preset_select.item_count == 0:
		return
	var preset_name := _ban_preset_select.get_item_text(_ban_preset_select.selected)
	var preset := Store.load_bans(preset_name)
	if preset.is_empty():
		_status.text = "Не удалось прочитать набор банов «%s»." % preset_name
		return
	Data.set_bans(tournament, preset["banned_cards"], preset["banned_heroes"])
	_apply_bans_to_observers()
	_save()
	_render()
	_status.text = "Загружен набор банов «%s»." % preset_name


func _save_bans() -> void:
	Data.set_bans(tournament, _ban_selected["cards"].keys(), _ban_selected["heroes"].keys())
	_apply_bans_to_observers()
	_save()
	_render()


func _apply_bans_to_observers() -> void:
	for observer: Node in _observers.values():
		observer.banned_cards = _id_map(tournament.get("banned_cards", []))
		observer.banned_heroes = _id_map(tournament.get("banned_heroes", []))
		observer._reset_analysis()
		observer._check_heroes()
		observer._schedule_analysis()


func _current_stage() -> Dictionary:
	var index := int(tournament.get("current_stage", -1))
	var stages: Array = tournament.get("stages", [])
	if index < 0 or index >= stages.size():
		return {}
	return stages[index]


func _request_round_readiness() -> void:
	if not m.social.link_up:
		_status.text = "Нет связи с личными сообщениями."
		return
	var stage := _current_stage()
	if stage.is_empty() or bool(stage.get("complete", false)):
		_status.text = "Нет активного раунда."
		return
	var readiness: Dictionary = stage.get("readiness", {})
	var phones: Dictionary = stage.get("phones", {})
	var sent := 0
	var blocked := 0
	for player_id in stage.get("participants", []):
		var key := str(int(player_id))
		if String(readiness.get(key, "")) == "ready":
			continue
		if String(phones.get(key, "")) == "waiting":
			blocked += 1
			continue
		readiness[key] = "waiting"
		m.social.say(Data.player_name(tournament, int(player_id)),
			"Турнир «%s», %s, раунд %d. Подтверди готовность: ответь одним сообщением +." % [
				String(tournament.get("name", "Турнир")).substr(0, 40),
				_bracket_name(String(stage.get("bracket", ""))), int(stage.get("round", 0))])
		sent += 1
	stage["readiness"] = readiness
	_refresh_readiness()
	_status.text = "Запрос готовности отправлен: %d. Ожидается ответ о телефоне: %d; запросите их позже." % [sent, blocked]
	if sent > 0:
		_save()


func _request_round_phone() -> void:
	if not m.social.link_up:
		_status.text = "Нет связи с личными сообщениями."
		return
	var stage := _current_stage()
	if stage.is_empty() or bool(stage.get("complete", false)):
		_status.text = "Нет активного раунда."
		return
	var phones: Dictionary = stage.get("phones", {})
	var readiness: Dictionary = stage.get("readiness", {})
	var sent := 0
	var blocked := 0
	for player_id in stage.get("participants", []):
		var key := str(int(player_id))
		if String(phones.get(key, "")) in ["phone", "other"]:
			continue
		if String(readiness.get(key, "")) == "waiting":
			blocked += 1
			continue
		phones[key] = "waiting"
		m.social.say(Data.player_name(tournament, int(player_id)),
			"Турнир «%s», %s, раунд %d. Играешь с телефона? Ответь одним сообщением: + если да, - если нет." % [
				String(tournament.get("name", "Турнир")).substr(0, 40),
				_bracket_name(String(stage.get("bracket", ""))), int(stage.get("round", 0))])
		sent += 1
	stage["phones"] = phones
	_refresh_readiness()
	_status.text = "Вопрос о телефоне отправлен: %d. Ожидается подтверждение готовности: %d; запросите их позже." % [sent, blocked]
	if sent > 0:
		_save()


func _readiness_text(stage: Dictionary, player_id: int) -> String:
	var readiness: Dictionary = stage.get("readiness", {})
	match String(readiness.get(str(player_id), "")):
		"ready":
			return "готов"
		"waiting":
			return "ожидается ответ"
		_:
			return "не запрошено"


func _phone_text(stage: Dictionary, player_id: int) -> String:
	var phones: Dictionary = stage.get("phones", {})
	match String(phones.get(str(player_id), "")):
		"phone":
			return "с телефона"
		"other":
			return "не с телефона"
		"waiting":
			return "ожидается ответ"
		_:
			return "не запрошено"


func _refresh_readiness() -> void:
	var stage := _current_stage()
	if stage.is_empty():
		return
	for game_match: Dictionary in stage.get("matches", []):
		var match_id := String(game_match.get("id", ""))
		if not _match_rows.has(match_id):
			continue
		var p1 := int(game_match.get("p1", -1))
		var p2 := int(game_match.get("p2", -1))
		_match_rows[match_id]["readiness"].text = "Готовность: %s — %s; %s — %s\nУстройство: %s — %s; %s — %s" % [
			Data.player_name(tournament, p1), _readiness_text(stage, p1),
			Data.player_name(tournament, p2), _readiness_text(stage, p2),
			Data.player_name(tournament, p1), _phone_text(stage, p1),
			Data.player_name(tournament, p2), _phone_text(stage, p2)]
	if is_instance_valid(_readiness_byes):
		var byes := PackedStringArray()
		for player_id in stage.get("byes", []):
			byes.append("%s — %s; устройство: %s" % [Data.player_name(tournament, int(player_id)),
				_readiness_text(stage, int(player_id)), _phone_text(stage, int(player_id))])
		_readiness_byes.text = "Готовность BYE: " + "; ".join(byes) if not byes.is_empty() else ""
		_readiness_byes.visible = not byes.is_empty()


func _request_room_code(match_id: String) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if not m.social.link_up:
		_status.text = "Нет связи с личными сообщениями."
		return
	if game_match.is_empty() or game_match.get("status", "") == "complete" \
			or game_match.has("review_game") or game_match.get("result_review_required", false):
		_status.text = "Матч не найден, завершён или ожидает проверки результата."
		return
	_send_room_code_request(game_match)
	_save()
	_render()


func _request_round_room_codes() -> void:
	if not m.social.link_up:
		_status.text = "Нет связи с личными сообщениями."
		return
	var sent := 0
	for game_match: Dictionary in Data.active_matches(tournament):
		if game_match.get("status", "") != "playing" or game_match.has("review_game") \
				or game_match.get("result_review_required", false) or String(game_match.get("room_code", "")) != "" \
				or String(game_match.get("room_status", "")) == "awaiting_code":
			continue
		_send_room_code_request(game_match)
		sent += 1
	_status.text = "Запрос кода отправлен игроку 1 в парах: %d. Пары с кодом или ожидающим запросом пропущены." % sent
	if sent > 0:
		_save()


func _send_room_code_request(game_match: Dictionary) -> void:
	var match_id := String(game_match["id"])
	var player_one := Data.player_name(tournament, int(game_match["p1"]))
	game_match["room_status"] = "awaiting_code"
	game_match["room_requested_at"] = Time.get_unix_time_from_system()
	m.social.say(player_one, "Турнир «%s», матч %s: создай сетевую комнату с входом только по коду и ответь одним сообщением только кодом комнаты (4–8 букв/цифр)." % [
		String(tournament.get("name", "Турнир")), match_id])
	_capture_profile_baseline.call_deferred(match_id)


func _request_watch(match_id: String) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty() or game_match.has("review_game") or game_match.get("result_review_required", false):
		return
	game_match["watch_retry_at"] = 0
	_request_watch_for_match(game_match, true)
	_save()
	_render()


func _request_watch_for_match(game_match: Dictionary, force: bool) -> void:
	if not m.social.link_up or game_match.get("status", "") != "playing" \
			or game_match.has("review_game") or game_match.get("result_review_required", false):
		return
	var tournament_id := String(tournament.get("id", ""))
	var p1_id := int(game_match.get("p1", -1))
	var p2_id := int(game_match.get("p2", -1))
	var match_id := String(game_match.get("id", ""))
	var p1 := Data.player_name(tournament, int(game_match.get("p1", -1)))
	var p2 := Data.player_name(tournament, int(game_match.get("p2", -1)))
	var online: Dictionary = await m.social.ask({"op": "s_online"})
	if String(tournament.get("id", "")) != tournament_id or not is_same(Data.find_match(tournament, match_id), game_match) \
			or int(game_match.get("p1", -1)) != p1_id or int(game_match.get("p2", -1)) != p2_id \
			or game_match.get("status", "") != "playing" or game_match.has("review_game") \
			or game_match.get("result_review_required", false):
		return
	if online.get("op") != "s_online":
		_set_watch_status(match_id, "Не удалось проверить игроков онлайн")
		return
	var playing := {}
	for player: Dictionary in online.get("players", []):
		var nick := String(player.get("nick", ""))
		if _same_nick(nick, p1) or _same_nick(nick, p2):
			playing[nick.to_lower()] = String(player.get("st", ""))
	if not force and (playing.get(p1.to_lower(), "") != "game" or playing.get(p2.to_lower(), "") != "game"):
		return
	var requester := p1 if playing.get(p1.to_lower(), "") == "game" else p2
	if playing.get(requester.to_lower(), "") != "game":
		_set_watch_status(match_id, "Ожидание игры")
		return
	_watch_requested[match_id] = {"nick": requester, "until": Time.get_ticks_msec() + int(WATCH_RETRY_SECONDS * 1000)}
	game_match["watch_status"] = "Запрашиваем код у " + requester
	m.social.say(requester, Social.WATCH_ASK)
	_save()
	_refresh_match(match_id)


func _poll_active_matches() -> void:
	if _matches_polling:
		return
	_matches_polling = true
	if not m.social.link_up:
		_matches_polling = false
		return
	for game_match: Dictionary in Data.active_matches(tournament):
		if game_match.get("status", "") == "complete" or game_match.has("review_game") \
				or game_match.get("result_review_required", false) \
				or String(game_match.get("room_code", "")) == "":
			continue
		var match_id := String(game_match.get("id", ""))
		if _observer_for(match_id) != null:
			continue
		if Time.get_ticks_msec() < int(game_match.get("watch_retry_at", 0)):
			continue
		var pending: Dictionary = _watch_requested.get(match_id, {})
		if not pending.is_empty() and Time.get_ticks_msec() < int(pending.get("until", 0)):
			continue
		if not pending.is_empty():
			_watch_requested.erase(match_id)
			game_match["watch_retry_at"] = Time.get_ticks_msec() + 30000
			game_match["watch_status"] = "Код не получен; повторяем позже"
		await _request_watch_for_match(game_match, false)
	_matches_polling = false


func _start_observer(game_match: Dictionary, code: String) -> void:
	var match_id := String(game_match.get("id", ""))
	if match_id == "" or game_match.get("status", "") != "playing" or game_match.has("review_game") \
			or game_match.get("result_review_required", false):
		return
	var old := _observer_for(match_id)
	if old != null:
		old.stop()
		old.queue_free()
	var observer: Node = Observer.new()
	observer.name = "TournamentMatch_" + match_id
	add_child(observer)
	observer.changed.connect(_on_observer_changed)
	observer.game_finished.connect(_on_game_finished)
	observer.game_head.connect(_on_observer_head)
	observer.steps_updated.connect(_on_observer_steps_updated)
	observer.disconnected.connect(_on_observer_disconnected)
	_observers[match_id] = observer
	game_match["watch_status"] = "Подключаемся"
	var error: Error = observer.start(match_id, code, tournament.get("banned_cards", []), tournament.get("banned_heroes", []))
	if error != OK:
		game_match["watch_status"] = "Ошибка подключения: %s" % error_string(error)
		game_match["watch_retry_at"] = Time.get_ticks_msec() + 30000
		_release_observer(match_id)
	else:
		game_match["watch_code"] = code
		game_match["watch_status"] = "Наблюдение подключено"
	_save()
	_refresh_match(match_id)


func _on_game_finished(match_id: String, _code: String, game_id: int, winner_seat: int, names: Array) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty() or game_match.get("status", "") != "playing" or game_match.has("review_game") \
			or game_match.get("result_review_required", false):
		return
	var seen: Array = game_match.get("processed_games", [])
	if seen.has(game_id):
		return
	if not _match_names_valid(game_match, names):
		_set_watch_status(match_id, "Участники трансляции не совпадают с парой; результат не засчитан")
		return
	var winner_id := _player_for_seat(game_match, winner_seat, names)
	if winner_id < 0:
		game_match["watch_status"] = "Не удалось сопоставить участников матча"
		_save()
		_refresh_match(match_id)
		return
	var stream_winner := winner_id
	var observer := _observer_for(match_id)
	var review_reason := ""
	if observer != null and not observer.violations.is_empty():
		var bad_seats := {}
		_store_violations(game_match, observer, names)
		for violation: Dictionary in observer.violations:
			var seat := int(violation.get("player", -1))
			if _player_for_seat(game_match, seat, names) < 0:
				review_reason = "unmapped_violation"
			else:
				bad_seats[seat] = true
		if review_reason != "":
			game_match["watch_status"] = "Нарушение без установленного игрока: нужна ручная проверка"
		elif bad_seats.size() == 1:
			for seat in bad_seats:
				var violator_id := _player_for_seat(game_match, int(seat), names)
				if violator_id >= 0:
					winner_id = int(game_match["p2"]) if violator_id == int(game_match["p1"]) else int(game_match["p1"])
					game_match["watch_status"] = "Нарушение бана: партия засчитана сопернику"
		else:
			game_match["watch_status"] = "Нарушения у обоих игроков: нужна ручная проверка"
			review_reason = "both_violations"
	else:
		game_match["watch_status"] = "Результат получен из потока наблюдения"
	var applied: Dictionary = game_match.get("profile_applied", {})
	var legacy_profile := int(applied.get("p1", 0)) > 0 or int(applied.get("p2", 0)) > 0 \
		or (String(game_match.get("result_source", "")) == "profile_stats" and int(game_match.get("games", 0)) > 0)
	if review_reason == "" and legacy_profile:
		review_reason = "legacy_profile"
		game_match["watch_status"] = "Партия может быть уже учтена по статистике: нужна ручная проверка"
	if review_reason != "":
		seen.append(game_id)
		game_match["processed_games"] = seen
		game_match["review_game"] = {"game": game_id, "stream_winner": stream_winner,
			"reason": review_reason, "legacy_profile": legacy_profile}
		game_match.erase("profile_pending")
		_release_observer(match_id)
		_save()
		_render()
		return
	_record_observed_game(game_match, game_id, winner_id, stream_winner)


func _record_observed_game(game_match: Dictionary, game_id: int, winner_id: int, stream_winner: int) -> void:
	var match_id := String(game_match.get("id", ""))
	var stage := _stage_for_match(match_id)
	if stage.is_empty() or not Data.record_game(tournament, match_id, winner_id):
		_status.text = "Не удалось засчитать партию; проверь матч."
		return
	var review: Dictionary = game_match.get("review_game", {})
	if not review.is_empty():
		tournament["changes"].append({"at": Time.get_unix_time_from_system(), "match": match_id,
			"reason": "review_game", "game": game_id, "review_reason": review.get("reason", ""),
			"winner": winner_id, "stream_winner": stream_winner})
	var seen: Array = game_match.get("processed_games", [])
	if not seen.has(game_id):
		seen.append(game_id)
	game_match["processed_games"] = seen
	_account_observed_game(game_match, stream_winner)
	if game_match.erase("profile_pending"):
		game_match["profile_status"] = "Предположение сброшено после получения результата из трансляции"
	game_match.erase("review_game")
	game_match.erase("result_review_required")
	game_match["result_source"] = "watch_stream"
	_queue_round_results(stage)
	_release_observer(match_id)
	_save()
	_render()


func _account_observed_game(game_match: Dictionary, stream_winner: int) -> void:
	var observed: Dictionary = game_match.get("profile_observed", {"p1": 0, "p2": 0})
	var side := "p1" if stream_winner == int(game_match["p1"]) else "p2"
	observed[side] = int(observed.get(side, 0)) + 1
	game_match["profile_observed"] = observed


func _resolve_review_game(match_id: String, winner_id: int) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty() or game_match.get("status", "") != "playing":
		_status.text = "Матч для проверки больше не доступен."
		return
	var review: Dictionary = game_match.get("review_game", {})
	if review.is_empty() or winner_id not in [-1, int(game_match["p1"]), int(game_match["p2"])]:
		_status.text = "Не удалось применить решение по партии."
		return
	var stream_winner := int(review.get("stream_winner", -1))
	if stream_winner not in [int(game_match["p1"]), int(game_match["p2"])]:
		_status.text = "В записи проверки отсутствует победитель трансляции."
		return
	if winner_id >= 0:
		game_match["watch_status"] = "Результат спорной партии подтверждён организатором"
		_record_observed_game(game_match, int(review.get("game", -1)), winner_id, stream_winner)
		return
	if review.get("reason", "") != "legacy_profile" and not review.get("legacy_profile", false):
		_account_observed_game(game_match, stream_winner)
	tournament["changes"].append({"at": Time.get_unix_time_from_system(), "match": match_id,
		"reason": "review_game", "game": int(review.get("game", -1)), "review_reason": review.get("reason", ""),
		"winner": -1, "stream_winner": stream_winner})
	game_match.erase("review_game")
	game_match.erase("result_review_required")
	game_match.erase("profile_pending")
	game_match["watch_status"] = "Спорная партия не засчитана организатором"
	_save()
	_render()


func _confirm_legacy_review(match_id: String) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty() or game_match.get("status", "") not in ["playing", "complete"] \
			or not game_match.get("result_review_required", false) or game_match.has("review_game"):
		_status.text = "Счёт больше не ожидает проверки."
		return
	game_match.erase("result_review_required")
	game_match["watch_status"] = "Ранее учтённый спорный счёт подтверждён организатором"
	tournament["changes"].append({"at": Time.get_unix_time_from_system(), "match": match_id, "reason": "legacy_review_confirmed"})
	_save()
	_render()


func _match_names_valid(game_match: Dictionary, names: Array) -> bool:
	if names.size() != 2:
		return false
	var first := _player_for_seat(game_match, 0, names)
	var second := _player_for_seat(game_match, 1, names)
	return first >= 0 and second >= 0 and first != second


func _player_for_seat(game_match: Dictionary, seat: int, names: Array) -> int:
	if seat < 0 or seat >= names.size():
		return -1
	var nick := String(names[seat])
	if _same_nick(nick, Data.player_name(tournament, int(game_match.get("p1", -1)))):
		return int(game_match["p1"])
	if _same_nick(nick, Data.player_name(tournament, int(game_match.get("p2", -1)))):
		return int(game_match["p2"])
	return -1


func _on_observer_disconnected(match_id: String, reason: String) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if not game_match.is_empty():
		game_match["watch_retry_at"] = Time.get_ticks_msec() + 30000
	_release_observer(match_id)
	_set_watch_status(match_id, "Наблюдатель отключён: " + reason)


func _on_observer_changed(match_id: String) -> void:
	var observer := _observer_for(match_id)
	if observer == null:
		return
	var watched := Data.find_match(tournament, match_id)
	var current_status := String(observer.status)
	if current_status in ["bad_stream", "invalid_replay", "incompatible", "failed"]:
		call_deferred("_handle_observer_failure", match_id, current_status)
		return
	if not watched.is_empty() and not observer.data.is_empty():
		var names: Array = observer.data.get("nicks", observer.data.get("names", []))
		if not _match_names_valid(watched, names):
			var message := "Участники трансляции не совпадают с парой; нарушения и результат не засчитываются"
			if String(watched.get("watch_status", "")) != message:
				_set_watch_status(match_id, message)
			return
		if String(watched.get("watch_status", "")).begins_with("Участники трансляции не совпадают"):
			watched["watch_status"] = "Состав участников подтверждён"
		if _store_violations(watched, observer, names):
			_save()
	_refresh_match(match_id)


func _handle_observer_failure(match_id: String, reason: String) -> void:
	var observer := _observer_for(match_id)
	if observer == null or String(observer.status) != reason:
		return
	var game_match := Data.find_match(tournament, match_id)
	if not game_match.is_empty():
		game_match["watch_retry_at"] = Time.get_ticks_msec() + 30000
	_release_observer(match_id)
	_set_watch_status(match_id, "Поток не разобран (%s); повторим позже" % reason)


func _on_social_message(ch: String, msg: Dictionary) -> void:
	if not _running or tournament.is_empty() or not msg.get("live", false) or msg.get("me", false) or msg.get("sys", false) \
			or ch == Social.COMMON or ch == Social.GAME:
		return
	var text := String(msg.get("text", "")).strip_edges()
	if Social.is_service(text):
		return
	if text == "+":
		var invitations: Dictionary = tournament.get("invitations", {})
		var key := ch.strip_edges().to_lower()
		var invitation: Dictionary = invitations.get(key, {})
		if invitation.get("status", "") == "waiting" and _player_id_by_nick(ch) < 0:
			var error := Data.add_late_player(tournament, ch) if tournament.get("started", false) else Data.add_player(tournament, ch)
			if error != "":
				invitation["status"] = "closed"
				_status.text = "Не удалось добавить %s по приглашению: %s" % [ch, error]
				_save()
				return
			invitation["status"] = "accepted"
			_render()
			_status.text = "%s добавлен в турнир по приглашению." % ch
			_save()
			return
	if text in ["+", "-"]:
		var stage := _current_stage()
		var readiness: Dictionary = stage.get("readiness", {})
		var phones: Dictionary = stage.get("phones", {})
		for player_id in stage.get("participants", []):
			var key := str(int(player_id))
			if not _same_nick(ch, Data.player_name(tournament, int(player_id))):
				continue
			if String(phones.get(key, "")) == "waiting":
				phones[key] = "phone" if text == "+" else "other"
				_status.text = "%s: %s." % [Data.player_name(tournament, int(player_id)),
					_phone_text(stage, int(player_id))]
			elif text == "+" and String(readiness.get(key, "")) == "waiting":
				readiness[key] = "ready"
				_status.text = "%s подтвердил готовность." % Data.player_name(tournament, int(player_id))
			else:
				break
			_refresh_readiness()
			_save()
			break
		return
	for game_match: Dictionary in Data.active_matches(tournament):
		if game_match.get("status", "") == "complete" or String(game_match.get("room_status", "")) != "awaiting_code":
			continue
		var p1 := Data.player_name(tournament, int(game_match.get("p1", -1)))
		if not _same_nick(ch, p1):
			continue
		if not _valid_room_code(text):
			_status.text = "От %s получено не похоже на код комнаты; сообщение не переслано." % ch
			return
		var code := text.to_upper()
		game_match["room_code"] = code
		game_match["room_status"] = "forwarded"
		game_match["watch_status"] = "Ожидание начала игры"
		var p2 := Data.player_name(tournament, int(game_match["p2"]))
		m.social.say(p2, "Турнир «%s», матч %s: войди в комнату игрока 1 по коду %s. Серия до %s." % [
			String(tournament.get("name", "Турнир")), String(game_match["id"]), code, _wins_text()])
		_save()
		_render()
		return


func _on_social_changed() -> void:
	if _organizer_open:
		_status.text = _connection_status()
	if _running and m.social.link_up:
		_accept_friend_requests.call_deferred()


func _accept_friend_requests() -> void:
	if not _running or not m.social.link_up or _accepting_friends:
		return
	_accepting_friends = true
	var account_nick := String(m.account.nick)
	for value in m.social.requests.duplicate():
		var nick := String(value)
		var key := nick.to_lower()
		if not _running or not m.social.link_up or String(m.account.nick) != account_nick:
			break
		if nick == "" or not m.social.requests.has(nick) or Time.get_ticks_msec() < int(_friend_retry_at.get(key, 0)):
			continue
		var answer: Dictionary = await m.social.ask({"op": "s_friend", "nick": nick, "act": "accept"})
		if String(m.account.nick) != account_nick:
			break
		var reason := String(answer.get("r", ""))
		if answer.get("op") != "s_error" and reason == "" \
				and (answer.get("op") == "s_done" or answer.get("fr") == "friend"):
			_friend_retry_at.erase(key)
			_friend_errors.erase(key)
			m.social.requests.erase(nick)
			if not _friend_names.any(func(name: String): return _same_nick(name, nick)):
				_friend_names.append(nick)
			_fill_friend_select()
			m.social_ui.drop_toasts("friend:" + nick)
			m.social_ui.toast("%s добавлен в друзья автоматически" % nick, [], 5.0)
			m.social.changed.emit()
		else:
			_friend_retry_at[key] = Time.get_ticks_msec() + FRIEND_RETRY_MS
			var detail := Social.reason(reason) if reason != "" else "Некорректный ответ сервера"
			if String(_friend_errors.get(key, "")) != detail:
				_friend_errors[key] = detail
				m.social_ui.toast("Не удалось принять заявку от %s: %s. Повторим позже." % [nick, detail], [], 8.0)
				push_warning("Не удалось автоматически принять заявку от %s: %s" % [nick, detail])
	_accepting_friends = false


func _save() -> bool:
	if tournament.is_empty():
		return false
	var error: Error = Store.save(tournament)
	if error != OK:
		_status.text = "Ошибка сохранения турнира: %s" % error_string(error)
		return false
	return true


func _queue_message(nick: String, text: String, event_key := "") -> bool:
	if nick.strip_edges() == "" or text.strip_edges() == "" or text.length() > Social.TEXT_MAX:
		_status.text = "Не удалось подготовить сообщение: неверный получатель или слишком длинный текст."
		push_warning(_status.text)
		return false
	var pending: Array = tournament.get("pending_messages", [])
	if event_key != "":
		for message: Dictionary in pending:
			if String(message.get("event_key", "")) == event_key:
				message["text"] = text
				message["nick"] = nick
				return true
	pending.append({"nick": nick, "text": text, "account": String(m.account.nick), "event_key": event_key})
	tournament["pending_messages"] = pending
	_refresh_pending_messages()
	return true


func _refresh_pending_messages() -> void:
	if is_instance_valid(_pending_messages_label):
		var count: int = tournament.get("pending_messages", []).size()
		_pending_messages_label.text = "Ожидают отправки: %d. Доставка получателям сервером не подтверждается." % count


func _discard_pending_prefixes(prefixes: Array) -> void:
	var pending: Array = tournament.get("pending_messages", [])
	for index in range(pending.size() - 1, -1, -1):
		var event_key := String(pending[index].get("event_key", ""))
		for prefix: String in prefixes:
			if event_key.begins_with(prefix):
				pending.remove_at(index)
				break
	_refresh_pending_messages()


func _flush_pending_messages() -> void:
	var pending: Array = tournament.get("pending_messages", [])
	if pending.is_empty():
		return
	_message_next_at = Time.get_ticks_msec() + 1000
	if not m.social.link_up or String(m.account.nick) == "":
		return
	for index in pending.size():
		var message: Dictionary = pending[index]
		var account := String(message.get("account", ""))
		if account != "" and not _same_nick(account, String(m.account.nick)):
			continue
		var nick := String(message.get("nick", "")).strip_edges()
		var text := String(message.get("text", ""))
		if nick == "" or text.strip_edges() == "" or text.length() > Social.TEXT_MAX:
			_status.text = "Ошибка в очереди сообщений: проверь получателя и текст."
			push_warning(_status.text)
			return
		if account == "":
			message["account"] = String(m.account.nick)
		if not _save():
			return
		m.social.say(nick, text)
		pending.remove_at(index)
		if not _save():
			pending.insert(index, message)
			return
		_refresh_pending_messages()
		return
	_status.text = "В очереди есть сообщения другого аккаунта; войди в него для отправки."


func _broadcast_to_players(text: String) -> void:
	text = text.strip_edges()
	if text == "" or text.length() > Social.TEXT_MAX:
		_status.text = "Введи сообщение длиной от 1 до %d символов." % Social.TEXT_MAX
		return
	var players: Array = tournament.get("players", [])
	if players.is_empty():
		_status.text = "В турнире пока нет участников."
		return
	var queued := 0
	for player: Dictionary in players:
		if _queue_message(String(player.get("nick", "")), text):
			queued += 1
	if queued != players.size():
		_status.text = "Не удалось подготовить сообщения всем участникам: %d из %d." % [queued, players.size()]
	else:
		_status.text = "В очередь добавлены сообщения участникам: %d." % queued
	if queued > 0 and _save():
		if is_instance_valid(_broadcast_input):
			_broadcast_input.clear()
		_message_next_at = 0


func _stage_for_match(match_id: String) -> Dictionary:
	for stage: Dictionary in tournament.get("stages", []):
		for game_match: Dictionary in stage.get("matches", []):
			if String(game_match.get("id", "")) == match_id:
				return stage
	return {}


func _later_stage_message_prefixes(stage: Dictionary) -> Array:
	var prefixes := []
	var stages: Array = tournament.get("stages", [])
	var index := stages.find(stage)
	if index < 0:
		return prefixes
	for i in range(index + 1, stages.size()):
		var later: Dictionary = stages[i]
		prefixes.append("round:%d:" % int(later.get("id", 0)))
		for game_match: Dictionary in later.get("matches", []):
			prefixes.append("violation:%s:" % String(game_match.get("id", "")))
	return prefixes


func _queue_round_results(stage: Dictionary) -> void:
	if stage.is_empty() or not stage.get("complete", false):
		return
	var last_messages: Dictionary = stage.get("result_notifications", {})
	for player_id in stage.get("participants", []):
		var id := int(player_id)
		var result := ""
		for game_match: Dictionary in stage.get("matches", []):
			var p1 := int(game_match.get("p1", -1))
			var p2 := int(game_match.get("p2", -1))
			if id != p1 and id != p2:
				continue
			var opponent := p2 if id == p1 else p1
			var own_score := int(game_match.get("p1_wins" if id == p1 else "p2_wins", 0))
			var other_score := int(game_match.get("p2_wins" if id == p1 else "p1_wins", 0))
			var source := String(game_match.get("result_source", ""))
			var provisional: bool = source == "profile_stats" or game_match.get("result_review_required", false) \
				or (source == "watch_stream" and String(game_match.get("watch_status", "")).begins_with("Нарушения у обоих"))
			result = "%s%s против %s (%d:%d)" % [
				"Предварительно: " if provisional else "",
				"победа" if int(game_match.get("winner", -1)) == id else "поражение",
				Data.player_name(tournament, opponent), own_score, other_score]
			break
		if result == "" and stage.get("byes", []).has(id):
			result = "BYE: раунд без матча"
		if result == "":
			continue
		var continuation := "Вы продолжаете турнир; ожидайте следующего матча."
		if String(tournament.get("phase", "")) == "complete":
			continuation = "Турнир завершён. Вы чемпион!" if int(tournament.get("champion", -1)) == id else "Турнир завершён."
		elif tournament.get("eliminated", []).has(id):
			continuation = "Вы выбыли; следующего матча не будет."
		var text := "Турнир «%s», %s %d: %s. %s" % [
			String(tournament.get("name", "Турнир")).substr(0, 30),
			_bracket_name(String(stage.get("bracket", ""))), int(stage.get("round", 0)), result, continuation]
		var key := str(id)
		var previous := String(last_messages.get(key, ""))
		if previous == text:
			continue
		var event_key := "round:%d:%s" % [int(stage.get("id", 0)), key]
		if _queue_message(Data.player_name(tournament, id), ("Уточнение: " if previous != "" else "") + text, event_key):
			last_messages[key] = text
	stage["result_notifications"] = last_messages


func _refresh_match(match_id: String) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty():
		return
	if _match_rows.has(match_id):
		var row: Dictionary = _match_rows[match_id]
		row["title"].text = "%s  %s  %s  —  %s" % [match_id,
			Data.player_name(tournament, int(game_match.get("p1", -1))), Data.match_result_text(game_match),
			Data.player_name(tournament, int(game_match.get("p2", -1)))]
		row["info"].text = "Комната: %s    Просмотр: %s    Источник: %s    %s" % [
			String(game_match.get("room_code", "")) if String(game_match.get("room_code", "")) != "" else "не создана",
			String(game_match.get("watch_status", "не запрошен")),
			String(game_match.get("result_source", "ожидает")),
			String(game_match.get("profile_status", ""))]
		var violations: Array = game_match.get("violations", [])
		var texts := PackedStringArray()
		for violation: Dictionary in violations:
			texts.append("%s %s (игрок %s)" % [
				String(violation.get("kind", "")), String(violation.get("id", "")),
				String(violation.get("nick", violation.get("player", "")))])
		row["violations"].text = "Нарушения: " + "; ".join(texts) if not texts.is_empty() else ""
	_refresh_monitor(match_id)


## Copies the observer's violations into the match record (saved with the match); true when any is new.
func _store_violations(game_match: Dictionary, observer: Node, names: Array) -> bool:
	var stored: Array = game_match.get("violations", [])
	var added := false
	for violation: Dictionary in observer.violations:
		var copy := violation.duplicate(true)
		copy["game"] = int(observer.game_id)
		var seat := int(copy.get("player", -1))
		if String(copy.get("nick", "")) == "" and seat >= 0 and seat < names.size():
			copy["nick"] = String(names[seat])
		var existing: Dictionary = {}
		for old: Dictionary in stored:
			if old.get("game") == copy["game"] and old.get("kind") == copy.get("kind") \
					and old.get("id") == copy.get("id") and old.get("player") == copy.get("player") \
					and old.get("step") == copy.get("step"):
				existing = old
				break
		if existing.is_empty():
			stored.append(copy)
			existing = copy
			added = true
		if not existing.get("notification_queued", false):
			var player_id := _player_for_seat(game_match, seat, names)
			if player_id < 0:
				_status.text = "Нарушение обнаружено, но игрока для уведомления определить не удалось."
				push_warning(_status.text)
				continue
			var player_name := Data.player_name(tournament, player_id)
			if String(existing.get("nick", "")) != player_name:
				existing["nick"] = player_name
				added = true
			var key := "violation:%s:%d:%s:%d:%d:%s" % [String(game_match.get("id", "")), int(copy["game"]),
				String(copy.get("kind", "")), seat, int(copy.get("step", -1)), String(copy.get("id", ""))]
			if _queue_message(player_name, _violation_message(game_match, existing), key):
				existing["notification_queued"] = true
				added = true
	game_match["violations"] = stored
	return added


func _violation_message(game_match: Dictionary, violation: Dictionary) -> String:
	var id := String(violation.get("id", ""))
	var item := id
	var description := "карта"
	if String(violation.get("kind", "")) == "hero":
		description = "герой или колода"
		var deck := String(violation.get("deck", ""))
		if CardDB.has_hero_card(id):
			item = String(CardDB.hero_card(id).get("name", id))
		if CardDB.has_hero(deck):
			item += " / " + String(CardDB.hero(deck).get("full", deck))
	elif CardDB.has_def(id):
		item = String(CardDB.get_def(id).get("name", id))
	return "Турнир «%s», матч %s: обнаружена запрещённая %s «%s». Организатор проверит нарушение." % [
		String(tournament.get("name", "Турнир")).substr(0, 30),
		String(game_match.get("id", "")).substr(0, 16), description, item.substr(0, 50)]


func _set_watch_status(match_id: String, text: String) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty():
		return
	game_match["watch_status"] = text
	_refresh_match(match_id)
	_save()
	if _status != null:
		_status.text = text


func _capture_profile_baseline(match_id: String) -> void:
	var tournament_id := String(tournament.get("id", ""))
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty() or game_match.has("profile_baseline"):
		return
	if int(game_match.get("games", 0)) > 0 or game_match.has("review_game") or game_match.get("result_review_required", false):
		_set_profile_status(game_match, "Исходная статистика не сохранена до начала матча; проверь счёт вручную")
		return
	var p1_id := int(game_match.get("p1", -1))
	var p2_id := int(game_match.get("p2", -1))
	var p1 := Data.player_name(tournament, p1_id)
	var p2 := Data.player_name(tournament, p2_id)
	var one := await _profile_stats(p1)
	var two := await _profile_stats(p2)
	if String(tournament.get("id", "")) != tournament_id or not is_same(Data.find_match(tournament, match_id), game_match) \
			or int(game_match.get("p1", -1)) != p1_id or int(game_match.get("p2", -1)) != p2_id \
			or game_match.get("status", "") != "playing" or int(game_match.get("games", 0)) > 0 \
			or game_match.has("review_game") or game_match.get("result_review_required", false) \
			or game_match.has("profile_baseline"):
		return
	if one.is_empty() or two.is_empty():
		_set_profile_status(game_match, "Не удалось получить исходную статистику")
		return
	game_match["profile_baseline"] = {"p1": one, "p2": two}
	game_match["profile_observed"] = {"p1": 0, "p2": 0}
	game_match["profile_applied"] = {"p1": 0, "p2": 0}
	_set_profile_status(game_match, "Исходная статистика сохранена")


func _poll_profiles() -> void:
	if not m.social.link_up:
		return
	_profile_polling = true
	for game_match: Dictionary in Data.active_matches(tournament):
		if game_match.get("status", "") == "complete" or game_match.has("review_game") \
				or game_match.get("result_review_required", false) \
				or not game_match.get("profile_baseline") is Dictionary:
			continue
		await _check_profile_match(game_match)
	_profile_polling = false


func _check_profile_match(game_match: Dictionary) -> void:
	if game_match.get("manual", false) or game_match.get("status", "") != "playing" or game_match.get("result_review_required", false) \
			or game_match.has("review_game") or not game_match.get("profile_baseline") is Dictionary:
		return
	var match_id := String(game_match.get("id", ""))
	var observer := _observer_for(match_id)
	if observer != null and String(observer.status) in ["connecting", "watching"]:
		return
	var tournament_id := String(tournament.get("id", ""))
	var p1_id := int(game_match.get("p1", -1))
	var p2_id := int(game_match.get("p2", -1))
	var p1 := Data.player_name(tournament, p1_id)
	var p2 := Data.player_name(tournament, p2_id)
	var original_baseline: Dictionary = game_match["profile_baseline"].duplicate(true)
	var one := await _profile_stats(p1)
	var two := await _profile_stats(p2)
	if String(tournament.get("id", "")) != tournament_id or not is_same(Data.find_match(tournament, match_id), game_match) \
			or int(game_match.get("p1", -1)) != p1_id or int(game_match.get("p2", -1)) != p2_id \
			or game_match.get("status", "") != "playing" or game_match.get("manual", false) \
			or game_match.has("review_game") or game_match.get("result_review_required", false) \
			or game_match.get("profile_baseline", {}) != original_baseline:
		return
	observer = _observer_for(match_id)
	if observer != null and String(observer.status) in ["connecting", "watching"]:
		return
	if one.is_empty() or two.is_empty():
		_clear_profile_proposal(game_match)
		_set_profile_status(game_match, "Не удалось проверить статистику")
		return
	var baseline: Dictionary = game_match["profile_baseline"]
	var before_one: Dictionary = baseline["p1"]
	var before_two: Dictionary = baseline["p2"]
	var delta_p1_w := int(one["w"]) - int(before_one["w"])
	var delta_p1_l := int(one["l"]) - int(before_one["l"])
	var delta_p2_w := int(two["w"]) - int(before_two["w"])
	var delta_p2_l := int(two["l"]) - int(before_two["l"])
	var observed: Dictionary = game_match.get("profile_observed", {"p1": 0, "p2": 0})
	var applied: Dictionary = game_match.get("profile_applied", {"p1": 0, "p2": 0})
	var accounted_p1 := int(observed.get("p1", 0)) + int(applied.get("p1", 0))
	var accounted_p2 := int(observed.get("p2", 0)) + int(applied.get("p2", 0))
	var new_p1_wins := delta_p1_w - accounted_p1
	var new_p1_losses := delta_p1_l - accounted_p2
	var new_p2_wins := delta_p2_w - accounted_p2
	var new_p2_losses := delta_p2_l - accounted_p1
	if new_p1_wins < 0 or new_p1_losses < 0 or new_p2_wins < 0 or new_p2_losses < 0:
		_clear_profile_proposal(game_match)
		_set_profile_status(game_match, "Ожидаем обновления серверной статистики")
		return
	if new_p1_wins != new_p2_losses or new_p2_wins != new_p1_losses:
		_clear_profile_proposal(game_match)
		if delta_p1_w or delta_p1_l or delta_p2_w or delta_p2_l:
			_set_profile_status(game_match, "Статистика неоднозначна; проверь вручную")
		return
	if new_p1_wins == 0 and new_p2_wins == 0:
		_clear_profile_proposal(game_match)
		return
	var p1_score := int(game_match.get("p1_wins", 0)) + new_p1_wins
	var p2_score := int(game_match.get("p2_wins", 0)) + new_p2_wins
	var needed := Data.wins_needed(tournament)
	if p1_score > needed or p2_score > needed or (p1_score == needed and p2_score == needed):
		_clear_profile_proposal(game_match)
		_set_profile_status(game_match, "Счёт статистики не соответствует серии; нужна ручная проверка")
		return
	var rejected: Dictionary = game_match.get("profile_rejected", {})
	if not rejected.is_empty() and int(rejected.get("p1", -1)) == p1_score and int(rejected.get("p2", -1)) == p2_score:
		return
	game_match.erase("profile_rejected")
	var previous: Dictionary = game_match.get("profile_pending", {}).duplicate()
	if Data.set_inferred_score(tournament, match_id, p1_score, p2_score):
		var status_changed := String(game_match.get("profile_status", "")) != "Счёт по статистике ожидает подтверждения организатора"
		game_match["profile_status"] = "Счёт по статистике ожидает подтверждения организатора"
		if previous != game_match.get("profile_pending", {}) or status_changed:
			_save()
			_render()


func _clear_profile_proposal(game_match: Dictionary) -> void:
	if game_match.erase("profile_pending"):
		game_match["profile_status"] = "Предположение по статистике больше не подтверждается"
		_save()
		_render()


func _confirm_profile_result(match_id: String) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty() or game_match.get("status", "") != "playing" or game_match.has("review_game") \
			or game_match.get("result_review_required", false):
		_status.text = "Предположение по статистике больше не доступно."
		return
	var proposal: Dictionary = game_match.get("profile_pending", {})
	var p1 := int(proposal.get("p1", -1))
	var p2 := int(proposal.get("p2", -1))
	var needed := Data.wins_needed(tournament)
	if p1 < int(game_match.get("p1_wins", 0)) or p2 < int(game_match.get("p2_wins", 0)) \
			or not ((p1 == needed and p2 < needed) or (p2 == needed and p1 < needed)):
		_status.text = "Для подтверждения нужен полный допустимый счёт серии."
		return
	var winner := int(game_match["p1"]) if p1 == needed else int(game_match["p2"])
	_request_manual_result(match_id, winner, p2 if p1 == needed else p1, "profile_confirmed")


func _reject_profile_result(match_id: String) -> void:
	var game_match := Data.find_match(tournament, match_id)
	if game_match.is_empty() or game_match.get("status", "") != "playing" or not game_match.has("profile_pending"):
		_status.text = "Предположение по статистике больше не доступно."
		return
	game_match["profile_rejected"] = game_match["profile_pending"].duplicate(true)
	game_match.erase("profile_pending")
	game_match["profile_status"] = "Предположение отклонено; новый счёт по статистике покажем отдельно"
	_save()
	_render()


func _profile_stats(nick: String) -> Dictionary:
	var answer: Dictionary = await m.social.ask({"op": "s_profile", "nick": nick})
	if answer.get("op") != "s_profile" or not answer.get("p") is Dictionary:
		return {}
	var profile: Dictionary = answer["p"]
	if not profile.has("w") or not profile.has("l"):
		return {}
	return {"w": int(profile["w"]), "l": int(profile["l"])}


func _set_profile_status(game_match: Dictionary, text: String) -> void:
	if String(game_match.get("profile_status", "")) == text:
		return
	game_match["profile_status"] = text
	_refresh_match(String(game_match.get("id", "")))
	_save()


func _toggle_monitor(match_id: String) -> void:
	if _open_monitor_ids.has(match_id):
		_open_monitor_ids.erase(match_id)
		if _monitor_cards.has(match_id):
			_monitor_cards[match_id]["panel"].queue_free()
			_monitor_cards.erase(match_id)
		_dispose_mini_board(match_id)
	else:
		_open_monitor_ids[match_id] = true
		_add_monitor_card(match_id)


func _add_monitor_card(match_id: String) -> void:
	if _monitor_grid == null or _monitor_cards.has(match_id) or not _open_monitor_ids.has(match_id):
		return
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _panel_style())
	_monitor_grid.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)
	var top := HBoxContainer.new()
	box.add_child(top)
	var title := WoodUI.label("Матч " + match_id, 18, UI.ORANGE, 3)
	top.add_child(title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)
	var close_button := WoodUI.button("×", UI.RED, 16, Vector2(36, 34))
	close_button.pressed.connect(func(): _toggle_monitor(match_id))
	top.add_child(close_button)
	var frame := AspectRatioContainer.new()
	frame.ratio = 16.0 / 9.0
	frame.custom_minimum_size = Vector2(640, 360)
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(frame)
	# The whole 1920x1080 table is drawn into a 1280x720 viewport and shown scaled down to the room, never cropped.
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 720)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.gui_disable_input = true
	box.add_child(viewport)
	var picture := TextureRect.new()
	picture.texture = viewport.get_texture()
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(picture)
	var summary_label := WoodUI.label("Ожидание трансляции", 16, UI.CREAM, 2)
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(summary_label)
	var violations_label := WoodUI.label("", 15, UI.RED, 2)
	violations_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(violations_label)
	_monitor_cards[match_id] = {"panel": panel, "viewport": viewport, "summary": summary_label, "violations": violations_label}
	_refresh_monitor(match_id)
	_build_mini_board(match_id)


func _refresh_monitor(match_id: String) -> void:
	if not _monitor_cards.has(match_id):
		return
	var card: Dictionary = _monitor_cards[match_id]
	var observer := _observer_for(match_id)
	if observer == null:
		if not _mini_boards.has(match_id):
			card["summary"].text = "Ожидание трансляции."
			card["violations"].text = ""
		return
	var summary: Dictionary = observer.summary()
	var names: Array = summary.get("names", [])
	var heroes: Array = summary.get("heroes", [])
	var players := PackedStringArray()
	for seat in 2:
		var nick := String(names[seat]) if seat < names.size() else "Игрок %d" % (seat + 1)
		var hero := _pick_label(String(heroes[seat])) if seat < heroes.size() else "?"
		players.append("%s — %s" % [nick, hero])
	var winner := int(summary.get("winner", -1))
	var state := "победитель: %s" % String(names[winner]) if winner >= 0 and winner < names.size() else "ход %d" % int(summary.get("turn", 0))
	card["summary"].text = "%s\n%s\n%s · этап: %s · шагов: %d" % [
		players[0] if players.size() > 0 else "—",
		players[1] if players.size() > 1 else "—",
		state, String(summary.get("phase", "waiting")), int(summary.get("steps", 0))]
	var lines := PackedStringArray()
	for violation: Dictionary in observer.violations:
		lines.append("%s: %s" % [String(violation.get("nick", violation.get("player", ""))), String(violation.get("id", ""))])
	card["violations"].text = "Нарушения: " + "; ".join(lines) if not lines.is_empty() else ""


## A short name of a pick: «deck, hero card», a own deck by its name instead of its long code.
func _pick_label(pick: String) -> String:
	var deck := CardDB.loadout_deck(pick)
	var deck_name := deck
	if CardDB.is_custom(deck):
		deck_name = String(CardDB.parse_custom(deck).get("name", "своя колода"))
	elif CardDB.has_hero(deck):
		deck_name = String(CardDB.hero(deck).get("full", deck))
	var card := CardDB.loadout_card(pick)
	if CardDB.is_no_hero(pick):
		return "%s, без героя" % deck_name
	if CardDB.has_hero_card(card) and card != deck:
		return "%s, герой: %s" % [deck_name, String(CardDB.hero_card(card).get("name", card))]
	return deck_name


func _build_mini_board(match_id: String) -> void:
	var observer := _observer_for(match_id)
	if observer == null or observer.data.is_empty() or not _monitor_cards.has(match_id):
		return
	_dispose_mini_board(match_id)
	_mini_generation += 1
	var token := _mini_generation
	_mini_tokens[match_id] = token
	var observer_game_id := int(observer.game_id)
	var replay_data: Dictionary = observer.data.duplicate(false)
	var steps: Array = replay_data.get("steps", [])
	var pos := steps.size() - 1
	while pos > 0 and String(steps[pos].get("t", "")) == "pick":
		pos -= 1
	pos = maxi(pos, 0)
	var game = await Replay.play_to(replay_data, pos)
	if _mini_tokens.get(match_id, -1) != token or _observer_for(match_id) != observer \
			or int(observer.game_id) != observer_game_id or not _monitor_cards.has(match_id):
		return
	var viewport: SubViewport = _monitor_cards[match_id]["viewport"]
	var board: Board = Board.new()
	board.tournament_mini = true
	board.scale = Vector2(2.0 / 3.0, 2.0 / 3.0)
	board.size = Vector2(1920, 1080)
	board.position = Vector2.ZERO
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.set_process_input(false)
	board.set_process_unhandled_input(false)
	viewport.add_child(board)
	board.start(game)
	board.enable_replay(steps, 0, pos)
	board.replay_closed = true
	board.watch_nicks = replay_data.get("nicks", replay_data.get("names", [])).duplicate()
	for seat in board.watch_nicks.size():
		if String(board.watch_nicks[seat]) != "":
			board.set_seat_nick(seat, String(board.watch_nicks[seat]))
	for key in board.hero_ui:
		board.hero_ui[key]["side"] = -1
	board.sync()
	board.show_chat_button(false)
	board.live_replay = true
	board.replay_seek.connect(_on_mini_seek.bind(match_id, board))
	board._update_hud()
	_mini_boards[match_id] = board
	board.start_replay()


func _on_mini_seek(pos: int, match_id: String, board: Board) -> void:
	var observer := _observer_for(match_id)
	if observer == null or _mini_boards.get(match_id) != board:
		return
	var replay_data: Dictionary = observer.data.duplicate(false)
	var game = await Replay.play_to(replay_data, pos)
	if _observer_for(match_id) != observer or _mini_boards.get(match_id) != board:
		return
	board.replace_game(game, pos)
	board.live_replay = true
	board.start_replay()


func _on_observer_head(match_id: String) -> void:
	if _open_monitor_ids.has(match_id):
		_build_mini_board(match_id)
	_refresh_monitor(match_id)


func _on_observer_steps_updated(match_id: String, cut_at: int) -> void:
	if _mini_boards.has(match_id):
		var board: Board = _mini_boards[match_id]
		if cut_at >= 0 and board.replay_pos() > cut_at:
			board.seek_replay(cut_at)
		else:
			# A table far behind the match jumps to the present instead of replaying the backlog.
			var observer := _observer_for(match_id)
			if observer != null:
				var steps: Array = observer.data.get("steps", [])
				var target := steps.size() - 1
				while target > 0 and String(steps[target].get("t", "")) == "pick":
					target -= 1
				if target - board.replay_pos() > MINI_CATCH_UP:
					board.seek_replay(target)
	_refresh_monitor(match_id)


func _dispose_mini_board(match_id: String) -> void:
	_mini_generation += 1
	_mini_tokens.erase(match_id)
	var board: Board = _mini_boards.get(match_id)
	if board != null and is_instance_valid(board):
		board.queue_free()
	_mini_boards.erase(match_id)


func _clear_mini_boards() -> void:
	for match_id in _mini_boards.keys():
		_dispose_mini_board(String(match_id))
	_mini_tokens.clear()


func _observer_for(match_id: String) -> Node:
	var observer: Node = _observers.get(match_id)
	return observer if observer != null and is_instance_valid(observer) else null


func _release_observer(match_id: String) -> void:
	var observer := _observer_for(match_id)
	if observer != null:
		observer.stop()
		observer.queue_free()
	_observers.erase(match_id)
	_watch_requested.erase(match_id)


func _prune_observers() -> void:
	for match_id in _observers.keys():
		if Data.find_match(tournament, String(match_id)).is_empty():
			_release_observer(String(match_id))
	for match_id in _watch_requested.keys():
		if Data.find_match(tournament, String(match_id)).is_empty():
			_watch_requested.erase(match_id)


func _stop_observers() -> void:
	for observer: Node in _observers.values():
		if is_instance_valid(observer):
			observer.stop()
			observer.queue_free()
	_observers.clear()
	_watch_requested.clear()


func _phase_text() -> String:
	var phase := String(tournament.get("phase", "registration"))
	if phase == "complete":
		return "завершён"
	if phase == "registration":
		return "регистрация"
	return _bracket_name(phase)


func _wins_text() -> String:
	return "одной победы" if Data.wins_needed(tournament) == 1 else "двух побед"


func _bracket_name(phase: String) -> String:
	match phase:
		"single":
			return "Олимпийская сетка"
		"swiss":
			return "Швейцарская система"
		"round_robin":
			return "Круговая система"
		"upper":
			return "Верхняя сетка"
		"lower":
			return "Нижняя сетка"
		"final":
			return "Финал"
		"final_reset":
			return "Финал сброса"
	return phase


func _connection_status() -> String:
	if m.account.logged_in():
		return "Аккаунт: %s  ·  личные сообщения: %s" % [m.account.nick, "подключены" if m.social.link_up else "нет связи"]
	return "Войди в аккаунт, чтобы отправлять инструкции и запросы просмотра."


func _valid_room_code(text: String) -> bool:
	if text.length() < 4 or text.length() > 8:
		return false
	for ch in text:
		if not ((ch >= "A" and ch <= "Z") or (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9")):
			return false
	return true


func _same_nick(a: String, b: String) -> bool:
	return a.strip_edges().to_lower() == b.strip_edges().to_lower()


func _id_map(values: Array) -> Dictionary:
	var result := {}
	for value in values:
		result[String(value).to_lower()] = true
	return result


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.11, 0.08, 0.13, 0.98)
	style.border_color = Color(0.62, 0.42, 0.24)
	style.set_border_width_all(2)
	style.set_content_margin_all(12)
	style.set_corner_radius_all(8)
	return style

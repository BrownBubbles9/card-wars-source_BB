extends RefCounted
## DarkLands local setup: two standard hero loadouts, an overlord, and a difficulty.

const Main = preload("res://scripts/ui/main.gd")
const DarkGame = preload("res://scripts/darklands/darklands_game.gd")
const CardDB = preload("res://scripts/core/card_db.gd")
const UI = preload("res://scripts/ui/ui_kit.gd")
const WoodUI = preload("res://scripts/ui/wood_ui.gd")
const FitCenter = preload("res://scripts/ui/fit_center.gd")
const Phone = preload("res://scripts/ui/phone.gd")
const CATALOG_PATH := "res://data/darklands.json"
const OVERLORDS := ["captain_ratbeard", "crushasaurus", "experiment_quark", "skyklor", "three_little_fates"]
const DIFFICULTIES := ["novices", "tough_guys", "super_tough_guys", "mythic_tough_guys"]

var m: Main


func _init(main: Main) -> void:
	m = main


func show_setup(heroes: Array) -> void:
	if m._overlay_open:
		return
	var problem := _validate_heroes(heroes)
	var catalog: Dictionary = {}
	if problem == "":
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
		if not parsed is Dictionary:
			problem = "Не удалось прочитать каталог DarkLands: " + CATALOG_PATH
		else:
			catalog = parsed
			problem = _validate_catalog(catalog)
	if problem != "":
		_show_error(problem)
		return

	var root := m._overlay_root(Color(0.03, 0.02, 0.07, 0.78))
	var center := FitCenter.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", m._panel_box())
	center.add_child(panel)
	var content := VBoxContainer.new()
	content.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_theme_constant_override("separation", 14)
	panel.add_child(content)
	content.add_child(m._title("Настройка DarkLands"))

	var hero_summary := WoodUI.label(_hero_summary(heroes), 20 if Phone.active else 24,
		UI.CREAM, 5, UI.UI_FONT)
	hero_summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(hero_summary)

	var overlord_select := OptionButton.new()
	overlord_select.custom_minimum_size = Vector2(360, Phone.TOUCH if Phone.active else 54)
	for overlord: Dictionary in catalog["overlords"]:
		overlord_select.add_item(String(overlord["name"]))
		overlord_select.set_item_metadata(overlord_select.item_count - 1, String(overlord["id"]))
	content.add_child(_choice_row("Повелитель", overlord_select))

	var difficulty_select := OptionButton.new()
	difficulty_select.custom_minimum_size = Vector2(360, Phone.TOUCH if Phone.active else 54)
	for difficulty: Dictionary in catalog["difficulty_cards"]:
		difficulty_select.add_item(String(difficulty["name"]))
		difficulty_select.set_item_metadata(difficulty_select.item_count - 1, String(difficulty["id"]))
	content.add_child(_choice_row("Сложность", difficulty_select))
	_select_saved(overlord_select, "darklands", "overlord", "captain_ratbeard")
	_select_saved(difficulty_select, "darklands", "difficulty", "novices")

	var details := WoodUI.label("", 18 if Phone.active else 21, UI.CREAM, 5, UI.UI_FONT)
	details.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(details)
	var update_details := func():
		var difficulty_id := String(difficulty_select.get_item_metadata(difficulty_select.selected))
		var difficulty: Dictionary = _by_id(catalog["difficulty_cards"], difficulty_id)
		var bars := int(difficulty["barrier_count"])
		if difficulty.get("threat_always_active", false):
			details.text = "Барьер: %d · Угроза всегда активна · Грозная Угроза: %d HP" \
				% [bars, int(difficulty["dire_threat_hp"])]
		else:
			details.text = "Барьер: %d · Угроза: %d HP · Грозная Угроза: %d HP" \
				% [bars, int(difficulty["threat_hp"]), int(difficulty["dire_threat_hp"])]
	overlord_select.item_selected.connect(func(_index: int): UI.sfx("select"))
	difficulty_select.item_selected.connect(func(_index: int):
		update_details.call()
		UI.sfx("select"))
	update_details.call()

	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 12)
	content.add_child(buttons)
	var back := WoodUI.button("Назад", WoodUI.BACK, 24, Vector2(190, Phone.TOUCH if Phone.active else 58))
	buttons.add_child(back)
	back.pressed.connect(func():
		m._close_overlay(root)
		m.show_hero_select("darklands"))
	var prepare := WoodUI.button("Подготовить тестовую партию", WoodUI.GO, 24,
		Vector2(340, Phone.TOUCH if Phone.active else 58))
	buttons.add_child(prepare)
	prepare.set_meta("kn_primary", true)
	prepare.pressed.connect(func():
		prepare.disabled = true
		await _prepare_game(root, heroes, catalog, String(overlord_select.get_item_metadata(overlord_select.selected)),
			String(difficulty_select.get_item_metadata(difficulty_select.selected))))

	m._fill_screen(root, content)
	m._pop_in(content)


func _choice_row(title: String, option: OptionButton) -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 14)
	var label := WoodUI.label(title, 22 if Phone.active else 26, UI.CREAM, 4)
	label.custom_minimum_size.x = 150
	row.add_child(label)
	row.add_child(option)
	return row


func _hero_summary(heroes: Array) -> String:
	var lines := PackedStringArray()
	for i in heroes.size():
		var pick: String = heroes[i]
		var hero: Dictionary = CardDB.hero_card(CardDB.loadout_card(pick))
		var deck: Dictionary = CardDB.hero(CardDB.loadout_deck(pick))
		lines.append("Герой %d: %s · колода %s" % [i + 1, hero["name"], deck["name"]])
	return "\n".join(lines)


func _validate_heroes(heroes: Array) -> String:
	if heroes.size() != 2:
		return "Для DarkLands нужны ровно два героя."
	for pick: String in heroes:
		if not CardDB.valid_loadout(pick) or CardDB.is_custom(CardDB.loadout_deck(pick)):
			return "Выберите для обоих героев стандартные базовые колоды."
	return ""


func _validate_catalog(catalog: Dictionary) -> String:
	for key in ["overlords", "difficulty_cards", "army_creatures", "darklings", "barriers"]:
		if not catalog.get(key) is Array:
			return "В каталоге DarkLands отсутствует список: " + key
	for id in OVERLORDS:
		if _by_id(catalog["overlords"], id).is_empty():
			return "В каталоге DarkLands отсутствует Повелитель: " + id
	for id in DIFFICULTIES:
		if _by_id(catalog["difficulty_cards"], id).is_empty():
			return "В каталоге DarkLands отсутствует сложность: " + id
	return ""


func _by_id(entries: Array, id: String) -> Dictionary:
	for entry: Dictionary in entries:
		if entry.get("id", "") == id:
			return entry
	return {}


func _select_saved(option: OptionButton, section: String, key: String, fallback: String) -> void:
	var wanted := String(m._load_setting(section, key, fallback))
	for index in option.item_count:
		if String(option.get_item_metadata(index)) == wanted:
			option.select(index)
			return
	option.select(0)


func _prepare_game(root: Control, heroes: Array, catalog: Dictionary, overlord_id: String,
		difficulty_id: String) -> void:
	if not OVERLORDS.has(overlord_id) or not DIFFICULTIES.has(difficulty_id):
		_show_error("Выбранные параметры DarkLands недопустимы.")
		return
	m._save_setting("darklands", "overlord", overlord_id)
	m._save_setting("darklands", "difficulty", difficulty_id)
	m.darklands_game = DarkGame.new()
	m.darklands_game.setup_darklands(heroes, randi())
	m.darklands_game.configure_overlord(catalog, overlord_id, difficulty_id)
	await m.darklands_game.begin_invasion()
	if m.darklands_game.phase != "main":
		m._close_overlay(root)
		_show_error("Начальное вторжение завершилось до начала планирования. Проверьте журнал и настройки партии.")
		return
	m._last_heroes = heroes.duplicate()
	m.darklands_setup = {
		"heroes": heroes.duplicate(),
		"overlord": overlord_id,
		"difficulty": difficulty_id,
	}
	m._close_overlay(root)
	_show_prepared(catalog)


func _show_prepared(catalog: Dictionary) -> void:
	var game = m.darklands_game
	var overlord: Dictionary = _by_id(catalog["overlords"], String(m.darklands_setup["overlord"]))
	var difficulty: Dictionary = _by_id(catalog["difficulty_cards"], String(m.darklands_setup["difficulty"]))
	var lanes := PackedStringArray()
	for lane in game.LANES:
		var creature = game.dark_lanes[lane]
		lanes.append("%s: %s" % [
			["Ров", "Дорога", "Лес", "Портал"][lane],
			"пусто" if creature == null else creature.card_name(),
		])
	var text := "%s\nСложность: %s\nПовелитель: %s (%d HP)\nГерои: %d и %d HP\n\n%s\n\n" \
		% [_hero_summary(m.darklands_setup["heroes"]), difficulty["name"], overlord["name"],
			game.players[2].hp, game.players[0].hp, game.players[1].hp, "\n".join(lanes)]
	text += "Начальное вторжение завершено. Перейдите к столу, чтобы проверить совместное планирование."
	var root := m._message_overlay("DarkLands подготовлена", text)
	var buttons: CenterContainer = root.get_meta("box")
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	buttons.add_child(row)
	var start := WoodUI.button("Начать игровой тест", WoodUI.GO, 22,
		Vector2(280, Phone.TOUCH if Phone.active else 56))
	row.add_child(start)
	start.pressed.connect(func():
		m._close_overlay(root)
		m.start_darklands_game())
	var back := WoodUI.button("Назад к настройкам", WoodUI.BACK, 22,
		Vector2(280, Phone.TOUCH if Phone.active else 56))
	row.add_child(back)
	back.pressed.connect(func():
		m._close_overlay(root)
		m.show_hero_select("darklands"))

func _show_error(text: String) -> void:
	var root := m._message_overlay("Не удалось настроить DarkLands", text)
	var buttons: CenterContainer = root.get_meta("box")
	var back := WoodUI.button("Назад", WoodUI.BACK, 22,
		Vector2(220, Phone.TOUCH if Phone.active else 56))
	buttons.add_child(back)
	back.pressed.connect(func():
		m._close_overlay(root)
		m.show_hero_select("darklands"))

extends SceneTree

const DarkGame = preload("res://scripts/darklands/darklands_game.gd")
const DarkBarriers = preload("res://scripts/darklands/darklands_barrier_effects.gd")
const Overlords = preload("res://scripts/darklands/darklands_overlord_effects.gd")
const DarkCard = preload("res://scripts/darklands/darklands_card.gd")
const DarkCurses = preload("res://scripts/darklands/darklands_curse_effects.gd")
const DarkCreatures = preload("res://scripts/darklands/darklands_creature_effects.gd")
const Replay = preload("res://scripts/core/replay.gd")

class Scripted:
	var answer
	var answers := []
	var asked := []
	func choose(request: Dictionary):
		asked.append(request)
		if not answers.is_empty():
			return answers.pop_front()
		return answer

class ReadyWatcher:
	var card
	var ready_before_draw := false
	func play(event: Dictionary) -> void:
		if event["type"] == "draw" and event["p"] == 0:
			ready_before_draw = not card.exhausted and not card.flooped

class FightWatcher:
	var attacks := []
	var damage_events := []
	var game
	func play(event: Dictionary) -> void:
		if event["type"] == "attack":
			attacks.append(event)
		if event["type"] == "damage":
			damage_events.append(event)
			if game != null:
				await game._check_state()

class BrainOrderChooser:
	var game
	var second_choice_before_reveal := false
	func choose(request: Dictionary):
		if request["kind"] == "option" and request["player"] == 0:
			return "Раскрыть Проклятие"
		if request["kind"] == "option" and request["player"] == 1:
			second_choice_before_reveal = game.dark_attack_curses.is_empty()
			return "Сбросить 2 карты"
		return request["options"][0]

var failures := 0


func _initialize() -> void:
	await _test_teams_and_planning()
	await _test_outcomes()
	await _test_dark_barriers()
	await _test_overlord_signatures()
	await _test_movement_and_breach()
	await _test_army_cards()
	await _test_creature_land_effects()
	await _test_creature_entry_and_summoning()
	await _test_creature_leave_effects()
	await _test_shared_lane_palace()
	await _test_dark_land_entry_from_card_movement()
	await _test_mr_pisk()
	await _test_invasion_and_prevention()
	await _test_curse_effects()
	await _test_damage_curses()
	await _test_fight_phase()
	await _test_round_cleanup()
	await _test_planning_confirmation()
	await _test_curse_phase()
	print("DarkLands game foundation tests: %d failures" % failures)
	quit(1 if failures else 0)


func _game():
	var game = DarkGame.new()
	game.setup_darklands(["finn@", "jake@"], 7, false)
	return game


func _ok(condition: bool, label: String) -> void:
	if condition:
		print("ok   ", label)
	else:
		failures += 1
		printerr("FAIL ", label)


func _test_teams_and_planning() -> void:
	var game = _game()
	_ok(game.players.size() == 3 and game.team_of(0) == [0, 1] \
		and game.foes(0) == [2] and game.foes(2) == [0, 1] \
		and not game.is_foe(0, 1) and game.is_foe(1, 2),
		"Heroes are allies against the overlord")
	_ok(game.lane_spots(0, 2) == [[0, 2], [1, 2], [2, 2]] \
		and game.on_lane(0, 2, 1, 2) and game.facing(1, 2, 2, 2),
		"Each shared lane contains both heroes and the dark land")
	game.players[0].hp = 20
	_ok(game.players[1].hp == 25 and game.players[2].hp == 99,
		"Both heroes and the overlord have independent health")

	var stalker = game._make_card("field_stalker", 0)
	game.players[0].creatures[0] = stalker
	var teammate = game._make_card("evil_eye", 1)
	teammate.exhausted = true
	teammate.flooped = true
	game.players[1].creatures[0] = teammate
	var watcher := ReadyWatcher.new()
	watcher.card = teammate
	game.animator = watcher
	game.players[1].next_actions = 1
	game.phase = "invasion"
	await game.begin_planning()
	_ok(game.phase == "main" and game.turn_number == 1 \
		and game.players[0].actions == 2 and game.players[1].actions == 3 \
		and game.players[1].next_actions == 0,
		"Both heroes start planning with their own actions")
	_ok(game.players[0].hand.size() == 7 and game.players[1].hand.size() == 7 \
		and game.players[0].turn.get("drawn", 0) == 2 \
		and game.players[1].turn.get("drawn", 0) == 2,
		"Starting one hero does not erase the other's start-of-turn effects")
	_ok(watcher.ready_before_draw, "Both heroes' cards ready before start-of-turn effects resolve")
	_ok(not game.is_first_turn() and game.can_draw_for_action(0),
		"First-round restrictions are disabled and the active hero can act")
	await game.cmd_draw_for_action(0)
	game.select_planning_player(1)
	await game.cmd_draw_for_action(1)
	game.select_planning_player(0)
	await game.cmd_draw_for_action(0)
	_ok(game.players[0].actions == 0 and game.players[1].actions == 2 \
		and not game.can_draw_for_action(0),
		"Heroes may alternate commands without sharing actions")


func _test_outcomes() -> void:
	var game = _game()
	game.phase = "attack"
	game.players[0].hp = 1
	game.players[2].hp = 2
	game.begin_simultaneous_lane()
	await game.damage_player(0, 1)
	await game.damage_player(2, 2)
	_ok(game.phase != "over", "Lethal checks wait until the simultaneous lane resolves")
	await game.end_simultaneous_lane()
	_ok(game.phase == "over" and game.winner == 0,
		"Heroes win when the overlord and a hero fall in the same lane")
	var loss = _game()
	loss.phase = "main"
	await loss.damage_player(1, 25)
	_ok(loss.phase == "over" and loss.winner == 2 and loss.players[0].hp == 25,
		"Either hero falling outside simultaneous combat loses the game")


func _test_dark_barriers() -> void:
	var game = _game()
	game.phase = "main"
	var friendly = game._make_card("field_stalker", 0)
	var dark = game._make_card("field_stalker", 2)
	var doomed = game._make_card("evil_eye", 2)
	doomed.damage = 3
	game.players[0].creatures[0] = friendly
	game.players[2].creatures[0] = dark
	game.players[2].creatures[1] = doomed
	await DarkBarriers.resolve(game, 0, 2, "floating_barrier")
	_ok(game.tokens(dark, "burn") == 2 and dark.damage == 2 and friendly.damage == 0 \
		and game.players[2].creatures[1] == null and game.players[2].discard.has(doomed),
		"Fire barrier burns each dark creature twice and resolves lethal damage")
	await game._burn_damage(2)
	_ok(dark.damage == 4, "Fire tokens damage the creature again on its next turn")
	var other = game._make_card("evil_eye", 2)
	game.players[2].creatures[1] = other
	var chooser := Scripted.new()
	chooser.answer = {"p": 2, "lane": 1}
	game.chooser = chooser
	await DarkBarriers.resolve(game, 0, 2, "death_barrier")
	_ok(game.players[2].creatures[0] == dark and game.players[2].creatures[1] == null \
		and game.players[2].discard.has(other) and chooser.asked.size() == 1 \
		and chooser.asked[0]["player"] == 0,
		"Death barrier destroys the chosen dark creature")


func _test_overlord_signatures() -> void:
	var difficulty := {"threat_hp": 50, "dire_threat_hp": 20, "threat_always_active": false}
	var captain = _game()
	captain.phase = "main"
	await Overlords.signature(captain, "captain_ratbeard", difficulty)
	_ok(captain.players[0].hp == 22 and captain.players[1].hp == 22,
		"Captain deals three damage to each unprotected hero")
	var threatened = _game()
	threatened.phase = "main"
	threatened.players[2].hp = 50
	await Overlords.captain_ratbeard(threatened, difficulty)
	_ok(threatened.players[0].hp == 20 and threatened.players[1].hp == 20,
		"Captain deals five damage at the Threat threshold")
	var dire = _game()
	dire.phase = "main"
	dire.players[2].hp = 20
	var creature = dire._make_card("field_stalker", 0)
	dire.players[0].creatures[1] = creature
	var chooser := Scripted.new()
	chooser.answer = "Нанести урон существу"
	dire.chooser = chooser
	await Overlords.captain_ratbeard(dire, difficulty)
	_ok(creature.damage == 7 and dire.players[0].hp == 25 and dire.players[1].hp == 18,
		"Captain allows a hero to choose their creature and deals seven under Dire Threat")
	var slime = _game()
	slime.phase = "main"
	slime.players[2].hp = 50
	slime.players[0].hand.resize(4)
	slime.players[1].hand.resize(5)
	await Overlords.signature(slime, "skyklor", difficulty)
	_ok(slime.players[0].hand.size() == 3 and slime.players[1].hand.size() == 4 \
		and slime.players[0].hp == 22 and slime.players[1].hp == 25,
		"Skyklor discards first, then damages only heroes with at most three cards")
	var quark = _game()
	quark.phase = "main"
	quark.players[2].hp = 20
	var mill = quark._make_card("field_stalker", 2)
	var quark_target = quark._make_card("evil_eye", 0)
	quark.players[2].deck = [mill]
	quark.players[0].creatures[0] = quark_target
	await Overlords.signature(quark, "experiment_quark", difficulty)
	_ok(quark.players[2].deck.is_empty() and quark.players[2].discard.has(mill) \
		and quark_target.damage == 1 and quark.players[2].hp == 30,
		"Quark discards an army card, damages a chosen creature and heals under Dire Threat")
	await Overlords.experiment_quark(quark, difficulty)
	_ok(quark_target.damage == 1 and quark.players[2].hp == 30,
		"Quark has no card to discard when the army deck is empty")
	var fates = _game()
	fates.phase = "main"
	var a = fates._make_card("evil_eye", 0)
	var b = fates._make_card("evil_eye", 1)
	var dark = fates._make_card("evil_eye", 2)
	fates.players[0].creatures[0] = a
	fates.players[1].creatures[3] = b
	fates.players[2].creatures[1] = dark
	await Overlords.signature(fates, "three_little_fates", difficulty)
	_ok(a.damage == 1 and b.damage == 1 and dark.damage == 0,
		"Three Little Fates damage all heroes' creatures but not dark creatures")
	var crush = _game()
	crush.phase = "main"
	crush.players[2].hp = 50
	var moving = crush._make_card("evil_eye", 2)
	crush.players[2].creatures[3] = moving
	crush.dark_enter_effect = func(_card, _lane): pass
	await Overlords.signature(crush, "crushasaurus", difficulty)
	_ok(crush.players[2].creatures[2] == moving and crush.tokens(moving, "atk_tok") == 3,
		"Crushasaurus advances the dark creature and adds Threat attack tokens")


func _test_movement_and_breach() -> void:
	var game = _game()
	game.phase = "invasion"
	var first = game._make_card("evil_eye", 2)
	var second = game._make_card("evil_eye", 2)
	game.players[2].creatures[0] = first
	game.players[2].creatures[1] = second
	game.dark_barriers = ["mosquito_barrier"]
	var entered := []
	game.dark_enter_effect = func(card, lane): entered.append([card.uid, lane])
	await game.advance_dark_creatures()
	_ok(game.dark_barriers.is_empty() and game.players[2].discard.has(first) \
		and game.players[2].creatures[0] == second and entered == [[second.uid, 0]],
		"Movement resolves a real barrier before advancing the next creature")
	_ok(game.players[0].hand.size() == 7 and game.players[1].hand.size() == 7,
		"A breached brain barrier draws for both allied heroes")
	await game.advance_dark_creatures()
	_ok(game.phase == "over" and game.winner == 2,
		"A later breach without a barrier defeats the allied heroes")
	var death = _game()
	death.phase = "invasion"
	var target = death._make_card("evil_eye", 2)
	death.players[2].creatures[0] = target
	death.dark_barriers = ["death_barrier"]
	death.dark_enter_effect = func(_card, _lane): pass
	await death.advance_dark_creatures()
	_ok(death.players[2].discard.count(target) == 1 and death.players[2].creatures[0] == null,
		"A barrier that destroys the breaching creature does not discard it twice")


func _test_army_cards() -> void:
	var path := "res://data/darklands.json"
	if not FileAccess.file_exists(path):
		print("SKIP physical DarkLands army: local catalog is unavailable")
		return
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var game = _game()
	game.configure_overlord(catalog, "experiment_quark", "novices")
	var seen := {}
	var valid := true
	for creature in game.players[2].deck:
		var entries: Array = catalog["army_creatures"].filter(func(c): return c["id"] == creature.dark_id)
		if entries.size() != 1 or creature.owner != 2 or creature.kind() != "creature" \
				or creature.def()["atk"] != int(entries[0]["attack"]) \
				or creature.def()["def"] != int(entries[0]["defense"]) \
				or game.card(creature.uid) != creature or seen.has(creature.uid):
			valid = false
		seen[creature.uid] = true
	_ok(valid and seen.size() == 20 and game.dark_curses.size() == 45 \
		and game.dark_barriers.size() == 3 and game.dark_difficulty["id"] == "novices",
		"Setup creates the physical army with catalog stats, curses and barriers")
	var top = game.players[2].deck.back()
	game.phase = "main"
	game.players[2].hp = 20
	var defense: int = top.def()["def"]
	await Overlords.signature(game, "experiment_quark", game.dark_difficulty)
	_ok(game.players[2].discard.has(top) and game.players[2].hp == mini(99, 20 + defense),
		"Quark's signature uses the actual prepared army card")
	var army: Array = game.players[2].deck + game.players[2].discard
	var hydra = army.filter(func(c): return c.dark_id == "gur_equation")[0]
	game.players[2].deck.erase(hydra)
	game.players[2].discard.erase(hydra)
	game.players[2].creatures[0] = hydra
	game.players[2].hp = 50
	_ok(game.atk_of(2, 0) == 2, "A real dark creature receives its Threat attack bonus")
	game.players[2].lands[0]["frozen"] = true
	await game.add_atk_tokens(hydra, 3)
	_ok(game.atk_of(2, 0) == 2,
		"Frozen dark lands reduce attack after other bonuses and tokens")
	var copy = game.clone()
	var same_hash: bool = copy.state_hash() == game.state_hash()
	var copied_hydra = copy.card(hydra.uid)
	copy.dark_lanes[0].damage = 3
	copy.dark_barriers.pop_back()
	_ok(same_hash and copy.state_hash() != game.state_hash() \
		and copied_hydra != hydra and copied_hydra.dark_id == hydra.dark_id \
		and copied_hydra.def() == hydra.def() and hydra.damage == 0 \
		and copy.darklings.size() == 4 and game.dark_barriers.size() == 3 \
		and copy.dark_enter_effect.get_object() == copy,
		"A game clone keeps independent DarkLands cards, decks and entry handlers")
	var undo = game.undo_point(0)
	game.dark_curse_discard.append(game.dark_curses.pop_back())
	game.darklings.pop_back()
	_ok(not game.undo_clean(undo), "Revealing a curse prevents undo")
	game.undo_to(undo)
	_ok(game.dark_curse_discard.is_empty() and game.dark_curses.size() == 45 \
		and game.darklings.size() == 4 and game.darklings[0] == game.card(game.darklings[0].uid),
		"Undo restores DarkLands decks and remaps the Darkling supply")


func _dark_creature(game, catalog: Dictionary, id: String, lane: int):
	var data: Array = catalog["army_creatures"].filter(func(c): return c["id"] == id)
	var creature = DarkCard.new(game._next_uid, data[0], 2)
	game._cards[creature.uid] = creature
	game._next_uid += 1
	game.players[2].creatures[lane] = creature
	return creature


func _test_creature_land_effects() -> void:
	var path := "res://data/darklands.json"
	if not FileAccess.file_exists(path):
		print("SKIP DarkLands land effects: local catalog is unavailable")
		return
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var cannon = _game()
	cannon.configure_overlord(catalog, "captain_ratbeard", "novices")
	cannon.phase = "invasion"
	cannon.players[1].hp = 11
	_dark_creature(cannon, catalog, "cannon_fodder", 2)
	await cannon.advance_dark_creatures()
	_ok(cannon.players[0].hp == 13 and cannon.players[1].hp == 6,
		"Cannon Fodder halves both heroes' HP, rounding the remaining HP up")

	var frost = _game()
	frost.configure_overlord(catalog, "skyklor", "novices")
	frost.phase = "invasion"
	frost.players[2].hp = 50
	_dark_creature(frost, catalog, "frost_fly", 2)
	await frost.advance_dark_creatures()
	_ok(frost.players[0].lands[1]["frozen"] and frost.players[1].lands[1]["frozen"] \
		and not frost.players[2].lands[1]["frozen"],
		"Frost Fly freezes both heroes' lands on entry under Threat")

	var herald = _game()
	herald.configure_overlord(catalog, "three_little_fates", "novices")
	herald.phase = "invasion"
	var a = herald._make_card("evil_eye", 0)
	var b = herald._make_card("evil_eye", 1)
	herald.players[0].creatures[0] = a
	herald.players[1].creatures[3] = b
	_dark_creature(herald, catalog, "doom_herald", 2)
	await herald.advance_dark_creatures()
	_ok(a.damage == 2 and b.damage == 2, "Doom Herald damages heroes' creatures in all lanes")

	var killer = _game()
	killer.configure_overlord(catalog, "crushasaurus", "novices")
	killer.phase = "invasion"
	killer.dark_barriers = ["mosquito_barrier"]
	_dark_creature(killer, catalog, "road_killer", 2)
	await killer.advance_dark_creatures()
	_ok(killer.dark_barriers.is_empty() and killer.players[0].hand.size() == 5 \
		and killer.players[1].hand.size() == 5,
		"Road Killer removes a barrier without applying its effect")


func _test_creature_entry_and_summoning() -> void:
	var path := "res://data/darklands.json"
	if not FileAccess.file_exists(path):
		print("SKIP DarkLands entry effects: local catalog is unavailable")
		return
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var game = _game()
	game.configure_overlord(catalog, "captain_ratbeard", "novices")
	game.phase = "invasion"
	var cheese = _dark_creature(game, catalog, "black_cheese", 3)
	game.dark_lanes[3] = null
	await game.place_dark_creature(cheese, 3)
	_ok(game.dark_lanes[0] == cheese and game.dark_lanes[3] == null,
		"Black Cheese moves to the empty moat on entering play")

	var slime = _game()
	slime.configure_overlord(catalog, "skyklor", "novices")
	slime.phase = "invasion"
	var beetle = _dark_creature(slime, catalog, "slime_beetle", 3)
	slime.dark_lanes[3] = null
	await slime.place_dark_creature(beetle, 3)
	_ok(beetle.damage == 10, "Slime Beetle takes damage for both heroes' hands")
	await slime.summon_darkling(1)
	var darkling = slime.dark_lanes[1]
	await slime.destroy_creature(2, 1)
	_ok(slime.darklings.size() == 4 and slime.darklings.has(darkling) \
		and not slime.players[2].discard.has(darkling),
		"Destroyed Darklings return to their supply, not the army discard")

	var laboratory = _game()
	laboratory.configure_overlord(catalog, "experiment_quark", "novices")
	laboratory.phase = "invasion"
	var copy = _dark_creature(laboratory, catalog, "lab_unyr", 0)
	laboratory.dark_lanes[0] = null
	laboratory.players[2].discard.append(copy)
	var original = _dark_creature(laboratory, catalog, "lab_unyr", 3)
	laboratory.dark_lanes[3] = null
	await laboratory.place_dark_creature(original, 3)
	_ok(laboratory.dark_lanes.has(copy) and not laboratory.players[2].discard.has(copy),
		"Lab Ghast brings a physical copy from discard to an empty dark land")

	var army = _game()
	army.configure_overlord(catalog, "captain_ratbeard", "novices")
	army.phase = "invasion"
	var discarded = _dark_creature(army, catalog, "fallen_rat", 0)
	army.dark_lanes[0] = null
	army.players[2].deck.clear()
	army.players[2].discard.append(discarded)
	await army.summon_army()
	_ok(army.dark_lanes.has(discarded) and not army.players[2].discard.has(discarded),
		"An empty army deck reshuffles its discarded creatures when summoning")


func _test_creature_leave_effects() -> void:
	var path := "res://data/darklands.json"
	if not FileAccess.file_exists(path):
		print("SKIP DarkLands leave effects: local catalog is unavailable")
		return
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var nurse = _game()
	nurse.configure_overlord(catalog, "experiment_quark", "novices")
	nurse.phase = "main"
	nurse.players[2].hp = 20
	_dark_creature(nurse, catalog, "vile_nurse", 1)
	await nurse.destroy_creature(2, 1)
	_ok(nurse.players[2].hp == 40, "Vile Nurse heals twenty at Dire Threat when leaving play")
	nurse.players[2].hp = 50
	var silenced = _dark_creature(nurse, catalog, "vile_nurse", 1)
	silenced.lost_abilities = true
	await nurse.destroy_creature(2, 1)
	_ok(nurse.players[2].hp == 50, "A creature that lost its abilities has no leave effect")
	var duet = _game()
	duet.configure_overlord(catalog, "crushasaurus", "novices")
	duet.phase = "main"
	_dark_creature(duet, catalog, "devils_duet", 1)
	await duet.destroy_creature(2, 1)
	_ok(duet.dark_lanes[1] != null and duet.dark_lanes[1].dark_id == "shadow" \
		and duet.darklings.size() == 3,
		"Devil's Duet summons a Darkling on its land when destroyed")
	var lizard = _game()
	lizard.configure_overlord(catalog, "crushasaurus", "novices")
	lizard.phase = "main"
	lizard.players[2].hp = 50
	var replacement = _dark_creature(lizard, catalog, "fallen_rat", 0)
	lizard.dark_lanes[0] = null
	lizard.players[2].deck = [replacement]
	_dark_creature(lizard, catalog, "trojan_lizard", 1)
	await lizard.destroy_creature(2, 1)
	_ok(lizard.dark_lanes[1] == replacement and lizard.players[2].deck.is_empty(),
		"Trojan Lizard summons the army's top creature on destruction under Threat")


func _test_shared_lane_palace() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/darklands.json"))
	for side in [0, 1]:
		var game = _game()
		game.configure_overlord(catalog, "captain_ratbeard", "novices")
		game.phase = "main"
		game.players[2].hp = 50
		game.players[side].buildings[0] = game._make_card("palace_of_bone", side)
		var beetle = _dark_creature(game, catalog, "slime_beetle", 0)
		game.dark_lanes[0] = null
		await game.place_dark_creature(beetle, 0)
		_ok(game.dark_lanes[0] == beetle and beetle.damage == 0,
			"Either hero's Palace of Bone prevents a dark creature's enter-play effect")
		game.dark_lanes[0] = null
		var nurse = _dark_creature(game, catalog, "vile_nurse", 0)
		await game.destroy_creature(2, 0)
		_ok(game.players[2].hp == 50 and game.players[2].discard.has(nurse),
			"Either hero's Palace of Bone prevents a dark creature's leave-play effect")

	var land_entry = _game()
	land_entry.configure_overlord(catalog, "captain_ratbeard", "novices")
	land_entry.phase = "main"
	land_entry.players[2].hp = 50
	land_entry.players[1].buildings[2] = land_entry._make_card("palace_of_bone", 1)
	var fly = _dark_creature(land_entry, catalog, "frost_fly", 2)
	land_entry.dark_lanes[2] = null
	await land_entry.place_dark_creature(fly, 2)
	_ok(land_entry.players[0].lands[2]["frozen"] and land_entry.players[1].lands[2]["frozen"],
		"Palace of Bone does not suppress a separate dark-land entry effect")

	var ally = _game()
	ally.configure_overlord(catalog, "captain_ratbeard", "novices")
	ally.phase = "main"
	ally.turn_player = 0
	for land in ally.players[0].lands:
		land["type"] = "corn"
	ally.players[1].buildings[0] = ally._make_card("palace_of_bone", 1)
	await ally._put_creature(0, ally._make_card("cornataur", 0), 0)
	_ok(ally.players[2].hp == 95,
		"An allied Palace of Bone does not suppress a hero's enter-play effect")


func _test_dark_land_entry_from_card_movement() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/darklands.json"))
	var spell_game = _game()
	spell_game.configure_overlord(catalog, "captain_ratbeard", "novices")
	spell_game.phase = "main"
	spell_game.dark_barriers = ["brain_barrier", "death_barrier"]
	var road_killer = _dark_creature(spell_game, catalog, "road_killer", 2)
	await spell_game.run_hook("spell_portal_to_nowhere",
		[spell_game._make_card("portal_to_nowhere", 0), 0])
	_ok(spell_game.dark_lanes[1] == road_killer and spell_game.dark_barriers.size() == 1,
		"An ordinary spell moving a dark creature resolves its dark-land entry effect")

	var face_down = _game()
	face_down.configure_overlord(catalog, "captain_ratbeard", "novices")
	face_down.phase = "main"
	face_down.dark_barriers = ["brain_barrier", "death_barrier"]
	face_down.players[2].lands[1]["flipped"] = true
	var hidden_killer = _dark_creature(face_down, catalog, "road_killer", 2)
	await face_down.move_creature(2, 2, 1)
	_ok(face_down.dark_lanes[1] == hidden_killer and face_down.dark_barriers.size() == 2,
		"Moving onto a facedown dark land does not trigger its entry effect")

	var special = _game()
	special.configure_overlord(catalog, "captain_ratbeard", "novices")
	special.phase = "main"
	special.dark_barriers = ["brain_barrier", "death_barrier"]
	var moved_killer = _dark_creature(special, catalog, "road_killer", 2)
	await special.move_dark_to(moved_killer, 1)
	_ok(special.dark_lanes[1] == moved_killer and special.dark_barriers.size() == 1,
		"The DarkLands movement command triggers land entry exactly once")

	var swapped = _game()
	swapped.configure_overlord(catalog, "captain_ratbeard", "novices")
	swapped.phase = "main"
	swapped.players[2].hp = 50
	swapped.dark_barriers = ["brain_barrier", "death_barrier"]
	var swapped_killer = _dark_creature(swapped, catalog, "road_killer", 2)
	var fly = _dark_creature(swapped, catalog, "frost_fly", 1)
	await swapped.swap_creatures(2, 2, 1)
	_ok(swapped.dark_lanes[1] == swapped_killer and swapped.dark_lanes[2] == fly \
		and swapped.dark_barriers.size() == 1 and swapped.players[0].lands[2]["frozen"] \
		and swapped.players[1].lands[2]["frozen"],
		"Swapping dark creatures resolves both entry effects at their new lands")

	var controlled = _game()
	controlled.configure_overlord(catalog, "captain_ratbeard", "novices")
	controlled.phase = "main"
	controlled.dark_barriers = ["brain_barrier", "death_barrier"]
	var transferred = _dark_creature(controlled, catalog, "road_killer", 2)
	controlled.dark_lanes[2] = null
	controlled.players[0].creatures[2] = transferred
	await controlled.take_control(0, 2, 2, 1)
	_ok(controlled.dark_lanes[1] == transferred and controlled.dark_barriers.size() == 1,
		"A dark creature entering a dark land through a control change resolves its land effect")


func _test_mr_pisk() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/darklands.json"))
	var game = _game()
	game.configure_overlord(catalog, "captain_ratbeard", "novices")
	game.phase = "main"
	game.players[0].actions = 2
	var mouse = _dark_creature(game, catalog, "mr_pisk", 0)
	var other_creature = _dark_creature(game, catalog, "doom_herald", 2)
	var command := {"cmd": "move_mr_pisk", "uid": mouse.uid, "lane": 1}
	var other := {"cmd": "move_mr_pisk", "uid": mouse.uid, "lane": 3}
	var commands: Array = game.legal_commands(0)
	_ok(commands.has(command) and commands.has(other) \
		and not game.can_move_mr_pisk(0, mouse.uid, 0) \
		and not game.can_move_mr_pisk(0, mouse.uid, 2) \
		and not game.can_move_mr_pisk(0, mouse.uid, 4) \
		and not game.can_move_mr_pisk(0, other_creature.uid, 1) \
		and not game.can_move_mr_pisk(1, mouse.uid, 1),
		"Mr. Pisk offers the active hero only empty dark destinations")
	var replay = game.clone()
	game.journal = []
	var undo = game.undo_point(0)
	await game.run_command(0, command)
	await replay.run_command(0, command)
	_ok(game.players[0].hp == 21 and game.players[0].actions == 2 \
		and game.dark_lanes[1] == mouse and game.dark_lanes[0] == null \
		and mouse.moved_this_turn and game.state_hash() == replay.state_hash() \
		and game.journal.size() == 1 and game.journal[0]["c"] == command and game.undo_clean(undo),
		"Mr. Pisk movement costs four HP but no action and can be undone")
	game.undo_to(undo)
	mouse = game.card(mouse.uid)
	_ok(game.players[0].hp == 25 and game.dark_lanes[0] == mouse,
		"Undo restores the hero's HP and Mr. Pisk's position")
	game.select_planning_player(1)
	await game.run_command(1, other)
	_ok(game.players[1].hp == 21 and game.players[0].hp == 25 and game.dark_lanes[3] == mouse,
		"Either hero may pay their own HP to move Mr. Pisk")
	game.players[1].actions = 0
	await game.run_command(1, {"cmd": "move_mr_pisk", "uid": mouse.uid, "lane": 1})
	_ok(game.players[1].hp == 17 and game.players[1].actions == 0 and game.dark_lanes[1] == mouse,
		"Mr. Pisk may be moved repeatedly without spending actions")
	mouse.lost_abilities = true
	_ok(not game.can_move_mr_pisk(1, mouse.uid, 0),
		"Mr. Pisk cannot be moved by his ability after losing his text")
	mouse.lost_abilities = false
	game.phase = "curse_complete"
	_ok(not game.can_move_mr_pisk(1, mouse.uid, 0),
		"Mr. Pisk's optional movement is only available during planning")

	var lethal = _game()
	lethal.configure_overlord(catalog, "captain_ratbeard", "novices")
	lethal.phase = "main"
	lethal.players[0].hp = 4
	var lethal_mouse = _dark_creature(lethal, catalog, "mr_pisk", 0)
	await lethal.run_command(0, {"cmd": "move_mr_pisk", "uid": lethal_mouse.uid, "lane": 1})
	_ok(lethal.phase == "over" and lethal.winner == 2 and lethal.players[0].hp == 0 \
		and lethal.dark_lanes[0] == lethal_mouse and lethal.dark_lanes[1] == null,
		"Paying the last four HP loses immediately without moving Mr. Pisk")


func _test_invasion_and_prevention() -> void:
	var path := "res://data/darklands.json"
	if not FileAccess.file_exists(path):
		print("SKIP invasion and damage prevention: local catalog is unavailable")
		return
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var game = _game()
	game.configure_overlord(catalog, "captain_ratbeard", "novices")
	var incoming = _dark_creature(game, catalog, "fallen_rat", 3)
	game.dark_lanes[3] = null
	game.players[2].deck = [incoming]
	var existing = game._make_card("evil_eye", 2)
	existing.flags["burn"] = 1
	game.dark_lanes[1] = existing
	game.players[2].burn = 1
	for land in game.players[2].lands:
		land["flipped"] = true
	await game.begin_invasion()
	_ok(game.phase == "main" and game.turn_number == 1 \
		and game.dark_lanes[0] == existing and game.dark_lanes[3] == incoming \
		and existing.damage == 1 and game.players[2].hp == 98 \
		and game.players[0].actions == 2 and game.players[1].actions == 2 \
		and game.players[2].lands.all(func(land): return not land["flipped"]),
		"Invasion restores lands, applies burn, advances, summons and begins joint planning")

	var damage = _game()
	damage.configure_overlord(catalog, "captain_ratbeard", "novices")
	damage.phase = "main"
	var mouse = _dark_creature(damage, catalog, "mr_pisk", 0)
	mouse.flags["ward"] = 2
	await damage.damage_creature(2, 0, 5)
	_ok(mouse.damage == 0 and damage.tokens(mouse, "ward") == 2,
		"Mr. Pisk prevents damage without consuming ward")
	var chameleon = _dark_creature(damage, catalog, "chameleon_temptress", 3)
	await damage.damage_creature(2, 3, 3)
	_ok(chameleon.damage == 0, "Chameleon cannot be damaged in the portal")
	await damage.flip_land(2, 3, true)
	await damage.damage_creature(2, 3, 3)
	_ok(chameleon.damage == 3, "A facedown portal disables Chameleon's portal-specific protection")
	var target = damage._make_card("evil_eye", 2)
	damage.dark_lanes[1] = target
	target.flags["ward"] = 4
	await damage.damage_creature(2, 1, 3)
	await damage.damage_creature(2, 1, 3)
	_ok(target.damage == 2 and damage.tokens(target, "ward") == 0,
		"Ward absorbs incoming damage across multiple sources")


func _curse_game():
	var game = _game()
	game.phase = "main"
	game.dark_overlord_id = "captain_ratbeard"
	game.dark_difficulty = {"threat_hp": 50, "dire_threat_hp": 20, "threat_always_active": false}
	return game


func _test_damage_curses() -> void:
	var catalog := {"army_creatures": [
		{"id": "doom_herald", "name": "Вестник", "attack": 2, "defense": 20, "image": ""},
		{"id": "port_rat_pirate", "name": "Пират", "attack": 11, "defense": 11, "image": ""},
		{"id": "slime_beetle", "name": "Жук", "attack": 5, "defense": 16, "image": ""},
	]}
	var doubled_beetle = _curse_game()
	doubled_beetle.players[0].hand.resize(2)
	doubled_beetle.players[1].hand.resize(2)
	doubled_beetle.dark_damage_curses = ["curse_17"]
	var beetle = _dark_creature(doubled_beetle, catalog, "slime_beetle", 0)
	doubled_beetle.dark_lanes[0] = null
	await doubled_beetle.place_dark_creature(beetle, 0)
	_ok(beetle.damage == 8,
		"Healthy Choice doubles Slime Beetle's self-inflicted enter-play damage")

	var restricted_beetle = _curse_game()
	restricted_beetle.players[0].hand.resize(2)
	restricted_beetle.players[1].hand.resize(2)
	restricted_beetle.dark_damage_curses = ["curse_05"]
	var chooser := Scripted.new()
	restricted_beetle.chooser = chooser
	var protected_beetle = _dark_creature(restricted_beetle, catalog, "slime_beetle", 0)
	restricted_beetle.dark_lanes[0] = null
	await restricted_beetle.place_dark_creature(protected_beetle, 0)
	_ok(protected_beetle.damage == 0 and chooser.asked.is_empty(),
		"Finish the Weak prevents Slime Beetle's self-damage without an irrelevant target choice")

	var pirate_game = _curse_game()
	var pirate = _dark_creature(pirate_game, catalog, "port_rat_pirate", 0)
	pirate_game.players[0].hp = 20
	await pirate_game.damage_player(0, 2, pirate, {"kind": "effect", "p": 2})
	await pirate_game.damage_player(1, 2, pirate, {"kind": "effect", "p": 2})
	pirate.lost_abilities = true
	await pirate_game.damage_player(0, 2, pirate, {"kind": "effect", "p": 2})
	_ok(pirate_game.players[0].hp == 18 and pirate_game.players[1].hp == 23,
		"Port Rat Pirate restricts ability damage as well as combat damage unless it loses its text")

	var weak = _curse_game()
	var weak_source = _dark_creature(weak, catalog, "doom_herald", 0)
	weak.players[0].hp = 20
	await DarkCurses.resolve(weak, "curse_05")
	await weak.damage_player(0, 2, weak_source, {"kind": "effect", "p": 2})
	await weak.damage_player(1, 2, weak_source, {"kind": "effect", "p": 2})
	var first_hp: Array = [weak.players[0].hp, weak.players[1].hp]
	weak.players[0].hp = 25
	weak.players[1].hp = 15
	await weak.damage_player(1, 2, weak_source, {"kind": "effect", "p": 2})
	_ok(first_hp == [18, 25] and weak.players[0].hp == 25 and weak.players[1].hp == 13,
		"Finish the Weak follows the currently weaker hero for creature damage")

	var strong = _curse_game()
	var strong_source = _dark_creature(strong, catalog, "doom_herald", 0)
	var warded = strong._make_card("evil_eye", 0)
	warded.flags["ward"] = 3
	strong.players[0].creatures[0] = warded
	strong.players[0].hp = 18
	await DarkCurses.resolve(strong, "curse_17")
	await strong.damage_creature(0, 0, 2, {"kind": "effect", "p": 2, "card": strong_source})
	var began: bool = await strong.begin_dark_damage_event(strong_source, true)
	var low_allowed: bool = strong.dark_event_allows_attack(0)
	var high_allowed: bool = strong.dark_event_allows_attack(1)
	await strong.damage_player(0, 2, strong_source, {"kind": "combat", "p": 2})
	await strong.damage_player(1, 2, strong_source, {"kind": "combat", "p": 2})
	strong.end_dark_damage_event(strong_source)
	_ok(began and not low_allowed and high_allowed and warded.damage == 1 \
		and strong.tokens(warded, "ward") == 0 \
		and strong.players[0].hp == 18 and strong.players[1].hp == 21,
		"Healthy Choice doubles ability damage before ward and restricts attacks to higher HP")

	await DarkCurses.resolve(strong, "curse_05")
	began = await strong.begin_dark_damage_event(strong_source, true)
	low_allowed = strong.dark_event_allows_attack(0)
	high_allowed = strong.dark_event_allows_attack(1)
	await strong.damage_player(1, 2, strong_source, {"kind": "combat", "p": 2})
	strong.end_dark_damage_event(strong_source)
	await strong.damage_player(0, 2, strong_source, {"kind": "effect", "p": 2})
	_ok(began and not low_allowed and not high_allowed \
		and strong.players[0].hp == 14 and strong.players[1].hp == 21,
		"Both restrictions apply to attacks, while noncombat damage still hits the weaker hero")

	var area = _curse_game()
	var herald = _dark_creature(area, catalog, "doom_herald", 1)
	var first = area._make_card("evil_eye", 0)
	var second = area._make_card("evil_eye", 1)
	var third = area._make_card("evil_eye", 1)
	first.temp_def = 20
	second.temp_def = 20
	third.temp_def = 20
	area.players[0].creatures[0] = first
	area.players[1].creatures[0] = second
	area.players[1].creatures[1] = third
	await DarkCurses.resolve(area, "curse_05")
	await DarkCurses.resolve(area, "curse_17")
	chooser = Scripted.new()
	chooser.answer = "Игрок 2: " + area.players[1].name
	area.chooser = chooser
	await DarkCreatures.enter_land(area, herald, 1)
	_ok(first.damage == 0 and second.damage == 4 and third.damage == 4 and chooser.asked.size() == 1 \
		and area.dark_damage_contexts.is_empty(),
		"A tied multi-target ability chooses one hero once and doubles all its damage")
	await Overlords.signature(area, "three_little_fates", area.dark_difficulty)
	_ok(first.damage == 1 and second.damage == 5 and third.damage == 5,
		"Overlord signature damage is neither restricted nor doubled by creature curses")

	began = await area.begin_dark_damage_event(herald, true)
	var point = area.undo_point(0)
	var copy = area.clone()
	var same_hash: bool = copy.state_hash() == area.state_hash()
	copy.end_dark_damage_event(copy.card(herald.uid))
	area.players[0].hp = 10
	await area.damage_player(1, 1, herald, {"kind": "combat", "p": 2})
	var locked_target: bool = area.players[1].hp == 23
	area.clear_dark_round_curses()
	area.end_dark_damage_event(herald)
	area.undo_to(point)
	_ok(began and locked_target and same_hash and copy.dark_damage_contexts.is_empty() \
		and area.dark_damage_contexts.size() == 1 and area.dark_event_allows_attack(1) \
		and area.dark_damage_curses == ["curse_05", "curse_17"],
		"Cloning and undo preserve independent active damage restrictions and target choices")
	area.end_dark_damage_event(area.card(herald.uid))
	area.clear_dark_round_curses()
	await area.damage_creature(0, 0, 2, {"kind": "effect", "p": 2, "card": area.card(herald.uid)})
	_ok(area.dark_damage_curses.is_empty() and area.players[0].creatures[0].damage == 3,
		"Damage curses expire at round cleanup")

	var signature = _curse_game()
	signature.players[2].hp = 50
	await DarkCurses.resolve(signature, "curse_05")
	await DarkCurses.resolve(signature, "curse_17")
	_ok(signature.players[0].hp == 15 and signature.players[1].hp == 15,
		"Both Threat signatures damage both heroes without creature damage modifiers")


func _test_fight_phase() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/darklands.json"))
	var simultaneous = _curse_game()
	simultaneous.phase = "curse_complete"
	var enemy = _dark_creature(simultaneous, catalog, "slizerantula", 0)
	var first = simultaneous._make_card("evil_eye", 0)
	var second = simultaneous._make_card("evil_eye", 1)
	first.temp_atk = 20
	first.temp_def = 20
	second.temp_atk = 20
	second.temp_def = 20
	simultaneous.players[0].creatures[0] = first
	simultaneous.players[1].creatures[0] = second
	var simultaneous_watcher := FightWatcher.new()
	simultaneous_watcher.game = simultaneous
	simultaneous.animator = simultaneous_watcher
	var second_hand: int = simultaneous.players[1].hand.size()
	var completed: bool = await simultaneous.begin_fight_phase()
	_ok(completed and simultaneous.phase == "fight_complete" and simultaneous.dark_lanes[0] == null \
		and first.damage == 6 and second.damage == 6 \
		and simultaneous.players[2].discard.has(enemy) \
		and simultaneous_watcher.damage_events.filter(func(e): return e["uid"] == enemy.uid).size() == 2,
		"Both heroes and the dark creature deal full simultaneous damage before defeat")
	_ok(simultaneous.players[1].hand.size() == second_hand,
		"Slizerantula does not discard when neither defender is defeated")
	simultaneous.animator = null
	simultaneous_watcher.game = null

	var blocked = _curse_game()
	blocked.phase = "curse_complete"
	var guard = blocked._make_card("evil_eye", 0)
	guard.flooped = true
	guard.exhausted = true
	guard.temp_def = 20
	blocked.players[0].creatures[0] = guard
	var blocked_enemy = _dark_creature(blocked, catalog, "doom_herald", 0)
	await blocked.begin_fight_phase()
	_ok(guard.damage == 3 and blocked_enemy.damage == 0 \
		and blocked.players[0].hp == 25 and blocked.players[1].hp == 22,
		"A flooped creature protects its hero without attacking; an empty spot takes damage")

	var open = _curse_game()
	open.phase = "curse_complete"
	var open_a = open._make_card("evil_eye", 0)
	var open_b = open._make_card("evil_eye", 1)
	open.players[0].creatures[1] = open_a
	open.players[1].creatures[1] = open_b
	var combined: int = open.combat_atk(0, 1, null, 1, true) + open.combat_atk(1, 1, null, 1, true)
	await open.begin_fight_phase()
	_ok(open.players[2].hp == 99 - combined and open_a.exhausted and open_b.exhausted,
		"Both ready heroes attack the overlord on an empty dark land")

	var order = _curse_game()
	order.phase = "curse_complete"
	order.players[2].hp = 1
	order.players[0].hp = 1
	var winner = order._make_card("evil_eye", 0)
	order.players[0].creatures[0] = winner
	_dark_creature(order, catalog, "doom_herald", 1)
	var watcher := FightWatcher.new()
	order.animator = watcher
	await order.begin_fight_phase()
	_ok(order.phase == "over" and order.winner == 0 and order.players[0].hp == 1 \
		and watcher.attacks.size() == 1 and watcher.attacks[0]["lane"] == 0,
		"Moat combat resolves and wins before the later lethal road")

	var sacrifice = _curse_game()
	sacrifice.phase = "curse_complete"
	sacrifice.players[2].hp = 2
	sacrifice.players[1].hp = 1
	var armourdillo = sacrifice._make_card("courageous_armourdillo", 0)
	armourdillo.temp_atk = 20
	armourdillo.temp_def = 20
	sacrifice.players[0].creatures[0] = armourdillo
	_dark_creature(sacrifice, catalog, "doom_herald", 0)
	await sacrifice.begin_fight_phase()
	_ok(sacrifice.phase == "over" and sacrifice.winner == 0 \
		and sacrifice.players[1].hp <= 0 and sacrifice.players[2].hp <= 0,
		"Simultaneous lethal damage and a defeat reaction on one lane award heroes the win")

	var last_hit = _curse_game()
	last_hit.phase = "curse_complete"
	last_hit.players[0].hp = 20
	var early = last_hit._make_card("courageous_armourdillo", 0)
	var last = last_hit._make_card("evil_eye", 1)
	early.temp_atk = 20
	early.temp_def = 20
	last.temp_def = 20
	last_hit.players[0].creatures[0] = early
	last_hit.players[1].creatures[0] = last
	_dark_creature(last_hit, catalog, "doom_herald", 0)
	await last_hit.begin_fight_phase()
	_ok(last_hit.dark_lanes[0] == null and last_hit.players[0].hp == 20 \
		and last_hit.players[2].hp == 99,
		"Only the last creature to deal damage receives defeat credit")

	var zero_hit = _curse_game()
	zero_hit.phase = "curse_complete"
	zero_hit.players[0].hp = 20
	var real_killer = zero_hit._make_card("courageous_armourdillo", 0)
	var zero_attacker = zero_hit._make_card("evil_eye", 1)
	real_killer.temp_atk = 20
	real_killer.temp_def = 20
	zero_attacker.temp_atk = -100
	zero_attacker.temp_def = 20
	zero_hit.players[0].creatures[0] = real_killer
	zero_hit.players[1].creatures[0] = zero_attacker
	_dark_creature(zero_hit, catalog, "doom_herald", 0)
	await zero_hit.begin_fight_phase()
	_ok(zero_hit.dark_lanes[0] == null and zero_hit.players[0].hp == 22 \
		and zero_hit.players[2].hp == 97,
		"A zero-damage attack does not steal defeat credit")

	for loses_ability in [false, true]:
		var mutual = _curse_game()
		mutual.phase = "curse_complete"
		mutual.players[0].hp = 20
		var doomed_killer = mutual._make_card("courageous_armourdillo", 0)
		doomed_killer.temp_atk = 20
		doomed_killer.lost_abilities = loses_ability
		mutual.players[0].creatures[0] = doomed_killer
		doomed_killer.damage = mutual.def_of(0, 0) - 1
		_dark_creature(mutual, catalog, "doom_herald", 0)
		await mutual.begin_fight_phase()
		_ok(mutual.players[0].creatures[0] == null and mutual.dark_lanes[0] == null \
			and mutual.players[0].hp == (20 if loses_ability else 22) \
			and mutual.players[2].hp == (99 if loses_ability else 97),
			"A defeated killer's victory effect respects its abilities at the time of death")

	var frozen = _curse_game()
	frozen.phase = "curse_complete"
	frozen.players[2].lands[0]["frozen"] = true
	_dark_creature(frozen, catalog, "slizerantula", 0)
	await frozen.begin_fight_phase()
	_ok(frozen.players[0].hp == 22 and frozen.players[1].hp == 22 \
		and not frozen.players[2].lands[0]["frozen"],
		"Frozen dark land reduces attack by three and thaws after fighting")
	var idle_frozen = _curse_game()
	idle_frozen.phase = "curse_complete"
	idle_frozen.players[2].lands[0]["frozen"] = true
	var idle = _dark_creature(idle_frozen, catalog, "doom_herald", 0)
	idle.flooped = true
	idle.exhausted = true
	await idle_frozen.begin_fight_phase()
	_ok(idle_frozen.players[2].lands[0]["frozen"] \
		and idle_frozen.players[0].hp == 25 and idle_frozen.players[1].hp == 25,
		"A dark land remains frozen when its creature does not fight")

	var cursed = _curse_game()
	cursed.players[0].hp = 20
	await DarkCurses.resolve(cursed, "curse_17")
	cursed.phase = "curse_complete"
	_dark_creature(cursed, catalog, "doom_herald", 0)
	await cursed.begin_fight_phase()
	_ok(cursed.players[0].hp == 20 and cursed.players[1].hp == 19,
		"Healthy Choice directs doubled dark combat damage to the stronger hero")

	var ward = _curse_game()
	await DarkCurses.resolve(ward, "curse_17")
	ward.phase = "curse_complete"
	_dark_creature(ward, catalog, "doom_herald", 0)
	var warded = ward._make_card("evil_eye", 0)
	warded.exhausted = true
	warded.flooped = true
	warded.flags["ward"] = 2
	warded.temp_def = 20
	ward.players[0].creatures[0] = warded
	await ward.begin_fight_phase()
	_ok(warded.damage == 4 and ward.tokens(warded, "ward") == 0 \
		and ward.players[1].hp == 25,
		"Doubled dark combat damage is applied before a hero creature's ward")

	var taken = _curse_game()
	await DarkCurses.resolve(taken, "curse_17")
	taken.phase = "curse_complete"
	var ordinary_dark = taken._make_card("evil_eye", 2)
	taken.dark_lanes[0] = ordinary_dark
	var ordinary_attack: int = taken.atk_of(2, 0)
	await taken.begin_fight_phase()
	_ok(taken.players[0].hp == 25 - ordinary_attack * 2 and taken.players[1].hp == 25,
		"A regular creature controlled on a dark land obeys dark damage curses")

	var tied = _curse_game()
	await DarkCurses.resolve(tied, "curse_05")
	tied.phase = "curse_complete"
	_dark_creature(tied, catalog, "doom_herald", 0)
	var choice := Scripted.new()
	choice.answer = "Игрок 2: " + tied.players[1].name
	tied.chooser = choice
	await tied.begin_fight_phase()
	_ok(tied.players[0].hp == 25 and tied.players[1].hp == 22 and choice.asked.size() == 1,
		"A tied dark combat attack chooses its single target once")

	var weak_reaction = _curse_game()
	weak_reaction.players[0].hp = 20
	await DarkCurses.resolve(weak_reaction, "curse_05")
	weak_reaction.phase = "curse_complete"
	_dark_creature(weak_reaction, catalog, "doom_herald", 0)
	var lamb = weak_reaction._make_card("lambpire_fanged_fluff", 1)
	lamb.exhausted = true
	lamb.flooped = true
	lamb.damage = 1
	weak_reaction.players[1].creatures[0] = lamb
	await weak_reaction.begin_fight_phase()
	_ok(weak_reaction.players[0].hp == 17 and lamb.damage == 0,
		"Finish the Weak prevents damage, not fighting reactions, against the stronger hero")

	var pirate = _curse_game()
	pirate.phase = "curse_complete"
	pirate.players[0].hp = 15
	_dark_creature(pirate, catalog, "port_rat_pirate", 0)
	await pirate.begin_fight_phase()
	_ok(pirate.players[0].hp == 15 and pirate.players[1].hp == 14,
		"Port Rat Pirate damages only the hero with more HP")

	var opposed = _curse_game()
	opposed.players[0].hp = 15
	await DarkCurses.resolve(opposed, "curse_05")
	opposed.phase = "curse_complete"
	_dark_creature(opposed, catalog, "port_rat_pirate", 0)
	var pirate_defender = opposed._make_card("lambpire_fanged_fluff", 1)
	pirate_defender.exhausted = true
	pirate_defender.flooped = true
	pirate_defender.damage = 1
	opposed.players[1].creatures[0] = pirate_defender
	await opposed.begin_fight_phase()
	_ok(opposed.players[0].hp == 15 and opposed.players[1].hp == 25 and pirate_defender.damage == 0,
		"Conflicting damage restrictions prevent damage but not fighting reactions")

	var chameleon = _curse_game()
	chameleon.phase = "curse_complete"
	_dark_creature(chameleon, catalog, "chameleon_temptress", 3)
	await chameleon.begin_fight_phase()
	var shielded_hp: Array = [chameleon.players[0].hp, chameleon.players[1].hp]
	chameleon.players[2].lands[3]["flipped"] = true
	chameleon.phase = "curse_complete"
	await chameleon.begin_fight_phase()
	_ok(shielded_hp == [25, 25] and chameleon.players[0].hp == 17 \
		and chameleon.players[1].hp == 17,
		"Chameleon cannot deal damage on the face-up portal but can on the facedown portal")

	var horror = _curse_game()
	horror.players[2].hp = 20
	await DarkCurses.resolve(horror, "curse_01")
	horror.phase = "curse_complete"
	_dark_creature(horror, catalog, "slizerantula", 0)
	var doomed = horror._make_card("evil_eye", 0)
	doomed.exhausted = true
	doomed.flooped = true
	horror.players[0].creatures[0] = doomed
	var defense: int = horror.def_of(0, 0)
	var hand_before: int = horror.players[0].hand.size()
	await horror.begin_fight_phase()
	_ok(horror.players[0].creatures[0] == null \
		and horror.players[0].hp == 25 - maxi(0, 9 - defense) \
		and horror.players[0].hand.size() == hand_before - 1 and horror.players[1].hp == 16,
		"Slizerantula defeat and Aura of Horror excess trigger during actual combat")

	var hydra_game = _curse_game()
	hydra_game.phase = "curse_complete"
	_dark_creature(hydra_game, catalog, "gur_equation", 1)
	var near = hydra_game._make_card("evil_eye", 0)
	var far = hydra_game._make_card("evil_eye", 1)
	near.flooped = true
	near.exhausted = true
	near.temp_def = 20
	far.flooped = true
	far.exhausted = true
	far.temp_def = 20
	hydra_game.players[0].creatures[1] = near
	hydra_game.players[1].creatures[2] = far
	await hydra_game.begin_fight_phase()
	_ok(hydra_game.players[0].hp == 24 and hydra_game.players[1].hp == 23 \
		and near.damage == 2 and far.damage == 1,
		"Hydra damages both heroes and all their creatures before normal combat")


func _test_round_cleanup() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/darklands.json"))
	var game = _game()
	game.configure_overlord(catalog, "captain_ratbeard", "novices")
	game.phase = "fight_complete"
	game.turn_number = 1
	game.dark_held_curses = ["curse_04"]
	game.dark_attack_curses = ["curse_07"]
	game.dark_damage_curses = ["curse_05"]
	game.dark_ward_curses = ["curse_09"]
	game.players[2].lands[2]["frozen"] = true
	game.players[1].next_actions = 1
	var creatures := []
	for side in game.HEROES:
		var creature = game._make_card("dualcast_adept", side)
		creature.temp_atk = 3
		creature.flags["ward"] = 2
		creature.lost_abilities = false
		game.players[side].creatures[side] = creature
		game.players[side].turn["played_lands"] = ["corn", "swamp"]
		game.players[side].actions = 1
		creatures.append(creature)
	var before := [game.players[0].hand.size(), game.players[1].hand.size()]
	var finished: bool = await game.finish_dark_round()
	_ok(finished and game.phase == "round_end" \
		and game.players[0].hand.size() == before[0] + 1 \
		and game.players[1].hand.size() == before[1] + 1,
		"Both heroes resolve their end-of-turn abilities before round cleanup")
	_ok(creatures[0].temp_atk == 0 and creatures[1].temp_atk == 0 \
		and game.tokens(creatures[0], "ward") == 0 and game.tokens(creatures[1], "ward") == 0 \
		and game.dark_attack_curses.is_empty() and game.dark_damage_curses.is_empty() \
		and game.dark_ward_curses.is_empty() and game.dark_held_curses == ["curse_04"] \
		and game.players[0].actions == 0 and game.players[1].actions == 0 \
		and game.players[1].next_actions == 1 and game.players[2].lands[2]["frozen"],
		"Round cleanup expires temporary bonuses without removing future effects or unused frost")
	await game.begin_invasion()
	_ok(game.phase == "main" and game.turn_number == 2 and game.players[1].actions == 3 \
		and game.dark_held_curses == ["curse_04"] and game.dark_lanes[3] != null,
		"The next invasion after cleanup starts a new joint planning round")

	var lethal = _game()
	lethal.configure_overlord(catalog, "captain_ratbeard", "novices")
	lethal.phase = "fight_complete"
	lethal.turn_number = 1
	lethal.players[2].hp = 2
	var first = lethal._make_card("dualcast_adept", 0)
	var second = lethal._make_card("dualcast_adept", 0)
	first.flags["phoenix_form"] = 1
	second.flags["phoenix_form"] = 1
	lethal.players[0].creatures[0] = first
	lethal.players[0].creatures[1] = second
	lethal.players[0].buildings[0] = lethal._make_card("creepy_crypt", 0)
	var ally = lethal._make_card("dualcast_adept", 1)
	lethal.players[1].creatures[0] = ally
	lethal.players[1].turn["played_lands"] = ["corn", "swamp"]
	var ally_hand: int = lethal.players[1].hand.size()
	await lethal.finish_dark_round()
	_ok(lethal.phase == "over" and lethal.winner == 0 \
		and lethal.players[0].creatures[1] == second \
		and lethal.players[1].hand.size() == ally_hand,
		"A lethal end-of-turn effect stops remaining cleanup and the next hero's effects")

	var breach = _game()
	breach.configure_overlord(catalog, "captain_ratbeard", "novices")
	breach.phase = "fight_complete"
	breach.turn_number = 1
	breach.dark_lanes[0] = breach._make_card("evil_eye", 2)
	breach.dark_barriers.clear()
	await breach.finish_dark_round()
	var army_size: int = breach.players[2].deck.size()
	await breach.begin_invasion()
	_ok(breach.phase == "over" and breach.winner == 2 and breach.turn_number == 1 \
		and breach.players[2].deck.size() == army_size and breach.dark_lanes[3] == null,
		"A lethal breach during the next invasion stops summoning and planning")


func _test_planning_confirmation() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/darklands.json"))
	var game = _game()
	game.configure_overlord(catalog, "captain_ratbeard", "novices")
	game.phase = "invasion"
	await game.begin_planning()
	game.dark_curses = ["curse_01", "curse_01"]
	var incoming = _dark_creature(game, catalog, "fallen_rat", 0)
	game.dark_lanes[0] = null
	game.players[2].deck = [incoming]
	game.journal = []
	var point = game.undo_point(0)
	await game.run_command(0, {"cmd": "end_turn"})
	var ready_clone = game.clone()
	_ok(game.phase == "main" and game.dark_planning_ready == [true, false] \
		and ready_clone.dark_planning_ready == [true, false] \
		and game.legal_commands(0) == [{"cmd": "cancel_ready"}, {"cmd": "select_hero", "player": 1}] \
		and game.undo_clean(point),
		"One hero can confirm planning without starting curses, and readiness can be undone")
	game.undo_to(point)
	_ok(game.dark_planning_ready == [false, false] and game.journal.is_empty(),
		"Undo restores readiness and its journal")
	var replay = game.clone()
	await game.run_command(0, {"cmd": "end_turn"})
	await game.run_command(0, {"cmd": "cancel_ready"})
	_ok(game.dark_planning_ready == [false, false] and game.legal_commands(0).has({"cmd": "draw"}),
		"A hero can cancel readiness and continue planning")
	await game.run_command(0, {"cmd": "end_turn"})
	await game.run_command(0, {"cmd": "select_hero", "player": 1})
	_ok(game.turn_player == 1 and game.dark_planning_ready == [true, false] \
		and not game.legal_commands(1).has({"cmd": "begin_attack"}),
		"The other hero can keep planning while ordinary battle commands stay unavailable")
	await game.run_command(1, {"cmd": "end_turn"})
	_ok(game.phase == "main" and game.turn_number == 2 \
		and game.dark_planning_ready == [false, false] and game.dark_curse_discard == ["curse_01"] \
		and game.dark_lanes[3] == incoming,
		"Both confirmations advance curse, fight, cleanup and the next invasion")
	await game.run_command(0, {"cmd": "end_turn"})
	await game.run_command(0, {"cmd": "select_hero", "player": 1})
	await game.run_command(1, {"cmd": "end_turn"})
	_ok(game.phase == "main" and game.turn_number == 3 \
		and game.dark_curse_discard == ["curse_01", "curse_01"] \
		and game.dark_lanes[2] == incoming and game.dark_planning_ready == [false, false],
		"Two complete rounds advance and reset readiness independently")
	for step: Dictionary in game.journal:
		await Replay.apply(replay, step)
	_ok(replay.state_hash() == game.state_hash(),
		"Readiness, cancellation, actor changes and round transition replay deterministically")


func _test_curse_effects() -> void:
	var horror = _curse_game()
	horror.players[2].hp = 20
	var dark_attacker = horror._make_card("evil_eye", 2)
	var horror_victim = horror._make_card("evil_eye", 0)
	horror.dark_lanes[0] = dark_attacker
	horror.players[1].creatures[0] = horror_victim
	var horror_base: int = horror.atk_of(2, 0)
	await DarkCurses.resolve(horror, "curse_01")
	var victim_defense: int = horror.def_of(1, 0)
	await horror.damage_creature(1, 0, victim_defense + 3,
		{"kind": "combat", "p": 2, "card": dark_attacker})
	await horror._check_state()
	_ok(horror.players[0].hp == 22 and horror.players[1].hp == 25 \
		and horror.atk_of(2, 0) == horror_base + 3,
		"Aura of Horror boosts attack and deals combat excess to the defeated creature's owner")

	var no_overkill = _curse_game()
	no_overkill.players[2].hp = 50
	var normal_attacker = no_overkill._make_card("evil_eye", 2)
	var normal_victim = no_overkill._make_card("evil_eye", 0)
	no_overkill.dark_lanes[0] = normal_attacker
	no_overkill.players[0].creatures[0] = normal_victim
	await DarkCurses.resolve(no_overkill, "curse_01")
	await no_overkill.damage_creature(0, 0, no_overkill.def_of(0, 0) + 3,
		{"kind": "combat", "p": 2, "card": normal_attacker})
	await no_overkill._check_state()
	_ok(no_overkill.players[0].hp == 25, "Aura of Horror excess damage requires Dire Threat")

	var healing = _curse_game()
	var wounded = healing._make_card("evil_eye", 2)
	healing.dark_lanes[0] = wounded
	wounded.damage = 4
	healing.players[2].hp = 20
	await DarkCurses.resolve(healing, "curse_06")
	_ok(wounded.damage == 1 and healing.players[0].hp == 18 and healing.players[1].hp == 18,
		"Curse of Life heals dark creatures and invokes the Dire Threat signature")

	var eternal = _curse_game()
	var eternal_creature = eternal._make_card("evil_eye", 2)
	eternal.dark_lanes[0] = eternal_creature
	eternal_creature.damage = 6
	eternal.players[2].hp = 50
	await DarkCurses.resolve(eternal, "curse_14")
	await eternal.damage_player(2, 5)
	await eternal.lose_hp(2, 1, "test")
	var protected_copy = eternal.clone()
	protected_copy.clear_dark_round_curses()
	await protected_copy.damage_player(2, 3)
	_ok(eternal_creature.damage == 1 and eternal.players[2].hp == 49 \
		and protected_copy.players[2].hp == 46 and eternal.dark_protection_curses == ["curse_14"],
		"Eternal Life heals, prevents damage but not HP loss, and clones its round protection")

	var revenge = _curse_game()
	var attacker = revenge._make_card("evil_eye", 0)
	attacker.temp_def = 50
	revenge.players[0].creatures[0] = attacker
	await DarkCurses.resolve(revenge, "curse_08")
	await revenge.damage_player(2, 1, attacker, {"kind": "combat", "p": 0})
	revenge.players[2].hp = 50
	await DarkCurses.resolve(revenge, "curse_08")
	await revenge.damage_player(2, 1, attacker, {"kind": "combat", "p": 0})
	var retaliated: int = attacker.damage
	await DarkCurses.resolve(revenge, "curse_04")
	await revenge.damage_player(2, 1, attacker, {"kind": "combat", "p": 0})
	revenge.clear_dark_round_curses()
	await revenge.damage_player(2, 1, attacker, {"kind": "combat", "p": 0})
	_ok(retaliated == 30 and attacker.damage == 30 and revenge.players[2].hp == 48,
		"Curse of Vengeance stacks, tracks Threat, ignores prevented hits and expires")

	var revenge_effect = _curse_game()
	var chest = revenge_effect._make_card("chest_burster", 0)
	chest.temp_def = 20
	revenge_effect.players[0].creatures[0] = chest
	await DarkCurses.resolve(revenge_effect, "curse_08")
	await revenge_effect.run_hook("start_chest_burster", [chest, 0, "creature", 0])
	_ok(revenge_effect.players[2].hp == 96 and chest.damage == 6,
		"Curse of Vengeance identifies creature abilities even without an explicit damage source")

	var cavern = _curse_game()
	cavern.players[2].hp = 50
	var hero_in_portal = cavern._make_card("evil_eye", 0)
	var dark_in_portal = cavern._make_card("evil_eye", 2)
	dark_in_portal.flags["ward"] = 2
	cavern.players[0].creatures[3] = hero_in_portal
	cavern.dark_lanes[3] = dark_in_portal
	await DarkCurses.resolve(cavern, "curse_37")
	await cavern.damage_creature(0, 3, 2)
	await cavern.damage_creature(2, 3, 2)
	var retained_ward: int = cavern.tokens(dark_in_portal, "ward")
	await cavern.flip_land(2, 3, true)
	await cavern.damage_creature(0, 3, 2)
	await cavern.damage_creature(2, 3, 3)
	cavern.clear_dark_round_curses()
	await cavern.flip_land(2, 3, false)
	await cavern.damage_creature(0, 3, 1)
	_ok(hero_in_portal.damage == 3 and dark_in_portal.damage == 1 and retained_ward == 2 \
		and cavern.tokens(dark_in_portal, "atk_tok") == 3,
		"Cavern protects both sides without spending ward, but not on a facedown portal or after cleanup")

	var wards = _curse_game()
	var warded = wards._make_card("evil_eye", 2)
	warded.temp_def = 20
	wards.dark_lanes[0] = warded
	var base_attack: int = wards.atk_of(2, 0)
	await DarkCurses.resolve(wards, "curse_09")
	await DarkCurses.resolve(wards, "curse_10")
	await wards.damage_creature(2, 0, 4)
	var remaining: int = wards.tokens(warded, "ward")
	wards.players[2].hp = 50
	var enhanced: int = wards.tokens(warded, "ward")
	var enhanced_attack: int = wards.atk_of(2, 0)
	await wards.damage_creature(2, 0, 6)
	var newcomer = wards._make_card("evil_eye", 2)
	wards.dark_lanes[1] = newcomer
	_ok(remaining == 1 and enhanced == 4 and enhanced_attack == base_attack + 5 \
		and warded.damage == 2 and wards.tokens(newcomer, "ward") == 8,
		"Ward curses stack, track spent protection and apply to creatures entering later")
	var ward_copy = wards.clone()
	ward_copy.clear_dark_round_curses()
	_ok(ward_copy.tokens(ward_copy.dark_lanes[1], "ward") == 0 \
		and wards.tokens(newcomer, "ward") == 8,
		"Cloned round cleanup removes wards without changing the original game")
	wards.clear_dark_round_curses()
	await DarkCurses.resolve(wards, "curse_09")
	_ok(wards.tokens(warded, "ward") == 3,
		"Spent ward does not carry into a later round")

	var forest_ward = _curse_game()
	var forest_creature = forest_ward._make_card("evil_eye", 2)
	forest_ward.dark_lanes[2] = forest_creature
	await DarkCurses.resolve(forest_ward, "curse_13")
	await forest_ward.damage_creature(2, 2, 2)
	forest_ward.dark_lanes[2] = null
	forest_ward.dark_lanes[1] = forest_creature
	var road_ward: int = forest_ward.tokens(forest_creature, "ward")
	forest_ward.dark_lanes[1] = null
	forest_ward.dark_lanes[2] = forest_creature
	var restored_ward: int = forest_ward.tokens(forest_creature, "ward")
	await forest_ward.flip_land(2, 2, true)
	_ok(road_ward == 0 and restored_ward == 3 and forest_ward.tokens(forest_creature, "ward") == 0,
		"Forest ward follows the face-up land and preserves already spent protection")

	var new_source = _curse_game()
	var shifted = new_source._make_card("evil_eye", 2)
	shifted.temp_def = 10
	new_source.dark_lanes[2] = shifted
	await DarkCurses.resolve(new_source, "curse_13")
	await new_source.damage_creature(2, 2, 5)
	new_source.dark_lanes[2] = null
	new_source.dark_lanes[1] = shifted
	await DarkCurses.resolve(new_source, "curse_09")
	_ok(new_source.tokens(shifted, "ward") == 3,
		"Spending a land-specific ward does not consume ward granted later by another curse")

	var hero_ward = _curse_game()
	var guarded_hero_creature = hero_ward._make_card("evil_eye", 0)
	hero_ward.players[0].creatures[0] = guarded_hero_creature
	guarded_hero_creature.flags["ward"] = 2
	await hero_ward.damage_creature(0, 0, 3)
	_ok(guarded_hero_creature.damage == 1 and hero_ward.tokens(guarded_hero_creature, "ward") == 0,
		"Ward also protects creatures controlled by heroes")

	var bloom = _curse_game()
	bloom.players[2].hp = 20
	var bloom_creature = bloom._make_card("evil_eye", 2)
	bloom.dark_lanes[0] = bloom_creature
	await DarkCurses.resolve(bloom, "curse_22")
	_ok(bloom.players[0].hp == 18 and bloom.players[1].hp == 18 \
		and bloom.tokens(bloom_creature, "ward") == 2,
		"Overlord's Bloom invokes the signature and grants ward under Dire Threat")

	var rush = _curse_game()
	rush.players[2].hp = 50
	rush.dark_enter_effect = func(_card, _lane): pass
	var advancing = rush._make_card("evil_eye", 2)
	var incoming = rush._make_card("evil_eye", 2)
	rush.dark_lanes[1] = advancing
	rush.players[2].deck = [incoming]
	await DarkCurses.resolve(rush, "curse_03")
	_ok(rush.dark_lanes[0] == advancing and rush.dark_lanes[3] == incoming \
		and rush.players[2].deck.is_empty(),
		"Onslaught advances all dark creatures and summons from the army under Threat")

	var blades = _curse_game()
	blades.players[2].hp = 50
	var blade_a = blades._make_card("evil_eye", 2)
	var blade_b = blades._make_card("evil_eye", 2)
	blades.dark_lanes[0] = blade_a
	blades.dark_lanes[1] = blade_b
	await DarkCurses.resolve(blades, "curse_27")
	_ok(blades.tokens(blade_a, "atk_tok") == 3 and blades.tokens(blade_b, "atk_tok") == 3 \
		and blades.players[0].hp == 20 and blades.players[1].hp == 20,
		"Words of Power grants tokens, resolves the signature and adds Threat tokens")

	var moat = _curse_game()
	moat.players[2].hp = 50
	var moat_a = moat._make_card("evil_eye", 0)
	var moat_b = moat._make_card("evil_eye", 1)
	var road = moat._make_card("evil_eye", 1)
	moat.players[0].creatures[0] = moat_a
	moat.players[1].creatures[0] = moat_b
	moat.players[1].creatures[1] = road
	moat.players[2].lands[1]["flipped"] = true
	await DarkCurses.resolve(moat, "curse_18")
	_ok(moat.players[0].creatures[0] == null and moat.players[1].creatures[0] == null \
		and moat.players[1].creatures[1] == road,
		"Moat curse destroys both opposing creatures but ignores a facedown road")

	var twilight = _curse_game()
	twilight.players[2].hp = 50
	var hero_creature = twilight._make_card("evil_eye", 0)
	var dark_creature = twilight._make_card("evil_eye", 2)
	hero_creature.temp_def = 10
	twilight.players[0].creatures[0] = hero_creature
	twilight.dark_lanes[0] = dark_creature
	var building = twilight._make_card("celestial_castle", 0)
	var extra = twilight._make_card("blood_fortress", 0)
	twilight.players[0].buildings[1] = building
	twilight.players[0].extra_buildings[1].append(extra)
	await DarkCurses.resolve(twilight, "curse_20")
	_ok(hero_creature.damage == 2 and dark_creature.damage == 0 \
		and twilight.players[0].buildings[1] == null and twilight.players[0].extra_buildings[1].is_empty() \
		and twilight.players[0].discard.has(building) and twilight.players[0].discard.has(extra),
		"Twilight hits non-dark creatures and destroys all buildings including extras")

	var portal = _curse_game()
	portal.players[2].hp = 50
	var portal_target = portal._make_card("evil_eye", 0)
	portal_target.temp_def = 20
	portal.players[0].creatures[3] = portal_target
	await DarkCurses.resolve(portal, "curse_25")
	portal.players[2].lands[3]["flipped"] = true
	await DarkCurses.resolve(portal, "curse_25")
	_ok(portal_target.damage == 7, "Portal blast uses Threat damage and ignores a facedown portal")

	var tokens = _curse_game()
	var token_target = tokens._make_card("evil_eye", 2)
	tokens.dark_lanes[3] = token_target
	await DarkCurses.resolve(tokens, "curse_26")
	tokens.players[2].hp = 20
	await DarkCurses.resolve(tokens, "curse_26")
	tokens.players[2].lands[3]["flipped"] = true
	await DarkCurses.resolve(tokens, "curse_26")
	_ok(tokens.tokens(token_target, "atk_tok") == 9,
		"Portal Power applies the correct permanent attack counters only while face up")

	var attack = _curse_game()
	var boosted = attack._make_card("evil_eye", 2)
	attack.dark_lanes[0] = boosted
	var base: int = attack.atk_of(2, 0)
	await DarkCurses.resolve(attack, "curse_29")
	await DarkCurses.resolve(attack, "curse_29")
	var ordinary: int = attack.atk_of(2, 0)
	attack.players[2].hp = 20
	var dire: int = attack.atk_of(2, 0)
	var copy = attack.clone()
	copy.dark_attack_curses.pop_back()
	_ok(ordinary == base + 6 and dire == base + 10 \
		and attack.dark_attack_curses.size() == 2 and copy.atk_of(2, 0) == base + 5,
		"Multiple Rock of Rage curses stack, track Dire Threat and clone independently")
	attack.clear_dark_round_curses()
	_ok(attack.atk_of(2, 0) == base, "Round-end curse cleanup removes temporary attack bonuses")

	var winter = _curse_game()
	winter.players[2].hp = 20
	var winter_creature = winter._make_card("evil_eye", 2)
	winter.dark_lanes[0] = winter_creature
	var winter_base: int = winter.atk_of(2, 0)
	await DarkCurses.resolve(winter, "curse_11")
	_ok(winter.atk_of(2, 0) == winter_base + 3 \
		and winter.players[0].lands.filter(func(land): return land["frozen"]).size() == 2 \
		and winter.players[1].lands.filter(func(land): return land["frozen"]).size() == 2,
		"Dead Winter boosts dark creatures and freezes two different lands for each hero")

	var decay = _curse_game()
	decay.players[2].hp = 20
	var first_building = decay._make_card("celestial_castle", 0)
	var second_building = decay._make_card("celestial_castle", 1)
	var spared_first = decay._make_card("blood_fortress", 0)
	var spared_second = decay._make_card("blood_fortress", 1)
	decay.players[0].buildings[0] = first_building
	decay.players[1].buildings[1] = second_building
	decay.players[0].buildings[2] = spared_first
	decay.players[1].buildings[3] = spared_second
	var chooser := Scripted.new()
	chooser.answers = [{"p": 0, "lane": 0, "kind": "building"},
		{"p": 1, "lane": 1, "kind": "building"}]
	decay.chooser = chooser
	await DarkCurses.resolve(decay, "curse_07")
	_ok(decay.players[0].discard.has(first_building) and decay.players[1].discard.has(second_building) \
		and decay.players[0].buildings[2] == spared_first and decay.players[1].buildings[3] == spared_second \
		and chooser.asked.size() == 2 and chooser.asked[0]["player"] == 0 \
		and chooser.asked[1]["player"] == 1 and decay.dark_attack_curses == ["curse_07"],
		"Urban Decay gives each hero their own building choice under Dire Threat")

	var wrath = _curse_game()
	wrath.players[2].hp = 20
	var wrath_creature = wrath._make_card("evil_eye", 2)
	wrath.dark_lanes[0] = wrath_creature
	var wrath_base: int = wrath.atk_of(2, 0)
	await DarkCurses.resolve(wrath, "curse_21")
	_ok(wrath.players[0].hp == 18 and wrath.players[1].hp == 18 \
		and wrath.atk_of(2, 0) == wrath_base + 2,
		"Overlord's Wrath performs the signature and applies its Dire Threat bonus")

	var leader = _curse_game()
	leader.players[2].hp = 20
	leader.dark_enter_effect = func(_card, _lane): pass
	var moving = leader._make_card("evil_eye", 2)
	moving.damage = 4
	leader.dark_lanes[2] = moving
	var leader_choice := Scripted.new()
	leader_choice.answer = {"p": 2, "lane": 3, "row": "creature"}
	leader.chooser = leader_choice
	await DarkCurses.resolve(leader, "curse_23")
	_ok(leader.dark_lanes[3] == moving and moving.damage == 1 \
		and leader.tokens(moving, "atk_tok") == 3,
		"Pack Leader moves to a chosen empty land, heals and grants attack counters")

	var shadow_step = _curse_game()
	shadow_step.players[2].hp = 20
	var stepping = shadow_step._make_card("evil_eye", 2)
	shadow_step.dark_lanes[1] = stepping
	for i in 2:
		var shadow = DarkCard.new(shadow_step._next_uid, {"id": "shadow", "name": "Теневой",
			"attack": 1, "defense": 1, "image": ""}, 2)
		shadow_step._cards[shadow.uid] = shadow
		shadow_step._next_uid += 1
		shadow_step.darklings.append(shadow)
	var shadow_choice := Scripted.new()
	shadow_choice.answers = [{"p": 2, "lane": 3, "row": "creature"},
		{"p": 2, "lane": 3}, {"p": 2, "lane": 2, "row": "creature"}]
	shadow_step.chooser = shadow_choice
	var shadow_success: bool = await DarkCurses.resolve(shadow_step, "curse_30")
	_ok(shadow_success and shadow_step.dark_lanes[2] == stepping \
		and shadow_step.dark_lanes[1].dark_id == "shadow" \
		and shadow_step.dark_lanes[3].dark_id == "shadow" and shadow_step.darklings.is_empty(),
		"Shadow Step moves to chosen empty lands and summons on each vacated land under Dire Threat")

	var blocked_move = _curse_game()
	blocked_move.players[2].hp = 20
	for lane in blocked_move.LANES:
		blocked_move.dark_lanes[lane] = blocked_move._make_card("evil_eye", 2)
	var blocked_creature = blocked_move.dark_lanes[0]
	blocked_creature.damage = 4
	var blocked_success: bool = await DarkCurses.resolve(blocked_move, "curse_23")
	_ok(blocked_success and blocked_move.dark_lanes[0] == blocked_creature \
		and blocked_creature.damage == 4 and blocked_move.tokens(blocked_creature, "atk_tok") == 0,
		"Pack Leader has no movement target when all dark lands are occupied")

	var shortcut = _curse_game()
	shortcut.players[2].hp = 50
	var portal_dark = shortcut._make_card("evil_eye", 2)
	var road_hero = shortcut._make_card("evil_eye", 0)
	shortcut.dark_lanes[3] = portal_dark
	shortcut.players[0].creatures[1] = road_hero
	await DarkCurses.resolve(shortcut, "curse_31")
	_ok(shortcut.dark_lanes[1] == portal_dark and shortcut.dark_lanes[3] == null \
		and shortcut.players[0].discard.has(road_hero),
		"Shortcut moves into an empty dark road despite heroes there and destroys them under Threat")
	var flipped_shortcut = _curse_game()
	flipped_shortcut.players[2].hp = 50
	var held_in_portal = flipped_shortcut._make_card("evil_eye", 2)
	var road_victim = flipped_shortcut._make_card("evil_eye", 1)
	flipped_shortcut.dark_lanes[3] = held_in_portal
	flipped_shortcut.players[1].creatures[1] = road_victim
	flipped_shortcut.players[2].lands[3]["flipped"] = true
	await DarkCurses.resolve(flipped_shortcut, "curse_31")
	_ok(flipped_shortcut.dark_lanes[3] == held_in_portal and flipped_shortcut.dark_lanes[1] == null \
		and flipped_shortcut.players[1].discard.has(road_victim),
		"Shortcut ignores its facedown portal but still resolves the face-up road effect")

	for left in [true, false]:
		var frost_edge = _curse_game()
		frost_edge.players[2].hp = 50
		var creatures := []
		for side in frost_edge.HEROES:
			var pair := []
			for lane in [1, 2]:
				var creature = frost_edge._make_card("evil_eye", side)
				creature.temp_def = 20
				frost_edge.players[side].creatures[lane] = creature
				pair.append(creature)
			creatures.append(pair)
		await DarkCurses.resolve(frost_edge, "curse_32" if left else "curse_33")
		var first_index := 1 if left else 0
		var second_index := 0 if left else 1
		var first_edge := 3 if left else 0
		var second_edge := 0 if left else 3
		_ok(creatures[0][first_index].damage == 8 and creatures[0][1 - first_index].damage == 0 \
			and creatures[1][second_index].damage == 8 and creatures[1][1 - second_index].damage == 0 \
			and frost_edge.players[0].lands[first_edge]["frozen"] \
			and frost_edge.players[1].lands[second_edge]["frozen"],
			"Edge frost targets each player's outermost creature and opposite-perspective edge land")

	var transform = _curse_game()
	transform.players[2].hp = 20
	var wounded_dark = transform._make_card("evil_eye", 2)
	var tied_dark = transform._make_card("evil_eye", 2)
	wounded_dark.damage = 2
	tied_dark.damage = 2
	transform.dark_lanes[0] = wounded_dark
	transform.dark_lanes[1] = tied_dark
	var replacement = DarkCard.new(transform._next_uid, {"id": "frost_fly", "name": "Морозная муха",
		"attack": 1, "defense": 5, "image": ""}, 2)
	transform._cards[replacement.uid] = replacement
	transform._next_uid += 1
	transform.players[2].deck = [replacement]
	var transform_choice := Scripted.new()
	transform_choice.answer = {"p": 2, "lane": 1}
	transform.chooser = transform_choice
	var transform_success: bool = await DarkCurses.resolve(transform, "curse_24")
	_ok(transform_success and transform.dark_lanes[0] == wounded_dark \
		and transform.dark_lanes[1] == replacement and transform.players[2].discard.has(tied_dark) \
		and transform.players[0].lands[1]["frozen"] and transform.players[1].lands[1]["frozen"] \
		and transform.players[0].hp == 18 and transform.players[1].hp == 18,
		"Time to Transform replaces a chosen most-damaged creature, resolves entry and the signature")

	var occupied_transform = _curse_game()
	occupied_transform.players[2].hp = 20
	var duet = DarkCard.new(occupied_transform._next_uid, {"id": "devils_duet", "name": "Дуэт",
		"attack": 1, "defense": 5, "image": ""}, 2)
	occupied_transform._cards[duet.uid] = duet
	occupied_transform._next_uid += 1
	occupied_transform.dark_lanes[1] = duet
	var duet_shadow = DarkCard.new(occupied_transform._next_uid, {"id": "shadow", "name": "Теневой",
		"attack": 1, "defense": 1, "image": ""}, 2)
	occupied_transform._cards[duet_shadow.uid] = duet_shadow
	occupied_transform._next_uid += 1
	occupied_transform.darklings.append(duet_shadow)
	var unplayed = occupied_transform._make_card("evil_eye", 2)
	occupied_transform.players[2].deck = [unplayed]
	var occupied_success: bool = await DarkCurses.resolve(occupied_transform, "curse_24")
	_ok(occupied_success and occupied_transform.dark_lanes[1] == duet_shadow \
		and occupied_transform.players[2].deck == [unplayed] \
		and occupied_transform.players[0].hp == 18 and occupied_transform.players[1].hp == 18,
		"Time to Transform skips an occupied destination but still resolves the signature")

	var largest_attack = _curse_game()
	largest_attack.players[2].hp = 50
	var tied_a = largest_attack._make_card("evil_eye", 0)
	var tied_b = largest_attack._make_card("evil_eye", 1)
	largest_attack.players[0].creatures[0] = tied_a
	largest_attack.players[1].creatures[0] = tied_b
	var largest_choice := Scripted.new()
	largest_choice.answer = {"p": 1, "lane": 0}
	largest_attack.chooser = largest_choice
	var attack_value: int = largest_attack.atk_of(1, 0)
	await DarkCurses.resolve(largest_attack, "curse_35")
	_ok(largest_attack.players[0].creatures[0] == tied_a and largest_attack.players[1].discard.has(tied_b) \
		and largest_attack.players[1].hp == 25 - attack_value,
		"Largest attack curse lets the heroes break ties and damages the destroyed card's owner")

	var largest_defense = _curse_game()
	largest_defense.players[2].hp = 20
	var defender = largest_defense._make_card("evil_eye", 0)
	largest_defense.players[0].creatures[0] = defender
	var defense_value: int = largest_defense.def_of(0, 0)
	await DarkCurses.resolve(largest_defense, "curse_36")
	_ok(largest_defense.players[0].discard.has(defender) \
		and largest_defense.players[2].hp == 20 + defense_value,
		"Largest defense curse heals the overlord by the defeated creature's defense")

	var weakest = _curse_game()
	weakest.players[2].hp = 20
	var weak_a = weakest._make_card("evil_eye", 0)
	var weak_tie = weakest._make_card("evil_eye", 0)
	var weak_b = weakest._make_card("evil_eye", 1)
	var strong = weakest._make_card("field_stalker", 0)
	strong.perm_atk = 10
	weakest.players[0].creatures[0] = weak_a
	weakest.players[0].creatures[1] = strong
	weakest.players[0].creatures[2] = weak_tie
	weakest.players[1].creatures[2] = weak_b
	var weakest_choice := Scripted.new()
	weakest_choice.answer = {"p": 0, "lane": 2}
	weakest.chooser = weakest_choice
	await DarkCurses.resolve(weakest, "curse_34")
	_ok(weakest.players[0].discard.has(weak_tie) and weakest.players[1].discard.has(weak_b) \
		and weakest.players[0].creatures[0] == weak_a and weakest.players[0].creatures[1] == strong \
		and weakest.players[0].hp == 24 and weakest.players[1].hp == 24,
		"Survival of the Fittest lets heroes break ties and counts the new discards")

	var decisions = _curse_game()
	decisions.players[2].hp = 50
	var damaged_first = decisions._make_card("evil_eye", 0)
	var damaged_tie = decisions._make_card("evil_eye", 1)
	var less_damaged = decisions._make_card("evil_eye", 0)
	damaged_first.damage = 2
	damaged_tie.damage = 2
	less_damaged.damage = 1
	decisions.players[0].creatures[0] = damaged_first
	decisions.players[1].creatures[1] = damaged_tie
	decisions.players[0].creatures[2] = less_damaged
	var decisions_choice := Scripted.new()
	decisions_choice.answers = [{"p": 1, "lane": 1}, {"p": 0, "lane": 0}]
	decisions.chooser = decisions_choice
	var decisions_success: bool = await DarkCurses.resolve(decisions, "curse_16")
	_ok(decisions_success and decisions.players[1].discard.has(damaged_tie) \
		and decisions.players[0].discard.has(damaged_first) \
		and decisions.players[0].creatures[2] == less_damaged,
		"Fatal Decisions destroys the two most damaged opposing creatures under Threat")

	var unwounded = _curse_game()
	var lone_creature = unwounded._make_card("evil_eye", 0)
	unwounded.players[0].creatures[0] = lone_creature
	var unwounded_success: bool = await DarkCurses.resolve(unwounded, "curse_16")
	_ok(unwounded_success and unwounded.players[0].discard.has(lone_creature),
		"Fatal Decisions can destroy an undamaged creature if none have damage")

	var rebirth = _curse_game()
	rebirth.players[2].hp = 20
	for lane in rebirth.LANES:
		var victim = rebirth._make_card("evil_eye", lane % 2)
		rebirth.players[lane % 2].creatures[lane] = victim
		await rebirth.destroy_creature(lane % 2, lane)
	rebirth.players[2].lands[2]["flipped"] = true
	var blocker = rebirth._make_card("evil_eye", 2)
	rebirth.dark_lanes[3] = blocker
	var reborn = DarkCard.new(rebirth._next_uid, {"id": "shadow", "name": "Теневой",
		"attack": 1, "defense": 1, "image": ""}, 2)
	rebirth._cards[reborn.uid] = reborn
	rebirth._next_uid += 1
	rebirth.darklings.append(reborn)
	var rebirth_copy = rebirth.clone()
	var rebirth_success: bool = await DarkCurses.resolve(rebirth, "curse_39")
	_ok(rebirth_success and rebirth.dark_lanes[1] == reborn and rebirth.dark_lanes[3] == blocker \
		and rebirth.dark_lanes[0] == null and rebirth.dark_lanes[2] == null \
		and rebirth.players[0].hp == 18 and rebirth.players[1].hp == 18 \
		and rebirth_copy.dark_destroyed_lanes == [0, 1, 2, 3],
		"Vile Rebirth uses a destroyed creature's eligible land and invokes the Dire Threat signature")

	var rebirth_choice = _curse_game()
	for lane in [1, 2]:
		rebirth_choice.players[0].creatures[lane] = rebirth_choice._make_card("evil_eye", 0)
		await rebirth_choice.destroy_creature(0, lane)
	var choice_shadow = DarkCard.new(rebirth_choice._next_uid, {"id": "shadow", "name": "Теневой",
		"attack": 1, "defense": 1, "image": ""}, 2)
	rebirth_choice._cards[choice_shadow.uid] = choice_shadow
	rebirth_choice._next_uid += 1
	rebirth_choice.darklings.append(choice_shadow)
	var choose_rebirth := Scripted.new()
	choose_rebirth.answer = {"p": 2, "lane": 2, "row": "creature"}
	rebirth_choice.chooser = choose_rebirth
	await DarkCurses.resolve(rebirth_choice, "curse_39")
	_ok(rebirth_choice.dark_lanes[2] == choice_shadow and rebirth_choice.dark_lanes[1] == null,
		"Heroes choose among lands where creatures were destroyed")

	var round_history = _curse_game()
	round_history.players[0].creatures[1] = round_history._make_card("evil_eye", 0)
	await round_history._put_creature(0, round_history._make_card("evil_eye", 0), 1)
	round_history.players[0].creatures[2] = round_history._make_card("evil_eye", 0)
	await round_history.destroy_creature(0, 2)
	var history_point: Dictionary = round_history.undo_point(0)
	round_history.dark_destroyed_lanes.clear()
	round_history.undo_to(history_point)
	var history_restored: bool = round_history.dark_destroyed_lanes == [2]
	round_history.dark_enter_effect = Callable(round_history, "_dark_card_enter_land")
	round_history.phase = "round_end"
	await round_history.begin_invasion()
	_ok(history_restored and round_history.phase == "main" and round_history.dark_destroyed_lanes.is_empty(),
		"Destroyed-land history excludes replacements, survives undo and resets at the next invasion")

	var fireball = _curse_game()
	fireball.players[2].hp = 20
	var fire_target = fireball._make_card("evil_eye", 0)
	fire_target.temp_def = 10
	var unexposed = fireball._make_card("evil_eye", 0)
	fireball.players[0].creatures[0] = fire_target
	fireball.players[0].creatures[1] = unexposed
	var opposite_building = fireball._make_card("celestial_castle", 1)
	fireball.players[1].buildings[0] = opposite_building
	await DarkCurses.resolve(fireball, "curse_40")
	_ok(fire_target.damage == 5 and unexposed.damage == 0 \
		and fireball.players[1].discard.has(opposite_building),
		"Fireball sees a teammate's building in the shared lane and then destroys it")

	var deck = _curse_game()
	deck.phase = "curse"
	deck.dark_curses = ["curse_25", "curse_29", "curse_29"]
	var revealed: bool = await deck.resolve_next_curse()
	_ok(revealed and deck.dark_curses == ["curse_25", "curse_29"] \
		and deck.dark_curse_discard == ["curse_29"] and deck.dark_attack_curses == ["curse_29"] \
		and deck.dark_curse_stack.is_empty(),
		"Resolving a curse removes exactly one physical copy and puts it in the discard")


func _test_curse_phase() -> void:
	var road = _curse_game()
	road.players[0].creatures[1] = road._make_card("evil_eye", 0)
	var road_shadow = DarkCard.new(road._next_uid, {"id": "shadow", "name": "Теневой",
		"attack": 1, "defense": 1, "image": ""}, 2)
	road._cards[road_shadow.uid] = road_shadow
	road._next_uid += 1
	road.darklings.append(road_shadow)
	road.dark_curses = ["curse_28"]
	var road_success: bool = await road.begin_curse_phase()
	_ok(road_success and road.dark_lanes[1] == road_shadow and road.players[0].creatures[1] != null,
		"Road Rage summons on an empty dark road even when a hero has a creature there")

	var dire_road = _curse_game()
	dire_road.players[2].hp = 20
	var road_army = dire_road._make_card("evil_eye", 2)
	dire_road.players[2].deck = [road_army]
	dire_road.dark_curses = ["curse_28"]
	var dire_road_success: bool = await dire_road.begin_curse_phase()
	_ok(dire_road_success and dire_road.dark_lanes[1] == road_army \
		and dire_road.players[2].deck.is_empty(),
		"Road Rage summons the army instead of a Darkling under Dire Threat")

	var occupied_road = _curse_game()
	occupied_road.dark_lanes[1] = occupied_road._make_card("evil_eye", 2)
	occupied_road.dark_curses = ["curse_29", "curse_28"]
	var occupied_road_success: bool = await occupied_road.begin_curse_phase()
	_ok(occupied_road_success and occupied_road.dark_curse_discard == ["curse_29", "curse_28"],
		"Road Rage reveals another curse if the dark road is occupied")
	var flipped_road = _curse_game()
	flipped_road.dark_lanes[1] = flipped_road._make_card("evil_eye", 2)
	flipped_road.players[2].lands[1]["flipped"] = true
	flipped_road.dark_curses = ["curse_29", "curse_28"]
	var flipped_road_success: bool = await flipped_road.begin_curse_phase()
	_ok(flipped_road_success and flipped_road.dark_curses == ["curse_29"] \
		and flipped_road.dark_curse_discard == ["curse_28"],
		"Road Rage ignores an occupied facedown road without revealing another curse")

	var nested = _curse_game()
	nested.players[2].hp = 50
	var road_target = nested._make_card("evil_eye", 0)
	nested.players[0].creatures[1] = road_target
	nested.dark_curses = ["curse_29", "curse_38", "curse_38"]
	var success: bool = await nested.begin_curse_phase()
	_ok(success and nested.phase == "curse_complete" and nested.dark_curse_stack.is_empty() \
		and nested.dark_curse_discard == ["curse_29", "curse_38", "curse_38"] \
		and nested.players[0].discard.has(road_target) and nested.dark_attack_curses == ["curse_29"],
		"Nested additional curses resolve fully before their parent cards enter the discard")

	var extras = _curse_game()
	extras.dark_overlord_id = "three_little_fates"
	extras.players[2].hp = 20
	var cats = DarkCard.new(extras._next_uid, {"id": "black_cats", "name": "Коты",
		"attack": 2, "defense": 11, "image": ""}, 2)
	extras._cards[cats.uid] = cats
	extras._next_uid += 1
	extras.dark_lanes[0] = cats
	extras.dark_curses = ["curse_29", "curse_29", "curse_29", "curse_29"]
	var extras_success: bool = await extras.begin_curse_phase()
	_ok(extras_success and extras.phase == "curse_complete" \
		and extras.dark_curse_discard.size() == 3 and extras.dark_curses.size() == 1 \
		and extras.dark_curse_reveals_remaining == 0,
		"Dire Threat Fates and Black Cats each add one curse to the phase")

	var brain = _curse_game()
	brain.players[2].hp = 50
	brain.players[0].hand.resize(2)
	brain.players[1].hand.clear()
	var discarded_cards: Array = brain.players[0].hand.duplicate()
	var brain_chooser := Scripted.new()
	brain_chooser.answers = ["Сбросить 2 карты", discarded_cards[0].uid]
	brain.chooser = brain_chooser
	brain.dark_curses = ["curse_29", "curse_02"]
	var brain_success: bool = await brain.begin_curse_phase()
	_ok(brain_success and brain.players[0].discard.has(discarded_cards[0]) \
		and brain.players[0].discard.has(discarded_cards[1]) \
		and brain.players[0].hp == 20 and brain.players[1].hp == 20 \
		and brain.dark_curse_discard == ["curse_29", "curse_02"],
		"Brain Drain lets one hero discard while the other reveals a curse, then applies Threat damage")

	var ordered_brain = _curse_game()
	ordered_brain.players[0].hand.resize(2)
	ordered_brain.players[1].hand.resize(2)
	var order_chooser := BrainOrderChooser.new()
	order_chooser.game = ordered_brain
	ordered_brain.chooser = order_chooser
	ordered_brain.dark_curses = ["curse_29", "curse_02"]
	var ordered_success: bool = await ordered_brain.begin_curse_phase()
	_ok(ordered_success and order_chooser.second_choice_before_reveal \
		and ordered_brain.players[1].hand.is_empty() \
		and ordered_brain.dark_curse_discard == ["curse_29", "curse_02"],
		"Brain Drain resolves both heroes' discard choices before revealing extra curses")
	order_chooser.game = null

	var bargain = _curse_game()
	bargain.players[2].hp = 50
	var darkling = DarkCard.new(bargain._next_uid, {"id": "shadow", "name": "Теневой",
		"attack": 1, "defense": 1, "image": ""}, 2)
	bargain._cards[darkling.uid] = darkling
	bargain._next_uid += 1
	bargain.darklings.append(darkling)
	var bargain_chooser := Scripted.new()
	bargain_chooser.answers = ["Раскрыть Проклятие", "Коронный приём",
		{"p": 2, "lane": 0, "row": "creature"}]
	bargain.chooser = bargain_chooser
	bargain.dark_curses = ["curse_29", "curse_12"]
	var bargain_success: bool = await bargain.begin_curse_phase()
	_ok(bargain_success and bargain.dark_curse_discard == ["curse_29", "curse_12"] \
		and bargain.players[0].hp == 20 and bargain.players[1].hp == 20 \
		and bargain.dark_lanes[0] == darkling and bargain.darklings.is_empty(),
		"Devil's Bargain resolves each hero's choice in order and summons a Darkling under Threat")

	var amplify = _curse_game()
	amplify.players[2].hp = 50
	amplify.dark_curses = ["curse_29", "curse_29", "curse_29", "curse_04"]
	var first_round: bool = await amplify.begin_curse_phase()
	await amplify.damage_player(2, 4)
	var held_copy = amplify.clone()
	amplify.clear_dark_round_curses()
	amplify.phase = "main"
	var next_round: bool = await amplify.begin_curse_phase()
	_ok(first_round and next_round and amplify.players[2].hp == 50 \
		and held_copy.dark_held_curses == ["curse_04"] and held_copy.dark_curse_discard.is_empty() \
		and amplify.dark_curse_discard == ["curse_29", "curse_29", "curse_29", "curse_04"] \
		and amplify.dark_held_curses.is_empty() and amplify.dark_due_curses.is_empty(),
		"Amplify prevents Threat damage and remains aside until three curses resolve next round")

	var threshold = _curse_game()
	threshold.players[2].hp = 54
	threshold.dark_curses = ["curse_04"]
	await threshold.begin_curse_phase()
	await threshold.damage_player(2, 4)
	await threshold.damage_player(2, 3)
	threshold.clear_dark_round_curses()
	await threshold.damage_player(2, 3)
	_ok(threshold.players[2].hp == 47,
		"Amplify only prevents damage while Threat is active and expires after cleanup")

	var magic = _curse_game()
	magic.players[2].hp = 20
	var magic_creature = magic._make_card("evil_eye", 2)
	magic.dark_lanes[0] = magic_creature
	var magic_base: int = magic.atk_of(2, 0)
	magic.dark_curse_discard = ["curse_09", "curse_29"]
	magic.dark_curses = ["curse_19"]
	var magic_success: bool = await magic.begin_curse_phase()
	_ok(magic_success and magic.dark_curse_discard.size() == 3 \
		and magic.dark_curse_discard.has("curse_09") and magic.dark_curse_discard.has("curse_29") \
		and magic.dark_curse_discard.back() == "curse_19" \
		and magic.dark_curse_stack.is_empty() and magic.dark_curse_replay_stack.is_empty() \
		and magic.tokens(magic_creature, "ward") == 5 and magic.atk_of(2, 0) == magic_base + 5,
		"Lost Magic replays two distinct discarded curses and discards itself afterwards")

	var empty_magic = _curse_game()
	empty_magic.dark_curses = ["curse_19"]
	var empty_success: bool = await empty_magic.begin_curse_phase()
	_ok(empty_success and empty_magic.dark_curse_discard == ["curse_19"],
		"Lost Magic with an empty discard simply resolves without a target")

	var nested_magic = _curse_game()
	nested_magic.players[2].hp = 50
	nested_magic.dark_curse_discard = ["curse_38"]
	nested_magic.dark_curses = ["curse_29", "curse_19"]
	var nested_magic_success: bool = await nested_magic.begin_curse_phase()
	_ok(nested_magic_success and nested_magic.dark_curse_discard == ["curse_29", "curse_38", "curse_19"] \
		and nested_magic.dark_curse_replay_stack.is_empty(),
		"Replayed curses resolve additional reveals before returning to the discard")

	var held_magic = _curse_game()
	held_magic.dark_curse_discard = ["curse_04"]
	held_magic.dark_curses = ["curse_19"]
	var held_magic_success: bool = await held_magic.begin_curse_phase()
	_ok(held_magic_success and held_magic.dark_curse_discard == ["curse_19"] \
		and held_magic.dark_held_curses == ["curse_04"],
		"Replaying Amplify moves it aside as a next-round reminder")

	var partial = _curse_game()
	partial.phase = "curse"
	partial.dark_curse_stack = ["curse_19", "curse_38"]
	partial.dark_curse_replay_stack = [["curse_29", "curse_04"]]
	partial.dark_due_curses = ["curse_04"]
	partial.dark_held_curses = ["curse_04"]
	partial.dark_curse_reveals_remaining = 2
	var point: Dictionary = partial.undo_point(0)
	var partial_copy = partial.clone()
	partial.dark_curse_replay_stack[0].pop_back()
	partial.dark_due_curses.clear()
	partial.dark_held_curses.clear()
	partial.dark_curse_stack.clear()
	partial.dark_curse_reveals_remaining = 0
	partial.undo_to(point)
	_ok(partial.dark_curse_stack == ["curse_19", "curse_38"] \
		and partial.dark_curse_replay_stack == [["curse_29", "curse_04"]] \
		and partial.dark_due_curses == ["curse_04"] and partial.dark_held_curses == ["curse_04"] \
		and partial.dark_curse_reveals_remaining == 2 \
		and partial.state_hash() == partial_copy.state_hash(),
		"Clone and undo preserve independent nested curse and reminder state")

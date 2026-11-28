extends SceneTree
## Headless checks for DarkLands Threat and Dire Threat activation.

const Rules = preload("res://scripts/darklands/darklands_rules.gd")
const Setup = preload("res://scripts/darklands/darklands_setup.gd")
const CreatureEffects = preload("res://scripts/darklands/darklands_creature_effects.gd")
const Combat = preload("res://scripts/darklands/darklands_combat.gd")
const DATA_PATH := "res://data/darklands.json"

var failures := 0
var checks := 0


func _init() -> void:
	_test_threshold_boundaries()
	_test_dire_implies_threat()
	_test_mythic_threat()
	_test_effect_stacking_and_replacement()
	_test_creature_attack_bonuses()
	_test_simultaneous_combat()
	if FileAccess.file_exists(DATA_PATH):
		_test_army_factions()
		_test_deck_setup()
		_test_conditional_curse_variants()
	else:
		print("SKIP DarkLands catalog tests: local data/darklands.json is not available")
	print("DarkLands rules tests: %d checks, %d failed" % [checks, failures])
	quit(1 if failures > 0 else 0)


func _ok(condition: bool, message: String) -> void:
	checks += 1
	if condition:
		print("ok   ", message)
	else:
		failures += 1
		printerr("FAIL ", message)


func _test_threshold_boundaries() -> void:
	var novice := {
		"threat_hp": 50,
		"dire_threat_hp": 20,
		"threat_always_active": false,
	}
	_ok(not Rules.threat_state(novice, 51)["threat"], "Threat is off above its threshold")
	_ok(Rules.threat_state(novice, 50)["threat"], "Threat activates at its threshold")
	_ok(Rules.threat_state(novice, 21)["threat"] and not Rules.threat_state(novice, 21)["dire_threat"],
		"ordinary Threat remains active between thresholds")
	_ok(Rules.threat_state(novice, 20)["dire_threat"], "Dire Threat activates at its threshold")
	_ok(Rules.threat_state(novice, 19)["dire_threat"], "Dire Threat remains active below its threshold")


func _test_dire_implies_threat() -> void:
	var difficulty := {
		"threat_hp": 60,
		"dire_threat_hp": 30,
		"threat_always_active": false,
	}
	var state := Rules.threat_state(difficulty, 30)
	_ok(state["threat"] and state["dire_threat"], "Dire Threat also enables ordinary Threat")


func _test_mythic_threat() -> void:
	var mythic := {
		"threat_hp": null,
		"dire_threat_hp": 75,
		"threat_always_active": true,
	}
	var above_dire := Rules.threat_state(mythic, 99)
	var at_dire := Rules.threat_state(mythic, 75)
	_ok(above_dire["threat"] and not above_dire["dire_threat"],
		"Mythic Threat is always active before Dire Threat")
	_ok(at_dire["threat"] and at_dire["dire_threat"], "Mythic Dire Threat activates at 75 HP")


func _test_effect_stacking_and_replacement() -> void:
	var effects := [
		{"id": "base", "condition": "always", "exclusive_group": "power"},
		{"id": "threat", "condition": "threat", "exclusive_group": "power"},
		{"id": "dire", "condition": "dire_threat", "exclusive_group": "power"},
		{"id": "extra", "condition": "dire_threat"},
	]
	var state := Rules.threat_state({
		"threat_hp": 50,
		"dire_threat_hp": 20,
		"threat_always_active": false,
	}, 20)
	var active := Rules.active_effects(effects, state)
	_ok(active.size() == 2 and active[0]["id"] == "dire" and active[1]["id"] == "extra",
		"Dire variant replaces lower variants while ungrouped effects stack")


func _test_creature_attack_bonuses() -> void:
	var difficulty := {"threat_hp": 50, "dire_threat_hp": 20, "threat_always_active": false}
	var none := Rules.threat_state(difficulty, 51)
	var threat := Rules.threat_state(difficulty, 50)
	var dire := Rules.threat_state(difficulty, 20)
	_ok(CreatureEffects.attack_bonus("cannon_fodder", none, 0, [], 0) == 0 \
		and CreatureEffects.attack_bonus("cannon_fodder", threat, 0, [], 0) == 2 \
		and CreatureEffects.attack_bonus("gur_equation", dire, 0, [], 0) == 1,
		"Ordinary Threat attack bonuses apply at the threshold and under Dire Threat")
	_ok(CreatureEffects.attack_bonus("slime_mantis", threat, 0, [], 0) == 0 \
		and CreatureEffects.attack_bonus("slime_mantis", dire, 0, [], 0) == 4 \
		and CreatureEffects.attack_bonus("armored_rider", dire, 0, [], 0) == 8,
		"Dire Threat attack bonuses only apply at Dire Threat")
	_ok(CreatureEffects.attack_bonus("fallen_rat", none, 3, [], 0) == 3 \
		and CreatureEffects.attack_bonus("fallen_rat", threat, 3, [], 0) == 3 \
		and CreatureEffects.attack_bonus("fallen_rat", dire, 3, [], 0) == 6,
		"Dire Threat replaces the rat's damage-based bonus rather than stacking")
	_ok(CreatureEffects.attack_bonus("slime_swarm", none, 0, [3, 4], 0) == 5 \
		and CreatureEffects.attack_bonus("slime_swarm", none, 0, [0, 3], 0) == 10 \
		and CreatureEffects.attack_bonus("slime_swarm", none, 0, [4, 5], 0) == 0,
		"Slime swarm counts each opponent with at most three cards")
	_ok(CreatureEffects.attack_bonus("curseinator", none, 0, [], 0) == 0 \
		and CreatureEffects.attack_bonus("curseinator", none, 0, [], 4) == 4,
		"Curseinator counts curses currently in the overlord discard")


func _test_simultaneous_combat() -> void:
	var active := {"attack": 4, "can_attack": true}
	var flooped := {"attack": 10, "can_attack": false}
	var fought := Combat.lane({"attack": 5}, [active, flooped])
	_ok(fought["dark_damage"] == 4 \
		and fought["creature_damage"] == [5, 5] and fought["player_damage"] == [0, 0],
		"A flooped creature protects its player but does not attack")
	var both := Combat.lane({"attack": 6}, [active, {"attack": 5, "can_attack": true}])
	_ok(both["dark_damage"] == 9 and both["creature_damage"] == [6, 6],
		"Both creatures deal full damage while the dark creature hits each of them")
	var open := Combat.lane({"attack": 3}, [null, active])
	_ok(open["player_damage"] == [3, 0] and open["creature_damage"] == [0, 3] \
		and open["dark_damage"] == 4, "An unprotected player takes damage")
	var unguarded := Combat.lane({"attack": 3}, [null, null])
	_ok(unguarded["player_damage"] == [3, 3] and unguarded["creature_damage"] == [0, 0],
		"A dark creature hits both players when neither has a defender")
	var first := Combat.ward_damage(4, 3)
	var second := Combat.ward_damage(first["ward"], 3)
	_ok(first == {"damage": 0, "ward": 1} and second == {"damage": 2, "ward": 0},
		"Ward absorbs damage across multiple sources until exhausted")
	var empty := Combat.lane(null, [active, flooped])
	_ok(empty["overlord_damage"] == 4 and empty["player_damage"] == [0, 0],
		"Only ready friendly creatures attack the overlord in an empty lane")
	_ok(Combat.lane(null, [active, {"attack": 5, "can_attack": true}])["overlord_damage"] == 9,
		"Both ready creatures deal their full attack to the overlord in an empty lane")
	_ok(Combat.outcome(0, [0, 5]) == "win" and Combat.outcome(1, [0, 5]) == "lose" \
		and Combat.outcome(1, [1, 1]) == "ongoing",
		"The overlord's defeat wins a simultaneous lethal result in the same lane")


func _test_conditional_curse_variants() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	var curses: Array = catalog["card_effect_summaries"]["curses"]
	var road: Array = curses.filter(func(c): return c["id"] == "curse_28")[0]["effects"]
	var normal := Rules.active_effects(road, {"threat": false, "dire_threat": false})
	var dire := Rules.active_effects(road, {"threat": true, "dire_threat": true})
	_ok(normal.size() == 2 and dire.size() == 2 \
		and normal[0]["summary"].contains("Теневого") and dire[0]["summary"].contains("Армии") \
		and normal[1] == dire[1] and dire[1]["summary"].contains("не пуста"),
		"Dire Threat replaces the empty-road summon but keeps the occupied-road curse")


func _test_army_factions() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	var faction_ids: Array[String] = []
	for overlord: Dictionary in catalog["overlords"]:
		faction_ids.append(overlord["faction_id"])

	var counts := {}
	var valid := true
	for creature: Dictionary in catalog["army_creatures"]:
		var faction: String = creature.get("faction_id", "")
		if not faction_ids.has(faction):
			valid = false
			continue
		counts[faction] = int(counts.get(faction, 0)) + int(creature["copies"])

	_ok(valid and faction_ids.size() == 5, "Every army creature maps to one of the five overlord factions")
	for faction: String in faction_ids:
		_ok(int(counts.get(faction, 0)) == 10, "%s army contains ten cards" % faction)


func _test_deck_setup() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	var all_valid := true
	for overlord: Dictionary in catalog["overlords"]:
		for difficulty: Dictionary in catalog["difficulty_cards"]:
			var rng := RandomNumberGenerator.new()
			rng.seed = 12345
			var setup: Dictionary = Setup.create(catalog, overlord["id"], difficulty["id"], rng)
			var factions: Array = setup["army_factions"]
			var expected: Array = []
			for creature: Dictionary in catalog["army_creatures"]:
				if factions.has(creature["faction_id"]):
					for i in int(creature["copies"]):
						expected.append(creature["id"])
			var actual: Array = setup["army"].duplicate()
			actual.sort()
			expected.sort()
			var valid_barriers := {}
			for barrier: Dictionary in catalog["barriers"]:
				if barrier["in_pool"]:
					valid_barriers[barrier["id"]] = true
			var chosen := {}
			for barrier: String in setup["barriers"]:
				if not valid_barriers.has(barrier) or chosen.has(barrier):
					all_valid = false
				chosen[barrier] = true
			if factions.size() != 2 or factions[0] != overlord["faction_id"] or factions[0] == factions[1] \
					or actual != expected or actual.size() != 20 \
					or chosen.size() != int(difficulty["barrier_count"]):
				all_valid = false
			var curse_counts := {}
			for id: String in setup["curses"]:
				curse_counts[id] = int(curse_counts.get(id, 0)) + 1
			for curse: Dictionary in catalog["card_effect_summaries"]["curses"]:
				var copies: int = catalog["curse_images"]["copies_by_image"].get(curse["image"], 1)
				if int(curse_counts.get(curse["id"], 0)) != copies:
					all_valid = false
			if setup["curses"].size() != 45 or int(setup["overlord_hp"]) != 99:
				all_valid = false
			var repeat_rng := RandomNumberGenerator.new()
			repeat_rng.seed = 12345
			if setup != Setup.create(catalog, overlord["id"], difficulty["id"], repeat_rng):
				all_valid = false
	_ok(all_valid, "All overlords and difficulties build reproducible decks with correct copies and barriers")
	var secondary := {}
	for seed_value in 100:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value
		var setup := Setup.create(catalog, "three_little_fates", "novices", rng)
		secondary[setup["army_factions"][1]] = true
	_ok(secondary.size() == 4 and not secondary.has("three_little_fates"),
		"The additional army can be any of the other four factions")

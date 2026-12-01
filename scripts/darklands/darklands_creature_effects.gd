extends RefCounted
## Continuous attack bonuses from individual DarkLands creatures.

const ATTACK_BONUS_CARDS := [
	"cannon_fodder", "gur_equation", "slime_mantis", "fallen_rat",
	"armored_rider", "slime_swarm", "curseinator",
]
const DarkCard = preload("res://scripts/darklands/darklands_card.gd")
const Rules = preload("res://scripts/darklands/darklands_rules.gd")
const Overlords = preload("res://scripts/darklands/darklands_overlord_effects.gd")
const ROAD := 1


## Like Game.atk_of's atk_ hooks, this returns only the card's ability bonus.
## Base attack, counters and other effects are applied by the caller.
static func attack_bonus(id: String, threat: Dictionary, damage: int, opponent_hand_sizes: Array, discarded_curses: int) -> int:
	assert(ATTACK_BONUS_CARDS.has(id), "No continuous DarkLands attack effect for " + id)
	assert(threat.has("threat") and threat.has("dire_threat"), "Both threat flags are required")
	assert(damage >= 0 and discarded_curses >= 0, "Damage and discard count must not be negative")
	match id:
		"cannon_fodder":
			return 2 if threat["threat"] else 0
		"gur_equation":
			return 1 if threat["threat"] else 0
		"slime_mantis":
			return 4 if threat["dire_threat"] else 0
		"fallen_rat":
			return damage * (2 if threat["dire_threat"] else 1)
		"armored_rider":
			return 8 if threat["dire_threat"] else 0
		"slime_swarm":
			var bonus := 0
			for size in opponent_hand_sizes:
				assert(size is int and size >= 0, "Invalid opponent hand size")
				if size <= 3:
					bonus += 5
			return bonus
		"curseinator":
			return discarded_curses
	push_error("Unknown DarkLands attack effect: " + id)
	return 0


static func enter_play(game, creature, lane: int) -> void:
	if not creature is DarkCard or creature.lost_abilities:
		return
	var threat := Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)
	match creature.dark_id:
		"karkun_roka":
			var count := 0
			for side in game.HEROES:
				if game.players[side].hp <= 15:
					count += 1
			for i in count:
				if game.phase == "over":
					return
				await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
		"tailed_brigadier":
			await game.dark_movement.advance_all([creature.uid])
		"lab_unyr":
			var copies: Array = game.players[game.OVERLORD].discard.filter(
				func(c): return c is DarkCard and c.dark_id == "lab_unyr")
			var empty: Array = game.empty_lanes(game.OVERLORD)
			if not copies.is_empty() and not empty.is_empty():
				var destination: int = await game.pick_lane(game.HEROES[0], game.OVERLORD, empty,
					"Лабораторный Упырь: на какую пустую Тёмную Землю положить копию?")
				if destination >= 0:
					await game.place_dark_creature(copies[0], destination)
		"bubbling_kettle":
			if threat["threat"]:
				await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
		"slime_beetle":
			var damage: int = game.players[0].hand.size() + game.players[1].hand.size()
			await game.damage_creature(game.OVERLORD, lane, damage,
				{"kind": "effect", "p": game.OVERLORD, "card": creature})
			await game._check_state()
		"slizakula":
			if game.dark_lanes[ROAD] == null:
				await game.summon_darkling(ROAD)
		"black_cheese":
			if game.dark_lanes[0] == null:
				await game.move_dark_to(creature, 0)
		"time_traveler":
			if threat["dire_threat"]:
				await game.dark_movement.advance_all()
				if game.phase != "over":
					await game.summon_army()
		"voltergeist":
			await game.add_atk_tokens(creature, game.dark_curse_discard.size())


static func enter_land(game, creature, lane: int) -> void:
	if not creature is DarkCard or creature.lost_abilities:
		return
	var threat := Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)
	match creature.dark_id:
		"cannon_fodder":
			if lane == ROAD:
				for side in game.HEROES:
					if game.phase == "over":
						return
					var hp: int = game.players[side].hp
					await game.lose_hp(side, hp / 2, "Пушечный Забияка")
		"doom_herald":
			if lane == ROAD:
				await _damage_heroes_creatures(game, -1, 2, creature)
		"frost_fly":
			if threat["threat"]:
				for side in game.HEROES:
					if game.phase == "over":
						return
					await game.freeze(side, lane)
		"slime_mantis":
			if lane == ROAD:
				for side in game.HEROES:
					if game.phase == "over":
						return
					await game.random_discard(side, 2)
		"professor_evan_quark":
			if lane == ROAD:
				for i in 2:
					if game.phase == "over":
						return
					await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
		"fiery_pet":
			await _damage_heroes_creatures(game, lane, 2, creature)
		"road_killer":
			if lane == ROAD and not game.dark_barriers.is_empty():
				game.dark_barriers.pop_back()
				await game.log_msg("Убийца Дорога удаляет Барьер без эффекта.")


static func leave_play(game, creature, side: int, lane: int, reason: String) -> void:
	if not creature is DarkCard or game.phase == "over":
		return
	var threat := Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)
	match creature.dark_id:
		"vile_nurse":
			await game.heal_player(game.OVERLORD, 20 if threat["dire_threat"] else 5)
		"devils_duet":
			if reason == "destroy" and side == game.OVERLORD and game.dark_lanes[lane] == null:
				await game.summon_darkling(lane)
		"trojan_lizard":
			if reason == "destroy" and threat["threat"] and side == game.OVERLORD \
					and game.dark_lanes[lane] == null:
				await game.summon_army(lane)


static func _damage_heroes_creatures(game, lane: int, amount: int, source = null) -> void:
	var targets := []
	for side in game.HEROES:
		for i in game.LANES:
			if (lane < 0 or i == lane) and game.players[side].creatures[i] != null:
				targets.append(game.players[side].creatures[i])
	if source != null and not targets.is_empty() and not await game.begin_dark_damage_event(source):
		return
	for creature in targets:
		if game.phase == "over":
			break
		var location: Dictionary = game.where(creature.uid)
		if location["zone"] == "creature" and game.HEROES.has(location["p"]):
			await game.damage_creature(location["p"], location["lane"], amount,
				{"kind": "effect", "p": game.OVERLORD, "card": source})
			await game._check_state()
	if source != null and not targets.is_empty():
		game.end_dark_damage_event(source)

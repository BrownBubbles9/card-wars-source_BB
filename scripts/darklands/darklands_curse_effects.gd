extends RefCounted

const Rules = preload("res://scripts/darklands/darklands_rules.gd")
const Overlords = preload("res://scripts/darklands/darklands_overlord_effects.gd")
const Creatures = preload("res://scripts/darklands/darklands_creature_effects.gd")
const Movement = preload("res://scripts/darklands/darklands_movement.gd")

const SUPPORTED := [
	"curse_01", "curse_02", "curse_03", "curse_04", "curse_05", "curse_06", "curse_07", "curse_08",
	"curse_09", "curse_10",
	"curse_11", "curse_12", "curse_13", "curse_14",
	"curse_15", "curse_16", "curse_17", "curse_18", "curse_19", "curse_20", "curse_21", "curse_22",
	"curse_23", "curse_24", "curse_25", "curse_26",
	"curse_27", "curse_28", "curse_29", "curse_30", "curse_31", "curse_32", "curse_33",
	"curse_34", "curse_35", "curse_36", "curse_37", "curse_38", "curse_39", "curse_40",
]


static func resolve(game, id: String) -> bool:
	if not SUPPORTED.has(id):
		push_error("DarkLands curse effect is not implemented: " + id)
		return false
	var threat := Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)
	match id:
		"curse_01":
			game.dark_attack_curses.append(id)
		"curse_02":
			if not await _brain_drain(game):
				return false
		"curse_03":
			if not game.dark_enter_effect.is_valid():
				push_error("DarkLands creature entry effects are not connected")
				return false
			await game.advance_dark_creatures()
			if game.phase != "over" and _face_up(game, Movement.PORTAL) \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["threat"]:
				if not await game.summon_army():
					return false
		"curse_04":
			game.dark_protection_curses.append(id)
		"curse_05", "curse_17":
			game.dark_damage_curses.append(id)
			if threat["threat"]:
				await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
		"curse_06":
			await _heal_dark_creatures(game, 3)
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["dire_threat"]:
				await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
		"curse_07", "curse_15":
			game.dark_attack_curses.append(id)
			if threat["dire_threat"]:
				if not await _destroy_chosen_buildings(game):
					return false
		"curse_08":
			game.dark_protection_curses.append(id)
		"curse_09", "curse_13":
			game.dark_ward_curses.append(id)
		"curse_10":
			game.dark_attack_curses.append(id)
			game.dark_ward_curses.append(id)
		"curse_11":
			game.dark_attack_curses.append(id)
			if threat["dire_threat"]:
				if not await _freeze_hero_lands(game):
					return false
		"curse_12":
			if not await _devils_bargain(game):
				return false
		"curse_14":
			await _heal_dark_creatures(game, 5)
			if game.phase != "over":
				game.dark_protection_curses.append(id)
		"curse_16":
			if not await _destroy_most_damaged(game, 2 if threat["threat"] else 1):
				return false
		"curse_18":
			await _destroy_heroes_on_land(game, Movement.MOAT)
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["threat"]:
				await _destroy_heroes_on_land(game, 1)
		"curse_19":
			if not await game.replay_discarded_curses(2 if threat["dire_threat"] else 1):
				return false
		"curse_20":
			await Creatures._damage_heroes_creatures(game, -1, 2)
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["threat"]:
				await _destroy_buildings(game)
		"curse_21":
			await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
			if game.phase != "over":
				game.dark_attack_curses.append(id)
		"curse_22":
			await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
			if game.phase != "over":
				game.dark_ward_curses.append(id)
		"curse_23":
			var moved: Dictionary = await _move_chosen_dark_creature(game, "Вожак стаи")
			if not moved["ok"]:
				return false
			var creature = moved["creature"]
			if creature != null and game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["dire_threat"]:
				var location: Dictionary = game.where(creature.uid)
				if location["zone"] == "creature" and location["p"] == game.OVERLORD:
					await game.heal_creature(game.OVERLORD, location["lane"], 3)
					await game._check_state()
					location = game.where(creature.uid)
					if game.phase != "over" and location["zone"] == "creature" and location["p"] == game.OVERLORD:
						await game.add_atk_tokens(creature, 3)
		"curse_24":
			if not await _time_to_transform(game):
				return false
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["dire_threat"]:
				await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
		"curse_25":
			if _face_up(game, Movement.PORTAL):
				await Creatures._damage_heroes_creatures(game, Movement.PORTAL,
					7 if threat["threat"] else 3)
		"curse_26":
			if _face_up(game, Movement.PORTAL):
				var creature = game.dark_lanes[Movement.PORTAL]
				if creature != null:
					await game.add_atk_tokens(creature, 6 if threat["dire_threat"] else 3)
		"curse_27":
			var creatures: Array = game.dark_lanes.filter(func(c): return c != null)
			await _add_attack_tokens(game, creatures, 1)
			if game.phase != "over":
				await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["threat"]:
				await _add_attack_tokens(game, creatures, 2)
		"curse_28":
			if _face_up(game, 1):
				if game.dark_lanes[1] == null:
					if threat["dire_threat"]:
						if not await game.summon_army(1):
							return false
					else:
						await game.summon_darkling(1)
				elif not await game.resolve_additional_curse():
					return false
		"curse_29":
			game.dark_attack_curses.append(id)
		"curse_30":
			for i in 2 if threat["dire_threat"] else 1:
				if game.phase == "over":
					break
				var moved: Dictionary = await _move_chosen_dark_creature(game, "Теневой шаг")
				if not moved["ok"]:
					return false
				if moved["creature"] != null and game.phase != "over" \
						and game.dark_lanes[moved["from"]] == null:
					await game.summon_darkling(moved["from"])
		"curse_31":
			if _face_up(game, Movement.PORTAL) and _face_up(game, 1) \
					and game.dark_lanes[Movement.PORTAL] != null and game.dark_lanes[1] == null:
				await game.move_dark_to(game.dark_lanes[Movement.PORTAL], 1)
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["threat"]:
				await _destroy_heroes_on_land(game, 1)
		"curse_32", "curse_33":
			await _edge_frost(game, id == "curse_32")
		"curse_34":
			if not await _destroy_weakest(game):
				return false
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["dire_threat"]:
				for side in game.HEROES:
					if game.phase == "over":
						break
					var count: int = game.players[side].discard.filter(
						func(c): return c.kind() == "creature").size()
					await game.damage_player(side, count, null, {"kind": "effect", "p": game.OVERLORD})
		"curse_35", "curse_36":
			if not await _destroy_largest(game, id):
				return false
		"curse_37":
			game.dark_protection_curses.append(id)
			if threat["threat"] and _face_up(game, Movement.PORTAL):
				var creature = game.dark_lanes[Movement.PORTAL]
				if creature != null:
					await game.add_atk_tokens(creature, 3)
		"curse_38":
			await _destroy_heroes_on_land(game, 1)
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["threat"]:
				if not await game.resolve_additional_curse():
					return false
		"curse_39":
			if not await _vile_rebirth(game):
				return false
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["dire_threat"]:
				await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
		"curse_40":
			await _damage_creatures_with_buildings(game)
			if game.phase != "over" \
					and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["dire_threat"]:
				await _destroy_buildings(game)
	return true


static func attack_bonus(game) -> int:
	var threat := Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)
	var bonus := 0
	for id in game.dark_attack_curses:
		match id:
			"curse_07":
				bonus += 2
			"curse_10":
				bonus += 5 if threat["threat"] else 2
			"curse_01", "curse_11", "curse_15":
				bonus += 3
			"curse_21":
				if threat["dire_threat"]:
					bonus += 2
			"curse_29":
				bonus += 5 if threat["dire_threat"] else 3
			_:
				push_error("Unknown DarkLands attack curse: " + str(id))
	return bonus


static func ward_grants(game, lane: int) -> Array:
	var threat := Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)
	var grants := []
	for id in game.dark_ward_curses:
		var amount := 0
		match id:
			"curse_09":
				amount = 5 if threat["dire_threat"] else 3
			"curse_10":
				amount = 5 if threat["threat"] else 2
			"curse_13":
				if lane >= 2 and _face_up(game, lane):
					amount = 10 if threat["dire_threat"] else 5
			"curse_22":
				if threat["dire_threat"]:
					amount = 2
			_:
				push_error("Unknown DarkLands ward curse: " + str(id))
		grants.append(amount)
	return grants


static func _face_up(game, lane: int) -> bool:
	return not game.players[game.OVERLORD].lands[lane]["flipped"]


static func _heal_dark_creatures(game, amount: int) -> void:
	for lane in game.LANES:
		if game.phase == "over":
			return
		await game.heal_creature(game.OVERLORD, lane, amount)
		await game._check_state()


static func _add_attack_tokens(game, creatures: Array, amount: int) -> void:
	for creature in creatures:
		if game.phase == "over":
			return
		var location: Dictionary = game.where(creature.uid)
		if location["zone"] == "creature" and location["p"] == game.OVERLORD:
			await game.add_atk_tokens(creature, amount)


static func _brain_drain(game) -> bool:
	var extra_curses := 0
	for side in game.HEROES:
		if game.phase == "over":
			return true
		var discarded := 0
		if game.players[side].hand.size() >= 2:
			var choices := ["Сбросить 2 карты", "Раскрыть Проклятие"]
			var choice = await game.pick_option(side, choices, "Утечка мозгов: сбросить 2 карты?")
			if not choices.has(choice):
				push_error("DarkLands curse: a discard or reveal must be chosen")
				return false
			if choice == "Сбросить 2 карты":
				for i in 2:
					if game.phase == "over":
						return true
					var hand: Array = game.players[side].hand
					if hand.is_empty():
						break
					var options: Array = hand.map(func(c): return c.uid)
					var uid = await game._choose({"kind": "hand_card", "player": side, "options": options,
						"prompt": "Утечка мозгов: какую карту сбросить?"})
					if not options.has(uid):
						push_error("DarkLands curse: a card must be chosen for discard")
						return false
					await game.discard_card(side, game.card(uid))
					discarded += 1
		if discarded < 2:
			extra_curses += 1
	for i in extra_curses:
		if game.phase != "over":
			if not await game.resolve_additional_curse():
				return false
	if game.phase != "over" \
			and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["threat"]:
		for side in game.HEROES:
			if game.phase == "over":
				break
			if game.players[side].hand.is_empty():
				await game.damage_player(side, 5, null, {"kind": "effect", "p": game.OVERLORD})
	return true


static func _devils_bargain(game) -> bool:
	for side in game.HEROES:
		if game.phase == "over":
			return true
		var choices := ["Коронный приём", "Раскрыть Проклятие"]
		var choice = await game.pick_option(side, choices, "Сделка с дьяволом: что выбрать?")
		if choice == "Коронный приём":
			await Overlords.signature(game, game.dark_overlord_id, game.dark_difficulty)
		elif choice == "Раскрыть Проклятие":
			if not await game.resolve_additional_curse():
				return false
		else:
			push_error("DarkLands curse: a signature or reveal must be chosen")
			return false
	if game.phase == "over" \
			or not Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["threat"]:
		return true
	var empty: Array = game.empty_lanes(game.OVERLORD)
	if empty.is_empty() or game.darklings.is_empty():
		return true
	var lane: int = await game.pick_lane(game.HEROES[0], game.OVERLORD, empty,
		"Сделка с дьяволом: куда призвать Теневого?")
	if not empty.has(lane):
		push_error("DarkLands curse: an empty dark land must be chosen")
		return false
	await game.summon_darkling(lane)
	return true


static func _vile_rebirth(game) -> bool:
	var eligible := []
	var empty: Array = game.empty_lanes(game.OVERLORD)
	for lane in game.dark_destroyed_lanes:
		if lane != Movement.MOAT and _face_up(game, lane) \
				and empty.has(lane):
			eligible.append(lane)
	if eligible.is_empty() or game.darklings.is_empty():
		return true
	var lane: int = await game.pick_lane(game.HEROES[0], game.OVERLORD, eligible,
		"Мерзкое возрождение: куда призвать Теневого?")
	if not eligible.has(lane):
		push_error("DarkLands curse: a land with a destroyed creature must be chosen")
		return false
	await game.summon_darkling(lane)
	return true


static func _edge_frost(game, left: bool) -> void:
	for side in game.HEROES:
		if game.phase == "over":
			return
		var left_lane := Movement.PORTAL if side == game.HEROES[0] else Movement.MOAT
		var edge: int = left_lane if left else Movement.PORTAL - left_lane
		var step := -1 if edge == Movement.PORTAL else 1
		var lane := edge
		while lane >= Movement.MOAT and lane <= Movement.PORTAL:
			if game.players[side].creatures[lane] != null:
				await game.damage_creature(side, lane, 8, {"kind": "effect", "p": game.OVERLORD})
				await game._check_state()
				break
			lane += step
	if game.phase != "over" \
			and Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)["threat"]:
		for side in game.HEROES:
			if game.phase == "over":
				return
			var left_lane := Movement.PORTAL if side == game.HEROES[0] else Movement.MOAT
			await game.freeze(side, left_lane if left else Movement.PORTAL - left_lane)


static func _destroy_heroes_on_land(game, lane: int) -> void:
	if not _face_up(game, lane):
		return
	var targets := []
	for side in game.HEROES:
		var creature = game.players[side].creatures[lane]
		if creature != null:
			targets.append(creature)
	for creature in targets:
		if game.phase == "over":
			return
		var location: Dictionary = game.where(creature.uid)
		if location["zone"] == "creature" and game.HEROES.has(location["p"]) \
				and location["lane"] == lane:
			await game.destroy_creature(location["p"], lane)
			await game._check_state()


static func _destroy_buildings(game) -> void:
	var targets := []
	for entry in game.in_play():
		if game.is_building_kind(entry[2]):
			targets.append(entry[0])
	for building in targets:
		if game.phase == "over":
			return
		var location: Dictionary = game.where(building.uid)
		if location["zone"] == "building":
			await game.destroy_building(location["p"], location["lane"], location["kind"])
			await game._check_state()


static func _destroy_chosen_buildings(game) -> bool:
	for side in game.HEROES:
		if game.phase == "over":
			return true
		var options := []
		for lane in game.LANES:
			for entry in game.buildings_at(side, lane):
				options.append({"p": side, "lane": lane, "kind": entry[1]})
		if options.is_empty():
			continue
		var chosen = await game._choose({"kind": "building", "player": side, "options": options,
			"prompt": "Проклятие: какое своё строение уничтожить?"})
		if not options.has(chosen):
			push_error("DarkLands curse: a building must be chosen")
			return false
		await game.destroy_building(side, chosen["lane"], chosen["kind"])
		await game._check_state()
	return true


static func _freeze_hero_lands(game) -> bool:
	for side in game.HEROES:
		var first_lane := -1
		for i in 2:
			if game.phase == "over":
				return true
			var options: Array = game.freeze_opts([side],
				func(_side, lane): return lane != first_lane)
			var chosen = await game.pick_land(side, options, "Проклятие: какую свою землю заморозить?")
			if not options.has(chosen):
				push_error("DarkLands curse: a land must be chosen")
				return false
			first_lane = chosen["lane"]
			await game.freeze(side, first_lane)
	return true


static func _destroy_weakest(game) -> bool:
	for side in game.HEROES:
		if game.phase == "over":
			return true
		var lowest := 2147483647
		var options := []
		for lane in game.LANES:
			if game.players[side].creatures[lane] == null:
				continue
			var attack: int = game.atk_of(side, lane)
			if attack < lowest:
				lowest = attack
				options.clear()
			if attack == lowest:
				options.append({"p": side, "lane": lane})
		if options.is_empty():
			continue
		var chosen = await game._choose({"kind": "creature", "player": side, "options": options,
			"prompt": "Проклятие: какое существо с наименьшей атакой уничтожить?"})
		if not options.has(chosen):
			push_error("DarkLands curse: a weakest creature must be chosen")
			return false
		await game.destroy_creature(side, chosen["lane"])
		await game._check_state()
	return true


static func _destroy_most_damaged(game, count: int) -> bool:
	for i in count:
		if game.phase == "over":
			return true
		var selection: Dictionary = await _choose_most_damaged(game, game.HEROES,
			"Роковые решения: какое существо уничтожить?")
		if not selection["ok"]:
			return false
		var chosen = selection["target"]
		if chosen == null:
			return true
		await game.destroy_creature(chosen["p"], chosen["lane"])
		await game._check_state()
	return true


static func _choose_most_damaged(game, sides: Array, prompt: String) -> Dictionary:
	var most_damage := -1
	var options := []
	for side in sides:
		for lane in game.LANES:
			var creature = game.players[side].creatures[lane]
			if creature == null:
				continue
			if creature.damage > most_damage:
				most_damage = creature.damage
				options.clear()
			if creature.damage == most_damage:
				options.append({"p": side, "lane": lane})
	if options.is_empty():
		return {"ok": true, "target": null}
	var chosen = await game._choose({"kind": "creature", "player": game.HEROES[0],
		"options": options, "prompt": prompt})
	if not options.has(chosen):
		push_error("DarkLands curse: a most damaged creature must be chosen")
		return {"ok": false}
	return {"ok": true, "target": chosen}


static func _time_to_transform(game) -> bool:
	var selection: Dictionary = await _choose_most_damaged(game, [game.OVERLORD],
		"Время превращений: какое Тёмное Существо уничтожить?")
	if not selection["ok"]:
		return false
	var chosen = selection["target"]
	if chosen == null:
		return true
	var lane: int = chosen["lane"]
	await game.destroy_creature(game.OVERLORD, lane)
	await game._check_state()
	if game.phase == "over":
		return true
	if game.dark_lanes[lane] != null:
		await game.log_msg("Время превращений: Земля занята, призыв невозможен.")
		return true
	return await game.summon_army(lane)


static func _damage_creatures_with_buildings(game) -> void:
	var targets := []
	for lane in game.LANES:
		var has_building := false
		for side in game.players.size():
			if not game.buildings_at(side, lane).is_empty():
				has_building = true
				break
		if has_building:
			for side in game.HEROES:
				var creature = game.players[side].creatures[lane]
				if creature != null:
					targets.append(creature)
	for creature in targets:
		if game.phase == "over":
			return
		var location: Dictionary = game.where(creature.uid)
		if location["zone"] == "creature" and game.HEROES.has(location["p"]):
			await game.damage_creature(location["p"], location["lane"], 5,
				{"kind": "effect", "p": game.OVERLORD})
			await game._check_state()


static func _move_chosen_dark_creature(game, prompt: String) -> Dictionary:
	var options := []
	for lane in game.LANES:
		if game.dark_lanes[lane] != null:
			options.append({"p": game.OVERLORD, "lane": lane})
	var empty: Array = game.empty_lanes(game.OVERLORD)
	if options.is_empty() or empty.is_empty():
		return {"ok": true, "creature": null}
	var chosen = await game._choose({"kind": "creature", "player": game.HEROES[0], "options": options,
		"prompt": prompt + ": какое Тёмное Существо переместить?"})
	if not options.has(chosen):
		push_error("DarkLands curse: a dark creature must be chosen")
		return {"ok": false}
	var creature = game.dark_lanes[chosen["lane"]]
	var destination: int = await game.pick_lane(game.HEROES[0], game.OVERLORD, empty,
		prompt + ": на какую пустую Тёмную Землю переместить?")
	if not empty.has(destination):
		push_error("DarkLands curse: an empty destination must be chosen")
		return {"ok": false}
	await game.move_dark_to(creature, destination)
	return {"ok": true, "creature": creature, "from": chosen["lane"]}


static func _destroy_largest(game, id: String) -> bool:
	var largest := -1
	var options := []
	for side in game.HEROES:
		for lane in game.LANES:
			if game.players[side].creatures[lane] == null:
				continue
			var value: int = game.atk_of(side, lane) if id == "curse_35" else game.def_of(side, lane)
			if value > largest:
				largest = value
				options.clear()
			if value == largest:
				options.append({"p": side, "lane": lane})
	if options.is_empty():
		return true
	var chosen = await game._choose({"kind": "creature", "player": game.HEROES[0], "options": options,
		"prompt": "Проклятие: какое существо с наибольшим показателем уничтожить?"})
	if not options.has(chosen):
		push_error("DarkLands curse: a largest creature must be chosen")
		return false
	var creature = game.players[chosen["p"]].creatures[chosen["lane"]]
	var owner: int = creature.owner
	await game.destroy_creature(chosen["p"], chosen["lane"])
	await game._check_state()
	if game.phase == "over":
		return true
	var threat := Rules.threat_state(game.dark_difficulty, game.players[game.OVERLORD].hp)
	if id == "curse_35" and threat["threat"]:
		await game.damage_player(owner, largest, null, {"kind": "effect", "p": game.OVERLORD})
	elif id == "curse_36" and threat["dire_threat"]:
		await game.heal_player(game.OVERLORD, largest)
	return true

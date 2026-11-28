extends RefCounted

const Rules = preload("res://scripts/darklands/darklands_rules.gd")


static func signature(game, overlord_id: String, difficulty: Dictionary) -> void:
	match overlord_id:
		"captain_ratbeard":
			await captain_ratbeard(game, difficulty)
		"crushasaurus":
			await game.crushasaurus_signature(difficulty)
		"experiment_quark":
			await experiment_quark(game, difficulty)
		"skyklor":
			await skyklor(game, difficulty)
		"three_little_fates":
			await three_little_fates(game)
		_:
			push_error("Unknown DarkLands overlord: " + overlord_id)


static func captain_ratbeard(game, difficulty: Dictionary) -> void:
	for side in game.HEROES:
		if game.phase == "over":
			return
		var threat := Rules.threat_state(difficulty, game.players[game.OVERLORD].hp)
		var damage := 7 if threat["dire_threat"] else (5 if threat["threat"] else 3)
		var choice := "Получить урон"
		if game.players[side].creatures.any(func(c): return c != null):
			choice = await game.pick_option(side, ["Получить урон", "Нанести урон существу"],
				"Капитан Крысобород: кто получит %d урона?" % damage)
		match choice:
			"Получить урон":
				await game.damage_player(side, damage, null, {"kind": "effect", "p": game.OVERLORD})
			"Нанести урон существу":
				var target = await game.pick_creature(side, [side],
					"Капитан Крысобород: какое своё существо получит урон?")
				if target == null:
					push_error("Капитан Крысобород: обязательная цель не выбрана")
					return
				await game.damage_creature(side, target["lane"], damage,
					{"kind": "effect", "p": game.OVERLORD})
				await game._check_state()
			_:
				push_error("Капитан Крысобород: недопустимый выбор")
				return


static func skyklor(game, difficulty: Dictionary) -> void:
	for side in game.HEROES:
		if game.phase == "over":
			return
		await game.random_discard(side, 1)
	if game.phase == "over" or not Rules.threat_state(difficulty, game.players[game.OVERLORD].hp)["threat"]:
		return
	for side in game.HEROES:
		if game.phase == "over":
			return
		if game.players[side].hand.size() <= 3:
			await game.damage_player(side, 3, null, {"kind": "effect", "p": game.OVERLORD})


static func experiment_quark(game, difficulty: Dictionary) -> void:
	var discarded = await game.mill(game.OVERLORD)
	if discarded == null or game.phase == "over":
		return
	var attack := int(discarded.def()["atk"])
	var defense := int(discarded.def()["def"])
	for side in game.HEROES:
		if game.phase == "over":
			return
		var target = await game.pick_creature(side, [side],
			"Эксперимент Кварка: какому своему существу нанести %d урона?" % attack)
		if target != null:
			await game.damage_creature(side, target["lane"], attack, {"kind": "effect", "p": side})
			await game._check_state()
	if game.phase != "over" \
			and Rules.threat_state(difficulty, game.players[game.OVERLORD].hp)["dire_threat"]:
		await game.heal_player(game.OVERLORD, defense)


static func three_little_fates(game) -> void:
	var targets := []
	for side in game.HEROES:
		for creature in game.players[side].creatures:
			if creature != null:
				targets.append(creature)
	for creature in targets:
		if game.phase == "over":
			return
		var location: Dictionary = game.where(creature.uid)
		if location["zone"] == "creature" and game.HEROES.has(location["p"]):
			await game.damage_creature(location["p"], location["lane"], 1,
				{"kind": "effect", "p": game.OVERLORD})
			await game._check_state()

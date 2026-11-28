extends RefCounted
## Barrier effects reuse the game's team and card operations.


static func resolve(game, player: int, dark_side: int, barrier_id: String) -> void:
	match barrier_id:
		"floating_barrier":
			await flame(game, player, dark_side)
		"mosquito_barrier":
			await brain(game, player)
		"chaos_barrier":
			await chaos(game, player)
		"death_barrier":
			await death(game, player, dark_side)
		"medicine_barrier":
			await medicine(game, player)
		"time_barrier":
			await time(game, player)
		"diligence_barrier":
			await valor(game, player)
		_:
			push_error("Unknown DarkLands barrier: " + barrier_id)


static func flame(game, player: int, dark_side: int) -> void:
	assert(dark_side >= 0 and dark_side < game.players.size() and game.is_foe(player, dark_side),
		"DarkLands fire barrier requires the opposing DarkLands side")
	var creatures: Array = game.players[dark_side].creatures.filter(func(c): return c != null)
	for creature in creatures:
		if game.phase == "over":
			return
		var location: Dictionary = game.where(creature.uid)
		if location["zone"] == "creature" and location["p"] == dark_side:
			await game.burn_creature(player, dark_side, location["lane"], 2)
			await game._check_state()


static func death(game, player: int, dark_side: int) -> void:
	assert(dark_side >= 0 and dark_side < game.players.size() and game.is_foe(player, dark_side),
		"DarkLands death barrier requires the opposing DarkLands side")
	var target = await game.pick_creature(player, [dark_side], "Барьер смерти: какое Тёмное Существо уничтожить?")
	if target != null:
		await game.destroy_creature(dark_side, target["lane"])
		await game._check_state()


static func brain(game, player: int) -> void:
	for side: int in _friendly_players(game, player):
		await game.draw_cards(side, 2)


static func chaos(game, player: int) -> void:
	for side: int in _friendly_players(game, player):
		if game.phase == "over":
			return
		if game.players[side].deck.is_empty():
			await game.log_msg("Барьер Хаоса: колода %s пуста." % game.players[side].name)
			continue
		var card = game.players[side].deck.back()
		await game.emit_event({"type": "reveal", "p": side, "uids": [card.uid]})
		if await game.pick_option(side, ["Сыграть бесплатно", "Оставить"],
				"Барьер Хаоса: сыграть «%s» бесплатно?" % card.card_name()) == "Сыграть бесплатно":
			if not await game.play_free(side, card, "Барьер Хаоса: куда сыграть «%s»?" % card.card_name()):
				await game.log_msg("Барьер Хаоса: «%s» остаётся сверху колоды." % card.card_name())


static func medicine(game, player: int) -> void:
	var friendly := _friendly_players(game, player)
	for side: int in friendly:
		await game.heal_player(side, 5)
	for side: int in friendly:
		for lane in game.LANES:
			var creature = game.players[side].creatures[lane]
			if creature != null:
				await game.heal_creature(side, lane, creature.damage)


static func time(game, player: int) -> void:
	for side: int in _friendly_players(game, player):
		game.players[side].next_actions += 1


static func valor(game, player: int) -> void:
	for side: int in _friendly_players(game, player):
		for creature in game.players[side].creatures:
			if creature != null:
				await game.add_atk_tokens(creature, 2)


static func _friendly_players(game, player: int) -> Array:
	if player < 0 or player >= game.players.size():
		push_error("DarkLands barrier effect received an invalid player")
		return []
	var friendly: Array = game.team_of(player)
	if friendly.size() != 2 or friendly[0] == friendly[1]:
		push_error("DarkLands barrier effects require both friendly players")
		return []
	return friendly

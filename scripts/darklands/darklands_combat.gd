extends RefCounted
## Calculate one simultaneous DarkLands fight. Damage prevention and card
## triggers are resolved by the caller through the game engine.


static func lane(dark: Variant, friendly: Array) -> Dictionary:
	assert(friendly.size() == 2, "DarkLands combat requires two friendly players")
	var creature_damage := [0, 0]
	var player_damage := [0, 0]
	var friendly_attack := 0
	for side in 2:
		var creature: Variant = friendly[side]
		if creature != null and bool(creature["can_attack"]):
			friendly_attack += maxi(0, int(creature["attack"]))

	if dark == null:
		return {
			"creature_damage": creature_damage,
			"player_damage": player_damage,
			"overlord_damage": friendly_attack,
			"dark_damage": 0,
		}

	var dark_attack := maxi(0, int(dark["attack"]))
	for side in 2:
		if friendly[side] == null:
			player_damage[side] = dark_attack
		else:
			creature_damage[side] = dark_attack
	return {
		"creature_damage": creature_damage,
		"player_damage": player_damage,
		"overlord_damage": 0,
		"dark_damage": friendly_attack,
	}


## Call after any other effect that prevents or modifies the incoming damage.
static func ward_damage(ward: int, damage: int) -> Dictionary:
	assert(ward >= 0 and damage >= 0, "Ward and damage cannot be negative")
	var absorbed := mini(ward, damage)
	return {"damage": damage - absorbed, "ward": ward - absorbed}


## The overlord's defeat wins even if a hero also falls in the same lane.
static func outcome(overlord_hp: int, player_hp: Array) -> String:
	assert(player_hp.size() == 2, "DarkLands requires two friendly players")
	if overlord_hp <= 0:
		return "win"
	if int(player_hp[0]) <= 0 or int(player_hp[1]) <= 0:
		return "lose"
	return "ongoing"

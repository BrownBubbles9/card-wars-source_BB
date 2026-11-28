extends RefCounted
## Assemble the physical DarkLands decks for one game.


static func create(catalog: Dictionary, overlord_id: String, difficulty_id: String, rng: RandomNumberGenerator) -> Dictionary:
	assert(rng != null, "DarkLands setup requires a random number generator")
	var overlords: Array = catalog["overlords"]
	var difficulties: Array = catalog["difficulty_cards"]
	var selected := overlords.filter(func(o): return o["id"] == overlord_id)
	var levels := difficulties.filter(func(d): return d["id"] == difficulty_id)
	assert(selected.size() == 1, "Unknown or duplicate DarkLands overlord: " + overlord_id)
	assert(levels.size() == 1, "Unknown or duplicate DarkLands difficulty: " + difficulty_id)
	var faction: String = selected[0]["faction_id"]
	var other_factions: Array = []
	for overlord: Dictionary in overlords:
		var candidate: String = overlord["faction_id"]
		if candidate != faction and not other_factions.has(candidate):
			other_factions.append(candidate)
	assert(not other_factions.is_empty(), "DarkLands requires another army faction")
	var other: String = other_factions[rng.randi_range(0, other_factions.size() - 1)]

	var army: Array[String] = []
	for creature: Dictionary in catalog["army_creatures"]:
		if creature["faction_id"] == faction or creature["faction_id"] == other:
			for i in int(creature["copies"]):
				army.append(creature["id"])
	assert(not army.is_empty(), "Selected DarkLands armies have no cards")
	_shuffle(army, rng)

	var curses: Array[String] = []
	var curse_counts: Dictionary = catalog["curse_images"]
	for curse: Dictionary in catalog["card_effect_summaries"]["curses"]:
		var copies := int(curse_counts["copies_by_image"].get(curse["image"], curse_counts["copies_per_image_default"]))
		assert(copies > 0, "Invalid curse copy count: " + String(curse["id"]))
		for i in copies:
			curses.append(curse["id"])
	_shuffle(curses, rng)

	var barriers: Array[String] = []
	for barrier: Dictionary in catalog["barriers"]:
		if barrier["in_pool"]:
			for i in int(barrier["copies"]):
				barriers.append(barrier["id"])
	var barrier_count := int(levels[0]["barrier_count"])
	assert(barrier_count > 0 and barriers.size() >= barrier_count, "Not enough DarkLands barriers")
	_shuffle(barriers, rng)
	barriers.resize(barrier_count)

	return {
		"overlord_id": overlord_id,
		"difficulty_id": difficulty_id,
		"overlord_hp": 99,
		"army_factions": [faction, other],
		"army": army,
		"curses": curses,
		"barriers": barriers,
	}


static func _shuffle(cards: Array, rng: RandomNumberGenerator) -> void:
	for i in range(cards.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var card: Variant = cards[i]
		cards[i] = cards[j]
		cards[j] = card

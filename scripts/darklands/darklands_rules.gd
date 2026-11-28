extends RefCounted
## Shared activation rules for DarkLands card effects.

const CONDITION_PRIORITY := {
	"always": 0,
	"threat": 1,
	"dire_threat": 2,
}


## Dire Threat also enables ordinary Threat effects.
static func threat_state(difficulty: Dictionary, overlord_hp: int) -> Dictionary:
	assert(difficulty.has("threat_hp"), "difficulty must define threat_hp")
	assert(difficulty.has("dire_threat_hp"), "difficulty must define dire_threat_hp")
	assert(difficulty.has("threat_always_active"), "difficulty must define threat_always_active")

	var dire_hp: Variant = difficulty["dire_threat_hp"]
	var dire_active := dire_hp != null and overlord_hp <= int(dire_hp)
	var threat_active := bool(difficulty["threat_always_active"])
	var threat_hp: Variant = difficulty["threat_hp"]
	if threat_hp != null:
		threat_active = threat_active or overlord_hp <= int(threat_hp)
	threat_active = threat_active or dire_active

	return {"threat": threat_active, "dire_threat": dire_active}


## Effects without an exclusive_group stack. In an exclusive group, the active
## effect with the highest condition priority replaces the lower-level variant.
static func active_effects(effects: Array, state: Dictionary) -> Array:
	assert(state.has("threat") and state.has("dire_threat"), "state must contain both threat flags")

	var eligible: Array = []
	var winners := {}
	for index in effects.size():
		var effect = effects[index]
		assert(effect is Dictionary, "each card effect must be a Dictionary")
		var condition := String(effect.get("condition", ""))
		assert(CONDITION_PRIORITY.has(condition), "unknown DarkLands effect condition: " + condition)
		var is_effect_active := condition == "always" or bool(state[condition])
		if not is_effect_active:
			continue

		var group := String(effect.get("exclusive_group", ""))
		var priority: int = CONDITION_PRIORITY[condition]
		var candidate := {"index": index, "effect": effect, "group": group, "priority": priority}
		eligible.append(candidate)
		if group == "":
			continue
		if not winners.has(group) or priority > int(winners[group]["priority"]):
			winners[group] = candidate
		else:
			assert(priority < int(winners[group]["priority"]),
				"exclusive effect group has multiple variants at the same condition: " + group)

	var selected_effects: Array = []
	for candidate: Dictionary in eligible:
		var group := String(candidate["group"])
		if group == "" or int(winners[group]["index"]) == int(candidate["index"]):
			selected_effects.append(candidate["effect"])
	return selected_effects

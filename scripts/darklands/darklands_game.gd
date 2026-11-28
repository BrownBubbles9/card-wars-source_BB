extends "res://scripts/core/game.gd"
## Experimental game state for two allied heroes and the DarkLands overlord.
## The round controller and the DarkLands cards are not connected yet.

const HEROES := [0, 1]
const OVERLORD := 2
const DarkMovement = preload("res://scripts/darklands/darklands_movement.gd")
const DarkBarriers = preload("res://scripts/darklands/darklands_barrier_effects.gd")
const DarkRules = preload("res://scripts/darklands/darklands_rules.gd")
const DarkSetup = preload("res://scripts/darklands/darklands_setup.gd")
const DarkCard = preload("res://scripts/darklands/darklands_card.gd")
const DarkCreatureEffects = preload("res://scripts/darklands/darklands_creature_effects.gd")
const DarkCombat = preload("res://scripts/darklands/darklands_combat.gd")
const DarkCurses = preload("res://scripts/darklands/darklands_curse_effects.gd")

var _defer_win := false
var dark_barriers: Array = []
var dark_enter_effect: Callable
var dark_movement
var dark_overlord_id := ""
var dark_difficulty := {}
var dark_curses: Array = []
var dark_curse_discard: Array = []
var dark_curse_stack: Array = []
var dark_curse_replay_stack: Array = []
var dark_curse_reveals_remaining := 0
var dark_held_curses: Array = []
var dark_due_curses: Array = []
var dark_attack_curses: Array = []
var dark_ward_curses: Array = []
var dark_protection_curses: Array = []
var dark_damage_curses: Array = []
var dark_damage_contexts: Array = []
var dark_destroyed_lanes: Array = []
var darklings: Array = []
var dark_lanes: Array:
	get:
		return players[OVERLORD].creatures


func setup_darklands(heroes: Array, seed_value: int = -1, shuffle_decks := true) -> void:
	assert(heroes.size() == 2, "DarkLands requires exactly two hero loadouts")
	for pick: String in heroes:
		assert(CardDB.valid_loadout(pick) and not CardDB.is_custom(CardDB.loadout_deck(pick)),
			"DarkLands requires a valid base deck: " + pick)
	super.setup(heroes, 0, seed_value, shuffle_decks)
	var overlord := PlayerState.new()
	overlord.index = OVERLORD
	overlord.name = "Повелитель"
	overlord.hp = 99
	overlord.max_hp = 99
	for lane in LANES:
		overlord.lands.append({"type": "", "flipped": false, "art": lane + 1,
			"frozen": false, "override": "", "override_until": -1, "flip_until": -1})
	players.append(overlord)
	_defer_win = false
	dark_barriers.clear()
	dark_enter_effect = Callable()
	dark_movement = DarkMovement.new(self)
	dark_overlord_id = ""
	dark_difficulty = {}
	dark_curses.clear()
	dark_curse_discard.clear()
	dark_curse_stack.clear()
	dark_curse_replay_stack.clear()
	dark_curse_reveals_remaining = 0
	dark_held_curses.clear()
	dark_due_curses.clear()
	dark_attack_curses.clear()
	dark_ward_curses.clear()
	dark_protection_curses.clear()
	dark_damage_curses.clear()
	dark_damage_contexts.clear()
	dark_destroyed_lanes.clear()
	darklings.clear()


## Installs the selected physical army and shuffled curse and barrier decks.
func configure_overlord(catalog: Dictionary, overlord_id: String, difficulty_id: String) -> void:
	assert(phase == "setup" and dark_overlord_id == "", "DarkLands overlord must be configured once during setup")
	var prepared := DarkSetup.create(catalog, overlord_id, difficulty_id, rng)
	var creatures := {}
	for data: Dictionary in catalog["army_creatures"]:
		creatures[data["id"]] = data
	for id: String in prepared["army"]:
		assert(creatures.has(id), "Missing DarkLands creature: " + id)
		var creature = DarkCard.new(_next_uid, creatures[id], OVERLORD)
		_cards[_next_uid] = creature
		_next_uid += 1
		players[OVERLORD].deck.append(creature)
	for data: Dictionary in catalog["darklings"]:
		for i in int(data["copies"]):
			var darkling = DarkCard.new(_next_uid, data, OVERLORD)
			_cards[_next_uid] = darkling
			_next_uid += 1
			darklings.append(darkling)
	dark_barriers = prepared["barriers"]
	dark_curses = prepared["curses"]
	dark_overlord_id = overlord_id
	for difficulty: Dictionary in catalog["difficulty_cards"]:
		if difficulty["id"] == difficulty_id:
			dark_difficulty = difficulty.duplicate(true)
			break
	assert(not dark_difficulty.is_empty(), "Missing DarkLands difficulty: " + difficulty_id)
	dark_enter_effect = _dark_card_enter_land


func _dark_card_enter_land(creature: CardInst, lane: int) -> void:
	await DarkCreatureEffects.enter_land(self, creature, lane)


func summon_army(lane: int = DarkMovement.PORTAL) -> bool:
	assert(lane >= DarkMovement.MOAT and lane <= DarkMovement.PORTAL, "Invalid DarkLands summon lane")
	if dark_lanes[lane] != null:
		push_error("Cannot summon a DarkLands creature onto an occupied land")
		return false
	var ps: PlayerState = players[OVERLORD]
	if ps.deck.is_empty():
		var discarded := ps.discard.filter(func(c): return c is DarkCard and c.dark_id != "shadow")
		for c in discarded:
			ps.discard.erase(c)
			ps.deck.append(c)
		_shuffle(ps.deck)
	if ps.deck.is_empty():
		await _log("Колода Армии и сброс существ Повелителя пусты.")
		return true
	await place_dark_creature(ps.deck.back(), lane)
	return true


func summon_darkling(lane: int) -> void:
	assert(lane >= DarkMovement.MOAT and lane <= DarkMovement.PORTAL, "Invalid Darkling summon lane")
	if dark_lanes[lane] != null:
		push_error("Cannot summon a Darkling onto an occupied land")
		return
	if darklings.is_empty():
		await _log("Все Теневые уже в игре.")
		return
	await place_dark_creature(darklings.pop_back(), lane)


func place_dark_creature(creature: CardInst, lane: int) -> void:
	assert(lane >= DarkMovement.MOAT and lane <= DarkMovement.PORTAL, "Invalid DarkLands placement")
	if dark_lanes[lane] != null:
		push_error("Cannot place a creature onto an occupied DarkLands land")
		return
	darklings.erase(creature)
	await _put_creature(OVERLORD, creature, lane)
	if phase == "over" or dark_lanes[lane] != creature or _palace_blocks(OVERLORD, lane):
		return
	await DarkCreatureEffects.enter_play(self, creature, lane)
	if phase != "over" and dark_lanes[lane] == creature \
			and not players[OVERLORD].lands[lane]["flipped"]:
		await _dark_card_enter_land(creature, lane)
	await _check_state()


func move_dark_to(creature: CardInst, lane: int) -> void:
	var location := where(creature.uid)
	if location["zone"] != "creature" or location["p"] != OVERLORD:
		return
	if dark_lanes[lane] != null:
		push_error("Cannot move a DarkLands creature onto an occupied land")
		return
	await move_creature(OVERLORD, location["lane"], lane)
	if phase != "over" and dark_lanes[lane] == creature \
			and not players[OVERLORD].lands[lane]["flipped"]:
		await _dark_card_enter_land(creature, lane)
	await _check_state()


func _leave_play(c: CardInst, side: int, lane: int, kind: String, reason: String,
		dest := "discard", host: CardInst = null) -> void:
	if kind == "creature" and reason == "destroy" and not dark_destroyed_lanes.has(lane):
		dark_destroyed_lanes.append(lane)
	if c is DarkCard and c.dark_id == "shadow":
		await super._leave_play(c, side, lane, kind, reason, "removed")
		players[c.owner].removed.erase(c)
		darklings.append(c)
		return
	await super._leave_play(c, side, lane, kind, reason, dest, host)


func _copy_card(original: CardInst, into: CardInst = null) -> CardInst:
	if original is DarkCard and into == null:
		var definition := original.def()
		into = DarkCard.new(original.uid, {
			"id": original.dark_id,
			"name": definition["name"],
			"attack": definition["atk"],
			"defense": definition["def"],
			"image": definition["image"],
		}, original.owner)
	return super._copy_card(original, into)


func clone():
	if dark_enter_effect.is_valid() and dark_enter_effect != Callable(self, "_dark_card_enter_land"):
		push_error("Cannot clone a DarkLands game with an external entry-effect handler")
		return null
	var copy = super.clone()
	copy._defer_win = _defer_win
	copy.dark_overlord_id = dark_overlord_id
	copy.dark_difficulty = dark_difficulty.duplicate(true)
	copy.dark_barriers = dark_barriers.duplicate()
	copy.dark_curses = dark_curses.duplicate()
	copy.dark_curse_discard = dark_curse_discard.duplicate()
	copy.dark_curse_stack = dark_curse_stack.duplicate()
	copy.dark_curse_replay_stack = dark_curse_replay_stack.duplicate(true)
	copy.dark_curse_reveals_remaining = dark_curse_reveals_remaining
	copy.dark_held_curses = dark_held_curses.duplicate()
	copy.dark_due_curses = dark_due_curses.duplicate()
	copy.dark_attack_curses = dark_attack_curses.duplicate()
	copy.dark_ward_curses = dark_ward_curses.duplicate()
	copy.dark_protection_curses = dark_protection_curses.duplicate()
	copy.dark_damage_curses = dark_damage_curses.duplicate()
	copy.dark_damage_contexts = dark_damage_contexts.duplicate(true)
	copy.dark_destroyed_lanes = dark_destroyed_lanes.duplicate()
	copy.darklings = darklings.map(func(c): return copy.card(c.uid))
	copy.dark_movement = DarkMovement.new(copy)
	if dark_enter_effect.is_valid():
		copy.dark_enter_effect = Callable(copy, "_dark_card_enter_land")
	return copy


func state_hash() -> int:
	return hash(var_to_str([super.state_hash(), dark_overlord_id, dark_difficulty,
		dark_barriers, dark_curses, dark_curse_discard, dark_curse_stack, dark_curse_replay_stack,
		dark_curse_reveals_remaining,
		dark_held_curses, dark_due_curses,
		dark_attack_curses, dark_ward_curses,
		dark_protection_curses, dark_damage_curses, dark_damage_contexts, dark_destroyed_lanes,
		darklings.map(func(c): return c.uid), _defer_win]))


func undo_clean(point: Dictionary) -> bool:
	var clean := super.undo_clean(point)
	var saved = point["copy"]
	return clean and dark_curses == saved.dark_curses and dark_barriers == saved.dark_barriers


func undo_to(point: Dictionary) -> void:
	var saved = point["copy"]
	super.undo_to(point)
	_defer_win = saved._defer_win
	dark_overlord_id = saved.dark_overlord_id
	dark_difficulty = saved.dark_difficulty.duplicate(true)
	dark_barriers = saved.dark_barriers.duplicate()
	dark_curses = saved.dark_curses.duplicate()
	dark_curse_discard = saved.dark_curse_discard.duplicate()
	dark_curse_stack = saved.dark_curse_stack.duplicate()
	dark_curse_replay_stack = saved.dark_curse_replay_stack.duplicate(true)
	dark_curse_reveals_remaining = saved.dark_curse_reveals_remaining
	dark_held_curses = saved.dark_held_curses.duplicate()
	dark_due_curses = saved.dark_due_curses.duplicate()
	dark_attack_curses = saved.dark_attack_curses.duplicate()
	dark_ward_curses = saved.dark_ward_curses.duplicate()
	dark_protection_curses = saved.dark_protection_curses.duplicate()
	dark_damage_curses = saved.dark_damage_curses.duplicate()
	dark_damage_contexts = saved.dark_damage_contexts.duplicate(true)
	dark_destroyed_lanes = saved.dark_destroyed_lanes.duplicate()
	darklings = saved.darklings.map(func(c): return card(c.uid))


func start_game() -> void:
	push_error("DarkLands round controller and card effects are not connected")


func cmd_end_turn(_p: int) -> void:
	push_error("DarkLands curse and fight phases are not connected")


func cmd_begin_attack(_p: int) -> void:
	push_error("DarkLands curse and fight phases are not connected")


func cmd_attack(_p: int, _lane: int) -> void:
	push_error("DarkLands curse and fight phases are not connected")


func cmd_start_turn() -> void:
	push_error("DarkLands rounds must use the DarkLands round controller")


## Combat is not connected yet, so the phase stops at curse_complete.
func begin_curse_phase() -> bool:
	if phase != "main":
		push_error("DarkLands curse phase must follow planning")
		return false
	if dark_overlord_id == "" or dark_difficulty.is_empty():
		push_error("DarkLands overlord and difficulty must be configured before resolving curses")
		return false
	phase = "curse"
	dark_due_curses = dark_held_curses
	dark_held_curses = []
	dark_curse_reveals_remaining = 3 if not dark_due_curses.is_empty() else 1
	if dark_overlord_id == "three_little_fates" \
			and DarkRules.threat_state(dark_difficulty, players[OVERLORD].hp)["dire_threat"]:
		dark_curse_reveals_remaining += 1
	for entry in in_play():
		var creature = entry[0]
		if entry[2] == "creature" and creature is DarkCard and creature.dark_id == "black_cats" \
				and not creature.lost_abilities:
			dark_curse_reveals_remaining += 1
	return await continue_curse_phase()


func continue_curse_phase() -> bool:
	if phase != "curse" or not dark_curse_stack.is_empty():
		push_error("DarkLands curse phase cannot be continued in its current state")
		return false
	while dark_curse_reveals_remaining > 0 and phase != "over":
		if not await resolve_next_curse():
			return false
		dark_curse_reveals_remaining -= 1
	if phase != "over":
		dark_curse_discard.append_array(dark_due_curses)
		dark_due_curses.clear()
		phase = "curse_complete"
	return true


func resolve_next_curse() -> bool:
	if phase != "curse" or not dark_curse_stack.is_empty():
		push_error("A top-level DarkLands curse cannot be revealed in the current state")
		return false
	return await _resolve_curse_from_deck()


func resolve_additional_curse() -> bool:
	if phase != "curse" or dark_curse_stack.is_empty():
		push_error("An additional DarkLands curse requires an active curse")
		return false
	return await _resolve_curse_from_deck()


func _resolve_curse_from_deck() -> bool:
	if dark_overlord_id == "" or dark_difficulty.is_empty():
		push_error("DarkLands overlord and difficulty must be configured before resolving curses")
		return false
	if dark_curses.is_empty():
		push_error("The DarkLands curse deck is empty")
		return false
	var id: String = dark_curses.back()
	if not DarkCurses.SUPPORTED.has(id):
		push_error("DarkLands curse effect is not implemented: " + id)
		return false
	dark_curses.pop_back()
	return await _resolve_selected_curse(id)


func replay_discarded_curses(count: int) -> bool:
	if phase != "curse" or dark_curse_stack.is_empty() or count < 0:
		push_error("Discarded DarkLands curses can only be replayed by an active curse")
		return false
	var available := dark_curse_discard.duplicate()
	var selected := []
	for i in mini(count, available.size()):
		selected.append(available.pop_at(rng.randi_range(0, available.size() - 1)))
	for id: String in selected:
		if not DarkCurses.SUPPORTED.has(id):
			push_error("DarkLands curse effect is not implemented: " + id)
			return false
	for id in selected:
		dark_curse_discard.erase(id)
	dark_curse_replay_stack.append(selected)
	while not selected.is_empty() and phase != "over":
		var id: String = selected.pop_front()
		if not await _resolve_selected_curse(id):
			return false
	if phase == "over":
		dark_curse_discard.append_array(selected)
	dark_curse_replay_stack.pop_back()
	return true


func _resolve_selected_curse(id: String) -> bool:
	dark_curse_stack.append(id)
	if not await DarkCurses.resolve(self, id):
		return false
	if id == "curse_04":
		dark_held_curses.append(id)
	else:
		dark_curse_discard.append(id)
	dark_curse_stack.pop_back()
	return true


func clear_dark_round_curses() -> void:
	dark_attack_curses.clear()
	dark_ward_curses.clear()
	dark_protection_curses.clear()
	dark_damage_curses.clear()
	for creature in _cards.values():
		creature.flags.erase("ward")
		creature.flags.erase("dark_ward_spent")


func teams() -> bool:
	return false


func three() -> bool:
	return false


func duel() -> bool:
	return false


func team(p: int) -> int:
	return OVERLORD if p == OVERLORD else 0


func teammate(p: int) -> int:
	return 1 - p if HEROES.has(p) else -1


func team_of(p: int) -> Array:
	return [p, 1 - p] if HEROES.has(p) else [OVERLORD]


func opp(p: int) -> int:
	return OVERLORD if HEROES.has(p) else 0


func foes(p: int) -> Array:
	return [OVERLORD] if HEROES.has(p) else HEROES.duplicate()


func foe_to_hit(p: int, prompt: String) -> int:
	return await pick_foe(p, prompt)


func across(p: int, lane: int) -> Array:
	return [OVERLORD if HEROES.has(p) else 0, lane]


func facing(p: int, lane: int, q: int, ql: int) -> bool:
	return p != q and lane == ql and (p == OVERLORD or q == OVERLORD)


func on_lane(_p: int, lane: int, _q: int, ql: int) -> bool:
	return lane == ql


func lane_spots(_p: int, lane: int) -> Array:
	return [[0, lane], [1, lane], [OVERLORD, lane]]


func is_first_turn() -> bool:
	return false


func mode_attack_bonus(p: int, lane: int, creature: CardInst) -> int:
	if p != OVERLORD:
		return 0
	var bonus := -3 if players[OVERLORD].lands[lane]["frozen"] else 0
	if not dark_attack_curses.is_empty():
		bonus += DarkCurses.attack_bonus(self)
	if creature is DarkCard and not creature.lost_abilities \
			and DarkCreatureEffects.ATTACK_BONUS_CARDS.has(creature.dark_id):
		assert(not dark_difficulty.is_empty(), "DarkLands difficulty is required for creature abilities")
		var threat := DarkRules.threat_state(dark_difficulty, players[OVERLORD].hp)
		var hands := [players[0].hand.size(), players[1].hand.size()]
		bonus += DarkCreatureEffects.attack_bonus(creature.dark_id, threat, creature.damage,
			hands, dark_curse_discard.size())
	return bonus


func mode_leave_effect(creature: CardInst, side: int, lane: int, reason: String, _info: Dictionary) -> void:
	await DarkCreatureEffects.leave_play(self, creature, side, lane, reason)


func mode_creature_defeated(_killer: CardInst, killer_side: int, victim: CardInst,
		_victim_side: int, _lane: int, excess_damage: int) -> void:
	if killer_side != OVERLORD or excess_damage <= 0 or not HEROES.has(victim.owner):
		return
	for curse in dark_attack_curses:
		if curse == "curse_01" and phase != "over" \
				and DarkRules.threat_state(dark_difficulty, players[OVERLORD].hp)["dire_threat"]:
			await damage_player(victim.owner, excess_damage, null, {"kind": "effect", "p": OVERLORD})


func tokens(creature: CardInst, kind: String) -> int:
	var amount := super.tokens(creature, kind)
	if kind == "ward" and creature != null and not dark_ward_curses.is_empty():
		var location := where(creature.uid)
		if location["zone"] == "creature" and location["p"] == OVERLORD:
			var grants := DarkCurses.ward_grants(self, location["lane"])
			var spent: Dictionary = creature.flags.get("dark_ward_spent", {})
			for i in grants.size():
				amount += maxi(0, int(grants[i]) - int(spent.get(i, 0)))
	return amount


func mode_incoming_damage(side: int, lane: int, creature: CardInst, amount: int, _src: Dictionary) -> int:
	if amount > 0 and lane == DarkMovement.PORTAL and dark_protection_curses.has("curse_37") \
			and not players[OVERLORD].lands[lane]["flipped"]:
		return 0
	if amount <= 0:
		return amount
	if side == OVERLORD and creature is DarkCard and not creature.lost_abilities:
		if creature.dark_id == "mr_pisk" \
				or (creature.dark_id == "chameleon_temptress" and lane == DarkMovement.PORTAL \
					and not players[OVERLORD].lands[lane]["flipped"]):
			return 0
	var ward := tokens(creature, "ward")
	if ward <= 0:
		return amount
	var result := DarkCombat.ward_damage(ward, amount)
	var absorbed: int = amount - result["damage"]
	var own_ward := super.tokens(creature, "ward")
	var own_absorbed := mini(own_ward, absorbed)
	creature.flags["ward"] = own_ward - own_absorbed
	var remaining := absorbed - own_absorbed
	if remaining > 0:
		var grants := DarkCurses.ward_grants(self, lane)
		var spent: Dictionary = creature.flags.get("dark_ward_spent", {})
		for i in grants.size():
			var used := int(spent.get(i, 0))
			var from_grant := mini(remaining, maxi(0, int(grants[i]) - used))
			if from_grant > 0:
				spent[i] = used + from_grant
				remaining -= from_grant
		creature.flags["dark_ward_spent"] = spent
	return result["damage"]


## A multi-target ability or attack must keep one choice until it finishes.
## The future fight controller must check dark_event_allows_attack before attacking.
func begin_dark_damage_event(creature: CardInst, combat := false) -> bool:
	var location := where(creature.uid)
	if not creature is DarkCard or location["zone"] != "creature" or location["p"] != OVERLORD:
		push_error("A DarkLands damage event requires a dark creature in play")
		return false
	var target := await _dark_damage_target(combat)
	if target == -3:
		return false
	dark_damage_contexts.append({"uid": creature.uid, "combat": combat, "target": target})
	return true


func end_dark_damage_event(creature: CardInst) -> void:
	if dark_damage_contexts.is_empty() or dark_damage_contexts.back()["uid"] != creature.uid:
		push_error("DarkLands damage events must end in nesting order")
		return
	dark_damage_contexts.pop_back()


func dark_event_allows_attack(side: int) -> bool:
	if dark_damage_contexts.is_empty() or not dark_damage_contexts.back()["combat"]:
		push_error("A dark attack requires an active combat damage event")
		return false
	var target: int = dark_damage_contexts.back()["target"]
	return HEROES.has(side) and (target == -2 or target == side)


## -2 permits either hero, -1 permits none, -3 reports an invalid choice.
func _dark_damage_target(combat: bool) -> int:
	var low := dark_damage_curses.has("curse_05")
	var high := combat and dark_damage_curses.has("curse_17")
	if not low and not high:
		return -2
	var hp0: int = players[0].hp
	var hp1: int = players[1].hp
	if hp0 != hp1:
		if low and high:
			return -1
		return (0 if hp0 < hp1 else 1) if low else (0 if hp0 > hp1 else 1)
	var options := ["Игрок 1: " + players[0].name, "Игрок 2: " + players[1].name]
	var selected = await pick_option(HEROES[0], options,
		"Выберите соперника для урона Тёмного существа.")
	var index := options.find(selected)
	if index < 0:
		push_error("Invalid DarkLands damage target choice")
		return -3
	return HEROES[index]


func _dark_damage_amount(side: int, amount: int, creature: CardInst, combat: bool) -> int:
	if creature == null or amount <= 0 or phase == "over":
		return amount
	var context := {}
	if not dark_damage_contexts.is_empty() and dark_damage_contexts.back()["uid"] == creature.uid \
			and dark_damage_contexts.back()["combat"] == combat:
		context = dark_damage_contexts.back()
	else:
		var location := where(creature.uid)
		if not creature is DarkCard or location["zone"] != "creature" or location["p"] != OVERLORD:
			return amount
		var target := await _dark_damage_target(combat)
		if target == -3:
			return 0
		context = {"target": target}
	var target: int = context["target"]
	if target != -2 and target != side:
		return 0
	for curse in dark_damage_curses:
		if curse == "curse_17":
			amount *= 2
	return amount


## Dark creature effects and combat must pass the physical creature in src.card.
func damage_creature(side: int, lane: int, amount: int, src := {}) -> int:
	if players[side].creatures[lane] == null or amount <= 0 or phase == "over":
		return 0
	var source: CardInst = src.get("card")
	amount = await _dark_damage_amount(side, amount, source, src.get("kind") == "combat")
	return await super.damage_creature(side, lane, amount, src)


func damage_player(side: int, amount: int, source: CardInst = null, src := {}) -> int:
	var damage_source: CardInst = source if source != null else src.get("card")
	amount = await _dark_damage_amount(side, amount, damage_source, src.get("kind") == "combat")
	if side == OVERLORD and amount > 0 and phase != "over" \
			and (dark_protection_curses.has("curse_14") or dark_protection_curses.has("curse_04")) \
			and DarkRules.threat_state(dark_difficulty, players[OVERLORD].hp)["threat"]:
		await _log("Проклятие предотвращает урон Повелителю.")
		return 0
	var attacker: CardInst = source if source != null else effect_card
	var dealt := await super.damage_player(side, amount, source, src)
	if side == OVERLORD and dealt > 0 and attacker != null:
		for curse in dark_protection_curses:
			if curse != "curse_08" or phase == "over":
				continue
			var location := where(attacker.uid)
			if location["zone"] != "creature" or not HEROES.has(location["p"]):
				break
			var threat := DarkRules.threat_state(dark_difficulty, players[OVERLORD].hp)
			await damage_creature(location["p"], location["lane"], 12 if threat["threat"] else 6,
				{"kind": "effect", "p": OVERLORD})
	return dealt


func flip_land(side: int, lane: int, flipped: bool) -> void:
	if side != OVERLORD:
		await super.flip_land(side, lane, flipped)
		return
	var land: Dictionary = players[OVERLORD].lands[lane]
	if land["flipped"] == flipped:
		return
	if flipped and creature_text(OVERLORD, lane, "apple_bully") and is_foe(OVERLORD, turn_player):
		await _log("Яблочный задира не даёт перевернуть свою землю.")
		return
	land["flipped"] = flipped
	if not flipped:
		land["flip_until"] = -1
	await _emit({"type": "flip_land", "p": OVERLORD, "lane": lane, "flipped": flipped})
	var names := ["Ров", "Дорога", "Лес", "Портал"]
	await _log("%s: %s." % [names[lane], "лицом вниз" if flipped else "лицом вверх"])


## Invasion runs before the joint planning phase. The remaining phases are not
## yet connected, so the public start_game() remains disabled.
func begin_invasion() -> void:
	if phase != "setup" and phase != "round_end":
		push_error("DarkLands invasion cannot start in phase: " + phase)
		return
	if dark_overlord_id == "" or not dark_enter_effect.is_valid():
		push_error("DarkLands setup is incomplete")
		return
	if phase == "setup":
		for p in HEROES:
			await _hero_event(p, "setup")
			if phase == "over":
				return
	phase = "invasion"
	dark_destroyed_lanes.clear()
	if players[OVERLORD].lands.all(func(land): return land["flipped"]):
		for lane in LANES:
			await flip_land(OVERLORD, lane, false)
	await _burn_damage(OVERLORD)
	if phase == "over":
		return
	await advance_dark_creatures()
	if phase == "over":
		return
	if not await summon_army():
		return
	if phase != "over":
		await begin_planning()


## The round controller must install the DarkLands card-entry dispatcher first.
func advance_dark_creatures() -> void:
	if not dark_enter_effect.is_valid():
		push_error("DarkLands creature entry effects are not connected")
		return
	await dark_movement.advance_all()


func crushasaurus_signature(difficulty: Dictionary) -> void:
	if not dark_enter_effect.is_valid():
		push_error("DarkLands creature entry effects are not connected")
		return
	var threat := DarkRules.threat_state(difficulty, players[OVERLORD].hp)
	await dark_movement.crushasaurus(threat["threat"])


func dark_game_over() -> bool:
	return phase == "over"


func dark_enter_land(creature: CardInst, lane: int) -> void:
	await _emit({"type": "move", "p": OVERLORD, "uid": creature.uid, "from": lane + 1, "to": lane})
	await changed_lanes(creature, OVERLORD, lane + 1, lane)
	await left_lane(creature, OVERLORD, lane + 1, OVERLORD, lane)
	var location := where(creature.uid)
	if phase != "over" and location["zone"] == "creature" and location["p"] == OVERLORD \
			and location["lane"] == lane and not players[OVERLORD].lands[lane]["flipped"]:
		if not dark_enter_effect.is_valid():
			push_error("DarkLands creature entry effects are not connected")
			return
		await dark_enter_effect.call(creature, lane)


func dark_add_attack_tokens(creature: CardInst, amount: int) -> void:
	await add_atk_tokens(creature, amount)


func dark_breach(creature: CardInst) -> void:
	if dark_barriers.is_empty():
		winner = OVERLORD
		phase = "over"
		await _log("Существо прорвалось за Ров. Повелитель победил!")
		await _emit({"type": "game_over", "winner": winner}, true)
		return
	var barrier: String = dark_barriers.pop_back()
	await DarkBarriers.resolve(self, HEROES[0], OVERLORD, barrier)
	if phase == "over":
		return
	var location := where(creature.uid)
	if location["zone"] == "creature":
		var side := int(location["p"])
		var lane := int(location["lane"])
		players[side].creatures[lane] = null
		await _leave_play(creature, side, lane, "creature", "breach")
		await _check_state()


## Called by the future round controller after invasion completes.
func begin_planning() -> void:
	assert(phase == "invasion", "DarkLands planning must follow invasion")
	turn_number += 1
	entered_this_turn = 0
	for side in players.size():
		players[side].turn = {}
	phase = "main"
	for p in HEROES:
		turn_player = p
		await _prepare_turn(p)
		if phase == "over":
			return
	for p in HEROES:
		turn_player = p
		await super._start_turn(p, false, false)
		if phase == "over":
			return
	turn_player = HEROES[0]


## The local controller changes actors only between fully resolved commands.
func select_planning_player(p: int) -> void:
	assert(phase == "main" and HEROES.has(p), "Invalid DarkLands planning actor")
	turn_player = p


## The fight controller defers defeat checks until simultaneous lane damage
## and reactions have resolved.
func begin_simultaneous_lane() -> void:
	assert(not _defer_win and phase == "attack", "Invalid simultaneous lane")
	_defer_win = true


func end_simultaneous_lane() -> void:
	assert(_defer_win, "No simultaneous lane is being resolved")
	_defer_win = false
	await _check_win()


func _check_win() -> void:
	if phase == "over" or _defer_win:
		return
	var heroes_win: bool = players[OVERLORD].hp <= 0
	var heroes_lose: bool = players[0].hp <= 0 or players[1].hp <= 0
	if not heroes_win and not heroes_lose:
		return
	winner = 0 if heroes_win else OVERLORD
	phase = "over"
	await _log("Победа героев!" if heroes_win else "Повелитель победил!")
	await _emit({"type": "game_over", "winner": winner}, true)

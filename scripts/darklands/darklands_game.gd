extends "res://scripts/core/game.gd"
## Experimental game state for two allied heroes and the DarkLands overlord.
## Local menu and a custom illustrated table drive this model; network startup is not connected.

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
var _defer_combat_deaths := false
var _fight_participants: Array = []
var _fight_deaths := {}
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
var dark_planning_ready := [false, false]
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
	_defer_combat_deaths = false
	_fight_participants.clear()
	_fight_deaths.clear()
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
	dark_planning_ready = [false, false]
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
	if phase == "over" or dark_lanes[lane] != creature:
		return
	if not _palace_blocks(OVERLORD, lane):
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
	await _check_state()


func _moved_to_dark_land(creature: CardInst, lane: int) -> void:
	if creature != null and phase != "over" and dark_lanes[lane] == creature \
			and not players[OVERLORD].lands[lane]["flipped"]:
		await _dark_card_enter_land(creature, lane)


func move_creature(side: int, from: int, to: int) -> void:
	var creature: CardInst = players[side].creatures[from]
	await super.move_creature(side, from, to)
	if side == OVERLORD and from != to:
		await _moved_to_dark_land(creature, to)


func swap_creatures(side: int, a: int, b: int) -> void:
	var first: CardInst = players[side].creatures[a]
	var second: CardInst = players[side].creatures[b]
	await super.swap_creatures(side, a, b)
	if side == OVERLORD and a != b and first != null and second != null:
		await _moved_to_dark_land(first, b)
		await _moved_to_dark_land(second, a)


func take_control(from_side: int, from_lane: int, to_side: int, to_lane: int) -> void:
	var creature: CardInst = players[from_side].creatures[from_lane]
	await super.take_control(from_side, from_lane, to_side, to_lane)
	if to_side == OVERLORD and (from_side != to_side or from_lane != to_lane):
		await _moved_to_dark_land(creature, to_lane)


func _leave_play(c: CardInst, side: int, lane: int, kind: String, reason: String,
		dest := "discard", host: CardInst = null) -> void:
	if kind == "creature" and reason == "destroy" and _defer_win and _fight_participants.has(c.uid):
		_fight_deaths[c.uid] = {"p": side, "lane": lane, "ids": texts(c, side, kind, lane),
			"lost_abilities": c.lost_abilities, "ragepop": int(c.flags.get("ragepop", -1))}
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
	copy._defer_combat_deaths = _defer_combat_deaths
	copy._fight_participants = _fight_participants.duplicate()
	copy._fight_deaths = _fight_deaths.duplicate(true)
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
	copy.dark_planning_ready = dark_planning_ready.duplicate()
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
		dark_protection_curses, dark_damage_curses, dark_damage_contexts, dark_destroyed_lanes, dark_planning_ready,
		darklings.map(func(c): return c.uid), _defer_win, _defer_combat_deaths,
		_fight_participants, _fight_deaths]))


func undo_clean(point: Dictionary) -> bool:
	var clean := super.undo_clean(point)
	var saved = point["copy"]
	return clean and dark_curses == saved.dark_curses and dark_barriers == saved.dark_barriers


func undo_to(point: Dictionary) -> void:
	var saved = point["copy"]
	super.undo_to(point)
	_defer_win = saved._defer_win
	_defer_combat_deaths = saved._defer_combat_deaths
	_fight_participants = saved._fight_participants.duplicate()
	_fight_deaths = saved._fight_deaths.duplicate(true)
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
	dark_planning_ready = saved.dark_planning_ready.duplicate()
	darklings = saved.darklings.map(func(c): return card(c.uid))


func start_game() -> void:
	push_error("DarkLands round controller and card effects are not connected")


func cmd_end_turn(p: int) -> void:
	_record({"t": "end", "p": p})
	if phase != "main" or not HEROES.has(p) or p != turn_player or dark_planning_ready[p] \
			or dark_overlord_id == "" or dark_difficulty.is_empty():
		push_error("Cannot confirm DarkLands planning for this player")
	else:
		dark_planning_ready[p] = true
		await _log("%s готов к фазе проклятий." % players[p].name)
		if dark_planning_ready.all(func(ready): return ready):
			await advance_dark_round()
	await _end_call()


func cmd_begin_attack(_p: int) -> void:
	push_error("DarkLands combat begins after both heroes confirm planning")


func cmd_attack(_p: int, _lane: int) -> void:
	push_error("DarkLands combat resolves automatically by shared lane")


func cmd_start_turn() -> void:
	push_error("DarkLands rounds must use the DarkLands round controller")


func advance_dark_round() -> void:
	if phase != "main" or not dark_planning_ready.all(func(ready): return ready):
		push_error("Both heroes must confirm planning before advancing the DarkLands round")
		return
	if not await begin_curse_phase() or phase == "over":
		return
	if not await begin_fight_phase() or phase == "over":
		return
	if not await finish_dark_round() or phase == "over":
		return
	await begin_invasion()


## The controller starts combat after all curses have resolved.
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
	await _emit({"type": "curse_reveal", "id": id})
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


func _palace_blocks(p: int, lane: int) -> bool:
	for side in foes(p):
		if spot_building_text(p, lane, "palace_of_bone", side):
			return true
	return false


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


func mode_creature_defeated(killer: CardInst, killer_side: int, victim: CardInst,
		_victim_side: int, _lane: int, excess_damage: int) -> void:
	if killer_side != OVERLORD or not HEROES.has(victim.owner):
		return
	var lost: bool = _fight_deaths.get(killer.uid, {}).get("lost_abilities", killer.lost_abilities)
	if killer is DarkCard and killer.dark_id == "slizerantula" and not lost:
		await random_discard(victim.owner, 1)
	for curse in dark_attack_curses:
		if curse == "curse_01" and excess_damage > 0 and phase != "over" \
				and DarkRules.threat_state(dark_difficulty, players[OVERLORD].hp)["dire_threat"]:
			await damage_player(victim.owner, excess_damage, null, {"kind": "effect", "p": OVERLORD})


func mode_absent_creature_defeated(killer: CardInst, victim: CardInst, victim_side: int,
		lane: int, excess_damage: int) -> void:
	if not _defer_win or not _fight_deaths.has(killer.uid):
		return
	var defeated: Dictionary = _fight_deaths[killer.uid]
	var killer_side: int = defeated["p"]
	if not is_foe(killer_side, victim_side):
		return
	var previous_turn := turn_player
	turn_player = killer_side
	await mode_creature_defeated(killer, killer_side, victim, victim_side, lane, excess_damage)
	for id: String in defeated["ids"]:
		await run_hook("killed_" + id, [killer, killer_side, defeated["lane"], victim, victim_side, lane])
	if defeated["ragepop"] == turn_number:
		await _log("Тотем ярости: %s берёт карту." % players[killer_side].name)
		await _draw(killer_side)
	turn_player = previous_turn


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
func begin_dark_damage_event(creature: CardInst, combat := false) -> bool:
	var location := where(creature.uid)
	if location["zone"] != "creature" or location["p"] != OVERLORD:
		push_error("A DarkLands damage event requires a dark creature in play")
		return false
	var target := await _dark_damage_target(creature, combat)
	if target == -3:
		return false
	dark_damage_contexts.append({"uid": creature.uid, "combat": combat, "target": target,
		"restrict_attack": combat and dark_damage_curses.has("curse_17")})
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
	if target == -1:
		return HEROES.has(side) and not dark_damage_contexts.back()["restrict_attack"]
	return HEROES.has(side) and (not dark_damage_contexts.back()["restrict_attack"] \
		or target == -2 or target == side)


## -2 permits either hero, -1 permits none, -3 reports an invalid choice.
func _dark_damage_target(creature: CardInst, combat: bool) -> int:
	var low := dark_damage_curses.has("curse_05")
	var high: bool = (combat and dark_damage_curses.has("curse_17")) \
		or (creature is DarkCard and creature.dark_id == "port_rat_pirate" and not creature.lost_abilities)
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
		if location["zone"] != "creature" or location["p"] != OVERLORD:
			return amount
		if dark_damage_curses.has("curse_05") and not HEROES.has(side):
			return 0
		var target := await _dark_damage_target(creature, combat)
		if target == -3:
			return 0
		context = {"target": target}
	var target: int = context["target"]
	if target != -2 and target != side:
		return 0
	var location := where(creature.uid)
	if creature is DarkCard and creature.dark_id == "chameleon_temptress" \
			and not creature.lost_abilities and location["zone"] == "creature" \
			and location["p"] == OVERLORD and location["lane"] == DarkMovement.PORTAL \
			and not players[OVERLORD].lands[DarkMovement.PORTAL]["flipped"]:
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


## Invasion runs before the joint planning phase; public startup remains disabled.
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


## Starts joint planning after invasion completes.
func begin_planning() -> void:
	assert(phase == "invasion", "DarkLands planning must follow invasion")
	turn_number += 1
	dark_planning_ready = [false, false]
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


func can_move_mr_pisk(p: int, uid: int, destination: int) -> bool:
	if not HEROES.has(p) or p != turn_player or phase != "main" or dark_difficulty.is_empty() \
			or dark_planning_ready[p] \
			or not dark_enter_effect.is_valid() or destination < 0 or destination >= LANES \
			or dark_lanes[destination] != null or not _lane_open(destination):
		return false
	var creature: CardInst = card(uid)
	if not creature is DarkCard or creature.dark_id != "mr_pisk" or creature.lost_abilities:
		return false
	var location := where(uid)
	return location["zone"] == "creature" and location["p"] == OVERLORD \
		and not silenced(OVERLORD, location["lane"])


func legal_commands(p: int) -> Array:
	if not HEROES.has(p) or p != turn_player or phase != "main":
		return []
	if dark_planning_ready[p]:
		return [{"cmd": "cancel_ready"}, {"cmd": "select_hero", "player": 1 - p}]
	var commands := super.legal_commands(p)
	commands = commands.filter(func(command): return command["cmd"] != "begin_attack")
	commands.append({"cmd": "select_hero", "player": 1 - p})
	for creature in dark_lanes:
		if creature == null:
			continue
		for lane in LANES:
			if can_move_mr_pisk(p, creature.uid, lane):
				commands.append({"cmd": "move_mr_pisk", "uid": creature.uid, "lane": lane})
	return commands


func _run_command(p: int, command: Dictionary) -> void:
	if phase == "main" and HEROES.has(p) and p == turn_player:
		if command.get("cmd") == "select_hero":
			var other := int(command.get("player", -1))
			if other != 1 - p:
				push_error("Invalid DarkLands planning player")
				return
			select_planning_player(other)
			return
		if command.get("cmd") == "cancel_ready":
			if not dark_planning_ready[p]:
				push_error("This DarkLands player has not confirmed planning")
				return
			dark_planning_ready[p] = false
			await _log("%s отменяет готовность." % players[p].name)
			return
		if dark_planning_ready[p] and command.get("cmd") != "concede":
			push_error("Cancel DarkLands readiness before taking another action")
			return
	elif command.get("cmd") == "select_hero" or command.get("cmd") == "cancel_ready":
		push_error("Cannot change DarkLands planning readiness in this phase")
		return
	if command.get("cmd") != "move_mr_pisk":
		await super._run_command(p, command)
		return
	var uid := int(command.get("uid", -1))
	var destination := int(command.get("lane", -1))
	if not can_move_mr_pisk(p, uid, destination):
		push_error("Cannot move Mr. Pisk with the requested command")
		return
	var creature := card(uid)
	await lose_hp(p, 4, "Мистер Писк")
	if phase == "over":
		return
	if not can_move_mr_pisk(p, uid, destination):
		push_error("Mr. Pisk or the destination changed while paying the cost")
		return
	await move_dark_to(creature, destination)


## The round controller can start combat after the curse phase.
func begin_fight_phase() -> bool:
	if phase != "curse_complete":
		push_error("DarkLands fight must follow the completed curse phase")
		return false
	phase = "attack"
	await _emit({"type": "phase", "phase": phase})
	for side in HEROES:
		turn_player = side
		await _hero_event(side, "battle")
		await _trigger_own(side, "battle_")
		await _check_state()
		if phase == "over":
			return true
		await _notify("on_battle_", [side])
		await _check_state()
		if phase == "over":
			return true
	for lane in LANES:
		if not await _fight_dark_lane(lane):
			return false
		if phase == "over":
			return true
	phase = "fight_complete"
	await _emit({"type": "phase", "phase": phase})
	return true


func finish_dark_round() -> bool:
	if phase != "fight_complete":
		push_error("DarkLands round can only end after combat")
		return false
	phase = "round_cleanup"
	await _emit({"type": "phase", "phase": phase})
	for side in HEROES + [OVERLORD]:
		turn_player = side
		await _end_turn_effects(side)
		if phase == "over":
			return true
	for side in HEROES + [OVERLORD]:
		turn_player = side
		await _end_turn_cleanup(side)
		if phase == "over":
			return true
	clear_dark_round_curses()
	await _check_state()
	if phase == "over":
		return true
	turn_player = HEROES[0]
	phase = "round_end"
	await _emit({"type": "phase", "phase": phase})
	return true


func _dark_lane_attacker(side: int, lane: int, target: CardInst) -> bool:
	var creature: CardInst = players[side].creatures[lane]
	if creature == null or creature.exhausted or silenced(side, lane) or not _lane_open(lane):
		return false
	if creature.def().get("no_attack", false) and not creature.lost_abilities:
		return false
	if target != null and not can_be_attacked(OVERLORD, lane):
		return false
	return target != null or not hero_shielded(OVERLORD)


func _fight_dark_lane(lane: int) -> bool:
	var dark: CardInst = dark_lanes[lane]
	var attack_event: CardInst = null
	var dark_attacks: bool = dark != null and not dark.exhausted and not silenced(OVERLORD, lane) \
		and (not dark.def().get("no_attack", false) or dark.lost_abilities)
	if dark_attacks:
		if not await begin_dark_damage_event(dark, true):
			return false
		attack_event = dark
		var has_target := false
		for side in HEROES:
			if dark_event_allows_attack(side) and (players[side].creatures[lane] == null \
					or can_be_attacked(side, lane)):
				has_target = true
		if has_target:
			turn_player = OVERLORD
			for id: String in texts(dark, OVERLORD, "creature", lane):
				await run_hook("attack_" + id, [dark, OVERLORD, lane])
			await _check_state()
			if phase == "over":
				end_dark_damage_event(attack_event)
				return true
			has_target = dark_lanes[lane] == dark
		if has_target and dark is DarkCard and dark.dark_id == "gur_equation" and not dark.lost_abilities:
			if not await _hydra_attack(dark, lane):
				end_dark_damage_event(attack_event)
				return false
			if phase == "over":
				end_dark_damage_event(attack_event)
				return true

	var attacking := [null, null]
	for side in HEROES:
		dark = dark_lanes[lane]
		if not _dark_lane_attacker(side, lane, dark):
			continue
		turn_player = side
		var creature: CardInst = players[side].creatures[lane]
		creature.exhausted = true
		creature.flooped = false
		for id: String in texts(creature, side, "creature", lane):
			await run_hook("attack_" + id, [creature, side, lane])
		await _check_state()
		if phase == "over":
			if attack_event != null:
				end_dark_damage_event(attack_event)
			return true
		if players[side].creatures[lane] == creature:
			attacking[side] = creature

	dark = dark_lanes[lane]
	dark_attacks = dark != null and not dark.exhausted and not silenced(OVERLORD, lane) \
		and (not dark.def().get("no_attack", false) or dark.lost_abilities)
	if attack_event != null and (dark != attack_event or not dark_attacks):
		end_dark_damage_event(attack_event)
		attack_event = null
	var defenders := [players[0].creatures[lane], players[1].creatures[lane]]
	var hero_attack := [0, 0]
	var dark_attack := [0, 0]
	var dark_targets := [false, false]
	if dark_attacks and attack_event == null:
		if not await begin_dark_damage_event(dark, true):
			return false
		attack_event = dark
	for side in HEROES:
		turn_player = side
		var attacker: CardInst = attacking[side]
		if attacker != null and players[side].creatures[lane] == attacker:
			if dark == null:
				await _hero_event(side, "attack_empty", [attacker, lane])
			hero_attack[side] = combat_atk(side, lane, dark, lane, true)
		if dark_attacks and dark_event_allows_attack(side) \
				and (defenders[side] == null or can_be_attacked(side, lane)):
			dark_targets[side] = true
			dark_attack[side] = combat_atk(OVERLORD, lane, defenders[side], lane, true)

	_fight_participants.clear()
	_fight_deaths.clear()
	for creature in attacking + [dark]:
		if creature != null and not _fight_participants.has(creature.uid):
			_fight_participants.append(creature.uid)
	begin_simultaneous_lane()
	_defer_combat_deaths = true
	var hero_dealt := [0, 0]
	var dark_dealt := [0, 0]
	for side in HEROES:
		var attacker: CardInst = attacking[side]
		if attacker == null or players[side].creatures[lane] != attacker:
			continue
		turn_player = side
		if dark == null:
			await _emit({"type": "attack", "p": side, "lane": lane, "uid": attacker.uid,
				"target": "player", "target_player": OVERLORD})
			hero_dealt[side] = await damage_player(OVERLORD, hero_attack[side], attacker,
				{"kind": "combat", "p": side})
		elif dark_lanes[lane] == dark:
			await _emit({"type": "attack", "p": side, "lane": lane, "uid": attacker.uid,
				"target": "creature", "target_uid": dark.uid})
			hero_dealt[side] = await damage_creature(OVERLORD, lane, hero_attack[side],
				{"kind": "combat", "p": side, "card": attacker})
	for side in HEROES:
		if not dark_targets[side]:
			continue
		var defender: CardInst = defenders[side]
		if defender == null:
			await _emit({"type": "attack", "p": OVERLORD, "lane": lane, "uid": dark.uid,
				"target": "player", "target_player": side})
			dark_dealt[side] = await damage_player(side, dark_attack[side], dark,
				{"kind": "combat", "p": OVERLORD})
		elif players[side].creatures[lane] == defender:
			await _emit({"type": "attack", "p": OVERLORD, "lane": lane, "uid": dark.uid,
				"target": "creature", "target_uid": defender.uid})
			dark_dealt[side] = await damage_creature(side, lane, dark_attack[side],
				{"kind": "combat", "p": OVERLORD, "card": dark})
	_defer_combat_deaths = false
	if attack_event != null:
		end_dark_damage_event(attack_event)

	for side in HEROES:
		var attacker: CardInst = attacking[side]
		if attacker != null and players[side].creatures[lane] == attacker and hero_dealt[side] > 0:
			turn_player = side
			await _herbal(side, lane, attacker, hero_dealt[side])
			if dark == null:
				if int(attacker.flags.get("revelry", -1)) == turn_number:
					await damage_player(OVERLORD, 2, null, {"kind": "effect", "p": side})
				await _notify("on_hit_player_", [side, lane, attacker, OVERLORD, hero_dealt[side]])
			await _dark_dealt_hook(attacker, side, lane, OVERLORD, dark, hero_dealt[side])
		var defender: CardInst = defenders[side]
		if dark_dealt[side] > 0 and dark_lanes[lane] == dark:
			await _dark_dealt_hook(dark, OVERLORD, lane, side, defender, dark_dealt[side])
		if defender != null and players[side].creatures[lane] == defender \
				and dark_dealt[side] > 0 and hp_of(side, lane) > 0:
			for id: String in texts(defender, side, "creature", lane):
				await run_hook("hurt_" + id, [defender, side, lane, dark_dealt[side], dark])
		if dark != null and dark_lanes[lane] == dark and hero_dealt[side] > 0 \
				and hp_of(OVERLORD, lane) > 0:
			for id: String in texts(dark, OVERLORD, "creature", lane):
				await run_hook("hurt_" + id, [dark, OVERLORD, lane, hero_dealt[side], attacker])
	await _check_state()
	for side in HEROES:
		var creature: CardInst = defenders[side]
		if creature != null and players[side].creatures[lane] == creature \
				and dark != null and (attacking[side] == creature or dark_targets[side]):
			turn_player = side
			for id: String in texts(creature, side, "creature", lane):
				await run_hook("fought_" + id, [creature, side, lane])
	if dark != null and dark_lanes[lane] == dark \
			and (dark_targets.has(true) or attacking[0] != null or attacking[1] != null):
		for id: String in texts(dark, OVERLORD, "creature", lane):
			await run_hook("fought_" + id, [dark, OVERLORD, lane])
	if dark != null and (dark_targets.has(true) or attacking[0] != null or attacking[1] != null):
		await thaw(OVERLORD, lane)
	await _check_state()
	await end_simultaneous_lane()
	_fight_participants.clear()
	_fight_deaths.clear()
	return true


func _dark_dealt_hook(attacker: CardInst, side: int, lane: int, target_side: int,
		target: CardInst, amount: int) -> void:
	dealt_to = {"p": target_side, "lane": lane if target != null else -1, "card": target}
	for id: String in texts(attacker, side, "creature", lane):
		await run_hook("dealt_" + id, [attacker, side, lane, amount, "creature" if target != null else "player"])
	dealt_to = {}


func _hydra_attack(hydra: CardInst, lane: int) -> bool:
	if not await begin_dark_damage_event(hydra):
		return false
	var damage := atk_of(OVERLORD, lane)
	var targets := []
	for side in HEROES:
		for creature in players[side].creatures:
			if creature != null:
				targets.append(creature)
	begin_simultaneous_lane()
	_defer_combat_deaths = true
	for side in HEROES:
		await damage_player(side, damage, hydra, {"kind": "effect", "p": OVERLORD})
	for creature in targets:
		var location := where(creature.uid)
		if location["zone"] == "creature" and HEROES.has(location["p"]):
			await damage_creature(location["p"], location["lane"], damage,
				{"kind": "effect", "p": OVERLORD, "card": hydra})
	_defer_combat_deaths = false
	end_dark_damage_event(hydra)
	await _check_state()
	await end_simultaneous_lane()
	return true


## The fight controller defers defeat checks until simultaneous lane damage
## and reactions have resolved.
func begin_simultaneous_lane() -> void:
	assert(not _defer_win and phase == "attack", "Invalid simultaneous lane")
	_defer_win = true


func end_simultaneous_lane() -> void:
	assert(_defer_win, "No simultaneous lane is being resolved")
	_defer_win = false
	await _check_win()


func _check_state() -> void:
	if not _defer_combat_deaths:
		await super._check_state()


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

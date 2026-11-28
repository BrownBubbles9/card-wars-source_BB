extends RefCounted
## Dark Lands are indexed from the moat (0) to the portal (3).
## The host owns the lanes and resolves entry and breach effects synchronously.

const MOAT := 0
const PORTAL := 3

var _host: WeakRef
var host:
	get:
		return _host.get_ref()
var _contexts: Array[Dictionary] = []


func _init(p_host) -> void:
	assert(p_host != null and p_host.has_method("dark_enter_land") \
		and p_host.has_method("dark_breach") and p_host.has_method("dark_game_over"),
		"DarkLands movement requires entry, breach, and game-over handlers")
	_host = weakref(p_host)


## All creatures present at the start are advanced, starting at the moat.
## A creature pushed by another creature is not advanced a second time.
## Returns the creatures that actually moved, including any subsequently removed.
func advance_all(excluded_uids: Array = []) -> Array:
	var moved := {}
	_contexts.append(moved)
	var initial := []
	for creature in host.dark_lanes:
		if creature != null:
			initial.append(creature)
	for creature in initial:
		if host.dark_game_over():
			break
		var uid := int(creature["uid"])
		if not excluded_uids.has(uid) and not moved.has(uid):
			var lane := _find(uid)
			if lane >= 0:
				await _advance(lane)
	_contexts.pop_back()
	return moved.values()


## Nested movements are tracked by each active movement operation.
func advance(lane: int) -> Array:
	assert(lane >= MOAT and lane <= PORTAL, "Invalid DarkLands lane")
	var moved := {}
	_contexts.append(moved)
	if not host.dark_game_over() and host.dark_lanes[lane] != null:
		await _advance(lane)
	_contexts.pop_back()
	return moved.values()


## Crushasaurus's confirmed signature advances all creatures. The Threat bonus is
## applied once per moved creature still in play, after movement resolves.
func crushasaurus(threat: bool) -> void:
	assert(host.has_method("dark_add_attack_tokens"),
		"Crushasaurus's signature requires an attack-token handler")
	var moved := await advance_all()
	if not threat or host.dark_game_over():
		return
	for creature in moved:
		if _find(int(creature["uid"])) >= 0:
			await host.dark_add_attack_tokens(creature, 3)
			if host.dark_game_over():
				return


func _mark_moved(creature) -> void:
	for moved in _contexts:
		moved[int(creature["uid"])] = creature


func _find(uid: int) -> int:
	for lane in range(MOAT, PORTAL + 1):
		var creature = host.dark_lanes[lane]
		if creature != null and int(creature["uid"]) == uid:
			return lane
	return -1


func _advance(lane: int) -> void:
	var creature = host.dark_lanes[lane]
	var uid := int(creature["uid"])
	if lane == MOAT:
		_mark_moved(creature)
		await host.dark_breach(creature)
		if not host.dark_game_over() and _find(uid) >= 0:
			push_error("DarkLands breach handler did not remove the breaching creature")
		return

	# Resolve the creature ahead first. Its entry or breach effects can change
	# the board, including removing the creature that was about to move.
	while host.dark_lanes[lane - 1] != null and not host.dark_game_over():
		var ahead_uid := int(host.dark_lanes[lane - 1]["uid"])
		await _advance(lane - 1)
		if _find(uid) != lane or host.dark_game_over():
			return
		if host.dark_lanes[lane - 1] != null \
				and int(host.dark_lanes[lane - 1]["uid"]) == ahead_uid:
			push_error("DarkLands movement could not clear the destination")
			return
	if host.dark_game_over() or _find(uid) != lane:
		return
	host.dark_lanes[lane] = null
	host.dark_lanes[lane - 1] = creature
	_mark_moved(creature)
	await host.dark_enter_land(creature, lane - 1)

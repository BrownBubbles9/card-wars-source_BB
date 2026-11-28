extends "res://scripts/core/card_inst.gd"
## A physical DarkLands creature, with its definition kept per game.

var dark_id := ""
var _definition := {}


func _init(p_uid: int, data: Dictionary, p_owner: int) -> void:
	dark_id = String(data["id"])
	super(p_uid, "darklands_" + dark_id, p_owner)
	_definition = {
		"id": id,
		"name": data["name"],
		"kind": "creature",
		"land": "",
		"cost": 0,
		"atk": int(data["attack"]),
		"def": int(data["defense"]),
		"image": data["image"],
	}


func def() -> Dictionary:
	return _definition

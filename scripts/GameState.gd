extends Node

signal changed

const SAVE_VERSION: int = 1
const STARTING_HP: int = 20
const STARTING_GOLD: int = 0
const STARTING_LOCATION: String = "はじまりの村"
const STARTING_PLAYER_STATUS: String = "normal"
const STARTING_AREA_ALERT_STATE: String = "calm"
const STARTING_VILLAGE_REPUTATION: int = 0
const STARTING_GAME_CLEAR: bool = false
const STARTING_PLAYER_STATS: Dictionary = {
	"max_hp": 20,
	"attack": 3,
	"defense": 1,
	"speed": 1,
}
const MIN_VILLAGE_REPUTATION: int = -100
const MAX_VILLAGE_REPUTATION: int = 100
const VALID_PLAYER_STATUSES: Array = ["normal", "hostile", "restrained", "imprisoned", "fugitive", "combat", "dead"]
const VALID_AREA_ALERT_STATES: Array = ["calm", "suspicious", "hostile"]

var hp: int = STARTING_HP
var gold: int = STARTING_GOLD
var location: String = STARTING_LOCATION
var inventory: Array = []
var player_stats: Dictionary = STARTING_PLAYER_STATS.duplicate(true)
var current_enemy: Dictionary = {}
var encounter_state: Dictionary = {}
var player_status: String = STARTING_PLAYER_STATUS
var area_alert_state: String = STARTING_AREA_ALERT_STATE
var village_reputation: int = STARTING_VILLAGE_REPUTATION
var game_clear: bool = STARTING_GAME_CLEAR


func reset() -> void:
	# 新規ゲーム用の初期状態です。将来タイトル画面を作る時にも使えます。
	hp = STARTING_HP
	gold = STARTING_GOLD
	location = STARTING_LOCATION
	inventory = []
	player_stats = STARTING_PLAYER_STATS.duplicate(true)
	current_enemy = {}
	encounter_state = {}
	player_status = STARTING_PLAYER_STATUS
	area_alert_state = STARTING_AREA_ALERT_STATE
	village_reputation = STARTING_VILLAGE_REPUTATION
	game_clear = STARTING_GAME_CLEAR
	changed.emit()


func apply_ai_response(response: Dictionary) -> void:
	# AIから返ってきたJSONのうち、ゲーム状態に関わるキーだけを反映します。
	# OpenAI連携に置き換えても、この関数の入力形式を守ればUI側は変えずに済みます。
	hp = clampi(hp + int(response.get("hp_change", 0)), 0, _max_hp())
	gold = max(0, gold + int(response.get("gold_change", 0)))

	var items_add: Variant = response.get("items_add", [])
	if items_add is Array:
		var item_list: Array = items_add as Array
		for item in item_list:
			var item_name: String = str(item).strip_edges()
			if not item_name.is_empty():
				inventory.append(item_name)

	var next_location: String = str(response.get("location", "")).strip_edges()
	if not next_location.is_empty():
		location = next_location

	var status_updates: Variant = response.get("status_updates", {})
	if status_updates is Dictionary:
		var updates: Dictionary = status_updates as Dictionary
		_apply_status_updates(updates)

	if response.has("current_enemy"):
		var enemy_value: Variant = response.get("current_enemy", null)
		current_enemy = _valid_current_enemy(enemy_value)

	if response.has("encounter_state"):
		var encounter_value: Variant = response.get("encounter_state", null)
		encounter_state = _valid_encounter_state(encounter_value)

	if response.has("game_clear"):
		var game_clear_value: Variant = response.get("game_clear", STARTING_GAME_CLEAR)
		game_clear = _valid_bool(game_clear_value, game_clear)

	_normalize_combat_state()
	changed.emit()


func to_dict() -> Dictionary:
	# セーブやAIへの状態共有に使う、JSON化しやすい辞書です。
	return {
		"version": SAVE_VERSION,
		"hp": hp,
		"gold": gold,
		"location": location,
		"inventory": inventory,
		"player_stats": player_stats.duplicate(true),
		"current_enemy": null if current_enemy.is_empty() else current_enemy.duplicate(true),
		"encounter_state": null if encounter_state.is_empty() else encounter_state.duplicate(true),
		"player_status": player_status,
		"area_alert_state": area_alert_state,
		"village_reputation": village_reputation,
		"game_clear": game_clear,
	}


func load_from_dict(data: Dictionary) -> void:
	# ロード時は足りないキーがあっても初期値で補います。
	var stats_value: Variant = data.get("player_stats", STARTING_PLAYER_STATS)
	player_stats = _valid_player_stats(stats_value)
	hp = clampi(int(data.get("hp", STARTING_HP)), 0, _max_hp())
	gold = max(0, int(data.get("gold", STARTING_GOLD)))
	location = str(data.get("location", STARTING_LOCATION))
	inventory = []
	player_status = _valid_player_status(str(data.get("player_status", STARTING_PLAYER_STATUS)))
	area_alert_state = _valid_area_alert_state(str(data.get("area_alert_state", STARTING_AREA_ALERT_STATE)))
	village_reputation = _clamp_reputation(int(data.get("village_reputation", STARTING_VILLAGE_REPUTATION)))
	current_enemy = _valid_current_enemy(data.get("current_enemy", null))
	encounter_state = _valid_encounter_state(data.get("encounter_state", null))
	var game_clear_value: Variant = data.get("game_clear", STARTING_GAME_CLEAR)
	game_clear = _valid_bool(game_clear_value, STARTING_GAME_CLEAR)

	var saved_inventory: Variant = data.get("inventory", [])
	if saved_inventory is Array:
		var item_list: Array = saved_inventory as Array
		for item in item_list:
			var item_name: String = str(item).strip_edges()
			if not item_name.is_empty():
				inventory.append(item_name)

	_normalize_combat_state()
	changed.emit()


func _apply_status_updates(updates: Dictionary) -> void:
	var player_status_value: Variant = updates.get("player_status", null)
	if typeof(player_status_value) != TYPE_NIL:
		var next_player_status: String = _valid_player_status(str(player_status_value), "")
		if not next_player_status.is_empty():
			player_status = next_player_status

	var area_alert_value: Variant = updates.get("area_alert_state", null)
	if typeof(area_alert_value) != TYPE_NIL:
		var next_area_alert_state: String = _valid_area_alert_state(str(area_alert_value), "")
		if not next_area_alert_state.is_empty():
			area_alert_state = next_area_alert_state

	var reputation_value: Variant = updates.get("village_reputation", null)
	if typeof(reputation_value) != TYPE_NIL:
		village_reputation = _clamp_reputation(int(reputation_value))
		return

	var reputation_change_value: Variant = updates.get("village_reputation_change", 0)
	if typeof(reputation_change_value) != TYPE_NIL:
		var reputation_change: int = int(reputation_change_value)
		if reputation_change != 0:
			village_reputation = _clamp_reputation(village_reputation + reputation_change)


func _valid_player_status(value: String, fallback: String = STARTING_PLAYER_STATUS) -> String:
	var normalized: String = value.strip_edges().to_lower()
	return normalized if VALID_PLAYER_STATUSES.has(normalized) else fallback


func _valid_area_alert_state(value: String, fallback: String = STARTING_AREA_ALERT_STATE) -> String:
	var normalized: String = value.strip_edges().to_lower()
	return normalized if VALID_AREA_ALERT_STATES.has(normalized) else fallback


func _valid_player_stats(value: Variant) -> Dictionary:
	var source: Dictionary = {}
	if value is Dictionary:
		source = value as Dictionary

	return {
		"max_hp": max(1, int(source.get("max_hp", STARTING_PLAYER_STATS["max_hp"]))),
		"attack": max(1, int(source.get("attack", STARTING_PLAYER_STATS["attack"]))),
		"defense": max(0, int(source.get("defense", STARTING_PLAYER_STATS["defense"]))),
		"speed": max(0, int(source.get("speed", STARTING_PLAYER_STATS["speed"]))),
	}


func _valid_current_enemy(value: Variant) -> Dictionary:
	if not value is Dictionary:
		return {}

	var source: Dictionary = value as Dictionary
	var enemy_name: String = str(source.get("name", "")).strip_edges()
	if enemy_name.is_empty():
		return {}

	var max_hp: int = max(1, int(source.get("max_hp", source.get("hp", 1))))
	var enemy_hp: int = clampi(int(source.get("hp", max_hp)), 0, max_hp)
	if enemy_hp <= 0:
		return {}

	return {
		"name": enemy_name,
		"hp": enemy_hp,
		"max_hp": max_hp,
		"attack": max(0, int(source.get("attack", 0))),
		"defense": max(0, int(source.get("defense", 0))),
		"speed": max(0, int(source.get("speed", 0))),
	}


func _valid_encounter_state(value: Variant) -> Dictionary:
	if not value is Dictionary:
		return {}

	var source: Dictionary = value as Dictionary
	var encounter_type: String = str(source.get("type", "")).strip_edges()
	var enemy_name: String = str(source.get("enemy_name", "")).strip_edges()
	var state: String = str(source.get("state", "")).strip_edges()
	if encounter_type != "enemy_presence" or enemy_name.is_empty() or state != "detected":
		return {}

	return {
		"type": encounter_type,
		"enemy_name": enemy_name,
		"state": state,
	}


func _normalize_combat_state() -> void:
	if game_clear:
		current_enemy = {}
		encounter_state = {}
		if player_status == "combat":
			player_status = STARTING_PLAYER_STATUS
		return

	if hp <= 0:
		hp = 0
		current_enemy = {}
		encounter_state = {}
		player_status = "dead"
		return

	if not current_enemy.is_empty():
		encounter_state = {}
		player_status = "combat"
		return

	if player_status == "combat":
		player_status = STARTING_PLAYER_STATUS


func _max_hp() -> int:
	return max(1, int(player_stats.get("max_hp", STARTING_PLAYER_STATS["max_hp"])))


func _clamp_reputation(value: int) -> int:
	return mini(maxi(value, MIN_VILLAGE_REPUTATION), MAX_VILLAGE_REPUTATION)


func _valid_bool(value: Variant, fallback: bool) -> bool:
	match typeof(value):
		TYPE_BOOL:
			return bool(value)
		TYPE_INT:
			return int(value) != 0
		TYPE_FLOAT:
			return int(value) != 0
		TYPE_STRING:
			var text: String = str(value).strip_edges().to_lower()
			if text == "true":
				return true
			if text == "false":
				return false
			return fallback
		_:
			return fallback

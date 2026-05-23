extends Node

signal changed

const SAVE_VERSION: int = 1
const STARTING_HP: int = 20
const STARTING_GOLD: int = 0
const STARTING_LOCATION: String = "はじまりの村"
const STARTING_PLAYER_STATUS: String = "normal"
const STARTING_AREA_ALERT_STATE: String = "calm"
const STARTING_VILLAGE_REPUTATION: int = 0
const MIN_VILLAGE_REPUTATION: int = -100
const MAX_VILLAGE_REPUTATION: int = 100
const VALID_PLAYER_STATUSES: Array = ["normal", "hostile", "restrained", "imprisoned", "fugitive", "combat", "dead"]
const VALID_AREA_ALERT_STATES: Array = ["calm", "suspicious", "hostile"]

var hp: int = STARTING_HP
var gold: int = STARTING_GOLD
var location: String = STARTING_LOCATION
var inventory: Array = []
var player_status: String = STARTING_PLAYER_STATUS
var area_alert_state: String = STARTING_AREA_ALERT_STATE
var village_reputation: int = STARTING_VILLAGE_REPUTATION


func reset() -> void:
	# 新規ゲーム用の初期状態です。将来タイトル画面を作る時にも使えます。
	hp = STARTING_HP
	gold = STARTING_GOLD
	location = STARTING_LOCATION
	inventory = []
	player_status = STARTING_PLAYER_STATUS
	area_alert_state = STARTING_AREA_ALERT_STATE
	village_reputation = STARTING_VILLAGE_REPUTATION
	changed.emit()


func apply_ai_response(response: Dictionary) -> void:
	# AIから返ってきたJSONのうち、ゲーム状態に関わるキーだけを反映します。
	# OpenAI連携に置き換えても、この関数の入力形式を守ればUI側は変えずに済みます。
	hp = max(0, hp + int(response.get("hp_change", 0)))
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

	changed.emit()


func to_dict() -> Dictionary:
	# セーブやAIへの状態共有に使う、JSON化しやすい辞書です。
	return {
		"version": SAVE_VERSION,
		"hp": hp,
		"gold": gold,
		"location": location,
		"inventory": inventory,
		"player_status": player_status,
		"area_alert_state": area_alert_state,
		"village_reputation": village_reputation,
	}


func load_from_dict(data: Dictionary) -> void:
	# ロード時は足りないキーがあっても初期値で補います。
	hp = max(0, int(data.get("hp", STARTING_HP)))
	gold = max(0, int(data.get("gold", STARTING_GOLD)))
	location = str(data.get("location", STARTING_LOCATION))
	inventory = []
	player_status = _valid_player_status(str(data.get("player_status", STARTING_PLAYER_STATUS)))
	area_alert_state = _valid_area_alert_state(str(data.get("area_alert_state", STARTING_AREA_ALERT_STATE)))
	village_reputation = _clamp_reputation(int(data.get("village_reputation", STARTING_VILLAGE_REPUTATION)))

	var saved_inventory: Variant = data.get("inventory", [])
	if saved_inventory is Array:
		var item_list: Array = saved_inventory as Array
		for item in item_list:
			var item_name: String = str(item).strip_edges()
			if not item_name.is_empty():
				inventory.append(item_name)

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


func _clamp_reputation(value: int) -> int:
	return mini(maxi(value, MIN_VILLAGE_REPUTATION), MAX_VILLAGE_REPUTATION)
